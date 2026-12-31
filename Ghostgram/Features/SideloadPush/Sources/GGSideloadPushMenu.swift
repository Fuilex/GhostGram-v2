import Foundation
import UIKit
import PromptUI
import GGCore
import GGSettingsUI

/// Declarative settings UI inside Settings -> Ghostgram -> More -> Sideload Push.
enum GGSideloadPushMenu {
    private static var isRu: Bool {
        let lang = (Locale.preferredLanguages.first ?? "en").lowercased()
        return lang.hasPrefix("ru") || lang.hasPrefix("uk") || lang.hasPrefix("be")
    }
    static let localSection = GGMenuSectionID("sideloadPush.local")
    static let localOptionsSection = GGMenuSectionID("sideloadPush.localOptions")
    static let relaySection = GGMenuSectionID("sideloadPush.relay")
    static let actionsSection = GGMenuSectionID("sideloadPush.actions")

    static func register() {
        let screen = GGMenuScreenID.tab(.moreSideloadPush)

        GGMenuRegistry.register(section: GGMenuSectionDescriptor(
            id: GGSideloadPushMenu.localSection,
            screen: screen,
            order: 300,
            header: { GGStrings.SideloadPush.Menu.localHeader },
            footer: { _ in GGStrings.SideloadPush.Menu.localFooter }
        ))
        GGMenuRegistry.register(section: GGMenuSectionDescriptor(
            id: GGSideloadPushMenu.localOptionsSection,
            screen: screen,
            order: 350,
            header: { GGStrings.SideloadPush.Menu.optionsHeader }
        ))
        GGMenuRegistry.register(section: GGMenuSectionDescriptor(
            id: GGSideloadPushMenu.relaySection,
            screen: screen,
            order: 400,
            header: { GGStrings.SideloadPush.Menu.relayHeader },
            footer: { _ in GGStrings.SideloadPush.Menu.relayFooter }
        ))
        GGMenuRegistry.register(section: GGMenuSectionDescriptor(
            id: GGSideloadPushMenu.actionsSection,
            screen: screen,
            order: 500,
            header: { GGStrings.SideloadPush.Menu.actionsHeader }
        ))

        // MARK: Local Background Keep-Alive ("Direct from Mod")
        let local = GGSideloadPushMenu.localSection
        GGMenuRegistry.register(GGMenuRow(
            id: "sideloadPush.localKeepAlive",
            section: local,
            order: 100,
            title: { GGStrings.SideloadPush.Menu.localKeepAlive },
            subtitle: { GGStrings.SideloadPush.Menu.localKeepAliveInfo },
            kind: .toggle(.global(GGSideloadPushSettings.localKeepAlive)),
            searchKeywords: { [GGStrings.SideloadPush.Menu.keywords] }
        ))
        GGMenuRegistry.register(GGMenuRow(
            id: "sideloadPush.showSenderName",
            section: local,
            order: 200,
            title: { GGStrings.SideloadPush.Menu.showSenderName },
            subtitle: { GGStrings.SideloadPush.Menu.showSenderNameInfo },
            kind: .toggle(.global(GGSideloadPushSettings.showSenderName))
        ))
        GGMenuRegistry.register(GGMenuRow(
            id: "sideloadPush.showMessageText",
            section: local,
            order: 250,
            title: { GGStrings.SideloadPush.Menu.showMessageText },
            subtitle: { GGStrings.SideloadPush.Menu.showMessageTextInfo },
            kind: .toggle(.global(GGSideloadPushSettings.showMessageText))
        ))
        GGMenuRegistry.register(GGMenuRow(
            id: "sideloadPush.includeMuted",
            section: local,
            order: 300,
            title: { GGStrings.SideloadPush.Menu.includeMuted },
            kind: .toggle(.global(GGSideloadPushSettings.includeMuted))
        ))
        let isCyrillicLocale: () -> Bool = {
            GGStrings.SideloadPush.Menu.localHeader.unicodeScalars.contains(where: { (0x0400...0x04FF).contains($0.value) })
        }
        GGMenuRegistry.register(GGMenuRow(
            id: "sideloadPush.hideNotificationsWarning",
            section: local,
            order: 350,
            title: {
                isCyrillicLocale()
                    ? "Скрывать предупреждение об уведомлениях"
                    : "Hide Notifications Warning"
            },
            subtitle: {
                isCyrillicLocale()
                    ? "Убирает красный восклицательный знак в настройках Telegram, если системные уведомления отключены."
                    : "Hides the red exclamation badge in Telegram Settings when system notifications are disabled."
            },
            kind: .toggle(.global(GGSideloadPushSettings.hideNotificationsWarning)),
            searchKeywords: { [GGStrings.SideloadPush.Menu.keywords] }
        ))
        GGMenuRegistry.register(GGMenuRow(
            id: "sideloadPush.testLocal",
            section: local,
            order: 400,
            title: { GGStrings.SideloadPush.Menu.testLocal },
            kind: .action({ menuContext in
                GGLocalNotificationDispatcher.shared.sendTestLocalNotification(context: menuContext.context) { ok in
                    menuContext.presentToast(ok ? GGStrings.SideloadPush.Test.scheduled : GGStrings.SideloadPush.Test.permissionDenied)
                }
            })
        ))

        // MARK: Flexible Local Notification Options
        let localOptions = GGSideloadPushMenu.localOptionsSection
        let keepAliveOn: (GGMenuContext) -> Bool = { _ in GGSideloadPushSettings.localKeepAlive.value }
        GGMenuRegistry.register(GGMenuRow(
            id: "sideloadPush.autoClearRead",
            section: localOptions,
            order: 100,
            title: { GGStrings.SideloadPush.Menu.autoClearRead },
            subtitle: { GGStrings.SideloadPush.Menu.autoClearReadInfo },
            kind: .toggle(.global(GGSideloadPushSettings.autoClearRead)),
            isVisible: keepAliveOn
        ))
        GGMenuRegistry.register(GGMenuRow(
            id: "sideloadPush.showAvatars",
            section: localOptions,
            order: 200,
            title: { GGStrings.SideloadPush.Menu.showAvatars },
            kind: .toggle(.global(GGSideloadPushSettings.showAvatars)),
            isVisible: keepAliveOn
        ))
        GGMenuRegistry.register(GGMenuRow(
            id: "sideloadPush.notificationAvatarStudio",
            section: localOptions,
            order: 250,
            title: {
                isCyrillicLocale() ? "Аватарка и иконка уведомления" : "Notification Avatar & Icon"
            },
            subtitle: {
                isCyrillicLocale()
                    ? "Настройка авы отправителя и иконки приложения на пуше"
                    : "Customize sender avatar and app icon badge on notifications"
            },
            kind: .action({ menuContext in
                menuContext.push(GGNotificationAvatarController(context: menuContext.context))
            }),
            isVisible: keepAliveOn,
            label: { menuContext in
                GGNotificationAvatarHelper.currentSummaryLabel(context: menuContext.context, isCyrillic: isCyrillicLocale())
            }
        ))
        GGMenuRegistry.register(GGMenuRow(
            id: "sideloadPush.soundEnabled",
            section: localOptions,
            order: 300,
            title: { GGStrings.SideloadPush.Menu.soundEnabled },
            kind: .toggle(.global(GGSideloadPushSettings.soundEnabled)),
            isVisible: keepAliveOn
        ))
        GGMenuRegistry.register(GGMenuRow(
            id: "sideloadPush.includeGroups",
            section: localOptions,
            order: 500,
            title: { GGStrings.SideloadPush.Menu.includeGroups },
            kind: .toggle(.global(GGSideloadPushSettings.includeGroups)),
            isVisible: keepAliveOn
        ))
        GGMenuRegistry.register(GGMenuRow(
            id: "sideloadPush.includeChannels",
            section: localOptions,
            order: 600,
            title: { GGStrings.SideloadPush.Menu.includeChannels },
            kind: .toggle(.global(GGSideloadPushSettings.includeChannels)),
            isVisible: keepAliveOn
        ))

        // MARK: Web Push Relay (token_type = 10 -> Cloudflare Worker -> Bark / ntfy / Webhook)
        let relay = GGSideloadPushMenu.relaySection
        GGMenuRegistry.register(GGMenuRow(
            id: "sideloadPush.webPushEnabled",
            section: relay,
            order: 100,
            title: { GGStrings.SideloadPush.Menu.webPushEnabled },
            subtitle: { GGStrings.SideloadPush.Menu.webPushEnabledInfo },
            kind: .toggle(.global(GGSideloadPushSettings.webPushEnabled)),
            searchKeywords: { [GGStrings.SideloadPush.Menu.keywords] }
        ))
        GGMenuRegistry.register(GGMenuRow(
            id: "sideloadPush.openPwa",
            section: relay,
            order: 150,
            title: { GGSideloadPushMenu.isRu ? "Подключить GhostGram Push (Safari)" : "Connect GhostGram Push (Safari)" },
            subtitle: {
                GGSideloadPushMenu.isRu
                    ? "Открой страницу в Safari, добавь на экран Домой и нажми Подключить"
                    : "Open in Safari, add to Home Screen and tap Connect for 1-tap pairing"
            },
            kind: .action({ _ in
                if let base = GGSideloadPushCrypto.normalizedRelayBaseUrl(GGSideloadPushSettings.relayUrl.value),
                   let url = URL(string: base) {
                    UIApplication.shared.open(url, options: [:], completionHandler: nil)
                }
            }),
            isVisible: { _ in
                GGSideloadPushSettings.webPushEnabled.value
                    && GGSideloadPushSettings.deliveryTarget.value == GGSideloadDeliveryTarget.pwa.rawValue
                    && GGSideloadPushCrypto.normalizedRelayBaseUrl(GGSideloadPushSettings.relayUrl.value) != nil
            },
            label: { _ in
                let paired = !GGSideloadPushSettings.targetEndpoint.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                if GGSideloadPushMenu.isRu {
                    return paired ? "Подключено" : "Настроить"
                }
                return paired ? "Connected" : "Setup"
            }
        ))
        GGMenuRegistry.register(GGMenuRow(
            id: "sideloadPush.relayUrl",
            section: relay,
            order: 200,
            title: { GGStrings.SideloadPush.Menu.relayUrl },
            kind: .action({ menuContext in
                GGSideloadPushMenu.promptString(
                    menuContext: menuContext,
                    setting: GGSideloadPushSettings.relayUrl,
                    title: GGStrings.SideloadPush.Prompt.relayUrlTitle,
                    subtitle: GGStrings.SideloadPush.Prompt.relayUrlSubtitle,
                    limit: 256
                )
            }),
            isVisible: { _ in GGSideloadPushSettings.webPushEnabled.value },
            label: { _ in
                GGSideloadPushMenu.shortLabel(GGSideloadPushSettings.relayUrl.value)
            }
        ))
        GGMenuRegistry.register(GGMenuRow(
            id: "sideloadPush.relaySecret",
            section: relay,
            order: 300,
            title: { GGStrings.SideloadPush.Menu.relaySecret },
            kind: .action({ menuContext in
                GGSideloadPushMenu.promptString(
                    menuContext: menuContext,
                    setting: GGSideloadPushSettings.relaySecret,
                    title: GGStrings.SideloadPush.Prompt.relaySecretTitle,
                    subtitle: GGStrings.SideloadPush.Prompt.relaySecretSubtitle,
                    limit: 128
                )
            }),
            isVisible: { _ in
                GGSideloadPushSettings.webPushEnabled.value
                    && GGSideloadPushSettings.deliveryTarget.value != GGSideloadDeliveryTarget.pwa.rawValue
            },
            label: { _ in
                GGSideloadPushSettings.relaySecret.value.isEmpty ? GGStrings.SideloadPush.Menu.notSet : "••••••"
            }
        ))
        GGMenuRegistry.register(GGMenuRow(
            id: "sideloadPush.deliveryTarget",
            section: relay,
            order: 400,
            title: { GGStrings.SideloadPush.Menu.deliveryTarget },
            kind: .choice(.global(GGSideloadPushSettings.deliveryTarget), options: [
                GGMenuChoiceOption(value: GGSideloadDeliveryTarget.pwa.rawValue, title: { "GhostGram Push (PWA)" }),
                GGMenuChoiceOption(value: GGSideloadDeliveryTarget.bark.rawValue, title: { GGStrings.SideloadPush.Target.bark }),
                GGMenuChoiceOption(value: GGSideloadDeliveryTarget.ntfy.rawValue, title: { GGStrings.SideloadPush.Target.ntfy }),
                GGMenuChoiceOption(value: GGSideloadDeliveryTarget.webhook.rawValue, title: { GGStrings.SideloadPush.Target.webhook })
            ]),
            isVisible: { _ in GGSideloadPushSettings.webPushEnabled.value }
        ))
        GGMenuRegistry.register(GGMenuRow(
            id: "sideloadPush.targetEndpoint",
            section: relay,
            order: 500,
            title: {
                if GGSideloadPushSettings.deliveryTarget.value == GGSideloadDeliveryTarget.pwa.rawValue {
                    return GGSideloadPushMenu.isRu ? "ID канала Push" : "Push Channel ID"
                }
                return GGStrings.SideloadPush.Menu.targetEndpoint
            },
            kind: .action({ menuContext in
                GGSideloadPushMenu.promptString(
                    menuContext: menuContext,
                    setting: GGSideloadPushSettings.targetEndpoint,
                    title: GGStrings.SideloadPush.Prompt.targetEndpointTitle,
                    subtitle: GGStrings.SideloadPush.Prompt.targetEndpointSubtitle,
                    limit: 256
                )
            }),
            isVisible: { _ in GGSideloadPushSettings.webPushEnabled.value },
            label: { _ in
                GGSideloadPushMenu.shortLabel(GGSideloadPushSettings.targetEndpoint.value)
            }
        ))
        GGMenuRegistry.register(GGMenuRow(
            id: "sideloadPush.targetToken",
            section: relay,
            order: 600,
            title: { GGStrings.SideloadPush.Menu.targetToken },
            kind: .action({ menuContext in
                GGSideloadPushMenu.promptString(
                    menuContext: menuContext,
                    setting: GGSideloadPushSettings.targetToken,
                    title: GGStrings.SideloadPush.Prompt.targetTokenTitle,
                    subtitle: GGStrings.SideloadPush.Prompt.targetTokenSubtitle,
                    limit: 256
                )
            }),
            isVisible: { _ in
                GGSideloadPushSettings.webPushEnabled.value
                    && GGSideloadPushSettings.deliveryTarget.value != GGSideloadDeliveryTarget.pwa.rawValue
            },
            label: { _ in
                GGSideloadPushSettings.targetToken.value.isEmpty ? GGStrings.SideloadPush.Menu.notSet : "••••••"
            }
        ))
        GGMenuRegistry.register(GGMenuRow(
            id: "sideloadPush.shareDecryptKey",
            section: relay,
            order: 700,
            title: { GGStrings.SideloadPush.Menu.shareDecryptKey },
            subtitle: { GGStrings.SideloadPush.Menu.shareDecryptKeyInfo },
            kind: .toggle(.global(GGSideloadPushSettings.shareDecryptKey)),
            isVisible: { _ in GGSideloadPushSettings.webPushEnabled.value }
        ))

        // MARK: Relay Actions & Status
        let actions = GGSideloadPushMenu.actionsSection
        GGMenuRegistry.register(GGMenuRow(
            id: "sideloadPush.reregister",
            section: actions,
            order: 100,
            title: { GGStrings.SideloadPush.Menu.reregister },
            kind: .action({ menuContext in
                GGWebPushRegistrar.shared.syncAll { _, message in
                    menuContext.presentToast(message)
                }
            }),
            isVisible: { _ in GGSideloadPushSettings.webPushEnabled.value },
            label: { _ in
                GGWebPushRegistrar.shared.currentStatus
            }
        ))
        GGMenuRegistry.register(GGMenuRow(
            id: "sideloadPush.testRelay",
            section: actions,
            order: 200,
            title: { GGStrings.SideloadPush.Menu.testRelay },
            kind: .action({ menuContext in
                GGWebPushRegistrar.shared.sendTestRelayNotification { _, message in
                    menuContext.presentToast(message)
                }
            }),
            isVisible: { _ in GGSideloadPushSettings.webPushEnabled.value }
        ))
    }

    private static func promptString(
        menuContext: GGMenuContext,
        setting: GGSetting<String>,
        title: String,
        subtitle: String,
        limit: Int
    ) {
        let controller = promptController(
            context: menuContext.context,
            text: title,
            subtitle: subtitle,
            value: setting.value,
            characterLimit: limit,
            apply: { value in
                guard let value else {
                    return
                }
                setting.set(value.trimmingCharacters(in: .whitespacesAndNewlines))
                if GGSideloadPushSettings.webPushEnabled.value {
                    GGWebPushRegistrar.shared.syncAll(completion: nil)
                }
            }
        )
        menuContext.present(controller)
    }

    private static func shortLabel(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return GGStrings.SideloadPush.Menu.notSet
        }
        if trimmed.count <= 22 {
            return trimmed
        }
        return String(trimmed.prefix(19)) + "..."
    }
}
