// RFC 8292 (VAPID ES256) + RFC 8291 (aes128gcm) Web Push sender using pure Web Crypto API.
// Zero external dependencies; runs identically in Cloudflare Workers and Node.js 20+.

import {
  base64UrlToBytes,
  bytesToBase64Url,
  encryptWebPushAes128Gcm,
} from './webpush-decrypt.mjs';

const encoder = new TextEncoder();
const VAPID_STORE_KEY = '__gg_vapid_keys_v1__';

let cachedVapidKeys = null;
let cachedVapidSignKey = null;
let cachedVapidPubForSignKey = '';

export async function generateVapidKeys() {
  const kp = await crypto.subtle.generateKey(
    { name: 'ECDSA', namedCurve: 'P-256' },
    true,
    ['sign', 'verify']
  );
  const pubRaw = new Uint8Array(await crypto.subtle.exportKey('raw', kp.publicKey));
  const jwk = await crypto.subtle.exportKey('jwk', kp.privateKey);
  return {
    publicKey: bytesToBase64Url(pubRaw),
    privateKey: jwk.d,
  };
}

/**
 * Resolves VAPID keys from environment secrets if provided, otherwise auto-generates once
 * and persists in `store` so the relay + PWA work with zero manual key setup.
 */
export async function getOrCreateVapidKeys(store, envKeys = {}) {
  if (envKeys.publicKey && envKeys.privateKey) {
    return {
      publicKey: String(envKeys.publicKey).trim(),
      privateKey: String(envKeys.privateKey).trim(),
    };
  }
  if (cachedVapidKeys && store && store._allowCache !== false) {
    return cachedVapidKeys;
  }
  if (store) {
    const raw = await store.get(VAPID_STORE_KEY);
    if (raw) {
      try {
        const parsed = JSON.parse(raw);
        if (parsed && parsed.publicKey && parsed.privateKey) {
          if (store._allowCache !== false) cachedVapidKeys = parsed;
          return parsed;
        }
      } catch {
        // Regenerate below if corrupted.
      }
    }
  }
  const generated = await generateVapidKeys();
  if (store) {
    await store.put(VAPID_STORE_KEY, JSON.stringify(generated));
    if (store._allowCache !== false) cachedVapidKeys = generated;
  }
  return generated;
}

async function importVapidPrivateKey(publicKeyB64Url, privateKeyB64Url) {
  if (cachedVapidSignKey && cachedVapidPubForSignKey === publicKeyB64Url) {
    return cachedVapidSignKey;
  }
  const pub = base64UrlToBytes(publicKeyB64Url);
  if (pub.length !== 65 || pub[0] !== 0x04) {
    throw new Error('Invalid uncompressed P-256 point');
  }
  const x = bytesToBase64Url(pub.slice(1, 33));
  const y = bytesToBase64Url(pub.slice(33, 65));
  const key = await crypto.subtle.importKey(
    'jwk',
    {
      kty: 'EC',
      crv: 'P-256',
      x,
      y,
      d: privateKeyB64Url,
      ext: true,
    },
    { name: 'ECDSA', namedCurve: 'P-256' },
    false,
    ['sign']
  );
  cachedVapidSignKey = key;
  cachedVapidPubForSignKey = publicKeyB64Url;
  return key;
}

/**
 * Builds an RFC 8292 `Authorization: vapid t=<jwt>, k=<publicKey>` header for a push endpoint.
 */
export async function buildVapidAuthHeader(endpoint, vapidKeys, subject = 'mailto:push@ghostgram.app') {
  const audience = new URL(endpoint).origin;
  const exp = Math.floor(Date.now() / 1000) + 12 * 60 * 60;

  const headerB64 = bytesToBase64Url(encoder.encode(JSON.stringify({ typ: 'JWT', alg: 'ES256' })));
  const claimsB64 = bytesToBase64Url(
    encoder.encode(JSON.stringify({ aud: audience, exp, sub: subject || 'mailto:push@ghostgram.app' }))
  );
  const signingInput = `${headerB64}.${claimsB64}`;

  const privKey = await importVapidPrivateKey(vapidKeys.publicKey, vapidKeys.privateKey);
  const sigBuffer = await crypto.subtle.sign(
    { name: 'ECDSA', hash: 'SHA-256' },
    privKey,
    encoder.encode(signingInput)
  );
  // Web Crypto ECDSA returns raw 64-byte IEEE P1363 (r || s), which is what JWS ES256 requires.
  const sigB64 = bytesToBase64Url(new Uint8Array(sigBuffer));
  const jwt = `${signingInput}.${sigB64}`;
  return `vapid t=${jwt}, k=${vapidKeys.publicKey}`;
}

/**
 * Encrypts `payloadObj` with RFC 8291 (aes128gcm), signs with VAPID, and POSTs to the
 * browser/iOS Safari Web Push endpoint (e.g. `https://web.push.apple.com/...`).
 */
export async function sendWebPushToSubscription(
  subscription,
  payloadObj,
  vapidKeys,
  fetchImpl = fetch,
  options = {}
) {
  if (!subscription || !subscription.endpoint || !subscription.keys?.p256dh || !subscription.keys?.auth) {
    throw new Error('Invalid Web Push subscription');
  }

  const payloadJson = typeof payloadObj === 'string' ? payloadObj : JSON.stringify(payloadObj);
  const encryptedBody = await encryptWebPushAes128Gcm(
    payloadJson,
    subscription.keys.p256dh,
    subscription.keys.auth
  );
  const authorization = await buildVapidAuthHeader(
    subscription.endpoint,
    vapidKeys,
    options.subject || 'mailto:push@ghostgram.app'
  );

  const ttl = Number.isFinite(options.ttl) ? Math.max(0, Math.floor(options.ttl)) : 86400;
  // Always use high urgency for Apple/FCM Web Push so iOS delivers immediately even when locked
  // or in Low Power Mode. Muted/silent behavior is handled by `silent: true` in the Service Worker;
  // sending `Urgency: low` causes APNs to batch and delay notifications by 5-15 minutes.
  const urgency = 'high';

  const sendOnce = () =>
    fetchImpl(subscription.endpoint, {
      method: 'POST',
      headers: {
        Authorization: authorization,
        'Content-Encoding': 'aes128gcm',
        'Content-Type': 'application/octet-stream',
        TTL: String(ttl),
        Urgency: urgency,
      },
      body: encryptedBody,
    });

  let res;
  try {
    res = await sendOnce();
    if (res.status >= 500 && res.status < 600) {
      await new Promise((r) => setTimeout(r, 250));
      res = await sendOnce();
    }
  } catch (networkErr) {
    await new Promise((r) => setTimeout(r, 250));
    res = await sendOnce();
  }

  if (res.status === 404 || res.status === 410) {
    const err = new Error(`Web Push subscription expired (HTTP ${res.status})`);
    err.statusCode = res.status;
    err.expired = true;
    throw err;
  }

  if (!res.ok) {
    const text = await res.text().catch(() => '');
    const err = new Error(`Web Push endpoint returned HTTP ${res.status}: ${text}`);
    err.statusCode = res.status;
    throw err;
  }

  return { ok: true, status: res.status };
}
