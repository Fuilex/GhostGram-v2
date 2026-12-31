import { decryptWebPushRequest, bytesToBase64Url } from './webpush-decrypt.mjs';
import { parseTelegramWebPush } from './telegram-parser.mjs';
import { deliverNotification, deliverPwaPushByKey } from './deliver.mjs';
import { getOrCreateVapidKeys } from './vapid.mjs';
import {
  renderPwaHtml,
  renderManifest,
  renderServiceWorker,
  renderOpenRedirectHtml,
} from './pwa-ui.mjs';
import { DEFAULT_ICON_ID, getIconBytes, resolveIconId } from './pwa-icon.mjs';

function jsonResponse(data, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: { 'Content-Type': 'application/json; charset=utf-8' },
  });
}

function pngResponse(iconId) {
  return new Response(getIconBytes(iconId), {
    status: 200,
    headers: {
      'Content-Type': 'image/png',
      'Cache-Control': 'public, max-age=604800',
    },
  });
}

function isAuthorized(request, secret) {
  if (!secret) return true;
  const auth = request.headers.get('authorization') || '';
  return auth === `Bearer ${secret}`;
}

function generatePwaKey() {
  const random = crypto.getRandomValues(new Uint8Array(18));
  return `ggp_${bytesToBase64Url(random)}`;
}

/**
 * Framework-agnostic request handler shared by both Cloudflare Workers and the Node.js server.
 * `store` implements `{ get(key), put(key, value) }`.
 */
export async function handleRelayRequest(
  request,
  {
    store,
    relaySecret = '',
    vapidPublicKey = '',
    vapidPrivateKey = '',
    vapidSubject = 'mailto:push@ghostgram.app',
    fetchImpl = fetch,
  }
) {
  const url = new URL(request.url);
  const path = url.pathname.replace(/\/+$/, '') || '/';
  const vapidEnv = { publicKey: vapidPublicKey, privateKey: vapidPrivateKey };
  const deliveryRuntime = { store, vapidEnv, vapidSubject };

  // MARK: Health & PWA static assets
  if (request.method === 'GET' && path === '/health') {
    return jsonResponse({ ok: true, service: 'ghostgram-v2-push-relay', pwa: true });
  }

  if (request.method === 'GET' && path === '/') {
    const iconId = resolveIconId(url.searchParams.get('icon'));
    return new Response(renderPwaHtml(iconId), {
      status: 200,
      headers: {
        'Content-Type': 'text/html; charset=utf-8',
        'Cache-Control': 'no-cache',
      },
    });
  }

  if (request.method === 'GET' && path === '/manifest.webmanifest') {
    const iconId = resolveIconId(url.searchParams.get('icon'));
    return new Response(renderManifest(iconId), {
      status: 200,
      headers: {
        'Content-Type': 'application/manifest+json; charset=utf-8',
        'Cache-Control': 'no-cache',
      },
    });
  }

  if (request.method === 'GET' && path === '/sw.js') {
    return new Response(renderServiceWorker(), {
      status: 200,
      headers: {
        'Content-Type': 'application/javascript; charset=utf-8',
        'Service-Worker-Allowed': '/',
        'Cache-Control': 'no-cache',
      },
    });
  }

  if (request.method === 'GET' && path.startsWith('/icon/') && path.endsWith('.png')) {
    const iconId = path.slice('/icon/'.length, -'.png'.length);
    return pngResponse(iconId);
  }
  if (request.method === 'GET' && (path === '/apple-touch-icon.png' || path === '/apple-touch-icon-precomposed.png' || path === '/icon-180.png' || path === '/icon-192.png' || path === '/icon-512.png')) {
    const iconId = resolveIconId(url.searchParams.get('icon') || DEFAULT_ICON_ID);
    return pngResponse(iconId);
  }

  if (request.method === 'GET' && path === '/open') {
    const target = url.searchParams.get('to') || 'ghostgramv2://';
    const iconId = resolveIconId(url.searchParams.get('icon'));
    return new Response(renderOpenRedirectHtml(target, iconId), {
      status: 200,
      headers: {
        'Content-Type': 'text/html; charset=utf-8',
        'Cache-Control': 'no-store',
      },
    });
  }

  // MARK: PWA Web Push subscription API
  if (request.method === 'GET' && path === '/vapid-public-key') {
    const vapidKeys = await getOrCreateVapidKeys(store, vapidEnv);
    return jsonResponse({ ok: true, publicKey: vapidKeys.publicKey });
  }

  if (request.method === 'POST' && path === '/pwa/subscribe') {
    let body;
    try {
      body = await request.json();
    } catch {
      return jsonResponse({ ok: false, error: 'Invalid JSON' }, 400);
    }
    const sub = body?.subscription;
    if (!sub || !sub.endpoint || !sub.keys?.p256dh || !sub.keys?.auth) {
      return jsonResponse({ ok: false, error: 'Invalid PushSubscription' }, 400);
    }
    const requestedKey = String(body.pwaKey || '').trim();
    const pwaKey = /^[a-zA-Z0-9_-]{8,128}$/.test(requestedKey) ? requestedKey : generatePwaKey();
    const iconId = resolveIconId(body.iconId);

    await store.put(
      `pwa:${pwaKey}`,
      JSON.stringify({
        pwaKey,
        iconId,
        subscription: {
          endpoint: String(sub.endpoint),
          keys: {
            p256dh: String(sub.keys.p256dh),
            auth: String(sub.keys.auth),
          },
        },
        updatedAt: Date.now(),
      })
    );

    const pwaUrl = `${url.origin}/pwa/send/${pwaKey}`;
    return jsonResponse({ ok: true, pwaKey, pwaUrl, iconId });
  }

  if (request.method === 'POST' && path === '/pwa/icon') {
    let body;
    try {
      body = await request.json();
    } catch {
      return jsonResponse({ ok: false, error: 'Invalid JSON' }, 400);
    }
    const pwaKey = String(body?.pwaKey || '').trim();
    if (!/^[a-zA-Z0-9_-]{8,128}$/.test(pwaKey)) {
      return jsonResponse({ ok: false, error: 'Invalid pwaKey' }, 400);
    }
    const raw = await store.get(`pwa:${pwaKey}`);
    if (!raw) {
      return jsonResponse({ ok: false, error: 'Subscription not found' }, 404);
    }
    const record = JSON.parse(raw);
    record.iconId = resolveIconId(body.iconId);
    record.updatedAt = Date.now();
    await store.put(`pwa:${pwaKey}`, JSON.stringify(record));
    return jsonResponse({ ok: true, iconId: record.iconId });
  }

  if (request.method === 'POST' && path === '/pwa/test') {
    let body;
    try {
      body = await request.json();
    } catch {
      return jsonResponse({ ok: false, error: 'Invalid JSON' }, 400);
    }
    const pwaKey = String(body?.pwaKey || '').trim();
    if (!/^[a-zA-Z0-9_-]{8,128}$/.test(pwaKey)) {
      return jsonResponse({ ok: false, error: 'Invalid pwaKey' }, 400);
    }
    try {
      await deliverPwaPushByKey(
        pwaKey,
        {
          title: 'GhostGram',
          subtitle: '',
          body: 'Тестовое уведомление GhostGram Push доставлено',
          deepLink: 'ghostgramv2://',
          muted: false,
        },
        { store, vapidEnv, vapidSubject, fetchImpl }
      );
      return jsonResponse({ ok: true });
    } catch (err) {
      return jsonResponse({ ok: false, error: String(err.message || err) }, err.statusCode || 502);
    }
  }

  // POST /pwa/send/:pwaKey — compatible with GhostGram Build 21's Webhook delivery target
  if (request.method === 'POST' && path.startsWith('/pwa/send/')) {
    const pwaKey = path.slice('/pwa/send/'.length);
    if (!/^[a-zA-Z0-9_-]{8,128}$/.test(pwaKey)) {
      return jsonResponse({ ok: false, error: 'Invalid pwaKey' }, 400);
    }
    const body = await request.json().catch(() => ({}));
    try {
      await deliverPwaPushByKey(
        pwaKey,
        {
          title: body.title || 'GhostGram',
          subtitle: body.subtitle || '',
          body: body.body || 'Новое сообщение',
          deepLink: body.deepLink || 'ghostgramv2://',
          muted: Boolean(body.muted),
        },
        { store, vapidEnv, vapidSubject, fetchImpl }
      );
      return jsonResponse({ ok: true });
    } catch (err) {
      return jsonResponse({ ok: false, error: String(err.message || err) }, err.statusCode || 502);
    }
  }

  // MARK: GhostGram Telegram Web Push (token_type = 10) Relay API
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
      target: String(body.target || 'pwa').toLowerCase(),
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
          deepLink: 'ghostgramv2://',
          muted: false,
        },
        fetchImpl,
        deliveryRuntime
      );
      return jsonResponse({ ok: true });
    } catch (err) {
      return jsonResponse({ ok: false, error: String(err.message || err) }, 502);
    }
  }

  if (request.method === 'POST' && path.startsWith('/push/')) {
    const channelId = path.slice('/push/'.length);
    const raw = await store.get(channelId);
    if (!raw) {
      return new Response('Channel not found', { status: 410 });
    }
    const channel = JSON.parse(raw);
    const bodyBytes = new Uint8Array(await request.arrayBuffer());

    let decryptedText = null;
    try {
      decryptedText = await decryptWebPushRequest(bodyBytes, request.headers, channel);
    } catch {
      decryptedText = null;
    }

    const notification = parseTelegramWebPush(decryptedText, {
      hidePreview: channel.hidePreview,
    });

    if (notification.silentDrop) {
      return new Response(null, { status: 201 });
    }

    try {
      await deliverNotification(channel, notification, fetchImpl, deliveryRuntime);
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
      vapidPublicKey: env.VAPID_PUBLIC_KEY || '',
      vapidPrivateKey: env.VAPID_PRIVATE_KEY || '',
      vapidSubject: env.VAPID_SUBJECT || 'mailto:push@ghostgram.app',
    });
  },
};
