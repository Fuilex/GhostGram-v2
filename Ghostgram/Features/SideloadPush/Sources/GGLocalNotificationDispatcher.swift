import Foundation
import UIKit
import UserNotifications
import Intents
import Postbox
import SwiftSignalKit
import TelegramCore
import AccountContext
import GGCore
import GGFeaturesShared

/// Observes `account.stateManager.notificationMessages` for each active account and delivers
/// native local notifications directly from Ghostgram when the app is in the background.
/// Never marks any chat or message as read (fully compatible with Ghost Mode).
final class GGLocalNotificationDispatcher {
    static let shared = GGLocalNotificationDispatcher()

    private let lock = NSLock()
    private var disposables: [AccountRecordId: Disposable] = [:]
    private var deliveredMessageIds: Set<String> = []
    private var deliveredOrder: [String] = []
    private let maxTrackedIds = 512

    private let historyKey = "gg.sideload.delivered.v1"

    private init() {
        self.deliveredOrder = UserDefaults.standard.stringArray(forKey: self.historyKey) ?? []
        self.deliveredMessageIds = Set(self.deliveredOrder)
    }

    func attach(context: AccountContext) {
        let accountId = context.account.id
        let accountPeerId = context.account.peerId
        let mediaBox = context.account.postbox.mediaBox

        self.lock.lock()
        self.disposables[accountId]?.dispose()
        let disposable = (context.account.stateManager.notificationMessages
        |> deliverOnMainQueue).start(next: { [weak self] messageList in
            self?.handleNotificationMessages(
                messageList,
                accountId: accountId,
                accountPeerId: accountPeerId,
                mediaBox: mediaBox
            )
        })
        self.disposables[accountId] = disposable
        self.lock.unlock()
    }

    func detach(accountId: AccountRecordId) {
        self.lock.lock()
        self.disposables.removeValue(forKey: accountId)?.dispose()
        self.lock.unlock()
    }

    func requestPermissionIfNeeded(completion: ((Bool) -> Void)? = nil) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            if let completion {
                DispatchQueue.main.async {
                    completion(granted)
                }
            }
        }
    }

    func sendTestLocalNotification(completion: @escaping (Bool) -> Void) {
        self.requestPermissionIfNeeded { granted in
            guard granted else {
                completion(false)
                return
            }
            let content = UNMutableNotificationContent()
            content.title = "Ghostgram"
            content.body = GGStrings.SideloadPush.Test.localBody
            content.sound = .default
            content.threadIdentifier = "gg.sideload.test"
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1.0, repeats: false)
            let request = UNNotificationRequest(
                identifier: "gg.sideload.test.\(UUID().uuidString)",
                content: content,
                trigger: trigger
            )
            UNUserNotificationCenter.current().add(request) { error in
                DispatchQueue.main.async {
                    completion(error == nil)
                }
            }
        }
    }

    private func handleNotificationMessages(
        _ messageList: [([Message], PeerGroupId, Bool, MessageHistoryThreadData?)],
        accountId: AccountRecordId,
        accountPeerId: PeerId,
        mediaBox: MediaBox
    ) {
        guard GGSideloadPushSettings.localKeepAlive.value else {
            return
        }
        guard UIApplication.shared.applicationState != .active else {
            return
        }
        guard !messageList.isEmpty else {
            return
        }

        for (messages, _, notify, threadData) in messageList {
            guard notify, let firstMessage = messages.first else {
                continue
            }
            self.scheduleLocalNotification(
                for: firstMessage,
                threadData: threadData,
                accountId: accountId,
                accountPeerId: accountPeerId,
                mediaBox: mediaBox
            )
        }
    }

    private func scheduleLocalNotification(
        for message: Message,
        threadData: MessageHistoryThreadData?,
        accountId: AccountRecordId,
        accountPeerId: PeerId,
        mediaBox: MediaBox
    ) {
        // Deduplicate in case a batch re-emits the same message id.
        let requestId = "gg.local.\(accountId.int64).\(message.id.peerId.toInt64()).\(message.id.namespace).\(message.id.id)"
        if self.hasDelivered(requestId) {
            return
        }

        // Skip outgoing non-scheduled Saved Messages and imported forwards.
        if message.id.peerId == accountPeerId && !message.flags.contains(.WasScheduled) {
            return
        }
        if let forwardInfo = message.forwardInfo, forwardInfo.flags.contains(.isImported) {
            return
        }
        for media in message.media {
            if let action = media as? TelegramMediaAction {
                if case .messageAutoremoveTimeoutUpdated = action.action {
                    return
                } else if case .conferenceCall = action.action {
                    return
                }
            }
        }

        // Respect Ghostgram pinned/mention delivery filters.
        let filterDecision = GGNotificationFilter.inAppDecision(message: message, accountId: accountId)
        if filterDecision == .disabled {
            return
        }

        let isServerMuted = message.attributes.contains(where: { attribute in
            if let info = attribute as? NotificationInfoMessageAttribute {
                return info.flags.contains(.muted)
            }
            return false
        })
        if isServerMuted && !GGSideloadPushSettings.includeMuted.value {
            return
        }

        let isSilent = (filterDecision == .silent) || isServerMuted
        let peerId = message.id.peerId
        let hidesText = GGSideloadPushSettings.hidePreview.value || GGContentPrivacyHooks.hidesContent(accountId: accountId, peerId: peerId)

        guard let chatTitle = self.resolveChatTitle(for: message) else { return }
        guard !message.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
              message.media.contains(where: { !($0 is TelegramMediaAction) }) else { return }
        let authorTitle = self.resolveAuthorTitle(for: message, chatTitle: chatTitle)
        let bodyText: String
        if hidesText {
            bodyText = GGStrings.SideloadPush.Notification.hiddenBody
        } else {
            bodyText = self.formatMessageBody(message)
        }

        let content = UNMutableNotificationContent()
        content.title = hidesText ? "Ghostgram" : chatTitle
        if !hidesText {
            if let threadTitle = threadData?.info.title, !threadTitle.isEmpty {
                content.subtitle = authorTitle.map { "\(threadTitle) · \($0)" } ?? threadTitle
            } else if let authorTitle {
                content.subtitle = authorTitle
            }
        }
        content.body = bodyText
        content.sound = isSilent ? nil : .default
        content.categoryIdentifier = "c"
        content.threadIdentifier = "gg.sideload.peer.\(accountId.int64).\(peerId.toInt64())"

        var userInfo: [AnyHashable: Any] = [
            "accountId": accountId.int64,
            "peerId": peerId.toInt64(),
            "messageId.namespace": message.id.namespace,
            "messageId.id": message.id.id,
            "gg.localKeepAlive": true
        ]
        if let threadId = message.threadId {
            userInfo["threadId"] = threadId
        }
        content.userInfo = userInfo

        self.markDelivered(requestId)
        var delivered: UNNotificationContent = content
        // Never expose hidden previews, secret chats or their avatars to Siri.
        if #available(iOS 15.0, *), !hidesText, peerId.namespace != Namespaces.Peer.SecretChat,
           let peer = message.peers[peerId],
           let resource = smallestImageRepresentation(peer.profileImageRepresentations)?.resource,
           let path = mediaBox.completedResourcePath(resource),
           let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe), !data.isEmpty {
            let image = INImage(imageData: data)
            let sender = INPerson(personHandle: INPersonHandle(value: content.threadIdentifier, type: .unknown),
                                  nameComponents: nil, displayName: chatTitle, image: image,
                                  contactIdentifier: nil, customIdentifier: content.threadIdentifier,
                                  isMe: false, suggestionType: .none)
            let recipient = INPerson(personHandle: INPersonHandle(value: String(accountPeerId.toInt64()), type: .unknown),
                                     nameComponents: nil, displayName: nil, image: nil, contactIdentifier: nil,
                                     customIdentifier: String(accountId.int64), isMe: true, suggestionType: .none)
            let intent = INSendMessageIntent(recipients: [recipient], outgoingMessageType: .outgoingMessageText,
                                             content: content.body, speakableGroupName: nil,
                                             conversationIdentifier: content.threadIdentifier, serviceName: nil,
                                             sender: sender, attachments: nil)
            intent.setImage(image, forParameterNamed: \.sender)
            let interaction = INInteraction(intent: intent, response: nil)
            interaction.direction = .incoming
            interaction.donate(completion: nil)
            if let updated = try? content.updating(from: intent) {
                delivered = updated
            }
        }
        let request = UNNotificationRequest(identifier: requestId, content: delivered, trigger: nil)
        UNUserNotificationCenter.current().add(request) { [weak self] error in
            guard let self else { return }
            if error == nil {
                GGEmptyNotifications.removeDelivered(waitingFor: requestId, attempts: 4)
                return
            }
            self.lock.lock()
            self.deliveredMessageIds.remove(requestId)
            self.deliveredOrder.removeAll { $0 == requestId }
            UserDefaults.standard.set(self.deliveredOrder, forKey: self.historyKey)
            self.lock.unlock()
        }
    }

    private func resolveChatTitle(for message: Message) -> String? {
        if let peer = message.peers[message.id.peerId] {
            let title = EnginePeer(peer).debugDisplayTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty {
                return title
            }
        }
        return nil
    }

    private func resolveAuthorTitle(for message: Message, chatTitle: String) -> String? {
        guard let author = message.author, author.id != message.id.peerId else {
            return nil
        }
        let name = EnginePeer(author).debugDisplayTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty || name == chatTitle {
            return nil
        }
        return name
    }

    private func formatMessageBody(_ message: Message) -> String {
        let trimmedText = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let mediaTag = self.mediaSummary(for: message.media)
        if let mediaTag {
            if !trimmedText.isEmpty {
                return "\(mediaTag) \(trimmedText)"
            }
            return mediaTag
        }
        if !trimmedText.isEmpty {
            return trimmedText
        }
        return GGStrings.SideloadPush.Notification.hiddenBody
    }

    private func mediaSummary(for mediaList: [Media]) -> String? {
        for media in mediaList {
            if media is TelegramMediaImage {
                return GGStrings.SideloadPush.Media.photo
            }
            if let file = media as? TelegramMediaFile {
                if file.isVoice {
                    return GGStrings.SideloadPush.Media.voice
                }
                if file.isInstantVideo {
                    return GGStrings.SideloadPush.Media.videoNote
                }
                if file.isSticker {
                    return GGStrings.SideloadPush.Media.sticker
                }
                if file.isAnimated {
                    return GGStrings.SideloadPush.Media.gif
                }
                if file.isVideo {
                    return GGStrings.SideloadPush.Media.video
                }
                if file.isMusic {
                    return GGStrings.SideloadPush.Media.audio
                }
                return GGStrings.SideloadPush.Media.document
            }
            if media is TelegramMediaMap {
                return GGStrings.SideloadPush.Media.location
            }
            if media is TelegramMediaContact {
                return GGStrings.SideloadPush.Media.contact
            }
            if media is TelegramMediaPoll {
                return GGStrings.SideloadPush.Media.poll
            }
        }
        return nil
    }

    private func hasDelivered(_ id: String) -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.deliveredMessageIds.contains(id)
    }

    private func markDelivered(_ id: String) {
        self.lock.lock()
        defer { self.lock.unlock() }
        if self.deliveredMessageIds.insert(id).inserted {
            self.deliveredOrder.append(id)
            if self.deliveredOrder.count > self.maxTrackedIds {
                let oldest = self.deliveredOrder.removeFirst()
                self.deliveredMessageIds.remove(oldest)
            }
            UserDefaults.standard.set(self.deliveredOrder, forKey: self.historyKey)
        }
    }
}
