"""Pure formatting, deep-link, and payload builders for GhostGram v2 Push Bridge."""

from __future__ import annotations

from dataclasses import dataclass
from typing import Any, Optional
from urllib.parse import urlparse


@dataclass(frozen=True)
class PushNotification:
    title: str
    body: str
    deep_link: str
    subtitle: str = ""
    muted: bool = False


def build_deep_link(
    *,
    peer_kind: str,
    peer_id: int,
    message_id: Optional[int] = None,
    username: Optional[str] = None,
) -> str:
    """Build a `tg://` deep link that jumps straight into GhostGram on iOS."""
    if username:
        clean = username.lstrip("@")
        if message_id:
            return f"tg://resolve?domain={clean}&post={message_id}"
        return f"tg://resolve?domain={clean}"

    if peer_kind == "channel":
        raw_id = str(abs(peer_id))
        if raw_id.startswith("100") and len(raw_id) > 10:
            raw_id = raw_id[3:]
        if message_id:
            return f"tg://privatepost?channel={raw_id}&post={message_id}"
        return f"tg://openmessage?chat_id={raw_id}"

    if peer_kind == "group":
        return f"tg://openmessage?chat_id={abs(peer_id)}"

    return f"tg://openmessage?user_id={abs(peer_id)}"


def format_notification(
    *,
    chat_title: str,
    sender_name: Optional[str],
    text: str,
    media_label: Optional[str],
    deep_link: str,
    preview_mode: str = "full",
    muted: bool = False,
) -> PushNotification:
    """Format title/subtitle/body according to the user's privacy setting."""
    mode = (preview_mode or "full").lower().strip()
    clean_chat = (chat_title or "").strip() or "GhostGram"
    clean_sender = (sender_name or "").strip()
    if clean_sender == clean_chat:
        clean_sender = ""

    if mode == "hidden":
        return PushNotification(
            title="GhostGram",
            subtitle="",
            body="Новое сообщение",
            deep_link=deep_link,
            muted=muted,
        )

    if mode == "sender_only":
        return PushNotification(
            title=clean_chat,
            subtitle=clean_sender,
            body="Новое сообщение",
            deep_link=deep_link,
            muted=muted,
        )

    clean_text = (text or "").strip()
    if media_label and clean_text:
        body = f"{media_label} {clean_text}"
    elif media_label:
        body = media_label
    elif clean_text:
        body = clean_text
    else:
        body = "Новое сообщение"

    if len(body) > 350:
        body = body[:347] + "..."

    return PushNotification(
        title=clean_chat,
        subtitle=clean_sender,
        body=body,
        deep_link=deep_link,
        muted=muted,
    )


def build_bark_request(
    bark_url: str,
    notification: PushNotification,
    *,
    group: str = "GhostGram",
    sound: str = "minuet",
) -> tuple[str, dict[str, Any]]:
    """Return `(endpoint_url, json_payload)` for Bark HTTP POST /push."""
    raw = (bark_url or "").strip().rstrip("/")
    if not raw:
        raise ValueError("BARK_URL is empty")

    device_key: Optional[str] = None
    if raw.startswith("http://") or raw.startswith("https://"):
        parsed = urlparse(raw)
        segments = [seg for seg in parsed.path.split("/") if seg]
        if len(segments) == 1 and segments[0] != "push":
            endpoint = f"{parsed.scheme}://{parsed.netloc}/push"
            device_key = segments[0]
        else:
            endpoint = raw if raw.endswith("/push") else f"{raw}/push"
    else:
        endpoint = "https://api.day.app/push"
        device_key = raw

    payload: dict[str, Any] = {
        "title": notification.title,
        "body": notification.body,
        "group": group or "GhostGram",
        "level": "passive" if notification.muted else "timeSensitive",
        "url": notification.deep_link,
        "isArchive": 1,
    }
    if device_key:
        payload["device_key"] = device_key
    if notification.subtitle:
        payload["subtitle"] = notification.subtitle
    if sound:
        payload["sound"] = sound
    return endpoint, payload


def parse_id_set(raw: str) -> set[int]:
    result: set[int] = set()
    for part in (raw or "").split(","):
        cleaned = part.strip()
        if not cleaned:
            continue
        try:
            result.add(int(cleaned))
        except ValueError:
            continue
    return result
