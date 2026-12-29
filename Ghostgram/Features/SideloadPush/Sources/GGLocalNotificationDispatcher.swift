import Foundation
import UIKit
import UserNotifications
import Intents
import Postbox
import SwiftSignalKit
import TelegramCore
import AccountContext
import AppBundle
import GGCore
import GGFeaturesShared

/// Observes `account.stateManager.notificationMessages` for each active account and delivers
/// native local notifications directly from Ghostgram when the app is in the background.
/// Never marks any chat or message as read (fully compatible with Ghost Mode).
final class GGLocalNotificationDispatcher {
    static let shared = GGLocalNotificationDispatcher()

    private let lock = NSLock()
    private let deliveryQueue = DispatchQueue(label: "org.ghostgram.sideload.localNotify", qos: .userInitiated)
    private let persistQueue = DispatchQueue(label: "org.ghostgram.sideload.persist", qos: .utility)
    private let avatarCache: NSCache<NSString, INImage> = {
        let cache = NSCache<NSString, INImage>()
        cache.countLimit = 128
        return cache
    }()
    private var disposables: [AccountRecordId: Disposable] = [:]
    private var readDisposables: [AccountRecordId: Disposable] = [:]
    private var deliveredMessageIds: Set<String> = []
    private var deliveredOrder: [String] = []
    private var isAppActive = true
    private var pendingPersist: DispatchWorkItem?
    private var pendingEmptyCleanup: DispatchWorkItem?
    private var pendingReadClear: DispatchWorkItem?
    private var pendingReadMaxByAccount: [Int64: [Int64: MessageId]] = [:]
    private var iconImageNamesByName: [String: String] = [:]
    private var activeAppIconName: String = "Ghost"
    private let maxTrackedIds = 512

    private let historyKey = "gg.sideload.delivered.v1"

    private init() {
        self.deliveredOrder = UserDefaults.standard.stringArray(forKey: self.historyKey) ?? []
        self.deliveredMessageIds = Set(self.deliveredOrder)
    }

    func setAppActive(_ active: Bool) {
        self.lock.lock()
        self.isAppActive = active
        self.lock.unlock()
    }

    func attach(context: AccountContext) {
        let accountId = context.account.id
        let accountPeerId = context.account.peerId
        let mediaBox = context.account.postbox.mediaBox

        let availableIcons = context.sharedContext.applicationBindings.getAvailableAlternateIcons()
        var iconMap: [String: String] = [:]
        for icon in availableIcons {
            iconMap[icon.name] = icon.imageName
        }
        let systemActive = context.sharedContext.applicationBindings.getAlternateIconName()
        let resolvedActive = systemActive ?? availableIcons.first(where: { $0.isDefault })?.name ?? "Ghost"

        let currentlyActive = UIApplication.shared.applicationState == .active
        self.lock.lock()
        self.iconImageNamesByName = iconMap
        self.activeAppIconName = resolvedActive
        self.isAppActive = currentlyActive
        self.disposables[accountId]?.dispose()
        let disposable = context.account.stateManager.notificationMessages.start(next: { [weak self] messageList in
            guard let self, !messageList.isEmpty else {
                return
            }
            self.deliveryQueue.async {
                self.handleNotificationMessages(
                    messageList,
                    accountId: accountId,
                    accountPeerId: accountPeerId,
                    mediaBox: mediaBox
                )
            }
        })
        self.disposables[accountId] = disposable
        self.readDisposables[accountId]?.dispose()
        let readDisposable = context.account.stateManager.appliedIncomingReadMessages.start(next: { [weak self] ids in
            guard let self, !ids.isEmpty else {
                return
            }
            self.deliveryQueue.async {
                self.clearDeliveredNotifications(for: ids, accountId: accountId)
            }
        })
        self.readDisposables[accountId] = readDisposable
        self.lock.unlock()
    }

    func detach(accountId: AccountRecordId) {
        self.lock.lock()
        self.disposables.removeValue(forKey: accountId)?.dispose()
        self.readDisposables.removeValue(forKey: accountId)?.dispose()
        self.lock.unlock()
    }

    private func clearDeliveredNotifications(for readIds: [MessageId], accountId: AccountRecordId) {
        guard GGSideloadPushSettings.autoClearRead.value else {
            return
        }
        let accountKey = accountId.int64
        var maxByPeer = self.pendingReadMaxByAccount[accountKey] ?? [:]
        var changed = false
        for id in readIds {
            let key = id.peerId.toInt64()
            if let existing = maxByPeer[key] {
                if existing < id {
                    maxByPeer[key] = id
                    changed = true
                }
            } else {
                maxByPeer[key] = id
                changed = true
            }
        }
        guard changed else {
            return
        }
        self.pendingReadMaxByAccount[accountKey] = maxByPeer
        if self.pendingReadClear != nil {
            return
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingReadClear = nil
            let batch = self.pendingReadMaxByAccount
            self.pendingReadMaxByAccount.removeAll()
            guard !batch.isEmpty else { return }
            UNUserNotificationCenter.current().getDeliveredNotifications { notifications in
                var toRemove: [String] = []
                for note in notifications {
                    let idString = note.request.identifier
                    guard idString.hasPrefix("gg.local.") else { continue }
                    let parts = idString.split(separator: ".")
                    if parts.count == 6,
                       let accVal = Int64(parts[2]),
                       let peerVal = Int64(parts[3]),
                       let nsVal = Int32(parts[4]),
                       let msgVal = Int32(parts[5]),
                       let maxByPeer = batch[accVal],
                       let maxRead = maxByPeer[peerVal] {
                        let msgId = MessageId(peerId: PeerId(peerVal), namespace: nsVal, id: msgVal)
                        if msgId <= maxRead {
                            toRemove.append(idString)
                        }
                    }
                }
                if !toRemove.isEmpty {
                    UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: toRemove)
                }
            }
        }
        self.pendingReadClear = work
        self.deliveryQueue.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    func clearDeliveredNotifications(forPeer peerId: PeerId, accountId: AccountRecordId) {
        guard GGSideloadPushSettings.autoClearRead.value else {
            return
        }
        let prefix = "gg.local.\(accountId.int64).\(peerId.toInt64())."
        UNUserNotificationCenter.current().getDeliveredNotifications { notifications in
            var toRemove: [String] = []
            for note in notifications {
                if note.request.identifier.hasPrefix(prefix) {
                    toRemove.append(note.request.identifier)
                }
            }
            if !toRemove.isEmpty {
                UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: toRemove)
            }
        }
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

    func sendTestLocalNotification(context: AccountContext? = nil, completion: @escaping (Bool) -> Void) {
        self.requestPermissionIfNeeded { [weak self] granted in
            guard let self, granted else {
                completion(false)
                return
            }
            let deliver: (UIImage?) -> Void = { senderImg in
                let content = UNMutableNotificationContent()
                content.title = "Ghostgram"
                content.body = GGStrings.SideloadPush.Test.localBody
                content.sound = .default
                content.threadIdentifier = "gg.sideload.test"

                var delivered: UNNotificationContent = content
                if #available(iOS 15.0, *), GGSideloadPushSettings.showAvatars.value {
                    let appIcon = self.resolveConfiguredAppIconUIImage(context: context)
                    let mode = GGSideloadPushSettings.avatarMode.value
                    if let rendered = GGNotificationAvatarHelper.renderNotificationAvatarData(
                        senderImage: senderImg,
                        appIconImage: appIcon,
                        mode: mode,
                        customIconSelected: !GGSideloadPushSettings.avatarBadgeIcon.value.isEmpty
                    ) {
                        let image = INImage(imageData: rendered)
                        let sender = INPerson(
                            personHandle: INPersonHandle(value: "gg.sideload.test", type: .unknown),
                            nameComponents: nil,
                            displayName: "Ghostgram",
                            image: image,
                            contactIdentifier: nil,
                            customIdentifier: "gg.sideload.test",
                            isMe: false,
                            suggestionType: .none
                        )
                        let recipient = INPerson(
                            personHandle: INPersonHandle(value: "me", type: .unknown),
                            nameComponents: nil,
                            displayName: nil,
                            image: nil,
                            contactIdentifier: nil,
                            customIdentifier: "me",
                            isMe: true,
                            suggestionType: .none
                        )
                        let intent = INSendMessageIntent(
                            recipients: [recipient],
                            outgoingMessageType: .outgoingMessageText,
                            content: content.body,
                            speakableGroupName: nil,
                            conversationIdentifier: "gg.sideload.test",
                            serviceName: nil,
                            sender: sender,
                            attachments: nil
                        )
                        intent.setImage(image, forParameterNamed: \.sender)
                        if let updated = try? content.updating(from: intent) {
                            delivered = updated
                        }
                    }
                }

                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1.0, repeats: false)
                let request = UNNotificationRequest(
                    identifier: "gg.sideload.test.\(UUID().uuidString)",
                    content: delivered,
                    trigger: trigger
                )
                UNUserNotificationCenter.current().add(request) { error in
                    DispatchQueue.main.async {
                        completion(error == nil)
                    }
                }
            }

            if let context {
                let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
                |> take(1)
                |> deliverOnMainQueue).start(next: { peer in
                    var img: UIImage?
                    if let peer, let res = smallestImageRepresentation(peer.profileImageRepresentations)?.resource,
                       let path = context.account.postbox.mediaBox.completedResourcePath(res),
                       let data = try? Data(contentsOf: URL(fileURLWithPath: path)) {
                        img = UIImage(data: data)
                    }
                    deliver(img)
                })
            } else {
                deliver(nil)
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
        self.lock.lock()
        let active = self.isAppActive
        self.lock.unlock()
        guard !active else {
            return
        }
        guard !messageList.isEmpty else {
            return
        }

        for (messages, _, notify, threadData) in messageList {
            guard notify, !messages.isEmpty else {
                continue
            }
            var seenGroupingKeys = Set<Int64>()
            for message in messages {
                if let groupingKey = message.groupingKey, !seenGroupingKeys.insert(groupingKey).inserted {
                    continue
                }
                self.scheduleLocalNotification(
                    for: message,
                    threadData: threadData,
                    accountId: accountId,
                    accountPeerId: accountPeerId,
                    mediaBox: mediaBox
                )
            }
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

        let peerId = message.id.peerId
        if let peer = message.peers[peerId] {
            if peer is TelegramGroup {
                if !GGSideloadPushSettings.includeGroups.value {
                    return
                }
            } else if let channel = peer as? TelegramChannel {
                switch channel.info {
                case .broadcast:
                    if !GGSideloadPushSettings.includeChannels.value {
                        return
                    }
                case .group:
                    if !GGSideloadPushSettings.includeGroups.value {
                        return
                    }
                }
            }
        }

        let isSilent = (filterDecision == .silent) || isServerMuted || !GGSideloadPushSettings.soundEnabled.value
        let privacyHidden = GGContentPrivacyHooks.hidesContent(accountId: accountId, peerId: peerId)
        let showsSender = !privacyHidden && GGSideloadPushSettings.showSenderName.value
        let showsText = !privacyHidden && GGSideloadPushSettings.showMessageText.value

        guard let chatTitle = self.resolveChatTitle(for: message) else { return }
        guard !message.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
              message.media.contains(where: { !($0 is TelegramMediaAction) }) else { return }
        let authorTitle = showsSender ? self.resolveAuthorTitle(for: message, chatTitle: chatTitle) : nil
        let bodyText: String
        if showsText {
            bodyText = self.formatMessageBody(message)
        } else {
            bodyText = GGStrings.SideloadPush.Notification.hiddenBody
        }

        let isForumOrMonoforum: Bool
        if let channel = message.peers[peerId] as? TelegramChannel {
            isForumOrMonoforum = channel.flags.contains(.isForum) || channel.flags.contains(.isMonoforum)
        } else {
            isForumOrMonoforum = false
        }

        let content = UNMutableNotificationContent()
        content.title = showsSender ? chatTitle : "Ghostgram"
        if showsSender {
            if isForumOrMonoforum, let threadTitle = threadData?.info.title, !threadTitle.isEmpty {
                content.subtitle = authorTitle.map { "\(threadTitle) - \($0)" } ?? threadTitle
            } else if let authorTitle {
                content.subtitle = authorTitle
            }
        }
        content.body = bodyText
        content.sound = isSilent ? nil : .default
        content.categoryIdentifier = "c"
        content.threadIdentifier = "gg.sideload.peer.\(accountId.int64).\(peerId.toInt64())"
        if #available(iOS 15.0, *) {
            content.interruptionLevel = isSilent ? .passive : .active
        }

        var userInfo: [AnyHashable: Any] = [
            "accountId": accountId.int64,
            "peerId": peerId.toInt64(),
            "messageId.namespace": message.id.namespace,
            "messageId.id": message.id.id,
            "gg.localKeepAlive": true
        ]
        // Only pass threadId for real Forum / MonoForum groups — NEVER for broadcast channels (ТГК),
        // otherwise tapping a channel push opens a broken infinite-loading "Replies" thread!
        if isForumOrMonoforum, let threadId = message.threadId {
            userInfo["threadId"] = threadId
        }
        content.userInfo = userInfo

        self.markDelivered(requestId)
        let taskLock = NSLock()
        var bgTask = UIBackgroundTaskIdentifier.invalid
        let finishBgTask: () -> Void = {
            taskLock.lock()
            let taskToEnd = bgTask
            bgTask = .invalid
            taskLock.unlock()
            if taskToEnd != .invalid {
                UIApplication.shared.endBackgroundTask(taskToEnd)
            }
        }
        let startedTask = UIApplication.shared.beginBackgroundTask(withName: "gg.localPush") {
            finishBgTask()
        }
        taskLock.lock()
        bgTask = startedTask
        taskLock.unlock()

        var delivered: UNNotificationContent = content
        // Never expose hidden senders, locked chats or secret chat avatars to Siri.
        let avatarMode = GGSideloadPushSettings.avatarMode.value
        let allowAvatarIntent = showsSender && GGSideloadPushSettings.showAvatars.value && peerId.namespace != Namespaces.Peer.SecretChat
        if #available(iOS 15.0, *), allowAvatarIntent,
           let image = self.cachedAvatarImage(peer: message.peers[peerId], peerId: peerId, mediaBox: mediaBox, mode: avatarMode) {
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
            finishBgTask()
            guard let self else { return }
            if error == nil {
                self.scheduleEmptyCleanup()
                return
            }
            self.lock.lock()
            self.deliveredMessageIds.remove(requestId)
            self.deliveredOrder.removeAll { $0 == requestId }
            self.schedulePersistLocked()
            self.lock.unlock()
        }
    }

    private func scheduleEmptyCleanup() {
        self.persistQueue.async { [weak self] in
            guard let self else { return }
            self.pendingEmptyCleanup?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.pendingEmptyCleanup = nil
                GGEmptyNotifications.removeDelivered()
            }
            self.pendingEmptyCleanup = work
            self.persistQueue.asyncAfter(deadline: .now() + 0.55, execute: work)
        }
    }

    private func resolveConfiguredAppIconUIImage(context: AccountContext? = nil) -> UIImage? {
        let configured = GGSideloadPushSettings.avatarBadgeIcon.value
        if let context {
            let icons = context.sharedContext.applicationBindings.getAvailableAlternateIcons()
            let targetName = configured.isEmpty
                ? (context.sharedContext.applicationBindings.getAlternateIconName() ?? icons.first(where: { $0.isDefault })?.name ?? "Ghost")
                : configured
            if let match = icons.first(where: { $0.name == targetName }),
               let img = UIImage(named: match.imageName, in: getAppBundle(), compatibleWith: nil) {
                return img
            }
        }
        self.lock.lock()
        let map = self.iconImageNamesByName
        let fallbackActive = self.activeAppIconName
        self.lock.unlock()
        let targetName = configured.isEmpty ? fallbackActive : configured
        if let imageName = map[targetName],
           let img = UIImage(named: imageName, in: getAppBundle(), compatibleWith: nil) {
            return img
        }
        return nil
    }

    private func cachedAvatarImage(peer: Peer?, peerId: PeerId, mediaBox: MediaBox, mode: String) -> INImage? {
        let selectedIconName = GGSideloadPushSettings.avatarBadgeIcon.value
        let resource = peer.flatMap { smallestImageRepresentation($0.profileImageRepresentations)?.resource }
        let resKey = resource?.id.stringRepresentation ?? "none"
        let cacheKey = "\(peerId.toInt64())|\(resKey)|\(mode)|\(selectedIconName)" as NSString
        if let cached = self.avatarCache.object(forKey: cacheKey) {
            return cached
        }

        var senderUIImage: UIImage?
        if let resource, let path = mediaBox.completedResourcePath(resource),
           let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe),
           !data.isEmpty {
            senderUIImage = UIImage(data: data)
        }
        if mode != "appIconOnly" && senderUIImage == nil {
            return nil
        }

        let appIconImg = self.resolveConfiguredAppIconUIImage()
        guard let pngData = GGNotificationAvatarHelper.renderNotificationAvatarData(
            senderImage: senderUIImage,
            appIconImage: appIconImg,
            mode: mode,
            customIconSelected: !selectedIconName.isEmpty
        ) else {
            return nil
        }
        let image = INImage(imageData: pngData)
        self.avatarCache.setObject(image, forKey: cacheKey)
        return image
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
            self.schedulePersistLocked()
        }
    }

    private func schedulePersistLocked() {
        self.pendingPersist?.cancel()
        let snapshot = self.deliveredOrder
        let key = self.historyKey
        let work = DispatchWorkItem {
            UserDefaults.standard.set(snapshot, forKey: key)
        }
        self.pendingPersist = work
        self.persistQueue.asyncAfter(deadline: .now() + 0.5, execute: work)
    }
}
