import Foundation
import UIKit
import Display
import ComponentFlow
import TelegramCore
import TelegramPresentationData
import GlassBackgroundComponent
import WallpaperBackgroundNode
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
    private let artworkView = UIView()
    private let artworkIcon = UIImageView()
    private let titleLabel = UILabel()
    private let artistLabel = UILabel()
    private let eqBars: [UIView] = [UIView(), UIView(), UIView()]

    private var patternCacheKey: String?
    private var currentAnimationMode: String = ""
    private var lastAnimatedWidth: CGFloat = 0.0
    private var lastContext: GGMenuContext?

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
            bar.layer.cornerRadius = 1.5
            self.cardContainer.addSubview(bar)
        }
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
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
        if patternMode == "none" {
            self.patternImageView.isHidden = true
        } else {
            self.patternImageView.isHidden = false
            let key = "\(Int(innerBounds.width))x\(Int(innerBounds.height))|\(isDarkText)|\(patternMode)|\(customEmoji)|\(Int(patternOpacity * 100))"
            if key != self.patternCacheKey {
                self.patternCacheKey = key
                self.patternImageView.image = GGProfileMusicPreviewView.renderPattern(
                    size: innerBounds.size,
                    isDarkText: isDarkText,
                    mode: patternMode,
                    customEmoji: customEmoji,
                    opacityMultiplier: CGFloat(patternOpacity)
                )
            }
        }

        let artworkSide: CGFloat = 52.0
        let artworkFrame = CGRect(x: 10.0, y: floor((cardHeight - artworkSide) * 0.5), width: artworkSide, height: artworkSide)
        self.artworkView.frame = artworkFrame
        self.artworkView.backgroundColor = isDarkText ? UIColor(white: 0.0, alpha: 0.08) : UIColor(white: 1.0, alpha: 0.14)
        self.artworkIcon.frame = CGRect(origin: .zero, size: artworkFrame.size)
        let sym = UIImage.SymbolConfiguration(pointSize: 22.0, weight: .semibold)
        self.artworkIcon.image = UIImage(systemName: "music.note", withConfiguration: sym)?.withTintColor(primaryColor, renderingMode: .alwaysOriginal)

        self.vinylDisc.frame = artworkFrame.offsetBy(dx: 8.0, dy: 0.0).insetBy(dx: 2.0, dy: 2.0)
        self.vinylDisc.layer.cornerRadius = self.vinylDisc.bounds.height * 0.5
        self.vinylDisc.backgroundColor = UIColor(rgb: 0x111114)
        self.vinylDisc.layer.borderColor = UIColor(white: 1.0, alpha: 0.25).cgColor

        let eqReserve: CGFloat = animMode == "equalizer" ? 28.0 : 0.0
        let textX = artworkFrame.maxX + 12.0
        let textWidth = max(10.0, innerBounds.width - textX - 16.0 - eqReserve)
        let titleH = ceil(self.titleLabel.font.lineHeight)
        let artistH = ceil(self.artistLabel.font.lineHeight)
        let startY = floor((cardHeight - (titleH + 2.0 + artistH)) * 0.5)
        self.titleLabel.textColor = primaryColor
        self.artistLabel.textColor = secondaryColor
        self.titleLabel.frame = CGRect(x: textX, y: startY, width: textWidth, height: titleH)
        self.artistLabel.frame = CGRect(x: textX, y: startY + titleH + 2.0, width: textWidth, height: artistH)

        let eqX = innerBounds.width - 28.0
        let eqCenterY = cardHeight * 0.5
        for (i, bar) in self.eqBars.enumerated() {
            bar.backgroundColor = primaryColor.withAlphaComponent(0.85)
            let h: CGFloat = i == 1 ? 16.0 : 10.0
            bar.frame = CGRect(x: eqX + CGFloat(i) * 5.0, y: eqCenterY - h * 0.5, width: 3.0, height: h)
        }
        self.waveLayer.frame = CGRect(x: -innerBounds.width, y: 0.0, width: innerBounds.width, height: innerBounds.height)

        self.applyPreviewAnimation(mode: animMode, cardWidth: innerBounds.width)
    }

    private func stopAnimations() {
        self.artworkView.layer.removeAllAnimations()
        self.vinylDisc.layer.removeAllAnimations()
        self.waveLayer.removeAllAnimations()
        self.vinylDisc.isHidden = true
        self.waveLayer.isHidden = true
        for bar in self.eqBars {
            bar.layer.removeAllAnimations()
            bar.isHidden = true
        }
        self.currentAnimationMode = ""
    }

    private func applyPreviewAnimation(mode: String, cardWidth: CGFloat) {
        if self.currentAnimationMode == mode && abs(self.lastAnimatedWidth - cardWidth) < 1.0 {
            return
        }
        self.stopAnimations()
        self.currentAnimationMode = mode
        self.lastAnimatedWidth = cardWidth

        switch mode {
        case "equalizer":
            let durations: [CFTimeInterval] = [0.46, 0.38, 0.52]
            for (i, bar) in self.eqBars.enumerated() {
                bar.isHidden = false
                let anim = CABasicAnimation(keyPath: "transform.scale.y")
                anim.fromValue = 0.35
                anim.toValue = 1.25
                anim.duration = durations[i]
                anim.autoreverses = true
                anim.repeatCount = .infinity
                anim.isRemovedOnCompletion = false
                anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                bar.layer.add(anim, forKey: "ggEq")
            }
        case "pulse":
            let anim = CABasicAnimation(keyPath: "transform.scale")
            anim.fromValue = 0.96
            anim.toValue = 1.05
            anim.duration = 0.72
            anim.autoreverses = true
            anim.repeatCount = .infinity
            anim.isRemovedOnCompletion = false
            anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            self.artworkView.layer.add(anim, forKey: "ggPulse")
        case "vinyl":
            self.vinylDisc.isHidden = false
            let rot = CABasicAnimation(keyPath: "transform.rotation.z")
            rot.fromValue = 0.0
            rot.toValue = CGFloat.pi * 2.0
            rot.duration = 3.2
            rot.repeatCount = .infinity
            rot.isRemovedOnCompletion = false
            self.vinylDisc.layer.add(rot, forKey: "ggVinyl")
        case "wave":
            self.waveLayer.isHidden = false
            let slide = CABasicAnimation(keyPath: "position.x")
            slide.fromValue = -cardWidth * 0.5
            slide.toValue = cardWidth * 1.5
            slide.duration = 2.2
            slide.repeatCount = .infinity
            animFix(slide)
            self.waveLayer.add(slide, forKey: "ggWave")
        default:
            break
        }
    }

    private func animFix(_ anim: CABasicAnimation) {
        anim.isRemovedOnCompletion = false
        anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
    }

    private static func renderPattern(size: CGSize, isDarkText: Bool, mode: String, customEmoji: String, opacityMultiplier: CGFloat) -> UIImage? {
        guard size.width > 1.0, size.height > 1.0 else {
            return nil
        }
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { context in
            let cg = context.cgContext
            let startX = size.width * 0.44
            let stepX: CGFloat = 34.0
            let stepY: CGFloat = 28.0
            let useEmoji = mode == "custom" && !customEmoji.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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
                    if useEmoji {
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
