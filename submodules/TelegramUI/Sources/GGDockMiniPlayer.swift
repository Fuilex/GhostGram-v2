import Foundation
import UIKit
import AppBundle
import TabBarUI
import Display
import AsyncDisplayKit
import SwiftSignalKit
import ComponentFlow
import TelegramCore
import TelegramPresentationData
import AccountContext
import UniversalMediaPlayer
import PeerMessagesMediaPlaylist
import GlassBackgroundComponent
import PhotoResources
import MusicAlbumArtResources
import InstantPageUI
import GGCore
import GGAppearanceSettings
import GGAppearance

// MARK: - 1. Exact Closed-Form 1D Damped Harmonic Spring Engine (ported from Qiwi Spotify PlayerMorph.x)

struct GGSpring1D {
    var position: Double
    var velocity: Double
    var target: Double
    var response: Double
    var damping: Double

    static let openResponse: Double = 0.44
    static let openDamping: Double = 0.87
    static let closeResponse: Double = 0.42
    static let closeDamping: Double = 0.88
    static let releaseCloseResponse: Double = 0.40
    static let releaseCloseDamping: Double = 0.87
    static let settlePosEps: Double = 0.0008
    static let settleVelEps: Double = 0.012

    init(position: Double, velocity: Double = 0.0, target: Double, response: Double, damping: Double) {
        self.position = position
        self.velocity = velocity
        self.target = target
        self.response = max(0.05, response)
        self.damping = max(0.20, damping)
    }

    mutating func step(dt rawDt: Double) {
        guard rawDt > 0.0 else { return }
        let dt = min(rawDt, 0.05)
        let x0 = self.position - self.target
        let v0 = self.velocity
        let w = (2.0 * Double.pi) / self.response
        let z = self.damping

        let x: Double
        let v: Double
        if abs(z - 1.0) < 1e-4 {
            let e = exp(-w * dt)
            let c1 = x0
            let c2 = v0 + w * x0
            x = e * (c1 + c2 * dt)
            v = e * (c2 - w * (c1 + c2 * dt))
        } else if z < 1.0 {
            let sq = sqrt(1.0 - z * z)
            let wd = w * sq
            let e = exp(-z * w * dt)
            let a = x0
            let b = (v0 + z * w * x0) / wd
            let cs = cos(wd * dt)
            let sn = sin(wd * dt)
            x = e * (a * cs + b * sn)
            v = e * ((-z * w * a + wd * b) * cs + (-z * w * b - wd * a) * sn)
        } else {
            let sq = sqrt(z * z - 1.0)
            let r1 = -w * (z - sq)
            let r2 = -w * (z + sq)
            let denom = r1 - r2
            let c1 = (v0 - r2 * x0) / denom
            let c2 = (r1 * x0 - v0) / denom
            let e1 = exp(r1 * dt)
            let e2 = exp(r2 * dt)
            x = c1 * e1 + c2 * e2
            v = c1 * r1 * e1 + c2 * r2 * e2
        }
        self.position = self.target + x
        self.velocity = v
    }

    var isSettled: Bool {
        return abs(self.position - self.target) <= GGSpring1D.settlePosEps && abs(self.velocity) <= GGSpring1D.settleVelEps
    }

    static func smoothstep(_ edge0: CGFloat, _ edge1: CGFloat, _ x: CGFloat) -> CGFloat {
        if edge1 <= edge0 { return x >= edge1 ? 1.0 : 0.0 }
        let u = max(0.0, min(1.0, (x - edge0) / (edge1 - edge0)))
        return u * u * (3.0 - 2.0 * u)
    }
}

// MARK: - 2. Three-Axis Dock Motion & Asymmetric Scroll Hysteresis (ported from Qiwi Spotify DockMotion.h + MinimizeStep.h)

private struct GGDockPose {
    var tabs: Double = 0.0
    var squeeze: Double = 0.0
    var drop: Double = 0.0
}

private enum GGDockMotion {
    static let fullDuration: Double = 0.46
    static let downTravel: CGFloat = 36.0
    static let upTravel: CGFloat = 24.0
    static let topZone: CGFloat = 24.0
    static let minRange: CGFloat = 120.0

    static func ramp(_ begin: Double, _ end: Double, _ t: Double) -> Double {
        let u = max(0.0, min(1.0, (t - begin) / (end - begin)))
        return u * u * (3.0 - 2.0 * u)
    }

    static func duration(from: GGDockPose, compact: Bool) -> Double {
        let goal: Double = compact ? 1.0 : 0.0
        let dist = max(abs(goal - from.tabs), max(abs(goal - from.squeeze), abs(goal - from.drop)))
        return GGDockMotion.fullDuration * sqrt(min(1.0, dist))
    }

    static func axis(x: Double, velocity: Double, goal: Double, time: Double, delay: Double, omega: Double, damping: Double) -> Double {
        var t = max(0.0, time)
        if abs(velocity) < 0.01 && abs(x - goal) > 0.999 {
            t = max(0.0, t - delay)
        }
        let decay = omega * damping
        let freq = omega * sqrt(1.0 - damping * damping)
        let delta = x - goal
        return goal + exp(-decay * t) * (delta * cos(freq * t) + (velocity + decay * delta) * sin(freq * t) / freq)
    }

    static func sample(from: GGDockPose, velocity: GGDockPose, compact: Bool, t: Double) -> GGDockPose {
        let goal: Double = compact ? 1.0 : 0.0
        if t <= 0.0 { return from }
        if t >= 1.0 { return GGDockPose(tabs: goal, squeeze: goal, drop: goal) }
        let time = t * GGDockMotion.fullDuration
        let rate = GGDockMotion.duration(from: from, compact: compact) / GGDockMotion.fullDuration
        let tail = 1.0 - GGDockMotion.ramp(0.78, 1.0, t)
        // High damping on `row` keeps the tab bar pill monotonic (no zero-crossing double-restore flicker).
        let row = axis(x: from.tabs, velocity: velocity.tabs * rate, goal: goal, time: time, delay: 0, omega: compact ? 20.9 : 23.0, damping: compact ? 0.94 : 0.985)
        let width = axis(x: from.squeeze, velocity: velocity.squeeze * rate, goal: goal, time: time, delay: compact ? 0 : 0.044, omega: compact ? 16.4 : 16.1, damping: 0.88)
        let height = axis(x: from.drop, velocity: velocity.drop * rate, goal: goal, time: time, delay: compact ? 0.058 : 0.009, omega: compact ? 16.3 : 21.5, damping: compact ? 0.88 : 0.84)
        return GGDockPose(
            tabs: max(0.0, min(1.0, goal + (row - goal) * tail)),
            squeeze: goal + (max(-0.014, min(1.014, width)) - goal) * tail,
            drop: goal + (max(-0.020, min(1.020, height)) - goal) * tail
        )
    }
}

private struct GGMinimizeTrack {
    var turn: CGFloat = 0.0
    var minimized: Bool = false

    mutating func step(offset rawOffset: CGFloat, top: CGFloat, bottom: CGFloat) -> Bool {
        if bottom - top < GGDockMotion.minRange {
            return self.minimized
        }
        let offset = min(max(rawOffset, top), bottom)
        if offset <= top + 10.0 {
            self.minimized = false
            self.turn = offset
        } else if self.minimized ? (offset > self.turn) : (offset < self.turn) {
            self.turn = offset
        } else {
            let needed = self.minimized ? GGDockMotion.upTravel : GGDockMotion.downTravel
            if abs(offset - self.turn) >= needed {
                if !self.minimized && offset < top + GGDockMotion.topZone {
                    return false
                }
                self.minimized = !self.minimized
                self.turn = offset
            }
        }
        return self.minimized
    }
}

// MARK: - 3. Floating Liquid Glass Dock Mini-Player Overlay

final class GGDockMiniPlayerOverlay: UIView, UIGestureRecognizerDelegate {
    private let activeTab = UIButton(type: .custom)
    private let settingsTab = UIButton(type: .custom)
    private var compactLeftIndex = 0
    private var isSearchHidden = false
    private var hasQueuedSkip = false
    private var skipReset: DispatchWorkItem?
    private var outgoingParts: [UIView] = []
    private var bar: TabBarControllerImpl? { self.rootController?.rootTabController as? TabBarControllerImpl }
    private var initialVelocity = GGDockPose()
    private var lastController: ObjectIdentifier?
    private var wasVisible = false
    private var previousBarFrame: CGRect?
    private var pendingHide: DispatchWorkItem?
    private lazy var scrollPan: UIPanGestureRecognizer = {
        let recognizer = UIPanGestureRecognizer(target: self, action: #selector(self.didPan(_:)))
        recognizer.cancelsTouchesInView = false
        recognizer.delaysTouchesEnded = false
        recognizer.delegate = self
        return recognizer
    }()

    private let context: AccountContext
    private weak var rootController: TelegramRootController?

    private let pillHost = UIView()
    private let pillClipView = UIView()
    private let glassContainer = GlassBackgroundContainerView(spacing: 6)
    private let glassView = GlassBackgroundView()

    private let artworkContainer = UIView()
    private let artworkPlaceholder = UIImageView()
    private let artworkNode = TransformImageNode()
    private let titleLabel = UILabel()
    private let artistLabel = UILabel()
    private let playButton = UIButton(type: .system)
    private let nextButton = UIButton(type: .system)
    private let closeButton = UIButton(type: .system)
    private let progressTrack = UIView()
    private let progressFill = UIView()

    private var settingDisposable: Disposable?
    private var dockSizeDisposable: Disposable?
    private var mediaStateDisposable: Disposable?
    private var themeDisposable: Disposable?
    private var playlistPreloadDisposable: Disposable?
    private var dockAnimLink: SharedDisplayLinkDriver.Link?
    private var pollTimer: DispatchSourceTimer?
    private var pollIntervalMs: Int = 0
    private var lifecycleObservers: [NSObjectProtocol] = []
    private var isAppActive = true
    private var lastGlassContainerSize: CGSize = .zero
    private var lastGlassPillSize: CGSize = .zero
    private var lastGlassCornerRadius: CGFloat = -1.0
    private var lastGlassIsDark: Bool?

    private var isEnabled = false
    private var isDark = true
    private var accentColor = UIColor.systemBlue
    private var primaryTextColor = UIColor.white
    private var secondaryTextColor = UIColor(white: 1.0, alpha: 0.65)

    private var currentState: (account: Account, state: SharedMediaPlayerItemPlaybackState, type: MediaManagerPlayerType)?
    private var currentTrackId: String?
    private var currentMediaId: String?
    private var currentStatus: MediaPlayerStatus?
    private var containerLayout: ContainerViewLayout?

    // Qiwi Dock Motion state
    private var isCompact = false
    private var currentPose = GGDockPose()
    private var animFromPose = GGDockPose()
    private var animVelocity = GGDockPose()
    private var animElapsed: Double = 0.0
    private var animDuration: Double = 0.0
    private var isAnimatingDock = false
    private var buttonProgress: CGFloat = 0.0
    private var buttonStartProgress: CGFloat = 0.0
    private var scrollTrack = GGMinimizeTrack()
    private var scrollDistance: CGFloat = 0
    private var lastPanTranslation: CGFloat = 0

    // Auto-hide dock bar on scroll down (active strictly when Dock Mini-Player is OFF)
    private var isAutoHideEnabled = UserDefaults.standard.bool(forKey: "gg.interface.autoHideTabBarOnScroll")
    private var isDockAutoHidden = false
    private var autoHideAccumDelta: CGFloat = 0.0
    private var autoHideLastPanY: CGFloat = 0.0
    private weak var autoHideScrollView: UIScrollView?
    private var isAutoHideActive: Bool {
        return self.isAutoHideEnabled && !self.isEnabled
    }

    init(context: AccountContext, rootController: TelegramRootController) {
        self.context = context
        self.rootController = rootController
        super.init(frame: .zero)

        self.isUserInteractionEnabled = true
        self.backgroundColor = .clear
        self.isHidden = true
        self.alpha = 0

        self.pillHost.clipsToBounds = false
        self.pillHost.layer.shadowColor = UIColor.black.cgColor
        self.pillHost.layer.shadowOpacity = 0.22
        self.pillHost.layer.shadowRadius = 14.0
        self.pillHost.layer.shadowOffset = CGSize(width: 0.0, height: 6.0)
        self.addSubview(self.pillHost)

        self.pillClipView.clipsToBounds = true
        self.pillClipView.layer.cornerCurve = .continuous
        self.pillHost.addSubview(self.pillClipView)

        self.glassContainer.isUserInteractionEnabled = false
        self.insertSubview(self.glassContainer, belowSubview: self.pillHost)
        self.glassContainer.contentView.addSubview(self.glassView)

        self.artworkContainer.layer.cornerRadius = 9.0
        self.artworkContainer.clipsToBounds = true
        self.pillClipView.addSubview(self.artworkContainer)

        self.artworkPlaceholder.contentMode = .center
        self.artworkContainer.addSubview(self.artworkPlaceholder)

        self.artworkNode.clipsToBounds = true
        self.artworkNode.cornerRadius = 9.0
        self.artworkContainer.addSubview(self.artworkNode.view)

        self.titleLabel.font = Font.semibold(14.0)
        self.titleLabel.numberOfLines = 1
        self.titleLabel.lineBreakMode = .byTruncatingTail
        self.pillClipView.addSubview(self.titleLabel)

        self.artistLabel.font = Font.regular(12.0)
        self.artistLabel.numberOfLines = 1
        self.artistLabel.lineBreakMode = .byTruncatingTail
        self.pillClipView.addSubview(self.artistLabel)

        self.playButton.addTarget(self, action: #selector(self.playPauseTapped), for: .touchUpInside)
        self.pillClipView.addSubview(self.playButton)

        self.nextButton.addTarget(self, action: #selector(self.nextTapped), for: .touchUpInside)
        self.pillClipView.addSubview(self.nextButton)

        self.closeButton.addTarget(self, action: #selector(self.closeTapped), for: .touchUpInside)
        self.pillClipView.addSubview(self.closeButton)

        self.progressTrack.clipsToBounds = true
        self.progressTrack.layer.cornerRadius = 1.0
        self.progressTrack.isUserInteractionEnabled = false
        self.pillClipView.addSubview(self.progressTrack)

        self.progressFill.layer.cornerRadius = 1.0
        self.progressTrack.addSubview(self.progressFill)

        let tap = UITapGestureRecognizer(target: self, action: #selector(self.pillTapped))
        tap.delegate = self
        self.pillHost.addGestureRecognizer(tap)
        self.activeTab.addTarget(self, action: #selector(self.activeTabTapped), for: .touchUpInside)
        self.settingsTab.addTarget(self, action: #selector(self.showSettings), for: .touchUpInside)
        for button in [self.activeTab, self.settingsTab] {
            self.addSubview(button)
        }
        self.nextButton.addTarget(self, action: #selector(self.nextDown), for: [.touchDown, .touchDragEnter])
        self.nextButton.addTarget(self, action: #selector(self.nextUp), for: [.touchCancel, .touchDragExit, .touchUpOutside, .touchUpInside])
        self.playButton.addTarget(self, action: #selector(self.playDown), for: [.touchDown, .touchDragEnter])
        self.playButton.addTarget(self, action: #selector(self.playUp), for: [.touchCancel, .touchDragExit, .touchUpOutside, .touchUpInside])

        self.bindSignals()
        self.registerLifecycleObservers()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        for observer in self.lifecycleObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        self.settingDisposable?.dispose()
        self.dockSizeDisposable?.dispose()
        self.mediaStateDisposable?.dispose()
        self.themeDisposable?.dispose()
        self.playlistPreloadDisposable?.dispose()
        self.dockAnimLink?.invalidate()
        self.pollTimer?.cancel()
    }

    private func registerLifecycleObservers() {
        self.isAppActive = UIApplication.shared.applicationState == .active
        let center = NotificationCenter.default
        let deactivateNames: [NSNotification.Name] = [
            UIApplication.willResignActiveNotification,
            UIApplication.didEnterBackgroundNotification
        ]
        for name in deactivateNames {
            self.lifecycleObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                self.isAppActive = false
                self.stopDockAnimLink()
                self.stopPollTimer()
            })
        }
        self.lifecycleObservers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.isAppActive = true
            if self.wasVisible {
                self.updateProgressBar()
                self.updatePollTimer()
                if self.isAnimatingDock {
                    self.startDockAnimLinkIfNeeded()
                }
            }
        })
        self.lifecycleObservers.append(center.addObserver(forName: Notification.Name("gg.interface.autoHideTabBarOnScrollChanged"), object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.isAutoHideEnabled = UserDefaults.standard.bool(forKey: "gg.interface.autoHideTabBarOnScroll")
            self.updateScrollPanAttachment()
            if !self.isAutoHideActive {
                self.setDockAutoHidden(false, animated: true)
            }
        })
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !self.isHidden, self.alpha > 0.05 else {
            return nil
        }
        for button in [self.activeTab, self.settingsTab] where button.alpha > 0.5 && button.frame.contains(point) {
            return button
        }
        guard self.pillHost.alpha > 0.05, self.pillHost.isUserInteractionEnabled else {
            return nil
        }
        let local = self.convert(point, to: self.pillHost)
        if self.pillHost.bounds.contains(local) {
            return self.pillHost.hitTest(local, with: event)
        }
        return nil
    }

    private func bindSignals() {
        self.themeDisposable = (self.context.sharedContext.presentationData
        |> deliverOnMainQueue).start(next: { [weak self] data in
            guard let self else { return }
            self.isDark = data.theme.overallDarkAppearance
            self.accentColor = data.theme.list.itemAccentColor
            self.primaryTextColor = data.theme.list.itemPrimaryTextColor
            self.secondaryTextColor = data.theme.list.itemSecondaryTextColor
            self.applyTheme()
            self.layoutPill()
        })

        self.settingDisposable = (GGDockSettings.dockMiniPlayer.signal
        |> distinctUntilChanged
        |> deliverOnMainQueue).start(next: { [weak self] enabled in
            guard let self else { return }
            let changed = self.isEnabled != enabled
            self.isEnabled = enabled
            if enabled {
                self.setDockAutoHidden(false, animated: true)
            }
            self.updateVisibility(animated: true)
            self.updateScrollPanAttachment()
            if changed {
                self.rootController?.chatListController?.requestLayout(transition: .animated(duration: 0.25, curve: .spring))
            }
        })

        self.bar?.setStandardDockSize(GGDockSettings.dockStandardSize.value)
        self.dockSizeDisposable = (GGDockSettings.dockStandardSize.signal
        |> distinctUntilChanged
        |> deliverOnMainQueue).start(next: { [weak self] enabled in
            guard let self else { return }
            self.bar?.setStandardDockSize(enabled)
            self.layoutPill()
        })

        self.mediaStateDisposable = (self.context.sharedContext.mediaManager.globalMediaPlayerState
        |> deliverOnMainQueue).start(next: { [weak self] value in
            guard let self else { return }
            self.pendingHide?.cancel()
            self.pendingHide = nil
            if let (account, item, type) = value, case .music = type {
                if case let .state(state) = item {
                    self.currentState = (account, state, type)
                    self.currentStatus = state.status
                    self.applyTrack(state: state)
                    self.updateVisibility(animated: true)
                    return
                }
            }
            guard self.currentState != nil else { return }
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.currentState = nil
                self.currentStatus = nil
                self.currentTrackId = nil
                self.currentMediaId = nil
                self.updateVisibility(animated: true)
            }
            self.pendingHide = work
            DispatchQueue.main.asyncAfter(deadline: .now() + (self.hasQueuedSkip ? 1.4 : 0.28), execute: work)
        })
    }

    private func applyTheme() {
        let fg: UIColor = self.isDark ? .white : self.primaryTextColor
        let sec: UIColor = self.isDark ? UIColor(white: 1.0, alpha: 0.65) : self.secondaryTextColor
        self.titleLabel.textColor = fg
        self.artistLabel.textColor = sec
        self.playButton.tintColor = fg
        self.nextButton.tintColor = fg
        self.closeButton.tintColor = sec
        self.artworkContainer.backgroundColor = self.isDark ? UIColor(white: 1.0, alpha: 0.1) : UIColor(white: 0.0, alpha: 0.07)
        self.progressTrack.backgroundColor = fg.withAlphaComponent(0.14)
        self.progressFill.backgroundColor = self.accentColor

        self.artworkPlaceholder.image = Self.icon("GlobalMusicPlayer/AlbumArtPlaceholder", side: 20)
        self.artworkPlaceholder.tintColor = sec
        self.nextButton.setImage(Self.nextIcon, for: .normal)
        self.closeButton.setImage(Self.closeIcon, for: .normal)
    }

    private static func icon(_ name: String, side: CGFloat) -> UIImage? {
        guard let image = UIImage(bundleImageName: name), image.size.width > 0, image.size.height > 0 else { return nil }
        let scale = side / max(image.size.width, image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        return UIGraphicsImageRenderer(size: size).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }.withRenderingMode(.alwaysTemplate)
    }

    private static func symbolIcon(_ name: String, pointSize: CGFloat, weight: UIImage.SymbolWeight) -> UIImage? {
        let config = UIImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        return UIImage(systemName: name, withConfiguration: config)?.withRenderingMode(.alwaysTemplate)
    }

    private static let playIcon = symbolIcon("play.fill", pointSize: 15.0, weight: .semibold) ?? icon("GlobalMusicPlayer/Play", side: 16)
    private static let pauseIcon = symbolIcon("pause.fill", pointSize: 15.0, weight: .semibold) ?? icon("GlobalMusicPlayer/Pause", side: 16)
    private static let nextIcon = symbolIcon("forward.fill", pointSize: 14.5, weight: .semibold) ?? icon("GlobalMusicPlayer/Next", side: 16)
    private static let closeIcon = symbolIcon("xmark", pointSize: 12.5, weight: .medium) ?? icon("Navigation/Close", side: 13)

    private func animateTrackChange() {
        self.outgoingParts.forEach { $0.removeFromSuperview() }
        self.outgoingParts.removeAll()
        guard self.wasVisible, self.window != nil, self.pillHost.alpha > 0.9 else { return }
        let distance: CGFloat = UIAccessibility.isReduceMotionEnabled ? 0 : 16
        for part in [self.artworkContainer, self.titleLabel, self.artistLabel] {
            part.layer.removeAnimation(forKey: "gg.track.slide")
            part.layer.removeAnimation(forKey: "gg.track.fade")
            if let old = part.snapshotView(afterScreenUpdates: false) {
                old.isUserInteractionEnabled = false
                old.frame = part.frame
                self.pillClipView.insertSubview(old, belowSubview: part)
                self.outgoingParts.append(old)
                UIView.animate(withDuration: 0.17, delay: 0, options: [.curveEaseOut, .allowUserInteraction], animations: {
                    old.alpha = 0
                    old.transform = CGAffineTransform(translationX: -distance, y: 0)
                }, completion: { [weak self, weak old] _ in
                    old?.removeFromSuperview()
                    self?.outgoingParts.removeAll(where: { $0 === old })
                })
            }
            let slide = CASpringAnimation(keyPath: "position.x")
            slide.isAdditive = true
            slide.fromValue = distance
            slide.toValue = 0
            slide.mass = 1
            slide.stiffness = 320
            slide.damping = 31
            slide.duration = 0.42
            part.layer.add(slide, forKey: "gg.track.slide")
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = 0.21
            part.layer.add(fade, forKey: "gg.track.fade")
        }
    }

    private func applyTrack(state: SharedMediaPlayerItemPlaybackState) {
        let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
        var title = presentationData.strings.MediaPlayer_UnknownTrack
        var artist = presentationData.strings.MediaPlayer_UnknownArtist
        var albumArt: SharedMediaPlaybackAlbumArt?
        if let displayData = state.item.displayData, case let .music(t, p, art, _, _) = displayData {
            if let t, !t.isEmpty { title = t }
            if let p, !p.isEmpty { artist = p }
            albumArt = art
        }
        let mediaId = String(describing: state.item.id)
        if self.currentMediaId != mediaId {
            if self.currentMediaId != nil { self.animateTrackChange() }
            self.currentMediaId = mediaId
            self.hasQueuedSkip = false
            self.skipReset?.cancel()
            self.skipReset = nil
        }
        self.titleLabel.text = title
        self.artistLabel.text = artist

        let isPlaying: Bool
        switch state.status.status {
        case .playing:
            isPlaying = true
        case let .buffering(_, whilePlaying, _, _):
            isPlaying = whilePlaying
        case .paused:
            isPlaying = false
        }
        self.playButton.setImage(isPlaying ? Self.pauseIcon : Self.playIcon, for: .normal)

        let trackKey = "\(String(describing: state.item.id))|\(String(describing: albumArt?.fullSizeResource.file))"
        if trackKey != self.currentTrackId {
            self.currentTrackId = trackKey
            self.artworkNode.setSignal(playerAlbumArt(
                engine: self.context.engine,
                fileReference: albumArt?.fullSizeResource.file,
                albumArt: albumArt,
                thumbnail: true,
                emptyColor: .clear,
                drawPlaceholderWhenEmpty: false
            ))
        }
        self.updateProgressBar()
        if self.wasVisible {
            self.updatePollTimer()
        }
    }

    func updateContainerLayout(_ layout: ContainerViewLayout) {
        self.containerLayout = layout
        if layout.metrics.widthClass == .regular || layout.size.width >= 600 {
            self.expandTabs()
            self.setDockAutoHidden(false, animated: false)
        }
        self.frame = CGRect(origin: .zero, size: layout.size)
        self.updateVisibility(animated: false)
        self.updateScrollPanAttachment()
        self.layoutPill()
    }

    private func updateScrollPanAttachment() {
        let needsPan = self.wasVisible || self.isAutoHideActive
        if needsPan {
            if let superview = self.superview, self.scrollPan.view !== superview {
                self.scrollPan.view?.removeGestureRecognizer(self.scrollPan)
                superview.addGestureRecognizer(self.scrollPan)
            }
        } else if self.scrollPan.view != nil {
            self.scrollPan.view?.removeGestureRecognizer(self.scrollPan)
        }
    }

    private func setDockAutoHidden(_ hidden: Bool, animated: Bool) {
        let target = hidden && self.isAutoHideActive
        if self.isDockAutoHidden != target {
            self.isDockAutoHidden = target
            self.autoHideAccumDelta = 0.0
            self.bar?.setScrollAutoHidden(target, animated: animated)
        }
    }

    func updateVisibility(animated: Bool) {
        let shouldShow = self.isEnabled && self.currentState != nil && self.containerLayout != nil

        guard shouldShow != self.wasVisible else { return }
        self.wasVisible = shouldShow
        self.bar?.setMusicDockEnabled(shouldShow)
        if shouldShow {
            self.setDockAutoHidden(false, animated: false)
            self.isHidden = false
            self.setPlaylistProgress(0)
            self.updateScrollPanAttachment()
            self.layoutPill()
            self.updatePollTimer()
        } else {
            self.updateScrollPanAttachment()
            self.stopDockAnimLink()
            self.stopPollTimer()
            self.isAnimatingDock = false
            self.isCompact = false
            self.buttonProgress = 0.0
            self.buttonStartProgress = 0.0
            self.currentPose = GGDockPose()
            self.animVelocity = GGDockPose()
            self.scrollTrack = GGMinimizeTrack()
            self.scrollDistance = 0
        }
        UIView.animate(withDuration: animated ? 0.22 : 0, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState], animations: {
            self.alpha = shouldShow ? 1 : 0
        }, completion: { [weak self] _ in
            guard let self else { return }
            self.isHidden = !self.wasVisible
        })
    }

    private var isActivelyPlaying: Bool {
        guard let status = self.currentStatus else { return false }
        switch status.status {
        case .playing:
            return true
        case let .buffering(_, whilePlaying, _, _):
            return whilePlaying
        case .paused:
            return false
        }
    }

    private func startDockAnimLinkIfNeeded() {
        guard self.dockAnimLink == nil, self.isAppActive, self.wasVisible else { return }
        self.dockAnimLink = SharedDisplayLinkDriver.shared.add(framesPerSecond: .max, { [weak self] dt in
            self?.tickDockAnim(Double(dt))
        })
    }

    private func stopDockAnimLink() {
        self.dockAnimLink?.invalidate()
        self.dockAnimLink = nil
    }

    private func stopPollTimer() {
        self.pollTimer?.cancel()
        self.pollTimer = nil
        self.pollIntervalMs = 0
    }

    /// Low-power progress & UI sync timer (4 Hz while playing, 1.5 Hz while paused, 0 Hz in background)
    /// so ProMotion can drop to 10-24 Hz instead of being locked at 120 Hz while idle.
    private func updatePollTimer() {
        guard self.wasVisible, self.isAppActive else {
            self.stopPollTimer()
            return
        }
        let desiredMs = self.isActivelyPlaying ? 250 : 650
        if self.pollTimer != nil && self.pollIntervalMs == desiredMs {
            return
        }
        self.stopPollTimer()
        self.pollIntervalMs = desiredMs
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + .milliseconds(desiredMs), repeating: .milliseconds(desiredMs), leeway: .milliseconds(80))
        timer.setEventHandler { [weak self] in
            self?.pollSync()
        }
        timer.resume()
        self.pollTimer = timer
    }

    private func pollSync() {
        guard self.wasVisible, self.isAppActive, self.window != nil else { return }
        let chats = self.rootController?.chatListController
        let isSearching = self.bar?.currentController === chats && chats?.isSearchActive == true
        if self.isSearchHidden != isSearching {
            self.isSearchHidden = isSearching
            UIView.animate(withDuration: 0.22, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState], animations: {
                self.alpha = isSearching ? 0 : 1
            })
        }
        let controller = (self.bar?.currentController).map { ObjectIdentifier($0) }
        if controller != self.lastController {
            self.lastController = controller
            self.scrollTrack = GGMinimizeTrack()
            self.scrollDistance = 0
            self.setCompact(false)
            self.layoutPill()
        } else if self.previousBarFrame != self.bar?.dockBarFrame {
            self.layoutPill()
        }
        if self.isActivelyPlaying {
            self.updateProgressBar()
        }
    }

    private func tickDockAnim(_ dt: Double) {
        guard self.window != nil, self.isAnimatingDock else {
            self.stopDockAnimLink()
            return
        }
        let hz = self.window?.screen.maximumFramesPerSecond ?? 60
        let refresh = 1.0 / Double(max(60, min(hz, 120)))
        self.animElapsed += dt >= 0.25 ? dt : min(dt, 1.35 * refresh)
        let t = self.animDuration > 0.001 ? min(1.0, self.animElapsed / self.animDuration) : 1.0
        let nextPose = GGDockMotion.sample(from: self.animFromPose, velocity: self.initialVelocity, compact: self.isCompact, t: t)
        let invDt = max(1.0, 1.0 / max(0.004, dt))
        self.animVelocity = GGDockPose(
            tabs: (nextPose.tabs - self.currentPose.tabs) * invDt,
            squeeze: (nextPose.squeeze - self.currentPose.squeeze) * invDt,
            drop: (nextPose.drop - self.currentPose.drop) * invDt
        )
        self.currentPose = nextPose
        let smoothT = CGFloat(GGDockMotion.ramp(0.0, 1.0, t))
        let goalBtn: CGFloat = self.isCompact ? 1.0 : 0.0
        self.buttonProgress = self.buttonStartProgress + (goalBtn - self.buttonStartProgress) * smoothT
        if t >= 1.0 {
            self.isAnimatingDock = false
            self.animVelocity = GGDockPose()
            self.buttonProgress = goalBtn
            self.stopDockAnimLink()
        }
        self.layoutPill()
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        return gestureRecognizer === self.scrollPan
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gestureRecognizer === self.scrollPan {
            guard let view = touch.view, let page = self.bar?.currentController?.view else { return false }
            guard view.isDescendant(of: page) && !UIAccessibility.isVoiceOverRunning else { return false }
            if !self.wasVisible && self.isAutoHideActive {
                var sv: UIScrollView?
                var cursor: UIView? = view
                while let v = cursor, v !== page {
                    if let candidate = v as? UIScrollView, candidate.isScrollEnabled {
                        sv = candidate
                        break
                    }
                    cursor = v.superview
                }
                self.autoHideScrollView = sv
            }
            return true
        }
        var node = touch.view
        while let view = node, view !== self.pillHost {
            if view is UIControl { return false }
            node = view.superview
        }
        return true
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === self.scrollPan {
            let v = self.scrollPan.velocity(in: self.superview)
            let active = self.wasVisible || self.isAutoHideActive
            return active && abs(v.y) > abs(v.x) && self.bounds.width < 600 && self.containerLayout?.metrics.widthClass != .regular
        }
        return true
    }

    @objc private func didPan(_ pan: UIPanGestureRecognizer) {
        if !self.wasVisible && self.isAutoHideActive {
            self.handleAutoHidePan(pan)
            return
        }
        guard pan.state == .began || pan.state == .changed else { return }
        if pan.state == .began { self.lastPanTranslation = 0 }
        let y = pan.translation(in: self.superview).y
        self.scrollDistance = max(0, self.scrollDistance + self.lastPanTranslation - y)
        self.lastPanTranslation = y
        if self.isCompact && pan.velocity(in: self.superview).y > 420 {
            self.expandTabs()
            return
        }
        let compact = self.scrollTrack.step(offset: self.scrollDistance, top: 0, bottom: .greatestFiniteMagnitude)
        self.setCompact(compact)
    }

    private func handleAutoHidePan(_ pan: UIPanGestureRecognizer) {
        self.isDockAutoHidden = self.bar?.isScrollAutoHidden ?? false
        let chats = self.rootController?.chatListController
        if self.bar?.currentController === chats && chats?.isSearchActive == true {
            self.setDockAutoHidden(false, animated: true)
            return
        }
        let controllerId = (self.bar?.currentController).map { ObjectIdentifier($0) }
        if controllerId != self.lastController {
            self.lastController = controllerId
            self.autoHideAccumDelta = 0.0
            self.setDockAutoHidden(false, animated: true)
        }

        switch pan.state {
        case .began:
            self.autoHideLastPanY = pan.translation(in: self.superview).y
            self.autoHideAccumDelta = 0.0
        case .changed:
            let y = pan.translation(in: self.superview).y
            // Positive `dy` = finger moving up = scrolling DOWN through content.
            let dy = self.autoHideLastPanY - y
            self.autoHideLastPanY = y
            let velocityY = pan.velocity(in: self.superview).y

            if let sv = self.autoHideScrollView, !(sv is ListViewScroller) {
                let topInset = sv.adjustedContentInset.top
                let bottomInset = sv.adjustedContentInset.bottom
                let scrollableRange = sv.contentSize.height + topInset + bottomInset - sv.bounds.height
                if scrollableRange < 90.0 {
                    self.setDockAutoHidden(false, animated: true)
                    return
                }
                let offsetY = sv.contentOffset.y
                let minOffset = -topInset
                let maxOffset = max(minOffset, sv.contentSize.height + bottomInset - sv.bounds.height)
                // Always keep dock visible at the very top of the list.
                if offsetY <= minOffset + 24.0 {
                    self.setDockAutoHidden(false, animated: true)
                    return
                }
                // Ignore rubber-band bounce past the bottom so dock doesn't flicker on over-scroll.
                if offsetY >= maxOffset - 6.0 && dy < 0.0 {
                    return
                }
            }

            // Fast upward flick reveals dock immediately for snappy responsiveness.
            if self.isDockAutoHidden && velocityY > 340.0 {
                self.setDockAutoHidden(false, animated: true)
                return
            }

            if (dy > 0.0 && self.autoHideAccumDelta < 0.0) || (dy < 0.0 && self.autoHideAccumDelta > 0.0) {
                self.autoHideAccumDelta = dy
            } else {
                self.autoHideAccumDelta += dy
            }

            if !self.isDockAutoHidden && self.autoHideAccumDelta >= 40.0 {
                self.setDockAutoHidden(true, animated: true)
            } else if self.isDockAutoHidden && self.autoHideAccumDelta <= -18.0 {
                self.setDockAutoHidden(false, animated: true)
            }
        case .ended, .cancelled, .failed:
            let velocityY = pan.velocity(in: self.superview).y
            if self.isDockAutoHidden && velocityY > 280.0 {
                self.setDockAutoHidden(false, animated: true)
            }
            self.autoHideAccumDelta = 0.0
            self.autoHideScrollView = nil
        default:
            break
        }
    }

    @objc private func expandTabs() {
        self.scrollDistance = 0
        self.scrollTrack = GGMinimizeTrack()
        self.setCompact(false)
    }

    @objc private func activeTabTapped() {
        self.expandTabs()
        if let bar = self.bar, bar.controllers.indices.contains(self.compactLeftIndex), bar.selectedIndex != self.compactLeftIndex {
            bar.selectedIndex = self.compactLeftIndex
        }
    }

    @objc private func showSettings() {
        guard let bar = self.bar else { return }
        let index = self.settingsIndex(in: bar)
        self.expandTabs()
        if bar.controllers.indices.contains(index) { bar.selectedIndex = index }
    }

    private func settingsIndex(in bar: TabBarControllerImpl) -> Int {
        let settings = self.rootController?.accountSettingsController
        return bar.controllers.firstIndex(where: { $0 === settings }) ?? (bar.controllers.count - 1)
    }

    private func setCompact(_ compact: Bool) {
        guard compact != self.isCompact else { return }
        self.isCompact = compact
        self.animFromPose = self.currentPose
        self.initialVelocity = self.animVelocity
        self.buttonStartProgress = self.buttonProgress
        self.animElapsed = 0.0
        self.animDuration = max(0.001, GGDockMotion.duration(from: self.currentPose, compact: compact))
        self.isAnimatingDock = true
        self.startDockAnimLinkIfNeeded()
    }

    private func layoutPill() {
        guard let layout = self.containerLayout else { return }
        if let superview = self.superview, superview.subviews.last !== self {
            superview.bringSubviewToFront(self)
        }
        let safeBottom = max(layout.intrinsicInsets.bottom, layout.safeInsets.bottom)
        let nativeFrame = self.bar?.dockBarFrame
        self.previousBarFrame = nativeFrame
        let fallback = CGRect(x: 14, y: layout.size.height - max(12, safeBottom) - 56, width: layout.size.width - 28, height: 56)
        let row: CGRect
        if let frame = nativeFrame, frame.width >= 280, frame.height < 116, frame.minY < layout.size.height {
            row = frame
        } else {
            row = fallback
        }
        let tabs = CGFloat(max(0, min(1, self.currentPose.tabs)))
        let squeeze = CGFloat(self.currentPose.squeeze)
        let drop = CGFloat(self.currentPose.drop)
        let inset = max(0, min(8, (row.width - 294) / 3.5))
        let gap = 8 + 0.75 * inset
        let circleInset = inset + 48 + gap
        let targetWidth = max(142, row.width - 2 * circleInset)
        let fullWidth = min(520, layout.size.width - 28)
        let pillWidth = fullWidth + (targetWidth - fullWidth) * squeeze
        let pillHeight: CGFloat = 48
        let top = row.minY - 8 - pillHeight
        let pillFrame = CGRect(x: row.midX - pillWidth * 0.5,
                               y: top + (row.midY - pillHeight * 0.5 - top) * drop,
                               width: pillWidth, height: pillHeight)
        self.pillHost.frame = pillFrame
        let glassFrame = CGRect(x: 0, y: top - 8, width: layout.size.width, height: row.maxY - top + 16)
        self.glassContainer.frame = glassFrame
        if self.lastGlassContainerSize != glassFrame.size || self.lastGlassIsDark != self.isDark {
            self.lastGlassContainerSize = glassFrame.size
            self.glassContainer.update(size: glassFrame.size, isDark: self.isDark, transition: .immediate)
        }
        if let bar = self.bar, self.wasVisible, bar.controllers.count >= 2 {
            let right = self.settingsIndex(in: bar)
            let chats = self.rootController?.chatListController
            let preferred = bar.controllers.firstIndex(where: { $0 === chats })
            let fallbackIndex = right == 0 ? 1 : 0
            let other = preferred.flatMap { $0 != right ? $0 : nil } ?? fallbackIndex
            let selected = bar.selectedIndex
            let left = selected == right || !bar.controllers.indices.contains(selected) ? other : selected
            self.compactLeftIndex = left
            bar.setMusicDock(progress: tabs, left: left, right: right)
            self.activeTab.frame = CGRect(x: row.minX + inset, y: row.midY - 24, width: 48, height: 48)
            self.settingsTab.frame = CGRect(x: row.maxX - inset - 48, y: row.midY - 24, width: 48, height: 48)
            self.activeTab.accessibilityLabel = bar.controllers[left].tabBarItem.title
            self.settingsTab.accessibilityLabel = bar.controllers[right].tabBarItem.title
            for button in [self.activeTab, self.settingsTab] {
                button.alpha = tabs > 0.65 ? 1 : 0
                button.isAccessibilityElement = tabs > 0.65
            }
        }

        let innerBounds = CGRect(origin: .zero, size: pillFrame.size)
        let cornerRadius = pillHeight * 0.5
        self.pillClipView.frame = innerBounds
        self.pillClipView.layer.cornerRadius = cornerRadius
        self.glassView.frame = pillFrame.offsetBy(dx: -glassFrame.minX, dy: -glassFrame.minY)
        if self.lastGlassPillSize != innerBounds.size || self.lastGlassCornerRadius != cornerRadius || self.lastGlassIsDark != self.isDark {
            self.lastGlassPillSize = innerBounds.size
            self.lastGlassCornerRadius = cornerRadius
            self.lastGlassIsDark = self.isDark
            self.glassView.update(size: innerBounds.size, cornerRadius: cornerRadius, isDark: self.isDark, tintColor: .init(kind: .panel), isInteractive: true, transition: .immediate)
        }

        let artSide = max(30.0, pillHeight - 16.0)
        let artFrame = CGRect(x: 9.0, y: floor((pillHeight - artSide) * 0.5), width: artSide, height: artSide)
        self.artworkContainer.frame = artFrame
        self.artworkPlaceholder.frame = CGRect(origin: .zero, size: artFrame.size)
        let resizeArt = self.artworkNode.frame.size != artFrame.size
        self.artworkNode.frame = CGRect(origin: .zero, size: artFrame.size)
        if resizeArt {
        let applyArt = self.artworkNode.asyncLayout()(TransformImageArguments(
            corners: ImageCorners(radius: 9.0),
            imageSize: artFrame.size,
            boundingSize: artFrame.size,
            intrinsicInsets: .zero
        ))
        applyArt()
        }

        // Phase-locked to `squeeze` so Play/Pause never shifts back-and-forth as the pill narrows.
        let collapseT = max(0.0, min(1.0, squeeze))
        let playW: CGFloat = 32.0
        let nextW: CGFloat = 34.0
        let closeW: CGFloat = 28.0
        let btnH: CGFloat = 38.0
        let btnY = floor((pillHeight - btnH) * 0.5)
        let rightPad: CGFloat = 8.0

        let secondaryAlpha = 1.0 - GGSpring1D.smoothstep(0.0, 0.35, collapseT)
        let expandedPlayX = pillWidth - rightPad - closeW - nextW - playW
        let compactPlayX = pillWidth - rightPad - playW
        let playX = expandedPlayX + (compactPlayX - expandedPlayX) * collapseT

        self.playButton.frame = CGRect(x: playX, y: btnY, width: playW, height: btnH)
        self.nextButton.frame = CGRect(x: pillWidth - rightPad - closeW - nextW, y: btnY, width: nextW, height: btnH)
        self.closeButton.frame = CGRect(x: pillWidth - rightPad - closeW, y: btnY, width: closeW, height: btnH)
        self.nextButton.alpha = secondaryAlpha
        self.closeButton.alpha = secondaryAlpha
        self.nextButton.isUserInteractionEnabled = secondaryAlpha > 0.5
        self.closeButton.isUserInteractionEnabled = secondaryAlpha > 0.5

        let textX = artFrame.maxX + 10.0
        let textWidth = max(20.0, playX - 4.0 - textX)
        let titleH = ceil(self.titleLabel.font.lineHeight)
        let artistH = ceil(self.artistLabel.font.lineHeight)
        let textY = floor((pillHeight - (titleH + artistH)) * 0.5)
        self.titleLabel.frame = CGRect(x: textX, y: textY, width: textWidth, height: titleH)
        self.artistLabel.frame = CGRect(x: textX, y: textY + titleH, width: textWidth, height: artistH)

        let trackInset: CGFloat = 22.0
        self.progressTrack.frame = CGRect(x: trackInset, y: pillHeight - 3.5, width: max(10.0, pillWidth - trackInset * 2.0), height: 2.0)
        self.updateProgressBar()
    }

    private func updateProgressBar() {
        guard let status = self.currentStatus, status.duration > 0.0 else {
            self.progressFill.frame = .zero
            return
        }
        var timestamp = status.timestamp
        if case .playing = status.status, status.generationTimestamp > 0.0 {
            timestamp += (CACurrentMediaTime() - status.generationTimestamp) * status.baseRate
        }
        let fraction = max(0.0, min(1.0, timestamp / status.duration))
        let targetWidth = self.progressTrack.bounds.width * CGFloat(fraction)
        let targetHeight = self.progressTrack.bounds.height
        if abs(targetWidth - self.progressFill.frame.width) >= 0.5 || self.progressFill.frame.height != targetHeight {
            self.progressFill.frame = CGRect(x: 0.0, y: 0.0, width: targetWidth, height: targetHeight)
        }
    }

    // MARK: - Actions

    @objc private func playDown() {
        UIView.animate(withDuration: 0.09, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState], animations: {
            self.playButton.imageView?.transform = CGAffineTransform(scaleX: 0.78, y: 0.78)
        })
    }

    @objc private func playUp() {
        UIView.animate(withDuration: 0.32, delay: 0, usingSpringWithDamping: 0.66, initialSpringVelocity: 0.5, options: [.allowUserInteraction, .beginFromCurrentState], animations: {
            self.playButton.imageView?.transform = .identity
        })
    }

    @objc private func playPauseTapped() {
        self.context.sharedContext.mediaManager.playlistControl(.playback(.togglePlayPause), type: .music)
    }

    @objc private func nextDown() {
        UIView.animate(withDuration: 0.08, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState], animations: {
            self.nextButton.imageView?.transform = CGAffineTransform(scaleX: 0.78, y: 0.78)
        })
    }

    @objc private func nextUp() {
        UIView.animate(withDuration: 0.32, delay: 0, usingSpringWithDamping: 0.68, initialSpringVelocity: 0.5, options: [.allowUserInteraction, .beginFromCurrentState], animations: {
            self.nextButton.imageView?.transform = .identity
        })
    }

    @objc private func nextTapped() {
        self.hasQueuedSkip = true
        self.skipReset?.cancel()
        let reset = DispatchWorkItem { [weak self] in self?.hasQueuedSkip = false }
        self.skipReset = reset
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: reset)
        // Same control as OverlayAudioPlayerControlsNode.forwardPressed(), including saved music.
        self.context.sharedContext.mediaManager.playlistControl(.next, type: .music)
    }

    @objc private func closeTapped() {
        self.context.sharedContext.mediaManager.setPlaylist(nil, type: .music, control: .playback(.pause))
    }

    func transitionFrame(in view: UIView) -> CGRect {
        return self.pillHost.convert(self.pillHost.bounds, to: view)
    }

    /// Captures a crisp, transparent-background retina snapshot of the mini-player foreground content
    /// (artwork, title, artist, controls, progress bar) without the glass backdrop, so the morphing
    /// frosted card can carry it seamlessly on open and fold back into the pill invisibly on close.
    func captureMiniBarSnapshot() -> UIImage? {
        let size = self.pillHost.bounds.size
        guard size.width > 10.0, size.height > 10.0 else {
            return nil
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let savedAlpha = self.pillHost.alpha
        let savedShadowOpacity = self.pillHost.layer.shadowOpacity
        self.pillHost.alpha = 1.0
        self.pillHost.layer.shadowOpacity = 0.0
        let format = UIGraphicsImageRendererFormat()
        format.scale = self.window?.screen.scale ?? UIScreen.main.scale
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            self.pillHost.layer.render(in: ctx.cgContext)
        }
        self.pillHost.alpha = savedAlpha
        self.pillHost.layer.shadowOpacity = savedShadowOpacity
        CATransaction.commit()
        return image
    }

    func setPlaylistProgress(_ progress: CGFloat) {
        let hideBar = progress > 0.0001
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.pillHost.alpha = hideBar ? 0.0 : 1.0
        self.glassView.alpha = hideBar ? 0.0 : 1.0
        self.pillHost.isUserInteractionEnabled = !hideBar
        CATransaction.commit()
    }

    @objc private func pillTapped() {
        guard let current = self.currentState, let nav = self.rootController else {
            return
        }
        let appleMusicOn = GGPlaylistSettings.isAppleMusicPlaylistEnabled
        let useMorphAnimation = !appleMusicOn && GGDockSettings.playlistAnimation.value != "telegram"

        let controllerContext: AccountContext
        if current.account.id == self.context.account.id {
            controllerContext = self.context
        } else {
            controllerContext = self.context.sharedContext.makeTempAccountContext(account: current.account)
        }

        if appleMusicOn,
           let itemId = current.state.item.id as? PeerMessagesMediaPlaylistItemId,
           let playlistLocation = current.state.playlistLocation as? PeerMessagesPlaylistLocation {
            self.window?.endEditing(true)
            let playlistVC: GGAppleMusicPlaylistController?
            switch playlistLocation {
            case let .savedMusic(savedMusicContext, _, _):
                playlistVC = GGAppleMusicPlaylistController(
                    context: controllerContext,
                    source: .savedMusic(peerId: savedMusicContext.peerId, context: savedMusicContext),
                    initialOrder: current.state.order,
                    parentNavigationController: nav
                )
            case let .messages(chatLocation, _, _):
                playlistVC = GGAppleMusicPlaylistController(
                    context: controllerContext,
                    source: .chat(chatLocation: chatLocation, peerId: itemId.messageId.peerId),
                    initialOrder: current.state.order,
                    parentNavigationController: nav
                )
            default:
                playlistVC = nil
            }
            if let playlistVC {
                playlistVC.dockSource = self
                self.context.sharedContext.mainWindow?.present(playlistVC, on: .root)
                return
            }
        }

        if let instantLoc = current.state.playlistLocation as? InstantPagePlaylistLocation, let messageId = instantLoc.messageId {
            var anchorId = messageId
            if let indexProviding = current.state.item.id as? InstantPagePlaylistItemIndexProviding {
                anchorId = EngineMessage.Id(peerId: messageId.peerId, namespace: Namespaces.Message.Local, id: Int32(clamping: indexProviding.instantPageMediaIndex))
            }
            let playerController = OverlayAudioPlayerControllerImpl(
                context: controllerContext,
                chatLocation: .peer(id: messageId.peerId),
                type: .music,
                initialMessageId: anchorId,
                initialOrder: current.state.order,
                playlistLocation: instantLoc,
                parentNavigationController: nav
            )
            self.window?.endEditing(true)
            if useMorphAnimation {
                playerController.dockSource = self
            }
            self.context.sharedContext.mainWindow?.present(playerController, on: .root)
            return
        }

        if let itemId = current.state.item.id as? PeerMessagesMediaPlaylistItemId,
           let playlistLocation = current.state.playlistLocation as? PeerMessagesPlaylistLocation {
            switch playlistLocation {
            case let .messages(chatLocation, _, _):
                let signal = self.context.sharedContext.messageFromPreloadedChatHistoryViewForLocation(
                    id: itemId.messageId,
                    location: ChatHistoryLocationInput(
                        content: .InitialSearch(subject: MessageHistoryInitialSearchSubject(location: .id(itemId.messageId)), count: 60, highlight: true, setupReply: false),
                        id: 0
                    ),
                    context: controllerContext,
                    chatLocation: chatLocation,
                    subject: nil,
                    chatLocationContextHolder: Atomic<ChatLocationContextHolder?>(value: nil),
                    tag: .tag(EngineMessage.Tags.music)
                )
                self.playlistPreloadDisposable?.dispose()
                self.playlistPreloadDisposable = (signal
                |> filter { $0.0 != nil }
                |> take(1)
                |> deliverOnMainQueue).start(next: { [weak self, weak nav] _ in
                    guard let self, let nav else {
                        return
                    }
                    let playerController = OverlayAudioPlayerControllerImpl(
                        context: controllerContext,
                        chatLocation: chatLocation,
                        type: .music,
                        initialMessageId: itemId.messageId,
                        initialOrder: current.state.order,
                        playlistLocation: nil,
                        parentNavigationController: nav
                    )
                    self.window?.endEditing(true)
                    if useMorphAnimation {
                        playerController.dockSource = self
                    }
                    self.context.sharedContext.mainWindow?.present(playerController, on: .root)
                })
            default:
                let playerController = OverlayAudioPlayerControllerImpl(
                    context: controllerContext,
                    chatLocation: .peer(id: itemId.messageId.peerId),
                    type: .music,
                    initialMessageId: itemId.messageId,
                    initialOrder: current.state.order,
                    playlistLocation: playlistLocation,
                    parentNavigationController: nav
                )
                self.window?.endEditing(true)
                if useMorphAnimation {
                    playerController.dockSource = self
                }
                self.context.sharedContext.mainWindow?.present(playerController, on: .root)
            }
        }
    }
}
