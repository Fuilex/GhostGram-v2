import Foundation
import SwiftSignalKit
import TelegramCore
import AccountContext
import Display
import UndoUI
import GGCore
import GGHooks
import GGFeaturesShared

/// Entry point of GhostGram v2 Sideload Push module.
/// Registered once on the main thread from `GGFeatures.registerAll()`.
public enum GGSideloadPushModule {
    private static let settingsDisposables = DisposableSet()

    public static func register() {
        GGSideloadPushSettings.touchAll()
        GGSideloadPushMenu.register()

        // Suppress native Telegram APNs registration and drop undecryptable fallback alerts
        // whenever Sideload Push (Local Keep-Alive or Web Push Relay) is enabled.
        let initialSuppress = GGSideloadPushSettings.localKeepAlive.value || GGSideloadPushSettings.webPushEnabled.value
        GGLifecycleHooks.setSuppressNativeApsPush(initialSuppress)
        GGEmptyNotifications.suppressGenericFallbacks.set(initialSuppress)
        UserDefaults.standard.set(GGSideloadPushSettings.hideNotificationsWarning.value, forKey: "gg.sideloadPush.hideNotificationsWarning")

        // Keep Postbox & main MTProto active in background when Local Keep-Alive mode is enabled.
        GGLifecycleHooks.keepsBackgroundConnection.register({
            return GGSideloadPushSettings.localKeepAlive.value
        })
        GGLifecycleHooks.autoClearLocalNotifications.register({
            return GGSideloadPushSettings.autoClearRead.value
        })
        GGChatScreenHooks.lifecycle.register({ event, screen in
            guard case .didAppear = event, !screen.isPreview, let peerId = screen.chatLocation.peerId else {
                return
            }
            GGLocalNotificationDispatcher.shared.clearDeliveredNotifications(forPeer: peerId, accountId: screen.context.account.id)
        })

        // One-tap pairing from GhostGram Push PWA: `ghostgramv2://setup-push?relay=...&target=...`
        GGLifecycleHooks.openURL.register({ url, context, _ in
            guard let scheme = url.scheme?.lowercased(),
                  scheme == "ghostgramv2" || scheme == "ghostgram" || scheme == "gg",
                  url.host?.lowercased() == "setup-push",
                  let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  let items = components.queryItems else {
                return false
            }
            let relayRaw = items.first(where: { $0.name == "relay" })?.value ?? ""
            let targetRaw = items.first(where: { $0.name == "target" })?.value ?? ""
            guard let relay = GGSideloadPushCrypto.normalizedRelayBaseUrl(relayRaw),
                  relay.hasPrefix("https://"),
                  let target = GGSideloadPushCrypto.normalizedRelayBaseUrl(targetRaw),
                  target.hasPrefix("https://") else {
                return false
            }

            GGSideloadPushSettings.relayUrl.set(relay)
            GGSideloadPushSettings.deliveryTarget.set(GGSideloadDeliveryTarget.pwa.rawValue)
            GGSideloadPushSettings.targetEndpoint.set(target)
            GGSideloadPushSettings.localKeepAlive.set(false)
            GGSideloadPushSettings.webPushEnabled.set(true)

            let isRu = (Locale.preferredLanguages.first ?? "en").lowercased().hasPrefix("ru")
            GGWebPushRegistrar.shared.syncAll { ok, message in
                let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                let text = ok
                    ? (isRu ? "GhostGram Push подключен!" : "GhostGram Push connected!")
                    : message
                let toast = UndoOverlayController(
                    presentationData: presentationData,
                    content: ok
                        ? .actionSucceeded(title: nil, text: text, cancel: nil, destructive: false)
                        : .info(title: nil, text: text, timeout: nil, customUndoText: nil),
                    elevatedLayout: false,
                    position: .bottom,
                    animateInAsReplacement: false,
                    action: { _ in return false }
                )
                context.sharedContext.mainWindow?.present(toast, on: .root)
            }
            return true
        })

        // Lifecycle transitions for silent background audio keep-alive and instant active-state tracking.
        GGLifecycleHooks.applicationWillResignActive.register({
            GGLocalNotificationDispatcher.shared.setAppActive(false)
            GGWebPushRegistrar.shared.setAppForeground(false)
        })
        GGLifecycleHooks.applicationDidEnterBackground.register({
            GGLocalNotificationDispatcher.shared.setAppActive(false)
            GGWebPushRegistrar.shared.setAppForeground(false)
            GGBackgroundKeepAlive.shared.startIfEnabled()
        })
        GGLifecycleHooks.applicationDidBecomeActive.register({
            GGLocalNotificationDispatcher.shared.setAppActive(true)
            GGWebPushRegistrar.shared.setAppForeground(true)
            GGBackgroundKeepAlive.shared.stop()
        })

        // Attach local notification dispatcher & Web Push registrar for each loaded account.
        GGLifecycleHooks.rootControllersDidLoad.register({ context, _ in
            GGLocalNotificationDispatcher.shared.attach(context: context)
            GGWebPushRegistrar.shared.attach(context: context)
            if GGSideloadPushSettings.localKeepAlive.value {
                GGLocalNotificationDispatcher.shared.requestPermissionIfNeeded()
            }
        })

        // Clean up when an account is logged out.
        GGAccountHooks.accountWillBeRemoved.register({ accountId in
            GGLocalNotificationDispatcher.shared.detach(accountId: accountId)
            GGWebPushRegistrar.shared.detach(accountId: accountId)
        })

        // React to setting toggles immediately.
        self.settingsDisposables.add(
            (GGSideloadPushSettings.hideNotificationsWarning.signal
            |> deliverOnMainQueue).start(next: { hide in
                UserDefaults.standard.set(hide, forKey: "gg.sideloadPush.hideNotificationsWarning")
                NotificationCenter.default.post(name: Notification.Name("GGHideNotificationsWarningDidChange"), object: nil)
            })
        )

        self.settingsDisposables.add(
            (GGSideloadPushSettings.localKeepAlive.signal
            |> deliverOnMainQueue).start(next: { enabled in
                if enabled {
                    GGLocalNotificationDispatcher.shared.requestPermissionIfNeeded()
                    GGEmptyNotifications.removeDelivered()
                } else {
                    GGBackgroundKeepAlive.shared.stop(deactivateSessionIfIdle: true)
                }
            })
        )

        self.settingsDisposables.add(
            (GGSideloadPushSettings.webPushEnabled.signal
            |> deliverOnMainQueue).start(next: { enabled in
                GGWebPushRegistrar.shared.syncAll(completion: nil)
                if enabled {
                    GGEmptyNotifications.removeDelivered()
                }
            })
        )

        // Automatically re-sync relay preferences when sender/text/muted/decrypt/target toggles change.
        var didEmitInitialPrefs = false
        self.settingsDisposables.add(
            (combineLatest(
                GGSideloadPushSettings.showSenderName.signal |> distinctUntilChanged,
                GGSideloadPushSettings.showMessageText.signal |> distinctUntilChanged,
                GGSideloadPushSettings.includeMuted.signal |> distinctUntilChanged,
                GGSideloadPushSettings.shareDecryptKey.signal |> distinctUntilChanged,
                GGSideloadPushSettings.deliveryTarget.signal |> distinctUntilChanged
            )
            |> deliverOnMainQueue).start(next: { _, _, _, _, _ in
                if !didEmitInitialPrefs {
                    didEmitInitialPrefs = true
                    return
                }
                guard GGSideloadPushSettings.webPushEnabled.value,
                      !GGSideloadPushSettings.targetEndpoint.value.isEmpty else {
                    return
                }
                GGWebPushRegistrar.shared.syncAll(completion: nil)
            })
        )

        self.settingsDisposables.add(
            (combineLatest(
                GGSideloadPushSettings.localKeepAlive.signal,
                GGSideloadPushSettings.webPushEnabled.signal
            )
            |> map { local, web in local || web }
            |> distinctUntilChanged
            |> deliverOnMainQueue).start(next: { suppress in
                GGLifecycleHooks.setSuppressNativeApsPush(suppress)
                GGEmptyNotifications.suppressGenericFallbacks.set(suppress)
                if suppress {
                    GGEmptyNotifications.removeDelivered()
                }
            })
        )
    }
}
