import Foundation
import SwiftSignalKit

/// Entry point of the GGInterface feature module. Owner: W2-5.
public enum GGInterfaceModule {
    private static var replaceContactsDisposable: Disposable?

    /// Declares settings, menu rows, hook handlers and migrations. Called once on the main
    /// thread from `GGFeatures.registerAll()`, before `GGHookRegistry.freeze()`.
    public static func register() {
        assert(Thread.isMainThread)
        InterfaceSettings.declare()
        let _ = InterfaceSettings.replaceContactsWithPlaylists
        UserDefaults.standard.set(InterfaceSettings.replaceContactsWithPlaylists.value, forKey: "gg.tabBar.replaceContactsWithPlaylists")
        self.replaceContactsDisposable = (InterfaceSettings.replaceContactsWithPlaylists.signal
        |> deliverOnMainQueue).start(next: { value in
            UserDefaults.standard.set(value, forKey: "gg.tabBar.replaceContactsWithPlaylists")
            NotificationCenter.default.post(name: Notification.Name("GGReplaceContactsTabDidChange"), object: nil)
        })
        InterfaceMigrations.register()
        // Hot paths read this snapshot; it follows every settings change from here on.
        InterfaceSnapshots.shared.start()

        GGChatListFeature.register()
        GGFoldersFeature.register()
        GGTabBarFeature.register()
        GGSettingsTabLayout.register()
        GGInputFeature.register()
        GGInputBarEditor.register()
        GGQuickButtonsFeature.register()
        GGCustomReactions.register()
        GGMessageMenuOrder.register()
        GGIconPackResolver.shared.register()
        GGIconPackStorage.shared.migrateLegacyPacksIfNeeded()
        GGIslandBadge.shared.register()
        // Handlers of points that request R4/R9 add to GGHooks (Sources/Pending).
        GGInterfacePending.register()

        InterfaceMenu.register()
    }
}
