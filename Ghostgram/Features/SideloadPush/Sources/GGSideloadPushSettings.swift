import Foundation
import GGCore

public enum GGSideloadDeliveryTarget: String, CaseIterable {
    case pwa
    case bark
    case ntfy
    case webhook
}

/// Settings for GhostGram v2 Sideload Push.
/// Keys follow `<feature>.<key>` camelCase convention.
public enum GGSideloadPushSettings {
    // Mode 1: Direct notifications from Ghostgram via background keep-alive + UNUserNotificationCenter.
    public static let localKeepAlive = GGSetting<Bool>("sideloadPush.localKeepAlive", default: false)
    public static let showSenderName = GGSetting<Bool>("sideloadPush.showSenderName", default: true)
    public static let showMessageText = GGSetting<Bool>("sideloadPush.showMessageText", default: true)
    public static let includeMuted = GGSetting<Bool>("sideloadPush.includeMuted", default: false)
    public static let autoClearRead = GGSetting<Bool>("sideloadPush.autoClearRead", default: true)
    public static let showAvatars = GGSetting<Bool>("sideloadPush.showAvatars", default: true)
    /// "senderWithAppBadge", "senderOnly", or "appIconOnly"
    public static let avatarMode = GGSetting<String>("sideloadPush.avatarMode", default: "senderWithAppBadge")
    /// Empty string = active app icon; otherwise a PresentationAppIcon name (e.g. "GhostV2", "BlueIcon").
    public static let avatarBadgeIcon = GGSetting<String>("sideloadPush.avatarBadgeIcon", default: "")
    public static let soundEnabled = GGSetting<Bool>("sideloadPush.soundEnabled", default: true)
    public static let includeGroups = GGSetting<Bool>("sideloadPush.includeGroups", default: true)
    public static let includeChannels = GGSetting<Bool>("sideloadPush.includeChannels", default: true)
    public static let hideNotificationsWarning = GGSetting<Bool>("sideloadPush.hideNotificationsWarning", default: false)

    // Mode 2: Telegram Web Push (token_type = 10) -> user's relay -> GhostGram PWA / Bark / ntfy / webhook.
    public static let defaultPublicRelayUrl = "https://ghostgram-v2-push-relay.ghostgram-v2-push-relay.workers.dev"
    public static let webPushEnabled = GGSetting<Bool>("sideloadPush.webPushEnabled", default: false)
    public static let relayUrl = GGSetting<String>("sideloadPush.relayUrl", default: defaultPublicRelayUrl)
    public static let relaySecret = GGSetting<String>("sideloadPush.relaySecret", default: "", flags: [.noExport])
    public static let deliveryTarget = GGSetting<String>("sideloadPush.deliveryTarget", default: GGSideloadDeliveryTarget.pwa.rawValue)
    public static let targetEndpoint = GGSetting<String>("sideloadPush.targetEndpoint", default: "")
    public static let targetToken = GGSetting<String>("sideloadPush.targetToken", default: "", flags: [.noExport])
    public static let shareDecryptKey = GGSetting<Bool>("sideloadPush.shareDecryptKey", default: true)

    // Internal Web Push subscription material (never exported).
    public static let channelId = GGSetting<String>("sideloadPush.channelId", default: "", flags: [.noExport])
    public static let p256PrivateKey = GGSetting<String>("sideloadPush.p256PrivateKey", default: "", flags: [.noExport])
    public static let p256PublicKey = GGSetting<String>("sideloadPush.p256PublicKey", default: "", flags: [.noExport])
    public static let authSecret = GGSetting<String>("sideloadPush.authSecret", default: "", flags: [.noExport])
    public static let lastRegisteredJson = GGSetting<String>("sideloadPush.lastRegisteredJson", default: "", flags: [.noExport])

    static func touchAll() {
        let _ = localKeepAlive
        let _ = showSenderName
        let _ = showMessageText
        let _ = includeMuted
        let _ = autoClearRead
        let _ = showAvatars
        let _ = avatarMode
        let _ = avatarBadgeIcon
        let _ = soundEnabled
        let _ = includeGroups
        let _ = includeChannels
        let _ = hideNotificationsWarning
        let _ = webPushEnabled
        let _ = relayUrl
        let _ = relaySecret
        let _ = deliveryTarget
        let _ = targetEndpoint
        let _ = targetToken
        let _ = shareDecryptKey
        let _ = channelId
        let _ = p256PrivateKey
        let _ = p256PublicKey
        let _ = authSecret
        let _ = lastRegisteredJson
    }
}
