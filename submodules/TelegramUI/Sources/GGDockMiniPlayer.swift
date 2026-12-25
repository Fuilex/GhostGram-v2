import Foundation
import UIKit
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
import GGAppearanceSettings

// MARK: - 1. Exact Closed-Form 1D Damped Harmonic Spring Engine (ported from Qiwi Spotify PlayerMorph.x)

struct GGSpring1D {
    var position: Double
    var velocity: Double
    var target: Double
    var response: Double
    var damping: Double

    static let openResponse: Double = 0.398
    static let openDamping: Double = 0.94
    static let closeResponse: Double = 0.392
    static let closeDamping: Double = 0.925
    static let settlePosEps: Double = 0.0015
    static let settleVelEps: Double = 0.015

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
        if delay > 0.0 && goal == 0.0 && abs(velocity) < 0.01 {
            t -= delay * (1.0 - exp(-t / delay))
        } else if abs(velocity) < 0.01 {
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
        var rowTime = time
        if !compact && abs(velocity.tabs) < 0.01 {
            rowTime = time * (1.0 - 0.32 * exp(-time / 0.23))
        }
        let row = GGDockMotion.axis(x: from.tabs, velocity: velocity.tabs * rate, goal: goal, time: rowTime, delay: 0.0, omega: compact ? 20.5 : 14.6, damping: compact ? 0.82 : 0.87)
        let width = GGDockMotion.axis(x: from.squeeze, velocity: velocity.squeeze * rate, goal: goal, time: time, delay: compact ? 0.0 : 0.070, omega: compact ? 18.0 : 17.4, damping: 0.86)
        let height = GGDockMotion.axis(x: from.drop, velocity: velocity.drop * rate, goal: goal, time: time, delay: compact ? 0.064 : 0.0, omega: compact ? 17.5 : 20.6, damping: 0.86)
        return GGDockPose(
            tabs: goal + (max(-0.027, min(1.027, row)) - goal) * tail,
            squeeze: goal + (max(-0.02, min(1.02, width)) - goal) * tail,
            drop: goal + (max(-0.02, min(1.02, height)) - goal) * tail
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

final class GGDockMiniPlayerOverlay: UIView {
    private let context: AccountContext
    private weak var rootController: TelegramRootController?

    private let pillHost = UIView()
    private let glassContainer = GlassBackgroundContainerView()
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
    private var mediaStateDisposable: Disposable?
    private var themeDisposable: Disposable?
    private var displayLink: SharedDisplayLinkDriver.Link?

    private var isEnabled = false
    private var isDark = true
    private var accentColor = UIColor.systemBlue
    private var primaryTextColor = UIColor.white
    private var secondaryTextColor = UIColor(white: 1.0, alpha: 0.65)

    private var currentState: (account: Account, state: SharedMediaPlayerItemPlaybackState, type: MediaManagerPlayerType)?
    private var currentTrackId: String?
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
    private var scrollTrack = GGMinimizeTrack()
    private weak var trackedScrollView: UIScrollView?
    private var lastScrollY: CGFloat = 0.0

    init(context: AccountContext, rootController: TelegramRootController) {
        self.context = context
        self.rootController = rootController
        super.init(frame: .zero)

        self.isUserInteractionEnabled = true
        self.backgroundColor = .clear
        self.isHidden = true

        self.pillHost.clipsToBounds = false
        self.pillHost.layer.shadowColor = UIColor.black.cgColor
        self.pillHost.layer.shadowOpacity = 0.22
        self.pillHost.layer.shadowRadius = 14.0
        self.pillHost.layer.shadowOffset = CGSize(width: 0.0, height: 6.0)
        self.addSubview(self.pillHost)

        self.glassContainer.isUserInteractionEnabled = false
        self.pillHost.addSubview(self.glassContainer)
        self.glassContainer.contentView.addSubview(self.glassView)

        self.artworkContainer.layer.cornerRadius = 9.0
        self.artworkContainer.clipsToBounds = true
        self.pillHost.addSubview(self.artworkContainer)

        self.artworkPlaceholder.contentMode = .center
        self.artworkContainer.addSubview(self.artworkPlaceholder)

        self.artworkNode.clipsToBounds = true
        self.artworkNode.cornerRadius = 9.0
        self.artworkContainer.addSubview(self.artworkNode.view)

        self.titleLabel.font = Font.semibold(14.0)
        self.titleLabel.numberOfLines = 1
        self.titleLabel.lineBreakMode = .byTruncatingTail
        self.pillHost.addSubview(self.titleLabel)

        self.artistLabel.font = Font.regular(12.0)
        self.artistLabel.numberOfLines = 1
        self.artistLabel.lineBreakMode = .byTruncatingTail
        self.pillHost.addSubview(self.artistLabel)

        self.playButton.addTarget(self, action: #selector(self.playPauseTapped), for: .touchUpInside)
        self.pillHost.addSubview(self.playButton)

        self.nextButton.addTarget(self, action: #selector(self.nextTapped), for: .touchUpInside)
        self.pillHost.addSubview(self.nextButton)

        self.closeButton.addTarget(self, action: #selector(self.closeTapped), for: .touchUpInside)
        self.pillHost.addSubview(self.closeButton)

        self.progressTrack.clipsToBounds = true
        self.progressTrack.layer.cornerRadius = 1.0
        self.progressTrack.isUserInteractionEnabled = false
        self.pillHost.addSubview(self.progressTrack)

        self.progressFill.layer.cornerRadius = 1.0
        self.progressTrack.addSubview(self.progressFill)

        let tap = UITapGestureRecognizer(target: self, action: #selector(self.pillTapped))
        self.pillHost.addGestureRecognizer(tap)

        self.bindSignals()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.settingDisposable?.dispose()
        self.mediaStateDisposable?.dispose()
        self.themeDisposable?.dispose()
        self.displayLink?.invalidate()
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !self.isHidden, self.alpha > 0.05 else {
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

        self.settingDisposable = (GGAppearanceSettings.dockMiniPlayerBeta.signal
        |> distinctUntilChanged
        |> deliverOnMainQueue).start(next: { [weak self] enabled in
            guard let self else { return }
            let changed = self.isEnabled != enabled
            self.isEnabled = enabled
            self.updateVisibility(animated: true)
            if changed {
                self.rootController?.chatListController?.requestLayout(transition: .animated(duration: 0.25, curve: .spring))
            }
        })

        self.mediaStateDisposable = (self.context.sharedContext.mediaManager.globalMediaPlayerState
        |> deliverOnMainQueue).start(next: { [weak self] value in
            guard let self else { return }
            if let (account, stateOrLoading, type) = value, case .music = type, case let .state(state) = stateOrLoading {
                self.currentState = (account, state, type)
                self.currentStatus = state.status
                self.applyTrack(state: state)
                self.updateVisibility(animated: true)
            } else {
                self.currentState = nil
                self.currentStatus = nil
                self.updateVisibility(animated: true)
            }
        })
    }

    private func applyTheme() {
        let fg: UIColor = self.isDark ? .white : self.primaryTextColor
        let sec: UIColor = self.isDark ? UIColor(white: 1.0, alpha: 0.65) : self.secondaryTextColor
        self.titleLabel.textColor = fg
        self.artistLabel.textColor = sec
        self.playButton.tintColor = fg
        self.nextButton.tintColor = fg.withAlphaComponent(0.85)
        self.closeButton.tintColor = sec
        self.artworkContainer.backgroundColor = self.isDark ? UIColor(white: 1.0, alpha: 0.1) : UIColor(white: 0.0, alpha: 0.07)
        self.progressTrack.backgroundColor = fg.withAlphaComponent(0.14)
        self.progressFill.backgroundColor = self.accentColor

        let noteSym = UIImage.SymbolConfiguration(pointSize: 16.0, weight: .semibold)
        self.artworkPlaceholder.image = UIImage(systemName: "music.note", withConfiguration: noteSym)?.withTintColor(sec, renderingMode: .alwaysOriginal)
        let nextSym = UIImage.SymbolConfiguration(pointSize: 14.0, weight: .semibold)
        self.nextButton.setImage(UIImage(systemName: "forward.fill", withConfiguration: nextSym), for: .normal)
        let closeSym = UIImage.SymbolConfiguration(pointSize: 12.5, weight: .bold)
        self.closeButton.setImage(UIImage(systemName: "xmark", withConfiguration: closeSym), for: .normal)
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
        let playSym = UIImage.SymbolConfiguration(pointSize: 16.0, weight: .bold)
        self.playButton.setImage(UIImage(systemName: isPlaying ? "pause.fill" : "play.fill", withConfiguration: playSym), for: .normal)

        let trackKey = "\(title)|\(artist)"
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
    }

    func updateContainerLayout(_ layout: ContainerViewLayout) {
        self.containerLayout = layout
        self.frame = CGRect(origin: .zero, size: layout.size)
        self.updateVisibility(animated: false)
        self.layoutPill()
    }

    func updateVisibility(animated: Bool) {
        let shouldShow = self.isEnabled && self.currentState != nil && self.containerLayout != nil

        if shouldShow {
            if self.isHidden {
                self.isHidden = false
                self.layoutPill()
                if animated {
                    self.pillHost.alpha = 0.0
                    self.pillHost.transform = CGAffineTransform(translationX: 0.0, y: 18.0).scaledBy(x: 0.94, y: 0.94)
                    UIView.animate(withDuration: 0.42, delay: 0.0, usingSpringWithDamping: 0.84, initialSpringVelocity: 0.6, options: [.allowUserInteraction], animations: {
                        self.pillHost.alpha = 1.0
                        self.pillHost.transform = .identity
                    })
                } else {
                    self.pillHost.alpha = 1.0
                    self.pillHost.transform = .identity
                }
            }
            self.startDisplayLinkIfNeeded()
        } else {
            self.stopDisplayLink()
            if !self.isHidden {
                if animated {
                    UIView.animate(withDuration: 0.24, animations: {
                        self.pillHost.alpha = 0.0
                        self.pillHost.transform = CGAffineTransform(translationX: 0.0, y: 14.0).scaledBy(x: 0.95, y: 0.95)
                    }, completion: { [weak self] _ in
                        guard let self else { return }
                        if !(self.isEnabled && self.currentState != nil) {
                            self.isHidden = true
                        }
                    })
                } else {
                    self.isHidden = true
                    self.pillHost.alpha = 0.0
                }
            }
        }
    }

    private func startDisplayLinkIfNeeded() {
        guard self.displayLink == nil else { return }
        self.displayLink = SharedDisplayLinkDriver.shared.add(framesPerSecond: .max, { [weak self] dt in
            self?.tick(Double(dt))
        })
    }

    private func stopDisplayLink() {
        self.displayLink?.invalidate()
        self.displayLink = nil
    }

    private func tick(_ dt: Double) {
        if self.isHidden {
            self.stopDisplayLink()
            return
        }
        self.pollActiveScrollView()
        if self.isAnimatingDock {
            self.animElapsed += min(dt, 0.05)
            let t = self.animDuration > 0.001 ? min(1.0, self.animElapsed / self.animDuration) : 1.0
            let nextPose = GGDockMotion.sample(from: self.animFromPose, velocity: self.animVelocity, compact: self.isCompact, t: t)
            let invDt = max(1.0, 1.0 / max(0.004, dt))
            self.animVelocity = GGDockPose(
                tabs: (nextPose.tabs - self.currentPose.tabs) * invDt,
                squeeze: (nextPose.squeeze - self.currentPose.squeeze) * invDt,
                drop: (nextPose.drop - self.currentPose.drop) * invDt
            )
            self.currentPose = nextPose
            if t >= 1.0 {
                self.isAnimatingDock = false
                self.animVelocity = GGDockPose()
            }
            self.layoutPill()
        }
        self.updateProgressBar()
    }

    private func pollActiveScrollView() {
        guard let rootTab = self.rootController?.rootTabController,
              let currentView = rootTab.currentController?.view else {
            return
        }
        if self.trackedScrollView == nil || self.trackedScrollView?.window == nil || !(self.trackedScrollView?.isDescendant(of: currentView) ?? false) {
            self.trackedScrollView = GGDockMiniPlayerOverlay.findPrimaryScrollView(in: currentView)
            if let sv = self.trackedScrollView {
                self.lastScrollY = sv.contentOffset.y
                self.scrollTrack = GGMinimizeTrack(turn: sv.contentOffset.y, minimized: self.isCompact)
            }
        }
        guard let sv = self.trackedScrollView else { return }
        let offsetY = sv.contentOffset.y
        if abs(offsetY - self.lastScrollY) < 0.25 { return }
        self.lastScrollY = offsetY

        let inset = sv.adjustedContentInset
        let top = -inset.top
        let bottom = sv.contentSize.height + inset.bottom - sv.bounds.height

        if self.isCompact && sv.isTracking {
            let vy = sv.panGestureRecognizer.velocity(in: sv).y
            if vy > 420.0 && offsetY < bottom - 4.0 {
                self.scrollTrack = GGMinimizeTrack(turn: offsetY, minimized: false)
                self.setCompact(false)
                return
            }
        }
        let nextCompact = self.scrollTrack.step(offset: offsetY, top: top, bottom: bottom)
        if nextCompact != self.isCompact {
            self.setCompact(nextCompact)
        }
    }

    private static func findPrimaryScrollView(in view: UIView) -> UIScrollView? {
        var best: UIScrollView?
        var bestArea: CGFloat = 0.0
        func visit(_ v: UIView, depth: Int) {
            if depth > 7 || v.isHidden || v.alpha < 0.01 { return }
            if let sv = v as? UIScrollView, sv.bounds.height > 260.0, sv.contentSize.height > sv.bounds.height + 60.0 {
                let area = sv.bounds.width * sv.bounds.height
                if area > bestArea {
                    bestArea = area
                    best = sv
                }
            }
            for sub in v.subviews {
                visit(sub, depth: depth + 1)
            }
        }
        visit(view, depth: 0)
        return best
    }

    private func setCompact(_ compact: Bool) {
        guard compact != self.isCompact else { return }
        self.isCompact = compact
        self.animFromPose = self.currentPose
        self.animElapsed = 0.0
        self.animDuration = max(0.18, GGDockMotion.duration(from: self.currentPose, compact: compact))
        self.isAnimatingDock = true
    }

    private func layoutPill() {
        guard let layout = self.containerLayout else { return }
        if let superview = self.superview, superview.subviews.last !== self {
            superview.bringSubviewToFront(self)
        }
        let safeBottom = max(layout.intrinsicInsets.bottom, layout.safeInsets.bottom)
        var detectedDockTop: CGFloat?
        if let superview = self.superview {
            for sub in superview.subviews where sub !== self && !sub.isHidden && sub.alpha > 0.05 {
                let f = sub.frame
                if f.height >= 36.0 && f.height <= 115.0 && f.minY > layout.size.height * 0.65 && f.maxY <= layout.size.height + 2.0 {
                    detectedDockTop = min(detectedDockTop ?? f.minY, f.minY)
                }
            }
        }
        let expandedBottomGap: CGFloat
        if let dockTop = detectedDockTop {
            expandedBottomGap = max(safeBottom + 8.0, (layout.size.height - dockTop) + 8.0)
        } else {
            let tabBarHeight: CGFloat = safeBottom > 0.0 ? 64.0 : 54.0
            expandedBottomGap = safeBottom + tabBarHeight + 8.0
        }

        let squeeze = CGFloat(max(0.0, min(1.0, self.currentPose.squeeze)))
        let drop = CGFloat(max(0.0, min(1.0, self.currentPose.drop)))

        let sideInset: CGFloat = 14.0 + squeeze * 34.0
        let pillWidth = max(180.0, layout.size.width - sideInset * 2.0)
        let pillHeight: CGFloat = 54.0 - drop * 8.0
        let bottomOffset = expandedBottomGap - drop * 6.0
        let pillFrame = CGRect(
            x: floor((layout.size.width - pillWidth) * 0.5),
            y: floor(layout.size.height - bottomOffset - pillHeight),
            width: pillWidth,
            height: pillHeight
        )
        self.pillHost.frame = pillFrame

        let innerBounds = CGRect(origin: .zero, size: pillFrame.size)
        let cornerRadius = pillHeight * 0.5
        self.glassContainer.frame = innerBounds
        self.glassContainer.update(size: innerBounds.size, isDark: self.isDark, transition: .immediate)
        self.glassView.frame = innerBounds
        self.glassView.update(size: innerBounds.size, cornerRadius: cornerRadius, isDark: self.isDark, tintColor: .init(kind: .panel), isInteractive: true, transition: .immediate)

        let artSide = max(30.0, pillHeight - 16.0)
        let artFrame = CGRect(x: 9.0, y: floor((pillHeight - artSide) * 0.5), width: artSide, height: artSide)
        self.artworkContainer.frame = artFrame
        self.artworkPlaceholder.frame = CGRect(origin: .zero, size: artFrame.size)
        self.artworkNode.frame = CGRect(origin: .zero, size: artFrame.size)
        let applyArt = self.artworkNode.asyncLayout()(TransformImageArguments(
            corners: ImageCorners(radius: 9.0),
            imageSize: artFrame.size,
            boundingSize: artFrame.size,
            intrinsicInsets: .zero
        ))
        applyArt()

        let btnSide: CGFloat = 32.0
        let btnY = floor((pillHeight - btnSide) * 0.5)
        let compactFade = 1.0 - min(1.0, squeeze * 1.6)
        self.closeButton.alpha = compactFade
        self.nextButton.alpha = compactFade

        var rightEdge = pillWidth - 8.0
        self.closeButton.frame = CGRect(x: rightEdge - btnSide, y: btnY, width: btnSide, height: btnSide)
        rightEdge -= btnSide * compactFade
        self.nextButton.frame = CGRect(x: rightEdge - btnSide, y: btnY, width: btnSide, height: btnSide)
        rightEdge -= btnSide * compactFade
        self.playButton.frame = CGRect(x: rightEdge - btnSide, y: btnY, width: btnSide, height: btnSide)
        rightEdge -= btnSide + 4.0

        let textX = artFrame.maxX + 10.0
        let textWidth = max(20.0, rightEdge - textX)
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
        self.progressFill.frame = CGRect(x: 0.0, y: 0.0, width: self.progressTrack.bounds.width * CGFloat(fraction), height: self.progressTrack.bounds.height)
    }

    // MARK: - Actions

    @objc private func playPauseTapped() {
        UIView.animate(withDuration: 0.1, animations: {
            self.playButton.transform = CGAffineTransform(scaleX: 0.84, y: 0.84)
        }, completion: { _ in
            UIView.animate(withDuration: 0.22, delay: 0.0, usingSpringWithDamping: 0.65, initialSpringVelocity: 0.5, options: [], animations: {
                self.playButton.transform = .identity
            })
        })
        self.context.sharedContext.mediaManager.playlistControl(.playback(.togglePlayPause), type: .music)
    }

    @objc private func nextTapped() {
        self.context.sharedContext.mediaManager.playlistControl(.previous, type: .music)
    }

    @objc private func closeTapped() {
        self.context.sharedContext.mediaManager.setPlaylist(nil, type: .music, control: .playback(.pause))
    }

    @objc private func pillTapped() {
        guard let current = self.currentState, let nav = self.rootController else {
            return
        }
        if self.isCompact {
            self.setCompact(false)
        }

        let controllerContext: AccountContext
        if current.account.id == self.context.account.id {
            controllerContext = self.context
        } else {
            controllerContext = self.context.sharedContext.makeTempAccountContext(account: current.account)
        }

        if let instantLoc = current.state.playlistLocation as? InstantPagePlaylistLocation, let messageId = instantLoc.messageId {
            var anchorId = messageId
            if let indexProviding = current.state.item.id as? InstantPagePlaylistItemIndexProviding {
                anchorId = EngineMessage.Id(peerId: messageId.peerId, namespace: Namespaces.Message.Local, id: Int32(clamping: indexProviding.instantPageMediaIndex))
            }
            let playerController = self.context.sharedContext.makeOverlayAudioPlayerController(
                context: controllerContext,
                chatLocation: .peer(id: messageId.peerId),
                type: .music,
                initialMessageId: anchorId,
                initialOrder: current.state.order,
                playlistLocation: instantLoc,
                parentNavigationController: nav
            )
            self.window?.endEditing(true)
            playerController.navigationPresentation = .flatModal
            nav.pushViewController(playerController)
            return
        }

        if let itemId = current.state.item.id as? PeerMessagesMediaPlaylistItemId,
           let playlistLocation = current.state.playlistLocation as? PeerMessagesPlaylistLocation {
            let chatLocation: ChatLocation
            let resolvedPlaylistLocation: SharedMediaPlaylistLocation?
            switch playlistLocation {
            case let .messages(loc, _, _):
                chatLocation = loc
                resolvedPlaylistLocation = nil
            default:
                chatLocation = .peer(id: itemId.messageId.peerId)
                resolvedPlaylistLocation = playlistLocation
            }
            let playerController = self.context.sharedContext.makeOverlayAudioPlayerController(
                context: controllerContext,
                chatLocation: chatLocation,
                type: .music,
                initialMessageId: itemId.messageId,
                initialOrder: current.state.order,
                playlistLocation: resolvedPlaylistLocation,
                parentNavigationController: nav
            )
            self.window?.endEditing(true)
            playerController.navigationPresentation = .flatModal
            nav.pushViewController(playerController)
        }
    }
}
