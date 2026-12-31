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
  MESSAGE_PHOTO: 'Фото',
  MESSAGE_VIDEO: 'Видео',
  MESSAGE_AUDIO: 'Аудио',
  MESSAGE_VOICE: 'Голосовое сообщение',
  MESSAGE_ROUND: 'Кружок',
  MESSAGE_DOC: 'Файл',
  MESSAGE_STICKER: 'Стикер',
  MESSAGE_GIF: 'GIF',
  MESSAGE_GEO: 'Геопозиция',
  MESSAGE_CONTACT: 'Контакт',
  MESSAGE_POLL: 'Опрос',
  MESSAGE_GAME: 'Игра',
  MESSAGE_INVOICE: 'Счёт',
  MESSAGE_STORY: 'История',
  MESSAGE_GIVEAWAY: 'Розыгрыш',
  MESSAGE_REACT: 'Реакция на сообщение',
  CHAT_MESSAGE_TEXT: 'Новое сообщение в группе',
  CHAT_MESSAGE_PHOTO: 'Фото в группе',
  CHAT_MESSAGE_VIDEO: 'Видео в группе',
  CHAT_MESSAGE_AUDIO: 'Аудио в группе',
  CHAT_MESSAGE_VOICE: 'Голосовое в группе',
  CHAT_MESSAGE_ROUND: 'Кружок в группе',
  CHAT_MESSAGE_DOC: 'Файл в группе',
  CHAT_MESSAGE_STICKER: 'Стикер в группе',
  CHAT_MESSAGE_GIF: 'GIF в группе',
  CHAT_MESSAGE_POLL: 'Опрос в группе',
  CHAT_MESSAGE_REACT: 'Реакция в группе',
  CHANNEL_MESSAGE_TEXT: 'Новый пост в канале',
  CHANNEL_MESSAGE_PHOTO: 'Фото в канале',
  CHANNEL_MESSAGE_VIDEO: 'Видео в канале',
  CHANNEL_MESSAGE_AUDIO: 'Аудио в канале',
  CHANNEL_MESSAGE_VOICE: 'Голосовое в канале',
  CHANNEL_MESSAGE_ROUND: 'Кружок в канале',
  CHANNEL_MESSAGE_DOC: 'Файл в канале',
  CHANNEL_MESSAGE_STICKER: 'Стикер в канале',
  CHANNEL_MESSAGE_GIF: 'GIF в канале',
  CHANNEL_MESSAGE_POLL: 'Опрос в канале',
  PINNED_TEXT: 'Закреплённое сообщение',
  PINNED_PHOTO: 'Закреплено фото',
  PINNED_VIDEO: 'Закреплено видео',
  PHONE_CALL_REQUEST: 'Входящий звонок',
  PHONE_CALL_MISSED: 'Пропущенный звонок',
  CONTACT_JOINED: 'Теперь в Telegram',
  ENCRYPTED_MESSAGE: 'Секретный чат',
};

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
  const locKey = String(data.loc_key || parsed.loc_key || '').trim();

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

  let title = String(data.title || parsed.title || '').trim();
  let body = String(data.description || parsed.description || data.body || parsed.body || '').trim();

  if (Array.isArray(data.loc_args) && data.loc_args.length > 0) {
    if (!title) {
      title = String(data.loc_args[0] || '').trim();
    }
    if (!body && data.loc_args.length >= 3 && locKey.startsWith('CHAT_MESSAGE_')) {
      const sender = String(data.loc_args[0] || '').trim();
      const group = String(data.loc_args[1] || '').trim();
      const text = String(data.loc_args[2] || '').trim();
      if (group) title = group;
      body = sender && text ? `${sender}: ${text}` : (text || sender);
    } else if (!body && data.loc_args.length > 1) {
      body = String(data.loc_args[data.loc_args.length - 1] || '').trim();
    }
  }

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
