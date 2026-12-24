// Delivers parsed notifications to Bark (iOS App Store), ntfy, or a custom webhook.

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

export async function deliverNotification(channel, notification, fetchImpl = fetch) {
  const target = (channel.target || 'bark').toLowerCase();

  if (target === 'bark') {
    const { endpoint, deviceKey } = normalizeBarkPushUrl(channel.targetEndpoint);
    const payload = {
      title: notification.title || 'GhostGram',
      body: notification.body || 'Новое сообщение',
      group: 'GhostGram',
      level: notification.muted ? 'passive' : 'timeSensitive',
      url: notification.deepLink || 'tg://',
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
      Click: notification.deepLink || 'tg://',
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
