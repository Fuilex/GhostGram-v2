import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import ComponentFlow
import GlassBackgroundComponent
import PhotoResources
import MusicAlbumArtResources
import EmojiTextAttachmentView
import GGCore
import GGAppearanceSettings

/// Full-featured large profile track card for Classic Profile (`PeerInfoHeaderNode`).
/// Supports Telegram / Liquid Glass / Blur / Gradient styles, upright Telegram paper planes,
/// automatic Premium user profile custom-emoji pattern, custom emoji, and playing animations.
final class GGProfileMusicCardView: UIView {
    enum Style: Equatable {
        case telegram
        case glass
        case blur
        case gradient

        static func fromSetting(_ raw: String) -> Style {
            switch raw {
            case "glass": return .glass
            case "blur": return .blur
            case "gradient": return .gradient
            default: return .telegram
            }
        }
    }

    private let clipContainer = UIView()
    private let solidBackgroundView = UIView()
    private let blurBackgroundView = UIVisualEffectView(effect: nil)
    private let gradientLayer = CAGradientLayer()
    private let glassContainer = GlassBackgroundContainerView()
    private let glassView = GlassBackgroundView()
    private let patternImageView = UIImageView()
    private let waveLayer = CAGradientLayer()

    private let vinylDiscView = UIView()
    private let vinylRingView = UIView()
    private let artworkGlowView = UIView()
    private let artworkContainer = UIView()
    private let artworkPlaceholderIcon = UIImageView()
    private let artworkNode = TransformImageNode()

    private let titleLabel = UILabel()
    private let artistLabel = UILabel()
    private let eqBars: [UIView] = [UIView(), UIView(), UIView(), UIView(), UIView()]

    private var currentFileId: EngineMedia.Id?
    private var currentPatternKey: String?
    private var currentEmojiId: Int64?
    private var resolvedEmojiImage: UIImage?
    private var emojiFileDisposable: Disposable?
    private var emojiImageDisposable: Disposable?
    private var playerStateDisposable: Disposable?
    private var isCurrentlyPlaying = false
    private var activeAnimMode: String = ""
    private var lastCardWidth: CGFloat = 0.0
    private var lastCardHeight: CGFloat = 72.0
    private var lastArtworkFrame: CGRect = .zero
    private var lastPatternArgs: (size: CGSize, isDarkText: Bool, mode: String, customEmoji: String, opacity: CGFloat)?
    private var audioDisplayLink: SharedDisplayLinkDriver.Link?
    private var isObservingAudioMeter = false
    private var fallbackPhase: Double = 0.0
    private var vinylAngle: CGFloat = 0.0
    private var wavePhase: CGFloat = 0.0
    private var smoothedBands: [CGFloat] = [0.2, 0.25, 0.3, 0.25, 0.2]
    private var smoothedBass: CGFloat = 0.0
    private var smoothedBeat: CGFloat = 0.0

    var onTap: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.clipsToBounds = false

        self.clipContainer.clipsToBounds = true
        self.addSubview(self.clipContainer)

        self.solidBackgroundView.clipsToBounds = true
        self.clipContainer.addSubview(self.solidBackgroundView)

        self.blurBackgroundView.clipsToBounds = true
        self.clipContainer.addSubview(self.blurBackgroundView)

        self.gradientLayer.startPoint = CGPoint(x: 0.0, y: 0.0)
        self.gradientLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        self.clipContainer.layer.addSublayer(self.gradientLayer)

        self.glassContainer.isUserInteractionEnabled = false
        self.clipContainer.addSubview(self.glassContainer)
        self.glassContainer.contentView.addSubview(self.glassView)

        self.patternImageView.contentMode = .scaleAspectFill
        self.patternImageView.clipsToBounds = true
        self.clipContainer.addSubview(self.patternImageView)

        self.waveLayer.startPoint = CGPoint(x: 0.0, y: 0.5)
        self.waveLayer.endPoint = CGPoint(x: 1.0, y: 0.5)
        self.waveLayer.colors = [
            UIColor.clear.cgColor,
            UIColor.white.withAlphaComponent(0.16).cgColor,
            UIColor.clear.cgColor
        ]
        self.waveLayer.isHidden = true
        self.clipContainer.layer.addSublayer(self.waveLayer)

        self.vinylDiscView.backgroundColor = UIColor(rgb: 0x111114)
        self.vinylDiscView.layer.borderWidth = 2.0
        self.vinylDiscView.layer.borderColor = UIColor(white: 1.0, alpha: 0.25).cgColor
        self.vinylDiscView.isHidden = true
        self.clipContainer.addSubview(self.vinylDiscView)

        self.vinylRingView.layer.borderWidth = 1.0
        self.vinylRingView.layer.borderColor = UIColor(white: 1.0, alpha: 0.22).cgColor
        self.vinylRingView.backgroundColor = .clear
        self.vinylDiscView.addSubview(self.vinylRingView)

        self.artworkGlowView.layer.cornerRadius = 14.0
        self.artworkGlowView.alpha = 0.0
        self.artworkGlowView.isUserInteractionEnabled = false
        self.clipContainer.addSubview(self.artworkGlowView)

        self.artworkContainer.layer.cornerRadius = 11.0
        self.artworkContainer.clipsToBounds = true
        self.clipContainer.addSubview(self.artworkContainer)

        self.artworkPlaceholderIcon.contentMode = .center
        self.artworkContainer.addSubview(self.artworkPlaceholderIcon)

        self.artworkNode.clipsToBounds = true
        self.artworkNode.cornerRadius = 11.0
        self.artworkContainer.addSubview(self.artworkNode.view)

        self.titleLabel.font = Font.semibold(16.0)
        self.titleLabel.numberOfLines = 1
        self.titleLabel.lineBreakMode = .byTruncatingTail
        self.clipContainer.addSubview(self.titleLabel)

        self.artistLabel.font = Font.regular(14.0)
        self.artistLabel.numberOfLines = 1
        self.artistLabel.lineBreakMode = .byTruncatingTail
        self.clipContainer.addSubview(self.artistLabel)

        for bar in self.eqBars {
            bar.layer.cornerRadius = 1.25
            bar.isHidden = true
            self.clipContainer.addSubview(bar)
        }

        let tap = UITapGestureRecognizer(target: self, action: #selector(self.handleTap))
        self.addGestureRecognizer(tap)
        self.isAccessibilityElement = true
        self.accessibilityTraits = .button
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.stopAudioDisplayLink()
        self.emojiFileDisposable?.dispose()
        self.emojiImageDisposable?.dispose()
        self.playerStateDisposable?.dispose()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if self.window == nil {
            self.stopAudioDisplayLink()
        } else if self.activeAnimMode != "none" && !self.activeAnimMode.isEmpty {
            self.startAudioDisplayLinkIfNeeded()
        }
    }

    @objc private func handleTap() {
        UIView.animate(withDuration: 0.1, animations: {
            self.transform = CGAffineTransform(scaleX: 0.98, y: 0.98)
        }, completion: { _ in
            UIView.animate(withDuration: 0.18, delay: 0.0, usingSpringWithDamping: 0.75, initialSpringVelocity: 0.4, options: [], animations: {
                self.transform = .identity
            })
        })
        self.onTap?()
    }

    private func bindPlayerStateIfNeeded(context: AccountContext) {
        if self.playerStateDisposable != nil {
            return
        }
        self.playerStateDisposable = (context.sharedContext.mediaManager.musicMediaPlayerState
        |> deliverOnMainQueue).start(next: { [weak self] stateAndType in
            guard let self else {
                return
            }
            var playing = false
            if let (_, stateOrLoading, _) = stateAndType, case let .state(state) = stateOrLoading {
                switch state.status.status {
                case .playing:
                    playing = true
                case let .buffering(_, whilePlaying, _, _):
                    playing = whilePlaying
                case .paused:
                    playing = false
                }
            }
            if self.isCurrentlyPlaying != playing {
                self.isCurrentlyPlaying = playing
                self.updateAnimationState()
            }
        })
    }

    func update(
        context: AccountContext,
        peer: EnginePeer?,
        file: TelegramMediaFile,
        title: String,
        artist: String,
        style: Style,
        theme: PresentationTheme,
        size: CGSize
    ) {
        self.bindPlayerStateIfNeeded(context: context)

        let isDark = theme.overallDarkAppearance
        let cardBounds = CGRect(origin: .zero, size: size)
        let cornerRadius = CGFloat(max(8.0, min(28.0, GGAppearanceSettings.profileMusicCornerRadius.value)))
        let patternMode = GGAppearanceSettings.profileMusicPattern.value
        let customEmojiText = GGAppearanceSettings.profileMusicCustomEmoji.value
        let patternOpacity = CGFloat(max(20.0, min(150.0, GGAppearanceSettings.profileMusicPatternOpacity.value)) / 100.0)
        let animMode = GGAppearanceSettings.profileMusicAnimation.value

        self.clipContainer.frame = cardBounds
        self.clipContainer.layer.cornerRadius = cornerRadius
        self.lastCardWidth = size.width

        self.titleLabel.text = title
        self.artistLabel.text = artist
        self.accessibilityLabel = "\(title) — \(artist)"

        self.solidBackgroundView.isHidden = true
        self.blurBackgroundView.isHidden = true
        self.gradientLayer.isHidden = true
        self.glassContainer.isHidden = true

        switch style {
        case .telegram:
            self.solidBackgroundView.isHidden = false
            self.solidBackgroundView.frame = cardBounds
            self.solidBackgroundView.backgroundColor = isDark
                ? UIColor(rgb: 0x242528).withAlphaComponent(0.95)
                : theme.list.itemBlocksBackgroundColor.withAlphaComponent(0.96)
            self.clipContainer.layer.borderWidth = 0.5
            self.clipContainer.layer.borderColor = (isDark ? UIColor(white: 1.0, alpha: 0.08) : UIColor(white: 0.0, alpha: 0.06)).cgColor

        case .glass:
            self.glassContainer.isHidden = false
            self.glassContainer.frame = cardBounds
            self.glassContainer.update(size: size, isDark: isDark, transition: .immediate)
            self.glassView.frame = cardBounds
            self.glassView.update(size: size, cornerRadius: cornerRadius, isDark: isDark, tintColor: .init(kind: .panel), isInteractive: true, transition: .immediate)
            self.clipContainer.layer.borderWidth = 0.0

        case .blur:
            self.blurBackgroundView.isHidden = false
            self.blurBackgroundView.effect = UIBlurEffect(style: isDark ? .systemUltraThinMaterialDark : .systemUltraThinMaterialLight)
            self.blurBackgroundView.frame = cardBounds
            self.clipContainer.layer.borderWidth = 0.5
            self.clipContainer.layer.borderColor = (isDark ? UIColor(white: 1.0, alpha: 0.14) : UIColor(white: 0.0, alpha: 0.08)).cgColor

        case .gradient:
            self.gradientLayer.isHidden = false
            self.gradientLayer.frame = cardBounds
            let c1 = ggAppearanceParseColor(GGAppearanceSettings.profileMusicGradientColor1.value).map { UIColor(rgb: $0) }
                ?? theme.list.itemAccentColor.withAlphaComponent(0.88)
            let c2 = ggAppearanceParseColor(GGAppearanceSettings.profileMusicGradientColor2.value).map { UIColor(rgb: $0) }
                ?? (isDark ? UIColor(rgb: 0x1A1B26) : UIColor(rgb: 0xDDE5FF))
            self.gradientLayer.colors = [c1.cgColor, c2.cgColor]
            self.clipContainer.layer.borderWidth = 0.5
            self.clipContainer.layer.borderColor = UIColor(white: 1.0, alpha: 0.16).cgColor
        }

        let isDarkText = !isDark && style != .gradient
        let primaryTextColor: UIColor = isDarkText ? theme.list.itemPrimaryTextColor : .white
        let secondaryTextColor: UIColor = isDarkText ? theme.list.itemSecondaryTextColor : UIColor(white: 1.0, alpha: 0.66)
        self.titleLabel.textColor = primaryTextColor
        self.artistLabel.textColor = secondaryTextColor

        // Resolve custom Telegram gift/pattern icon in "custom" mode, or peer's Premium profile emoji in "auto" mode.
        let targetEmojiId: Int64?
        if patternMode == "custom" {
            let customId = GGAppearanceSettings.profileMusicCustomEmojiId.value
            targetEmojiId = customId != 0 ? customId : nil
        } else if patternMode == "auto", let emojiId = peer?.profileBackgroundEmojiId, emojiId != 0 {
            targetEmojiId = emojiId
        } else {
            targetEmojiId = nil
        }
        self.updatePremiumEmojiIfNeeded(context: context, emojiId: targetEmojiId)

        self.patternImageView.frame = cardBounds
        self.lastPatternArgs = (size: size, isDarkText: isDarkText, mode: patternMode, customEmoji: customEmojiText, opacity: patternOpacity)
        if patternMode == "none" {
            self.patternImageView.isHidden = true
        } else {
            self.patternImageView.isHidden = false
            self.refreshPatternImage()
        }

        let artworkSide: CGFloat = 52.0
        let artworkOrigin = CGPoint(x: 10.0, y: floor((size.height - artworkSide) * 0.5))
        let artworkFrame = CGRect(origin: artworkOrigin, size: CGSize(width: artworkSide, height: artworkSide))
        self.lastCardHeight = size.height
        self.lastArtworkFrame = artworkFrame
        let glowFrame = artworkFrame.insetBy(dx: -4.0, dy: -4.0)
        self.artworkGlowView.bounds = CGRect(origin: .zero, size: glowFrame.size)
        self.artworkGlowView.center = CGPoint(x: glowFrame.midX, y: glowFrame.midY)
        self.artworkGlowView.backgroundColor = theme.list.itemAccentColor
        self.artworkContainer.bounds = CGRect(origin: .zero, size: artworkFrame.size)
        self.artworkContainer.center = CGPoint(x: artworkFrame.midX, y: artworkFrame.midY)
        self.artworkContainer.backgroundColor = isDarkText ? UIColor(white: 0.0, alpha: 0.06) : UIColor(white: 1.0, alpha: 0.1)
        self.artworkPlaceholderIcon.frame = CGRect(origin: .zero, size: artworkFrame.size)
        let noteConfig = UIImage.SymbolConfiguration(pointSize: 20.0, weight: .semibold)
        self.artworkPlaceholderIcon.image = UIImage(systemName: "music.note", withConfiguration: noteConfig)?.withTintColor(secondaryTextColor, renderingMode: .alwaysOriginal)

        let discFrame = artworkFrame.offsetBy(dx: 10.0, dy: 0.0).insetBy(dx: 2.0, dy: 2.0)
        self.vinylDiscView.bounds = CGRect(origin: .zero, size: discFrame.size)
        self.vinylDiscView.center = CGPoint(x: discFrame.midX, y: discFrame.midY)
        self.vinylDiscView.layer.cornerRadius = discFrame.height * 0.5
        let ringSide = discFrame.height * 0.58
        self.vinylRingView.frame = CGRect(x: (discFrame.width - ringSide) * 0.5, y: (discFrame.height - ringSide) * 0.5, width: ringSide, height: ringSide)
        self.vinylRingView.layer.cornerRadius = ringSide * 0.5

        let artworkBounds = CGRect(origin: .zero, size: artworkFrame.size)
        self.artworkNode.frame = artworkBounds
        let makeLayout = self.artworkNode.asyncLayout()
        let applyLayout = makeLayout(TransformImageArguments(
            corners: ImageCorners(radius: 11.0),
            imageSize: artworkFrame.size,
            boundingSize: artworkFrame.size,
            intrinsicInsets: .zero
        ))
        applyLayout()

        if self.currentFileId != file.fileId {
            self.currentFileId = file.fileId
            let fileReference: FileMediaReference
            if let peer, let peerReference = PeerReference(peer._asPeer()) {
                fileReference = .savedMusic(peer: peerReference, media: file)
            } else {
                fileReference = .standalone(media: file)
            }
            var rawTitle = ""
            var rawPerformer = ""
            for attribute in file.attributes {
                if case let .Audio(_, _, audioTitle, performer, _) = attribute {
                    rawTitle = audioTitle ?? ""
                    rawPerformer = performer ?? ""
                    break
                }
            }
            let albumArt = SharedMediaPlaybackAlbumArt(
                thumbnailResource: ExternalMusicAlbumArtResource(file: fileReference, title: rawTitle, performer: rawPerformer, isThumbnail: true),
                fullSizeResource: ExternalMusicAlbumArtResource(file: fileReference, title: rawTitle, performer: rawPerformer, isThumbnail: false)
            )
            self.artworkNode.setSignal(playerAlbumArt(
                engine: context.engine,
                fileReference: fileReference,
                albumArt: albumArt,
                thumbnail: false,
                emptyColor: .clear,
                drawPlaceholderWhenEmpty: false
            ))
        }

        let showEqSlot = animMode == "equalizer" && self.isCurrentlyPlaying
        let eqReserve: CGFloat = showEqSlot ? 34.0 : 0.0
        let textX = artworkFrame.maxX + 12.0
        let textWidth = max(1.0, size.width - textX - 16.0 - eqReserve)
        let titleHeight = ceil(self.titleLabel.font.lineHeight)
        let artistHeight = ceil(self.artistLabel.font.lineHeight)
        let gap: CGFloat = 2.0
        let totalTextHeight = titleHeight + gap + artistHeight
        let textStartY = floor((size.height - totalTextHeight) * 0.5)

        self.titleLabel.frame = CGRect(x: textX, y: textStartY, width: textWidth, height: titleHeight)
        self.artistLabel.frame = CGRect(x: textX, y: textStartY + titleHeight + gap, width: textWidth, height: artistHeight)

        let eqX = size.width - 36.0
        let eqCenterY = size.height * 0.5
        for (i, bar) in self.eqBars.enumerated() {
            bar.backgroundColor = primaryTextColor.withAlphaComponent(0.88)
            bar.frame = CGRect(x: eqX + CGFloat(i) * 4.5, y: eqCenterY - 5.0, width: 2.5, height: 10.0)
        }
        self.waveLayer.frame = CGRect(x: -size.width, y: 0.0, width: size.width, height: size.height)
        self.updateAnimationState()
    }

    private func updatePremiumEmojiIfNeeded(context: AccountContext, emojiId: Int64?) {
        if self.currentEmojiId == emojiId {
            return
        }
        self.currentEmojiId = emojiId
        self.emojiFileDisposable?.dispose()
        self.emojiFileDisposable = nil
        self.emojiImageDisposable?.dispose()
        self.emojiImageDisposable = nil
        self.resolvedEmojiImage = nil

        guard let emojiId else {
            return
        }
        self.emojiFileDisposable = (context.engine.stickers.resolveInlineStickers(fileIds: [emojiId])
        |> deliverOnMainQueue).startStrict(next: { [weak self] files in
            guard let self, self.currentEmojiId == emojiId, let file = files[emojiId] else {
                return
            }
            let fetch = animationCacheFetchFile(
                context: context,
                userLocation: .other,
                userContentType: .sticker,
                resource: .media(media: .standalone(media: file), resource: file.resource),
                type: AnimationCacheAnimationType(file: file),
                keyframeOnly: false,
                customColor: .white
            )
            self.emojiImageDisposable = context.animationRenderer.loadFirstFrameAsImage(
                cache: context.animationCache,
                itemId: file.resource.id.stringRepresentation,
                size: CGSize(width: 64.0, height: 64.0),
                fetch: fetch,
                completion: { [weak self] cgImage in
                    Queue.mainQueue().async {
                        guard let self, self.currentEmojiId == emojiId, let cgImage else {
                            return
                        }
                        self.resolvedEmojiImage = UIImage(cgImage: cgImage)
                        self.currentPatternKey = nil
                        self.refreshPatternImage()
                    }
                }
            )
        })
    }

    private func refreshPatternImage() {
        guard let args = self.lastPatternArgs else {
            return
        }
        let emojiHash = self.resolvedEmojiImage.map { ObjectIdentifier($0).hashValue } ?? 0
        let key = "\(Int(args.size.width))x\(Int(args.size.height))|\(args.isDarkText)|\(args.mode)|\(args.customEmoji)|\(Int(args.opacity * 100))|\(emojiHash)"
        if key == self.currentPatternKey {
            return
        }
        self.currentPatternKey = key
        self.patternImageView.image = GGProfileMusicCardView.makePattern(
            size: args.size,
            isDarkText: args.isDarkText,
            mode: args.mode,
            customEmoji: args.customEmoji,
            premiumEmojiImage: self.resolvedEmojiImage,
            opacityMultiplier: args.opacity
        )
    }

    private func startAudioDisplayLinkIfNeeded() {
        guard self.audioDisplayLink == nil, self.window != nil else {
            return
        }
        if !self.isObservingAudioMeter {
            self.isObservingAudioMeter = true
            GGAudioMeter.shared.beginObserving()
        }
        let fps: SharedDisplayLinkDriver.FramesPerSecond = ProcessInfo.processInfo.isLowPowerModeEnabled ? .fps(20) : .fps(30)
        self.audioDisplayLink = SharedDisplayLinkDriver.shared.add(framesPerSecond: fps, { [weak self] dt in
            self?.tickAudioReactive(Double(dt))
        })
    }

    private func stopAudioDisplayLink() {
        self.audioDisplayLink?.invalidate()
        self.audioDisplayLink = nil
        if self.isObservingAudioMeter {
            self.isObservingAudioMeter = false
            GGAudioMeter.shared.endObserving()
        }
    }

    private func updateAnimationState() {
        let desired = self.isCurrentlyPlaying ? GGAppearanceSettings.profileMusicAnimation.value : "none"
        if desired == self.activeAnimMode {
            if desired != "none" {
                self.startAudioDisplayLinkIfNeeded()
            }
            return
        }
        self.stopAudioDisplayLink()
        self.artworkContainer.transform = .identity
        self.artworkGlowView.alpha = 0.0
        self.vinylDiscView.transform = .identity
        self.vinylDiscView.isHidden = true
        self.waveLayer.isHidden = true
        for bar in self.eqBars {
            bar.isHidden = true
        }
        self.activeAnimMode = desired

        switch desired {
        case "equalizer":
            for bar in self.eqBars {
                bar.isHidden = false
            }
            self.startAudioDisplayLinkIfNeeded()
        case "pulse":
            self.startAudioDisplayLinkIfNeeded()
        case "vinyl":
            self.vinylDiscView.isHidden = false
            self.startAudioDisplayLinkIfNeeded()
        case "wave":
            self.waveLayer.isHidden = false
            self.startAudioDisplayLinkIfNeeded()
        default:
            break
        }
    }

    private func tickAudioReactive(_ rawDt: Double) {
        let dt = min(max(0.001, rawDt), 0.05)
        self.fallbackPhase += dt
        let live = GGAudioMeter.shared.sample()

        let rawBands: [CGFloat]
        let rawLevel: CGFloat
        let rawBass: CGFloat
        let rawBeat: CGFloat
        if live.isActive {
            rawBands = live.bands.map { CGFloat($0) }
            rawLevel = CGFloat(live.level)
            rawBass = CGFloat(live.bass)
            rawBeat = CGFloat(live.beat)
        } else {
            let t = self.fallbackPhase
            rawBands = [
                CGFloat(0.18 + 0.14 * (0.5 + 0.5 * sin(t * 5.0))),
                CGFloat(0.16 + 0.14 * (0.5 + 0.5 * sin(t * 6.2 + 0.8))),
                CGFloat(0.18 + 0.16 * (0.5 + 0.5 * sin(t * 7.1 + 1.6))),
                CGFloat(0.15 + 0.13 * (0.5 + 0.5 * sin(t * 8.0 + 2.3))),
                CGFloat(0.14 + 0.12 * (0.5 + 0.5 * sin(t * 8.9 + 3.1)))
            ]
            rawBass = rawBands[0]
            rawBeat = 0.0
            rawLevel = 0.22
        }

        let attack = min(1.0, CGFloat(dt) * 30.0)
        let release = min(1.0, CGFloat(dt) * 10.0)
        for i in 0 ..< min(self.smoothedBands.count, rawBands.count) {
            let target = rawBands[i]
            let rate = target > self.smoothedBands[i] ? attack : release
            self.smoothedBands[i] += (target - self.smoothedBands[i]) * rate
        }
        self.smoothedBass += (rawBass - self.smoothedBass) * (rawBass > self.smoothedBass ? attack : release)
        self.smoothedBeat += (rawBeat - self.smoothedBeat) * (rawBeat > self.smoothedBeat ? attack : release)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        switch self.activeAnimMode {
        case "equalizer":
            let eqX = self.lastCardWidth - 36.0
            let eqCenterY = self.lastCardHeight * 0.5
            for (i, bar) in self.eqBars.enumerated() {
                let amp = i < self.smoothedBands.count ? self.smoothedBands[i] : 0.18
                let h = 4.0 + amp * 19.0
                bar.frame = CGRect(x: eqX + CGFloat(i) * 4.5, y: eqCenterY - h * 0.5, width: 2.5, height: h)
                bar.alpha = 0.62 + 0.38 * amp
            }
        case "pulse":
            let scale = 0.96 + 0.11 * self.smoothedBass + 0.05 * self.smoothedBeat
            self.artworkContainer.transform = CGAffineTransform(scaleX: scale, y: scale)
            self.artworkGlowView.transform = CGAffineTransform(scaleX: 0.98 + 0.14 * self.smoothedBass, y: 0.98 + 0.14 * self.smoothedBass)
            self.artworkGlowView.alpha = min(0.45, 0.06 + 0.34 * self.smoothedBass + 0.20 * self.smoothedBeat)
        case "vinyl":
            self.vinylAngle += CGFloat(dt) * (1.8 + 3.4 * rawLevel + 2.2 * self.smoothedBeat)
            if self.vinylAngle > CGFloat.pi * 2.0 {
                self.vinylAngle -= CGFloat.pi * 2.0
            }
            let nudgeX = 10.0 + 3.0 * self.smoothedBass
            let discFrame = self.lastArtworkFrame.offsetBy(dx: nudgeX, dy: 0.0).insetBy(dx: 2.0, dy: 2.0)
            self.vinylDiscView.center = CGPoint(x: discFrame.midX, y: discFrame.midY)
            self.vinylDiscView.transform = CGAffineTransform(rotationAngle: self.vinylAngle)
            self.vinylDiscView.layer.borderColor = UIColor(white: 1.0, alpha: 0.22 + 0.38 * self.smoothedBeat).cgColor
        case "wave":
            let width = max(100.0, self.lastCardWidth)
            self.wavePhase += CGFloat(dt) * (0.40 + 0.78 * rawLevel)
            if self.wavePhase > 1.0 {
                self.wavePhase -= 1.0
            }
            let posX = -width * 0.5 + self.wavePhase * (width * 2.0)
            self.waveLayer.position = CGPoint(x: posX, y: self.lastCardHeight * 0.5)
            self.waveLayer.opacity = Float(0.26 + 0.74 * max(rawLevel, self.smoothedBeat))
        default:
            break
        }
        CATransaction.commit()
    }

    private static func makePattern(
        size: CGSize,
        isDarkText: Bool,
        mode: String,
        customEmoji: String,
        premiumEmojiImage: UIImage?,
        opacityMultiplier: CGFloat
    ) -> UIImage? {
        guard size.width > 1.0, size.height > 1.0 else {
            return nil
        }
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { context in
            let cg = context.cgContext
            let startX = size.width * 0.44
            let stepX: CGFloat = 34.0
            let stepY: CGFloat = 28.0
            let symbolConfig = UIImage.SymbolConfiguration(pointSize: 15.0, weight: .regular)
            let planeImage = UIImage(systemName: "paperplane.fill", withConfiguration: symbolConfig)
            let useIconImage = (mode == "auto" || mode == "custom") && premiumEmojiImage != nil
            let useCustomText = mode == "custom" && premiumEmojiImage == nil && !customEmoji.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

            var row = 0
            var y: CGFloat = 2.0
            while y < size.height + 14.0 {
                let rowOffset: CGFloat = (row % 2 == 0) ? 0.0 : stepX * 0.5
                var x = startX + rowOffset
                while x < size.width + 14.0 {
                    let progress = max(0.0, min(1.0, (x - startX) / max(1.0, size.width - startX)))
                    let baseAlpha: CGFloat = isDarkText ? 0.11 : 0.13
                    let alpha = max(0.0, min(0.65, baseAlpha * progress * opacityMultiplier))
                    cg.saveGState()
                    cg.translateBy(x: x, y: y)
                    cg.rotate(by: -0.12)
                    if useIconImage, let emojiImg = premiumEmojiImage {
                        let tint = isDarkText ? UIColor.black : UIColor.white
                        let tinted = generateTintedImage(image: emojiImg, color: tint) ?? emojiImg
                        tinted.draw(in: CGRect(x: -9.0, y: -9.0, width: 18.0, height: 18.0), blendMode: .normal, alpha: min(1.0, alpha * 1.45))
                    } else if useCustomText {
                        cg.setAlpha(min(1.0, alpha * 2.2))
                        let attr: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 15.0)]
                        (customEmoji as NSString).draw(in: CGRect(x: -9.0, y: -9.0, width: 20.0, height: 20.0), withAttributes: attr)
                    } else if let plane = planeImage {
                        let color = (isDarkText ? UIColor.black : UIColor.white).withAlphaComponent(alpha)
                        plane.withTintColor(color, renderingMode: .alwaysOriginal).draw(in: CGRect(x: -8.0, y: -8.0, width: 16.0, height: 16.0))
                    }
                    cg.restoreGState()
                    x += stepX
                }
                y += stepY
                row += 1
            }
        }
    }
}
