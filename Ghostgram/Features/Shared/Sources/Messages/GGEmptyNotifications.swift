import Foundation
import UserNotifications
import GGCore

/// Pushes that must show nothing: read or deleted on another device, read reactions and stories, a
/// muted chat, logout, a hidden account, a pinned message or a mention whose notifications are turned
/// off. Telegram's extension drops them by handing iOS an empty content, which works only with
/// Apple's `com.apple.developer.usernotifications.filtering` entitlement (the official app only).
/// Without it iOS shows the server's own text («У вас новое сообщение») or an empty banner.
///
/// The old Ghostgram's fix (Swiftgram's, made the default there): such a push is delivered as a
/// passive placeholder — no sound, no banner, no lit screen — in its own thread, and removed from
/// Notification Center: by the extension right after it is delivered, at the next push, and when the
/// app becomes active (what the extension did not live to remove). The thread name is the old
/// client's, so its leftovers go too. Always on, no setting.
public enum GGEmptyNotifications {
    public static let threadIdentifier = "empty-notification"

    /// Mirrored from Sideload Push (`localKeepAlive || webPushEnabled`) into App Group shared settings
    /// so both the main app and NotificationService drop undecryptable APNs fallback alerts.
    public static let suppressGenericFallbacks = GGSetting<Bool>(
        "sideloadPush.suppressGenericFallbacks",
        default: false,
        scope: .appGroup,
        flags: [.extensions, .noExport]
    )

    private static let queue = DispatchQueue(label: "org.ghostgram.emptyNotifications", qos: .utility)

    /// Nothing visible: no title, subtitle, text (`attributedBody` included — custom emoji, iOS 18)
    /// or attachment.
    public static func isEmpty(_ content: UNNotificationContent) -> Bool {
        if !content.title.isEmpty || !content.subtitle.isEmpty || !content.body.isEmpty || !content.attachments.isEmpty {
            return false
        }
        if #available(iOS 18.0, *), content.responds(to: NSSelectorFromString("attributedBody")) {
            if let attributedBody = content.value(forKey: "attributedBody") as? NSAttributedString, attributedBody.length != 0 {
                return false
            }
        }
        return true
    }

    /// What to hand to the system instead of an empty content; the badge stays (a read on another
    /// device lowers it).
    public static func placeholder(badge: NSNumber?) -> UNNotificationContent {
        let content = UNMutableNotificationContent()
        // An empty title would make the content empty again: iOS then shows the original push.
        content.title = " "
        content.threadIdentifier = GGEmptyNotifications.threadIdentifier
        content.badge = badge
        if #available(iOS 15.0, *) {
            content.interruptionLevel = .passive
            content.relevanceScore = 0.0
        }
        return content
    }

    /// Raw APNs fallback only. Locked and intentionally redacted messages have a different key.
    public static func isGenericFallback(_ content: UNNotificationContent) -> Bool {
        if content.userInfo["gg.localKeepAlive"] as? Bool == true {
            return false
        }
        guard content.subtitle.isEmpty, content.attachments.isEmpty else {
            return false
        }
        let title = content.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard title.isEmpty || title == "ghostgram" || title == "telegram" else {
            return false
        }
        if let aps = content.userInfo["aps"] as? [String: Any] {
            if let alert = aps["alert"] as? [String: Any] {
                if let locKey = alert["loc-key"] as? String {
                    if locKey == "PUSH_ENCRYPTED_MESSAGE" {
                        return true
                    }
                    if locKey == "PUSH_LOCKED_MESSAGE" {
                        return false
                    }
                }
                if let body = alert["body"] as? String, self.isGenericBody(body) {
                    return true
                }
            } else if let alertText = aps["alert"] as? String, self.isGenericBody(alertText) {
                return true
            }
        }
        if content.threadIdentifier == "gg.pending-push" {
            return true
        }
        return self.isGenericBody(content.body)
    }

    private static func isGenericBody(_ raw: String) -> Bool {
        let body = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return body == "you have a new message"
            || body == "у вас новое сообщение"
            || body == "у вас нове повідомлення"
            || body == "لديك رسالة جديدة"
    }

    private static func messageKey(_ content: UNNotificationContent) -> String? {
        let info = content.userInfo
        func number(_ key: String) -> Int64? {
            if let value = info[key] as? NSNumber { return value.int64Value }
            if let value = info[key] as? String { return Int64(value) }
            return nil
        }
        guard let account = number("accountId"), let peer = number("peerId"),
              let id = number("msg_id") ?? number("messageId.id"), id > 0 else { return nil }
        return "\(account)/\(peer)/\(id)"
    }

    /// Keep a normal alert if it exists. When Sideload Push is active (or any local Keep-Alive
    /// notification is delivered), remove every undecryptable generic APNs fallback immediately,
    /// because raw APNs pushes carry no decrypted peerId/msg_id and unique encrypted `p` blobs.
    private static func redundantRequests(_ notifications: [UNNotification]) -> [String] {
        var local = Set<String>()
        var remote = Set<String>()
        var hasAnyLocalKeepAlive = false
        for note in notifications {
            let content = note.request.content
            if content.userInfo["gg.localKeepAlive"] as? Bool == true {
                hasAnyLocalKeepAlive = true
            }
            guard let key = messageKey(content), !isGenericFallback(content) else { continue }
            if content.userInfo["gg.localKeepAlive"] as? Bool == true {
                local.insert(key)
            } else if note.request.trigger is UNPushNotificationTrigger {
                remote.insert(key)
            }
        }
        let dropAllGeneric = self.suppressGenericFallbacks.value || hasAnyLocalKeepAlive
        var seen = Set<String>()
        var duplicates: [String] = []
        for note in notifications.sorted(by: { $0.date > $1.date }) {
            let content = note.request.content
            let key = messageKey(content)
            if isGenericFallback(content) {
                if dropAllGeneric {
                    duplicates.append(note.request.identifier)
                } else if let key {
                    if local.contains(key) || remote.contains(key) || !seen.insert(key).inserted {
                        duplicates.append(note.request.identifier)
                    }
                } else if let payload = content.userInfo["p"] as? String, !payload.isEmpty,
                          !seen.insert("apns/" + payload).inserted {
                    duplicates.append(note.request.identifier)
                }
            } else if let key, local.contains(key), remote.contains(key),
                      content.userInfo["gg.localKeepAlive"] as? Bool == true {
                duplicates.append(note.request.identifier)
            }
        }
        return duplicates
    }

    /// Removes the placeholders in Notification Center. With `waitingFor`, polls every 0.1 s (up to
    /// `attempts` times) until that request has been delivered: right after `contentHandler` it is not
    /// there yet, and an older placeholder found first must not end the wait.
    public static func removeDelivered(waitingFor requestIdentifier: String? = nil, attempts: Int = 30) {
        UNUserNotificationCenter.current().getDeliveredNotifications(completionHandler: { notifications in
            var identifiers = self.redundantRequests(notifications)
            let foundRequest = requestIdentifier == nil || notifications.contains { $0.request.identifier == requestIdentifier }
            for notification in notifications where notification.request.content.threadIdentifier == GGEmptyNotifications.threadIdentifier {
                identifiers.append(notification.request.identifier)
            }
            if !identifiers.isEmpty {
                UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: identifiers)
            }
            if !foundRequest && attempts > 1 {
                GGEmptyNotifications.queue.asyncAfter(deadline: .now() + 0.1, execute: {
                    GGEmptyNotifications.removeDelivered(waitingFor: requestIdentifier, attempts: attempts - 1)
                })
            }
        })
    }
}
