// Delivers parsed notifications to GhostGram Push PWA (Web Push + VAPID), Bark, ntfy, or a custom webhook.
import { getOrCreateVapidKeys, sendWebPushToSubscription } from './vapid.mjs';
import { resolveIconId } from './pwa-icon.mjs';

export function extractPwaKey(targetEndpoint) {
  const trimmed = String(targetEndpoint || '').trim().replace(/\/+$/, '');
  if (!trimmed) {
    throw new Error('PWA targetEndpoint is empty');
  }
  if (/^https?:\/\//i.test(trimmed)) {
    const url = new URL(trimmed);
    const parts = url.pathname.split('/').filter(Boolean);
    const sendIdx = parts.indexOf('send');
    if (sendIdx >= 0 && parts[sendIdx + 1]) {
      return parts[sendIdx + 1];
    }
    if (parts.length >= 2 && parts[0] === 'pwa') {
      return parts[1];
    }
    if (parts.length >= 1) {
      return parts[parts.length - 1];
    }
  }
  return trimmed;
}

export function normalizeBarkPushUrl(targetEndpoint) {
  const trimmed = String(targetEndpoint || '').trim().replace(/\/+$/, '');
  if (!trimmed) {
    throw new Error('Bark targetEndpoint is empty');
  }
  // User pasted full Bark URL like https://api.day.app/DEVICE_KEY
  if (/^https?:\/\//i.test(trimmed)) {
    const url = new URL(trimmed);
    const parts = url.pathname.split('/').filter(Boolean);
    if (parts.length === 1 && parts[0] !== 'push') {
      return {
        endpoint: `${url.origin}/push`,
        deviceKey: parts[0],
      };
    }
    return {
      endpoint: trimmed.endsWith('/push') ? trimmed : `${trimmed}/push`,
      deviceKey: null,
    };
  }
  // User pasted only the Bark device key
  return {
    endpoint: 'https://api.day.app/push',
    deviceKey: trimmed,
  };
}

export async function deliverPwaPushByKey(pwaKey, notification, { store, vapidEnv = {}, vapidSubject, fetchImpl = fetch }) {
  if (!store) {
    throw new Error('PWA delivery requires a store');
  }
  const raw = await store.get(`pwa:${pwaKey}`);
  if (!raw) {
    const err = new Error('PWA device subscription not found');
    err.statusCode = 404;
    throw err;
  }
  const record = JSON.parse(raw);
  const iconId = resolveIconId(record.iconId);
  const vapidKeys = await getOrCreateVapidKeys(store, vapidEnv);
  await sendWebPushToSubscription(
    record.subscription,
    {
      title: notification.title || 'GhostGram',
      subtitle: notification.subtitle || '',
      body: notification.body || 'Новое сообщение',
      deepLink: notification.deepLink || 'ghostgramv2://',
      muted: Boolean(notification.muted),
      icon: `/icon/${iconId}.png`,
    },
    vapidKeys,
    fetchImpl,
    {
      subject: vapidSubject,
      muted: Boolean(notification.muted),
    }
  );
  return { ok: true, provider: 'pwa' };
}

export async function deliverNotification(channel, notification, fetchImpl = fetch, runtime = {}) {
  const target = (channel.target || 'bark').toLowerCase();

  if (target === 'pwa' || target === 'webpush') {
    const pwaKey = extractPwaKey(channel.targetEndpoint);
    return deliverPwaPushByKey(pwaKey, notification, {
      store: runtime.store,
      vapidEnv: runtime.vapidEnv,
      vapidSubject: runtime.vapidSubject,
      fetchImpl,
    });
  }

  if (target === 'bark') {
    const { endpoint, deviceKey } = normalizeBarkPushUrl(channel.targetEndpoint);
    const payload = {
      title: notification.title || 'GhostGram',
      body: notification.body || 'Новое сообщение',
      group: 'GhostGram',
      level: notification.muted ? 'passive' : 'timeSensitive',
      url: notification.deepLink || 'ghostgramv2://',
      isArchive: 1,
    };
    if (deviceKey) {
      payload.device_key = deviceKey;
    }
    if (notification.subtitle) {
      payload.subtitle = notification.subtitle;
    }
    if (channel.targetToken) {
      payload.sound = channel.targetToken;
    }

    const res = await fetchImpl(endpoint, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json; charset=utf-8' },
      body: JSON.stringify(payload),
    });
    if (!res.ok) {
      const text = await res.text().catch(() => '');
      throw new Error(`Bark returned HTTP ${res.status}: ${text}`);
    }
    return { ok: true, provider: 'bark' };
  }

  if (target === 'ntfy') {
    let url = String(channel.targetEndpoint || '').trim();
    if (!/^https?:\/\//i.test(url)) {
      url = `https://ntfy.sh/${url.replace(/^\/+/, '')}`;
    }
    const headers = {
      Title: notification.title || 'GhostGram',
      Click: notification.deepLink || 'ghostgramv2://',
      Priority: notification.muted ? 'low' : 'high',
      Tags: 'speech_balloon',
    };
    if (channel.targetToken) {
      headers.Authorization = `Bearer ${channel.targetToken}`;
    }
    const res = await fetchImpl(url, {
      method: 'POST',
      headers,
      body: notification.body || 'Новое сообщение',
    });
    if (!res.ok) {
      const text = await res.text().catch(() => '');
      throw new Error(`ntfy returned HTTP ${res.status}: ${text}`);
    }
    return { ok: true, provider: 'ntfy' };
  }

  if (target === 'webhook') {
    const url = String(channel.targetEndpoint || '').trim();
    // Shortcut: if webhook points to our own /pwa/send/:pwaKey, deliver directly without self-fetch.
    if (runtime.store && /\/pwa\/send\/([a-zA-Z0-9_-]{8,128})\/?$/i.test(url)) {
      const match = url.match(/\/pwa\/send\/([a-zA-Z0-9_-]{8,128})\/?$/i);
      if (match && match[1]) {
        const existing = await runtime.store.get(`pwa:${match[1]}`);
        if (existing) {
          return deliverPwaPushByKey(match[1], notification, {
            store: runtime.store,
            vapidEnv: runtime.vapidEnv,
            vapidSubject: runtime.vapidSubject,
            fetchImpl,
          });
        }
      }
    }

    const headers = { 'Content-Type': 'application/json; charset=utf-8' };
    if (channel.targetToken) {
      headers.Authorization = `Bearer ${channel.targetToken}`;
    }
    const res = await fetchImpl(url, {
      method: 'POST',
      headers,
      body: JSON.stringify({
        title: notification.title,
        subtitle: notification.subtitle,
        body: notification.body,
        deepLink: notification.deepLink,
        muted: notification.muted,
        timestamp: Date.now(),
      }),
    });
    if (!res.ok) {
      const text = await res.text().catch(() => '');
      throw new Error(`Webhook returned HTTP ${res.status}: ${text}`);
    }
    return { ok: true, provider: 'webhook' };
  }

  throw new Error(`Unsupported delivery target: ${target}`);
}
