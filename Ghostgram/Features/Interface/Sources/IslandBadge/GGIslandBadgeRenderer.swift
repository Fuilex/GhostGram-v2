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
    struct Configuration: Equatable {
        var enabled: Bool
        var mode: String
        var selection: String
        var customText: String
        var showAtSign: Bool
        var themeMode: String
        var bgColorHex: String
        var accountUsername: String?
        var accountDisplayName: String?
        var appIsDark: Bool

        static func current(accountPeer: EnginePeer?, appIsDark: Bool) -> Configuration {
            return Configuration(
                enabled: InterfaceSettings.islandBadge.value,
                mode: InterfaceSettings.islandBadgeMode.value,
                selection: InterfaceSettings.islandBadgeSelection.value,
                customText: InterfaceSettings.islandBadgeCustomText.value,
                showAtSign: InterfaceSettings.islandBadgeShowAtSign.value,
                themeMode: InterfaceSettings.islandBadgeTheme.value,
                bgColorHex: InterfaceSettings.islandBadgeBgColor.value,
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
        let ri = max(0, min(255, Int(round(r * 255.0))))
        let gi = max(0, min(255, Int(round(g * 255.0))))
        let bi = max(0, min(255, Int(round(b * 255.0))))
        return String(format: "%02X%02X%02X", ri, gi, bi)
    }

    private static func isLightColor(_ color: UIColor) -> Bool {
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
        let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
        return luminance > 0.52
    }

    private static func resolveColors(themeMode: String, bgColorHex: String, appIsDark: Bool) -> (background: UIColor, foreground: UIColor) {
        switch themeMode {
        case "light":
            return (.white, UIColor(rgb: 0x111113))
        case "auto":
            if appIsDark {
                return (.black, .white)
            } else {
                return (.white, UIColor(rgb: 0x111113))
            }
        case "custom":
            let rgb = GGIslandBadgeRenderer.parseHex(bgColorHex) ?? 0x1C1C1E
            let bg = UIColor(rgb: rgb)
            let fg: UIColor = GGIslandBadgeRenderer.isLightColor(bg) ? UIColor(rgb: 0x111113) : .white
            return (bg, fg)
        default:
            return (.black, .white)
        }
    }

    static func render(_ config: Configuration) -> (image: UIImage, size: CGSize)? {
        if config.mode == "studio" || (config.mode == "ghostgram" && GGBadgeStore.isValidId(config.selection)) {
            if let image = GGBadgeStore.shared.image(selection: config.selection) {
                return (image, GGBadgeDocument.canvasSize)
            }
            return nil
        }

        let colors = GGIslandBadgeRenderer.resolveColors(themeMode: config.themeMode, bgColorHex: config.bgColorHex, appIsDark: config.appIsDark)
        let height: CGFloat = 22.0

        switch config.mode {
        case "logoOnly":
            let size = CGSize(width: 54.0, height: height)
            guard let image = GGIslandBadgeRenderer.drawPill(size: size, background: colors.background, drawContent: { rect, ctx in
                if let ghost = UIImage(bundleImageName: "GGSettingsUI/Ghost"), let tinted = generateTintedImage(image: ghost, color: colors.foreground) {
                    let side: CGFloat = 14.0
                    let target = CGRect(x: floor((rect.width - side) * 0.5), y: floor((rect.height - side) * 0.5), width: side, height: side)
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

            let font = UIFont.systemFont(ofSize: 10.5, weight: .semibold)
            let paragraphStyle = NSMutableParagraphStyle()
            paragraphStyle.lineBreakMode = .byTruncatingTail
            paragraphStyle.alignment = .left
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: colors.foreground,
                .paragraphStyle: paragraphStyle
            ]
            let attributed = NSAttributedString(string: rawText, attributes: attributes)
            let measuredText = attributed.boundingRect(with: CGSize(width: 200.0, height: height), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).size

            let iconSide: CGFloat = config.showAtSign ? 13.0 : 0.0
            let iconGap: CGFloat = config.showAtSign ? 4.0 : 0.0
            let horizontalPadding: CGFloat = 9.0
            let idealWidth = horizontalPadding * 2.0 + iconSide + iconGap + ceil(measuredText.width)
            let pillWidth = max(62.0, min(124.0, idealWidth))
            let size = CGSize(width: pillWidth, height: height)

            guard let image = GGIslandBadgeRenderer.drawPill(size: size, background: colors.background, drawContent: { rect, ctx in
                let maxTextWidth = max(12.0, rect.width - horizontalPadding * 2.0 - iconSide - iconGap)
                let drawTextWidth = min(ceil(measuredText.width), maxTextWidth)
                let totalContentWidth = iconSide + iconGap + drawTextWidth
                var x = floor((rect.width - totalContentWidth) * 0.5)

                UIGraphicsPushContext(ctx)
                if config.showAtSign {
                    let circleRect = CGRect(x: x, y: floor((rect.height - iconSide) * 0.5), width: iconSide, height: iconSide)
                    let symbolConfig = UIImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)
                    if let atSymbol = UIImage(systemName: "at.circle", withConfiguration: symbolConfig)?.withTintColor(colors.foreground, renderingMode: .alwaysOriginal) {
                        atSymbol.draw(in: circleRect)
                    } else {
                        let atAttr: [NSAttributedString.Key: Any] = [
                            .font: UIFont.systemFont(ofSize: 10.5, weight: .bold),
                            .foregroundColor: colors.foreground
                        ]
                        ("@" as NSString).draw(in: circleRect, withAttributes: atAttr)
                    }
                    x += iconSide + iconGap
                }
                let textHeight = ceil(font.lineHeight)
                let textRect = CGRect(x: x, y: floor((rect.height - textHeight) * 0.5), width: drawTextWidth, height: textHeight)
                attributed.draw(with: textRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
                UIGraphicsPopContext()
            }) else {
                return nil
            }
            return (image, size)

        default:
            // "ghostgram" mode: Ghost silhouette + "GHOSTGRAM"
            let size = GGBadgeDocument.canvasSize
            guard let image = GGIslandBadgeRenderer.drawPill(size: size, background: colors.background, drawContent: { rect, ctx in
                let font = UIFont.systemFont(ofSize: 9.0, weight: .bold)
                let title = NSAttributedString(string: "GHOSTGRAM", attributes: [
                    .font: font,
                    .foregroundColor: colors.foreground,
                    .kern: CGFloat(0.25)
                ])
                let textSize = title.size()
                let iconSide: CGFloat = 13.0
                let gap: CGFloat = 4.0
                let totalWidth = iconSide + gap + ceil(textSize.width)
                let startX = floor((rect.width - totalWidth) * 0.5)

                UIGraphicsPushContext(ctx)
                if let ghost = UIImage(bundleImageName: "GGSettingsUI/Ghost"), let tinted = generateTintedImage(image: ghost, color: colors.foreground) {
                    tinted.draw(in: CGRect(x: startX, y: floor((rect.height - iconSide) * 0.5), width: iconSide, height: iconSide))
                }
                let textHeight = ceil(font.lineHeight)
                title.draw(in: CGRect(x: startX + iconSide + gap, y: floor((rect.height - textHeight) * 0.5), width: ceil(textSize.width), height: textHeight))
                UIGraphicsPopContext()
            }) else {
                return nil
            }
            return (image, size)
        }
    }

    private static func drawPill(size: CGSize, background: UIColor, drawContent: (CGRect, CGContext) -> Void) -> UIImage? {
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
        }
    }
}

/// Live preview of the Dynamic Island badge inside Settings -> Оформление -> Иконки.
final class GGIslandBadgePreviewView: UIView, GGMenuPreviewView {
    private let cardView = UIView()
    private let timeLabel = UILabel()
    private let statusIconsView = UIImageView()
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

        self.badgeImageView.contentMode = .scaleAspectFit
        self.badgeImageView.layer.shadowColor = UIColor.black.cgColor
        self.badgeImageView.layer.shadowOpacity = 0.14
        self.badgeImageView.layer.shadowRadius = 4.0
        self.badgeImageView.layer.shadowOffset = CGSize(width: 0.0, height: 1.0)
        self.cardView.addSubview(self.badgeImageView)

        self.hiddenLabel.font = UIFont.systemFont(ofSize: 11.0, weight: .medium)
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

        let symbolConfig = UIImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)
        self.statusIconsView.image = UIImage(systemName: "wifi", withConfiguration: symbolConfig)?.withTintColor(statusTint, renderingMode: .alwaysOriginal)

        let config = GGIslandBadgeRenderer.Configuration.current(accountPeer: context.accountPeer, appIsDark: isDark)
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
        let cardHeight: CGFloat = min(64.0, max(48.0, bounds.height - 20.0))
        let cardFrame = CGRect(
            x: cardInset,
            y: floor((bounds.height - cardHeight) * 0.5),
            width: max(0.0, bounds.width - cardInset * 2.0),
            height: cardHeight
        )
        self.cardView.frame = cardFrame

        let midY = floor(cardFrame.height * 0.5)
        let timeSize = self.timeLabel.sizeThatFits(CGSize(width: 80.0, height: 24.0))
        self.timeLabel.frame = CGRect(x: 20.0, y: floor(midY - timeSize.height * 0.5), width: timeSize.width, height: timeSize.height)

        let iconSize = CGSize(width: 18.0, height: 14.0)
        self.statusIconsView.frame = CGRect(x: cardFrame.width - 20.0 - iconSize.width, y: floor(midY - iconSize.height * 0.5), width: iconSize.width, height: iconSize.height)

        let badgeSize = self.renderedSize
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

var ggIslandBadgeBgColorKey: UInt8 = 0

final class GGIslandBadgeBgColorDelegate: NSObject, UIColorPickerViewControllerDelegate {
    private var didPick = false

    func colorPickerViewController(_ viewController: UIColorPickerViewController, didSelect color: UIColor, continuously: Bool) {
        self.didPick = true
        if !continuously {
            InterfaceSettings.islandBadgeBgColor.set(GGIslandBadgeRenderer.hexString(from: color))
        }
    }

    func colorPickerViewControllerDidFinish(_ viewController: UIColorPickerViewController) {
        if self.didPick {
            InterfaceSettings.islandBadgeBgColor.set(GGIslandBadgeRenderer.hexString(from: viewController.selectedColor))
        }
    }
}
