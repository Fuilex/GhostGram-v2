// Parses Telegram Web Push (token_type = 10) JSON payloads into clean notifications
// and constructs `ghostgramv2://` deep links that open directly in GhostGram on iOS.

const SILENT_DROP_KEYS = new Set([
  'READ_HISTORY',
  'READ_REACTION',
  'READ_STORIES',
  'MESSAGE_DELETED',
  'SESSION_REVOKE',
  'CALL_END',
  'CALL_DISCARDED',
]);

const LOC_KEY_FALLBACKS = {
  MESSAGE_TEXT: 'Новое сообщение',
  MESSAGE_NOTEXT: 'Новое сообщение',
  MESSAGE_PHOTO: 'Фото',
  MESSAGE_PHOTO_SECRET: 'Самоуничтожающееся фото',
  MESSAGE_VIDEO: 'Видео',
  MESSAGE_VIDEO_SECRET: 'Самоуничтожающееся видео',
  MESSAGE_AUDIO: 'Голосовое сообщение',
  MESSAGE_VOICE: 'Голосовое сообщение',
  MESSAGE_ROUND: 'Видеосообщение',
  MESSAGE_ROUNDVIDEO: 'Видеосообщение',
  MESSAGE_VIDEO_NOTE: 'Видеосообщение',
  MESSAGE_DOC: 'Файл',
  MESSAGE_STICKER: 'Стикер',
  MESSAGE_GIF: 'GIF',
  MESSAGE_GEO: 'Геопозиция',
  MESSAGE_GEOLIVE: 'Трансляция геопозиции',
  MESSAGE_CONTACT: 'Контакт',
  MESSAGE_POLL: 'Опрос',
  MESSAGE_QUIZ: 'Викторина',
  MESSAGE_GAME: 'Игра',
  MESSAGE_INVOICE: 'Счёт',
  MESSAGE_FWD: 'Пересланное сообщение',
  MESSAGE_STORY: 'История',
  MESSAGE_GIVEAWAY: 'Розыгрыш',
  MESSAGE_REACT: 'Реакция на сообщение',
  ALBUM: 'Альбом',
  CHAT_MESSAGE_TEXT: 'Новое сообщение в группе',
  CHAT_MESSAGE_NOTEXT: 'Новое сообщение в группе',
  CHAT_MESSAGE_PHOTO: 'Фото в группе',
  CHAT_MESSAGE_VIDEO: 'Видео в группе',
  CHAT_MESSAGE_AUDIO: 'Голосовое в группе',
  CHAT_MESSAGE_VOICE: 'Голосовое в группе',
  CHAT_MESSAGE_ROUND: 'Видеосообщение в группе',
  CHAT_MESSAGE_ROUNDVIDEO: 'Видеосообщение в группе',
  CHAT_MESSAGE_VIDEO_NOTE: 'Видеосообщение в группе',
  CHAT_MESSAGE_DOC: 'Файл в группе',
  CHAT_MESSAGE_STICKER: 'Стикер в группе',
  CHAT_MESSAGE_GIF: 'GIF в группе',
  CHAT_MESSAGE_GEO: 'Геопозиция в группе',
  CHAT_MESSAGE_GEOLIVE: 'Трансляция геопозиции',
  CHAT_MESSAGE_CONTACT: 'Контакт в группе',
  CHAT_MESSAGE_POLL: 'Опрос в группе',
  CHAT_MESSAGE_QUIZ: 'Викторина в группе',
  CHAT_MESSAGE_FWD: 'Пересланное сообщение',
  CHAT_MESSAGE_REACT: 'Реакция в группе',
  CHAT_ALBUM: 'Альбом в группе',
  CHANNEL_MESSAGE_TEXT: 'Новый пост в канале',
  CHANNEL_MESSAGE_NOTEXT: 'Новый пост в канале',
  CHANNEL_MESSAGE_PHOTO: 'Фото в канале',
  CHANNEL_MESSAGE_VIDEO: 'Видео в канале',
  CHANNEL_MESSAGE_AUDIO: 'Голосовое в канале',
  CHANNEL_MESSAGE_VOICE: 'Голосовое в канале',
  CHANNEL_MESSAGE_ROUND: 'Видеосообщение в канале',
  CHANNEL_MESSAGE_ROUNDVIDEO: 'Видеосообщение в канале',
  CHANNEL_MESSAGE_VIDEO_NOTE: 'Видеосообщение в канале',
  CHANNEL_MESSAGE_DOC: 'Файл в канале',
  CHANNEL_MESSAGE_STICKER: 'Стикер в канале',
  CHANNEL_MESSAGE_GIF: 'GIF в канале',
  CHANNEL_MESSAGE_GEO: 'Геопозиция в канале',
  CHANNEL_MESSAGE_CONTACT: 'Контакт в канале',
  CHANNEL_MESSAGE_POLL: 'Опрос в канале',
  CHANNEL_MESSAGE_QUIZ: 'Викторина в канале',
  CHANNEL_MESSAGE_FWD: 'Пересланное сообщение',
  CHANNEL_ALBUM: 'Альбом в канале',
  PINNED_TEXT: 'Закреплённое сообщение',
  PINNED_NOTEXT: 'Закреплённое сообщение',
  PINNED_PHOTO: 'Закреплено фото',
  PINNED_VIDEO: 'Закреплено видео',
  PINNED_ROUND: 'Закреплено видеосообщение',
  PINNED_AUDIO: 'Закреплено голосовое',
  PINNED_DOC: 'Закреплён файл',
  PINNED_STICKER: 'Закреплён стикер',
  PINNED_GIF: 'Закреплена GIF',
  PINNED_POLL: 'Закреплён опрос',
  REACT_ROUND: 'Реакция на видеосообщение',
  CHAT_REACT_ROUND: 'Реакция на видеосообщение',
  PHONE_CALL_REQUEST: 'Входящий звонок',
  VIDEO_CALL_REQUEST: 'Входящий видеозвонок',
  PHONE_CALL_MISSED: 'Пропущенный звонок',
  VIDEO_CALL_MISSED: 'Пропущенный видеозвонок',
  CONTACT_JOINED: 'Теперь в Telegram',
  ENCRYPTED_MESSAGE: 'Секретный чат',
};

const CHAT_MEDIA_LABELS = {
  CHAT_MESSAGE_NOTEXT: 'Новое сообщение',
  CHAT_MESSAGE_PHOTO: 'Фото',
  CHAT_MESSAGE_VIDEO: 'Видео',
  CHAT_MESSAGE_AUDIO: 'Голосовое сообщение',
  CHAT_MESSAGE_VOICE: 'Голосовое сообщение',
  CHAT_MESSAGE_ROUND: 'Видеосообщение',
  CHAT_MESSAGE_ROUNDVIDEO: 'Видеосообщение',
  CHAT_MESSAGE_VIDEO_NOTE: 'Видеосообщение',
  CHAT_MESSAGE_DOC: 'Файл',
  CHAT_MESSAGE_STICKER: 'Стикер',
  CHAT_MESSAGE_GIF: 'GIF',
  CHAT_MESSAGE_GEO: 'Геопозиция',
  CHAT_MESSAGE_GEOLIVE: 'Трансляция геопозиции',
  CHAT_MESSAGE_CONTACT: 'Контакт',
  CHAT_MESSAGE_POLL: 'Опрос',
  CHAT_MESSAGE_QUIZ: 'Викторина',
  CHAT_MESSAGE_FWD: 'Пересланное сообщение',
  CHAT_MESSAGE_REACT: 'Реакция на сообщение',
  CHAT_ALBUM: 'Альбом',
};

const TEXT_LOC_KEYS = new Set([
  'MESSAGE_TEXT',
  'CHAT_MESSAGE_TEXT',
  'CHANNEL_MESSAGE_TEXT',
]);

// Matches Telegram server-generated action templates (Russian and English) that follow a sender name.
const SYSTEM_ACTION_PREFIX_RE =
  /^(?:sent\b|posted\b|shared\b|pinned\b|forwarded\b|invited\b|reacted\b|started\b|took\b|joined\b|left\b|returned\b|kicked\b|removed\b|edited\b|changed\b|disabled\b|is\s+calling\b|scored\b|video\s+message\b|voice\s+message\b|отправил|прислал|опубликовал|поделил|закрепил|переслал|пригласил|отреагировал|начал|сделал|присоединил|покинул|вернул|исключил|удалил|изменил|выслал|звонит|набрал|видеосообщение|голосовое\s+сообщение|кружок)/i;

function capitalizeFirst(str) {
  if (!str) return '';
  return str.charAt(0).toUpperCase() + str.slice(1);
}

function deduplicateTitle(rawTitle) {
  const t = String(rawTitle || '').trim();
  if (!t) return '';
  const m = t.match(/^([^:|]{1,80})\s*[:|]\s*(.+)$/);
  if (m && m[1].trim().toLowerCase() === m[2].trim().toLowerCase()) {
    return m[1].trim();
  }
  return t;
}

function deduplicateSenderInBody(title, rawBody, locKey) {
  let body = String(rawBody || '').trim();
  if (!body) return '';

  // 1. Collapse repeated "Name: Name ..." inside body (e.g., "Аня: Аня отправила видеосообщение")
  const colonMatch = body.match(/^([^:\n]{1,80}):\s+(.+)$/s);
  if (colonMatch) {
    const prefix = colonMatch[1].trim();
    const afterColon = colonMatch[2].trim();
    if (prefix && afterColon.toLowerCase().startsWith(prefix.toLowerCase())) {
      const tail = afterColon.slice(prefix.length);
      if (tail === '') {
        body = prefix;
      } else if (/^[\s:|,\-–—]/.test(tail)) {
        const strippedTail = tail.replace(/^[\s:|,\-–—]+/, '').trim();
        if (strippedTail) {
          body = `${prefix}: ${strippedTail}`;
        }
      }
    }
  }

  if (!title) return body;

  const titleLower = title.toLowerCase();
  const isNonTextKey = Boolean(locKey) && !TEXT_LOC_KEYS.has(locKey);

  // 2. Strip leading duplicated title/sender prefix from body (up to 2 passes for "Name: Name ...")
  for (let pass = 0; pass < 2; pass++) {
    if (!body) break;
    const bodyLower = body.toLowerCase();
    if (bodyLower === titleLower) {
      return '';
    }
    if (!bodyLower.startsWith(titleLower)) {
      break;
    }
    const rest = body.slice(title.length);
    if (/^\s*[:|\n,–—-]/.test(rest)) {
      const next = rest.replace(/^\s*[:|\n,–—-]+\s*/, '').trim();
      if (!next) return '';
      body = capitalizeFirst(next);
      continue;
    }
    if (/^\s+/.test(rest)) {
      const afterSpace = rest.trimStart();
      if (!afterSpace) return '';
      if (
        isNonTextKey ||
        SYSTEM_ACTION_PREFIX_RE.test(afterSpace) ||
        afterSpace.toLowerCase().startsWith(titleLower)
      ) {
        body = capitalizeFirst(afterSpace);
        continue;
      }
    }
    break;
  }

  return body;
}

export function extractChatKey(custom) {
  if (!custom || typeof custom !== 'object') {
    return '';
  }
  if (custom.channel_id) {
    return `channel:${String(custom.channel_id).replace(/^-100/, '')}`;
  }
  if (custom.chat_id) {
    return `chat:${String(custom.chat_id).replace(/^-/, '')}`;
  }
  if (custom.from_id) {
    return `user:${String(custom.from_id)}`;
  }
  if (custom.peer_id) {
    return `user:${String(custom.peer_id)}`;
  }
  return '';
}

export function buildTelegramDeepLink(custom) {
  if (!custom || typeof custom !== 'object') {
    return 'ghostgramv2://';
  }
  const msgId = custom.msg_id ? String(custom.msg_id) : null;
  if (custom.channel_id) {
    const cid = String(custom.channel_id).replace(/^-100/, '');
    return msgId ? `ghostgramv2://privatepost?channel=${cid}&post=${msgId}` : `ghostgramv2://openmessage?chat_id=${cid}`;
  }
  if (custom.chat_id) {
    const cid = String(custom.chat_id).replace(/^-/, '');
    return `ghostgramv2://openmessage?chat_id=${cid}`;
  }
  if (custom.from_id) {
    return `ghostgramv2://openmessage?user_id=${String(custom.from_id)}`;
  }
  if (custom.peer_id) {
    return `ghostgramv2://openmessage?user_id=${String(custom.peer_id)}`;
  }
  return 'ghostgramv2://';
}

export function parseTelegramWebPush(rawText, options = {}) {
  const hidePreview = Boolean(options.hidePreview);
  const showSenderName = options.showSenderName === undefined ? !hidePreview : Boolean(options.showSenderName);
  const showMessageText = options.showMessageText === undefined ? !hidePreview : Boolean(options.showMessageText);
  const includeMuted = options.includeMuted === undefined ? true : Boolean(options.includeMuted);

  if (!rawText) {
    return {
      title: 'GhostGram',
      subtitle: '',
      body: 'Новое сообщение',
      deepLink: 'ghostgramv2://',
      chatKey: '',
      muted: false,
      silentDrop: false,
    };
  }

  let parsed = null;
  try {
    parsed = JSON.parse(rawText);
  } catch {
    return {
      title: 'GhostGram',
      subtitle: '',
      body: showMessageText ? String(rawText).slice(0, 300) : 'Новое сообщение',
      deepLink: 'ghostgramv2://',
      chatKey: '',
      muted: false,
      silentDrop: false,
    };
  }

  const data = (parsed && typeof parsed.data === 'object' && parsed.data) ? parsed.data : parsed;
  const custom = (data && typeof data.custom === 'object' && data.custom) ? data.custom : (parsed.custom || {});
  const rawLocKey = String(data.loc_key || parsed.loc_key || '').trim();
  const locKey = rawLocKey.startsWith('PUSH_') ? rawLocKey.slice(5) : rawLocKey;

  if (SILENT_DROP_KEYS.has(locKey)) {
    return {
      title: '',
      subtitle: '',
      body: '',
      deepLink: 'ghostgramv2://',
      chatKey: extractChatKey(custom),
      muted: true,
      silentDrop: true,
    };
  }

  const muted = String(data.mute || parsed.mute || '0') === '1' || locKey === 'MESSAGE_MUTED';
  const deepLink = buildTelegramDeepLink(custom);
  const chatKey = extractChatKey(custom);

  if (muted && !includeMuted) {
    return {
      title: '',
      subtitle: '',
      body: '',
      deepLink,
      chatKey,
      muted: true,
      silentDrop: true,
    };
  }

  let title = deduplicateTitle(data.title || parsed.title || '');
  let body = String(data.description || parsed.description || data.body || parsed.body || '').trim();

  // Handle pipe-separated Telegram push payloads ("Title|Body")
  if (body.includes('|')) {
    const pipeIdx = body.indexOf('|');
    const left = body.slice(0, pipeIdx).trim();
    const right = body.slice(pipeIdx + 1).trim();
    if (left && right && (!title || title.toLowerCase() === left.toLowerCase())) {
      title = title || left;
      body = right;
    }
  }

  const isChatLocKey =
    locKey.startsWith('CHAT_MESSAGE_') ||
    locKey.startsWith('CHAT_REACT_') ||
    locKey === 'CHAT_ALBUM' ||
    locKey === 'CHAT_CREATED' ||
    locKey.startsWith('CHAT_ADD_') ||
    locKey.startsWith('CHAT_DELETE_') ||
    locKey === 'CHAT_LEFT' ||
    locKey === 'CHAT_RETURNED' ||
    locKey === 'CHAT_JOINED';

  if (Array.isArray(data.loc_args) && data.loc_args.length > 0) {
    if (isChatLocKey && data.loc_args.length >= 2) {
      const sender = String(data.loc_args[0] || '').trim();
      const group = String(data.loc_args[1] || '').trim();
      const text = data.loc_args.length >= 3 ? String(data.loc_args[2] || '').trim() : '';
      if (group && (!title || title.toLowerCase() === sender.toLowerCase())) {
        title = group;
      }
      if (!body) {
        const mediaLabel = CHAT_MEDIA_LABELS[locKey] || LOC_KEY_FALLBACKS[locKey] || '';
        const content = text || mediaLabel;
        if (sender && content) {
          body = content.toLowerCase().startsWith(sender.toLowerCase()) ? content : `${sender}: ${content}`;
        } else {
          body = content || sender;
        }
      }
    } else {
      if (!title) {
        title = deduplicateTitle(data.loc_args[0] || '');
      }
      if (!body && data.loc_args.length > 1) {
        const candidate = String(data.loc_args[data.loc_args.length - 1] || '').trim();
        if (candidate && candidate.toLowerCase() !== title.toLowerCase()) {
          body = candidate;
        }
      }
    }
  }

  body = deduplicateSenderInBody(title, body, locKey);

  if (!body && locKey && LOC_KEY_FALLBACKS[locKey]) {
    body = LOC_KEY_FALLBACKS[locKey];
  }

  // Drop empty phantom service pushes that carry neither text nor known loc_key
  if (!title && !body && !locKey) {
    return {
      title: '',
      subtitle: '',
      body: '',
      deepLink,
      chatKey,
      muted: true,
      silentDrop: true,
    };
  }

  const resolvedTitle = showSenderName ? (title || 'GhostGram') : 'GhostGram';
  const resolvedBody = showMessageText ? (body || 'Новое сообщение') : 'Новое сообщение';

  return {
    title: resolvedTitle,
    subtitle: '',
    body: resolvedBody,
    deepLink,
    chatKey,
    muted,
    silentDrop: false,
  };
}
