import Foundation
import SwiftSignalKit
import TelegramCore
import AccountContext
import GGCore
import GGHooks

/// Entry point of GhostGram v2 Sideload Push module.
/// Registered once on the main thread from `GGFeatures.registerAll()`.
public enum GGSideloadPushModule {
    private static let settingsDisposables = DisposableSet()

    public static func register() {
        GGSideloadPushSettings.touchAll()
        GGSideloadPushMenu.register()

        // Keep Postbox & MTProto active in background when Local Keep-Alive mode is enabled.
        GGLifecycleHooks.keepsBackgroundConnection.register({
            return GGSideloadPushSettings.localKeepAlive.value
        })

        // Lifecycle transitions for silent background audio keep-alive.
        GGLifecycleHooks.applicationDidEnterBackground.register({
            GGBackgroundKeepAlive.shared.startIfEnabled()
        })
        GGLifecycleHooks.applicationDidBecomeActive.register({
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
            (GGSideloadPushSettings.localKeepAlive.signal
            |> deliverOnMainQueue).start(next: { enabled in
                if enabled {
                    GGLocalNotificationDispatcher.shared.requestPermissionIfNeeded()
                } else {
                    GGBackgroundKeepAlive.shared.stop()
                }
            })
        )

        self.settingsDisposables.add(
            (GGSideloadPushSettings.webPushEnabled.signal
            |> deliverOnMainQueue).start(next: { _ in
                GGWebPushRegistrar.shared.syncAll(completion: nil)
            })
        )
    }
}
