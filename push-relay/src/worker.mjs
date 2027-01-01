import { decryptWebPushRequest, bytesToBase64Url } from './webpush-decrypt.mjs';
import { parseTelegramWebPush } from './telegram-parser.mjs';
import { deliverNotification, deliverPwaPushByKey, extractPwaKey, normalizeBarkPushUrl } from './deliver.mjs';
import { getOrCreateVapidKeys } from './vapid.mjs';
import {
  renderPwaHtml,
  renderManifest,
  renderServiceWorker,
  renderOpenRedirectHtml,
} from './pwa-ui.mjs';
import { DEFAULT_ICON_ID, getIconBytes, resolveIconId } from './pwa-icon.mjs';
import {
  HTML_CSP_HEADER,
  SECURITY_HEADERS,
  assertAllowedWebPushEndpoint,
  assertSafeExternalHttpsUrl,
  clampText,
  readBoundedBytes,
  readBoundedJson,
  sealSecretForStorage,
  timingSafeEqual,
  unsealSecretFromStorage,
} from './security.mjs';

function jsonResponse(data, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: {
      'Content-Type': 'application/json; charset=utf-8',
      'Cache-Control': 'no-store',
      ...SECURITY_HEADERS,
    },
  });
}

function htmlResponse(html, status = 200, cacheControl = 'no-cache') {
  return new Response(html, {
    status,
    headers: {
      'Content-Type': 'text/html; charset=utf-8',
      'Cache-Control': cacheControl,
      'Content-Security-Policy': HTML_CSP_HEADER,
      ...SECURITY_HEADERS,
    },
  });
}

function pngResponse(iconId) {
  return new Response(getIconBytes(iconId), {
    status: 200,
    headers: {
      'Content-Type': 'image/png',
      'Cache-Control': 'public, max-age=604800',
      ...SECURITY_HEADERS,
    },
  });
}

function isAuthorized(request, secret) {
  if (!secret) return true;
  const auth = request.headers.get('authorization') || '';
  return timingSafeEqual(auth, `Bearer ${secret}`);
}

function generateRandomToken(prefix, byteLen = 18) {
  const random = crypto.getRandomValues(new Uint8Array(byteLen));
  return `${prefix}${bytesToBase64Url(random)}`;
}

function validateChannelTarget(target, targetEndpoint, requestOrigin) {
  const t = String(target || 'pwa').toLowerCase();
  if (!['pwa', 'webpush', 'bark', 'ntfy', 'webhook'].includes(t)) {
    throw new Error('Unsupported target');
  }
  if (t === 'bark') {
    const { endpoint } = normalizeBarkPushUrl(targetEndpoint);
    assertSafeExternalHttpsUrl(endpoint, 'Bark endpoint');
    return;
  }
  if (t === 'ntfy') {
    const url = /^https?:\/\//i.test(targetEndpoint)
      ? targetEndpoint
      : `https://ntfy.sh/${targetEndpoint.replace(/^\/+/, '')}`;
    assertSafeExternalHttpsUrl(url, 'ntfy URL');
    return;
  }
  if (t === 'webhook') {
    if (requestOrigin && targetEndpoint.startsWith(`${requestOrigin}/pwa/send/`)) {
      return;
    }
    assertSafeExternalHttpsUrl(targetEndpoint, 'Webhook URL');
  }
}

function presenceKeysForChannel(channelId, channel) {
  const keys = [channelId];
  if (channel && channel.targetEndpoint) {
    const target = String(channel.target || 'pwa').toLowerCase();
    const ep = String(channel.targetEndpoint).trim();
    if (target === 'pwa' || target === 'webpush' || ep.includes('/pwa/send/')) {
      try {
        const pwaKey = extractPwaKey(ep);
        if (pwaKey) keys.push(`pwa:${pwaKey}`);
      } catch {}
    } else if (ep) {
      keys.push(`tgt:${target}:${ep}`);
    }
  }
  return keys;
}

/**
 * Durable Object that holds foreground presence timestamps per key (channelId and targetKey).
 * Backed by Durable Object SQLite storage (`ctx.storage`) + RAM cache so state survives
 * Cloudflare idle evictions and deployments, with 0 KV writes and 0ms global consistency.
 */
export class PresenceHub {
  constructor(ctx = null) {
    this.ctx = ctx;
    this.activeUntil = new Map();
  }

  prune(now) {
    if (this.activeUntil.size < 256) return;
    for (const [k, until] of this.activeUntil) {
      if (until <= now) this.activeUntil.delete(k);
    }
  }

  async readUntil(key) {
    if (this.activeUntil.has(key)) {
      return this.activeUntil.get(key) || 0;
    }
    if (this.ctx?.storage) {
      const stored = await this.ctx.storage.get(key);
      const until = typeof stored === 'number' ? stored : 0;
      if (until > 0) {
        this.activeUntil.set(key, until);
      }
      return until;
    }
    return 0;
  }

  async fetch(request) {
    const url = new URL(request.url);
    const now = Date.now();
    if (request.method === 'GET' && url.pathname === '/check') {
      const keysParam = url.searchParams.get('keys') || url.searchParams.get('channelId') || '';
      const keys = keysParam.split(',').filter(Boolean);
      let maxUntil = 0;
      for (const k of keys) {
        const until = await this.readUntil(k);
        if (until <= now) {
          if (until) {
            this.activeUntil.delete(k);
            if (this.ctx?.storage) await this.ctx.storage.delete(k);
          }
        } else if (until > maxUntil) {
          maxUntil = until;
        }
      }
      return jsonResponse({ active: maxUntil > now, until: maxUntil });
    }
    if (request.method === 'POST' && url.pathname === '/set') {
      const body = await request.json().catch(() => ({}));
      const keys = Array.isArray(body.keys)
        ? body.keys.map((k) => String(k || '')).filter(Boolean)
        : (body.channelId ? [String(body.channelId)] : []);
      if (keys.length === 0) return jsonResponse({ ok: false }, 400);
      if (body.active) {
        const ttlSec = Math.max(30, Math.min(180, Math.round(Number(body.ttlSec) || 75)));
        const until = now + ttlSec * 1000;
        const entries = {};
        for (const k of keys) {
          this.activeUntil.set(k, until);
          entries[k] = until;
        }
        if (this.ctx?.storage) {
          await this.ctx.storage.put(entries);
        }
        this.prune(now);
        return jsonResponse({ ok: true, active: true, until });
      }
      for (const k of keys) {
        this.activeUntil.delete(k);
      }
      if (this.ctx?.storage) {
        await this.ctx.storage.delete(keys);
      }
      return jsonResponse({ ok: true, active: false, until: 0 });
    }
    return jsonResponse({ ok: false }, 404);
  }
}

function createKvPresenceAdapter(store) {
  return {
    async isActive(keysOrId) {
      const keys = Array.isArray(keysOrId) ? keysOrId : [keysOrId];
      for (const id of keys) {
        const raw = await store.get(`fg:${id}`);
        if (!raw) continue;
        try {
          const parsed = JSON.parse(raw);
          if (typeof parsed?.until === 'number' && Date.now() < parsed.until) {
            return true;
          }
        } catch {}
      }
      return false;
    },
    async setActive(keysOrId, active, ttlSec) {
      const keys = Array.isArray(keysOrId) ? keysOrId : [keysOrId];
      if (active) {
        const until = Date.now() + ttlSec * 1000;
        const kvTtl = Math.max(60, ttlSec + 30);
        await Promise.all(keys.map((id) => store.put(`fg:${id}`, JSON.stringify({ until }), { expirationTtl: kvTtl })));
        return until;
      }
      await Promise.all(
        keys.map((id) =>
          typeof store.delete === 'function'
            ? store.delete(`fg:${id}`)
            : store.put(`fg:${id}`, JSON.stringify({ until: 0 }), { expirationTtl: 60 })
        )
      );
      return 0;
    },
  };
}

function createDurableObjectPresenceAdapter(namespace) {
  const stub = namespace.get(namespace.idFromName('global'));
  return {
    async isActive(keysOrId) {
      const keys = Array.isArray(keysOrId) ? keysOrId : [keysOrId];
      const res = await stub.fetch(`https://presence.internal/check?keys=${encodeURIComponent(keys.join(','))}`);
      if (!res.ok) return false;
      const data = await res.json().catch(() => null);
      return Boolean(data?.active);
    },
    async setActive(keysOrId, active, ttlSec) {
      const keys = Array.isArray(keysOrId) ? keysOrId : [keysOrId];
      const res = await stub.fetch('https://presence.internal/set', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ keys, active, ttlSec }),
      });
      const data = await res.json().catch(() => ({}));
      return Number(data?.until || 0);
    },
  };
}

/**
 * Framework-agnostic request handler shared by both Cloudflare Workers and the Node.js server.
 * `store` implements `{ get(key), put(key, value, options?), delete?(key) }`.
 */
export async function handleRelayRequest(
  request,
  {
    store,
    presence = null,
    relaySecret = '',
    kvEncKey = '',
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
  const presenceAdapter = presence || createKvPresenceAdapter(store);

  // MARK: Health & PWA static assets
  if (request.method === 'GET' && path === '/health') {
    return jsonResponse({ ok: true, service: 'ghostgram-v2-push-relay', pwa: true });
  }

  if (request.method === 'GET' && path === '/') {
    const iconId = resolveIconId(url.searchParams.get('icon'));
    return htmlResponse(renderPwaHtml(iconId), 200, 'no-cache');
  }

  if (request.method === 'GET' && path === '/manifest.webmanifest') {
    const iconId = resolveIconId(url.searchParams.get('icon'));
    return new Response(renderManifest(iconId), {
      status: 200,
      headers: {
        'Content-Type': 'application/manifest+json; charset=utf-8',
        'Cache-Control': 'no-cache',
        ...SECURITY_HEADERS,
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
        ...SECURITY_HEADERS,
      },
    });
  }

  if (request.method === 'GET' && path.startsWith('/icon/') && path.endsWith('.png')) {
    const iconId = path.slice('/icon/'.length, -'.png'.length);
    return pngResponse(iconId);
  }
  if (
    request.method === 'GET' &&
    (path === '/apple-touch-icon.png' ||
      path === '/apple-touch-icon-precomposed.png' ||
      path === '/icon-180.png' ||
      path === '/icon-192.png' ||
      path === '/icon-512.png')
  ) {
    const iconId = resolveIconId(url.searchParams.get('icon') || DEFAULT_ICON_ID);
    return pngResponse(iconId);
  }

  if (request.method === 'GET' && path === '/open') {
    const target = url.searchParams.get('to') || 'ghostgramv2://';
    const iconId = resolveIconId(url.searchParams.get('icon'));
    return htmlResponse(renderOpenRedirectHtml(target, iconId), 200, 'no-store');
  }

  // MARK: PWA Web Push subscription API
  if (request.method === 'GET' && path === '/vapid-public-key') {
    const vapidKeys = await getOrCreateVapidKeys(store, vapidEnv);
    return jsonResponse({ ok: true, publicKey: vapidKeys.publicKey });
  }

  if (request.method === 'POST' && path === '/pwa/subscribe') {
    let body;
    try {
      body = await readBoundedJson(request, 8192);
    } catch (err) {
      return jsonResponse({ ok: false, error: err.message }, err.statusCode || 400);
    }
    const sub = body?.subscription;
    if (!sub || !sub.endpoint || !sub.keys?.p256dh || !sub.keys?.auth) {
      return jsonResponse({ ok: false, error: 'Invalid PushSubscription' }, 400);
    }
    let safeEndpoint;
    try {
      safeEndpoint = assertAllowedWebPushEndpoint(sub.endpoint);
    } catch (err) {
      return jsonResponse({ ok: false, error: err.message }, 400);
    }

    const p256dh = String(sub.keys.p256dh).trim();
    const auth = String(sub.keys.auth).trim();
    if (p256dh.length < 40 || p256dh.length > 200 || auth.length < 16 || auth.length > 100) {
      return jsonResponse({ ok: false, error: 'Invalid subscription keys' }, 400);
    }

    const requestedKey = String(body.pwaKey || '').trim();
    const providedToken = String(body.manageToken || '').trim();
    let pwaKey = '';
    let manageToken = '';

    if (/^[a-zA-Z0-9_-]{8,128}$/.test(requestedKey)) {
      const existingRaw = await store.get(`pwa:${requestedKey}`);
      if (existingRaw) {
        const existing = JSON.parse(existingRaw);
        const tokenMatches = existing.manageToken && timingSafeEqual(existing.manageToken, providedToken);
        const keyMatches = existing.subscription?.keys?.p256dh && timingSafeEqual(existing.subscription.keys.p256dh, p256dh);
        if (tokenMatches || (!existing.manageToken && keyMatches)) {
          pwaKey = requestedKey;
          manageToken = existing.manageToken || generateRandomToken('ggm_', 24);
        } else {
          // Do not allow hijacking another user's pwaKey; issue a fresh key instead.
          pwaKey = generateRandomToken('ggp_', 18);
          manageToken = generateRandomToken('ggm_', 24);
        }
      } else {
        pwaKey = generateRandomToken('ggp_', 18);
        manageToken = generateRandomToken('ggm_', 24);
      }
    } else {
      pwaKey = generateRandomToken('ggp_', 18);
      manageToken = generateRandomToken('ggm_', 24);
    }

    const iconId = resolveIconId(body.iconId);
    const existingForPrefs = requestedKey && pwaKey === requestedKey
      ? await store.get(`pwa:${pwaKey}`).then((r) => (r ? JSON.parse(r) : null))
      : null;
    const prefs = existingForPrefs?.prefs || { sound: true, groupByChat: false };

    await store.put(
      `pwa:${pwaKey}`,
      JSON.stringify({
        pwaKey,
        manageToken,
        iconId,
        prefs,
        subscription: {
          endpoint: safeEndpoint,
          keys: { p256dh, auth },
        },
        updatedAt: Date.now(),
      })
    );

    const pwaUrl = `${url.origin}/pwa/send/${pwaKey}`;
    return jsonResponse({ ok: true, pwaKey, pwaUrl, manageToken, iconId, prefs });
  }

  if (request.method === 'POST' && path === '/pwa/prefs') {
    let body;
    try {
      body = await readBoundedJson(request, 4096);
    } catch (err) {
      return jsonResponse({ ok: false, error: err.message }, err.statusCode || 400);
    }
    const pwaKey = String(body?.pwaKey || '').trim();
    const providedToken = String(body?.manageToken || '').trim();
    if (!/^[a-zA-Z0-9_-]{8,128}$/.test(pwaKey)) {
      return jsonResponse({ ok: false, error: 'Invalid pwaKey' }, 400);
    }
    const raw = await store.get(`pwa:${pwaKey}`);
    if (!raw) {
      return jsonResponse({ ok: false, error: 'Subscription not found' }, 404);
    }
    const record = JSON.parse(raw);
    if (record.manageToken && !timingSafeEqual(record.manageToken, providedToken)) {
      return jsonResponse({ ok: false, error: 'Forbidden' }, 403);
    }
    const prev = record.prefs || { sound: true, groupByChat: false };
    record.prefs = {
      sound: body.sound === undefined ? prev.sound !== false : Boolean(body.sound),
      groupByChat: body.groupByChat === undefined ? Boolean(prev.groupByChat) : Boolean(body.groupByChat),
    };
    record.updatedAt = Date.now();
    await store.put(`pwa:${pwaKey}`, JSON.stringify(record));
    return jsonResponse({ ok: true, prefs: record.prefs });
  }

  if (request.method === 'POST' && path === '/pwa/icon') {
    let body;
    try {
      body = await readBoundedJson(request, 4096);
    } catch (err) {
      return jsonResponse({ ok: false, error: err.message }, err.statusCode || 400);
    }
    const pwaKey = String(body?.pwaKey || '').trim();
    const providedToken = String(body?.manageToken || '').trim();
    if (!/^[a-zA-Z0-9_-]{8,128}$/.test(pwaKey)) {
      return jsonResponse({ ok: false, error: 'Invalid pwaKey' }, 400);
    }
    const raw = await store.get(`pwa:${pwaKey}`);
    if (!raw) {
      return jsonResponse({ ok: false, error: 'Subscription not found' }, 404);
    }
    const record = JSON.parse(raw);
    if (record.manageToken && !timingSafeEqual(record.manageToken, providedToken)) {
      return jsonResponse({ ok: false, error: 'Forbidden' }, 403);
    }
    record.iconId = resolveIconId(body.iconId);
    record.updatedAt = Date.now();
    await store.put(`pwa:${pwaKey}`, JSON.stringify(record));
    return jsonResponse({ ok: true, iconId: record.iconId });
  }

  if (request.method === 'POST' && path === '/pwa/test') {
    let body;
    try {
      body = await readBoundedJson(request, 4096);
    } catch (err) {
      return jsonResponse({ ok: false, error: err.message }, err.statusCode || 400);
    }
    const pwaKey = String(body?.pwaKey || '').trim();
    const providedToken = String(body?.manageToken || '').trim();
    if (!/^[a-zA-Z0-9_-]{8,128}$/.test(pwaKey)) {
      return jsonResponse({ ok: false, error: 'Invalid pwaKey' }, 400);
    }
    const raw = await store.get(`pwa:${pwaKey}`);
    if (!raw) {
      return jsonResponse({ ok: false, error: 'Subscription not found' }, 404);
    }
    const record = JSON.parse(raw);
    if (record.manageToken && !timingSafeEqual(record.manageToken, providedToken)) {
      return jsonResponse({ ok: false, error: 'Forbidden' }, 403);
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
    if (!/^[a-zA-Z0-9_-]{16,128}$/.test(pwaKey)) {
      return jsonResponse({ ok: false, error: 'Invalid pwaKey' }, 400);
    }
    let body;
    try {
      body = await readBoundedJson(request, 8192);
    } catch (err) {
      return jsonResponse({ ok: false, error: err.message }, err.statusCode || 400);
    }
    try {
      await deliverPwaPushByKey(
        pwaKey,
        {
          title: clampText(body.title || 'GhostGram', 120),
          subtitle: clampText(body.subtitle || '', 120),
          body: clampText(body.body || 'Новое сообщение', 500),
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
      body = await readBoundedJson(request, 8192);
    } catch (err) {
      return jsonResponse({ ok: false, error: err.message }, err.statusCode || 400);
    }
    const channelId = String(body.channelId || '').trim();
    const target = String(body.target || 'pwa').toLowerCase();
    const targetEndpoint = String(body.targetEndpoint || '').trim();
    const p256dh = body.p256dh ? String(body.p256dh).trim() : '';

    if (!channelId || !/^[a-zA-Z0-9_-]{12,128}$/.test(channelId) || !targetEndpoint) {
      return jsonResponse({ ok: false, error: 'Missing valid channelId or targetEndpoint' }, 400);
    }
    try {
      validateChannelTarget(target, targetEndpoint, url.origin);
    } catch (err) {
      return jsonResponse({ ok: false, error: err.message }, 400);
    }

    // Prevent hijacking an existing channelId: require matching p256dh public key (unless RELAY_SECRET is set).
    const existingRaw = await store.get(channelId);
    if (existingRaw && !relaySecret) {
      const existing = JSON.parse(existingRaw);
      if (existing.p256dh && !timingSafeEqual(existing.p256dh, p256dh)) {
        return jsonResponse({ ok: false, error: 'Channel ownership mismatch' }, 403);
      }
    }

    const sealedPrivateKey = body.privateKey
      ? await sealSecretForStorage(String(body.privateKey), kvEncKey)
      : '';

    const hidePreview = Boolean(body.hidePreview);
    const record = {
      channelId,
      target,
      targetEndpoint,
      targetToken: body.targetToken ? String(body.targetToken).slice(0, 256) : '',
      hidePreview,
      showSenderName: body.showSenderName === undefined ? !hidePreview : Boolean(body.showSenderName),
      showMessageText: body.showMessageText === undefined ? !hidePreview : Boolean(body.showMessageText),
      includeMuted: body.includeMuted === undefined ? true : Boolean(body.includeMuted),
      p256dh,
      auth: body.auth ? String(body.auth).trim() : '',
      privateKey: sealedPrivateKey,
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
    if (!/^[a-zA-Z0-9_-]{12,128}$/.test(channelId)) {
      return jsonResponse({ ok: false, error: 'Invalid channelId' }, 400);
    }
    const raw = await store.get(channelId);
    if (!raw) {
      return jsonResponse({ ok: false, error: 'Channel not found' }, 404);
    }
    const channel = JSON.parse(raw);
    const body = await readBoundedJson(request, 4096).catch(() => ({}));
    try {
      await deliverNotification(
        channel,
        {
          title: clampText(body.title || 'GhostGram v2', 120),
          subtitle: '',
          body: clampText(body.body || 'Тестовый пуш доставлен!', 500),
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

  // Foreground presence tracking: lets GhostGram suppress external Web Push banners
  // while the app is open on screen, and immediately resume them when minimized/locked.
  if (request.method === 'POST' && path.startsWith('/presence/')) {
    const channelId = path.slice('/presence/'.length);
    if (!/^[a-zA-Z0-9_-]{12,128}$/.test(channelId)) {
      return jsonResponse({ ok: false, error: 'Invalid channelId' }, 400);
    }
    let body;
    try {
      body = await readBoundedJson(request, 2048);
    } catch (err) {
      return jsonResponse({ ok: false, error: err.message }, err.statusCode || 400);
    }
    const raw = await store.get(channelId);
    if (!raw) {
      return jsonResponse({ ok: false, error: 'Channel not found' }, 404);
    }
    const channel = JSON.parse(raw);
    const secretOk = Boolean(relaySecret) && isAuthorized(request, relaySecret);
    const providedAuth = String(body?.auth || '').trim();
    const providedPub = String(body?.p256dh || '').trim();
    const authOk = Boolean(channel.auth) && Boolean(providedAuth) && timingSafeEqual(channel.auth, providedAuth);
    const pubOk = Boolean(channel.p256dh) && Boolean(providedPub) && timingSafeEqual(channel.p256dh, providedPub);
    if (!secretOk && !authOk && !pubOk) {
      return jsonResponse({ ok: false, error: 'Forbidden' }, 403);
    }

    const active = Boolean(body?.active);
    const ttlSec = Math.max(30, Math.min(180, Math.round(Number(body?.ttlSec) || 75)));
    const pKeys = presenceKeysForChannel(channelId, channel);
    try {
      const until = await presenceAdapter.setActive(pKeys, active, ttlSec);
      console.log(`[presence] ch=${channelId.slice(0, 8)} tgt=${(pKeys[1] || '').slice(0, 12)} active=${active} ttl=${ttlSec}`);
      return jsonResponse({ ok: true, active, until });
    } catch (err) {
      return jsonResponse({ ok: false, error: String(err.message || err) }, 500);
    }
  }

  if (request.method === 'POST' && path.startsWith('/push/')) {
    const channelId = path.slice('/push/'.length);
    if (!/^[a-zA-Z0-9_-]{12,128}$/.test(channelId)) {
      return new Response('Invalid channel', { status: 400, headers: SECURITY_HEADERS });
    }
    const raw = await store.get(channelId);
    if (!raw) {
      return new Response('Channel not found', { status: 410, headers: SECURITY_HEADERS });
    }
    const channel = JSON.parse(raw);
    const pKeys = presenceKeysForChannel(channelId, channel);
    const isForeground = await presenceAdapter.isActive(pKeys).catch(() => false);
    if (isForeground) {
      console.log(`[push] ch=${channelId.slice(0, 8)} tgt=${(pKeys[1] || '').slice(0, 12)} fg=true suppressed`);
      return new Response(null, { status: 201, headers: SECURITY_HEADERS });
    }
    let bodyBytes;
    try {
      bodyBytes = await readBoundedBytes(request, 32768);
    } catch (err) {
      return new Response(err.message, { status: err.statusCode || 413, headers: SECURITY_HEADERS });
    }

    let decryptedText = null;
    try {
      const runtimeChannel = {
        ...channel,
        privateKey: await unsealSecretFromStorage(channel.privateKey, kvEncKey),
      };
      decryptedText = await decryptWebPushRequest(bodyBytes, request.headers, runtimeChannel);
    } catch {
      decryptedText = null;
    }

    let tgLagSec = null;
    if (decryptedText) {
      try {
        const parsedRaw = JSON.parse(decryptedText);
        const ts = Number(parsedRaw?.date || parsedRaw?.data?.date || 0);
        if (ts > 1700000000) {
          tgLagSec = Math.round(Date.now() / 1000 - ts);
        }
      } catch {}
    }

    const notification = parseTelegramWebPush(decryptedText, {
      hidePreview: channel.hidePreview,
      showSenderName: channel.showSenderName,
      showMessageText: channel.showMessageText,
      includeMuted: channel.includeMuted,
    });

    if (notification.silentDrop) {
      return new Response(null, { status: 201, headers: SECURITY_HEADERS });
    }

    const deliverStart = Date.now();
    try {
      await deliverNotification(channel, notification, fetchImpl, deliveryRuntime);
      const deliverMs = Date.now() - deliverStart;
      console.log(`[push] ch=${channelId.slice(0, 8)} tgt=${(pKeys[1] || '').slice(0, 12)} fg=false delivered ms=${deliverMs} tgLag=${tgLagSec === null ? 'na' : tgLagSec + 's'}`);
      return new Response(null, { status: 201, headers: SECURITY_HEADERS });
    } catch (err) {
      const status = err?.expired ? 410 : 502;
      console.log(`[push] ch=${channelId.slice(0, 8)} err=${status} msg=${String(err?.message || err).slice(0, 80)}`);
      return jsonResponse({ ok: false, error: String(err.message || err) }, status);
    }
  }

  return jsonResponse({ ok: false, error: 'Not found' }, 404);
}

export default {
  async fetch(request, env) {
    const presence = env.PRESENCE ? createDurableObjectPresenceAdapter(env.PRESENCE) : null;
    return handleRelayRequest(request, {
      store: env.CHANNELS,
      presence,
      relaySecret: env.RELAY_SECRET || '',
      kvEncKey: env.KV_ENC_KEY || '',
      vapidPublicKey: env.VAPID_PUBLIC_KEY || '',
      vapidPrivateKey: env.VAPID_PRIVATE_KEY || '',
      vapidSubject: env.VAPID_SUBJECT || 'mailto:push@ghostgram.app',
    });
  },
};
