import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramPresentationData
import TelegramUIPreferences
import AccountContext
import AppBundle
import TelegramCore
import ComponentFlow
import TabBarComponent
import GlassBackgroundComponent
import WallpaperBackgroundNode
import GGCore
import GGHooks
import GGSettingsUI

private func ggPreviewGlyph(_ name: String, color: UIColor) -> UIImage? {
    return generateTintedImage(image: UIImage(bundleImageName: name), color: color)
}

/// «Панели» › input field: stands on the chat's real wallpaper, its bars are Telegram 13's glass, as on
/// screen: the wallpaper node is laid out over the block and follows the theme.
class GGPanelsPreviewBase: UIView {
    private var wallpaperNode: WallpaperBackgroundNode?
    private var wallpaperTheme: PresentationTheme?
    private var wallpaper: TelegramWallpaper?
    private var glyphTheme: PresentationTheme?
    private var glyphs: [String: UIImage] = [:]

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.clipsToBounds = true
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    func updateWallpaper(context: GGMenuContext) {
        let presentationData = context.presentationData
        let node: WallpaperBackgroundNode
        if let current = self.wallpaperNode {
            node = current
        } else {
            node = createWallpaperBackgroundNode(context: context.context, forChatDisplay: false)
            node.isUserInteractionEnabled = false
            self.insertSubview(node.view, at: 0)
            self.wallpaperNode = node
        }
        if self.wallpaper != presentationData.chatWallpaper {
            self.wallpaper = presentationData.chatWallpaper
            node.update(wallpaper: presentationData.chatWallpaper, animated: false)
        }
        if self.wallpaperTheme !== presentationData.theme {
            self.wallpaperTheme = presentationData.theme
            node.updateBubbleTheme(bubbleTheme: presentationData.theme, bubbleCorners: presentationData.chatBubbleCorners)
        }
        // A screen-high wallpaper, cut by the block — the pattern keeps the chat's scale.
        let wallpaperFrame = CGRect(x: 0.0, y: -200.0, width: self.bounds.width, height: self.bounds.height + 400.0)
        if node.frame != wallpaperFrame {
            node.frame = wallpaperFrame
            node.updateLayout(size: wallpaperFrame.size, displayMode: .aspectFill, transition: .immediate)
        }
    }

    func updateGlass(_ view: GlassBackgroundView, frame: CGRect, cornerRadius: CGFloat, theme: PresentationTheme) {
        view.frame = frame
        view.update(size: frame.size, cornerRadius: cornerRadius, isDark: theme.overallDarkAppearance, tintColor: .init(kind: .panel), isInteractive: false, transition: .immediate)
    }

    func glyph(_ name: String, color: UIColor, theme: PresentationTheme) -> UIImage? {
        if self.glyphTheme !== theme {
            self.glyphTheme = theme
            self.glyphs.removeAll()
        }
        let key = name + "|\(color.hashValue)"
        if let image = self.glyphs[key] {
            return image
        }
        let image = ggPreviewGlyph(name, color: color)
        self.glyphs[key] = image
        return image
    }
}

/// «Панели» › tab bar: Telegram's own bar (`TabBarComponent`) with the account's real tabs — their icons,
/// the avatar of «Настройки», the unread badges, the selection lens — in the user's order, names and
/// style, over a chat list, as on screen. When Dock Mini-Player is enabled, animates the real tab bar
/// collapsing and expanding together with a floating Liquid Glass mini-player pill (auto-cycles and
/// responds immediately to taps).
final class GGTabBarPreviewView: UIView, GGMenuPreviewView {
    static let height: CGFloat = 184.0

    private struct DockPose {
        var tabs: Double = 0.0
        var squeeze: Double = 0.0
        var drop: Double = 0.0
    }

    private var listNode: GGPreviewChatListNode?
    private var listKey: (theme: ObjectIdentifier, fontSize: PresentationFontSize, width: CGFloat)?
    private let tabBar = ComponentView<Empty>()
    /// Telegram's own «Calls» tab switch: the organizer hides Calls through it, not through
    /// `hiddenTabs`. Known synchronously from the built tab bar, then followed.
    private var showsCallsTab: Bool?
    private var callsDisposable: MetaDisposable?
    private var lastContext: GGMenuContext?
    private var isUpdating = false

    // Live dock mini-player preview elements
    private let dockGlassContainer = GlassBackgroundContainerView(spacing: 6.0)
    private let dockGlassView = GlassBackgroundView()
    private let dockPillHost = UIView()
    private let dockPillClip = UIView()
    private let dockArtBox = UIView()
    private let dockArtIcon = UIImageView()
    private let dockTitle = UILabel()
    private let dockArtist = UILabel()
    private let dockPlayIcon = UIImageView()
    private let dockNextIcon = UIImageView()
    private let dockCloseIcon = UIImageView()
    private let dockProgressTrack = UIView()
    private let dockProgressFill = UIView()

    private var dockDisplayLink: SharedDisplayLinkDriver.Link?
    private var dockHoldWorkItem: DispatchWorkItem?
    private var dockEnabled = false
    private var dockIsDark = true
    private var dockBarRect = CGRect.zero
    private var dockLeftIndex = 0
    private var dockRightIndex = 0
    private var dockTabCount = 0

    private var isCompact = false
    private var currentPose = DockPose()
    private var animFromPose = DockPose()
    private var initialVelocity = DockPose()
    private var animVelocity = DockPose()
    private var animElapsed: Double = 0.0
    private var animDuration: Double = 0.0
    private var isAnimatingDock = false
    private var buttonProgress: CGFloat = 0.0
    private var buttonStartProgress: CGFloat = 0.0
    private var idleCycleElapsed: Double = 0.0
    private var trackProgressPhase: Double = 0.34

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.clipsToBounds = true

        self.dockGlassContainer.isUserInteractionEnabled = false
        self.dockGlassContainer.isHidden = true
        self.addSubview(self.dockGlassContainer)
        self.dockGlassContainer.contentView.addSubview(self.dockGlassView)

        self.dockPillHost.clipsToBounds = false
        self.dockPillHost.isHidden = true
        self.dockPillHost.isUserInteractionEnabled = false
        self.dockPillHost.layer.shadowColor = UIColor.black.cgColor
        self.dockPillHost.layer.shadowOpacity = 0.22
        self.dockPillHost.layer.shadowRadius = 12.0
        self.dockPillHost.layer.shadowOffset = CGSize(width: 0.0, height: 5.0)
        self.addSubview(self.dockPillHost)

        self.dockPillClip.clipsToBounds = true
        self.dockPillClip.layer.cornerCurve = .continuous
        self.dockPillHost.addSubview(self.dockPillClip)

        self.dockArtBox.layer.cornerRadius = 9.0
        self.dockArtBox.clipsToBounds = true
        self.dockPillClip.addSubview(self.dockArtBox)

        self.dockArtIcon.contentMode = .center
        self.dockArtBox.addSubview(self.dockArtIcon)

        self.dockTitle.font = Font.semibold(13.5)
        self.dockTitle.text = "Take My Time/Rifles"
        self.dockTitle.numberOfLines = 1
        self.dockTitle.lineBreakMode = .byTruncatingTail
        self.dockPillClip.addSubview(self.dockTitle)

        self.dockArtist.font = Font.regular(11.5)
        self.dockArtist.text = "Black Rebel Motorcycle Club"
        self.dockArtist.numberOfLines = 1
        self.dockArtist.lineBreakMode = .byTruncatingTail
        self.dockPillClip.addSubview(self.dockArtist)

        let playSym = UIImage.SymbolConfiguration(pointSize: 15.0, weight: .semibold)
        self.dockPlayIcon.contentMode = .center
        self.dockPlayIcon.image = UIImage(systemName: "pause.fill", withConfiguration: playSym)
        self.dockPillClip.addSubview(self.dockPlayIcon)

        let nextSym = UIImage.SymbolConfiguration(pointSize: 14.5, weight: .semibold)
        self.dockNextIcon.contentMode = .center
        self.dockNextIcon.image = UIImage(systemName: "forward.fill", withConfiguration: nextSym)
        self.dockPillClip.addSubview(self.dockNextIcon)

        let closeSym = UIImage.SymbolConfiguration(pointSize: 12.5, weight: .medium)
        self.dockCloseIcon.contentMode = .center
        self.dockCloseIcon.image = UIImage(systemName: "xmark", withConfiguration: closeSym)
        self.dockPillClip.addSubview(self.dockCloseIcon)

        self.dockProgressTrack.clipsToBounds = true
        self.dockProgressTrack.layer.cornerRadius = 1.0
        self.dockPillClip.addSubview(self.dockProgressTrack)
        self.dockProgressFill.layer.cornerRadius = 1.0
        self.dockProgressTrack.addSubview(self.dockProgressFill)

        let tap = UITapGestureRecognizer(target: self, action: #selector(self.previewTapped))
        self.addGestureRecognizer(tap)
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    deinit {
        self.callsDisposable?.dispose()
        self.dockDisplayLink?.invalidate()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if self.window == nil {
            self.stopDockAnimation()
        } else if self.dockEnabled {
            self.startDockAnimationIfNeeded()
        }
    }

    @objc private func previewTapped() {
        guard self.dockEnabled else {
            return
        }
        self.dockHoldWorkItem?.cancel()
        self.dockHoldWorkItem = nil
        self.idleCycleElapsed = 0.0
        self.setCompact(!self.isCompact)
    }

    private func startDockAnimationIfNeeded() {
        guard self.window != nil, self.dockEnabled else {
            return
        }
        if self.isAnimatingDock {
            guard self.dockDisplayLink == nil else { return }
            self.dockDisplayLink = SharedDisplayLinkDriver.shared.add(framesPerSecond: .max, { [weak self] dt in
                self?.tickDock(Double(dt))
            })
        } else {
            self.scheduleNextDockCycle()
        }
    }

    private func scheduleNextDockCycle() {
        self.dockHoldWorkItem?.cancel()
        guard self.window != nil, self.dockEnabled, !self.isAnimatingDock else {
            return
        }
        let holdTime = self.isCompact ? 1.85 : 2.10
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.window != nil, self.dockEnabled else { return }
            self.dockHoldWorkItem = nil
            self.setCompact(!self.isCompact)
        }
        self.dockHoldWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + holdTime, execute: work)
    }

    private func stopDockAnimation() {
        self.dockDisplayLink?.invalidate()
        self.dockDisplayLink = nil
        self.dockHoldWorkItem?.cancel()
        self.dockHoldWorkItem = nil
    }

    private static func dockRamp(_ begin: Double, _ end: Double, _ t: Double) -> Double {
        let u = max(0.0, min(1.0, (t - begin) / (end - begin)))
        return u * u * (3.0 - 2.0 * u)
    }

    private static func dockDuration(from: DockPose, compact: Bool) -> Double {
        let goal: Double = compact ? 1.0 : 0.0
        let dist = max(abs(goal - from.tabs), max(abs(goal - from.squeeze), abs(goal - from.drop)))
        return 0.46 * sqrt(min(1.0, dist))
    }

    private static func dockAxis(x: Double, velocity: Double, goal: Double, time: Double, delay: Double, omega: Double, damping: Double) -> Double {
        var t = max(0.0, time)
        if abs(velocity) < 0.01 && abs(x - goal) > 0.999 {
            t = max(0.0, t - delay)
        }
        let decay = omega * damping
        let freq = omega * sqrt(1.0 - damping * damping)
        let delta = x - goal
        return goal + exp(-decay * t) * (delta * cos(freq * t) + (velocity + decay * delta) * sin(freq * t) / freq)
    }

    private static func dockSample(from: DockPose, velocity: DockPose, compact: Bool, t: Double) -> DockPose {
        let goal: Double = compact ? 1.0 : 0.0
        if t <= 0.0 { return from }
        if t >= 1.0 { return DockPose(tabs: goal, squeeze: goal, drop: goal) }
        let fullDuration = 0.46
        let time = t * fullDuration
        let rate = GGTabBarPreviewView.dockDuration(from: from, compact: compact) / fullDuration
        let tail = 1.0 - GGTabBarPreviewView.dockRamp(0.78, 1.0, t)
        let row = dockAxis(x: from.tabs, velocity: velocity.tabs * rate, goal: goal, time: time, delay: 0.0, omega: compact ? 20.9 : 23.0, damping: compact ? 0.94 : 0.985)
        let width = dockAxis(x: from.squeeze, velocity: velocity.squeeze * rate, goal: goal, time: time, delay: compact ? 0.0 : 0.044, omega: compact ? 16.4 : 16.1, damping: 0.88)
        let height = dockAxis(x: from.drop, velocity: velocity.drop * rate, goal: goal, time: time, delay: compact ? 0.058 : 0.009, omega: compact ? 16.3 : 21.5, damping: compact ? 0.88 : 0.84)
        return DockPose(
            tabs: max(0.0, min(1.0, goal + (row - goal) * tail)),
            squeeze: goal + (max(-0.014, min(1.014, width)) - goal) * tail,
            drop: goal + (max(-0.020, min(1.020, height)) - goal) * tail
        )
    }

    private func setCompact(_ compact: Bool) {
        guard compact != self.isCompact else { return }
        self.isCompact = compact
        self.animFromPose = self.currentPose
        self.initialVelocity = self.animVelocity
        self.buttonStartProgress = self.buttonProgress
        self.animElapsed = 0.0
        self.animDuration = max(0.001, GGTabBarPreviewView.dockDuration(from: self.currentPose, compact: compact))
        self.isAnimatingDock = true
        self.startDockAnimationIfNeeded()
    }

    private func tickDock(_ rawDt: Double) {
        guard self.dockEnabled, self.window != nil, self.isAnimatingDock else {
            self.dockDisplayLink?.invalidate()
            self.dockDisplayLink = nil
            return
        }
        let dt = min(max(0.001, rawDt), 0.05)
        self.trackProgressPhase += dt * 0.04
        if self.trackProgressPhase > 0.92 {
            self.trackProgressPhase = 0.14
        }

        self.animElapsed += dt
        let t = self.animDuration > 0.001 ? min(1.0, self.animElapsed / self.animDuration) : 1.0
        let nextPose = GGTabBarPreviewView.dockSample(from: self.animFromPose, velocity: self.initialVelocity, compact: self.isCompact, t: t)
        let invDt = max(1.0, 1.0 / max(0.004, dt))
        self.animVelocity = DockPose(
            tabs: (nextPose.tabs - self.currentPose.tabs) * invDt,
            squeeze: (nextPose.squeeze - self.currentPose.squeeze) * invDt,
            drop: (nextPose.drop - self.currentPose.drop) * invDt
        )
        self.currentPose = nextPose
        let smoothT = CGFloat(GGTabBarPreviewView.dockRamp(0.0, 1.0, t))
        let goalBtn: CGFloat = self.isCompact ? 1.0 : 0.0
        self.buttonProgress = self.buttonStartProgress + (goalBtn - self.buttonStartProgress) * smoothT
        if t >= 1.0 {
            self.isAnimatingDock = false
            self.animVelocity = DockPose()
            self.buttonProgress = goalBtn
            self.idleCycleElapsed = 0.0
            self.dockDisplayLink?.invalidate()
            self.dockDisplayLink = nil
            self.scheduleNextDockCycle()
        }
        self.layoutDockOverlay()
    }

    private func layoutDockOverlay() {
        let size = self.bounds.size
        guard self.dockEnabled, size.width > 10.0, self.dockBarRect.width > 40.0 else {
            return
        }
        let row = self.dockBarRect
        let tabs = CGFloat(max(0.0, min(1.0, self.currentPose.tabs)))
        let squeeze = CGFloat(self.currentPose.squeeze)
        let drop = CGFloat(self.currentPose.drop)

        if self.dockTabCount >= 2 {
            (self.tabBar.view as? TabBarComponent.View)?.setMusicDock(progress: tabs, left: self.dockLeftIndex, right: self.dockRightIndex)
        }

        let inset = max(0.0, min(8.0, (row.width - 294.0) / 3.5))
        let gap = 8.0 + 0.75 * inset
        let circleInset = inset + 48.0 + gap
        let targetWidth = max(142.0, row.width - 2.0 * circleInset)
        let fullWidth = min(520.0, size.width - 28.0)
        let pillWidth = fullWidth + (targetWidth - fullWidth) * squeeze
        let pillHeight: CGFloat = 48.0
        let top = row.minY - 8.0 - pillHeight
        let pillFrame = CGRect(
            x: row.midX - pillWidth * 0.5,
            y: top + (row.midY - pillHeight * 0.5 - top) * drop,
            width: pillWidth,
            height: pillHeight
        )
        self.dockPillHost.frame = pillFrame
        self.dockPillClip.frame = CGRect(origin: .zero, size: pillFrame.size)
        self.dockPillClip.layer.cornerRadius = pillHeight * 0.5

        let glassFrame = CGRect(x: 0.0, y: top - 8.0, width: size.width, height: row.maxY - top + 16.0)
        self.dockGlassContainer.frame = glassFrame
        self.dockGlassContainer.update(size: glassFrame.size, isDark: self.dockIsDark, transition: .immediate)
        self.dockGlassView.frame = pillFrame.offsetBy(dx: -glassFrame.minX, dy: -glassFrame.minY)
        self.dockGlassView.update(size: pillFrame.size, cornerRadius: pillHeight * 0.5, isDark: self.dockIsDark, tintColor: .init(kind: .panel), isInteractive: false, transition: .immediate)

        let artSide = max(30.0, pillHeight - 16.0)
        let artFrame = CGRect(x: 9.0, y: floor((pillHeight - artSide) * 0.5), width: artSide, height: artSide)
        self.dockArtBox.frame = artFrame
        self.dockArtIcon.frame = CGRect(origin: .zero, size: artFrame.size)

        let collapseT = max(0.0, min(1.0, squeeze))
        let playW: CGFloat = 32.0
        let nextW: CGFloat = 34.0
        let closeW: CGFloat = 28.0
        let btnH: CGFloat = 38.0
        let btnY = floor((pillHeight - btnH) * 0.5)
        let rightPad: CGFloat = 8.0

        let secondaryAlpha = 1.0 - CGFloat(GGTabBarPreviewView.dockRamp(0.0, 0.35, Double(collapseT)))
        let expandedPlayX = pillWidth - rightPad - closeW - nextW - playW
        let compactPlayX = pillWidth - rightPad - playW
        let playX = expandedPlayX + (compactPlayX - expandedPlayX) * collapseT

        self.dockPlayIcon.frame = CGRect(x: playX, y: btnY, width: playW, height: btnH)
        self.dockNextIcon.frame = CGRect(x: pillWidth - rightPad - closeW - nextW, y: btnY, width: nextW, height: btnH)
        self.dockCloseIcon.frame = CGRect(x: pillWidth - rightPad - closeW, y: btnY, width: closeW, height: btnH)
        self.dockNextIcon.alpha = secondaryAlpha
        self.dockCloseIcon.alpha = secondaryAlpha

        let textX = artFrame.maxX + 9.0
        let textWidth = max(18.0, playX - 4.0 - textX)
        let titleH = ceil(self.dockTitle.font.lineHeight)
        let artistH = ceil(self.dockArtist.font.lineHeight)
        let textY = floor((pillHeight - (titleH + artistH)) * 0.5)
        self.dockTitle.frame = CGRect(x: textX, y: textY, width: textWidth, height: titleH)
        self.dockArtist.frame = CGRect(x: textX, y: textY + titleH, width: textWidth, height: artistH)

        let trackInset: CGFloat = 22.0
        self.dockProgressTrack.frame = CGRect(x: trackInset, y: pillHeight - 3.5, width: max(10.0, pillWidth - trackInset * 2.0), height: 2.0)
        self.dockProgressFill.frame = CGRect(x: 0.0, y: 0.0, width: self.dockProgressTrack.bounds.width * CGFloat(self.trackProgressPhase), height: 2.0)
    }

    /// Starts following Telegram's «Calls» tab switch once per view; a change redraws the preview.
    private func followCallsTab(context: GGMenuContext) {
        if self.callsDisposable != nil {
            return
        }
        if self.showsCallsTab == nil, let entry = GGRootRegistry.shared.allEntries.first(where: { $0.context === context.context }) {
            // The built tab bar has the calls controller only while Telegram shows the tab.
            self.showsCallsTab = entry.calls != nil
        }
        let disposable = MetaDisposable()
        self.callsDisposable = disposable
        disposable.set((GGTabBarScreens.showsCallsTab(context: context.context)
        |> deliverOnMainQueue).start(next: { [weak self] value in
            guard let self, self.showsCallsTab != value else {
                return
            }
            self.showsCallsTab = value
            if !self.isUpdating, let lastContext = self.lastContext {
                self.update(context: lastContext)
            }
        }))
    }

    func update(context: GGMenuContext) {
        self.lastContext = context
        self.isUpdating = true
        defer {
            self.isUpdating = false
        }
        self.followCallsTab(context: context)

        let size = self.bounds.size
        if size.width <= 0.0 {
            return
        }
        let presentationData = context.presentationData
        let theme = presentationData.theme
        let strings = presentationData.strings
        self.dockIsDark = theme.overallDarkAppearance

        // The chat list the bar floats over.
        self.backgroundColor = theme.chatList.backgroundColor
        let listNode: GGPreviewChatListNode
        if let current = self.listNode {
            listNode = current
        } else {
            listNode = GGPreviewChatListNode(context: context.context)
            self.insertSubview(listNode.view, at: 0)
            self.listNode = listNode
        }
        listNode.frame = CGRect(origin: CGPoint(), size: size)
        let listKey = (theme: ObjectIdentifier(theme), fontSize: presentationData.listsFontSize, width: size.width)
        if self.listKey.map({ $0.theme != listKey.theme || $0.fontSize != listKey.fontSize || $0.width != listKey.width }) ?? true {
            self.listKey = listKey
            listNode.update(context: context.context, presentationData: presentationData, rows: GGPreviewChatListRow.samples(), width: size.width)
        }

        // The bar: respect Dock Mini-Player and Standard Dock Size exactly as live TabBarController does.
        let dockPlayerActive = GGDockSettings.dockMiniPlayer.value
        let standardDock = GGDockSettings.dockStandardSize.value
        let useDock = dockPlayerActive || standardDock
        let isWide = standardDock ? true : InterfaceSettings.wideTabBar.value
        let hidesBar = InterfaceSettings.hideTabBar.value
        let heightOffset: CGFloat = standardDock ? 0.0 : CGFloat(GGTabBarLayout.clampHeightOffset(context.displayValue(.global(InterfaceSettings.tabBarHeightOffset))))
        let bottomOffset: CGFloat = standardDock ? 0.0 : CGFloat(GGTabBarLayout.clampBottomOffset(context.displayValue(.global(InterfaceSettings.tabBarBottomOffset))))
        let style = GGTabBarStyle(
            hidesTitles: InterfaceSettings.hideTabTitles.value,
            isWide: isWide,
            fitsItems: !isWide,
            hidesBar: hidesBar,
            heightOffset: heightOffset,
            bottomOffset: bottomOffset,
            titlesRevision: InterfaceSnapshots.shared.current.tabBarStyle.titlesRevision
        )
        let order = GGTabBarLayout.normalizedOrder(InterfaceSettings.tabOrder.value)
        var hidden = Set(InterfaceSettings.hiddenTabs.value)
        if self.showsCallsTab == false {
            hidden.insert(GGTabBarLayout.calls)
        }
        let visible = order.filter { !hidden.contains($0) }
        // The account's own tab items (icons, avatar, badges); drawn ones only while its root is not built.
        let entry = GGRootRegistry.shared.allEntries.first(where: { $0.context === context.context })
        let icons: [String: String] = [
            GGTabBarLayout.contacts: "Chat List/Tabs/IconContacts",
            GGTabBarLayout.calls: "Chat List/Tabs/IconCalls",
            GGTabBarLayout.chats: "Chat List/Tabs/IconChats",
            GGTabBarLayout.settings: "Chat List/Tabs/IconSettings"
        ]
        var items: [TabBarComponent.Item] = []
        var selectedId: AnyHashable?
        var chatsIndex: Int?
        var settingsIndex: Int?
        for (idx, id) in visible.enumerated() {
            let content: TabBarComponent.Item.Content
            let itemId: AnyHashable
            if let tabBarItem = entry?.controller(for: id)?.tabBarItem {
                content = .tabBarItem(tabBarItem)
                itemId = AnyHashable(ObjectIdentifier(tabBarItem))
            } else {
                content = .customItem(TabBarComponent.Item.Content.CustomItem(id: id, title: GGTabBarScreens.title(id, strings: strings), icon: .bundleIcon(name: icons[id] ?? "")))
                itemId = AnyHashable(id)
            }
            if id == GGTabBarLayout.chats {
                selectedId = itemId
                chatsIndex = idx
            }
            if id == GGTabBarLayout.settings {
                settingsIndex = idx
            }
            items.append(TabBarComponent.Item(content: content, action: { _ in }, doubleTapAction: nil, contextAction: nil))
        }
        let sideInset: CGFloat = standardDock ? 20.0 : (isWide ? 8.0 : 12.0)
        let bottomInset: CGFloat = 12.0 + style.bottomOffset
        let showSearch = InterfaceSettings.tabBarSearch.value
        let barSize = self.tabBar.update(
            transition: .immediate,
            component: AnyComponent(TabBarComponent(
                theme: theme,
                strings: strings,
                items: items,
                search: showSearch ? TabBarComponent.Search(isActive: false, activate: {}, deactivate: {}) : nil,
                selectedId: selectedId,
                outerInsets: UIEdgeInsets(top: 0.0, left: sideInset, bottom: bottomInset, right: sideInset),
                axis: .horizontal,
                isCompact: false,
                usesSystemLayout: !isWide,
                usesMusicDock: useDock,
                ggStyle: style
            )),
            environment: {},
            containerSize: CGSize(width: max(1.0, size.width - sideInset * 2.0), height: 100.0)
        )
        if let barView = self.tabBar.view {
            if barView.superview == nil {
                barView.isUserInteractionEnabled = false
                self.insertSubview(barView, belowSubview: self.dockGlassContainer)
            }
            barView.isHidden = style.hidesBar || items.isEmpty
            let barFrame = CGRect(origin: CGPoint(x: floor((size.width - barSize.width) * 0.5), y: size.height - bottomInset - barSize.height), size: barSize)
            barView.frame = barFrame
            self.dockBarRect = barFrame
        }

        // Theme and toggle the live floating dock mini-player preview.
        let fg: UIColor = theme.overallDarkAppearance ? .white : theme.list.itemPrimaryTextColor
        let sec: UIColor = theme.overallDarkAppearance ? UIColor(white: 1.0, alpha: 0.65) : theme.list.itemSecondaryTextColor
        self.dockTitle.textColor = fg
        self.dockArtist.textColor = sec
        self.dockPlayIcon.tintColor = fg
        self.dockNextIcon.tintColor = fg
        self.dockCloseIcon.tintColor = sec
        self.dockArtBox.backgroundColor = theme.overallDarkAppearance ? UIColor(white: 1.0, alpha: 0.12) : UIColor(white: 0.0, alpha: 0.08)
        let noteSym = UIImage.SymbolConfiguration(pointSize: 15.0, weight: .semibold)
        self.dockArtIcon.image = UIImage(systemName: "music.note", withConfiguration: noteSym)?.withTintColor(theme.list.itemAccentColor, renderingMode: .alwaysOriginal)
        self.dockProgressTrack.backgroundColor = fg.withAlphaComponent(0.14)
        self.dockProgressFill.backgroundColor = theme.list.itemAccentColor

        self.dockTabCount = items.count
        let rightIdx = settingsIndex ?? max(0, items.count - 1)
        let fallbackLeft = rightIdx == 0 ? min(1, max(0, items.count - 1)) : 0
        let leftIdx = (chatsIndex != nil && chatsIndex != rightIdx) ? chatsIndex! : fallbackLeft
        self.dockLeftIndex = leftIdx
        self.dockRightIndex = rightIdx

        self.dockEnabled = dockPlayerActive && !items.isEmpty
        self.dockGlassContainer.isHidden = !self.dockEnabled
        self.dockPillHost.isHidden = !self.dockEnabled

        if self.dockEnabled {
            self.bringSubviewToFront(self.dockGlassContainer)
            self.bringSubviewToFront(self.dockPillHost)
            self.layoutDockOverlay()
            self.startDockAnimationIfNeeded()
        } else {
            self.stopDockAnimation()
            self.isAnimatingDock = false
            self.isCompact = false
            self.buttonProgress = 0.0
            self.buttonStartProgress = 0.0
            self.currentPose = DockPose()
            self.animVelocity = DockPose()
            (self.tabBar.view as? TabBarComponent.View)?.setMusicDock(progress: 0.0, left: 0, right: 0)
        }
    }
}

/// «Панели» › input field: the chat's input bar as it looks while typing — the attach button, the field
/// with a line of text and the emoji and send buttons inside it — with the editor's margins and button
/// offsets, the formatting toolbar under it with all of its buttons, and «Счётчик символов» where the
/// chat puts it: before the send button while the text is one line, in the field's top-right corner
/// past it (owner, build 189: the drawn field did not look like the real one).
final class GGInputBarPreviewView: GGPanelsPreviewBase, GGMenuPreviewView {
    static let height: CGFloat = 150.0

    private let toolbarGlass = GlassBackgroundView()
    private var toolbarButtons: [UIImageView] = []
    private let fieldGlass = GlassBackgroundView()
    private let fieldText = UILabel()
    private let attachGlass = GlassBackgroundView()
    private let attachIcon = UIImageView()
    private let emojiIcon = UIImageView()
    private let sendBackground = UIImageView()
    private let sendIcon = UIImageView()
    private let counterLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.addSubview(self.toolbarGlass)
        for name in GGFormattingToolbar.symbolNames {
            let view = UIImageView(image: UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15.0, weight: .semibold)))
            view.contentMode = .center
            self.addSubview(view)
            self.toolbarButtons.append(view)
        }
        self.addSubview(self.fieldGlass)
        self.fieldText.numberOfLines = 2
        self.addSubview(self.fieldText)
        self.addSubview(self.attachGlass)
        self.attachIcon.contentMode = .center
        self.addSubview(self.attachIcon)
        self.emojiIcon.contentMode = .center
        self.emojiIcon.image = UIImage(systemName: "face.smiling", withConfiguration: UIImage.SymbolConfiguration(pointSize: 21.0, weight: .regular))
        self.addSubview(self.emojiIcon)
        self.sendBackground.image = generateStretchableFilledCircleImage(diameter: 34.0, color: .white)?.withRenderingMode(.alwaysTemplate)
        self.addSubview(self.sendBackground)
        self.sendIcon.contentMode = .center
        self.addSubview(self.sendIcon)
        self.addSubview(self.counterLabel)
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    func update(context: GGMenuContext) {
        let size = self.bounds.size
        if size.width <= 0.0 {
            return
        }
        self.updateWallpaper(context: context)
        let theme = context.presentationData.theme
        let geometry = InterfaceSettings.inputBarGeometry.value.clamped
        let showsToolbar = InterfaceSettings.formattingToolbar.value
        let showsCounter = InterfaceSettings.characterCounter.value

        let toolbarHeight = GGFormattingToolbar.height
        let toolbarSpacing: CGFloat = 6.0
        let buttonSize: CGFloat = 40.0
        // The chat panel's own measures: the emoji button is 32 pt wide, 4 pt from the send button.
        let accessoryWidth: CGFloat = 32.0
        let accessoryInset: CGFloat = 4.0
        let left = 10.0 + CGFloat(geometry.leftMargin) * 0.25
        let right = 10.0 + CGFloat(geometry.rightMargin) * 0.25
        let inputBottom = size.height - 12.0 - CGFloat(geometry.bottomOffset) * 0.15 - (showsToolbar ? toolbarHeight + toolbarSpacing : 0.0)

        // The text and the counter's room, decided as the chat decides it: one line with the room
        // before the send button, or two lines and the counter in the corner.
        let text = GGStrings.Menu.Preview.incomingText
        let textFont = Font.regular(15.0)
        let lineHeight = ceil(textFont.lineHeight)
        let counterFont = GGCharacterCounter.font(baseFontSize: 17.0)
        let slotWidth = showsCounter ? GGCharacterCounter.slotWidth(count: text.count, font: counterFont) : 0.0
        let fieldMinX = left + buttonSize + 6.0
        let fieldWidth = max(120.0, size.width - right - fieldMinX)
        let textInset: CGFloat = 14.0
        let rowTextWidth = fieldWidth - textInset - accessoryInset - accessoryWidth - buttonSize
        let textWidth = ceil((text as NSString).size(withAttributes: [.font: textFont]).width)
        // One line is decided without the room; text that wraps only because of it keeps the counter
        // before the send button (as in the chat).
        let usesSlot = slotWidth > 0.0 && textWidth <= rowTextWidth
        let lines: CGFloat = textWidth <= rowTextWidth - (usesSlot ? slotWidth : 0.0) ? 1.0 : 2.0

        let inputHeight: CGFloat = 40.0 + lineHeight * (lines - 1.0) + CGFloat(geometry.heightPadding) * 0.25
        let fieldFrame = CGRect(x: fieldMinX, y: inputBottom - inputHeight, width: fieldWidth, height: inputHeight)
        self.updateGlass(self.fieldGlass, frame: fieldFrame, cornerRadius: 20.0, theme: theme)
        self.fieldText.text = text
        self.fieldText.font = textFont
        self.fieldText.textColor = theme.chat.inputPanel.primaryTextColor
        self.fieldText.frame = CGRect(x: fieldFrame.minX + textInset, y: fieldFrame.minY + floor((40.0 - lineHeight) * 0.5), width: rowTextWidth - (usesSlot ? slotWidth : 0.0), height: lineHeight * lines)

        // The attach button outside the field; the send and emoji buttons inside it, at its bottom,
        // moved by the editor's offsets.
        let attachFrame = CGRect(x: left + CGFloat(geometry.attachX) * 0.25, y: inputBottom - buttonSize + CGFloat(geometry.attachY) * 0.25, width: buttonSize, height: buttonSize)
        self.updateGlass(self.attachGlass, frame: attachFrame, cornerRadius: buttonSize * 0.5, theme: theme)
        self.attachIcon.image = self.glyph("Chat/Input/Text/IconAttachment", color: theme.chat.inputPanel.panelControlColor, theme: theme)
        self.attachIcon.frame = attachFrame
        let sendFrame = CGRect(x: fieldFrame.maxX - buttonSize + CGFloat(geometry.sendX) * 0.25, y: fieldFrame.maxY - buttonSize + CGFloat(geometry.sendY) * 0.25, width: buttonSize, height: buttonSize)
        self.sendBackground.frame = sendFrame.insetBy(dx: 3.0, dy: 3.0)
        self.sendBackground.tintColor = theme.chat.inputPanel.panelControlAccentColor
        self.sendIcon.image = PresentationResourcesChat.chatInputPanelSendIconImage(theme)
        self.sendIcon.frame = sendFrame
        let emojiFrame = CGRect(x: fieldFrame.maxX - buttonSize - accessoryInset - (usesSlot ? slotWidth : 0.0) - accessoryWidth + CGFloat(geometry.accessoryX) * 0.25, y: fieldFrame.maxY - buttonSize + CGFloat(geometry.accessoryY) * 0.25, width: accessoryWidth, height: buttonSize)
        self.emojiIcon.tintColor = theme.chat.inputPanel.inputControlColor
        self.emojiIcon.frame = emojiFrame

        // The counter as the chat draws it (GGCharacterCounter).
        self.counterLabel.isHidden = !showsCounter
        self.counterLabel.font = counterFont
        self.counterLabel.textColor = theme.chat.inputPanel.panelControlColor
        self.counterLabel.text = "\(text.count)"
        let counterSize = self.counterLabel.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude))
        if usesSlot {
            let slotLeft = emojiFrame.maxX - 4.0
            let slotRight = sendFrame.minX + 3.0
            self.counterLabel.frame = CGRect(origin: CGPoint(x: floorToScreenPixels((slotLeft + slotRight - counterSize.width) * 0.5), y: floorToScreenPixels(sendFrame.midY - counterSize.height * 0.5)), size: counterSize)
        } else {
            self.counterLabel.frame = CGRect(origin: CGPoint(x: fieldFrame.maxX - counterSize.width - 11.0, y: fieldFrame.minY + 4.0), size: counterSize)
        }

        self.toolbarGlass.isHidden = !showsToolbar
        for button in self.toolbarButtons {
            button.isHidden = !showsToolbar
        }
        if showsToolbar {
            // As GGFormattingToolbar lays itself out: 4 pt inside the glass, equal columns.
            let toolbarFrame = CGRect(x: left, y: inputBottom + toolbarSpacing, width: max(40.0, size.width - left - right), height: toolbarHeight)
            self.updateGlass(self.toolbarGlass, frame: toolbarFrame, cornerRadius: toolbarHeight * 0.5, theme: theme)
            let buttonWidth = floor((toolbarFrame.width - 8.0) / CGFloat(self.toolbarButtons.count))
            for (index, button) in self.toolbarButtons.enumerated() {
                button.tintColor = theme.chat.inputPanel.panelControlColor
                button.frame = CGRect(x: toolbarFrame.minX + 4.0 + CGFloat(index) * buttonWidth, y: toolbarFrame.minY, width: buttonWidth, height: toolbarFrame.height)
            }
        }
    }
}

/// «Иконки»: a 2×2 grid of the glyphs the first enabled pack replaces (Telegram's own when no
/// pack is on). Pack files are read once per (pack, its icon list), not per rebuild.
final class GGIconsPreviewView: UIView, GGMenuPreviewView {
    private var cells: [UIImageView] = []
    private var cacheKey: String?
    private var images: [UIImage] = []
    private var packsDisposable: Disposable?
    private var packs: [GGIconPack] = []
    private var lastContext: GGMenuContext?

    override init(frame: CGRect) {
        super.init(frame: frame)
        for _ in 0 ..< 4 {
            let view = UIImageView()
            view.contentMode = .center
            view.layer.cornerRadius = 14.0
            view.clipsToBounds = true
            self.addSubview(view)
            self.cells.append(view)
        }
        self.packsDisposable = (GGIconPackStorage.shared.packs
        |> deliverOnMainQueue).start(next: { [weak self] packs in
            guard let self else {
                return
            }
            self.packs = packs
            self.cacheKey = nil
            if let context = self.lastContext {
                self.update(context: context)
            }
        })
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    deinit {
        self.packsDisposable?.dispose()
    }

    func update(context: GGMenuContext) {
        self.lastContext = context
        let theme = context.presentationData.theme
        let enabled = InterfaceSettings.iconPacks.value
        let pack = enabled.lazy.compactMap { id in self.packs.first(where: { $0.id == id }) }.first
        let key = (pack.map { "\($0.id)|\($0.icons.count)|\($0.icons.values.sorted().joined())" } ?? "stock") + "|\(ObjectIdentifier(theme).hashValue)"
        if key != self.cacheKey {
            self.cacheKey = key
            let color = theme.list.itemPrimaryTextColor
            // The pack's files are read and decoded off the main thread; the grid fills in when ready.
            ggInterfaceQueue.async { [weak self] in
                let images = GGIconPackResolver.previewImages(pack: pack).map { image in
                    return image.renderingMode == .alwaysTemplate ? (generateTintedImage(image: image, color: color) ?? image) : image
                }
                Queue.mainQueue().async { [weak self] in
                    guard let self, self.cacheKey == key else {
                        return
                    }
                    self.images = images
                    if let context = self.lastContext {
                        self.update(context: context)
                    }
                }
            }
        }
        let size = self.bounds.size
        let cellSide: CGFloat = min(64.0, (size.height - 36.0) / 2.0)
        let spacing: CGFloat = 12.0
        let gridWidth = cellSide * 2.0 + spacing
        let origin = CGPoint(x: floor((size.width - gridWidth) * 0.5), y: floor((size.height - gridWidth) * 0.5))
        for (index, cell) in self.cells.enumerated() {
            let row = CGFloat(index / 2)
            let column = CGFloat(index % 2)
            cell.frame = CGRect(x: origin.x + column * (cellSide + spacing), y: origin.y + row * (cellSide + spacing), width: cellSide, height: cellSide)
            cell.backgroundColor = ggPreviewOutlineColor(theme: theme).withAlphaComponent(0.25)
            cell.image = index < self.images.count ? self.images[index] : nil
        }
    }
}
