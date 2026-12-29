import Foundation
import Postbox
import SwiftSignalKit
import GGCore

/// Persistent local-only personalization store for GhostGram Local Premium.
///
/// When Local Premium is enabled on an account without real server Premium, Telegram's servers
/// reject personalization RPCs (`account.updateEmojiStatus`, `account.updateColor`,
/// `messages.toggleDialogFilterTags`, per-chat `messages.setChatWallPaper`). This store persists
/// the user's chosen emoji status, message/name color, reply background emoji, profile color,
/// profile background emoji, folder tag visibility/colors, and per-chat wallpapers locally per
/// account, reapplies them whenever server peer/folder/cached-data syncs arrive, and cleanly
/// restores server values if Local Premium is turned off or reset.
public final class GGLocalPremiumOverrides {
    public static let shared = GGLocalPremiumOverrides()

    private static let storageKey = "gg.localPremium.overrides.v2"

    private struct AccountState: Codable {
        var hasEmojiStatus: Bool = false
        var emojiStatus: PeerEmojiStatus?

        var hasNameColor: Bool = false
        var nameColorPresetRaw: Int32?
        var nameColorCollectible: PeerCollectibleColor?

        var hasBackgroundEmojiId: Bool = false
        var backgroundEmojiId: Int64?

        var hasProfileColor: Bool = false
        var profileColorRaw: Int32?

        var hasProfileBackgroundEmojiId: Bool = false
        var profileBackgroundEmojiId: Int64?

        var folderDisplayTags: Bool?
        var folderTagColors: [String: Int32] = [:]

        var chatWallpapers: [String: TelegramWallpaperNativeCodable] = [:]

        var isEmpty: Bool {
            return !self.hasEmojiStatus
                && !self.hasNameColor
                && !self.hasBackgroundEmojiId
                && !self.hasProfileColor
                && !self.hasProfileBackgroundEmojiId
                && self.folderDisplayTags == nil
                && self.folderTagColors.isEmpty
                && self.chatWallpapers.isEmpty
        }

        var resolvedNameColor: PeerColor? {
            if let collectible = self.nameColorCollectible {
                return .collectible(collectible)
            }
            if let raw = self.nameColorPresetRaw {
                return .preset(PeerNameColor(rawValue: raw))
            }
            return nil
        }

        var resolvedProfileColor: PeerNameColor? {
            return self.profileColorRaw.map { PeerNameColor(rawValue: $0) }
        }
    }

    private struct ServerUserBaseline {
        let emojiStatus: PeerEmojiStatus?
        let nameColor: PeerColor?
        let backgroundEmojiId: Int64?
        let profileColor: PeerNameColor?
        let profileBackgroundEmojiId: Int64?
    }

    private let lock = NSLock()
    private var states: [String: AccountState] = [:]
    private var baselines: [Int64: ServerUserBaseline] = [:]
    private var ownAccountCounts: [Int64: Int] = [:]

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode([String: AccountState].self, from: data) {
            self.states = decoded
        }
    }

    private func persistLocked() {
        if self.states.isEmpty {
            UserDefaults.standard.removeObject(forKey: Self.storageKey)
        } else if let data = try? JSONEncoder().encode(self.states) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }

    private static func key(for peerId: PeerId) -> String {
        return String(peerId.toInt64())
    }

    private static func userWithFields(
        _ user: TelegramUser,
        emojiStatus: PeerEmojiStatus?,
        nameColor: PeerColor?,
        backgroundEmojiId: Int64?,
        profileColor: PeerNameColor?,
        profileBackgroundEmojiId: Int64?
    ) -> TelegramUser {
        return TelegramUser(
            id: user.id,
            accessHash: user.accessHash,
            firstName: user.firstName,
            lastName: user.lastName,
            username: user.username,
            phone: user.phone,
            photo: user.photo,
            botInfo: user.botInfo,
            restrictionInfo: user.restrictionInfo,
            flags: user.flags,
            emojiStatus: emojiStatus,
            usernames: user.usernames,
            storiesHidden: user.storiesHidden,
            nameColor: nameColor,
            backgroundEmojiId: backgroundEmojiId,
            profileColor: profileColor,
            profileBackgroundEmojiId: profileBackgroundEmojiId,
            subscriberCount: user.subscriberCount,
            verificationIconFileId: user.verificationIconFileId,
            linkedCommunityId: user.linkedCommunityId
        )
    }

    // MARK: - Own Account Registration

    public func registerOwnAccount(_ peerId: PeerId) {
        let raw = peerId.toInt64()
        self.lock.lock()
        self.ownAccountCounts[raw, default: 0] += 1
        self.lock.unlock()
    }

    public func unregisterOwnAccount(_ peerId: PeerId) {
        let raw = peerId.toInt64()
        self.lock.lock()
        let next = (self.ownAccountCounts[raw] ?? 1) - 1
        self.ownAccountCounts[raw] = next > 0 ? next : nil
        self.lock.unlock()
    }

    public func isOwnAccount(_ peerId: PeerId) -> Bool {
        let raw = peerId.toInt64()
        self.lock.lock()
        let result = self.ownAccountCounts[raw] != nil
        self.lock.unlock()
        return result
    }

    // MARK: - Server Baseline

    public func recordServerBaseline(for user: TelegramUser) {
        let raw = user.id.toInt64()
        self.lock.lock()
        self.baselines[raw] = ServerUserBaseline(
            emojiStatus: user.emojiStatus,
            nameColor: user.nameColor,
            backgroundEmojiId: user.backgroundEmojiId,
            profileColor: user.profileColor,
            profileBackgroundEmojiId: user.profileBackgroundEmojiId
        )
        self.lock.unlock()
    }

    // MARK: - Personalization Overrides

    public func setEmojiStatus(accountPeerId: PeerId, status: PeerEmojiStatus?) {
        let key = Self.key(for: accountPeerId)
        self.lock.lock()
        var state = self.states[key] ?? AccountState()
        state.hasEmojiStatus = true
        state.emojiStatus = status
        self.states[key] = state
        self.persistLocked()
        self.lock.unlock()
    }

    public func setColors(
        accountPeerId: PeerId,
        nameColor: PeerColor?,
        backgroundEmojiId: Int64?,
        profileColor: PeerNameColor?,
        profileBackgroundEmojiId: Int64?
    ) {
        let key = Self.key(for: accountPeerId)
        self.lock.lock()
        var state = self.states[key] ?? AccountState()
        state.hasNameColor = true
        switch nameColor {
        case let .preset(preset):
            state.nameColorPresetRaw = preset.rawValue
            state.nameColorCollectible = nil
        case let .collectible(collectible):
            state.nameColorPresetRaw = nil
            state.nameColorCollectible = collectible
        case nil:
            state.nameColorPresetRaw = nil
            state.nameColorCollectible = nil
        }
        state.hasBackgroundEmojiId = true
        state.backgroundEmojiId = backgroundEmojiId
        state.hasProfileColor = true
        state.profileColorRaw = profileColor?.rawValue
        state.hasProfileBackgroundEmojiId = true
        state.profileBackgroundEmojiId = profileBackgroundEmojiId
        self.states[key] = state
        self.persistLocked()
        self.lock.unlock()
    }

    public func applyIfActive(to user: TelegramUser) -> TelegramUser {
        guard GGLocalPremium.enabled.value else {
            return user
        }
        guard !user.flags.contains(.isPremium) else {
            return user
        }
        let key = Self.key(for: user.id)
        let now = Int32(Date().timeIntervalSince1970)

        self.lock.lock()
        guard var state = self.states[key] else {
            self.lock.unlock()
            return user
        }

        var didMutate = false
        var emojiStatus = user.emojiStatus
        if state.hasEmojiStatus {
            if let overrideStatus = state.emojiStatus,
               let expirationDate = overrideStatus.expirationDate,
               now >= expirationDate {
                state.hasEmojiStatus = false
                state.emojiStatus = nil
                didMutate = true
            } else {
                emojiStatus = state.emojiStatus
            }
        }

        let nameColor = state.hasNameColor ? state.resolvedNameColor : user.nameColor
        let backgroundEmojiId = state.hasBackgroundEmojiId ? state.backgroundEmojiId : user.backgroundEmojiId
        let profileColor = state.hasProfileColor ? state.resolvedProfileColor : user.profileColor
        let profileBackgroundEmojiId = state.hasProfileBackgroundEmojiId ? state.profileBackgroundEmojiId : user.profileBackgroundEmojiId

        if didMutate {
            if state.isEmpty {
                self.states.removeValue(forKey: key)
            } else {
                self.states[key] = state
            }
            self.persistLocked()
        }
        self.lock.unlock()

        if emojiStatus == user.emojiStatus
            && nameColor == user.nameColor
            && backgroundEmojiId == user.backgroundEmojiId
            && profileColor == user.profileColor
            && profileBackgroundEmojiId == user.profileBackgroundEmojiId {
            return user
        }

        return Self.userWithFields(
            user,
            emojiStatus: emojiStatus,
            nameColor: nameColor,
            backgroundEmojiId: backgroundEmojiId,
            profileColor: profileColor,
            profileBackgroundEmojiId: profileBackgroundEmojiId
        )
    }

    // MARK: - Folder Tags & Tag Colors

    public func setFolderDisplayTags(accountPeerId: PeerId, enabled: Bool) {
        let key = Self.key(for: accountPeerId)
        self.lock.lock()
        var state = self.states[key] ?? AccountState()
        state.folderDisplayTags = enabled
        self.states[key] = state
        self.persistLocked()
        self.lock.unlock()
    }

    public func folderDisplayTagsOverride(accountPeerId: PeerId) -> Bool? {
        guard GGLocalPremium.foldersEnabled else {
            return nil
        }
        let key = Self.key(for: accountPeerId)
        self.lock.lock()
        let result = self.states[key]?.folderDisplayTags
        self.lock.unlock()
        return result
    }

    public func recordFolderTagColors(accountPeerId: PeerId, filters: [ChatListFilter]) {
        let key = Self.key(for: accountPeerId)
        self.lock.lock()
        var state = self.states[key] ?? AccountState()
        var changed = false
        for filter in filters {
            if case let .filter(id, _, _, data) = filter {
                let idKey = String(id)
                let encoded = data.color?.rawValue ?? -1
                if state.folderTagColors[idKey] != encoded {
                    state.folderTagColors[idKey] = encoded
                    changed = true
                }
            }
        }
        if changed {
            self.states[key] = state
            self.persistLocked()
        }
        self.lock.unlock()
    }

    public func applyingFolderTagColors(accountPeerId: PeerId, to filters: [ChatListFilter]) -> [ChatListFilter] {
        guard GGLocalPremium.foldersEnabled else {
            return filters
        }
        let key = Self.key(for: accountPeerId)
        self.lock.lock()
        let colors = self.states[key]?.folderTagColors ?? [:]
        self.lock.unlock()
        guard !colors.isEmpty else {
            return filters
        }
        return filters.map { filter in
            switch filter {
            case .allChats:
                return filter
            case let .filter(id, title, emoticon, data):
                guard let stored = colors[String(id)] else {
                    return filter
                }
                let desiredColor: PeerNameColor? = stored >= 0 ? PeerNameColor(rawValue: stored) : nil
                if data.color == desiredColor {
                    return filter
                }
                var updatedData = data
                updatedData.color = desiredColor
                return .filter(id: id, title: title, emoticon: emoticon, data: updatedData)
            }
        }
    }

    // MARK: - Per-Chat Local Wallpapers

    public func setChatWallpaper(accountPeerId: PeerId, peerId: PeerId, wallpaper: TelegramWallpaper?) {
        let key = Self.key(for: accountPeerId)
        let peerKey = Self.key(for: peerId)
        self.lock.lock()
        var state = self.states[key] ?? AccountState()
        if let wallpaper {
            state.chatWallpapers[peerKey] = TelegramWallpaperNativeCodable(wallpaper)
        } else {
            state.chatWallpapers.removeValue(forKey: peerKey)
        }
        if state.isEmpty {
            self.states.removeValue(forKey: key)
        } else {
            self.states[key] = state
        }
        self.persistLocked()
        self.lock.unlock()
    }

    public func chatWallpaperOverride(accountPeerId: PeerId, peerId: PeerId) -> TelegramWallpaper? {
        guard GGLocalPremium.enabled.value else {
            return nil
        }
        let key = Self.key(for: accountPeerId)
        let peerKey = Self.key(for: peerId)
        self.lock.lock()
        let result = self.states[key]?.chatWallpapers[peerKey]?.value
        self.lock.unlock()
        return result
    }

    // MARK: - Query, Live Toggle Sync, and Reset

    public func hasAnyOverrides(accountPeerId: PeerId) -> Bool {
        let key = Self.key(for: accountPeerId)
        self.lock.lock()
        let has = !(self.states[key]?.isEmpty ?? true)
        self.lock.unlock()
        return has
    }

    public func syncAccountState(account: Account, enabled: Bool) -> Signal<Never, NoError> {
        let accountPeerId = account.peerId
        let key = Self.key(for: accountPeerId)

        self.lock.lock()
        let savedState = self.states[key]
        let baseline = self.baselines[accountPeerId.toInt64()]
        self.lock.unlock()

        return account.postbox.transaction { transaction -> Void in
            guard let user = transaction.getPeer(accountPeerId) as? TelegramUser else {
                return
            }
            guard !user.flags.contains(.isPremium) else {
                return
            }

            if enabled {
                let updatedUser = self.applyIfActive(to: user)
                if updatedUser != user {
                    updatePeersCustom(transaction: transaction, peers: [updatedUser], update: { _, updated in updated })
                }

                if let savedState {
                    if GGLocalPremium.foldersEnabled {
                        let _ = updateChatListFiltersState(transaction: transaction, { filterState in
                            var filterState = filterState
                            if let localDisplayTags = savedState.folderDisplayTags {
                                filterState.displayTags = localDisplayTags
                            }
                            if !savedState.folderTagColors.isEmpty {
                                filterState.filters = self.applyingFolderTagColors(accountPeerId: accountPeerId, to: filterState.filters)
                            }
                            return filterState
                        })
                    } else if savedState.folderDisplayTags != nil || !savedState.folderTagColors.isEmpty {
                        let _ = updateChatListFiltersState(transaction: transaction, { filterState in
                            var filterState = filterState
                            if savedState.folderDisplayTags != nil {
                                filterState.displayTags = filterState.remoteDisplayTags ?? false
                            }
                            if !savedState.folderTagColors.isEmpty, let remoteFilters = filterState.remoteFilters {
                                let remoteColorsById: [Int32: PeerNameColor?] = Dictionary(uniqueKeysWithValues: remoteFilters.compactMap { filter in
                                    if case let .filter(id, _, _, data) = filter {
                                        return (id, data.color)
                                    }
                                    return nil
                                })
                                filterState.filters = filterState.filters.map { filter in
                                    if case let .filter(id, title, emoticon, data) = filter, let remoteColor = remoteColorsById[id] {
                                        var updatedData = data
                                        updatedData.color = remoteColor
                                        return .filter(id: id, title: title, emoticon: emoticon, data: updatedData)
                                    }
                                    return filter
                                }
                            }
                            return filterState
                        })
                    }

                    for (peerKey, encodedWallpaper) in savedState.chatWallpapers {
                        if let rawPeerId = Int64(peerKey) {
                            let targetPeerId = PeerId(rawPeerId)
                            let wallpaper = encodedWallpaper.value
                            transaction.updatePeerCachedData(peerIds: Set([targetPeerId]), update: { _, current in
                                if let current = current as? CachedUserData {
                                    return current.withUpdatedWallpaper(wallpaper)
                                } else if let current = current as? CachedChannelData {
                                    return current.withUpdatedWallpaper(wallpaper)
                                }
                                return current
                            })
                        }
                    }
                }
            } else {
                if let savedState {
                    let restoredUser = Self.userWithFields(
                        user,
                        emojiStatus: savedState.hasEmojiStatus ? baseline?.emojiStatus : user.emojiStatus,
                        nameColor: savedState.hasNameColor ? baseline?.nameColor : user.nameColor,
                        backgroundEmojiId: savedState.hasBackgroundEmojiId ? baseline?.backgroundEmojiId : user.backgroundEmojiId,
                        profileColor: savedState.hasProfileColor ? baseline?.profileColor : user.profileColor,
                        profileBackgroundEmojiId: savedState.hasProfileBackgroundEmojiId ? baseline?.profileBackgroundEmojiId : user.profileBackgroundEmojiId
                    )
                    if restoredUser != user {
                        updatePeersCustom(transaction: transaction, peers: [restoredUser], update: { _, updated in updated })
                    }

                    if savedState.folderDisplayTags != nil || !savedState.folderTagColors.isEmpty {
                        let _ = updateChatListFiltersState(transaction: transaction, { filterState in
                            var filterState = filterState
                            if savedState.folderDisplayTags != nil {
                                filterState.displayTags = filterState.remoteDisplayTags ?? false
                            }
                            if !savedState.folderTagColors.isEmpty, let remoteFilters = filterState.remoteFilters {
                                let remoteColorsById: [Int32: PeerNameColor?] = Dictionary(uniqueKeysWithValues: remoteFilters.compactMap { filter in
                                    if case let .filter(id, _, _, data) = filter {
                                        return (id, data.color)
                                    }
                                    return nil
                                })
                                filterState.filters = filterState.filters.map { filter in
                                    if case let .filter(id, title, emoticon, data) = filter, let remoteColor = remoteColorsById[id] {
                                        var updatedData = data
                                        updatedData.color = remoteColor
                                        return .filter(id: id, title: title, emoticon: emoticon, data: updatedData)
                                    }
                                    return filter
                                }
                            }
                            return filterState
                        })
                    }

                    for (peerKey, _) in savedState.chatWallpapers {
                        if let rawPeerId = Int64(peerKey) {
                            let targetPeerId = PeerId(rawPeerId)
                            transaction.updatePeerCachedData(peerIds: Set([targetPeerId]), update: { _, current in
                                if let current = current as? CachedUserData {
                                    return current.withUpdatedWallpaper(nil)
                                } else if let current = current as? CachedChannelData {
                                    return current.withUpdatedWallpaper(nil)
                                }
                                return current
                            })
                        }
                    }
                }
            }
        }
        |> ignoreValues
    }

    public func resetAll(account: Account) -> Signal<Never, NoError> {
        let accountPeerId = account.peerId
        let key = Self.key(for: accountPeerId)

        self.lock.lock()
        let previousState = self.states.removeValue(forKey: key)
        let baseline = self.baselines[accountPeerId.toInt64()]
        self.persistLocked()
        self.lock.unlock()

        return account.postbox.transaction { transaction -> Void in
            if let user = transaction.getPeer(accountPeerId) as? TelegramUser, !user.flags.contains(.isPremium) {
                let restoredUser = Self.userWithFields(
                    user,
                    emojiStatus: baseline?.emojiStatus,
                    nameColor: baseline?.nameColor,
                    backgroundEmojiId: baseline?.backgroundEmojiId,
                    profileColor: baseline?.profileColor,
                    profileBackgroundEmojiId: baseline?.profileBackgroundEmojiId
                )
                if restoredUser != user {
                    updatePeersCustom(transaction: transaction, peers: [restoredUser], update: { _, updated in updated })
                }
            }

            if let previousState {
                if previousState.folderDisplayTags != nil || !previousState.folderTagColors.isEmpty {
                    let _ = updateChatListFiltersState(transaction: transaction, { filterState in
                        var filterState = filterState
                        filterState.displayTags = filterState.remoteDisplayTags ?? false
                        if let remoteFilters = filterState.remoteFilters {
                            let remoteColorsById: [Int32: PeerNameColor?] = Dictionary(uniqueKeysWithValues: remoteFilters.compactMap { filter in
                                if case let .filter(id, _, _, data) = filter {
                                    return (id, data.color)
                                }
                                return nil
                            })
                            filterState.filters = filterState.filters.map { filter in
                                if case let .filter(id, title, emoticon, data) = filter, let remoteColor = remoteColorsById[id] {
                                    var updatedData = data
                                    updatedData.color = remoteColor
                                    return .filter(id: id, title: title, emoticon: emoticon, data: updatedData)
                                }
                                return filter
                            }
                        }
                        return filterState
                    })
                }

                for (peerKey, _) in previousState.chatWallpapers {
                    if let rawPeerId = Int64(peerKey) {
                        let targetPeerId = PeerId(rawPeerId)
                        transaction.updatePeerCachedData(peerIds: Set([targetPeerId]), update: { _, current in
                            if let current = current as? CachedUserData {
                                return current.withUpdatedWallpaper(nil)
                            } else if let current = current as? CachedChannelData {
                                return current.withUpdatedWallpaper(nil)
                            }
                            return current
                        })
                    }
                }
            }
        }
        |> ignoreValues
    }
}
