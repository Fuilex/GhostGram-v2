// RFC 8291 (aes128gcm) + legacy draft (aesgcm) Web Push decryption using standard Web Crypto API.
// Runs identically in Cloudflare Workers and Node.js 20+ with zero external dependencies.

const encoder = new TextEncoder();
const decoder = new TextDecoder();

export function base64UrlToBytes(str) {
  const normalized = str.replace(/-/g, '+').replace(/_/g, '/');
  const padded = normalized + '='.repeat((4 - (normalized.length % 4)) % 4);
  const bin = atob(padded);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) {
    out[i] = bin.charCodeAt(i);
  }
  return out;
}

export function bytesToBase64Url(bytes) {
  let bin = '';
  for (let i = 0; i < bytes.length; i++) {
    bin += String.fromCharCode(bytes[i]);
  }
  return btoa(bin).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/g, '');
}

function concatBytes(...arrays) {
  let total = 0;
  for (const a of arrays) total += a.length;
  const result = new Uint8Array(total);
  let offset = 0;
  for (const a of arrays) {
    result.set(a, offset);
    offset += a.length;
  }
  return result;
}

function uint16BE(n) {
  return new Uint8Array([(n >> 8) & 0xff, n & 0xff]);
}

async function hmacSha256(keyBytes, dataBytes) {
  const key = await crypto.subtle.importKey(
    'raw',
    keyBytes,
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['sign']
  );
  const sig = await crypto.subtle.sign('HMAC', key, dataBytes);
  return new Uint8Array(sig);
}

async function hkdfExtract(salt, ikm) {
  const actualSalt = salt && salt.length > 0 ? salt : new Uint8Array(32);
  return hmacSha256(actualSalt, ikm);
}

async function hkdfExpand(prk, info, length) {
  const hashLen = 32;
  const n = Math.ceil(length / hashLen);
  const blocks = [];
  let prev = new Uint8Array(0);
  for (let i = 1; i <= n; i++) {
    const input = concatBytes(prev, info, new Uint8Array([i]));
    prev = await hmacSha256(prk, input);
    blocks.push(prev);
  }
  return concatBytes(...blocks).slice(0, length);
}

async function importP256PrivateKey(privateKeyB64Url, publicKeyUncompressedB64Url) {
  const pub = base64UrlToBytes(publicKeyUncompressedB64Url);
  if (pub.length !== 65 || pub[0] !== 0x04) {
    throw new Error('Invalid uncompressed P-256 public key (expected 65 bytes starting with 0x04)');
  }
  const x = bytesToBase64Url(pub.slice(1, 33));
  const y = bytesToBase64Url(pub.slice(33, 65));
  return crypto.subtle.importKey(
    'jwk',
    {
      kty: 'EC',
      crv: 'P-256',
      x,
      y,
      d: privateKeyB64Url,
      ext: true,
    },
    { name: 'ECDH', namedCurve: 'P-256' },
    false,
    ['deriveBits']
  );
}

async function importP256PublicKey(rawUncompressedBytes) {
  return crypto.subtle.importKey(
    'raw',
    rawUncompressedBytes,
    { name: 'ECDH', namedCurve: 'P-256' },
    false,
    []
  );
}

async function deriveSharedSecret(privateCryptoKey, peerPublicRawBytes) {
  const peerKey = await importP256PublicKey(peerPublicRawBytes);
  const bits = await crypto.subtle.deriveBits(
    { name: 'ECDH', public: peerKey },
    privateCryptoKey,
    256
  );
  return new Uint8Array(bits);
}

function unpadAes128Gcm(plaintext) {
  // RFC 8188: payload || 0x02 (last record delimiter) || 0x00*
  let i = plaintext.length - 1;
  while (i >= 0 && plaintext[i] === 0) {
    i--;
  }
  if (i < 0 || (plaintext[i] !== 0x02 && plaintext[i] !== 0x01)) {
    throw new Error('Invalid RFC 8188 padding delimiter');
  }
  return plaintext.slice(0, i);
}

function unpadAesGcm(plaintext) {
  // Draft aesgcm: 2-byte big-endian pad length || 0x00* || payload
  if (plaintext.length < 2) {
    throw new Error('Invalid aesgcm padding');
  }
  const padLen = (plaintext[0] << 8) | plaintext[1];
  if (2 + padLen > plaintext.length) {
    throw new Error('Invalid aesgcm padding length');
  }
  return plaintext.slice(2 + padLen);
}

async function decryptAes128GcmPayload(bodyBytes, subscriberPrivateKeyB64Url, subscriberPublicKeyB64Url, authSecretB64Url) {
  // RFC 8188 header: salt(16) || rs(4) || idlen(1) || keyid(idlen) || ciphertext
  if (bodyBytes.length < 21) {
    throw new Error('aes128gcm body too short');
  }
  const salt = bodyBytes.slice(0, 16);
  const idlen = bodyBytes[20];
  if (21 + idlen >= bodyBytes.length) {
    throw new Error('aes128gcm keyid exceeds body length');
  }
  const serverPublicBytes = bodyBytes.slice(21, 21 + idlen);
  const ciphertext = bodyBytes.slice(21 + idlen);

  const clientPublicBytes = base64UrlToBytes(subscriberPublicKeyB64Url);
  const authBytes = base64UrlToBytes(authSecretB64Url);
  const clientPrivKey = await importP256PrivateKey(subscriberPrivateKeyB64Url, subscriberPublicKeyB64Url);

  const sharedSecret = await deriveSharedSecret(clientPrivKey, serverPublicBytes);

  // RFC 8291 §3.3
  const prkKey = await hkdfExtract(authBytes, sharedSecret);
  const keyInfo = concatBytes(
    encoder.encode('WebPush: info\0'),
    clientPublicBytes,
    serverPublicBytes
  );
  const ikm = await hkdfExpand(prkKey, keyInfo, 32);

  const prk = await hkdfExtract(salt, ikm);
  const cek = await hkdfExpand(prk, encoder.encode('Content-Encoding: aes128gcm\0'), 16);
  const nonce = await hkdfExpand(prk, encoder.encode('Content-Encoding: nonce\0'), 12);

  const aesKey = await crypto.subtle.importKey('raw', cek, { name: 'AES-GCM' }, false, ['decrypt']);
  const decrypted = new Uint8Array(
    await crypto.subtle.decrypt({ name: 'AES-GCM', iv: nonce }, aesKey, ciphertext)
  );
  return unpadAes128Gcm(decrypted);
}

function parseHeaderParams(headerValue) {
  const params = {};
  if (!headerValue) return params;
  for (const part of headerValue.split(/[;,]/)) {
    const idx = part.indexOf('=');
    if (idx > 0) {
      const k = part.slice(0, idx).trim().toLowerCase();
      const v = part.slice(idx + 1).trim().replace(/^"|"$/g, '');
      params[k] = v;
    }
  }
  return params;
}

async function decryptAesGcmPayload(bodyBytes, headers, subscriberPrivateKeyB64Url, subscriberPublicKeyB64Url, authSecretB64Url) {
  const cryptoKeyParams = parseHeaderParams(headers.get('crypto-key'));
  const encryptionParams = parseHeaderParams(headers.get('encryption'));
  if (!cryptoKeyParams.dh || !encryptionParams.salt) {
    throw new Error('Missing Crypto-Key dh or Encryption salt for aesgcm');
  }
  const serverPublicBytes = base64UrlToBytes(cryptoKeyParams.dh);
  const salt = base64UrlToBytes(encryptionParams.salt);
  const clientPublicBytes = base64UrlToBytes(subscriberPublicKeyB64Url);
  const authBytes = base64UrlToBytes(authSecretB64Url);
  const clientPrivKey = await importP256PrivateKey(subscriberPrivateKeyB64Url, subscriberPublicKeyB64Url);

  const sharedSecret = await deriveSharedSecret(clientPrivKey, serverPublicBytes);
  const prkKey = await hkdfExtract(authBytes, sharedSecret);
  const ikm = await hkdfExpand(prkKey, encoder.encode('Content-Encoding: auth\0'), 32);

  const context = concatBytes(
    encoder.encode('P-256\0'),
    uint16BE(clientPublicBytes.length),
    clientPublicBytes,
    uint16BE(serverPublicBytes.length),
    serverPublicBytes
  );
  const prk = await hkdfExtract(salt, ikm);
  const cek = await hkdfExpand(prk, concatBytes(encoder.encode('Content-Encoding: aesgcm\0'), context), 16);
  const nonce = await hkdfExpand(prk, concatBytes(encoder.encode('Content-Encoding: nonce\0'), context), 12);

  const aesKey = await crypto.subtle.importKey('raw', cek, { name: 'AES-GCM' }, false, ['decrypt']);
  const decrypted = new Uint8Array(
    await crypto.subtle.decrypt({ name: 'AES-GCM', iv: nonce }, aesKey, bodyBytes)
  );
  return unpadAesGcm(decrypted);
}

/**
 * Decrypts an incoming Web Push request body (aes128gcm or aesgcm) or decodes plaintext UTF-8.
 */
export async function decryptWebPushRequest(bodyBytes, headers, channel) {
  if (!bodyBytes || bodyBytes.length === 0) {
    return null;
  }
  const encoding = (headers.get('content-encoding') || '').toLowerCase().trim();

  if (!encoding || encoding === 'identity' || encoding === 'utf-8') {
    const text = decoder.decode(bodyBytes).trim();
    if (text.startsWith('{')) {
      return text;
    }
  }

  if (!channel.privateKey || !channel.p256dh || !channel.auth) {
    return null;
  }

  if (encoding === 'aes128gcm') {
    const plain = await decryptAes128GcmPayload(bodyBytes, channel.privateKey, channel.p256dh, channel.auth);
    return decoder.decode(plain);
  }
  if (encoding === 'aesgcm') {
    const plain = await decryptAesGcmPayload(bodyBytes, headers, channel.privateKey, channel.p256dh, channel.auth);
    return decoder.decode(plain);
  }
  return null;
}

/**
 * Helper for tests & tooling: encrypts a UTF-8 string using RFC 8291 (aes128gcm).
 */
export async function encryptWebPushAes128Gcm(plaintextUtf8, clientPublicKeyB64Url, authSecretB64Url) {
  const clientPublicBytes = base64UrlToBytes(clientPublicKeyB64Url);
  const authBytes = base64UrlToBytes(authSecretB64Url);

  const serverKeyPair = await crypto.subtle.generateKey(
    { name: 'ECDH', namedCurve: 'P-256' },
    true,
    ['deriveBits']
  );
  const serverPublicBytes = new Uint8Array(await crypto.subtle.exportKey('raw', serverKeyPair.publicKey));
  const sharedSecret = await deriveSharedSecret(serverKeyPair.privateKey, clientPublicBytes);

  const salt = crypto.getRandomValues(new Uint8Array(16));
  const prkKey = await hkdfExtract(authBytes, sharedSecret);
  const keyInfo = concatBytes(
    encoder.encode('WebPush: info\0'),
    clientPublicBytes,
    serverPublicBytes
  );
  const ikm = await hkdfExpand(prkKey, keyInfo, 32);

  const prk = await hkdfExtract(salt, ikm);
  const cek = await hkdfExpand(prk, encoder.encode('Content-Encoding: aes128gcm\0'), 16);
  const nonce = await hkdfExpand(prk, encoder.encode('Content-Encoding: nonce\0'), 12);

  const plaintextBytes = concatBytes(encoder.encode(plaintextUtf8), new Uint8Array([0x02]));
  const aesKey = await crypto.subtle.importKey('raw', cek, { name: 'AES-GCM' }, false, ['encrypt']);
  const ciphertext = new Uint8Array(
    await crypto.subtle.encrypt({ name: 'AES-GCM', iv: nonce }, aesKey, plaintextBytes)
  );

  const rs = new Uint8Array([0x00, 0x00, 0x10, 0x00]); // 4096
  const header = concatBytes(salt, rs, new Uint8Array([serverPublicBytes.length]), serverPublicBytes);
  return concatBytes(header, ciphertext);
}
