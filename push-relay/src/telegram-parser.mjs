// Parses Telegram Web Push (token_type = 10) JSON payloads into human-readable notifications
// and constructs `tg://` deep links that open directly in GhostGram on iOS.

const LOC_KEY_FALLBACKS = {
  MESSAGE_TEXT: 'Новое сообщение',
  MESSAGE_PHOTO: '📷 Фото',
  MESSAGE_VIDEO: '🎥 Видео',
  MESSAGE_AUDIO: '🎵 Аудио',
  MESSAGE_VOICE: '🎤 Голосовое сообщение',
  MESSAGE_ROUND: '⭕️ Кружок',
  MESSAGE_DOC: '📎 Файл',
  MESSAGE_STICKER: 'Стикер',
  MESSAGE_GIF: 'GIF',
  MESSAGE_GEO: '📍 Геопозиция',
  MESSAGE_CONTACT: '👤 Контакт',
  MESSAGE_POLL: '📊 Опрос',
  CHAT_MESSAGE_TEXT: 'Новое сообщение в группе',
  CHAT_MESSAGE_PHOTO: '📷 Фото в группе',
  CHAT_MESSAGE_VIDEO: '🎥 Видео в группе',
  CHANNEL_MESSAGE_TEXT: 'Новый пост в канале',
  CHANNEL_MESSAGE_PHOTO: '📷 Фото в канале',
  PINNED_TEXT: '📌 Закреплённое сообщение',
  PHONE_CALL_REQUEST: '📞 Входящий звонок',
  ENCRYPTED_MESSAGE: '🔒 Секретный чат',
};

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

  if (!rawText) {
    return {
      title: 'GhostGram',
      subtitle: '',
      body: 'Новое сообщение',
      deepLink: 'ghostgramv2://',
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
      body: hidePreview ? 'Новое сообщение' : String(rawText).slice(0, 300),
      deepLink: 'ghostgramv2://',
      muted: false,
      silentDrop: false,
    };
  }

  const data = (parsed && typeof parsed.data === 'object' && parsed.data) ? parsed.data : parsed;
  const custom = (data && typeof data.custom === 'object' && data.custom) ? data.custom : (parsed.custom || {});
  const locKey = String(data.loc_key || parsed.loc_key || '');

  // Telegram sends READ_HISTORY / MESSAGE_DELETED / SESSION_REVOKE pushes with empty visible alert
  if (locKey === 'READ_HISTORY' || locKey === 'READ_REACTION' || locKey === 'READ_STORIES') {
    return {
      title: '',
      subtitle: '',
      body: '',
      deepLink: 'ghostgramv2://',
      muted: true,
      silentDrop: true,
    };
  }

  const muted = String(data.mute || parsed.mute || '0') === '1';
  const deepLink = buildTelegramDeepLink(custom);

  if (hidePreview) {
    return {
      title: 'GhostGram',
      subtitle: '',
      body: 'Новое сообщение',
      deepLink,
      muted,
      silentDrop: false,
    };
  }

  let title = String(data.title || parsed.title || '').trim();
  let body = String(data.description || parsed.description || data.body || parsed.body || '').trim();

  if (!title && Array.isArray(data.loc_args) && data.loc_args.length > 0) {
    title = String(data.loc_args[0] || '').trim();
  }
  if (!body && Array.isArray(data.loc_args) && data.loc_args.length > 1) {
    body = String(data.loc_args[data.loc_args.length - 1] || '').trim();
  }
  if (!body && locKey && LOC_KEY_FALLBACKS[locKey]) {
    body = LOC_KEY_FALLBACKS[locKey];
  }

  return {
    title: title || 'GhostGram',
    subtitle: '',
    body: body || 'Новое сообщение',
    deepLink,
    muted,
    silentDrop: false,
  };
}
