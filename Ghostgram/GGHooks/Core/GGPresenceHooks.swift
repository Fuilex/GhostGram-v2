// Compiled into TelegramCore (filegroup //Ghostgram/GGHooks:TelegramCoreHookSources).
// What leaves the device about the user's own activity: online status, "typing",
// read receipts (messages, threads, stories), consumption of media content.

import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import MtProtoKit
import GGCore

public struct GGPresenceContext {
    public let accountId: AccountRecordId
    public let accountPeerId: PeerId
}

public struct GGTypingRequest {
    public let peer: Peer
    public let threadId: Int64?
    /// nil = the activity ends.
    public let activity: PeerInputActivity?
    public let accountPeerId: PeerId
}

/// What a read receipt would tell the server.
public enum GGReadReceiptKind {
    /// `messages.readHistory` / `channels.readHistory` / `messages.readEncryptedHistory`.
    /// `maxId` is nil for index-based (secret chat) read states.
    case history(maxId: MessageId.Id?)
    /// The read state of the chat is about to be re-validated against the server, which would
    /// replace a local-only read with the server's unread one. `false` keeps the local state.
    case historyValidation
    /// `messages.readDiscussion` / `messages.readSavedHistory`.
    case thread(threadId: Int64, maxId: MessageId.Id)
    /// `stories.readStories` up to `maxId`.
    case stories(maxId: Int32)
    /// `stories.incrementStoryViews` for a pinned (profile) story.
    case storyView(id: Int32)
    /// `messages.readMessageContents` / `channels.readMessageContents` (voice listened, mentions…).
    case messageContents(ids: [MessageId])
}

public struct GGReadReceiptRequest {
    public let peerId: PeerId
    public let kind: GGReadReceiptKind
    public let accountPeerId: PeerId?

    public var accountId: AccountRecordId? {
        return self.accountPeerId.flatMap(GGAccountHooks.accountId(forAccountPeerId:))
    }
}

public struct GGContentConsumptionRequest {
    public let message: Message
    public let transaction: Transaction

    public var accountPeerId: PeerId? {
        return ggAccountPeerId(transaction: self.transaction)
    }
}

public enum GGPresenceHooks {
    /// Transformer of the "keep the account online" signal before it reaches the presence
    /// manager (`account.updateStatus`). Ghost mode maps it to `false`, "always online" to
    /// `true`. One signal per account, no timers.
    public static let onlinePresence = GGHookPoint<(Signal<Bool, NoError>, GGPresenceContext) -> Signal<Bool, NoError>>("presence.online")

    /// Policy: `false` keeps a "typing…" / activity update from being sent.
    public static let sendTyping = GGHookPoint<(GGTypingRequest) -> Bool?>("presence.sendTyping")

    /// Policy: `false` keeps a read receipt on the device. The local read state is applied and
    /// confirmed as synchronized, so nothing retries it (no validate loop).
    public static let sendReadReceipt = GGHookPoint<(GGReadReceiptRequest) -> Bool?>("presence.sendReadReceipt")

    /// Policy: `false` leaves media content unconsumed: no "listened/viewed" flag, no
    /// self-destruct countdown, nothing sent to the other side (view-once kept, ghost mode).
    public static let consumeContent = GGHookPoint<(GGContentConsumptionRequest) -> Bool?>("presence.consumeContent")
}

// MARK: - Call-site helpers (TelegramCore internal)

func ggOnlinePresenceSignal(_ signal: Signal<Bool, NoError>, accountId: AccountRecordId, accountPeerId: PeerId) -> Signal<Bool, NoError> {
    if GGPresenceHooks.onlinePresence.isEmpty {
        return signal
    }
    let context = GGPresenceContext(accountId: accountId, accountPeerId: accountPeerId)
    var result = signal
    for handler in GGPresenceHooks.onlinePresence.handlers {
        result = handler(result, context)
    }
    return result
}

func ggShouldSendTyping(peer: Peer, threadId: Int64?, activity: PeerInputActivity?, accountPeerId: PeerId) -> Bool {
    if GGPresenceHooks.sendTyping.isEmpty {
        return true
    }
    let request = GGTypingRequest(peer: peer, threadId: threadId, activity: activity, accountPeerId: accountPeerId)
    for handler in GGPresenceHooks.sendTyping.handlers {
        if let value = handler(request) {
            return value
        }
    }
    return true
}

func ggShouldSendReadReceipt(peerId: PeerId, kind: GGReadReceiptKind, accountPeerId: PeerId?) -> Bool {
    if GGPresenceHooks.sendReadReceipt.isEmpty {
        return true
    }
    let request = GGReadReceiptRequest(peerId: peerId, kind: kind, accountPeerId: accountPeerId)
    for handler in GGPresenceHooks.sendReadReceipt.handlers {
        if let value = handler(request) {
            return value
        }
    }
    return true
}

/// Tracks mentions viewed locally while Ghost Mode suppresses `readMessageContents` / `readMentions`.
/// Prevents stale server `unreadMentionsCount` confirmations and `getUnreadMentions` page fills
/// from resurrecting already-viewed mentions while keeping new mentions working normally.
final class GGLocalConsumedMentions {
    static let shared = GGLocalConsumedMentions()

    private struct Entry: Codable {
        var maxClearedId: Int32
        var ids: [Int32]
        var updatedAt: Int32
    }

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "org.ghostgram.ghostMode.consumedMentions", qos: .utility)
    private let storageKey = "gg.ghost.consumedMentions.v1"
    private var entries: [String: Entry] = [:]
    private var loaded = false
    private var flushScheduled = false

    private init() {
    }

    private func ensureLoadedLocked() {
        guard !self.loaded else { return }
        self.loaded = true
        if let data = UserDefaults.standard.data(forKey: self.storageKey),
           let decoded = try? JSONDecoder().decode([String: Entry].self, from: data) {
            let cutoff = Int32(Date().timeIntervalSince1970) - 30 * 24 * 60 * 60
            self.entries = decoded.filter { $0.value.updatedAt >= cutoff }
        }
    }

    private func key(accountPeerId: PeerId, peerId: PeerId, threadId: Int64?) -> String {
        return "\(accountPeerId.toInt64()):\(peerId.toInt64()):\(threadId ?? 0)"
    }

    private func scheduleFlushLocked() {
        guard !self.flushScheduled else { return }
        self.flushScheduled = true
        self.queue.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.flushScheduled = false
            if self.entries.count > 500 {
                let sorted = self.entries.sorted { $0.value.updatedAt < $1.value.updatedAt }
                for (k, _) in sorted.prefix(self.entries.count - 500) {
                    self.entries.removeValue(forKey: k)
                }
            }
            let snapshot = self.entries
            self.lock.unlock()
            if let data = try? JSONEncoder().encode(snapshot) {
                UserDefaults.standard.set(data, forKey: self.storageKey)
            }
        }
    }

    func markConsumed(accountPeerId: PeerId, id: MessageId, threadId: Int64?) {
        let now = Int32(Date().timeIntervalSince1970)
        self.lock.lock()
        self.ensureLoadedLocked()
        var keys = [self.key(accountPeerId: accountPeerId, peerId: id.peerId, threadId: nil)]
        if let threadId {
            keys.append(self.key(accountPeerId: accountPeerId, peerId: id.peerId, threadId: threadId))
        }
        for k in keys {
            var entry = self.entries[k] ?? Entry(maxClearedId: 0, ids: [], updatedAt: now)
            if id.id > entry.maxClearedId && !entry.ids.contains(id.id) {
                entry.ids.append(id.id)
                if entry.ids.count > 250 {
                    entry.ids.removeFirst(entry.ids.count - 250)
                }
            }
            entry.updatedAt = now
            self.entries[k] = entry
        }
        self.scheduleFlushLocked()
        self.lock.unlock()
    }

    func markAllConsumed(accountPeerId: PeerId, peerId: PeerId, threadId: Int64?, upTo maxId: Int32) {
        let now = Int32(Date().timeIntervalSince1970)
        self.lock.lock()
        self.ensureLoadedLocked()
        let k = self.key(accountPeerId: accountPeerId, peerId: peerId, threadId: threadId)
        var entry = self.entries[k] ?? Entry(maxClearedId: 0, ids: [], updatedAt: now)
        entry.maxClearedId = max(entry.maxClearedId, maxId)
        entry.ids.removeAll { $0 <= entry.maxClearedId }
        entry.updatedAt = now
        self.entries[k] = entry
        if threadId == nil {
            let prefix = "\(accountPeerId.toInt64()):\(peerId.toInt64()):"
            for existingKey in Array(self.entries.keys) where existingKey.hasPrefix(prefix) && existingKey != k {
                var sub = self.entries[existingKey]!
                sub.maxClearedId = max(sub.maxClearedId, maxId)
                sub.ids.removeAll { $0 <= sub.maxClearedId }
                sub.updatedAt = now
                self.entries[existingKey] = sub
            }
        }
        self.scheduleFlushLocked()
        self.lock.unlock()
    }

    func isConsumed(accountPeerId: PeerId, id: MessageId, threadId: Int64?) -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.ensureLoadedLocked()
        let chatKey = self.key(accountPeerId: accountPeerId, peerId: id.peerId, threadId: nil)
        if let entry = self.entries[chatKey], id.id <= entry.maxClearedId || entry.ids.contains(id.id) {
            return true
        }
        if let threadId {
            let topicKey = self.key(accountPeerId: accountPeerId, peerId: id.peerId, threadId: threadId)
            if let entry = self.entries[topicKey], id.id <= entry.maxClearedId || entry.ids.contains(id.id) {
                return true
            }
        }
        return false
    }

    func hasEntries(accountPeerId: PeerId, peerId: PeerId, threadId: Int64?) -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.ensureLoadedLocked()
        let chatKey = self.key(accountPeerId: accountPeerId, peerId: peerId, threadId: nil)
        if let entry = self.entries[chatKey], entry.maxClearedId > 0 || !entry.ids.isEmpty {
            return true
        }
        if let threadId {
            let topicKey = self.key(accountPeerId: accountPeerId, peerId: peerId, threadId: threadId)
            if let entry = self.entries[topicKey], entry.maxClearedId > 0 || !entry.ids.isEmpty {
                return true
            }
        }
        return false
    }

    func clear(accountPeerId: PeerId, peerId: PeerId, threadId: Int64?) {
        self.lock.lock()
        self.ensureLoadedLocked()
        let k = self.key(accountPeerId: accountPeerId, peerId: peerId, threadId: threadId)
        let removed = self.entries.removeValue(forKey: k) != nil
        if removed {
            self.scheduleFlushLocked()
        }
        self.lock.unlock()
    }
}

/// GHOST hook target: `synchronizeConsumeMessageContents` of the mention / reply consumption
/// (`ManagedConsumePersonalMessagesActions`), which sends `readMessageContents` past every read
/// receipt (a voice reply turns «listened» for its sender). When `sendReadReceipt` keeps it
/// (`.messageContents`), the mention is marked seen on the device only — what upstream does after the
/// server answered — and nothing is sent. Nil: go on as upstream.
func ggConsumePersonalMessageLocallyIfKept(postbox: Postbox, accountPeerId: PeerId, id: MessageId) -> Signal<Void, NoError>? {
    if GGPresenceHooks.sendReadReceipt.isEmpty {
        return nil
    }
    if ggShouldSendReadReceipt(peerId: id.peerId, kind: .messageContents(ids: [id]), accountPeerId: accountPeerId) {
        return nil
    }
    return postbox.transaction { transaction -> Void in
        let threadId = transaction.getMessage(id)?.threadId
        GGLocalConsumedMentions.shared.markConsumed(accountPeerId: accountPeerId, id: id, threadId: threadId)
        // 13.5: unread mentions are counted by the message counter index, not by a tag (`.unseenPersonalMessage` is
        // retired); the read moves the chat's and thread's counter keys as the server's answer would.
        acknowledgeMessageCounterRead(transaction: transaction, id: id)
        transaction.setPendingMessageAction(type: .consumeUnseenPersonalMessage, id: id, action: nil)
        transaction.updateMessage(id, update: { currentMessage in
            var attributes = currentMessage.attributes
            var changed = false
            for j in 0 ..< attributes.count {
                if let attribute = attributes[j] as? ConsumablePersonalMentionMessageAttribute, (!attribute.consumed || attribute.pending) {
                    attributes[j] = ConsumablePersonalMentionMessageAttribute(consumed: true, pending: false)
                    changed = true
                    break
                }
            }
            let updatedTags = currentMessage.tags
            if !changed {
                return .skip
            }
            var storeForwardInfo: StoreMessageForwardInfo?
            if let forwardInfo = currentMessage.forwardInfo {
                storeForwardInfo = StoreMessageForwardInfo(authorId: forwardInfo.author?.id, sourceId: forwardInfo.source?.id, sourceMessageId: forwardInfo.sourceMessageId, date: forwardInfo.date, authorSignature: forwardInfo.authorSignature, psaType: forwardInfo.psaType, flags: forwardInfo.flags)
            }
            return .update(StoreMessage(id: currentMessage.id, customStableId: nil, globallyUniqueId: currentMessage.globallyUniqueId, groupingKey: currentMessage.groupingKey, threadId: currentMessage.threadId, timestamp: currentMessage.timestamp, flags: StoreMessageFlags(currentMessage.flags), tags: updatedTags, globalTags: currentMessage.globalTags, localTags: currentMessage.localTags, forwardInfo: storeForwardInfo, authorId: currentMessage.author?.id, text: currentMessage.text, attributes: attributes, media: currentMessage.media))
        })
        for key in transaction.getMessageCounterKeys(peerId: id.peerId) where key.kind == .mention && (key.threadId == nil || key.threadId == threadId) {
            if transaction.getMessageCounterHoles(key).isEmpty {
                transaction.setMessageCounterConfirmed(key, confirmed: true)
            }
        }
    }
}

/// Keeps a "mark all mentions read" (`messages.readMentions`) local when Ghost Mode suppresses read receipts.
func ggShouldKeepMentionReadAllLocally(transaction: Transaction, key: MessageCounterKey) -> Bool {
    guard key.kind == .mention, !GGPresenceHooks.sendReadReceipt.isEmpty,
          let accountPeerId = ggAccountPeerId(transaction: transaction) else {
        return false
    }
    if ggShouldSendReadReceipt(peerId: key.peerId, kind: .messageContents(ids: []), accountPeerId: accountPeerId) {
        return false
    }
    let topId = transaction.getTopPeerMessageIndex(peerId: key.peerId, namespace: Namespaces.Message.Cloud)?.id.id ?? Int32.max - 1
    GGLocalConsumedMentions.shared.markAllConsumed(accountPeerId: accountPeerId, peerId: key.peerId, threadId: key.threadId, upTo: topId)
    return true
}

/// Prevents stale server `unreadMentionsCount` responses from overwriting locally-cleared mentions in Ghost Mode.
func ggShouldIgnoreServerMentionCount(transaction: Transaction, key: MessageCounterKey, serverCount: Int32) -> Bool {
    guard key.kind == .mention, let accountPeerId = ggAccountPeerId(transaction: transaction) else {
        return false
    }
    if serverCount == 0 {
        GGLocalConsumedMentions.shared.clear(accountPeerId: accountPeerId, peerId: key.peerId, threadId: key.threadId)
        return false
    }
    guard GGLocalConsumedMentions.shared.hasEntries(accountPeerId: accountPeerId, peerId: key.peerId, threadId: key.threadId) else {
        return false
    }
    if let stats = transaction.getMessageCounterStats(key), serverCount > stats.count {
        transaction.setMessageCounterConfirmed(key, confirmed: true)
        return true
    }
    return false
}

/// Preserves local `consumed: true` state on mentions returned by `getUnreadMentions` page fills in Ghost Mode.
func ggFilterLocallyConsumedMentions(transaction: Transaction, accountPeerId: PeerId, key: MessageCounterKey, messages: [StoreMessage]) -> (messages: [StoreMessage], consumedIds: Set<MessageId.Id>) {
    guard key.kind == .mention else {
        return (messages, [])
    }
    var consumedIds = Set<MessageId.Id>()
    var result: [StoreMessage] = []
    result.reserveCapacity(messages.count)
    for message in messages {
        guard case let .Id(id) = message.id, id.peerId == key.peerId else {
            result.append(message)
            continue
        }
        var alreadyConsumed = GGLocalConsumedMentions.shared.isConsumed(accountPeerId: accountPeerId, id: id, threadId: message.threadId)
        if !alreadyConsumed, let existing = transaction.getMessage(id) {
            for attr in existing.attributes {
                if let mention = attr as? ConsumablePersonalMentionMessageAttribute, mention.consumed || mention.pending {
                    alreadyConsumed = true
                    break
                }
            }
        }
        if alreadyConsumed {
            consumedIds.insert(id.id)
            var updatedAttributes = message.attributes
            var didRewrite = false
            for i in 0 ..< updatedAttributes.count {
                if let mention = updatedAttributes[i] as? ConsumablePersonalMentionMessageAttribute, (!mention.consumed || mention.pending) {
                    updatedAttributes[i] = ConsumablePersonalMentionMessageAttribute(consumed: true, pending: false)
                    didRewrite = true
                    break
                }
            }
            if didRewrite {
                result.append(StoreMessage(id: message.id, customStableId: message.customStableId, globallyUniqueId: message.globallyUniqueId, groupingKey: message.groupingKey, threadId: message.threadId, timestamp: message.timestamp, flags: message.flags, tags: message.tags, globalTags: message.globalTags, localTags: message.localTags, forwardInfo: message.forwardInfo, authorId: message.authorId, text: message.text, attributes: updatedAttributes, media: message.media))
            } else {
                result.append(message)
            }
        } else {
            result.append(message)
        }
    }
    return (result, consumedIds)
}

func ggShouldSendReadReceipt(peerId: PeerId, readState: PeerReadState, accountPeerId: PeerId?) -> Bool {
    if GGPresenceHooks.sendReadReceipt.isEmpty {
        return true
    }
    let maxId: MessageId.Id?
    switch readState {
    case let .idBased(maxIncomingReadId, _, _, _, _):
        maxId = maxIncomingReadId
    case .indexBased:
        maxId = nil
    }
    return ggShouldSendReadReceipt(peerId: peerId, kind: .history(maxId: maxId), accountPeerId: accountPeerId)
}

func ggShouldConsumeContent(message: Message, transaction: Transaction) -> Bool {
    if GGPresenceHooks.consumeContent.isEmpty {
        return true
    }
    let request = GGContentConsumptionRequest(message: message, transaction: transaction)
    for handler in GGPresenceHooks.consumeContent.handlers {
        if let value = handler(request) {
            return value
        }
    }
    return true
}

/// A forum topic / monoforum thread read (`messages.readDiscussion` / `messages.readSavedHistory`)
/// from the interactive paths (swipe «read», «read all» in a forum). Inside the transaction.
func ggShouldSendThreadReadReceipt(transaction: Transaction, peerId: PeerId, threadId: Int64, maxId: MessageId.Id) -> Bool {
    if GGPresenceHooks.sendReadReceipt.isEmpty {
        return true
    }
    return ggShouldSendReadReceipt(peerId: peerId, kind: .thread(threadId: threadId, maxId: maxId), accountPeerId: ggAccountPeerId(transaction: transaction))
}

/// "Listened / opened" of a secret chat message goes to the other side through the chat's own
/// layer (`readMessagesContent`). Cloud chats are not asked here: their receipt is sent (and
/// asked) by `synchronizeConsumeMessageContents`.
func ggShouldSendSecretContentRead(message: Message, transaction: Transaction) -> Bool {
    if GGPresenceHooks.sendReadReceipt.isEmpty || message.id.peerId.namespace != Namespaces.Peer.SecretChat {
        return true
    }
    return ggShouldSendReadReceipt(peerId: message.id.peerId, kind: .messageContents(ids: [message.id]), accountPeerId: ggAccountPeerId(transaction: transaction))
}

/// Reads a feature sends explicitly («Прочитать», «Прочитать на сервере», a kept read sent later).
/// They bypass `sendReadReceipt` (the user asked for them) and apply the `pts` the server returns,
/// so the next update does not see a gap and fetch the difference. The requests live here because
/// the API layer is TelegramCore's own (`internal import TelegramApi`, `Network.request` internal).
public enum GGExplicitReadRequests {
    /// The chat read on the server up to `maxId`: a forum topic (`threadId`), a monoforum thread
    /// (`subPeer`), a channel, a user or a basic group. A secret chat is read up to `secretMaxDate`.
    public static func readHistory(account: Account, peer: Peer, subPeer: Peer?, threadId: Int64?, maxId: Int32, secretMaxDate: Int32) -> Signal<Bool, NoError> {
        if let secretChat = peer as? TelegramSecretChat {
            guard secretMaxDate > 0 else {
                return .single(false)
            }
            let inputChat = Api.InputEncryptedChat.inputEncryptedChat(.init(chatId: Int32(truncatingIfNeeded: peer.id.id._internalGetInt64Value()), accessHash: secretChat.accessHash))
            return ggSucceeded(account.network.request(Api.functions.messages.readEncryptedHistory(peer: inputChat, maxDate: secretMaxDate)))
        }
        guard let inputPeer = apiInputPeer(peer) else {
            return .single(false)
        }
        if let threadId {
            if let subPeer, let subInputPeer = apiInputPeer(subPeer) {
                return ggSucceeded(account.network.request(Api.functions.messages.readSavedHistory(parentPeer: inputPeer, peer: subInputPeer, maxId: maxId)))
            }
            return ggSucceeded(account.network.request(Api.functions.messages.readDiscussion(peer: inputPeer, msgId: Int32(clamping: threadId), readMaxId: maxId)))
        }
        if let inputChannel = apiInputChannel(peer) {
            return ggSucceeded(account.network.request(Api.functions.channels.readHistory(channel: inputChannel, maxId: maxId)))
        }
        // `messages.readHistory` (users and basic groups; channels and topics return no pts).
        return account.network.request(Api.functions.messages.readHistory(peer: inputPeer, maxId: maxId))
        |> map { result -> Bool in
            ggApplyAffectedMessages(account: account, result)
            return true
        }
        |> `catch` { _ -> Signal<Bool, NoError> in
            return .single(false)
        }
    }

    /// "Listened / opened" for these messages of `peer` (voice, round video, view-once media); nil
    /// `peer` = a user or a basic group (`messages.readMessageContents`).
    public static func readMessageContents(account: Account, peer: Peer?, ids: [Int32]) -> Signal<Bool, NoError> {
        if let peer, let inputChannel = apiInputChannel(peer) {
            return ggSucceeded(account.network.request(Api.functions.channels.readMessageContents(channel: inputChannel, id: ids)))
        }
        return account.network.request(Api.functions.messages.readMessageContents(id: ids))
        |> map { result -> Bool in
            ggApplyAffectedMessages(account: account, result)
            return true
        }
        |> `catch` { _ -> Signal<Bool, NoError> in
            return .single(false)
        }
    }

    /// A story marked as viewed for its author: `stories.readStories` (up to it) for an active one,
    /// `stories.incrementStoryViews` for an expired one (open only from the profile).
    public static func readStory(account: Account, peer: Peer, storyId: Int32, isExpired: Bool) -> Signal<Bool, NoError> {
        guard let inputPeer = apiInputPeer(peer) else {
            return .single(false)
        }
        if isExpired {
            return ggSucceeded(account.network.request(Api.functions.stories.incrementStoryViews(peer: inputPeer, id: [storyId])))
        }
        return ggSucceeded(account.network.request(Api.functions.stories.readStories(peer: inputPeer, maxId: storyId)))
    }

    /// One "offline" (`account.updateStatus`).
    public static func sendOffline(account: Account) -> Signal<Never, NoError> {
        return account.network.request(Api.functions.account.updateStatus(offline: .boolTrue))
        |> `catch` { _ -> Signal<Api.Bool, NoError> in .single(.boolFalse) }
        |> ignoreValues
    }
}

private func ggSucceeded<T>(_ signal: Signal<T, MTRpcError>) -> Signal<Bool, NoError> {
    return signal
    |> map { _ -> Bool in true }
    |> `catch` { _ -> Signal<Bool, NoError> in .single(false) }
}

private func ggApplyAffectedMessages(account: Account, _ result: Api.messages.AffectedMessages) {
    switch result {
    case let .affectedMessages(affectedMessagesData):
        account.stateManager.addUpdateGroups([.updatePts(pts: affectedMessagesData.pts, ptsCount: affectedMessagesData.ptsCount)])
    }
}
