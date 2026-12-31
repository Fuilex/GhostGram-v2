// Security helpers for GhostGram Push Relay & PWA:
// - Anti-SSRF URL validation (HTTPS only, blocks localhost / RFC1918 / link-local / metadata IPs)
// - Web Push endpoint allowlist (Apple / Google FCM / Mozilla / Windows WNS)
// - Constant-time token comparison
// - AES-256-GCM encryption at rest for stored channel private keys (when KV_ENC_KEY is set)
// - Strict body size caps & security response headers

import { base64UrlToBytes, bytesToBase64Url } from './webpush-decrypt.mjs';

const encoder = new TextEncoder();
const decoder = new TextDecoder();

export const SECURITY_HEADERS = {
  'X-Content-Type-Options': 'nosniff',
  'X-Frame-Options': 'DENY',
  'Referrer-Policy': 'no-referrer',
  'Permissions-Policy': 'camera=(), microphone=(), geolocation=()',
};

export const HTML_CSP_HEADER =
  "default-src 'self'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; connect-src 'self'; frame-ancestors 'none'; base-uri 'self'";

export function timingSafeEqual(a, b) {
  const s1 = String(a || '');
  const s2 = String(b || '');
  const len = Math.max(s1.length, s2.length);
  let diff = s1.length ^ s2.length;
  for (let i = 0; i < len; i++) {
    diff |= (s1.charCodeAt(i) || 0) ^ (s2.charCodeAt(i) || 0);
  }
  return diff === 0;
}

function isPrivateOrBlockedHost(hostname) {
  const h = String(hostname || '').toLowerCase().replace(/^\[|\]$/g, '');
  if (!h) return true;
  if (
    h === 'localhost' ||
    h.endsWith('.localhost') ||
    h.endsWith('.local') ||
    h.endsWith('.internal') ||
    h.endsWith('.arpa') ||
    h === '0.0.0.0' ||
    h === '::' ||
    h === '::1' ||
    h.startsWith('fc') ||
    h.startsWith('fd') ||
    h.startsWith('fe80') ||
    h.startsWith('::ffff:')
  ) {
    return true;
  }

  // IPv4 literal check
  const ipv4 = h.match(/^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/);
  if (ipv4) {
    const [a, b] = [Number(ipv4[1]), Number(ipv4[2])];
    if (a === 0 || a === 10 || a === 127) return true;
    if (a === 169 && b === 254) return true; // Cloud metadata / link-local
    if (a === 172 && b >= 16 && b <= 31) return true;
    if (a === 192 && b === 168) return true;
    if (a === 100 && b >= 64 && b <= 127) return true; // CGNAT
    if (a >= 224) return true; // Multicast / reserved
  }

  // Decimal/hex/octal obfuscated IP check (no dots at all)
  if (!h.includes('.')) return true;

  return false;
}

/**
 * Validates outbound webhook / Bark / ntfy URLs to prevent SSRF against internal or non-HTTPS hosts.
 */
export function assertSafeExternalHttpsUrl(rawUrl, label = 'URL') {
  let parsed;
  try {
    parsed = new URL(String(rawUrl || '').trim());
  } catch {
    throw new Error(`Invalid ${label}`);
  }
  if (parsed.protocol !== 'https:') {
    throw new Error(`${label} must use HTTPS`);
  }
  if (parsed.username || parsed.password) {
    throw new Error(`${label} must not contain credentials`);
  }
  if (isPrivateOrBlockedHost(parsed.hostname)) {
    throw new Error(`${label} host is not allowed`);
  }
  return parsed.toString();
}

const ALLOWED_WEBPUSH_HOST_SUFFIXES = [
  '.push.apple.com',
  'web.push.apple.com',
  'fcm.googleapis.com',
  'android.googleapis.com',
  '.push.services.mozilla.com',
  '.notify.windows.com',
  'notify.windows.com',
];

/**
 * Validates that a browser PushSubscription endpoint belongs to a legitimate Web Push provider
 * (Apple Push, Google FCM, Mozilla Autopush, Microsoft WNS), preventing SSRF abuse via /pwa/subscribe.
 */
export function assertAllowedWebPushEndpoint(rawEndpoint) {
  let parsed;
  try {
    parsed = new URL(String(rawEndpoint || '').trim());
  } catch {
    throw new Error('Invalid push endpoint URL');
  }
  if (parsed.protocol !== 'https:') {
    throw new Error('Push endpoint must use HTTPS');
  }
  const host = parsed.hostname.toLowerCase();
  const allowed = ALLOWED_WEBPUSH_HOST_SUFFIXES.some((suffix) =>
    suffix.startsWith('.') ? host.endsWith(suffix) : host === suffix
  );
  if (!allowed) {
    throw new Error('Unsupported Web Push provider host');
  }
  return parsed.toString();
}

export async function readBoundedBytes(request, maxBytes) {
  const contentLength = Number(request.headers.get('content-length') || 0);
  if (contentLength > maxBytes) {
    const err = new Error('Payload too large');
    err.statusCode = 413;
    throw err;
  }
  const bytes = new Uint8Array(await request.arrayBuffer());
  if (bytes.length > maxBytes) {
    const err = new Error('Payload too large');
    err.statusCode = 413;
    throw err;
  }
  return bytes;
}

export async function readBoundedJson(request, maxBytes = 8192) {
  const bytes = await readBoundedBytes(request, maxBytes);
  try {
    return JSON.parse(decoder.decode(bytes));
  } catch {
    const err = new Error('Invalid JSON');
    err.statusCode = 400;
    throw err;
  }
}

export function clampText(value, maxLen) {
  return String(value || '').trim().slice(0, maxLen);
}

let cachedStorageKeySecret = '';
let cachedStorageKey = null;

async function importStorageKey(secretString) {
  const s = String(secretString);
  if (cachedStorageKey && cachedStorageKeySecret === s) {
    return cachedStorageKey;
  }
  const hash = await crypto.subtle.digest('SHA-256', encoder.encode(s));
  const key = await crypto.subtle.importKey('raw', hash, { name: 'AES-GCM' }, false, ['encrypt', 'decrypt']);
  cachedStorageKeySecret = s;
  cachedStorageKey = key;
  return key;
}

export async function sealSecretForStorage(plaintext, kvEncKey) {
  const value = String(plaintext || '');
  if (!value || !kvEncKey) return value;
  const key = await importStorageKey(kvEncKey);
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const ct = new Uint8Array(
    await crypto.subtle.encrypt({ name: 'AES-GCM', iv }, key, encoder.encode(value))
  );
  return `enc:v1:${bytesToBase64Url(iv)}.${bytesToBase64Url(ct)}`;
}

export async function unsealSecretFromStorage(stored, kvEncKey) {
  const value = String(stored || '');
  if (!value.startsWith('enc:v1:')) return value;
  if (!kvEncKey) {
    throw new Error('Missing KV_ENC_KEY for encrypted secret');
  }
  const payload = value.slice('enc:v1:'.length);
  const dot = payload.indexOf('.');
  if (dot <= 0) {
    throw new Error('Malformed encrypted secret');
  }
  const iv = base64UrlToBytes(payload.slice(0, dot));
  const ct = base64UrlToBytes(payload.slice(dot + 1));
  const key = await importStorageKey(kvEncKey);
  const plain = await crypto.subtle.decrypt({ name: 'AES-GCM', iv }, key, ct);
  return decoder.decode(plain);
}
