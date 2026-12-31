// Self-contained GhostGram Push PWA (Apple Liquid Glass + OLED Black UI, multi-icon picker with
// live iOS notification preview, 1-tap GhostGram pairing, per-chat grouping & sound toggles,
// manifest, Service Worker, and instant deep-link launcher).
import { DEFAULT_ICON_ID, PWA_ICON_LIST, resolveIconId } from './pwa-icon.mjs';

export function renderManifest(rawIconId) {
  const iconId = resolveIconId(rawIconId);
  const iconUrl = `/icon/${iconId}.png`;
  return JSON.stringify(
    {
      name: 'GhostGram',
      short_name: 'GhostGram',
      description: 'GhostGram v2 Push Notifications',
      start_url: `/?icon=${iconId}`,
      scope: '/',
      display: 'standalone',
      orientation: 'portrait',
      background_color: '#000000',
      theme_color: '#000000',
      icons: [
        { src: iconUrl, sizes: '180x180', type: 'image/png', purpose: 'any' },
      ],
    },
    null,
    2
  );
}

export function renderServiceWorker() {
  return `// GhostGram v2 Push PWA Service Worker
self.addEventListener('install', (event) => {
  self.skipWaiting();
});

self.addEventListener('activate', (event) => {
  event.waitUntil(self.clients.claim());
});

self.addEventListener('push', (event) => {
  let payload = {
    title: 'GhostGram',
    body: 'Новое сообщение',
    deepLink: 'ghostgramv2://',
    chatKey: '',
    groupByChat: false,
    muted: false,
    icon: '/icon/${DEFAULT_ICON_ID}.png',
  };

  if (event.data) {
    try {
      const parsed = event.data.json();
      if (parsed && typeof parsed === 'object') {
        payload = Object.assign(payload, parsed);
      }
    } catch {
      try {
        const text = event.data.text();
        if (text) payload.body = text;
      } catch {}
    }
  }

  const title = payload.subtitle ? payload.title + ' (' + payload.subtitle + ')' : (payload.title || 'GhostGram');
  const iconPath = payload.icon || '/icon/${DEFAULT_ICON_ID}.png';
  const options = {
    body: payload.body || 'Новое сообщение',
    icon: iconPath,
    badge: iconPath,
    silent: Boolean(payload.muted),
    data: {
      deepLink: payload.deepLink || 'ghostgramv2://',
      chatKey: payload.chatKey || '',
    },
  };
  if (payload.groupByChat && payload.chatKey) {
    options.tag = 'gg-' + payload.chatKey;
    options.renotify = !payload.muted;
  }

  event.waitUntil(
    self.registration.showNotification(title, options).then(() => {
      if (self.navigator && typeof self.navigator.setAppBadge === 'function') {
        return self.navigator.setAppBadge().catch(() => {});
      }
    })
  );
});

self.addEventListener('notificationclick', (event) => {
  event.notification.close();
  const data = event.notification.data || {};
  const deepLink = data.deepLink || 'ghostgramv2://';
  const chatKey = data.chatKey || '';
  const openUrl = '/open?to=' + encodeURIComponent(deepLink);

  event.waitUntil(
    (async () => {
      if (self.navigator && typeof self.navigator.clearAppBadge === 'function') {
        self.navigator.clearAppBadge().catch(() => {});
      }
      // Clear all delivered notifications for the same chat when the user taps one
      try {
        const list = await self.registration.getNotifications();
        for (const n of list) {
          const nd = n.data || {};
          const sameChat = chatKey && nd.chatKey === chatKey;
          const sameLink = deepLink && deepLink !== 'ghostgramv2://' && nd.deepLink === deepLink;
          if (sameChat || sameLink) {
            n.close();
          }
        }
      } catch {}
      const allClients = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
      for (const client of allClients) {
        try {
          if ('focus' in client) await client.focus();
          client.postMessage({ type: 'gg-open', url: deepLink });
          return;
        } catch {}
      }
      if (self.clients.openWindow) {
        return self.clients.openWindow(openUrl);
      }
    })()
  );
});
`;
}

function escapeHtml(str) {
  return String(str || '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

export function sanitizeTelegramDeepLink(raw) {
  const candidate = String(raw || '').trim();
  if (/^tg:\/\//i.test(candidate)) {
    return 'ghostgramv2://' + candidate.slice(5);
  }
  if (/^(ghostgramv2|ghostgram|gg):\/\//i.test(candidate)) {
    return candidate;
  }
  return 'ghostgramv2://';
}

export function renderOpenRedirectHtml(rawDeepLink, rawIconId) {
  const deepLink = sanitizeTelegramDeepLink(rawDeepLink);
  const iconId = resolveIconId(rawIconId);
  const safeHref = escapeHtml(deepLink);
  const safeJson = JSON.stringify(deepLink);
  return `<!doctype html>
<html lang="ru">
<head>
  <meta charset="utf-8">
  <script>window.location.replace(${safeJson});</script>
  <meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
  <meta name="theme-color" content="#000000">
  <meta name="apple-mobile-web-app-capable" content="yes">
  <meta name="apple-mobile-web-app-status-bar-style" content="black-translucent">
  <title>GhostGram</title>
  <style>
    * { box-sizing: border-box; -webkit-tap-highlight-color: transparent; }
    html, body {
      margin: 0; padding: 0; width: 100%; height: 100%;
      background: #000; color: #fff;
      font-family: -apple-system, BlinkMacSystemFont, "SF Pro Display", sans-serif;
      display: flex; align-items: center; justify-content: center;
    }
    .card {
      width: min(320px, 86vw);
      padding: 24px 20px;
      border-radius: 26px;
      background: rgba(255,255,255,0.07);
      border: 1px solid rgba(255,255,255,0.14);
      text-align: center;
      opacity: 0;
      transition: opacity 0.2s ease;
    }
    .card.visible { opacity: 1; }
    .icon { width: 58px; height: 58px; border-radius: 15px; margin-bottom: 12px; }
    .btn {
      display: block; width: 100%; padding: 14px 18px; border-radius: 16px;
      background: #fff; color: #000; text-decoration: none;
      font-size: 16px; font-weight: 600; margin-bottom: 10px;
    }
    .back {
      display: inline-block; margin-top: 4px; color: rgba(255,255,255,0.55);
      font-size: 13px; text-decoration: none;
    }
  </style>
</head>
<body>
  <div class="card" id="fallbackCard">
    <img class="icon" src="/icon/${iconId}.png" alt="GhostGram">
    <a class="btn" id="openBtn" href="${safeHref}">Открыть GhostGram</a>
    <a class="back" href="/">Назад</a>
  </div>
  <script>
    (function () {
      if (!/^ru|uk|be/i.test(navigator.language || '')) {
        document.getElementById('openBtn').textContent = 'Open GhostGram';
        document.querySelector('.back').textContent = 'Back';
      }
      setTimeout(function () {
        document.getElementById('fallbackCard').classList.add('visible');
      }, 900);
    })();
  </script>
</body>
</html>`;
}

export function renderPwaHtml(rawIconId) {
  const initialIcon = resolveIconId(rawIconId);
  const iconsJson = JSON.stringify(PWA_ICON_LIST);
  return `<!doctype html>
<html lang="ru">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no,viewport-fit=cover">
  <meta name="theme-color" content="#000000">
  <meta name="apple-mobile-web-app-capable" content="yes">
  <meta name="apple-mobile-web-app-status-bar-style" content="black-translucent">
  <meta name="apple-mobile-web-app-title" content="GhostGram">
  <link id="manifestLink" rel="manifest" href="/manifest.webmanifest?icon=${initialIcon}">
  <link id="appleIconLink" rel="apple-touch-icon" sizes="180x180" href="/icon/${initialIcon}.png">
  <link id="favIconLink" rel="icon" type="image/png" sizes="180x180" href="/icon/${initialIcon}.png">
  <title>GhostGram Push</title>
  <style>
    :root {
      --bg: #000000;
      --glass: rgba(255, 255, 255, 0.065);
      --glass-strong: rgba(255, 255, 255, 0.11);
      --border: rgba(255, 255, 255, 0.14);
      --text: #ffffff;
      --muted: rgba(255, 255, 255, 0.62);
      --green: #30d158;
      --red: #ff453a;
    }
    * { box-sizing: border-box; -webkit-tap-highlight-color: transparent; }
    html, body {
      margin: 0; padding: 0;
      min-height: 100dvh;
      background:
        radial-gradient(65% 32% at 50% 0%, rgba(255,255,255,0.09), transparent 72%),
        var(--bg);
      color: var(--text);
      font-family: -apple-system, BlinkMacSystemFont, "SF Pro Display", "SF Pro Text", sans-serif;
      -webkit-font-smoothing: antialiased;
    }
    .wrap {
      max-width: 440px;
      margin: 0 auto;
      padding: calc(env(safe-area-inset-top, 16px) + 22px) 18px calc(env(safe-area-inset-bottom, 16px) + 28px);
    }
    .hero {
      text-align: center;
      margin-bottom: 20px;
    }
    .app-icon {
      width: 76px; height: 76px;
      border-radius: 20px;
      border: 1px solid rgba(255,255,255,0.18);
      box-shadow: 0 14px 40px rgba(0,0,0,0.65);
      margin-bottom: 14px;
      transition: transform 0.25s cubic-bezier(0.22, 1, 0.36, 1);
    }
    .title {
      font-size: 26px; font-weight: 700; letter-spacing: -0.4px;
      margin: 0 0 6px;
    }
    .subtitle {
      font-size: 14px; color: var(--muted); margin: 0; line-height: 1.4;
    }
    .card {
      background: var(--glass);
      border: 1px solid var(--border);
      border-radius: 24px;
      padding: 18px;
      margin-bottom: 14px;
      backdrop-filter: blur(28px);
      -webkit-backdrop-filter: blur(28px);
    }
    .card h2 {
      font-size: 16px; font-weight: 600; margin: 0 0 10px;
    }
    .card p {
      font-size: 14px; color: var(--muted); margin: 0 0 12px; line-height: 1.45;
    }
    .card p:last-child { margin-bottom: 0; }

    /* Live iOS notification banner preview */
    .ios-banner {
      display: flex; align-items: center; gap: 12px;
      padding: 12px 14px;
      border-radius: 20px;
      background: rgba(44, 44, 46, 0.78);
      border: 1px solid rgba(255,255,255,0.16);
      box-shadow: 0 10px 28px rgba(0,0,0,0.45);
      margin-bottom: 14px;
    }
    .ios-banner img {
      width: 40px; height: 40px; border-radius: 10px;
      flex: 0 0 40px;
      border: 1px solid rgba(255,255,255,0.12);
    }
    .ios-banner-body { flex: 1; min-width: 0; }
    .ios-banner-top {
      display: flex; justify-content: space-between; align-items: baseline; gap: 8px;
      margin-bottom: 2px;
    }
    .ios-banner-name { font-size: 14px; font-weight: 600; color: #fff; }
    .ios-banner-time { font-size: 12px; color: rgba(255,255,255,0.52); }
    .ios-banner-msg {
      font-size: 13.5px; color: rgba(255,255,255,0.88);
      white-space: nowrap; overflow: hidden; text-overflow: ellipsis;
    }

    /* Icon picker grid */
    .icon-grid {
      display: grid;
      grid-template-columns: repeat(5, 1fr);
      gap: 10px;
      margin-bottom: 10px;
    }
    .icon-tile {
      display: flex; flex-direction: column; align-items: center; gap: 5px;
      background: none; border: 0; padding: 0; cursor: pointer; color: var(--muted);
    }
    .icon-thumb-wrap {
      position: relative;
      width: 56px; height: 56px;
      border-radius: 15px;
      padding: 2px;
      border: 2px solid transparent;
      transition: transform 0.16s ease, border-color 0.18s ease;
    }
    .icon-tile:active .icon-thumb-wrap { transform: scale(0.92); }
    .icon-tile.active .icon-thumb-wrap {
      border-color: #ffffff;
      box-shadow: 0 0 0 3px rgba(255,255,255,0.14);
    }
    .icon-thumb-wrap img {
      width: 100%; height: 100%; border-radius: 12px; display: block;
    }
    .icon-check {
      position: absolute; right: -4px; bottom: -4px;
      width: 18px; height: 18px; border-radius: 50%;
      background: #ffffff; color: #000000;
      font-size: 11px; font-weight: 800;
      display: none; align-items: center; justify-content: center;
      box-shadow: 0 2px 6px rgba(0,0,0,0.5);
    }
    .icon-tile.active .icon-check { display: flex; }
    .icon-label {
      font-size: 10px; font-weight: 500;
      white-space: nowrap; overflow: hidden; text-overflow: ellipsis; max-width: 68px;
    }
    .icon-tile.active .icon-label { color: #ffffff; }
    .hint {
      font-size: 12px; color: rgba(255,255,255,0.48); line-height: 1.4;
      margin: 4px 0 0;
    }

    /* Native iOS switches */
    .toggle-row {
      display: flex; align-items: center; justify-content: space-between; gap: 12px;
      padding: 10px 0;
      border-bottom: 1px solid rgba(255,255,255,0.08);
    }
    .toggle-row:last-of-type { border-bottom: 0; padding-bottom: 2px; }
    .toggle-title { font-size: 14.5px; font-weight: 500; color: #fff; }
    .toggle-sub { font-size: 12px; color: var(--muted); margin-top: 2px; }
    .switch {
      position: relative; width: 48px; height: 28px; flex: 0 0 48px;
      display: inline-block;
    }
    .switch input { opacity: 0; width: 0; height: 0; }
    .slider {
      position: absolute; cursor: pointer; inset: 0;
      background: rgba(255,255,255,0.18);
      border-radius: 999px;
      transition: background 0.2s ease;
    }
    .slider:before {
      content: ""; position: absolute; left: 3px; top: 3px;
      width: 22px; height: 22px; border-radius: 50%;
      background: #fff;
      box-shadow: 0 2px 5px rgba(0,0,0,0.35);
      transition: transform 0.2s cubic-bezier(0.22, 1, 0.36, 1);
    }
    .switch input:checked + .slider { background: var(--green); }
    .switch input:checked + .slider:before { transform: translateX(20px); }

    .steps {
      list-style: none; padding: 0; margin: 0;
      display: flex; flex-direction: column; gap: 10px;
    }
    .steps li {
      display: flex; align-items: flex-start; gap: 10px;
      font-size: 14px; line-height: 1.4; color: rgba(255,255,255,0.88);
    }
    .num {
      flex: 0 0 22px; height: 22px; border-radius: 50%;
      background: rgba(255,255,255,0.14);
      display: flex; align-items: center; justify-content: center;
      font-size: 12px; font-weight: 700; color: #fff;
    }
    .btn {
      width: 100%; border: 0; cursor: pointer;
      padding: 14px 16px; border-radius: 16px;
      font-size: 15.5px; font-weight: 600;
      transition: transform 0.14s ease, opacity 0.14s ease;
      display: flex; align-items: center; justify-content: center; gap: 8px;
      text-decoration: none;
    }
    .btn:active { transform: scale(0.975); opacity: 0.85; }
    .btn:disabled { opacity: 0.45; cursor: default; transform: none; }
    .btn-primary { background: #ffffff; color: #000000; }
    .btn-glass {
      background: var(--glass-strong);
      color: #ffffff;
      border: 1px solid var(--border);
    }
    .btn-row {
      display: grid; grid-template-columns: 1fr 1fr; gap: 10px; margin-top: 10px;
    }
    .code-box {
      background: rgba(0, 0, 0, 0.55);
      border: 1px solid rgba(255, 255, 255, 0.12);
      border-radius: 14px;
      padding: 11px 12px;
      font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
      font-size: 12px;
      color: rgba(255, 255, 255, 0.92);
      word-break: break-all;
      cursor: pointer;
      margin-bottom: 10px;
      transition: border-color 0.15s ease;
    }
    .code-box:active { border-color: rgba(255,255,255,0.45); }
    .label {
      font-size: 12px; font-weight: 600; text-transform: uppercase;
      letter-spacing: 0.4px; color: var(--muted); margin-bottom: 6px;
    }
    details summary {
      cursor: pointer; font-size: 14px; font-weight: 600;
      color: rgba(255,255,255,0.85); list-style: none;
      display: flex; align-items: center; justify-content: space-between;
    }
    details summary::-webkit-details-marker { display: none; }
    details[open] summary { margin-bottom: 12px; }
    .toast {
      position: fixed; left: 50%; bottom: calc(env(safe-area-inset-bottom, 16px) + 22px);
      transform: translateX(-50%) translateY(20px);
      background: rgba(28, 28, 30, 0.94);
      border: 1px solid rgba(255,255,255,0.16);
      color: #fff; padding: 11px 18px; border-radius: 999px;
      font-size: 14px; font-weight: 500;
      opacity: 0; pointer-events: none;
      transition: opacity 0.2s ease, transform 0.2s ease;
      backdrop-filter: blur(20px); -webkit-backdrop-filter: blur(20px);
      z-index: 99; max-width: 90vw; text-align: center;
    }
    .toast.show { opacity: 1; transform: translateX(-50%) translateY(0); }
    .hidden { display: none !important; }
    .muted-link {
      background: none; border: 0; color: var(--muted);
      font-size: 13px; padding: 8px; width: 100%; margin-top: 6px; cursor: pointer;
    }
  </style>
</head>
<body>
  <div class="wrap">
    <div class="hero">
      <img class="app-icon" id="heroIcon" src="/icon/${initialIcon}.png" alt="GhostGram">
      <h1 class="title">GhostGram Push</h1>
      <p class="subtitle" id="heroSub">Мгновенные Web Push уведомления для GhostGram v2 с 0% расхода батареи</p>
    </div>

    <div class="card">
      <h2 id="iconTitle">Иконка уведомления</h2>
      <div class="ios-banner">
        <img id="previewIcon" src="/icon/${initialIcon}.png" alt="Icon">
        <div class="ios-banner-body">
          <div class="ios-banner-top">
            <span class="ios-banner-name">Fuilex</span>
            <span class="ios-banner-time" id="previewTime">сейчас</span>
          </div>
          <div class="ios-banner-msg" id="previewMsg">Привет! Уведомления GhostGram Push готовы</div>
        </div>
      </div>
      <div class="icon-grid" id="iconGrid"></div>
      <p class="hint" id="iconHint">На iOS иконка пуша берется с иконки на экране «Домой». Выбери нужную иконку до нажатия «На экран Домой».</p>
    </div>

    <div class="card hidden" id="installCard">
      <h2 id="installTitle">Добавь на экран «Домой»</h2>
      <p id="installDesc">iOS разрешает Web Push только для приложений, добавленных на главный экран через Safari.</p>
      <ol class="steps">
        <li><span class="num">1</span><span id="step1">Выбери выше нужную иконку GhostGram</span></li>
        <li><span class="num">2</span><span id="step2">Нажми <b>Поделиться</b> внизу Safari -> <b>На экран «Домой»</b></span></li>
        <li><span class="num">3</span><span id="step3">Открой иконку <b>GhostGram</b> с рабочего стола и включи уведомления</span></li>
      </ol>
    </div>

    <div class="card" id="actionCard">
      <h2 id="actionTitle">Подключение уведомлений</h2>
      <p id="actionDesc">Один раз разреши уведомления, чтобы подключить GhostGram v2.</p>
      <button class="btn btn-primary" id="enableBtn">Включить уведомления</button>
      <div class="hidden" id="connectedBtns">
        <a class="btn btn-primary" id="oneTapBtn" href="#">Подключить в GhostGram в 1 тап</a>
        <div class="btn-row">
          <button class="btn btn-glass" id="testBtn">Тест пуша</button>
          <button class="btn btn-glass" id="clearBtn">Очистить пуши</button>
        </div>
      </div>
    </div>

    <div class="card hidden" id="prefsCard">
      <h2 id="prefsTitle">Настройки уведомлений</h2>
      <div class="toggle-row">
        <div>
          <div class="toggle-title" id="soundLabel">Звук уведомлений</div>
          <div class="toggle-sub" id="soundSub">Если выключить, пуши приходят без звука</div>
        </div>
        <label class="switch">
          <input type="checkbox" id="soundToggle" checked>
          <span class="slider"></span>
        </label>
      </div>
      <div class="toggle-row">
        <div>
          <div class="toggle-title" id="groupLabel">Объединять по чатам</div>
          <div class="toggle-sub" id="groupSub">Новое сообщение заменяет старый пуш этого чата</div>
        </div>
        <label class="switch">
          <input type="checkbox" id="groupToggle">
          <span class="slider"></span>
        </label>
      </div>
    </div>

    <div class="card hidden" id="credsCard">
      <details id="manualDetails">
        <summary id="manualSummary">Ручная настройка (если не сработало в 1 тап) &#9662;</summary>
        <div class="label" id="lblRelay">URL релея (нажми чтобы скопировать)</div>
        <div class="code-box" id="relayUrlBox"></div>
        <div class="label" id="lblTarget">URL цели (нажми чтобы скопировать)</div>
        <div class="code-box" id="pwaUrlBox"></div>
        <ol class="steps" style="margin-top: 10px;">
          <li><span class="num">1</span><span id="gStep1">Открой в GhostGram: <b>Настройки -> Ghostgram -> Еще -> Уведомления (Sideload)</b></span></li>
          <li><span class="num">2</span><span id="gStep2">Включи <b>Web Push релей</b> и вставь <b>URL релея</b></span></li>
          <li><span class="num">3</span><span id="gStep3">Выбери <b>GhostGram Push (PWA)</b> (или <b>Webhook</b> на 21 билде) и вставь <b>URL цели</b></span></li>
          <li><span class="num">4</span><span id="gStep4">Нажми <b>Синхронизировать и зарегистрировать</b> и выключи Keep-Alive</span></li>
        </ol>
        <button class="muted-link" id="rebindBtn">Переподписать устройство</button>
      </details>
    </div>
  </div>

  <div class="toast" id="toast"></div>

  <script>
    (function () {
      const ICONS = ${iconsJson};
      let selectedIcon = ${JSON.stringify(initialIcon)};

      const isRu = /^(ru|uk|be)/i.test(navigator.language || 'ru');
      const T = isRu ? {
        heroSub: 'Мгновенные Web Push уведомления для GhostGram v2 с 0% расхода батареи',
        statusOff: 'Уведомления не включены',
        statusOn: 'Активно и готово к пушам',
        statusDenied: 'Уведомления запрещены в настройках iOS',
        enable: 'Включить уведомления',
        enabling: 'Подключение...',
        copied: 'Скопировано в буфер обмена',
        iconSaved: 'Иконка выбрана',
        prefsSaved: 'Настройка сохранена',
        cleared: 'Уведомления очищены',
        testSent: 'Тестовый пуш отправлен',
        testFail: 'Не удалось отправить тест',
        subFail: 'Ошибка подписки: ',
        unsupported: 'Твой браузер не поддерживает Web Push (нужен iOS 16.4+ Safari)',
      } : {
        heroSub: 'Instant Web Push notifications for GhostGram v2 with 0% battery drain',
        statusOff: 'Notifications not enabled',
        statusOn: 'Connected and ready',
        statusDenied: 'Notifications blocked in iOS Settings',
        enable: 'Enable Notifications',
        enabling: 'Connecting...',
        copied: 'Copied to clipboard',
        iconSaved: 'Icon selected',
        prefsSaved: 'Preference saved',
        cleared: 'Notifications cleared',
        testSent: 'Test notification sent',
        testFail: 'Failed to send test push',
        subFail: 'Subscription error: ',
        unsupported: 'Web Push is not supported in this browser (requires iOS 16.4+ Safari)',
      };

      if (!isRu) {
        document.getElementById('heroSub').textContent = T.heroSub;
        document.getElementById('iconTitle').textContent = 'Notification Icon';
        document.getElementById('previewTime').textContent = 'now';
        document.getElementById('previewMsg').textContent = 'Hey! GhostGram Push notifications are ready';
        document.getElementById('iconHint').textContent = 'On iOS the push icon comes from the Home Screen icon. Pick your icon before tapping Add to Home Screen.';
        document.getElementById('installTitle').textContent = 'Add to Home Screen';
        document.getElementById('installDesc').textContent = 'iOS only enables Web Push for web apps installed on your Home Screen via Safari.';
        document.getElementById('step1').innerHTML = 'Pick your preferred GhostGram icon above';
        document.getElementById('step2').innerHTML = 'Tap <b>Share</b> in Safari -> <b>Add to Home Screen</b>';
        document.getElementById('step3').innerHTML = 'Open the <b>GhostGram</b> icon from your Home Screen and enable notifications';
        document.getElementById('actionTitle').textContent = 'Notification Setup';
        document.getElementById('actionDesc').textContent = 'Allow notifications once to pair with GhostGram v2.';
        document.getElementById('enableBtn').textContent = T.enable;
        document.getElementById('oneTapBtn').textContent = 'Connect in GhostGram (1 Tap)';
        document.getElementById('testBtn').textContent = 'Test Push';
        document.getElementById('clearBtn').textContent = 'Clear Pushes';
        document.getElementById('prefsTitle').textContent = 'Notification Preferences';
        document.getElementById('soundLabel').textContent = 'Notification Sound';
        document.getElementById('soundSub').textContent = 'Turn off for silent notifications';
        document.getElementById('groupLabel').textContent = 'Group by Chat';
        document.getElementById('groupSub').textContent = 'Replace older banner from the same chat';
        document.getElementById('manualSummary').innerHTML = 'Manual Setup (build 21 fallback) &#9662;';
        document.getElementById('lblRelay').textContent = 'Relay URL (tap to copy)';
        document.getElementById('lblTarget').textContent = 'Target URL (tap to copy)';
        document.getElementById('gStep1').innerHTML = 'Open GhostGram: <b>Settings -> Ghostgram -> More -> Sideload Push</b>';
        document.getElementById('gStep2').innerHTML = 'Enable <b>Web Push Relay</b> and paste the <b>Relay URL</b>';
        document.getElementById('gStep3').innerHTML = 'Choose <b>GhostGram Push (PWA)</b> (or <b>Webhook</b> on build 21) and paste the <b>Target URL</b>';
        document.getElementById('gStep4').innerHTML = 'Tap <b>Sync & Register</b> and turn off Keep-Alive';
        document.getElementById('rebindBtn').textContent = 'Re-subscribe device';
      }

      const heroIcon = document.getElementById('heroIcon');
      const previewIcon = document.getElementById('previewIcon');
      const iconGrid = document.getElementById('iconGrid');
      const installCard = document.getElementById('installCard');
      const actionCard = document.getElementById('actionCard');
      const enableBtn = document.getElementById('enableBtn');
      const connectedBtns = document.getElementById('connectedBtns');
      const oneTapBtn = document.getElementById('oneTapBtn');
      const prefsCard = document.getElementById('prefsCard');
      const soundToggle = document.getElementById('soundToggle');
      const groupToggle = document.getElementById('groupToggle');
      const credsCard = document.getElementById('credsCard');
      const relayUrlBox = document.getElementById('relayUrlBox');
      const pwaUrlBox = document.getElementById('pwaUrlBox');
      const toastEl = document.getElementById('toast');

      let toastTimer = null;
      function showToast(msg) {
        toastEl.textContent = msg;
        toastEl.classList.add('show');
        clearTimeout(toastTimer);
        toastTimer = setTimeout(() => toastEl.classList.remove('show'), 2200);
      }

      function setStatus(state, text) {
        if (state === 'err' && text) showToast(text);
      }

      async function copyText(text) {
        try {
          await navigator.clipboard.writeText(text);
          showToast(T.copied);
        } catch {
          showToast(text);
        }
      }

      function applyIcon(iconId, announce) {
        selectedIcon = iconId;
        localStorage.setItem('gg_pwa_icon', iconId);
        if (announce && isIOS && !isStandalone) {
          const nextUrl = new URL(window.location.href);
          nextUrl.searchParams.set('icon', iconId);
          window.location.replace(nextUrl.toString());
          return;
        }
        const src = '/icon/' + iconId + '.png';
        heroIcon.src = src;
        previewIcon.src = src;
        document.getElementById('appleIconLink').setAttribute('href', src);
        document.getElementById('favIconLink').setAttribute('href', src);
        document.getElementById('manifestLink').setAttribute('href', '/manifest.webmanifest?icon=' + encodeURIComponent(iconId));
        try {
          const nextUrl = new URL(window.location.href);
          nextUrl.searchParams.set('icon', iconId);
          window.history.replaceState({}, '', nextUrl.toString());
        } catch {}

        for (const el of iconGrid.querySelectorAll('.icon-tile')) {
          el.classList.toggle('active', el.dataset.icon === iconId);
        }

        const pwaKey = localStorage.getItem('gg_pwa_key');
        const manageToken = localStorage.getItem('gg_pwa_manage_token') || '';
        if (pwaKey) {
          fetch('/pwa/icon', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ pwaKey, manageToken, iconId }),
          }).catch(() => {});
        }
        if (announce) showToast(T.iconSaved);
      }

      function buildIconGrid() {
        iconGrid.innerHTML = '';
        for (const item of ICONS) {
          const btn = document.createElement('button');
          btn.type = 'button';
          btn.className = 'icon-tile' + (item.id === selectedIcon ? ' active' : '');
          btn.dataset.icon = item.id;
          btn.innerHTML =
            '<div class="icon-thumb-wrap">' +
              '<img src="/icon/' + item.id + '.png" alt="' + item.label + '">' +
              '<span class="icon-check">&#10003;</span>' +
            '</div>' +
            '<span class="icon-label">' + item.label + '</span>';
          btn.addEventListener('click', () => applyIcon(item.id, true));
          iconGrid.appendChild(btn);
        }
      }

      function urlBase64ToUint8Array(base64String) {
        const padding = '='.repeat((4 - (base64String.length % 4)) % 4);
        const base64 = (base64String + padding).replace(/-/g, '+').replace(/_/g, '/');
        const rawData = atob(base64);
        const outputArray = new Uint8Array(rawData.length);
        for (let i = 0; i < rawData.length; ++i) {
          outputArray[i] = rawData.charCodeAt(i);
        }
        return outputArray;
      }

      const isIOS = /iPad|iPhone|iPod/.test(navigator.userAgent) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
      const isStandalone = window.navigator.standalone === true || window.matchMedia('(display-mode: standalone)').matches;

      function applyPrefsUI(prefs) {
        const sound = prefs && prefs.sound !== false;
        const groupByChat = Boolean(prefs && prefs.groupByChat);
        soundToggle.checked = sound;
        groupToggle.checked = groupByChat;
        localStorage.setItem('gg_pwa_prefs', JSON.stringify({ sound, groupByChat }));
      }

      function renderConnected(pwaKey, pwaUrl, manageToken, prefs) {
        localStorage.setItem('gg_pwa_key', pwaKey);
        localStorage.setItem('gg_pwa_url', pwaUrl);
        if (manageToken) localStorage.setItem('gg_pwa_manage_token', manageToken);
        const origin = window.location.origin;
        relayUrlBox.textContent = origin;
        pwaUrlBox.textContent = pwaUrl;
        oneTapBtn.href = 'ghostgramv2://setup-push?relay=' + encodeURIComponent(origin) + '&target=' + encodeURIComponent(pwaUrl);
        if (prefs) {
          applyPrefsUI(prefs);
        } else {
          try {
            const savedPrefs = JSON.parse(localStorage.getItem('gg_pwa_prefs') || 'null');
            if (savedPrefs) applyPrefsUI(savedPrefs);
          } catch {}
        }
        enableBtn.classList.add('hidden');
        connectedBtns.classList.remove('hidden');
        prefsCard.classList.remove('hidden');
        credsCard.classList.remove('hidden');
        setStatus('on', T.statusOn);
      }

      async function savePrefs() {
        const pwaKey = localStorage.getItem('gg_pwa_key') || '';
        const manageToken = localStorage.getItem('gg_pwa_manage_token') || '';
        const prefs = { sound: soundToggle.checked, groupByChat: groupToggle.checked };
        localStorage.setItem('gg_pwa_prefs', JSON.stringify(prefs));
        if (!pwaKey) return;
        try {
          const res = await fetch('/pwa/prefs', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ pwaKey, manageToken, sound: prefs.sound, groupByChat: prefs.groupByChat }),
          });
          if (res.ok) showToast(T.prefsSaved);
        } catch {}
      }

      soundToggle.addEventListener('change', savePrefs);
      groupToggle.addEventListener('change', savePrefs);
      relayUrlBox.addEventListener('click', () => copyText(relayUrlBox.textContent));
      pwaUrlBox.addEventListener('click', () => copyText(pwaUrlBox.textContent));

      async function subscribeDevice(forceRenew) {
        if (!('serviceWorker' in navigator) || !('PushManager' in window)) {
          showToast(T.unsupported);
          return;
        }
        enableBtn.disabled = true;
        enableBtn.textContent = T.enabling;
        try {
          const perm = await Notification.requestPermission();
          if (perm !== 'granted') {
            setStatus('err', T.statusDenied);
            enableBtn.disabled = false;
            enableBtn.textContent = T.enable;
            return;
          }

          const reg = await navigator.serviceWorker.register('/sw.js', { scope: '/' });
          await navigator.serviceWorker.ready;

          const vapidRes = await fetch('/vapid-public-key');
          const vapidData = await vapidRes.json();
          if (!vapidData.ok || !vapidData.publicKey) {
            throw new Error('Missing VAPID public key');
          }

          let sub = await reg.pushManager.getSubscription();
          if (sub && forceRenew) {
            await sub.unsubscribe().catch(() => {});
            sub = null;
          }
          if (!sub) {
            sub = await reg.pushManager.subscribe({
              userVisibleOnly: true,
              applicationServerKey: urlBase64ToUint8Array(vapidData.publicKey),
            });
          }

          const existingKey = localStorage.getItem('gg_pwa_key') || '';
          const existingToken = localStorage.getItem('gg_pwa_manage_token') || '';
          const res = await fetch('/pwa/subscribe', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({
              pwaKey: existingKey,
              manageToken: existingToken,
              iconId: selectedIcon,
              subscription: sub.toJSON(),
            }),
          });
          const data = await res.json();
          if (!res.ok || !data.ok) {
            throw new Error(data.error || ('HTTP ' + res.status));
          }
          renderConnected(data.pwaKey, data.pwaUrl, data.manageToken, data.prefs);
        } catch (err) {
          setStatus('err', T.statusOff);
          showToast(T.subFail + (err.message || err));
          enableBtn.disabled = false;
          enableBtn.textContent = T.enable;
        }
      }

      enableBtn.addEventListener('click', () => subscribeDevice(false));
      document.getElementById('rebindBtn').addEventListener('click', () => subscribeDevice(true));

      document.getElementById('testBtn').addEventListener('click', async () => {
        const pwaKey = localStorage.getItem('gg_pwa_key') || '';
        const manageToken = localStorage.getItem('gg_pwa_manage_token') || '';
        if (!pwaKey) return;
        try {
          const res = await fetch('/pwa/test', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ pwaKey, manageToken }),
          });
          const data = await res.json().catch(() => ({}));
          if (res.ok && data.ok) {
            showToast(T.testSent);
          } else {
            showToast(data.error || T.testFail);
          }
        } catch {
          showToast(T.testFail);
        }
      });

      document.getElementById('clearBtn').addEventListener('click', async () => {
        try {
          if ('serviceWorker' in navigator) {
            const reg = await navigator.serviceWorker.ready;
            const list = await reg.getNotifications();
            for (const n of list) n.close();
          }
          if (navigator.clearAppBadge) {
            await navigator.clearAppBadge().catch(() => {});
          }
          showToast(T.cleared);
        } catch {}
      });

      // Instant zero-hop redirect when tapping a notification while PWA is alive in background
      if ('serviceWorker' in navigator) {
        navigator.serviceWorker.addEventListener('message', (event) => {
          const d = event.data;
          if (d && d.type === 'gg-open' && typeof d.url === 'string') {
            const lower = d.url.toLowerCase();
            if (lower.startsWith('ghostgramv2://') || lower.startsWith('ghostgram://') || lower.startsWith('gg://')) {
              window.location.href = d.url;
            }
          }
        });
      }

      (async function init() {
        const urlIcon = new URLSearchParams(window.location.search).get('icon');
        const savedIcon = localStorage.getItem('gg_pwa_icon');
        if (!urlIcon && savedIcon && ICONS.some(i => i.id === savedIcon)) {
          selectedIcon = savedIcon;
        }
        buildIconGrid();
        applyIcon(selectedIcon, false);

        if (isIOS && !isStandalone) {
          installCard.classList.remove('hidden');
          actionCard.classList.add('hidden');
          return;
        }
        if (!('Notification' in window) || !('serviceWorker' in navigator)) {
          setStatus('err', T.unsupported);
          enableBtn.disabled = true;
          return;
        }
        if (Notification.permission === 'denied') {
          setStatus('err', T.statusDenied);
          return;
        }
        const savedKey = localStorage.getItem('gg_pwa_key');
        const savedUrl = localStorage.getItem('gg_pwa_url');
        const savedToken = localStorage.getItem('gg_pwa_manage_token');
        if (Notification.permission === 'granted' && savedKey && savedUrl) {
          renderConnected(savedKey, savedUrl, savedToken, null);
          navigator.serviceWorker.register('/sw.js', { scope: '/' }).then(async (reg) => {
            if (!savedToken) {
              const sub = await reg.pushManager.getSubscription().catch(() => null);
              if (sub) {
                const res = await fetch('/pwa/subscribe', {
                  method: 'POST',
                  headers: { 'Content-Type': 'application/json' },
                  body: JSON.stringify({ pwaKey: savedKey, iconId: selectedIcon, subscription: sub.toJSON() }),
                }).catch(() => null);
                const d = res && res.ok ? await res.json().catch(() => null) : null;
                if (d && d.ok && d.manageToken) {
                  renderConnected(d.pwaKey, d.pwaUrl, d.manageToken, d.prefs);
                }
              }
            }
          }).catch(() => {});
        } else {
          setStatus('off', T.statusOff);
        }
      })();
    })();
  </script>
</body>
</html>`;
}
