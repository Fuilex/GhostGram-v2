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
import { handleRelayRequest, PresenceHub } from '../src/worker.mjs';

function createMemoryStore() {
  const data = new Map();
  return {
    _allowCache: false,
    async get(k) { return data.has(k) ? data.get(k) : null; },
    async put(k, v) { data.set(k, v); },
    async delete(k) { data.delete(k); },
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
  const pwaHtml = await htmlRes.text();
  assert.match(pwaHtml, /GhostGram Push/);
  // Verify every inline <script> in the PWA HTML parses with zero JS syntax errors
  for (const m of pwaHtml.matchAll(/<script>([\s\S]*?)<\/script>/g)) {
    assert.doesNotThrow(() => new Function(m[1]), 'PWA inline script must parse cleanly');
  }

  const manifestRes = await handleRelayRequest(new Request('https://push.ghostgram.test/manifest.webmanifest'), { store });
  assert.equal(manifestRes.status, 200);
  const manifest = await manifestRes.json();
  assert.equal(manifest.name, 'GhostGram');
  assert.equal(manifest.display, 'standalone');

  const swRes = await handleRelayRequest(new Request('https://push.ghostgram.test/sw.js'), { store });
  assert.equal(swRes.status, 200);
  assert.equal(swRes.headers.get('service-worker-allowed'), '/');
  const swText = await swRes.text();
  assert.match(swText, /showNotification/);
  assert.doesNotThrow(() => new Function(swText), 'Service Worker JS must parse cleanly');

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

test('Security: blocks SSRF, channel hijack, PWA takeover, and seals privateKey at rest', async () => {
  const store = createMemoryStore();
  const kvEncKey = 'super-strong-test-kv-encryption-key-2026';

  // 1. Block SSRF on /pwa/subscribe (non-WebPush provider host)
  const safariSub = await generateTestSubscriber();
  const badSubRes = await handleRelayRequest(
    new Request('https://push.ghostgram.test/pwa/subscribe', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        subscription: {
          endpoint: 'https://evil.internal.example/steal',
          keys: { p256dh: safariSub.p256dh, auth: safariSub.auth },
        },
      }),
    }),
    { store, kvEncKey }
  );
  assert.equal(badSubRes.status, 400);

  // 2. Valid PWA subscribe returns manageToken; wrong manageToken is blocked on /pwa/test & /pwa/icon
  const goodSubRes = await handleRelayRequest(
    new Request('https://push.ghostgram.test/pwa/subscribe', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        subscription: {
          endpoint: 'https://web.push.apple.com/QBSecureToken999',
          keys: { p256dh: safariSub.p256dh, auth: safariSub.auth },
        },
      }),
    }),
    { store, kvEncKey }
  );
  assert.equal(goodSubRes.status, 200);
  const { pwaKey, pwaUrl, manageToken } = await goodSubRes.json();
  assert.ok(manageToken && manageToken.startsWith('ggm_'));

  const unauthorizedTest = await handleRelayRequest(
    new Request('https://push.ghostgram.test/pwa/test', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ pwaKey, manageToken: 'wrong' }),
    }),
    { store, kvEncKey }
  );
  assert.equal(unauthorizedTest.status, 403);

  const unauthorizedIcon = await handleRelayRequest(
    new Request('https://push.ghostgram.test/pwa/icon', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ pwaKey, manageToken: 'wrong', iconId: 'blue-v2' }),
    }),
    { store, kvEncKey }
  );
  assert.equal(unauthorizedIcon.status, 403);

  // 3. Block SSRF on /register (localhost / private IP / HTTP)
  const victim = await generateTestSubscriber();
  for (const badUrl of ['http://127.0.0.1:8080/hook', 'https://169.254.169.254/latest/meta-data', 'https://192.168.1.1/admin']) {
    const res = await handleRelayRequest(
      new Request('https://push.ghostgram.test/register', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          channelId: 'channel_ssrf_test_1234',
          target: 'webhook',
          targetEndpoint: badUrl,
          p256dh: victim.p256dh,
          auth: victim.auth,
        }),
      }),
      { store, kvEncKey }
    );
    assert.equal(res.status, 400, `Expected 400 for SSRF URL ${badUrl}`);
  }

  // 4. Register valid channel with KV_ENC_KEY -> privateKey is encrypted at rest, and hijack by attacker is 403
  const channelId = 'secure_channel_123456';
  const okReg = await handleRelayRequest(
    new Request('https://push.ghostgram.test/register', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        channelId,
        target: 'pwa',
        targetEndpoint: pwaUrl,
        p256dh: victim.p256dh,
        auth: victim.auth,
        privateKey: victim.privateKey,
      }),
    }),
    { store, kvEncKey }
  );
  assert.equal(okReg.status, 200);

  const storedChannel = JSON.parse(await store.get(channelId));
  assert.ok(storedChannel.privateKey.startsWith('enc:v1:'), 'privateKey must be AES-GCM encrypted in KV');
  assert.notEqual(storedChannel.privateKey, victim.privateKey);

  // Attacker with different p256dh cannot hijack channelId
  const attacker = await generateTestSubscriber();
  const hijackRes = await handleRelayRequest(
    new Request('https://push.ghostgram.test/register', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        channelId,
        target: 'pwa',
        targetEndpoint: pwaUrl,
        p256dh: attacker.p256dh,
        auth: attacker.auth,
        privateKey: attacker.privateKey,
      }),
    }),
    { store, kvEncKey }
  );
  assert.equal(hijackRes.status, 403);

  // 5. PWA preferences (/pwa/prefs) control sound and groupByChat cleanly
  const prefsRes = await handleRelayRequest(
    new Request('https://push.ghostgram.test/pwa/prefs', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ pwaKey, manageToken, sound: false, groupByChat: true }),
    }),
    { store, kvEncKey }
  );
  assert.equal(prefsRes.status, 200);
  const prefsData = await prefsRes.json();
  assert.deepEqual(prefsData.prefs, { sound: false, groupByChat: true });

  // 6. Encrypted-at-rest channel still decrypts incoming Telegram Web Push end-to-end with prefs applied
  const tgPayload = JSON.stringify({
    data: { title: 'EncryptedTest', description: 'Secret OK', custom: { from_id: '555' } },
  });
  const encryptedFromTg = await encryptWebPushAes128Gcm(tgPayload, victim.p256dh, victim.auth);
  const sent = [];
  const pushRes = await handleRelayRequest(
    new Request(`https://push.ghostgram.test/push/${channelId}`, {
      method: 'POST',
      headers: { 'Content-Encoding': 'aes128gcm' },
      body: encryptedFromTg,
    }),
    {
      store,
      kvEncKey,
      fetchImpl: async (url, init) => {
        sent.push({ url, headers: new Headers(init.headers), body: new Uint8Array(init.body) });
        return new Response(null, { status: 201 });
      },
    }
  );
  assert.equal(pushRes.status, 201);
  assert.equal(sent.length, 1);
  const decryptedAtSafari = JSON.parse(await decryptWebPushRequest(sent[0].body, sent[0].headers, safariSub));
  assert.equal(decryptedAtSafari.title, 'EncryptedTest');
  assert.equal(decryptedAtSafari.body, 'Secret OK');
  assert.equal(decryptedAtSafari.muted, true);
  assert.equal(decryptedAtSafari.groupByChat, true);
  assert.equal(decryptedAtSafari.chatKey, 'user:555');
});

test('Telegram parser eliminates duplicate sender names on video messages (round video)', () => {
  // 1-on-1 Russian template
  const dmRu = parseTelegramWebPush(JSON.stringify({
    data: {
      title: 'Аня',
      description: 'Аня отправил(а) вам видеосообщение',
      loc_key: 'MESSAGE_ROUND',
      loc_args: ['Аня'],
      custom: { from_id: '101' },
    },
  }));
  assert.equal(dmRu.title, 'Аня');
  assert.equal(dmRu.body, 'Отправил(а) вам видеосообщение');

  // 1-on-1 English template
  const dmEn = parseTelegramWebPush(JSON.stringify({
    data: {
      title: 'Anya',
      description: 'Anya sent you a video message',
      loc_key: 'MESSAGE_ROUND',
      loc_args: ['Anya'],
    },
  }));
  assert.equal(dmEn.title, 'Anya');
  assert.equal(dmEn.body, 'Sent you a video message');

  // 1-on-1 duplicated "Name: Name ..." in body
  const dmDouble = parseTelegramWebPush(JSON.stringify({
    data: {
      title: 'Аня',
      description: 'Аня: Аня отправила видеосообщение',
      loc_key: 'MESSAGE_ROUND',
    },
  }));
  assert.equal(dmDouble.title, 'Аня');
  assert.equal(dmDouble.body, 'Отправила видеосообщение');

  // 1-on-1 body identical to title -> clean fallback
  const dmIdentical = parseTelegramWebPush(JSON.stringify({
    data: {
      title: 'Аня',
      description: 'Аня',
      loc_key: 'MESSAGE_ROUND',
    },
  }));
  assert.equal(dmIdentical.title, 'Аня');
  assert.equal(dmIdentical.body, 'Видеосообщение');

  // 1-on-1 missing description, only loc_args
  const dmFallback = parseTelegramWebPush(JSON.stringify({
    data: {
      loc_key: 'MESSAGE_ROUND',
      loc_args: ['Аня'],
    },
  }));
  assert.equal(dmFallback.title, 'Аня');
  assert.equal(dmFallback.body, 'Видеосообщение');

  // Pipe-separated Telegram payload
  const dmPipe = parseTelegramWebPush(JSON.stringify({
    data: {
      loc_key: 'PUSH_MESSAGE_ROUND',
      description: 'Аня|sent you a video message',
    },
  }));
  assert.equal(dmPipe.title, 'Аня');
  assert.equal(dmPipe.body, 'sent you a video message');

  // Group chat with missing title and 2 loc_args
  const grpWithDesc = parseTelegramWebPush(JSON.stringify({
    data: {
      loc_key: 'CHAT_MESSAGE_ROUND',
      loc_args: ['Аня', 'Друзья'],
      description: 'Аня отправила видеосообщение',
    },
  }));
  assert.equal(grpWithDesc.title, 'Друзья');
  assert.equal(grpWithDesc.body, 'Аня отправила видеосообщение');

  // Group chat with no description and 2 loc_args
  const grpFallback = parseTelegramWebPush(JSON.stringify({
    data: {
      loc_key: 'CHAT_MESSAGE_ROUND',
      loc_args: ['Аня', 'Друзья'],
    },
  }));
  assert.equal(grpFallback.title, 'Друзья');
  assert.equal(grpFallback.body, 'Аня: Видеосообщение');

  // Group chat with doubled sender inside body
  const grpDouble = parseTelegramWebPush(JSON.stringify({
    data: {
      title: 'Друзья',
      loc_key: 'CHAT_MESSAGE_ROUND',
      description: 'Аня: Аня отправила видеосообщение',
    },
  }));
  assert.equal(grpDouble.title, 'Друзья');
  assert.equal(grpDouble.body, 'Аня: отправила видеосообщение');

  // Channel video message
  const chanRound = parseTelegramWebPush(JSON.stringify({
    data: {
      title: 'Новости',
      description: 'Новости опубликовал видеосообщение',
      loc_key: 'CHANNEL_MESSAGE_ROUND',
    },
  }));
  assert.equal(chanRound.title, 'Новости');
  assert.equal(chanRound.body, 'Опубликовал видеосообщение');

  // Regular text message that happens to begin with sender's own name must NOT be mangled
  const normalText = parseTelegramWebPush(JSON.stringify({
    data: {
      title: 'Аня',
      description: 'Аня дома уже',
      loc_key: 'MESSAGE_TEXT',
    },
  }));
  assert.equal(normalText.title, 'Аня');
  assert.equal(normalText.body, 'Аня дома уже');
});

test('Foreground presence suppresses pushes while app is active and resumes immediately on exit', async () => {
  const store = createMemoryStore();
  const hub = new PresenceHub();
  const presence = {
    async isActive(keysOrId) {
      const keys = Array.isArray(keysOrId) ? keysOrId : [keysOrId];
      const r = await hub.fetch(new Request(`https://presence.internal/check?keys=${encodeURIComponent(keys.join(','))}`));
      return Boolean((await r.json()).active);
    },
    async setActive(keysOrId, active, ttlSec) {
      const keys = Array.isArray(keysOrId) ? keysOrId : [keysOrId];
      const r = await hub.fetch(new Request('https://presence.internal/set', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ keys, active, ttlSec }),
      }));
      return Number((await r.json()).until || 0);
    },
  };

  const sub = await generateTestSubscriber();
  const channelId = 'fg_channel_test_01';
  const regRes = await handleRelayRequest(
    new Request('https://relay.example/register', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        channelId,
        target: 'bark',
        targetEndpoint: 'https://api.day.app/FG_KEY',
        p256dh: sub.p256dh,
        auth: sub.auth,
        privateKey: sub.privateKey,
      }),
    }),
    { store, presence }
  );
  assert.equal(regRes.status, 200);

  // Wrong auth cannot suppress another user's notifications
  const badPresence = await handleRelayRequest(
    new Request(`https://relay.example/presence/${channelId}`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ active: true, auth: 'wrong_secret' }),
    }),
    { store, presence }
  );
  assert.equal(badPresence.status, 403);

  // Mark foreground active with valid channel auth
  const fgOn = await handleRelayRequest(
    new Request(`https://relay.example/presence/${channelId}`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ active: true, ttlSec: 90, auth: sub.auth }),
    }),
    { store, presence }
  );
  assert.equal(fgOn.status, 200);
  const fgOnJson = await fgOn.json();
  assert.equal(fgOnJson.active, true);
  assert.ok(fgOnJson.until > Date.now());

  // Incoming Telegram push is silently suppressed while app is open
  const tgPayload = JSON.stringify({ data: { title: 'Test', description: 'Should be suppressed', loc_key: 'MESSAGE_TEXT' } });
  const encrypted = await encryptWebPushAes128Gcm(tgPayload, sub.p256dh, sub.auth);
  const delivered = [];
  const mockFetch = async (url, init) => {
    delivered.push(JSON.parse(init.body));
    return new Response(JSON.stringify({ code: 200 }), { status: 200 });
  };

  const suppressedRes = await handleRelayRequest(
    new Request(`https://relay.example/push/${channelId}`, {
      method: 'POST',
      headers: { 'Content-Encoding': 'aes128gcm' },
      body: encrypted,
    }),
    { store, presence, fetchImpl: mockFetch }
  );
  assert.equal(suppressedRes.status, 201);
  assert.equal(delivered.length, 0, 'Push must be suppressed while foreground is active');

  // Manual /test/:channelId still works while app is open so Settings test button works
  const testBtnRes = await handleRelayRequest(
    new Request(`https://relay.example/test/${channelId}`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ title: 'GhostGram v2', body: 'Test works' }),
    }),
    { store, presence, fetchImpl: mockFetch }
  );
  assert.equal(testBtnRes.status, 200);
  assert.equal(delivered.length, 1);

  // Mark foreground inactive (app minimized/locked) -> pushes resume immediately
  const fgOff = await handleRelayRequest(
    new Request(`https://relay.example/presence/${channelId}`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ active: false, auth: sub.auth }),
    }),
    { store, presence }
  );
  assert.equal(fgOff.status, 200);

  const encrypted2 = await encryptWebPushAes128Gcm(
    JSON.stringify({ data: { title: 'Test', description: 'Now delivered!', loc_key: 'MESSAGE_TEXT' } }),
    sub.p256dh,
    sub.auth
  );
  const resumedRes = await handleRelayRequest(
    new Request(`https://relay.example/push/${channelId}`, {
      method: 'POST',
      headers: { 'Content-Encoding': 'aes128gcm' },
      body: encrypted2,
    }),
    { store, presence, fetchImpl: mockFetch }
  );
  assert.equal(resumedRes.status, 201);
  assert.equal(delivered.length, 2);
  assert.equal(delivered[1].body, 'Now delivered!');
});
