// App lifecycle for features that must react immediately (chat lock on leaving the app,
// overlays). Background work on return goes through `GGForegroundTaskScheduler` (GGCore), which
// throttles it — do not use `applicationDidBecomeActive` for network or disk work.

import Foundation
import UIKit
import Display
import SwiftSignalKit
import AccountContext
import GGCore

public enum GGLifecycleHooks {
    /// Observers on the main thread.
    public static let applicationDidBecomeActive = GGHookPoint<() -> Void>("lifecycle.didBecomeActive")
    public static let applicationWillResignActive = GGHookPoint<() -> Void>("lifecycle.willResignActive")
    public static let applicationDidEnterBackground = GGHookPoint<() -> Void>("lifecycle.didEnterBackground")

    /// Observer: an account's root controllers (tab bar) were built — the place to start a
    /// feature's per-account UI machinery. Main thread.
    public static let rootControllersDidLoad = GGHookPoint<(AccountContext, NavigationController) -> Void>("lifecycle.rootControllersDidLoad")

    /// Policy: handle an opened URL (`ghostgram://`, `gg://`, or any other) before Telegram does.
    /// `true` = handled. Main thread.
    public static let openURL = GGHookPoint<(URL, AccountContext, NavigationController) -> Bool>("lifecycle.openURL")

    /// Policy: keep MTProto network & Postbox transactions active in background (Sideload Push
    /// local keep-alive mode). Presence stays offline (`shouldKeepOnlinePresence` untouched).
    public static let keepsBackgroundConnection = GGHookPoint<() -> Bool>("lifecycle.keepsBackgroundConnection")

    /// Policy: automatically clear delivered local Keep-Alive notifications when their messages
    /// are marked read (on this device or synced from another device).
    public static let autoClearLocalNotifications = GGHookPoint<() -> Bool>("lifecycle.autoClearLocalNotifications")

    public static func shouldAutoClearLocalNotifications() -> Bool {
        if GGLifecycleHooks.autoClearLocalNotifications.handlers.isEmpty {
            return true
        }
        for handler in GGLifecycleHooks.autoClearLocalNotifications.handlers {
            if !handler() {
                return false
            }
        }
        return true
    }

    /// Policy: suppress native Telegram APNs token registration (and actively unregister any
    /// previously registered APNs token on Telegram's server) while Sideload Push handles
    /// notifications, preventing undecryptable "You have a new message" APNs fallback spam.
    private static let suppressNativeApsPushPromise = ValuePromise<Bool>(false, ignoreRepeated: true)

    public static var suppressNativeApsPushSignal: Signal<Bool, NoError> {
        return GGLifecycleHooks.suppressNativeApsPushPromise.get()
    }

    public static func setSuppressNativeApsPush(_ suppress: Bool) {
        GGLifecycleHooks.suppressNativeApsPushPromise.set(suppress)
    }

    public static func shouldKeepBackgroundConnection() -> Bool {
        for handler in GGLifecycleHooks.keepsBackgroundConnection.handlers {
            if handler() {
                return true
            }
        }
        return false
    }

    public static func handleURL(_ url: URL, context: AccountContext, navigationController: NavigationController) -> Bool {
        for handler in GGLifecycleHooks.openURL.handlers {
            if handler(url, context, navigationController) {
                return true
            }
        }
        return false
    }

    public static func notifyDidBecomeActive() {
        for handler in GGLifecycleHooks.applicationDidBecomeActive.handlers {
            handler()
        }
    }

    public static func notifyWillResignActive() {
        for handler in GGLifecycleHooks.applicationWillResignActive.handlers {
            handler()
        }
    }

    public static func notifyDidEnterBackground() {
        for handler in GGLifecycleHooks.applicationDidEnterBackground.handlers {
            handler()
        }
    }

    public static func notifyRootControllersDidLoad(context: AccountContext, navigationController: NavigationController) {
        for handler in GGLifecycleHooks.rootControllersDidLoad.handlers {
            handler(context, navigationController)
        }
    }
}

/// Order, visibility and extra tabs of the main tab bar. Height, labels and width are W2-5's
/// own edits in TabBarUI (not a frozen module).
public struct GGRootTabContext {
    public let context: AccountContext
    /// Telegram's controllers, for identification (`===`).
    public let contacts: ViewController
    public let calls: ViewController?
    public let chatList: ViewController
    public let settings: ViewController

    public init(context: AccountContext, contacts: ViewController, calls: ViewController?, chatList: ViewController, settings: ViewController) {
        self.context = context
        self.contacts = contacts
        self.calls = calls
        self.chatList = chatList
        self.settings = settings
    }
}

public enum GGRootHooks {
    /// Transformer of the tab controllers before they are set (reorder, hide, append).
    /// Keep the chat list: the app expects it.
    public static let tabControllers = GGHookPoint<(inout [ViewController], GGRootTabContext) -> Void>("root.tabControllers")

    public static func arrangeTabs(_ controllers: [ViewController], context: GGRootTabContext) -> [ViewController] {
        if GGRootHooks.tabControllers.isEmpty {
            return controllers
        }
        var result = controllers
        for handler in GGRootHooks.tabControllers.handlers {
            handler(&result, context)
        }
        if !result.contains(where: { $0 === context.chatList }) {
            assertionFailure("GGRootHooks.tabControllers removed the chat list")
            return controllers
        }
        return result
    }

    /// The index to select after `arrangeTabs`: where `preferred` ended up, or `fallback`.
    public static func selectedIndex(_ controllers: [ViewController], preferred: ViewController, fallback: Int) -> Int {
        if GGRootHooks.tabControllers.isEmpty {
            return fallback
        }
        return controllers.firstIndex(where: { $0 === preferred }) ?? fallback
    }
}
