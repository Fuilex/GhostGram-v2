import Foundation

/// Shared Dock Bar, Playlist transition, and App Icon persistence settings accessible across
/// `GGInterface`, `GGAppearanceSettings`, `TabBarUI`, `ChatListUI`, and `TelegramUI`.
public enum GGDockSettings {
    /// Floating Liquid Glass mini-player in the dock bar (preserves original preference key).
    public static let dockMiniPlayer = GGSetting<Bool>("appearance.beta.dockMiniPlayer", default: false)
    /// Keep the bottom dock bar at fixed standard dimensions (on by default; turn off to resize).
    public static let dockStandardSize = GGSetting<Bool>("appearance.beta.dockStandardSize", default: true)
    /// Playlist open/close animation from dock bar: "morph" (fluid spring) or "telegram" (standard).
    public static let playlistAnimation = GGSetting<String>("interface.dock.playlistAnimation", default: "morph")
    /// Playlist height: "compact" (current Telegram sheet) or "standard" (full height).
    public static let playlistSize = GGSetting<String>("interface.dock.playlistSize", default: "compact")
    /// Persisted app icon name so sideloaded builds retain selection reliably across relaunches.
    public static let selectedAppIcon = GGSetting<String>("interface.appIcon.selected", default: "")

    public static func declare() {
        let _ = GGDockSettings.dockMiniPlayer
        let _ = GGDockSettings.dockStandardSize
        let _ = GGDockSettings.playlistAnimation
        let _ = GGDockSettings.playlistSize
        let _ = GGDockSettings.selectedAppIcon
    }
}
