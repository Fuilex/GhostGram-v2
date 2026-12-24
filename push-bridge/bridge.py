#!/usr/bin/env python3
"""GhostGram v2 Standalone Push Bridge.

Delivers instant native iOS push notifications (via Bark, ntfy, or custom webhook)
for an already-installed sideloaded Ghostgram IPA — zero IPA rebuild required.

Ghost Mode guarantee:
- Read-only MTProto listener (never sends `messages.readHistory`).
- Never goes online (`UpdateStatusRequest(offline=True)` on startup when FORCE_OFFLINE=true).
- Tapping any notification opens the exact chat directly inside GhostGram via `tg://`.
"""

from __future__ import annotations

import argparse
import asyncio
import logging
import os
import time
from typing import Optional

import httpx
from dotenv import load_dotenv

from formatter import (
    PushNotification,
    build_bark_request,
    build_deep_link,
    format_notification,
    parse_id_set,
)

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s [%(levelname)s] %(message)s",
)
log = logging.getLogger("ghostgram-push-bridge")


def env_bool(name: str, default: bool) -> bool:
    val = os.getenv(name)
    if val is None:
        return default
    return val.strip().lower() in ("1", "true", "yes", "on")


async def send_push(client: httpx.AsyncClient, notification: PushNotification) -> None:
    target = (os.getenv("PUSH_TARGET", "bark") or "bark").strip().lower()

    if target == "bark":
        endpoint, payload = build_bark_request(
            os.getenv("BARK_URL", ""),
            notification,
            group=os.getenv("BARK_GROUP", "GhostGram"),
            sound=os.getenv("BARK_SOUND", "minuet"),
        )
        resp = await client.post(endpoint, json=payload)
        resp.raise_for_status()
        return

    if target == "ntfy":
        url = (os.getenv("NTFY_URL", "") or "").strip()
        if not url:
            raise ValueError("NTFY_URL is empty")
        if not (url.startswith("http://") or url.startswith("https://")):
            url = f"https://ntfy.sh/{url.lstrip('/')}"
        headers = {
            "Title": notification.title,
            "Click": notification.deep_link,
            "Priority": "low" if notification.muted else "high",
            "Tags": "speech_balloon",
        }
        token = (os.getenv("NTFY_TOKEN", "") or "").strip()
        if token:
            headers["Authorization"] = f"Bearer {token}"
        body = f"{notification.subtitle}: {notification.body}" if notification.subtitle else notification.body
        resp = await client.post(url, headers=headers, content=body.encode("utf-8"))
        resp.raise_for_status()
        return

    if target == "webhook":
        url = (os.getenv("WEBHOOK_URL", "") or "").strip()
        if not url:
            raise ValueError("WEBHOOK_URL is empty")
        headers = {}
        token = (os.getenv("WEBHOOK_TOKEN", "") or "").strip()
        if token:
            headers["Authorization"] = f"Bearer {token}"
        resp = await client.post(
            url,
            headers=headers,
            json={
                "title": notification.title,
                "subtitle": notification.subtitle,
                "body": notification.body,
                "deepLink": notification.deep_link,
                "muted": notification.muted,
                "timestamp": int(time.time()),
            },
        )
        resp.raise_for_status()
        return

    raise ValueError(f"Unsupported PUSH_TARGET: {target}")


def detect_media_label(message) -> Optional[str]:
    if getattr(message, "photo", None):
        return "📷 Фото"
    if getattr(message, "voice", None):
        return "🎤 Голосовое сообщение"
    if getattr(message, "video_note", None):
        return "⭕️ Кружок"
    if getattr(message, "sticker", None):
        return "Стикер"
    if getattr(message, "gif", None):
        return "GIF"
    if getattr(message, "video", None):
        return "🎥 Видео"
    if getattr(message, "audio", None):
        return "🎵 Аудио"
    if getattr(message, "document", None):
        return "📎 Файл"
    if getattr(message, "geo", None):
        return "📍 Геопозиция"
    if getattr(message, "contact", None):
        return "👤 Контакт"
    if getattr(message, "poll", None):
        return "📊 Опрос"
    return None


async def run_bridge() -> None:
    from telethon import TelegramClient, events, functions, types

    api_id_raw = os.getenv("TG_API_ID", "").strip()
    api_hash = os.getenv("TG_API_HASH", "").strip()
    if not api_id_raw or not api_hash:
        raise RuntimeError("Set TG_API_ID and TG_API_HASH in .env (from https://my.telegram.org/apps)")

    session_name = os.getenv("TG_SESSION_NAME", "ghostgram_push_bridge").strip() or "ghostgram_push_bridge"
    preview_mode = os.getenv("PREVIEW_MODE", "full").strip().lower()
    respect_mute = env_bool("RESPECT_MUTE", True)
    ignore_channels = env_bool("IGNORE_CHANNELS", True)
    ignore_groups = env_bool("IGNORE_GROUPS", False)
    ignore_bots = env_bool("IGNORE_BOTS", False)
    force_offline = env_bool("FORCE_OFFLINE", True)
    allow_ids = parse_id_set(os.getenv("ALLOW_IDS", ""))
    block_ids = parse_id_set(os.getenv("BLOCK_IDS", ""))

    tg = TelegramClient(session_name, int(api_id_raw), api_hash)
    http_client = httpx.AsyncClient(timeout=12.0)

    # Cache (chat_id -> (is_muted, expires_at)) for 5 minutes to avoid spamming GetNotifySettings.
    mute_cache: dict[int, tuple[bool, float]] = {}

    async def is_peer_muted(chat_id: int, input_peer) -> bool:
        now = time.time()
        cached = mute_cache.get(chat_id)
        if cached and cached[1] > now:
            return cached[0]
        try:
            settings = await tg(
                functions.account.GetNotifySettingsRequest(
                    peer=types.InputNotifyPeer(peer=input_peer)
                )
            )
            mute_until = getattr(settings, "mute_until", 0) or 0
            if isinstance(mute_until, int):
                muted = mute_until > int(now)
            else:
                muted = mute_until.timestamp() > now
            muted = muted or bool(getattr(settings, "silent", False))
        except Exception:
            muted = False
        mute_cache[chat_id] = (muted, now + 300.0)
        return muted

    @tg.on(events.NewMessage(incoming=True))
    async def on_new_message(event):
        try:
            chat_id = event.chat_id
            if chat_id is None:
                return
            if block_ids and (chat_id in block_ids or abs(chat_id) in block_ids):
                return
            if allow_ids and (chat_id not in allow_ids and abs(chat_id) not in allow_ids):
                return

            if event.is_channel and not event.is_group and ignore_channels:
                return
            if event.is_group and ignore_groups:
                return

            sender = await event.get_sender()
            if ignore_bots and getattr(sender, "bot", False):
                return

            chat = await event.get_chat()
            if respect_mute:
                input_peer = await event.get_input_chat()
                if input_peer and await is_peer_muted(chat_id, input_peer):
                    # Allow explicit mentions even in muted groups.
                    if not getattr(event.message, "mentioned", False):
                        return

            if event.is_channel and not event.is_group:
                peer_kind = "channel"
            elif event.is_group:
                peer_kind = "group"
            else:
                peer_kind = "user"

            chat_title = (
                getattr(chat, "title", None)
                or " ".join(filter(None, [getattr(chat, "first_name", None), getattr(chat, "last_name", None)]))
                or getattr(chat, "username", None)
                or "GhostGram"
            )
            sender_name = None
            if sender and peer_kind != "user":
                sender_name = (
                    " ".join(filter(None, [getattr(sender, "first_name", None), getattr(sender, "last_name", None)]))
                    or getattr(sender, "title", None)
                    or getattr(sender, "username", None)
                )

            deep_link = build_deep_link(
                peer_kind=peer_kind,
                peer_id=chat_id,
                message_id=event.message.id,
                username=getattr(chat, "username", None),
            )
            notification = format_notification(
                chat_title=chat_title,
                sender_name=sender_name,
                text=event.raw_text or "",
                media_label=detect_media_label(event.message),
                deep_link=deep_link,
                preview_mode=preview_mode,
                muted=bool(getattr(event.message, "silent", False)),
            )
            await send_push(http_client, notification)
            log.info("Forwarded push from %s (%s)", chat_title, peer_kind)
        except Exception as exc:
            log.warning("Failed to forward push: %s", exc)

    await tg.start()
    if force_offline:
        try:
            await tg(functions.account.UpdateStatusRequest(offline=True))
        except Exception:
            pass

    me = await tg.get_me()
    log.info(
        "GhostGram v2 Push Bridge running for @%s (Ghost Mode read-only, target=%s)",
        getattr(me, "username", None) or getattr(me, "id", "?"),
        os.getenv("PUSH_TARGET", "bark"),
    )
    try:
        await tg.run_until_disconnected()
    finally:
        await http_client.aclose()


async def run_test_push() -> None:
    async with httpx.AsyncClient(timeout=12.0) as client:
        await send_push(
            client,
            PushNotification(
                title="GhostGram v2",
                body="Push Bridge работает! Нажми, чтобы открыть GhostGram.",
                deep_link="tg://",
            ),
        )
    log.info("Test push sent successfully!")


def main() -> None:
    load_dotenv()
    parser = argparse.ArgumentParser(description="GhostGram v2 Standalone Push Bridge")
    parser.add_argument("--test-push", action="store_true", help="Send a test push to Bark/ntfy and exit")
    args = parser.parse_args()

    if args.test_push:
        asyncio.run(run_test_push())
    else:
        asyncio.run(run_bridge())


if __name__ == "__main__":
    main()
