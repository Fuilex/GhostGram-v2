import Foundation
import SwiftSignalKit
import TelegramCore
import TelegramUIPreferences
import AccountContext
import GGCore
import GGHooks
import GGAppearanceSettings

/// Bidirectional sync between `GGAppearanceSettings.playerV2` and Telegram's Debug setting
/// `ExperimentalUISettings.playerV2`.
enum GGAppearancePlayerV2 {
    private static var settingDisposable: Disposable?
    private static var accountManagerDisposable: Disposable?
    private static var isSyncingFromTelegram = false
    private static var isBound = false

    static func register() {
        GGLifecycleHooks.rootControllersDidLoad.register({ context, _ in
            GGAppearancePlayerV2.bindIfNeeded(context: context)
        })
    }

    private static func bindIfNeeded(context: AccountContext) {
        if GGAppearancePlayerV2.isBound {
            return
        }
        GGAppearancePlayerV2.isBound = true
        let accountManager = context.sharedContext.accountManager

        GGAppearancePlayerV2.accountManagerDisposable = (accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.experimentalUISettings])
        |> map { sharedData -> Bool in
            let settings = sharedData.entries[ApplicationSpecificSharedDataKeys.experimentalUISettings]?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
            return settings.playerV2
        }
        |> distinctUntilChanged
        |> deliverOnMainQueue).start(next: { value in
            if GGAppearanceSettings.playerV2.value != value {
                GGAppearancePlayerV2.isSyncingFromTelegram = true
                GGAppearanceSettings.playerV2.set(value)
                GGAppearancePlayerV2.isSyncingFromTelegram = false
            }
        })

        GGAppearancePlayerV2.settingDisposable = (GGAppearanceSettings.playerV2.signal
        |> distinctUntilChanged
        |> deliverOnMainQueue).start(next: { value in
            if GGAppearancePlayerV2.isSyncingFromTelegram {
                return
            }
            let _ = accountManager.transaction({ transaction in
                transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { entry in
                    var settings = entry?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
                    if settings.playerV2 == value {
                        return entry
                    }
                    settings.playerV2 = value
                    return EnginePreferencesEntry(settings)
                })
            }).start()
        })
    }
}
