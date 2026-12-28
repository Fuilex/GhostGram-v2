import Foundation
import UIKit
import Display
import SwiftSignalKit
import ComponentFlow
import TelegramCore
import TelegramPresentationData
import AccountContext
import GlassBackgroundComponent
import WallpaperBackgroundNode
import EmojiTextAttachmentView
import GGCore
import GGSettingsUI
import GGAppearanceSettings

/// Live preview of the profile music card inside «Оформление -> Плеер в профиле».
final class GGProfileMusicPreviewView: UIView, GGMenuPreviewView {
    private var wallpaperNode: WallpaperBackgroundNode?
    private var lastWallpaper: TelegramWallpaper?

    private let compactPill = UIView()
    private let compactLabel = UILabel()

    private let cardContainer = UIView()
    private let solidBg = UIView()
    private let blurBg = UIVisualEffectView(effect: nil)
    private let gradientLayer = CAGradientLayer()
    private let glassContainer = GlassBackgroundContainerView()
    private let glassView = GlassBackgroundView()
    private let patternImageView = UIImageView()
    private let waveLayer = CAGradientLayer()

    private let vinylDisc = UIView()
    private let vinylRing = UIView()
    private let artworkGlow = UIView()
    private let artworkView = UIView()
    private let artworkIcon = UIImageView()
    private let titleLabel = UILabel()
    private let artistLabel = UILabel()
    private let eqBars: [UIView] = [UIView(), UIView(), UIView(), UIView(), UIView()]

    private var patternCacheKey: String?
    private var currentEmojiId: Int64?
    private var resolvedEmojiImage: UIImage?
    private var emojiFileDisposable: Disposable?
    private var emojiImageDisposable: Disposable?
    private var lastPatternArgs: (size: CGSize, isDarkText: Bool, mode: String, customEmoji: String, opacity: CGFloat)?

    private var currentAnimationMode: String = ""
    private var lastAnimatedWidth: CGFloat = 0.0
    private var lastCardHeight: CGFloat = 72.0
    private var lastArtworkFrame: CGRect = .zero
    private var lastContext: GGMenuContext?
    private var animDisplayLink: SharedDisplayLinkDriver.Link?
    private var isObservingAudioMeter = false
    private var animPhase: Double = 0.0
    private var vinylAngle: CGFloat = 0.0
    private var wavePhase: CGFloat = 0.0
    private var smoothedBands: [CGFloat] = [0.2, 0.3, 0.4, 0.3, 0.2]
    private var smoothedBass: CGFloat = 0.0
    private var smoothedBeat: CGFloat = 0.0

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.clipsToBounds = true

        self.compactPill.layer.cornerRadius = 13.0
        self.compactPill.clipsToBounds = true
        self.addSubview(self.compactPill)

        self.compactLabel.font = Font.semibold(12.0)
        self.compactLabel.textAlignment = .center
        self.compactLabel.text = "♪  Take My Time/Rifles — BRMC"
        self.compactPill.addSubview(self.compactLabel)

        self.cardContainer.clipsToBounds = true
        self.addSubview(self.cardContainer)

        self.solidBg.clipsToBounds = true
        self.cardContainer.addSubview(self.solidBg)

        self.blurBg.clipsToBounds = true
        self.cardContainer.addSubview(self.blurBg)

        self.gradientLayer.startPoint = CGPoint(x: 0.0, y: 0.0)
        self.gradientLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        self.cardContainer.layer.addSublayer(self.gradientLayer)

        self.glassContainer.isUserInteractionEnabled = false
        self.cardContainer.addSubview(self.glassContainer)
        self.glassContainer.contentView.addSubview(self.glassView)

        self.patternImageView.contentMode = .scaleAspectFill
        self.patternImageView.clipsToBounds = true
        self.cardContainer.addSubview(self.patternImageView)

        self.waveLayer.startPoint = CGPoint(x: 0.0, y: 0.5)
        self.waveLayer.endPoint = CGPoint(x: 1.0, y: 0.5)
        self.waveLayer.colors = [
            UIColor.clear.cgColor,
            UIColor.white.withAlphaComponent(0.16).cgColor,
            UIColor.clear.cgColor
        ]
        self.cardContainer.layer.addSublayer(self.waveLayer)

        self.vinylDisc.layer.borderWidth = 2.0
        self.vinylDisc.isHidden = true
        self.cardContainer.addSubview(self.vinylDisc)

        self.vinylRing.layer.borderWidth = 1.0
        self.vinylRing.layer.borderColor = UIColor(white: 1.0, alpha: 0.22).cgColor
        self.vinylRing.backgroundColor = .clear
        self.vinylDisc.addSubview(self.vinylRing)

        self.artworkGlow.layer.cornerRadius = 14.0
        self.artworkGlow.alpha = 0.0
        self.artworkGlow.isUserInteractionEnabled = false
        self.cardContainer.addSubview(self.artworkGlow)

        self.artworkView.layer.cornerRadius = 11.0
        self.artworkView.clipsToBounds = true
        self.cardContainer.addSubview(self.artworkView)

        self.artworkIcon.contentMode = .center
        self.artworkView.addSubview(self.artworkIcon)

        self.titleLabel.text = "Take My Time/Rifles"
        self.titleLabel.font = Font.semibold(15.5)
        self.cardContainer.addSubview(self.titleLabel)

        self.artistLabel.text = "Black Rebel Motorcycle Club"
        self.artistLabel.font = Font.regular(13.5)
        self.cardContainer.addSubview(self.artistLabel)

        for bar in self.eqBars {
            bar.layer.cornerRadius = 1.25
            self.cardContainer.addSubview(bar)
        }
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    deinit {
        self.stopAnimDisplayLink()
        self.emojiFileDisposable?.dispose()
        self.emojiImageDisposable?.dispose()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if self.window == nil {
            self.stopAnimDisplayLink()
        } else if !self.currentAnimationMode.isEmpty && self.currentAnimationMode != "none" {
            self.startAnimDisplayLinkIfNeeded()
        }
    }

    func update(context: GGMenuContext) {
        self.lastContext = context
        self.applyLayout(context: context)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if let context = self.lastContext {
            self.applyLayout(context: context)
        }
    }

    private func applyLayout(context: GGMenuContext) {
        guard self.bounds.width > 10.0, self.bounds.height > 10.0 else {
            return
        }
        let presentationData = context.presentationData
        let theme = presentationData.theme
        let isDark = theme.overallDarkAppearance

        let wpNode: WallpaperBackgroundNode
        if let existing = self.wallpaperNode {
            wpNode = existing
        } else {
            wpNode = createWallpaperBackgroundNode(context: context.context, forChatDisplay: false)
            wpNode.isUserInteractionEnabled = false
            self.insertSubview(wpNode.view, at: 0)
            self.wallpaperNode = wpNode
        }
        if self.lastWallpaper != presentationData.chatWallpaper {
            self.lastWallpaper = presentationData.chatWallpaper
            wpNode.update(wallpaper: presentationData.chatWallpaper, animated: false)
            wpNode.updateBubbleTheme(bubbleTheme: theme, bubbleCorners: presentationData.chatBubbleCorners)
        }
        let wpFrame = CGRect(x: 0.0, y: -120.0, width: self.bounds.width, height: self.bounds.height + 240.0)
        if wpNode.frame != wpFrame {
            wpNode.frame = wpFrame
            wpNode.updateLayout(size: wpFrame.size, displayMode: .aspectFill, transition: .immediate)
        }

        let display = GGAppearanceSettings.profileMusicDisplay.value
        let isLarge = display == "large"
        self.compactPill.isHidden = isLarge
        self.cardContainer.isHidden = !isLarge

        let bounds = self.bounds
        let cardSideInset: CGFloat = 16.0
        let cardWidth = max(100.0, bounds.width - cardSideInset * 2.0)

        if !isLarge {
            let pillSize = CGSize(width: min(cardWidth, 240.0), height: 26.0)
            self.compactPill.frame = CGRect(
                x: floor((bounds.width - pillSize.width) * 0.5),
                y: floor((bounds.height - pillSize.height) * 0.5),
                width: pillSize.width,
                height: pillSize.height
            )
            self.compactPill.backgroundColor = isDark ? UIColor(white: 0.14, alpha: 0.9) : UIColor(white: 1.0, alpha: 0.9)
            self.compactLabel.textColor = isDark ? .white : theme.list.itemAccentColor
            self.compactLabel.frame = self.compactPill.bounds.insetBy(dx: 10.0, dy: 0.0)
            self.stopAnimations()
            return
        }

        let cardHeight: CGFloat = 72.0
        let cardFrame = CGRect(
            x: cardSideInset,
            y: floor((bounds.height - cardHeight) * 0.5),
            width: cardWidth,
            height: cardHeight
        )
        let cornerRadius = CGFloat(context.draftValue(forKey: GGAppearanceSettings.profileMusicCornerRadius.key) ?? GGAppearanceSettings.profileMusicCornerRadius.value)
        let patternOpacity = (context.draftValue(forKey: GGAppearanceSettings.profileMusicPatternOpacity.key) ?? GGAppearanceSettings.profileMusicPatternOpacity.value) / 100.0
        let cardStyle = GGAppearanceSettings.profileMusicCardStyle.value
        let patternMode = GGAppearanceSettings.profileMusicPattern.value
        let customEmoji = GGAppearanceSettings.profileMusicCustomEmoji.value
        let grad1Hex = GGAppearanceSettings.profileMusicGradientColor1.value
        let grad2Hex = GGAppearanceSettings.profileMusicGradientColor2.value
        let animMode = GGAppearanceSettings.profileMusicAnimation.value

        self.cardContainer.frame = cardFrame
        self.cardContainer.layer.cornerRadius = cornerRadius
        let innerBounds = CGRect(origin: .zero, size: cardFrame.size)

        self.solidBg.isHidden = true
        self.blurBg.isHidden = true
        self.gradientLayer.isHidden = true
        self.glassContainer.isHidden = true

        switch cardStyle {
        case "glass":
            self.glassContainer.isHidden = false
            self.glassContainer.frame = innerBounds
            self.glassContainer.update(size: innerBounds.size, isDark: isDark, transition: .immediate)
            self.glassView.frame = innerBounds
            self.glassView.update(size: innerBounds.size, cornerRadius: cornerRadius, isDark: isDark, tintColor: .init(kind: .panel), isInteractive: false, transition: .immediate)
        case "blur":
            self.blurBg.isHidden = false
            self.blurBg.effect = UIBlurEffect(style: isDark ? .systemUltraThinMaterialDark : .systemUltraThinMaterialLight)
            self.blurBg.frame = innerBounds
            self.cardContainer.layer.borderWidth = 0.5
            self.cardContainer.layer.borderColor = (isDark ? UIColor(white: 1.0, alpha: 0.14) : UIColor(white: 0.0, alpha: 0.08)).cgColor
        case "gradient":
            self.gradientLayer.isHidden = false
            self.gradientLayer.frame = innerBounds
            let c1 = ggAppearanceParseColor(grad1Hex).map { UIColor(rgb: $0) } ?? theme.list.itemAccentColor.withAlphaComponent(0.85)
            let c2 = ggAppearanceParseColor(grad2Hex).map { UIColor(rgb: $0) } ?? (isDark ? UIColor(rgb: 0x1A1B26) : UIColor(rgb: 0xDDE5FF))
            self.gradientLayer.colors = [c1.cgColor, c2.cgColor]
            self.cardContainer.layer.borderWidth = 0.5
            self.cardContainer.layer.borderColor = UIColor(white: 1.0, alpha: 0.16).cgColor
        default:
            self.solidBg.isHidden = false
            self.solidBg.frame = innerBounds
            self.solidBg.backgroundColor = isDark
                ? UIColor(rgb: 0x242528).withAlphaComponent(0.95)
                : theme.list.itemBlocksBackgroundColor.withAlphaComponent(0.96)
            self.cardContainer.layer.borderWidth = 0.5
            self.cardContainer.layer.borderColor = (isDark ? UIColor(white: 1.0, alpha: 0.08) : UIColor(white: 0.0, alpha: 0.06)).cgColor
        }
        if cardStyle == "glass" {
            self.cardContainer.layer.borderWidth = 0.0
        }

        let isDarkText = !isDark && cardStyle != "gradient"
        let primaryColor: UIColor = isDarkText ? theme.list.itemPrimaryTextColor : .white
        let secondaryColor: UIColor = isDarkText ? theme.list.itemSecondaryTextColor : UIColor(white: 1.0, alpha: 0.68)

        self.patternImageView.frame = innerBounds
        let customIconId = GGAppearanceSettings.profileMusicCustomEmojiId.value
        let targetEmojiId: Int64? = (patternMode == "custom" && customIconId != 0) ? customIconId : nil
        self.updateCustomEmojiIfNeeded(context: context.context, emojiId: targetEmojiId)
        self.lastPatternArgs = (size: innerBounds.size, isDarkText: isDarkText, mode: patternMode, customEmoji: customEmoji, opacity: CGFloat(patternOpacity))
        if patternMode == "none" {
            self.patternImageView.isHidden = true
        } else {
            self.patternImageView.isHidden = false
            self.refreshPatternImage()
        }

        let artworkSide: CGFloat = 52.0
        let artworkFrame = CGRect(x: 10.0, y: floor((cardHeight - artworkSide) * 0.5), width: artworkSide, height: artworkSide)
        self.lastArtworkFrame = artworkFrame
        self.lastCardHeight = cardHeight
        let glowFrame = artworkFrame.insetBy(dx: -4.0, dy: -4.0)
        self.artworkGlow.bounds = CGRect(origin: .zero, size: glowFrame.size)
        self.artworkGlow.center = CGPoint(x: glowFrame.midX, y: glowFrame.midY)
        self.artworkGlow.backgroundColor = theme.list.itemAccentColor
        self.artworkView.bounds = CGRect(origin: .zero, size: artworkFrame.size)
        self.artworkView.center = CGPoint(x: artworkFrame.midX, y: artworkFrame.midY)
        self.artworkView.backgroundColor = isDarkText ? UIColor(white: 0.0, alpha: 0.08) : UIColor(white: 1.0, alpha: 0.14)
        self.artworkIcon.frame = CGRect(origin: .zero, size: artworkFrame.size)
        let sym = UIImage.SymbolConfiguration(pointSize: 22.0, weight: .semibold)
        self.artworkIcon.image = UIImage(systemName: "music.note", withConfiguration: sym)?.withTintColor(primaryColor, renderingMode: .alwaysOriginal)

        let discFrame = artworkFrame.offsetBy(dx: 10.0, dy: 0.0).insetBy(dx: 2.0, dy: 2.0)
        self.vinylDisc.bounds = CGRect(origin: .zero, size: discFrame.size)
        self.vinylDisc.center = CGPoint(x: discFrame.midX, y: discFrame.midY)
        self.vinylDisc.layer.cornerRadius = discFrame.height * 0.5
        self.vinylDisc.backgroundColor = UIColor(rgb: 0x111114)
        self.vinylDisc.layer.borderColor = UIColor(white: 1.0, alpha: 0.25).cgColor
        let innerRingSide = discFrame.height * 0.58
        self.vinylRing.frame = CGRect(x: (discFrame.width - innerRingSide) * 0.5, y: (discFrame.height - innerRingSide) * 0.5, width: innerRingSide, height: innerRingSide)
        self.vinylRing.layer.cornerRadius = innerRingSide * 0.5

        let eqReserve: CGFloat = animMode == "equalizer" ? 34.0 : 0.0
        let textX = artworkFrame.maxX + 12.0
        let textWidth = max(10.0, innerBounds.width - textX - 16.0 - eqReserve)
        let titleH = ceil(self.titleLabel.font.lineHeight)
        let artistH = ceil(self.artistLabel.font.lineHeight)
        let startY = floor((cardHeight - (titleH + 2.0 + artistH)) * 0.5)
        self.titleLabel.textColor = primaryColor
        self.artistLabel.textColor = secondaryColor
        self.titleLabel.frame = CGRect(x: textX, y: startY, width: textWidth, height: titleH)
        self.artistLabel.frame = CGRect(x: textX, y: startY + titleH + 2.0, width: textWidth, height: artistH)

        let eqX = innerBounds.width - 36.0
        let eqCenterY = cardHeight * 0.5
        for (i, bar) in self.eqBars.enumerated() {
            bar.backgroundColor = primaryColor.withAlphaComponent(0.88)
            bar.frame = CGRect(x: eqX + CGFloat(i) * 4.5, y: eqCenterY - 5.0, width: 2.5, height: 10.0)
        }
        self.waveLayer.frame = CGRect(x: -innerBounds.width, y: 0.0, width: innerBounds.width, height: innerBounds.height)

        self.applyPreviewAnimation(mode: animMode, cardWidth: innerBounds.width)
    }

    private func updateCustomEmojiIfNeeded(context: AccountContext, emojiId: Int64?) {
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
                        self.patternCacheKey = nil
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
        if key == self.patternCacheKey {
            return
        }
        self.patternCacheKey = key
        self.patternImageView.image = GGProfileMusicPreviewView.renderPattern(
            size: args.size,
            isDarkText: args.isDarkText,
            mode: args.mode,
            customEmoji: args.customEmoji,
            iconImage: self.resolvedEmojiImage,
            opacityMultiplier: args.opacity
        )
    }

    private func stopAnimations() {
        self.stopAnimDisplayLink()
        self.artworkView.transform = .identity
        self.artworkGlow.alpha = 0.0
        self.vinylDisc.transform = .identity
        self.vinylDisc.isHidden = true
        self.waveLayer.isHidden = true
        for bar in self.eqBars {
            bar.isHidden = true
        }
        self.currentAnimationMode = ""
    }

    private func startAnimDisplayLinkIfNeeded() {
        guard self.animDisplayLink == nil, self.window != nil else {
            return
        }
        if !self.isObservingAudioMeter {
            self.isObservingAudioMeter = true
            GGAudioMeter.shared.beginObserving()
        }
        let fps: SharedDisplayLinkDriver.FramesPerSecond = ProcessInfo.processInfo.isLowPowerModeEnabled ? .fps(20) : .fps(30)
        self.animDisplayLink = SharedDisplayLinkDriver.shared.add(framesPerSecond: fps, { [weak self] dt in
            self?.tickAudioReactive(Double(dt))
        })
    }

    private func stopAnimDisplayLink() {
        self.animDisplayLink?.invalidate()
        self.animDisplayLink = nil
        if self.isObservingAudioMeter {
            self.isObservingAudioMeter = false
            GGAudioMeter.shared.endObserving()
        }
    }

    private func applyPreviewAnimation(mode: String, cardWidth: CGFloat) {
        self.lastAnimatedWidth = cardWidth
        if self.currentAnimationMode == mode {
            if mode != "none" && !mode.isEmpty {
                self.startAnimDisplayLinkIfNeeded()
            }
            return
        }
        self.stopAnimations()
        self.currentAnimationMode = mode

        switch mode {
        case "equalizer":
            for bar in self.eqBars {
                bar.isHidden = false
            }
            self.startAnimDisplayLinkIfNeeded()
        case "pulse":
            self.startAnimDisplayLinkIfNeeded()
        case "vinyl":
            self.vinylDisc.isHidden = false
            self.startAnimDisplayLinkIfNeeded()
        case "wave":
            self.waveLayer.isHidden = false
            self.startAnimDisplayLinkIfNeeded()
        default:
            break
        }
    }

    private func tickAudioReactive(_ rawDt: Double) {
        let dt = min(max(0.001, rawDt), 0.05)
        self.animPhase += dt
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
            // Rhythmic synthetic demo pulse while browsing Settings with no track playing.
            let t = self.animPhase
            let kick = pow(max(0.0, sin(t * 6.2)), 4.0)
            let groove = 0.5 + 0.5 * sin(t * 3.1)
            rawBands = [
                CGFloat(min(1.0, 0.25 + 0.72 * kick)),
                CGFloat(min(1.0, 0.22 + 0.55 * (0.5 + 0.5 * sin(t * 7.8 + 0.7)))),
                CGFloat(min(1.0, 0.20 + 0.62 * (0.5 + 0.5 * sin(t * 9.4 + 1.5)))),
                CGFloat(min(1.0, 0.18 + 0.52 * (0.5 + 0.5 * sin(t * 11.2 + 2.4)))),
                CGFloat(min(1.0, 0.16 + 0.45 * groove * (0.5 + 0.5 * sin(t * 13.5 + 0.3))))
            ]
            rawBass = rawBands[0]
            rawBeat = CGFloat(kick)
            rawLevel = (rawBands[0] + rawBands[1] + rawBands[2] + rawBands[3] + rawBands[4]) * 0.2
        }

        let attack = min(1.0, CGFloat(dt) * 28.0)
        let release = min(1.0, CGFloat(dt) * 9.5)
        for i in 0 ..< min(self.smoothedBands.count, rawBands.count) {
            let target = rawBands[i]
            let rate = target > self.smoothedBands[i] ? attack : release
            self.smoothedBands[i] += (target - self.smoothedBands[i]) * rate
        }
        self.smoothedBass += (rawBass - self.smoothedBass) * (rawBass > self.smoothedBass ? attack : release)
        self.smoothedBeat += (rawBeat - self.smoothedBeat) * (rawBeat > self.smoothedBeat ? attack : release)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        switch self.currentAnimationMode {
        case "equalizer":
            let eqX = self.lastAnimatedWidth - 36.0
            let eqCenterY = self.lastCardHeight * 0.5
            for (i, bar) in self.eqBars.enumerated() {
                let amp = i < self.smoothedBands.count ? self.smoothedBands[i] : 0.2
                let h = 4.0 + amp * 19.0
                bar.frame = CGRect(x: eqX + CGFloat(i) * 4.5, y: eqCenterY - h * 0.5, width: 2.5, height: h)
                bar.alpha = 0.62 + 0.38 * amp
            }
        case "pulse":
            let scale = 0.96 + 0.10 * self.smoothedBass + 0.05 * self.smoothedBeat
            self.artworkView.transform = CGAffineTransform(scaleX: scale, y: scale)
            self.artworkGlow.transform = CGAffineTransform(scaleX: 0.98 + 0.14 * self.smoothedBass, y: 0.98 + 0.14 * self.smoothedBass)
            self.artworkGlow.alpha = min(0.45, 0.08 + 0.34 * self.smoothedBass + 0.18 * self.smoothedBeat)
        case "vinyl":
            self.vinylAngle += CGFloat(dt) * (1.8 + 3.2 * rawLevel + 2.0 * self.smoothedBeat)
            if self.vinylAngle > CGFloat.pi * 2.0 {
                self.vinylAngle -= CGFloat.pi * 2.0
            }
            let nudgeX = 10.0 + 3.0 * self.smoothedBass
            let discFrame = self.lastArtworkFrame.offsetBy(dx: nudgeX, dy: 0.0).insetBy(dx: 2.0, dy: 2.0)
            self.vinylDisc.center = CGPoint(x: discFrame.midX, y: discFrame.midY)
            self.vinylDisc.transform = CGAffineTransform(rotationAngle: self.vinylAngle)
            self.vinylDisc.layer.borderColor = UIColor(white: 1.0, alpha: 0.22 + 0.38 * self.smoothedBeat).cgColor
        case "wave":
            let width = max(100.0, self.lastAnimatedWidth)
            self.wavePhase += CGFloat(dt) * (0.42 + 0.72 * rawLevel)
            if self.wavePhase > 1.0 {
                self.wavePhase -= 1.0
            }
            let posX = -width * 0.5 + self.wavePhase * (width * 2.0)
            self.waveLayer.position = CGPoint(x: posX, y: self.lastCardHeight * 0.5)
            self.waveLayer.opacity = Float(0.28 + 0.72 * max(rawLevel, self.smoothedBeat))
        default:
            break
        }
        CATransaction.commit()
    }

    private static func renderPattern(size: CGSize, isDarkText: Bool, mode: String, customEmoji: String, iconImage: UIImage?, opacityMultiplier: CGFloat) -> UIImage? {
        guard size.width > 1.0, size.height > 1.0 else {
            return nil
        }
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { context in
            let cg = context.cgContext
            let startX = size.width * 0.44
            let stepX: CGFloat = 34.0
            let stepY: CGFloat = 28.0
            let useIcon = mode == "custom" && iconImage != nil
            let useEmoji = mode == "custom" && iconImage == nil && !customEmoji.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let planeConfig = UIImage.SymbolConfiguration(pointSize: 15.0, weight: .regular)
            let planeImage = UIImage(systemName: "paperplane.fill", withConfiguration: planeConfig)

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
                    if useIcon, let iconImage {
                        let tint = isDarkText ? UIColor.black : UIColor.white
                        let tinted = generateTintedImage(image: iconImage, color: tint) ?? iconImage
                        tinted.draw(in: CGRect(x: -9.0, y: -9.0, width: 18.0, height: 18.0), blendMode: .normal, alpha: min(1.0, alpha * 1.45))
                    } else if useEmoji {
                        let attr: [NSAttributedString.Key: Any] = [
                            .font: UIFont.systemFont(ofSize: 15.0)
                        ]
                        cg.setAlpha(min(1.0, alpha * 2.2))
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
