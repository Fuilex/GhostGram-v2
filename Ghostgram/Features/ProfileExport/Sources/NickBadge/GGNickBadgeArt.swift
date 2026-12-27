import Foundation
import UIKit

// The badge pictures, drawn in code (no assets, sharp at any size): the GCONNECT ghost for a
// supporter, the ghost cut out of a wavy seal for the team, the owner's own picture for a custom
// badge (recoloured when the admins approved it as tinted). The canvas is never narrower than it is
// tall, so every slot can treat the badge as a square-ish glyph one line high.
//
// Every call is safe from any thread (layout passes run off the main thread). Results are cached
// by a small hashable key — no string formatting per call.

private struct GGNickBadgeArtKey: Hashable {
    let kind: UInt8
    /// Height in half points.
    let halfPoints: Int
    let rgb: UInt32
    let imageId: String?
}

enum GGNickBadgeArt {
    private static let lock = GGProfileExportLock()
    private static var cache: [GGNickBadgeArtKey: UIImage] = [:]
    private static let cacheLimit = 256

    /// The badge `height` points tall. A custom picture that is not in memory yet is drawn as the
    /// supporter ghost in the owner's colour, and its loading is started.
    static func image(for badge: GGNickBadge, height: CGFloat) -> UIImage {
        let halfPoints = max(12, Int((height * 2.0).rounded()))
        let rgb = badge.colorRGB
        switch badge.kind {
        case .developer:
            return GGNickBadgeArt.cached(GGNickBadgeArtKey(kind: 3, halfPoints: halfPoints, rgb: rgb, imageId: nil)) {
                GGNickBadgeArt.drawDeveloper(height: CGFloat(halfPoints) / 2.0)
            }
        case .team:
            return GGNickBadgeArt.cached(GGNickBadgeArtKey(kind: 1, halfPoints: halfPoints, rgb: rgb, imageId: nil)) {
                GGNickBadgeArt.drawTeam(height: CGFloat(halfPoints) / 2.0, rgb: rgb)
            }
        case .custom:
            if let imageId = badge.imageId, let source = GGNickBadgeImages.shared.source(for: imageId) {
                let keyColor: UInt32 = badge.tinted ? rgb : 0xFFFFFFFF
                return GGNickBadgeArt.cached(GGNickBadgeArtKey(kind: 2, halfPoints: halfPoints, rgb: keyColor, imageId: imageId)) {
                    GGNickBadgeArt.drawCustom(source: source, tinted: badge.tinted, height: CGFloat(halfPoints) / 2.0, rgb: rgb)
                }
            }
            fallthrough
        case .supporter:
            return GGNickBadgeArt.cached(GGNickBadgeArtKey(kind: 0, halfPoints: halfPoints, rgb: rgb, imageId: nil)) {
                GGNickBadgeArt.drawSupporter(height: CGFloat(halfPoints) / 2.0, rgb: rgb)
            }
        }
    }

    /// The supporter ghost in the default colour (the badge screen, before a badge exists).
    static func sampleImage(height: CGFloat) -> UIImage {
        let badge = GGNickBadge(kind: .supporter, imageId: nil, tinted: false, colorRGB: GGNickBadge.defaultColorRGB, text: nil)
        return GGNickBadgeArt.image(for: badge, height: height)
    }

    /// Drops every cached picture (a picture arrived; colours do not change otherwise).
    static func purgeCustom() {
        GGNickBadgeArt.lock.withLock {
            GGNickBadgeArt.cache = GGNickBadgeArt.cache.filter { $0.key.imageId == nil }
        }
    }

    private static func cached(_ key: GGNickBadgeArtKey, _ make: () -> UIImage) -> UIImage {
        if let image = GGNickBadgeArt.lock.withLock({ GGNickBadgeArt.cache[key] }) {
            return image
        }
        let image = make()
        GGNickBadgeArt.lock.withLock {
            if GGNickBadgeArt.cache.count >= GGNickBadgeArt.cacheLimit {
                GGNickBadgeArt.cache.removeAll(keepingCapacity: true)
            }
            GGNickBadgeArt.cache[key] = image
        }
        return image
    }

    static func color(_ rgb: UInt32) -> UIColor {
        return UIColor(red: CGFloat((rgb >> 16) & 0xFF) / 255.0, green: CGFloat((rgb >> 8) & 0xFF) / 255.0, blue: CGFloat(rgb & 0xFF) / 255.0, alpha: 1.0)
    }

    /// Near-white and near-black badges get a soft rim of the opposite tone, so a white badge does
    /// not vanish in a light theme and a black one in a dark theme.
    private static func rim(for rgb: UInt32, height: CGFloat) -> (color: UIColor, radius: CGFloat)? {
        let r = CGFloat((rgb >> 16) & 0xFF) / 255.0
        let g = CGFloat((rgb >> 8) & 0xFF) / 255.0
        let b = CGFloat(rgb & 0xFF) / 255.0
        let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
        let radius = max(1.0, height * 0.08)
        if luma >= 0.8 {
            return (UIColor(white: 0.0, alpha: 0.45), radius)
        }
        if luma <= 0.16 {
            return (UIColor(white: 1.0, alpha: 0.6), radius)
        }
        return nil
    }

    private static func render(size: CGSize, _ draw: (CGContext) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat.preferred()
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            draw(context.cgContext)
        }
    }

    // MARK: - Shapes

    /// The ghost in `box`: a round top, straight sides, four legs of different length.
    private static func ghostPath(in box: CGRect) -> UIBezierPath {
        let path = UIBezierPath()
        let radius = box.width / 2.0
        let shoulder = box.minY + radius
        let hem = box.minY + box.height * 0.64
        path.move(to: CGPoint(x: box.minX, y: hem))
        path.addLine(to: CGPoint(x: box.minX, y: shoulder))
        path.addArc(withCenter: CGPoint(x: box.midX, y: shoulder), radius: radius, startAngle: .pi, endAngle: 0.0, clockwise: true)
        path.addLine(to: CGPoint(x: box.maxX, y: hem))
        path.close()

        let gap = box.width * 0.06
        let legWidth = (box.width - gap * 3.0) / 4.0
        let lengths: [CGFloat] = [0.86, 1.0, 0.92, 0.8]
        for index in 0 ..< 4 {
            let x = box.minX + CGFloat(index) * (legWidth + gap)
            let top = hem - legWidth
            let bottom = box.minY + box.height * lengths[index]
            path.append(UIBezierPath(roundedRect: CGRect(x: x, y: top, width: legWidth, height: bottom - top), byRoundingCorners: [.bottomLeft, .bottomRight], cornerRadii: CGSize(width: legWidth / 2.0, height: legWidth / 2.0)))
        }
        return path
    }

    private static func eyesPath(in box: CGRect) -> UIBezierPath {
        let path = UIBezierPath()
        let width = box.width * 0.16
        let height = box.height * 0.21
        let top = box.minY + box.height * 0.25
        for centerX in [box.minX + box.width * 0.34, box.minX + box.width * 0.66] {
            path.append(UIBezierPath(roundedRect: CGRect(x: centerX - width / 2.0, y: top, width: width, height: height), cornerRadius: width / 2.0))
        }
        return path
    }

    private static func sealPath(in square: CGRect) -> UIBezierPath {
        let center = CGPoint(x: square.midX, y: square.midY)
        let outer = square.width / 2.0
        let inner = outer * 0.87
        let bumps = 12
        let steps = bumps * 8
        let path = UIBezierPath()
        for step in 0 ... steps {
            let angle = CGFloat(step) / CGFloat(steps) * 2.0 * .pi - .pi / 2.0
            let wave = (cos(angle * CGFloat(bumps)) + 1.0) / 2.0
            let radius = inner + (outer - inner) * wave
            let point = CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
            if step == 0 {
                path.move(to: point)
            } else {
                path.addLine(to: point)
            }
        }
        path.close()
        return path
    }

    // MARK: - Badges

    /// Premium glossy gradient pill with a crisp 4-point sparkle + bold DEV lettering.
    private static func drawDeveloper(height: CGFloat) -> UIImage {
        let width = (height * 2.38 * 2.0).rounded() / 2.0
        let canvas = CGSize(width: width, height: height)
        let inset = max(0.5, height * 0.04)
        let pillRect = CGRect(x: inset, y: inset, width: width - inset * 2.0, height: height - inset * 2.0)
        let cornerRadius = pillRect.height * 0.44
        let pillPath = UIBezierPath(roundedRect: pillRect, cornerRadius: cornerRadius)

        return GGNickBadgeArt.render(size: canvas) { context in
            let colorSpace = CGColorSpaceCreateDeviceRGB()

            // Subtle outer ambient shadow for separation on both pure light and AMOLED backgrounds.
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0.0, height: max(0.5, height * 0.04)), blur: max(1.0, height * 0.08), color: UIColor(white: 0.0, alpha: 0.30).cgColor)
            context.setFillColor(UIColor(red: 0.31, green: 0.27, blue: 0.90, alpha: 1.0).cgColor)
            context.addPath(pillPath.cgPath)
            context.fillPath()
            context.restoreGState()

            // Diagonal jewel gradient fill: Indigo -> Electric Violet -> Cyan.
            context.saveGState()
            context.addPath(pillPath.cgPath)
            context.clip()
            let gradientColors: [CGColor] = [
                UIColor(red: 0.31, green: 0.27, blue: 0.90, alpha: 1.0).cgColor,
                UIColor(red: 0.54, green: 0.23, blue: 0.96, alpha: 1.0).cgColor,
                UIColor(red: 0.06, green: 0.72, blue: 0.88, alpha: 1.0).cgColor
            ]
            if let gradient = CGGradient(colorsSpace: colorSpace, colors: gradientColors as CFArray, locations: [0.0, 0.52, 1.0]) {
                context.drawLinearGradient(
                    gradient,
                    start: CGPoint(x: pillRect.minX, y: pillRect.minY),
                    end: CGPoint(x: pillRect.maxX, y: pillRect.maxY),
                    options: []
                )
            }

            // Soft top glass sheen across the upper half of the pill.
            let sheenColors: [CGColor] = [
                UIColor(white: 1.0, alpha: 0.34).cgColor,
                UIColor(white: 1.0, alpha: 0.0).cgColor
            ]
            if let sheen = CGGradient(colorsSpace: colorSpace, colors: sheenColors as CFArray, locations: [0.0, 1.0]) {
                context.drawLinearGradient(
                    sheen,
                    start: CGPoint(x: pillRect.midX, y: pillRect.minY),
                    end: CGPoint(x: pillRect.midX, y: pillRect.minY + pillRect.height * 0.54),
                    options: []
                )
            }
            context.restoreGState()

            // Crisp luminous glass rim.
            context.saveGState()
            let borderWidth = max(0.65, height * 0.045)
            let borderPath = UIBezierPath(roundedRect: pillRect.insetBy(dx: borderWidth * 0.5, dy: borderWidth * 0.5), cornerRadius: max(1.0, cornerRadius - borderWidth * 0.5))
            context.setStrokeColor(UIColor(white: 1.0, alpha: 0.36).cgColor)
            context.setLineWidth(borderWidth)
            context.addPath(borderPath.cgPath)
            context.strokePath()
            context.restoreGState()

            // Content layout: 4-point sparkle glyph + bold "DEV" centered as a single unit.
            let fontSize = pillRect.height * 0.57
            let baseFont = UIFont.systemFont(ofSize: fontSize, weight: .heavy)
            let font: UIFont
            if let descriptor = baseFont.fontDescriptor.withDesign(.rounded) {
                font = UIFont(descriptor: descriptor, size: fontSize)
            } else {
                font = baseFont
            }
            let textShadow = NSShadow()
            textShadow.shadowColor = UIColor(white: 0.0, alpha: 0.32)
            textShadow.shadowOffset = CGSize(width: 0.0, height: max(0.5, height * 0.04))
            textShadow.shadowBlurRadius = max(0.5, height * 0.05)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: UIColor.white,
                .kern: fontSize * 0.06,
                .shadow: textShadow
            ]
            let label = NSAttributedString(string: "DEV", attributes: attrs)
            let labelSize = label.size()

            let starSide = pillRect.height * 0.42
            let gap = pillRect.height * 0.14
            let totalWidth = starSide + gap + labelSize.width
            let startX = pillRect.midX - totalWidth * 0.5

            // 4-point vector sparkle on the left.
            let starCenter = CGPoint(x: startX + starSide * 0.5, y: pillRect.midY)
            let rOut = starSide * 0.5
            let rIn = rOut * 0.28
            let star = UIBezierPath()
            star.move(to: CGPoint(x: starCenter.x, y: starCenter.y - rOut))
            star.addQuadCurve(to: CGPoint(x: starCenter.x + rOut, y: starCenter.y), controlPoint: CGPoint(x: starCenter.x + rIn, y: starCenter.y - rIn))
            star.addQuadCurve(to: CGPoint(x: starCenter.x, y: starCenter.y + rOut), controlPoint: CGPoint(x: starCenter.x + rIn, y: starCenter.y + rIn))
            star.addQuadCurve(to: CGPoint(x: starCenter.x - rOut, y: starCenter.y), controlPoint: CGPoint(x: starCenter.x - rIn, y: starCenter.y + rIn))
            star.addQuadCurve(to: CGPoint(x: starCenter.x, y: starCenter.y - rOut), controlPoint: CGPoint(x: starCenter.x - rIn, y: starCenter.y - rIn))
            star.close()
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0.0, height: max(0.4, height * 0.03)), blur: max(0.5, height * 0.05), color: UIColor(white: 0.0, alpha: 0.28).cgColor)
            context.setFillColor(UIColor.white.cgColor)
            context.addPath(star.cgPath)
            context.fillPath()
            context.restoreGState()

            let textOrigin = CGPoint(
                x: startX + starSide + gap,
                y: pillRect.midY - labelSize.height * 0.5
            )
            label.draw(at: textOrigin)
        }
    }

    private static func drawSupporter(height: CGFloat, rgb: UInt32) -> UIImage {
        let rim = GGNickBadgeArt.rim(for: rgb, height: height)
        let inset = rim?.radius ?? 0.0
        let ghostHeight = (height - inset * 2.0) * 0.92
        let ghostWidth = ghostHeight * 0.8
        let box = CGRect(x: (height - ghostWidth) / 2.0, y: (height - ghostHeight) / 2.0, width: ghostWidth, height: ghostHeight)
        return GGNickBadgeArt.render(size: CGSize(width: height, height: height)) { context in
            context.saveGState()
            if let rim = rim {
                context.setShadow(offset: CGSize(), blur: rim.radius, color: rim.color.cgColor)
            }
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            context.setFillColor(GGNickBadgeArt.color(rgb).cgColor)
            context.addPath(GGNickBadgeArt.ghostPath(in: box).cgPath)
            context.fillPath()
            context.setBlendMode(.clear)
            context.addPath(GGNickBadgeArt.eyesPath(in: box).cgPath)
            context.fillPath()
            context.endTransparencyLayer()
            context.restoreGState()
        }
    }

    private static func drawTeam(height: CGFloat, rgb: UInt32) -> UIImage {
        let rim = GGNickBadgeArt.rim(for: rgb, height: height)
        let inset = rim?.radius ?? 0.0
        let side = (height - inset * 2.0) * 0.98
        let square = CGRect(x: (height - side) / 2.0, y: (height - side) / 2.0, width: side, height: side)
        let ghostHeight = side * 0.52
        let ghostWidth = ghostHeight * 0.78
        let ghost = CGRect(x: square.midX - ghostWidth / 2.0, y: square.midY - ghostHeight / 2.0, width: ghostWidth, height: ghostHeight)
        return GGNickBadgeArt.render(size: CGSize(width: height, height: height)) { context in
            context.saveGState()
            if let rim = rim {
                context.setShadow(offset: CGSize(), blur: rim.radius, color: rim.color.cgColor)
            }
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            let fill = GGNickBadgeArt.color(rgb).cgColor
            context.setFillColor(fill)
            context.addPath(GGNickBadgeArt.sealPath(in: square).cgPath)
            context.fillPath()
            // The ghost is cut out of the seal; its eyes stay in colour.
            context.setBlendMode(.clear)
            context.addPath(GGNickBadgeArt.ghostPath(in: ghost).cgPath)
            context.fillPath()
            context.setBlendMode(.normal)
            context.setFillColor(fill)
            context.addPath(GGNickBadgeArt.eyesPath(in: ghost).cgPath)
            context.fillPath()
            context.endTransparencyLayer()
            context.restoreGState()
        }
    }

    private static func drawCustom(source: UIImage, tinted: Bool, height: CGFloat, rgb: UInt32) -> UIImage {
        let aspect = min(4.0, max(0.25, source.size.width / max(1.0, source.size.height)))
        let rim = tinted ? GGNickBadgeArt.rim(for: rgb, height: height) : nil
        let inset = rim?.radius ?? 0.0
        let pictureHeight = height - inset * 2.0
        let pictureWidth = (pictureHeight * aspect * 2.0).rounded() / 2.0
        let size = CGSize(width: max(height, pictureWidth + inset * 2.0), height: height)
        let rect = CGRect(x: (size.width - pictureWidth) / 2.0, y: inset, width: pictureWidth, height: pictureHeight)
        if !tinted {
            return GGNickBadgeArt.render(size: size) { _ in
                source.draw(in: rect)
            }
        }
        // Only the picture's alpha survives: the owner's colour is filled into it.
        let glyph = GGNickBadgeArt.render(size: size) { context in
            source.draw(in: rect)
            context.setBlendMode(.sourceIn)
            context.setFillColor(GGNickBadgeArt.color(rgb).cgColor)
            context.fill(CGRect(origin: CGPoint(), size: size))
        }
        guard let rim = rim else {
            return glyph
        }
        return GGNickBadgeArt.render(size: size) { context in
            context.setShadow(offset: CGSize(), blur: rim.radius, color: rim.color.cgColor)
            glyph.draw(at: CGPoint())
        }
    }
}
