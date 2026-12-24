import test from 'node:test';
import assert from 'node:assert/strict';
import {
  bytesToBase64Url,
  encryptWebPushAes128Gcm,
} from '../src/webpush-decrypt.mjs';
import { parseTelegramWebPush, buildTelegramDeepLink } from '../src/telegram-parser.mjs';
import { normalizeBarkPushUrl } from '../src/deliver.mjs';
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

test('RFC 8291 end-to-end Web Push decrypt and Bark delivery', async () => {
  const store = createMemoryStore();
  const sub = await generateTestSubscriber();
  const channelId = 'testchannel12345';

  // 1. Register channel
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

  // 2. Simulate Telegram sending encrypted RFC 8291 Web Push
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
  assert.equal(delivered[0].body.url, 'tg://openmessage?user_id=12345678');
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
  assert.equal(hidden.deepLink, 'tg://openmessage?chat_id=42');
});

test('Deep link builder and Bark URL normalizer', () => {
  assert.equal(buildTelegramDeepLink({ channel_id: '100999', msg_id: '55' }), 'tg://privatepost?channel=100999&post=55');
  assert.deepEqual(normalizeBarkPushUrl('ABC123'), { endpoint: 'https://api.day.app/push', deviceKey: 'ABC123' });
  assert.deepEqual(normalizeBarkPushUrl('https://bark.myhost.com/XYZ999/'), {
    endpoint: 'https://bark.myhost.com/push',
    deviceKey: 'XYZ999',
  });
});
