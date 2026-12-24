import unittest
from formatter import (
    PushNotification,
    build_bark_request,
    build_deep_link,
    format_notification,
    parse_id_set,
)


class PushBridgeFormatterTests(unittest.TestCase):
    def test_deep_links(self):
        self.assertEqual(
            build_deep_link(peer_kind="user", peer_id=12345),
            "tg://openmessage?user_id=12345",
        )
        self.assertEqual(
            build_deep_link(peer_kind="group", peer_id=-98765),
            "tg://openmessage?chat_id=98765",
        )
        self.assertEqual(
            build_deep_link(peer_kind="channel", peer_id=-1001234567890, message_id=42),
            "tg://privatepost?channel=1234567890&post=42",
        )
        self.assertEqual(
            build_deep_link(peer_kind="channel", peer_id=-100123, message_id=7, username="@ghostgrama"),
            "tg://resolve?domain=ghostgrama&post=7",
        )

    def test_privacy_modes(self):
        full = format_notification(
            chat_title="Friends",
            sender_name="Ivan",
            text="Погнали!",
            media_label="📷 Фото",
            deep_link="tg://openmessage?chat_id=1",
            preview_mode="full",
        )
        self.assertEqual(full.title, "Friends")
        self.assertEqual(full.subtitle, "Ivan")
        self.assertEqual(full.body, "📷 Фото Погнали!")

        sender_only = format_notification(
            chat_title="Ivan",
            sender_name="Ivan",
            text="Secret",
            media_label=None,
            deep_link="tg://openmessage?user_id=1",
            preview_mode="sender_only",
        )
        self.assertEqual(sender_only.title, "Ivan")
        self.assertEqual(sender_only.subtitle, "")
        self.assertEqual(sender_only.body, "Новое сообщение")

        hidden = format_notification(
            chat_title="Ivan",
            sender_name="Ivan",
            text="Secret",
            media_label=None,
            deep_link="tg://openmessage?user_id=1",
            preview_mode="hidden",
        )
        self.assertEqual(hidden.title, "GhostGram")
        self.assertEqual(hidden.body, "Новое сообщение")

    def test_bark_payload(self):
        url, payload = build_bark_request(
            "https://api.day.app/MY_KEY/",
            PushNotification(title="Alex", body="Hi", deep_link="tg://openmessage?user_id=5"),
        )
        self.assertEqual(url, "https://api.day.app/push")
        self.assertEqual(payload["device_key"], "MY_KEY")
        self.assertEqual(payload["level"], "timeSensitive")
        self.assertEqual(payload["url"], "tg://openmessage?user_id=5")

    def test_id_set_parser(self):
        self.assertEqual(parse_id_set("123, -100456, bad, 789"), {123, -100456, 789})


if __name__ == "__main__":
    unittest.main()
