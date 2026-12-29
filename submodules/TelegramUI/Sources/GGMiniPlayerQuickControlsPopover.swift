import Foundation
import UIKit
import MediaPlayer
import AVFoundation
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import UniversalMediaPlayer
import ComponentFlow
import GlassBackgroundComponent
import GGCore
import GGAppearance

/// Compact Apple Music quick-controls popover rising directly from the dock mini-player
/// when tapped inside a playlist: scrub bar + elapsed/remaining time, prev/play-pause/next,
/// and interactive hardware volume slider. Uses GhostGram's GlassBackgroundView and 120 FPS ProMotion springs.
final class GGMiniPlayerQuickControlsPopover: UIView, UIGestureRecognizerDelegate {
    private let context: AccountContext
    private var presentationData: PresentationData
    private let sourceRect: CGRect
    private let onDismiss: () -> Void

    private let dimView = UIView()
    private let cardHost = UIView()
    private let glassContainer = GlassBackgroundContainerView()
    private let glassView = GlassBackgroundView()
    private let grabberView = UIView()

    // Track scrub slider
    private let scrubTrackBg = UIView()
    private let scrubTrackFill = UIView()
    private let scrubPanOverlay = UIView()
    private let elapsedLabel = UILabel()
    private let remainingLabel = UILabel()

    // Transport buttons
    private let prevButton = UIButton(type: .system)
    private let playPauseButton = UIButton(type: .system)
    private let nextButton = UIButton(type: .system)

    // Volume slider synced with real iOS system volume via hidden MPVolumeView
    private let volLowIcon = UIImageView()
    private let volHighIcon = UIImageView()
    private let volTrackBg = UIView()
    private let volTrackFill = UIView()
    private let volPanOverlay = UIView()
    private let hiddenVolumeView = MPVolumeView(frame: CGRect(x: -2000.0, y: -2000.0, width: 120.0, height: 24.0))

    private var mediaStateDisposable: Disposable?
    private var pollTimer: DispatchSourceTimer?
    private var volumeObservation: NSKeyValueObservation?
    private var cardPanGesture: UIPanGestureRecognizer?

    private var currentDuration: Double = 0.0
    private var currentTimestamp: Double = 0.0
    private var currentBaseTime: Double = 0.0
    private var isPlaying: Bool = false
    private var isScrubbing: Bool = false
    private var scrubFraction: CGFloat = 0.0
    private var isDraggingVolume: Bool = false
    private var volumeFraction: CGFloat = 0.5
    private var isDismissing: Bool = false

    private var cardFrame: CGRect = .zero

    init(context: AccountContext, sourceRect: CGRect, onDismiss: @escaping () -> Void) {
        self.context = context
        self.presentationData = context.sharedContext.currentPresentationData.with { $0 }
        self.sourceRect = sourceRect
        self.onDismiss = onDismiss
        super.init(frame: .zero)
        self.isUserInteractionEnabled = true
        self.setupViews()
        self.bindMediaAndVolume()
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    deinit {
        self.mediaStateDisposable?.dispose()
        self.pollTimer?.cancel()
        self.volumeObservation?.invalidate()
    }

    private func setupViews() {
        let isDark = self.presentationData.theme.overallDarkAppearance
        let primary = isDark ? UIColor.white : UIColor(rgb: 0x111318)
        let secondary = isDark ? UIColor(white: 1.0, alpha: 0.58) : UIColor(white: 0.0, alpha: 0.52)

        self.dimView.backgroundColor = UIColor(white: 0.0, alpha: isDark ? 0.36 : 0.18)
        self.dimView.alpha = 0.0
        self.dimView.isUserInteractionEnabled = true
        let tapOut = UITapGestureRecognizer(target: self, action: #selector(self.dismissAnimated))
        self.dimView.addGestureRecognizer(tapOut)
        self.addSubview(self.dimView)

        self.cardHost.backgroundColor = .clear
        self.cardHost.isUserInteractionEnabled = true
        self.cardHost.layer.shadowColor = UIColor.black.cgColor
        self.cardHost.layer.shadowOpacity = isDark ? 0.36 : 0.16
        self.cardHost.layer.shadowRadius = 24.0
        self.cardHost.layer.shadowOffset = CGSize(width: 0.0, height: 10.0)
        self.addSubview(self.cardHost)

        // GhostGram Liquid Glass surface (follows user's Liquid Glass mod settings!)
        self.glassContainer.isUserInteractionEnabled = false
        self.glassView.isUserInteractionEnabled = false
        self.cardHost.addSubview(self.glassContainer)
        self.glassContainer.contentView.addSubview(self.glassView)

        let swipeDown = UIPanGestureRecognizer(target: self, action: #selector(self.handleCardPan(_:)))
        swipeDown.delegate = self
        self.cardHost.addGestureRecognizer(swipeDown)
        self.cardPanGesture = swipeDown

        self.grabberView.backgroundColor = primary.withAlphaComponent(0.28)
        self.grabberView.layer.cornerRadius = 2.0
        self.grabberView.isUserInteractionEnabled = false
        self.cardHost.addSubview(self.grabberView)

        // Scrub bar
        self.scrubTrackBg.backgroundColor = primary.withAlphaComponent(0.20)
        self.scrubTrackBg.layer.cornerRadius = 3.5
        self.scrubTrackBg.clipsToBounds = true
        self.scrubTrackBg.isUserInteractionEnabled = false
        self.cardHost.addSubview(self.scrubTrackBg)

        self.scrubTrackFill.backgroundColor = primary.withAlphaComponent(0.92)
        self.scrubTrackFill.layer.cornerRadius = 3.5
        self.scrubTrackFill.isUserInteractionEnabled = false
        self.scrubTrackBg.addSubview(self.scrubTrackFill)

        self.scrubPanOverlay.backgroundColor = .clear
        self.scrubPanOverlay.isUserInteractionEnabled = true
        let scrubPan = UIPanGestureRecognizer(target: self, action: #selector(self.handleScrubPan(_:)))
        self.scrubPanOverlay.addGestureRecognizer(scrubPan)
        let scrubTap = UITapGestureRecognizer(target: self, action: #selector(self.handleScrubTap(_:)))
        self.scrubPanOverlay.addGestureRecognizer(scrubTap)
        self.cardHost.addSubview(self.scrubPanOverlay)

        self.elapsedLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        self.elapsedLabel.textColor = secondary
        self.elapsedLabel.text = "0:00"
        self.cardHost.addSubview(self.elapsedLabel)

        self.remainingLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        self.remainingLabel.textColor = secondary
        self.remainingLabel.textAlignment = .right
        self.remainingLabel.text = "-0:00"
        self.cardHost.addSubview(self.remainingLabel)

        // Transport controls (Apple Music proportions)
        let sideCfg = UIImage.SymbolConfiguration(pointSize: 24.0, weight: .bold)
        let centerCfg = UIImage.SymbolConfiguration(pointSize: 32.0, weight: .bold)

        self.prevButton.setImage(UIImage(systemName: "backward.fill", withConfiguration: sideCfg), for: .normal)
        self.prevButton.tintColor = primary
        self.prevButton.addTarget(self, action: #selector(self.prevTapped), for: .touchUpInside)
        self.addSpringTouch(to: self.prevButton)
        self.cardHost.addSubview(self.prevButton)

        self.playPauseButton.setImage(UIImage(systemName: "play.fill", withConfiguration: centerCfg), for: .normal)
        self.playPauseButton.tintColor = primary
        self.playPauseButton.addTarget(self, action: #selector(self.playPauseTapped), for: .touchUpInside)
        self.addSpringTouch(to: self.playPauseButton)
        self.cardHost.addSubview(self.playPauseButton)

        self.nextButton.setImage(UIImage(systemName: "forward.fill", withConfiguration: sideCfg), for: .normal)
        self.nextButton.tintColor = primary
        self.nextButton.addTarget(self, action: #selector(self.nextTapped), for: .touchUpInside)
        self.addSpringTouch(to: self.nextButton)
        self.cardHost.addSubview(self.nextButton)

        // Volume slider
        let volCfg = UIImage.SymbolConfiguration(pointSize: 12.5, weight: .semibold)
        self.volLowIcon.image = UIImage(systemName: "speaker.fill", withConfiguration: volCfg)
        self.volLowIcon.tintColor = secondary
        self.volLowIcon.contentMode = .center
        self.cardHost.addSubview(self.volLowIcon)

        self.volHighIcon.image = UIImage(systemName: "speaker.wave.3.fill", withConfiguration: volCfg)
        self.volHighIcon.tintColor = secondary
        self.volHighIcon.contentMode = .center
        self.cardHost.addSubview(self.volHighIcon)

        self.volTrackBg.backgroundColor = primary.withAlphaComponent(0.20)
        self.volTrackBg.layer.cornerRadius = 3.5
        self.volTrackBg.clipsToBounds = true
        self.volTrackBg.isUserInteractionEnabled = false
        self.cardHost.addSubview(self.volTrackBg)

        self.volTrackFill.backgroundColor = primary.withAlphaComponent(0.92)
        self.volTrackFill.layer.cornerRadius = 3.5
        self.volTrackFill.isUserInteractionEnabled = false
        self.volTrackBg.addSubview(self.volTrackFill)

        self.volPanOverlay.backgroundColor = .clear
        self.volPanOverlay.isUserInteractionEnabled = true
        let volPan = UIPanGestureRecognizer(target: self, action: #selector(self.handleVolumePan(_:)))
        self.volPanOverlay.addGestureRecognizer(volPan)
        let volTap = UITapGestureRecognizer(target: self, action: #selector(self.handleVolumeTap(_:)))
        self.volPanOverlay.addGestureRecognizer(volTap)
        self.cardHost.addSubview(self.volPanOverlay)

        self.hiddenVolumeView.alpha = 0.001
        self.hiddenVolumeView.isUserInteractionEnabled = false
        self.addSubview(self.hiddenVolumeView)
    }

    private func bindMediaAndVolume() {
        self.volumeFraction = CGFloat(AVAudioSession.sharedInstance().outputVolume)
        self.volumeObservation = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new]) { [weak self] _, change in
            guard let self, !self.isDraggingVolume, let newVal = change.newValue else {
                return
            }
            DispatchQueue.main.async {
                self.volumeFraction = max(0.0, min(1.0, CGFloat(newVal)))
                self.updateVolumeFill(animated: true)
            }
        }

        self.mediaStateDisposable = (self.context.sharedContext.mediaManager.globalMediaPlayerState
        |> deliverOnMainQueue).start(next: { [weak self] value in
            guard let self else {
                return
            }
            guard let (_, stateOrLoading, type) = value, case .music = type, case let .state(state) = stateOrLoading else {
                return
            }
            self.currentDuration = max(0.0, state.status.duration)
            self.currentTimestamp = max(0.0, state.status.timestamp)
            self.currentBaseTime = CACurrentMediaTime()
            switch state.status.status {
            case .playing:
                self.isPlaying = true
            case let .buffering(_, whilePlaying, _, _):
                self.isPlaying = whilePlaying
            case .paused:
                self.isPlaying = false
            }
            let centerCfg = UIImage.SymbolConfiguration(pointSize: 32.0, weight: .bold)
            self.playPauseButton.setImage(UIImage(systemName: self.isPlaying ? "pause.fill" : "play.fill", withConfiguration: centerCfg), for: .normal)
            if !self.isScrubbing {
                self.refreshScrubUI()
            }
        })

        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + .milliseconds(250), repeating: .milliseconds(250), leeway: .milliseconds(50))
        timer.setEventHandler { [weak self] in
            guard let self, self.isPlaying, !self.isScrubbing else {
                return
            }
            self.refreshScrubUI()
        }
        timer.resume()
        self.pollTimer = timer
    }

    private func refreshScrubUI() {
        let elapsed: Double
        if self.isScrubbing {
            elapsed = Double(self.scrubFraction) * self.currentDuration
        } else if self.isPlaying {
            elapsed = min(self.currentDuration, self.currentTimestamp + max(0.0, CACurrentMediaTime() - self.currentBaseTime))
        } else {
            elapsed = self.currentTimestamp
        }
        let frac: CGFloat = self.currentDuration > 0.0 ? max(0.0, min(1.0, CGFloat(elapsed / self.currentDuration))) : 0.0
        self.scrubFraction = frac
        self.elapsedLabel.text = Self.formatTime(elapsed)
        self.remainingLabel.text = "-\(Self.formatTime(max(0.0, self.currentDuration - elapsed)))"
        self.updateScrubFill()
    }

    private func updateScrubFill() {
        let w = self.scrubTrackBg.bounds.width
        let h = self.scrubTrackBg.bounds.height
        self.scrubTrackFill.frame = CGRect(x: 0.0, y: 0.0, width: max(0.0, w * self.scrubFraction), height: h)
    }

    private func updateVolumeFill(animated: Bool) {
        let w = self.volTrackBg.bounds.width
        let h = self.volTrackBg.bounds.height
        let target = CGRect(x: 0.0, y: 0.0, width: max(0.0, w * self.volumeFraction), height: h)
        if animated {
            UIView.animate(withDuration: 0.12) {
                self.volTrackFill.frame = target
            }
        } else {
            self.volTrackFill.frame = target
        }
    }

    private func applySystemVolume(_ fraction: CGFloat) {
        let clamped = Float(max(0.0, min(1.0, fraction)))
        for subview in self.hiddenVolumeView.subviews {
            if let slider = subview as? UISlider {
                slider.value = clamped
                slider.sendActions(for: .touchUpInside)
                break
            }
        }
    }

    private func peakFrameRateRange() -> CAFrameRateRange {
        let maxHz = self.window?.screen.maximumFramesPerSecond ?? UIScreen.main.maximumFramesPerSecond
        let peak = Float(max(60, min(120, maxHz)))
        return CAFrameRateRange(minimum: peak, maximum: peak, preferred: peak)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        self.dimView.frame = self.bounds

        let isDark = self.presentationData.theme.overallDarkAppearance
        let sidePad: CGFloat = 16.0
        let cardW = min(380.0, self.bounds.width - sidePad * 2.0)
        let cardH: CGFloat = 188.0
        let bottomAnchor = self.sourceRect.height > 0.0 ? (self.sourceRect.minY - 12.0) : (self.bounds.height - self.safeAreaInsets.bottom - 120.0)
        let cardY = max(self.safeAreaInsets.top + 20.0, bottomAnchor - cardH)
        self.cardFrame = CGRect(x: floor((self.bounds.width - cardW) * 0.5), y: cardY, width: cardW, height: cardH)

        let savedTransform = self.cardHost.transform
        self.cardHost.transform = .identity
        self.cardHost.frame = self.cardFrame
        self.cardHost.transform = savedTransform

        let inner = CGRect(origin: .zero, size: self.cardFrame.size)
        self.glassContainer.frame = inner
        self.glassContainer.update(size: inner.size, isDark: isDark, transition: .immediate)
        self.glassView.frame = inner
        self.glassView.update(size: inner.size, cornerRadius: 28.0, isDark: isDark, tintColor: .init(kind: .panel), isInteractive: false, transition: .immediate)

        self.grabberView.frame = CGRect(x: floor((cardW - 36.0) * 0.5), y: 9.0, width: 36.0, height: 4.0)

        let pad: CGFloat = 22.0
        let trackW = cardW - pad * 2.0
        let trackH: CGFloat = self.isScrubbing ? 10.0 : 7.0
        self.scrubTrackBg.frame = CGRect(x: pad, y: 28.0 - (trackH - 7.0) * 0.5, width: trackW, height: trackH)
        self.scrubTrackBg.layer.cornerRadius = trackH * 0.5
        self.scrubTrackFill.layer.cornerRadius = trackH * 0.5
        self.scrubPanOverlay.frame = CGRect(x: pad - 8.0, y: 12.0, width: trackW + 16.0, height: 36.0)
        self.updateScrubFill()

        self.elapsedLabel.frame = CGRect(x: pad, y: 42.0, width: 70.0, height: 15.0)
        self.remainingLabel.frame = CGRect(x: cardW - pad - 70.0, y: 42.0, width: 70.0, height: 15.0)

        // Transport row
        let transportY: CGFloat = 70.0
        let centerBtnW: CGFloat = 56.0
        let sideBtnW: CGFloat = 52.0
        let btnH: CGFloat = 52.0
        let spacing: CGFloat = 34.0
        let cx = cardW * 0.5
        self.playPauseButton.frame = CGRect(x: cx - centerBtnW * 0.5, y: transportY, width: centerBtnW, height: btnH)
        self.prevButton.frame = CGRect(x: self.playPauseButton.frame.minX - spacing - sideBtnW, y: transportY, width: sideBtnW, height: btnH)
        self.nextButton.frame = CGRect(x: self.playPauseButton.frame.maxX + spacing, y: transportY, width: sideBtnW, height: btnH)

        // Volume row
        let volY: CGFloat = 148.0
        self.volLowIcon.frame = CGRect(x: pad, y: volY - 9.0, width: 18.0, height: 24.0)
        self.volHighIcon.frame = CGRect(x: cardW - pad - 20.0, y: volY - 9.0, width: 20.0, height: 24.0)
        let volX = self.volLowIcon.frame.maxX + 10.0
        let volW = max(60.0, self.volHighIcon.frame.minX - 10.0 - volX)
        let volH: CGFloat = self.isDraggingVolume ? 10.0 : 7.0
        self.volTrackBg.frame = CGRect(x: volX, y: volY - (volH - 7.0) * 0.5, width: volW, height: volH)
        self.volTrackBg.layer.cornerRadius = volH * 0.5
        self.volTrackFill.layer.cornerRadius = volH * 0.5
        self.volPanOverlay.frame = CGRect(x: volX - 8.0, y: volY - 16.0, width: volW + 16.0, height: 38.0)
        self.updateVolumeFill(animated: false)
    }

    func present(in hostView: UIView) {
        self.frame = hostView.bounds
        self.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        hostView.addSubview(self)
        hostView.bringSubviewToFront(self)
        self.layoutIfNeeded()

        let feedback = UIImpactFeedbackGenerator(style: .light)
        feedback.impactOccurred()

        // 120 FPS ProMotion CASpringAnimation rising directly from the mini-player pill
        let dy = max(24.0, (self.sourceRect.midY > 0.0 ? self.sourceRect.midY - self.cardFrame.midY : 44.0))
        let startT = CATransform3DScale(CATransform3DMakeTranslation(0.0, dy * 0.52, 0.0), 0.88, 0.78, 1.0)
        let range = self.peakFrameRateRange()

        let spring = CASpringAnimation(keyPath: "transform")
        spring.fromValue = NSValue(caTransform3D: startT)
        spring.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        spring.mass = 1.0
        spring.stiffness = 340.0
        spring.damping = 28.0
        spring.initialVelocity = 3.0
        spring.duration = spring.settlingDuration
        spring.preferredFrameRateRange = range
        self.cardHost.layer.transform = CATransform3DIdentity
        self.cardHost.layer.add(spring, forKey: "ggPopoverIn")

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.0
        fade.toValue = 1.0
        fade.duration = 0.16
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        fade.preferredFrameRateRange = range
        self.cardHost.layer.opacity = 1.0
        self.cardHost.layer.add(fade, forKey: "ggPopoverFadeIn")

        let dimFade = CABasicAnimation(keyPath: "opacity")
        dimFade.fromValue = 0.0
        dimFade.toValue = 1.0
        dimFade.duration = 0.22
        dimFade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        dimFade.preferredFrameRateRange = range
        self.dimView.layer.opacity = 1.0
        self.dimView.layer.add(dimFade, forKey: "ggDimIn")
    }

    @objc func dismissAnimated() {
        guard !self.isDismissing else {
            return
        }
        self.isDismissing = true
        self.isUserInteractionEnabled = false

        let dy = max(24.0, (self.sourceRect.midY > 0.0 ? self.sourceRect.midY - self.cardFrame.midY : 44.0))
        let endT = CATransform3DScale(CATransform3DMakeTranslation(0.0, dy * 0.44, 0.0), 0.90, 0.80, 1.0)
        let range = self.peakFrameRateRange()

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            guard let self else {
                return
            }
            self.removeFromSuperview()
            self.onDismiss()
        }

        let spring = CASpringAnimation(keyPath: "transform")
        spring.fromValue = NSValue(caTransform3D: self.cardHost.layer.presentation()?.transform ?? self.cardHost.layer.transform)
        spring.toValue = NSValue(caTransform3D: endT)
        spring.mass = 1.0
        spring.stiffness = 420.0
        spring.damping = 34.0
        spring.duration = 0.22
        spring.preferredFrameRateRange = range
        self.cardHost.layer.transform = endT
        self.cardHost.layer.add(spring, forKey: "ggPopoverOut")

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = self.cardHost.layer.presentation()?.opacity ?? 1.0
        fade.toValue = 0.0
        fade.duration = 0.18
        fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
        fade.preferredFrameRateRange = range
        self.cardHost.layer.opacity = 0.0
        self.cardHost.layer.add(fade, forKey: "ggPopoverFadeOut")

        let dimFade = CABasicAnimation(keyPath: "opacity")
        dimFade.fromValue = self.dimView.layer.presentation()?.opacity ?? 1.0
        dimFade.toValue = 0.0
        dimFade.duration = 0.18
        dimFade.timingFunction = CAMediaTimingFunction(name: .easeIn)
        dimFade.preferredFrameRateRange = range
        self.dimView.layer.opacity = 0.0
        self.dimView.layer.add(dimFade, forKey: "ggDimOut")

        CATransaction.commit()
    }

    // MARK: - Gestures & Actions

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === self.cardPanGesture, let pan = gestureRecognizer as? UIPanGestureRecognizer {
            let loc = pan.location(in: self.cardHost)
            if self.scrubPanOverlay.frame.contains(loc) || self.volPanOverlay.frame.contains(loc) {
                return false
            }
            let v = pan.velocity(in: self.cardHost)
            return v.y > abs(v.x)
        }
        return true
    }

    @objc private func handleCardPan(_ recognizer: UIPanGestureRecognizer) {
        let ty = max(0.0, recognizer.translation(in: self.cardHost).y)
        let vy = recognizer.velocity(in: self.cardHost).y
        switch recognizer.state {
        case .changed:
            self.cardHost.transform = CGAffineTransform(translationX: 0.0, y: ty)
            self.dimView.alpha = max(0.0, 1.0 - ty / 160.0)
        case .ended, .cancelled:
            if ty > 44.0 || vy > 300.0 {
                self.dismissAnimated()
            } else {
                UIView.animate(withDuration: 0.30, delay: 0.0, usingSpringWithDamping: 0.84, initialSpringVelocity: 0.4, options: [.allowUserInteraction], animations: {
                    self.cardHost.transform = .identity
                    self.dimView.alpha = 1.0
                })
            }
        default:
            break
        }
    }

    @objc private func handleScrubTap(_ recognizer: UITapGestureRecognizer) {
        let x = recognizer.location(in: self.scrubTrackBg).x
        let frac = max(0.0, min(1.0, x / max(1.0, self.scrubTrackBg.bounds.width)))
        self.scrubFraction = frac
        self.refreshScrubUI()
        if self.currentDuration > 0.0 {
            self.context.sharedContext.mediaManager.playlistControl(.seek(Double(frac) * self.currentDuration), type: .music)
        }
    }

    @objc private func handleScrubPan(_ recognizer: UIPanGestureRecognizer) {
        let x = recognizer.location(in: self.scrubTrackBg).x
        let frac = max(0.0, min(1.0, x / max(1.0, self.scrubTrackBg.bounds.width)))
        switch recognizer.state {
        case .began:
            self.isScrubbing = true
            self.scrubFraction = frac
            UIView.animate(withDuration: 0.14) {
                self.setNeedsLayout()
                self.layoutIfNeeded()
            }
            self.refreshScrubUI()
        case .changed:
            self.scrubFraction = frac
            self.refreshScrubUI()
        case .ended, .cancelled:
            self.isScrubbing = false
            if self.currentDuration > 0.0 {
                self.context.sharedContext.mediaManager.playlistControl(.seek(Double(frac) * self.currentDuration), type: .music)
            }
            UIView.animate(withDuration: 0.16) {
                self.setNeedsLayout()
                self.layoutIfNeeded()
            }
        default:
            break
        }
    }

    @objc private func handleVolumeTap(_ recognizer: UITapGestureRecognizer) {
        let x = recognizer.location(in: self.volTrackBg).x
        self.volumeFraction = max(0.0, min(1.0, x / max(1.0, self.volTrackBg.bounds.width)))
        self.updateVolumeFill(animated: true)
        self.applySystemVolume(self.volumeFraction)
    }

    @objc private func handleVolumePan(_ recognizer: UIPanGestureRecognizer) {
        let x = recognizer.location(in: self.volTrackBg).x
        let frac = max(0.0, min(1.0, x / max(1.0, self.volTrackBg.bounds.width)))
        switch recognizer.state {
        case .began:
            self.isDraggingVolume = true
            self.volumeFraction = frac
            UIView.animate(withDuration: 0.14) {
                self.setNeedsLayout()
                self.layoutIfNeeded()
            }
            self.applySystemVolume(frac)
        case .changed:
            self.volumeFraction = frac
            self.updateVolumeFill(animated: false)
            self.applySystemVolume(frac)
        case .ended, .cancelled:
            self.isDraggingVolume = false
            self.applySystemVolume(frac)
            UIView.animate(withDuration: 0.16) {
                self.setNeedsLayout()
                self.layoutIfNeeded()
            }
        default:
            break
        }
    }

    @objc private func prevTapped() {
        let feedback = UIImpactFeedbackGenerator(style: .light)
        feedback.impactOccurred()
        self.context.sharedContext.mediaManager.playlistControl(.previous, type: .music)
    }

    @objc private func playPauseTapped() {
        let feedback = UIImpactFeedbackGenerator(style: .medium)
        feedback.impactOccurred()
        self.context.sharedContext.mediaManager.playlistControl(.playback(.togglePlayPause), type: .music)
    }

    @objc private func nextTapped() {
        let feedback = UIImpactFeedbackGenerator(style: .light)
        feedback.impactOccurred()
        self.context.sharedContext.mediaManager.playlistControl(.next, type: .music)
    }

    private func addSpringTouch(to button: UIButton) {
        button.addTarget(self, action: #selector(self.btnDown(_:)), for: [.touchDown, .touchDragEnter])
        button.addTarget(self, action: #selector(self.btnUp(_:)), for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
    }

    @objc private func btnDown(_ sender: UIButton) {
        UIView.animate(withDuration: 0.10, delay: 0.0, options: [.allowUserInteraction], animations: {
            sender.transform = CGAffineTransform(scaleX: 0.86, y: 0.86)
        })
    }

    @objc private func btnUp(_ sender: UIButton) {
        UIView.animate(withDuration: 0.30, delay: 0.0, usingSpringWithDamping: 0.64, initialSpringVelocity: 0.6, options: [.allowUserInteraction], animations: {
            sender.transform = .identity
        })
    }

    private static func formatTime(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let m = total / 60
        let s = total % 60
        return String(format: "%d:%02d", m, s)
    }
}
