import test from 'node:test';
import assert from 'node:assert/strict';
import {
  base64UrlToBytes,
  bytesToBase64Url,
  decryptWebPushRequest,
  encryptWebPushAes128Gcm,
} from '../src/webpush-decrypt.mjs';
import { parseTelegramWebPush, buildTelegramDeepLink } from '../src/telegram-parser.mjs';
import { normalizeBarkPushUrl, extractPwaKey } from '../src/deliver.mjs';
import { handleRelayRequest } from '../src/worker.mjs';

function createMemoryStore() {
  const data = new Map();
  return {
    async get(k) { return data.has(k) ? data.get(k) : null; },
    async put(k, v) { data.set(k, v); },
  };
}

async function generateTestSubscriber() {
  const kp = await crypto.subtle.generateKey(
    { name: 'ECDH', namedCurve: 'P-256' },
    true,
    ['deriveBits']
  );
  const pubRaw = new Uint8Array(await crypto.subtle.exportKey('raw', kp.publicKey));
  const jwk = await crypto.subtle.exportKey('jwk', kp.privateKey);
  const auth = crypto.getRandomValues(new Uint8Array(16));
  return {
    p256dh: bytesToBase64Url(pubRaw),
    privateKey: jwk.d,
    auth: bytesToBase64Url(auth),
  };
}

async function verifyVapidAuthorization(authHeader, expectedOrigin) {
  assert.ok(authHeader && authHeader.startsWith('vapid t='), 'Expected vapid Authorization header');
  const match = authHeader.match(/^vapid t=([^,]+),\s*k=([A-Za-z0-9_-]+)$/);
  assert.ok(match, 'Malformed vapid header');
  const [, jwt, pubB64] = match;
  const [headerB64, claimsB64, sigB64] = jwt.split('.');
  const claims = JSON.parse(new TextDecoder().decode(base64UrlToBytes(claimsB64)));
  assert.equal(claims.aud, expectedOrigin);
  assert.ok(claims.exp > Math.floor(Date.now() / 1000));

  const pubKey = await crypto.subtle.importKey(
    'raw',
    base64UrlToBytes(pubB64),
    { name: 'ECDSA', namedCurve: 'P-256' },
    false,
    ['verify']
  );
  const valid = await crypto.subtle.verify(
    { name: 'ECDSA', hash: 'SHA-256' },
    pubKey,
    base64UrlToBytes(sigB64),
    new TextEncoder().encode(`${headerB64}.${claimsB64}`)
  );
  assert.equal(valid, true, 'VAPID ES256 signature must verify');
  return pubB64;
}

test('RFC 8291 end-to-end Web Push decrypt and Bark delivery', async () => {
  const store = createMemoryStore();
  const sub = await generateTestSubscriber();
  const channelId = 'testchannel12345';

  const regRes = await handleRelayRequest(
    new Request('https://relay.example/register', {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: 'Bearer topsecret',
      },
      body: JSON.stringify({
        channelId,
        target: 'bark',
        targetEndpoint: 'https://api.day.app/MY_BARK_KEY',
        hidePreview: false,
        p256dh: sub.p256dh,
        auth: sub.auth,
        privateKey: sub.privateKey,
      }),
    }),
    { store, relaySecret: 'topsecret' }
  );
  assert.equal(regRes.status, 200);

  const tgPayload = JSON.stringify({
    date: 1735000000,
    data: {
      title: 'Alex',
      description: 'Привет! Как дела?',
      loc_key: 'MESSAGE_TEXT',
      custom: { from_id: '12345678', msg_id: '99' },
    },
  });
  const encryptedBody = await encryptWebPushAes128Gcm(tgPayload, sub.p256dh, sub.auth);

  const delivered = [];
  const mockFetch = async (url, init) => {
    delivered.push({ url, body: JSON.parse(init.body) });
    return new Response(JSON.stringify({ code: 200 }), { status: 200 });
  };

  const pushRes = await handleRelayRequest(
    new Request(`https://relay.example/push/${channelId}`, {
      method: 'POST',
      headers: { 'Content-Encoding': 'aes128gcm' },
      body: encryptedBody,
    }),
    { store, relaySecret: 'topsecret', fetchImpl: mockFetch }
  );

  assert.equal(pushRes.status, 201);
  assert.equal(delivered.length, 1);
  assert.equal(delivered[0].url, 'https://api.day.app/push');
  assert.equal(delivered[0].body.device_key, 'MY_BARK_KEY');
  assert.equal(delivered[0].body.title, 'Alex');
  assert.equal(delivered[0].body.body, 'Привет! Как дела?');
  assert.equal(delivered[0].body.url, 'ghostgramv2://openmessage?user_id=12345678');
});

test('GhostGram Push PWA end-to-end: subscribe -> Telegram push -> VAPID + RFC 8291 -> Apple Web Push', async () => {
  const store = createMemoryStore();

  // 1. Fetch auto-generated VAPID public key
  const vapidRes = await handleRelayRequest(new Request('https://push.ghostgram.test/vapid-public-key'), { store });
  assert.equal(vapidRes.status, 200);
  const vapidJson = await vapidRes.json();
  assert.equal(vapidJson.ok, true);
  assert.ok(vapidJson.publicKey.length > 60);

  // 2. Simulate iOS Safari PWA subscribing
  const safariSub = await generateTestSubscriber();
  const safariEndpoint = 'https://web.push.apple.com/QBSomeAppleToken123';
  const subRes = await handleRelayRequest(
    new Request('https://push.ghostgram.test/pwa/subscribe', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        subscription: {
          endpoint: safariEndpoint,
          keys: { p256dh: safariSub.p256dh, auth: safariSub.auth },
        },
      }),
    }),
    { store }
  );
  assert.equal(subRes.status, 200);
  const subJson = await subRes.json();
  assert.equal(subJson.ok, true);
  assert.ok(subJson.pwaKey.startsWith('ggp_'));
  assert.equal(subJson.pwaUrl, `https://push.ghostgram.test/pwa/send/${subJson.pwaKey}`);

  // 3. Register GhostGram channel targeting our PWA (also test Build 21 webhook shortcut!)
  const tgSub = await generateTestSubscriber();
  const channelId = 'ggchannel98765';
  const regRes = await handleRelayRequest(
    new Request('https://push.ghostgram.test/register', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        channelId,
        target: 'webhook',
        targetEndpoint: subJson.pwaUrl,
        hidePreview: false,
        p256dh: tgSub.p256dh,
        auth: tgSub.auth,
        privateKey: tgSub.privateKey,
      }),
    }),
    { store }
  );
  assert.equal(regRes.status, 200);

  // 4. Simulate Telegram sending encrypted Web Push
  const tgPayload = JSON.stringify({
    data: {
      title: 'Fuilex',
      description: 'PWA пуши работают!',
      loc_key: 'MESSAGE_TEXT',
      custom: { from_id: '777777', msg_id: '42' },
    },
  });
  const encryptedFromTg = await encryptWebPushAes128Gcm(tgPayload, tgSub.p256dh, tgSub.auth);

  const appleRequests = [];
  const mockFetch = async (url, init) => {
    appleRequests.push({ url, headers: new Headers(init.headers), body: new Uint8Array(init.body) });
    return new Response(null, { status: 201 });
  };

  const pushRes = await handleRelayRequest(
    new Request(`https://push.ghostgram.test/push/${channelId}`, {
      method: 'POST',
      headers: { 'Content-Encoding': 'aes128gcm' },
      body: encryptedFromTg,
    }),
    { store, fetchImpl: mockFetch }
  );
  assert.equal(pushRes.status, 201);
  assert.equal(appleRequests.length, 1);
  assert.equal(appleRequests[0].url, safariEndpoint);
  assert.equal(appleRequests[0].headers.get('content-encoding'), 'aes128gcm');

  // 5. Verify VAPID ES256 signature and decrypt payload as Safari would
  const usedVapidPub = await verifyVapidAuthorization(
    appleRequests[0].headers.get('authorization'),
    'https://web.push.apple.com'
  );
  assert.equal(usedVapidPub, vapidJson.publicKey);

  const decryptedAtSafari = await decryptWebPushRequest(
    appleRequests[0].body,
    appleRequests[0].headers,
    safariSub
  );
  const safariPayload = JSON.parse(decryptedAtSafari);
  assert.equal(safariPayload.title, 'Fuilex');
  assert.equal(safariPayload.body, 'PWA пуши работают!');
  assert.equal(safariPayload.deepLink, 'ghostgramv2://openmessage?user_id=777777');
});

test('PWA static routes, icons, manifest, sw.js, and safe deep-link redirect', async () => {
  const store = createMemoryStore();

  const htmlRes = await handleRelayRequest(new Request('https://push.ghostgram.test/'), { store });
  assert.equal(htmlRes.status, 200);
  assert.match(htmlRes.headers.get('content-type'), /text\/html/);
  assert.match(await htmlRes.text(), /GhostGram Push/);

  const manifestRes = await handleRelayRequest(new Request('https://push.ghostgram.test/manifest.webmanifest'), { store });
  assert.equal(manifestRes.status, 200);
  const manifest = await manifestRes.json();
  assert.equal(manifest.name, 'GhostGram');
  assert.equal(manifest.display, 'standalone');

  const swRes = await handleRelayRequest(new Request('https://push.ghostgram.test/sw.js'), { store });
  assert.equal(swRes.status, 200);
  assert.equal(swRes.headers.get('service-worker-allowed'), '/');
  assert.match(await swRes.text(), /showNotification/);

  const iconRes = await handleRelayRequest(new Request('https://push.ghostgram.test/icon-192.png'), { store });
  assert.equal(iconRes.status, 200);
  assert.equal(iconRes.headers.get('content-type'), 'image/png');
  const pngBytes = new Uint8Array(await iconRes.arrayBuffer());
  assert.deepEqual(Array.from(pngBytes.slice(0, 4)), [0x89, 0x50, 0x4e, 0x47]);

  // Open redirect protection: only tg:// and ghostgram:// allowed
  const badOpen = await handleRelayRequest(new Request('https://push.ghostgram.test/open?to=https://evil.com'), { store });
  const badHtml = await badOpen.text();
  assert.ok(!badHtml.includes('evil.com'));
  assert.ok(badHtml.includes('ghostgramv2://'));

  assert.equal(extractPwaKey('https://push.ghostgram.test/pwa/send/ggp_abc12345'), 'ggp_abc12345');
  assert.equal(extractPwaKey('ggp_abc12345'), 'ggp_abc12345');
});

test('Telegram parser drops READ_HISTORY and hides preview when configured', () => {
  const readEvt = parseTelegramWebPush(JSON.stringify({ data: { loc_key: 'READ_HISTORY' } }));
  assert.equal(readEvt.silentDrop, true);

  const hidden = parseTelegramWebPush(
    JSON.stringify({ data: { title: 'Secret', description: 'Top secret', custom: { chat_id: '42' } } }),
    { hidePreview: true }
  );
  assert.equal(hidden.title, 'GhostGram');
  assert.equal(hidden.body, 'Новое сообщение');
  assert.equal(hidden.deepLink, 'ghostgramv2://openmessage?chat_id=42');
});

test('Deep link builder and Bark URL normalizer', () => {
  assert.equal(buildTelegramDeepLink({ channel_id: '100999', msg_id: '55' }), 'ghostgramv2://privatepost?channel=100999&post=55');
  assert.deepEqual(normalizeBarkPushUrl('ABC123'), { endpoint: 'https://api.day.app/push', deviceKey: 'ABC123' });
  assert.deepEqual(normalizeBarkPushUrl('https://bark.myhost.com/XYZ999/'), {
    endpoint: 'https://bark.myhost.com/push',
    deviceKey: 'XYZ999',
  });
});
