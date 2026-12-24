import { decryptWebPushRequest } from './webpush-decrypt.mjs';
import { parseTelegramWebPush } from './telegram-parser.mjs';
import { deliverNotification } from './deliver.mjs';

function jsonResponse(data, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: { 'Content-Type': 'application/json; charset=utf-8' },
  });
}

function isAuthorized(request, secret) {
  if (!secret) return true;
  const auth = request.headers.get('authorization') || '';
  return auth === `Bearer ${secret}`;
}

/**
 * Framework-agnostic request handler shared by both Cloudflare Workers and the Node.js server.
 * `store` implements `{ get(key), put(key, value) }`.
 */
export async function handleRelayRequest(request, { store, relaySecret = '', fetchImpl = fetch }) {
  const url = new URL(request.url);
  const path = url.pathname.replace(/\/+$/, '') || '/';

  if (request.method === 'GET' && (path === '/' || path === '/health')) {
    return jsonResponse({ ok: true, service: 'ghostgram-v2-push-relay' });
  }

  // POST /register — saves channel configuration from GhostGram v2 iOS app.
  if (request.method === 'POST' && path === '/register') {
    if (!isAuthorized(request, relaySecret)) {
      return jsonResponse({ ok: false, error: 'Unauthorized' }, 401);
    }
    let body;
    try {
      body = await request.json();
    } catch {
      return jsonResponse({ ok: false, error: 'Invalid JSON' }, 400);
    }
    const channelId = String(body.channelId || '').trim();
    const targetEndpoint = String(body.targetEndpoint || '').trim();
    if (!channelId || !/^[a-zA-Z0-9_-]{8,128}$/.test(channelId) || !targetEndpoint) {
      return jsonResponse({ ok: false, error: 'Missing valid channelId or targetEndpoint' }, 400);
    }

    const record = {
      channelId,
      target: String(body.target || 'bark').toLowerCase(),
      targetEndpoint,
      targetToken: body.targetToken ? String(body.targetToken) : '',
      hidePreview: Boolean(body.hidePreview),
      p256dh: body.p256dh ? String(body.p256dh) : '',
      auth: body.auth ? String(body.auth) : '',
      privateKey: body.privateKey ? String(body.privateKey) : '',
      updatedAt: Date.now(),
    };
    await store.put(channelId, JSON.stringify(record));
    return jsonResponse({ ok: true, channelId });
  }

  // POST /test/:channelId — sends a test notification immediately.
  if (request.method === 'POST' && path.startsWith('/test/')) {
    if (!isAuthorized(request, relaySecret)) {
      return jsonResponse({ ok: false, error: 'Unauthorized' }, 401);
    }
    const channelId = path.slice('/test/'.length);
    const raw = await store.get(channelId);
    if (!raw) {
      return jsonResponse({ ok: false, error: 'Channel not found' }, 404);
    }
    const channel = JSON.parse(raw);
    const body = await request.json().catch(() => ({}));
    try {
      await deliverNotification(
        channel,
        {
          title: body.title || 'GhostGram v2',
          subtitle: '',
          body: body.body || 'Тестовый пуш доставлен!',
          deepLink: 'tg://',
          muted: false,
        },
        fetchImpl
      );
      return jsonResponse({ ok: true });
    } catch (err) {
      return jsonResponse({ ok: false, error: String(err.message || err) }, 502);
    }
  }

  // POST /push/:channelId — Telegram Web Push (token_type = 10) endpoint.
  if (request.method === 'POST' && path.startsWith('/push/')) {
    const channelId = path.slice('/push/'.length);
    const raw = await store.get(channelId);
    if (!raw) {
      // Returning 410 Gone tells Telegram to unregister an orphaned subscription.
      return new Response('Channel not found', { status: 410 });
    }
    const channel = JSON.parse(raw);
    const bodyBytes = new Uint8Array(await request.arrayBuffer());

    let decryptedText = null;
    try {
      decryptedText = await decryptWebPushRequest(bodyBytes, request.headers, channel);
    } catch {
      // If decryption fails (e.g. key rotation or zero-knowledge mode), fall back to generic alert.
      decryptedText = null;
    }

    const notification = parseTelegramWebPush(decryptedText, {
      hidePreview: channel.hidePreview,
    });

    if (notification.silentDrop) {
      return new Response(null, { status: 201 });
    }

    try {
      await deliverNotification(channel, notification, fetchImpl);
      return new Response(null, { status: 201 });
    } catch (err) {
      return jsonResponse({ ok: false, error: String(err.message || err) }, 502);
    }
  }

  return jsonResponse({ ok: false, error: 'Not found' }, 404);
}

export default {
  async fetch(request, env) {
    return handleRelayRequest(request, {
      store: env.CHANNELS,
      relaySecret: env.RELAY_SECRET || '',
    });
  },
};
