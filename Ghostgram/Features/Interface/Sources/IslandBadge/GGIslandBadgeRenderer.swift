import Foundation
import UIKit
import Display
import AppBundle
import TelegramCore
import TelegramPresentationData
import GGCore
import GGSettingsUI

/// Programmatic pill renderer + live settings preview for «Бейдж под островом».
enum GGIslandBadgeRenderer {
    /// Physical Dynamic Island capsule size on iPhone 14 Pro / 15 / 16 / 17 (inset 2 pt inside 126×37).
    static let exactIslandSize = CGSize(width: 122.0, height: 34.0)

    struct Configuration: Equatable {
        var enabled: Bool
        var mode: String
        var selection: String
        var customText: String
        var showAtSign: Bool
        var themeMode: String
        var bgColorHex: String
        var textColorHex: String
        var fitIsland: Bool
        var scale: Double
        var logoScale: Double
        var fontSize: Double
        var border: Bool
        var accountUsername: String?
        var accountDisplayName: String?
        var appIsDark: Bool

        static func current(accountPeer: EnginePeer?, appIsDark: Bool, menuContext: GGMenuContext? = nil) -> Configuration {
            let scale = menuContext?.draftValue(forKey: InterfaceSettings.islandBadgeScale.key) ?? InterfaceSettings.islandBadgeScale.value
            let logoScale = menuContext?.draftValue(forKey: InterfaceSettings.islandBadgeLogoScale.key) ?? InterfaceSettings.islandBadgeLogoScale.value
            let fontSize = menuContext?.draftValue(forKey: InterfaceSettings.islandBadgeFontSize.key) ?? InterfaceSettings.islandBadgeFontSize.value
            return Configuration(
                enabled: InterfaceSettings.islandBadge.value,
                mode: InterfaceSettings.islandBadgeMode.value,
                selection: InterfaceSettings.islandBadgeSelection.value,
                customText: InterfaceSettings.islandBadgeCustomText.value,
                showAtSign: InterfaceSettings.islandBadgeShowAtSign.value,
                themeMode: InterfaceSettings.islandBadgeTheme.value,
                bgColorHex: InterfaceSettings.islandBadgeBgColor.value,
                textColorHex: InterfaceSettings.islandBadgeTextColor.value,
                fitIsland: InterfaceSettings.islandBadgeFitIsland.value,
                scale: scale,
                logoScale: logoScale,
                fontSize: fontSize,
                border: InterfaceSettings.islandBadgeBorder.value,
                accountUsername: accountPeer?.addressName,
                accountDisplayName: accountPeer?.compactDisplayTitle,
                appIsDark: appIsDark
            )
        }
    }

    static func parseHex(_ raw: String) -> UInt32? {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") {
            cleaned.removeFirst()
        }
        guard cleaned.count == 6, let value = UInt32(cleaned, radix: 16) else {
            return nil
        }
        return value
    }

    static func hexString(from color: UIColor) -> String {
        if let srgb = CGColorSpace(name: CGColorSpace.sRGB),
           let converted = color.cgColor.converted(to: srgb, intent: .defaultIntent, options: nil),
           let comps = converted.components, comps.count >= 3 {
            let ri = max(0, min(255, Int(round(max(0.0, min(1.0, comps[0])) * 255.0))))
            let gi = max(0, min(255, Int(round(max(0.0, min(1.0, comps[1])) * 255.0))))
            let bi = max(0, min(255, Int(round(max(0.0, min(1.0, comps[2])) * 255.0))))
            return String(format: "%02X%02X%02X", ri, gi, bi)
        }
        var r: CGFloat = 0.0
        var g: CGFloat = 0.0
        var b: CGFloat = 0.0
        var a: CGFloat = 0.0
        if !color.getRed(&r, green: &g, blue: &b, alpha: &a) {
            var w: CGFloat = 0.0
            color.getWhite(&w, alpha: &a)
            r = w
            g = w
            b = w
        }
        let ri = max(0, min(255, Int(round(max(0.0, min(1.0, r)) * 255.0))))
        let gi = max(0, min(255, Int(round(max(0.0, min(1.0, g)) * 255.0))))
        let bi = max(0, min(255, Int(round(max(0.0, min(1.0, b)) * 255.0))))
        return String(format: "%02X%02X%02X", ri, gi, bi)
    }

    private static func isLightColor(_ color: UIColor) -> Bool {
        if let srgb = CGColorSpace(name: CGColorSpace.sRGB),
           let converted = color.cgColor.converted(to: srgb, intent: .defaultIntent, options: nil),
           let comps = converted.components, comps.count >= 3 {
            let lum = 0.2126 * comps[0] + 0.7152 * comps[1] + 0.0722 * comps[2]
            return lum > 0.52
        }
        var r: CGFloat = 0.0
        var g: CGFloat = 0.0
        var b: CGFloat = 0.0
        var a: CGFloat = 0.0
        if !color.getRed(&r, green: &g, blue: &b, alpha: &a) {
            var w: CGFloat = 0.0
            color.getWhite(&w, alpha: &a)
            r = w
            g = w
            b = w
        }
        return (0.2126 * r + 0.7152 * g + 0.0722 * b) > 0.52
    }

    private static func resolveColors(themeMode: String, bgColorHex: String, textColorHex: String, appIsDark: Bool) -> (background: UIColor, foreground: UIColor, isLightBg: Bool) {
        let bg: UIColor
        let autoFg: UIColor
        switch themeMode {
        case "light":
            bg = .white
            autoFg = UIColor(rgb: 0x111113)
        case "auto":
            if appIsDark {
                bg = .black
                autoFg = .white
            } else {
                bg = .white
                autoFg = UIColor(rgb: 0x111113)
            }
        case "custom":
            let rgb = GGIslandBadgeRenderer.parseHex(bgColorHex) ?? 0x1C1C1E
            bg = UIColor(rgb: rgb)
            autoFg = GGIslandBadgeRenderer.isLightColor(bg) ? UIColor(rgb: 0x111113) : .white
        default:
            bg = .black
            autoFg = .white
        }
        let fg: UIColor
        if let customTextRGB = GGIslandBadgeRenderer.parseHex(textColorHex) {
            fg = UIColor(rgb: customTextRGB)
        } else {
            fg = autoFg
        }
        return (bg, fg, GGIslandBadgeRenderer.isLightColor(bg))
    }

    static func render(_ config: Configuration) -> (image: UIImage, size: CGSize)? {
        let scaleFactor = CGFloat(max(0.75, min(1.65, config.scale / 100.0)))
        let logoFactor = CGFloat(max(0.7, min(1.65, config.logoScale / 100.0)))

        if config.mode == "studio" || (config.mode == "ghostgram" && GGBadgeStore.isValidId(config.selection)) {
            if let image = GGBadgeStore.shared.image(selection: config.selection) {
                let targetSize: CGSize
                if config.fitIsland {
                    targetSize = GGIslandBadgeRenderer.exactIslandSize
                } else {
                    targetSize = CGSize(
                        width: round(GGBadgeDocument.canvasSize.width * scaleFactor),
                        height: round(GGBadgeDocument.canvasSize.height * scaleFactor)
                    )
                }
                return (image, targetSize)
            }
            return nil
        }

        let colors = GGIslandBadgeRenderer.resolveColors(
            themeMode: config.themeMode,
            bgColorHex: config.bgColorHex,
            textColorHex: config.textColorHex,
            appIsDark: config.appIsDark
        )
        let baseHeight: CGFloat = config.fitIsland ? GGIslandBadgeRenderer.exactIslandSize.height : round(24.0 * scaleFactor)
        let borderColor: UIColor? = config.border
            ? (colors.isLightBg ? UIColor(white: 0.0, alpha: 0.16) : UIColor(white: 1.0, alpha: 0.24))
            : nil

        switch config.mode {
        case "logoOnly":
            let width: CGFloat = config.fitIsland ? GGIslandBadgeRenderer.exactIslandSize.width : round(54.0 * scaleFactor)
            let size = CGSize(width: width, height: baseHeight)
            let iconSide = min(size.height - 6.0, round(15.0 * logoFactor * (config.fitIsland ? 1.2 : scaleFactor)))
            guard let image = GGIslandBadgeRenderer.drawPill(size: size, background: colors.background, borderColor: borderColor, drawContent: { rect, ctx in
                if let ghost = UIImage(bundleImageName: "GGSettingsUI/Ghost"), let tinted = generateTintedImage(image: ghost, color: colors.foreground) {
                    let target = CGRect(x: floor((rect.width - iconSide) * 0.5), y: floor((rect.height - iconSide) * 0.5), width: iconSide, height: iconSide)
                    UIGraphicsPushContext(ctx)
                    tinted.draw(in: target)
                    UIGraphicsPopContext()
                }
            }) else {
                return nil
            }
            return (image, size)

        case "username", "custom":
            let rawText: String
            if config.mode == "username" {
                if let username = config.accountUsername, !username.isEmpty {
                    rawText = username.hasPrefix("@") ? String(username.dropFirst()) : username
                } else if let name = config.accountDisplayName, !name.isEmpty {
                    rawText = name
                } else {
                    rawText = "username"
                }
            } else {
                let trimmed = config.customText.trimmingCharacters(in: .whitespacesAndNewlines)
                rawText = trimmed.isEmpty ? "GhostGram" : trimmed
            }

            let displayString = config.showAtSign ? "@\(rawText)" : rawText
            let effectiveFontSize = CGFloat(max(8.5, min(16.0, config.fontSize))) * (config.fitIsland ? 1.05 : min(1.3, max(0.9, scaleFactor)))
            let font = UIFont.systemFont(ofSize: effectiveFontSize, weight: .semibold)
            let paragraphStyle = NSMutableParagraphStyle()
            paragraphStyle.lineBreakMode = .byTruncatingTail
            paragraphStyle.alignment = .center

            let attributed = NSMutableAttributedString(string: displayString, attributes: [
                .font: font,
                .foregroundColor: colors.foreground,
                .paragraphStyle: paragraphStyle
            ])
            if config.showAtSign && displayString.hasPrefix("@") {
                attributed.addAttribute(.foregroundColor, value: colors.foreground.withAlphaComponent(0.72), range: NSRange(location: 0, length: 1))
                attributed.addAttribute(.kern, value: CGFloat(0.6), range: NSRange(location: 0, length: 1))
            }

            let measuredText = attributed.boundingRect(with: CGSize(width: 240.0, height: baseHeight), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).size
            let horizontalPadding: CGFloat = config.fitIsland ? 12.0 : round(11.0 * scaleFactor)
            let pillWidth: CGFloat
            if config.fitIsland {
                pillWidth = GGIslandBadgeRenderer.exactIslandSize.width
            } else {
                let idealWidth = horizontalPadding * 2.0 + ceil(measuredText.width)
                pillWidth = max(round(68.0 * scaleFactor), min(168.0, idealWidth))
            }
            let size = CGSize(width: pillWidth, height: baseHeight)

            guard let image = GGIslandBadgeRenderer.drawPill(size: size, background: colors.background, borderColor: borderColor, drawContent: { rect, ctx in
                let maxTextWidth = max(12.0, rect.width - horizontalPadding * 2.0)
                let textHeight = ceil(font.lineHeight)
                let textRect = CGRect(
                    x: floor((rect.width - maxTextWidth) * 0.5),
                    y: floor((rect.height - textHeight) * 0.5),
                    width: maxTextWidth,
                    height: textHeight
                )
                UIGraphicsPushContext(ctx)
                attributed.draw(with: textRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
                UIGraphicsPopContext()
            }) else {
                return nil
            }
            return (image, size)

        default:
            // "ghostgram" mode: proportional Ghost icon + balanced "GHOSTGRAM" label
            let effectiveFontSize = CGFloat(max(8.5, min(14.5, config.fontSize * 0.92))) * (config.fitIsland ? 1.0 : min(1.25, max(0.88, scaleFactor)))
            let font = UIFont.systemFont(ofSize: effectiveFontSize, weight: .bold)
            let title = NSAttributedString(string: "GHOSTGRAM", attributes: [
                .font: font,
                .foregroundColor: colors.foreground,
                .kern: CGFloat(0.45)
            ])
            let textSize = title.size()
            let iconSide = min(baseHeight - 6.0, round(max(14.0, font.capHeight * 1.48) * logoFactor))
            let gap: CGFloat = round(5.0 * min(1.3, max(0.9, scaleFactor)))
            let horizontalPadding: CGFloat = config.fitIsland ? 10.0 : round(10.0 * scaleFactor)
            let contentWidth = iconSide + gap + ceil(textSize.width)
            let pillWidth: CGFloat
            if config.fitIsland {
                pillWidth = GGIslandBadgeRenderer.exactIslandSize.width
            } else {
                pillWidth = max(round(108.0 * scaleFactor), min(176.0, contentWidth + horizontalPadding * 2.0))
            }
            let size = CGSize(width: pillWidth, height: baseHeight)

            guard let image = GGIslandBadgeRenderer.drawPill(size: size, background: colors.background, borderColor: borderColor, drawContent: { rect, ctx in
                let availableContent = rect.width - horizontalPadding * 2.0
                let drawTextWidth = min(ceil(textSize.width), max(12.0, availableContent - iconSide - gap))
                let totalWidth = iconSide + gap + drawTextWidth
                let startX = floor((rect.width - totalWidth) * 0.5)

                UIGraphicsPushContext(ctx)
                if let ghost = UIImage(bundleImageName: "GGSettingsUI/Ghost"), let tinted = generateTintedImage(image: ghost, color: colors.foreground) {
                    tinted.draw(in: CGRect(x: startX, y: floor((rect.height - iconSide) * 0.5), width: iconSide, height: iconSide))
                }
                let textHeight = ceil(font.lineHeight)
                let textRect = CGRect(
                    x: startX + iconSide + gap,
                    y: floor((rect.height - textHeight) * 0.5),
                    width: drawTextWidth,
                    height: textHeight
                )
                title.draw(with: textRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
                UIGraphicsPopContext()
            }) else {
                return nil
            }
            return (image, size)
        }
    }

    private static func drawPill(size: CGSize, background: UIColor, borderColor: UIColor?, drawContent: (CGRect, CGContext) -> Void) -> UIImage? {
        let rendererFormat = UIGraphicsImageRendererFormat()
        rendererFormat.scale = 3.0
        rendererFormat.opaque = false
        let renderer = UIGraphicsImageRenderer(size: size, format: rendererFormat)
        return renderer.image { context in
            let rect = CGRect(origin: .zero, size: size)
            let path = UIBezierPath(roundedRect: rect, cornerRadius: size.height * 0.5)
            background.setFill()
            path.fill()
            context.cgContext.saveGState()
            path.addClip()
            drawContent(rect, context.cgContext)
            context.cgContext.restoreGState()
            if let borderColor {
                let insetRect = rect.insetBy(dx: 0.5, dy: 0.5)
                let borderPath = UIBezierPath(roundedRect: insetRect, cornerRadius: insetRect.height * 0.5)
                borderColor.setStroke()
                borderPath.lineWidth = 1.0
                borderPath.stroke()
            }
        }
    }
}

/// Live preview of the Dynamic Island badge inside the dedicated «Бейдж под островом» screen.
final class GGIslandBadgePreviewView: UIView, GGMenuPreviewView {
    private let cardView = UIView()
    private let timeLabel = UILabel()
    private let statusIconsView = UIImageView()
    private let islandOutlineLayer = CAShapeLayer()
    private let badgeImageView = UIImageView()
    private let hiddenLabel = UILabel()
    private var lastConfig: GGIslandBadgeRenderer.Configuration?
    private var renderedSize: CGSize = GGBadgeDocument.canvasSize

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.clipsToBounds = true

        self.cardView.layer.cornerRadius = 18.0
        self.cardView.layer.borderWidth = 0.5
        self.cardView.clipsToBounds = true
        self.addSubview(self.cardView)

        self.timeLabel.text = "12:52"
        self.timeLabel.font = UIFont.systemFont(ofSize: 13.0, weight: .semibold)
        self.cardView.addSubview(self.timeLabel)

        self.statusIconsView.contentMode = .scaleAspectFit
        self.cardView.addSubview(self.statusIconsView)

        self.islandOutlineLayer.fillColor = UIColor.clear.cgColor
        self.islandOutlineLayer.lineWidth = 1.0
        self.islandOutlineLayer.lineDashPattern = [3, 3]
        self.cardView.layer.addSublayer(self.islandOutlineLayer)

        self.badgeImageView.contentMode = .scaleAspectFit
        self.badgeImageView.layer.shadowColor = UIColor.black.cgColor
        self.badgeImageView.layer.shadowOpacity = 0.16
        self.badgeImageView.layer.shadowRadius = 4.0
        self.badgeImageView.layer.shadowOffset = CGSize(width: 0.0, height: 1.0)
        self.cardView.addSubview(self.badgeImageView)

        self.hiddenLabel.font = UIFont.systemFont(ofSize: 12.0, weight: .medium)
        self.hiddenLabel.textAlignment = .center
        self.cardView.addSubview(self.hiddenLabel)
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    func update(context: GGMenuContext) {
        let theme = context.presentationData.theme
        let isDark = theme.overallDarkAppearance

        self.cardView.backgroundColor = isDark ? UIColor(rgb: 0x161618) : UIColor(rgb: 0xEFEFF4)
        self.cardView.layer.borderColor = (isDark ? UIColor(white: 1.0, alpha: 0.12) : UIColor(white: 0.0, alpha: 0.08)).cgColor

        let statusTint: UIColor = isDark ? .white : UIColor(rgb: 0x111113)
        self.timeLabel.textColor = statusTint
        self.hiddenLabel.textColor = theme.list.itemSecondaryTextColor
        self.hiddenLabel.text = GGStrings.Interface.Badge.previewHidden
        self.islandOutlineLayer.strokeColor = (isDark ? UIColor(white: 1.0, alpha: 0.28) : UIColor(white: 0.0, alpha: 0.22)).cgColor

        let symbolConfig = UIImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)
        self.statusIconsView.image = UIImage(systemName: "wifi", withConfiguration: symbolConfig)?.withTintColor(statusTint, renderingMode: .alwaysOriginal)

        let config = GGIslandBadgeRenderer.Configuration.current(accountPeer: context.accountPeer, appIsDark: isDark, menuContext: context)
        self.islandOutlineLayer.isHidden = !config.enabled || !config.fitIsland
        if config != self.lastConfig {
            self.lastConfig = config
            if config.enabled, let result = GGIslandBadgeRenderer.render(config) {
                self.badgeImageView.image = result.image
                self.renderedSize = result.size
                self.badgeImageView.isHidden = false
                self.hiddenLabel.isHidden = true
            } else {
                self.badgeImageView.image = nil
                self.badgeImageView.isHidden = true
                self.hiddenLabel.isHidden = false
            }
        }
        self.layoutElements()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        self.layoutElements()
    }

    private func layoutElements() {
        let bounds = self.bounds
        let cardInset: CGFloat = 16.0
        let cardHeight: CGFloat = min(84.0, max(58.0, bounds.height - 20.0))
        let cardFrame = CGRect(
            x: cardInset,
            y: floor((bounds.height - cardHeight) * 0.5),
            width: max(0.0, bounds.width - cardInset * 2.0),
            height: cardHeight
        )
        self.cardView.frame = cardFrame

        let midY = floor(cardFrame.height * 0.5)
        let timeSize = self.timeLabel.sizeThatFits(CGSize(width: 80.0, height: 24.0))
        self.timeLabel.frame = CGRect(x: 18.0, y: floor(midY - timeSize.height * 0.5), width: timeSize.width, height: timeSize.height)

        let iconSize = CGSize(width: 18.0, height: 14.0)
        self.statusIconsView.frame = CGRect(x: cardFrame.width - 18.0 - iconSize.width, y: floor(midY - iconSize.height * 0.5), width: iconSize.width, height: iconSize.height)

        let islandSize = CGSize(width: 126.0, height: 37.0)
        let islandRect = CGRect(
            x: floor((cardFrame.width - islandSize.width) * 0.5),
            y: floor(midY - islandSize.height * 0.5),
            width: islandSize.width,
            height: islandSize.height
        )
        self.islandOutlineLayer.path = UIBezierPath(roundedRect: islandRect, cornerRadius: islandSize.height * 0.5).cgPath

        let maxPreviewW = max(60.0, cardFrame.width - 130.0)
        let maxPreviewH = cardFrame.height - 14.0
        let scaleDown = min(1.0, min(maxPreviewW / max(1.0, self.renderedSize.width), maxPreviewH / max(1.0, self.renderedSize.height)))
        let badgeSize = CGSize(width: floor(self.renderedSize.width * scaleDown), height: floor(self.renderedSize.height * scaleDown))
        self.badgeImageView.frame = CGRect(
            x: floor((cardFrame.width - badgeSize.width) * 0.5),
            y: floor(midY - badgeSize.height * 0.5),
            width: badgeSize.width,
            height: badgeSize.height
        )

        let hiddenSize = self.hiddenLabel.sizeThatFits(CGSize(width: cardFrame.width - 120.0, height: 24.0))
        self.hiddenLabel.frame = CGRect(
            x: floor((cardFrame.width - hiddenSize.width) * 0.5),
            y: floor(midY - hiddenSize.height * 0.5),
            width: hiddenSize.width,
            height: hiddenSize.height
        )
    }
}
