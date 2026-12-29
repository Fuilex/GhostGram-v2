import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import AppBundle
import AvatarNode
import ComponentFlow
import GlassBackgroundComponent
import GGCore

/// Helper for rendering customized notification avatars (sender avatar + chosen app icon badge,
/// sender avatar only, or chosen app icon only) and formatting setting labels.
enum GGNotificationAvatarHelper {
    static func iconDisplayName(name: String, icons: [PresentationAppIcon], strings: PresentationStrings, isCyrillic: Bool) -> String {
        if name.isEmpty {
            return isCyrillic ? "Как у приложения" : "Current App Icon"
        }
        switch name {
        case "Ghost": return "Dark"
        case "GhostLight": return "Light"
        case "GhostMidnight": return "Midnight"
        case "GhostSteel": return "Titanium"
        case "GhostBlue": return "Blue"
        case "GhostV2": return "Dark V2"
        case "GhostLightV2": return "Light V2"
        case "GhostMidnightV2": return "Midnight V2"
        case "GhostSteelV2": return "Titanium V2"
        case "GhostBlueV2": return "Blue V2"
        case "GhostPeek": return "GG Peek"
        case "GhostPeekClean": return "Peek"
        case "GhostPeekV2": return "Peek V2"
        case "BlueIcon": return strings.Appearance_AppIconDefault
        case "BlackIcon": return strings.Appearance_AppIconDefaultX
        case "BlueClassicIcon": return strings.Appearance_AppIconClassic
        case "BlackClassicIcon": return strings.Appearance_AppIconClassicX
        case "BlueFilledIcon": return strings.Appearance_AppIconFilled
        case "BlackFilledIcon": return strings.Appearance_AppIconFilledX
        case "WhiteFilled", "WhiteFilledIcon": return "White"
        case "New1": return strings.Appearance_AppIconNew1
        case "New2": return strings.Appearance_AppIconNew2
        case "Premium": return strings.Appearance_AppIconPremium
        case "PremiumBlack": return strings.Appearance_AppIconBlack
        case "PremiumTurbo": return strings.Appearance_AppIconTurbo
        default:
            return icons.first(where: { $0.name == name })?.name ?? name
        }
    }

    static func currentSummaryLabel(context: AccountContext, isCyrillic: Bool) -> String {
        let mode = GGSideloadPushSettings.avatarMode.value
        let iconName = GGSideloadPushSettings.avatarBadgeIcon.value
        let icons = context.sharedContext.applicationBindings.getAvailableAlternateIcons()
        let strings = context.sharedContext.currentPresentationData.with { $0 }.strings
        switch mode {
        case "senderOnly":
            return isCyrillic ? "Только ава" : "Avatar Only"
        case "appIconOnly":
            return Self.iconDisplayName(name: iconName, icons: icons, strings: strings, isCyrillic: isCyrillic)
        default:
            if iconName.isEmpty {
                return isCyrillic ? "Ава + иконка" : "Avatar + Icon"
            }
            return Self.iconDisplayName(name: iconName, icons: icons, strings: strings, isCyrillic: isCyrillic)
        }
    }

    /// Composes a crisp 180x180 notification avatar PNG according to the user's selected mode and app icon.
    static func renderNotificationAvatarData(
        senderImage: UIImage?,
        appIconImage: UIImage?,
        mode: String,
        customIconSelected: Bool
    ) -> Data? {
        let side: CGFloat = 180.0
        let size = CGSize(width: side, height: side)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = false

        if mode == "appIconOnly" {
            guard let appIconImage else {
                return senderImage?.jpegData(compressionQuality: 0.85)
            }
            let rendered = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                let rect = CGRect(origin: .zero, size: size)
                UIBezierPath(roundedRect: rect, cornerRadius: side * 0.24).addClip()
                appIconImage.draw(in: rect)
            }
            return rendered.pngData()
        }

        // Fast path: sender avatar without extra custom badge overlay (lets iOS show native badge cleanly)
        if mode == "senderOnly" || !customIconSelected || appIconImage == nil {
            if let senderImage {
                let rendered = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                    let rect = CGRect(origin: .zero, size: size)
                    UIBezierPath(ovalIn: rect).addClip()
                    Self.drawAspectFill(senderImage, in: rect)
                }
                return rendered.pngData()
            }
            return nil
        }

        // Sender avatar + custom chosen app icon badge in bottom-right corner
        guard let appIconImage else {
            return senderImage?.pngData()
        }
        let rendered = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            let fullRect = CGRect(origin: .zero, size: size)

            // 1. Main circular sender avatar
            cg.saveGState()
            UIBezierPath(ovalIn: fullRect).addClip()
            if let senderImage {
                Self.drawAspectFill(senderImage, in: fullRect)
            } else {
                UIColor(rgb: 0x2C2C32).setFill()
                cg.fill(fullRect)
            }
            cg.restoreGState()

            // 2. Rounded squircle app icon badge at bottom-right with crisp border & shadow
            let badgeSide: CGFloat = 68.0
            let badgeRect = CGRect(x: side - badgeSide - 4.0, y: side - badgeSide - 4.0, width: badgeSide, height: badgeSide)
            let badgeRadius: CGFloat = badgeSide * 0.26

            cg.saveGState()
            cg.setShadow(offset: CGSize(width: 0.0, height: 2.0), blur: 6.0, color: UIColor(white: 0.0, alpha: 0.45).cgColor)
            let bgPath = UIBezierPath(roundedRect: badgeRect.insetBy(dx: -3.0, dy: -3.0), cornerRadius: badgeRadius + 2.5)
            UIColor.black.withAlphaComponent(0.72).setFill()
            bgPath.fill()
            cg.restoreGState()

            cg.saveGState()
            UIBezierPath(roundedRect: badgeRect, cornerRadius: badgeRadius).addClip()
            appIconImage.draw(in: badgeRect)
            cg.restoreGState()

            let borderPath = UIBezierPath(roundedRect: badgeRect, cornerRadius: badgeRadius)
            UIColor(white: 1.0, alpha: 0.22).setStroke()
            borderPath.lineWidth = 2.0
            borderPath.stroke()
        }
        return rendered.pngData()
    }

    private static func drawAspectFill(_ image: UIImage, in rect: CGRect) {
        let imgSize = image.size
        guard imgSize.width > 0.0, imgSize.height > 0.0 else {
            image.draw(in: rect)
            return
        }
        let scale = max(rect.width / imgSize.width, rect.height / imgSize.height)
        let w = imgSize.width * scale
        let h = imgSize.height * scale
        let drawRect = CGRect(x: rect.midX - w * 0.5, y: rect.midY - h * 0.5, width: w, height: h)
        image.draw(in: drawRect)
    }
}

/// Apple Liquid Glass Notification Avatar & App Icon customization studio.
final class GGNotificationAvatarController: ViewController {
    private let context: AccountContext
    private var presentationData: PresentationData
    private var presentationDataDisposable: Disposable?
    private var peerDisposable: Disposable?

    private let scrollView = UIScrollView()
    private let contentView = UIView()

    // Live iOS Notification Banner Preview (Liquid Glass)
    private let previewGlassContainer = GlassBackgroundContainerView()
    private let previewGlassView = GlassBackgroundView()
    private let previewAvatarHost = UIView()
    private let previewAvatarNode = AvatarNode(font: avatarPlaceholderFont(size: 18.0))
    private let previewFullIconView = UIImageView()
    private let previewBadgeWrap = UIView()
    private let previewBadgeIconView = UIImageView()
    private let previewTitleLabel = UILabel()
    private let previewBodyLabel = UILabel()
    private let previewTimeLabel = UILabel()

    // Mode selector (Avatar + Icon / Avatar Only / Icon Only)
    private let modeGlassContainer = GlassBackgroundContainerView()
    private let modeGlassView = GlassBackgroundView()
    private let modeIndicator = UIView()
    private let modeButtons: [UIButton] = [UIButton(type: .system), UIButton(type: .system), UIButton(type: .system)]

    // App Icon grid
    private let gridSectionLabel = UILabel()
    private let gridGlassContainer = GlassBackgroundContainerView()
    private let gridGlassView = GlassBackgroundView()
    private var iconTiles: [GGNotificationIconTile] = []

    // Test Notification button
    private let testButton = UIButton(type: .system)

    private var allIcons: [PresentationAppIcon] = []
    private var selectedMode: String = GGSideloadPushSettings.avatarMode.value
    private var selectedIconName: String = GGSideloadPushSettings.avatarBadgeIcon.value
    private var lastLayout: ContainerViewLayout?

    private let modes: [String] = ["senderWithAppBadge", "senderOnly", "appIconOnly"]

    private var isCyrillic: Bool {
        let code = self.presentationData.strings.baseLanguageCode.lowercased()
        return code.hasPrefix("ru") || code.hasPrefix("uk") || code.hasPrefix("be") || code.hasPrefix("kk")
    }

    init(context: AccountContext) {
        self.context = context
        self.presentationData = context.sharedContext.currentPresentationData.with { $0 }
        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationData: self.presentationData))
        self.title = self.isCyrillic ? "Аватарка уведомления" : "Notification Avatar"

        self.presentationDataDisposable = (context.sharedContext.presentationData
        |> deliverOnMainQueue).start(next: { [weak self] data in
            guard let self else {
                return
            }
            self.presentationData = data
            self.navigationBar?.updatePresentationData(NavigationBarPresentationData(presentationData: data), transition: .immediate)
            self.applyTheme()
        })
    }

    required init(coder aDecoder: NSCoder) {
        preconditionFailure()
    }

    deinit {
        self.presentationDataDisposable?.dispose()
        self.peerDisposable?.dispose()
    }

    override func loadDisplayNode() {
        self.displayNode = ASDisplayNode()
        let root = self.displayNode.view

        self.scrollView.alwaysBounceVertical = true
        self.scrollView.showsVerticalScrollIndicator = false
        root.addSubview(self.scrollView)
        self.scrollView.addSubview(self.contentView)

        // 1. Live iOS Banner Preview
        self.previewGlassContainer.isUserInteractionEnabled = false
        self.contentView.addSubview(self.previewGlassContainer)
        self.previewGlassContainer.contentView.addSubview(self.previewGlassView)

        self.previewAvatarHost.backgroundColor = .clear
        self.contentView.addSubview(self.previewAvatarHost)

        self.previewAvatarNode.frame = CGRect(x: 0.0, y: 0.0, width: 44.0, height: 44.0)
        self.previewAvatarNode.updateSize(size: CGSize(width: 44.0, height: 44.0))
        self.previewAvatarHost.addSubview(self.previewAvatarNode.view)

        self.previewFullIconView.contentMode = .scaleAspectFill
        self.previewFullIconView.layer.cornerRadius = 11.0
        self.previewFullIconView.layer.cornerCurve = .continuous
        self.previewFullIconView.clipsToBounds = true
        self.previewFullIconView.isHidden = true
        self.previewAvatarHost.addSubview(self.previewFullIconView)

        self.previewBadgeWrap.layer.cornerRadius = 5.5
        self.previewBadgeWrap.layer.cornerCurve = .continuous
        self.previewBadgeWrap.layer.borderWidth = 1.0
        self.previewBadgeWrap.layer.shadowColor = UIColor.black.cgColor
        self.previewBadgeWrap.layer.shadowOpacity = 0.35
        self.previewBadgeWrap.layer.shadowRadius = 3.0
        self.previewBadgeWrap.layer.shadowOffset = CGSize(width: 0.0, height: 1.0)
        self.previewAvatarHost.addSubview(self.previewBadgeWrap)

        self.previewBadgeIconView.contentMode = .scaleAspectFill
        self.previewBadgeIconView.layer.cornerRadius = 5.0
        self.previewBadgeIconView.layer.cornerCurve = .continuous
        self.previewBadgeIconView.clipsToBounds = true
        self.previewBadgeWrap.addSubview(self.previewBadgeIconView)

        self.previewTitleLabel.text = "Ghostgram"
        self.previewTitleLabel.font = UIFont.systemFont(ofSize: 15.0, weight: .semibold)
        self.contentView.addSubview(self.previewTitleLabel)

        self.previewBodyLabel.text = self.isCyrillic ? "Привет, как тебе новая аватарка пушей?" : "Hey, how do you like the new push avatar?"
        self.previewBodyLabel.font = UIFont.systemFont(ofSize: 14.0, weight: .regular)
        self.previewBodyLabel.numberOfLines = 2
        self.contentView.addSubview(self.previewBodyLabel)

        self.previewTimeLabel.text = self.isCyrillic ? "сейчас" : "now"
        self.previewTimeLabel.font = UIFont.systemFont(ofSize: 12.0, weight: .regular)
        self.previewTimeLabel.textAlignment = .right
        self.contentView.addSubview(self.previewTimeLabel)

        // 2. Mode Segmented Liquid Glass Control
        self.modeGlassContainer.isUserInteractionEnabled = false
        self.contentView.addSubview(self.modeGlassContainer)
        self.modeGlassContainer.contentView.addSubview(self.modeGlassView)

        self.modeIndicator.layer.cornerCurve = .continuous
        self.modeIndicator.isUserInteractionEnabled = false
        self.contentView.addSubview(self.modeIndicator)

        let modeTitles = self.isCyrillic
            ? ["Ава + иконка", "Только ава", "Только иконка"]
            : ["Avatar + Icon", "Avatar Only", "Icon Only"]
        for (idx, btn) in self.modeButtons.enumerated() {
            btn.tag = idx
            btn.setTitle(modeTitles[idx], for: .normal)
            btn.titleLabel?.font = UIFont.systemFont(ofSize: 13.0, weight: .semibold)
            btn.titleLabel?.adjustsFontSizeToFitWidth = true
            btn.titleLabel?.minimumScaleFactor = 0.8
            btn.addTarget(self, action: #selector(self.modeTapped(_:)), for: .touchUpInside)
            self.contentView.addSubview(btn)
        }

        // 3. Icon Picker Grid
        self.gridSectionLabel.text = self.isCyrillic ? "ИКОНКА ПРИЛОЖЕНИЯ НА УВЕДОМЛЕНИИ" : "NOTIFICATION APP ICON"
        self.gridSectionLabel.font = UIFont.systemFont(ofSize: 12.0, weight: .semibold)
        self.contentView.addSubview(self.gridSectionLabel)

        self.gridGlassContainer.isUserInteractionEnabled = false
        self.contentView.addSubview(self.gridGlassContainer)
        self.gridGlassContainer.contentView.addSubview(self.gridGlassView)

        self.allIcons = self.context.sharedContext.applicationBindings.getAvailableAlternateIcons()
        self.buildIconTiles()

        // 4. Test Push Button
        var testCfg = UIButton.Configuration.filled()
        testCfg.cornerStyle = .capsule
        testCfg.image = UIImage(systemName: "bell.badge.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 14.0, weight: .semibold))
        testCfg.imagePadding = 8.0
        var testAttr = AttributedString(self.isCyrillic ? "Отправить тестовое уведомление" : "Send Test Notification")
        testAttr.font = UIFont.systemFont(ofSize: 15.0, weight: .semibold)
        testCfg.attributedTitle = testAttr
        self.testButton.configuration = testCfg
        self.testButton.addTarget(self, action: #selector(self.testPushTapped), for: .touchUpInside)
        self.contentView.addSubview(self.testButton)

        // Load user's own avatar for the live preview banner
        self.peerDisposable = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: self.context.account.peerId))
        |> deliverOnMainQueue).start(next: { [weak self] peer in
            guard let self, let peer else {
                return
            }
            self.previewAvatarNode.setPeer(context: self.context, theme: self.presentationData.theme, peer: peer, displayDimensions: CGSize(width: 44.0, height: 44.0))
        })

        self.applyTheme()
        self.refreshPreview(animated: false)
        self.displayNodeDidLoad()
    }

    private func buildIconTiles() {
        for tile in self.iconTiles {
            tile.removeFromSuperview()
        }
        self.iconTiles.removeAll()

        let strings = self.presentationData.strings
        let activeIconName = self.context.sharedContext.applicationBindings.getAlternateIconName()
            ?? self.allIcons.first(where: { $0.isDefault })?.name ?? "Ghost"
        let activeImage = self.allIcons.first(where: { $0.name == activeIconName })
            .flatMap { UIImage(named: $0.imageName, in: getAppBundle(), compatibleWith: nil) }

        // Tile 0: "Auto / Default" (follows active app icon)
        let autoTile = GGNotificationIconTile(
            iconName: "",
            title: self.isCyrillic ? "Авто" : "Auto",
            image: activeImage
        )
        autoTile.onTap = { [weak self] in
            self?.selectIcon(name: "")
        }
        self.contentView.addSubview(autoTile)
        self.iconTiles.append(autoTile)

        for icon in self.allIcons {
            let img = UIImage(named: icon.imageName, in: getAppBundle(), compatibleWith: nil)
            let title = GGNotificationAvatarHelper.iconDisplayName(name: icon.name, icons: self.allIcons, strings: strings, isCyrillic: self.isCyrillic)
            let tile = GGNotificationIconTile(iconName: icon.name, title: title, image: img)
            tile.onTap = { [weak self] in
                self?.selectIcon(name: icon.name)
            }
            self.contentView.addSubview(tile)
            self.iconTiles.append(tile)
        }
    }

    private func selectIcon(name: String) {
        let feedback = UIImpactFeedbackGenerator(style: .light)
        feedback.impactOccurred()
        self.selectedIconName = name
        GGSideloadPushSettings.showAvatars.set(true)
        GGSideloadPushSettings.avatarBadgeIcon.set(name)
        if self.selectedMode == "senderOnly" {
            self.selectedMode = "senderWithAppBadge"
            GGSideloadPushSettings.avatarMode.set("senderWithAppBadge")
        }
        self.refreshSelectionStates(animated: true)
        self.refreshPreview(animated: true)
    }

    @objc private func modeTapped(_ sender: UIButton) {
        guard self.modes.indices.contains(sender.tag) else {
            return
        }
        let feedback = UIImpactFeedbackGenerator(style: .light)
        feedback.impactOccurred()
        self.selectedMode = self.modes[sender.tag]
        GGSideloadPushSettings.showAvatars.set(true)
        GGSideloadPushSettings.avatarMode.set(self.selectedMode)
        self.refreshSelectionStates(animated: true)
        self.refreshPreview(animated: true)
    }

    @objc private func testPushTapped() {
        let feedback = UIImpactFeedbackGenerator(style: .medium)
        feedback.impactOccurred()
        GGLocalNotificationDispatcher.shared.sendTestLocalNotification(context: self.context) { _ in }
    }

    private func resolvedPreviewAppIconImage() -> UIImage? {
        let targetName: String
        if !self.selectedIconName.isEmpty {
            targetName = self.selectedIconName
        } else {
            targetName = self.context.sharedContext.applicationBindings.getAlternateIconName()
                ?? self.allIcons.first(where: { $0.isDefault })?.name ?? "Ghost"
        }
        guard let icon = self.allIcons.first(where: { $0.name == targetName }) ?? self.allIcons.first else {
            return nil
        }
        return UIImage(named: icon.imageName, in: getAppBundle(), compatibleWith: nil)
    }

    private func refreshPreview(animated: Bool) {
        let appIcon = self.resolvedPreviewAppIconImage()
        self.previewFullIconView.image = appIcon
        self.previewBadgeIconView.image = appIcon

        let isIconOnly = (self.selectedMode == "appIconOnly")
        let showsBadge = (self.selectedMode == "senderWithAppBadge")

        self.previewAvatarNode.view.isHidden = isIconOnly
        self.previewFullIconView.isHidden = !isIconOnly
        self.previewBadgeWrap.isHidden = !showsBadge

        if animated {
            self.previewAvatarHost.transform = CGAffineTransform(scaleX: 0.86, y: 0.86)
            UIView.animate(withDuration: 0.40, delay: 0.0, usingSpringWithDamping: 0.68, initialSpringVelocity: 0.6, options: [.allowUserInteraction], animations: {
                self.previewAvatarHost.transform = .identity
            })
        }
    }

    private func refreshSelectionStates(animated: Bool) {
        let theme = self.presentationData.theme
        let accent = theme.list.itemAccentColor
        let selectedIdx = self.modes.firstIndex(of: self.selectedMode) ?? 0
        for (idx, btn) in self.modeButtons.enumerated() {
            btn.setTitleColor(idx == selectedIdx ? theme.list.itemPrimaryTextColor : theme.list.itemSecondaryTextColor, for: .normal)
        }
        for tile in self.iconTiles {
            tile.updateSelection(selected: tile.iconName == self.selectedIconName, theme: theme, accent: accent)
        }
        if let layout = self.lastLayout {
            if animated {
                UIView.animate(withDuration: 0.30, delay: 0.0, usingSpringWithDamping: 0.80, initialSpringVelocity: 0.4, options: [.allowUserInteraction], animations: {
                    self.updateModeIndicatorFrame(layout: layout)
                })
            } else {
                self.updateModeIndicatorFrame(layout: layout)
            }
        }
    }

    private func applyTheme() {
        guard self.isNodeLoaded else {
            return
        }
        let theme = self.presentationData.theme
        let isDark = theme.overallDarkAppearance
        self.displayNode.backgroundColor = isDark ? UIColor.black : theme.list.blocksBackgroundColor
        self.scrollView.backgroundColor = .clear

        self.previewTitleLabel.textColor = theme.list.itemPrimaryTextColor
        self.previewBodyLabel.textColor = theme.list.itemPrimaryTextColor.withAlphaComponent(0.88)
        self.previewTimeLabel.textColor = theme.list.itemSecondaryTextColor
        self.previewBadgeWrap.layer.borderColor = (isDark ? UIColor(white: 1.0, alpha: 0.22) : UIColor(white: 0.0, alpha: 0.14)).cgColor
        self.previewBadgeWrap.backgroundColor = isDark ? UIColor.black : UIColor.white

        self.modeIndicator.backgroundColor = isDark ? UIColor(white: 1.0, alpha: 0.16) : UIColor(white: 0.0, alpha: 0.09)
        self.gridSectionLabel.textColor = theme.list.itemSecondaryTextColor

        var testCfg = self.testButton.configuration ?? UIButton.Configuration.filled()
        testCfg.baseBackgroundColor = theme.list.itemAccentColor
        testCfg.baseForegroundColor = .white
        self.testButton.configuration = testCfg

        self.refreshSelectionStates(animated: false)
        if let layout = self.lastLayout {
            self.updateLayout(layout)
        }
    }

    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        self.lastLayout = layout
        self.updateLayout(layout)
    }

    private func updateModeIndicatorFrame(layout: ContainerViewLayout) {
        let side: CGFloat = 16.0 + layout.safeInsets.left
        let modeW = max(120.0, layout.size.width - side * 2.0)
        let segW = (modeW - 8.0) / CGFloat(self.modeButtons.count)
        let idx = self.modes.firstIndex(of: self.selectedMode) ?? 0
        let modeY = self.modeGlassContainer.frame.minY
        self.modeIndicator.frame = CGRect(x: side + 4.0 + CGFloat(idx) * segW, y: modeY + 4.0, width: segW, height: 34.0)
        self.modeIndicator.layer.cornerRadius = 17.0
    }

    private func updateLayout(_ layout: ContainerViewLayout) {
        let w = layout.size.width
        let top = self.navigationLayout(layout: layout).navigationFrame.maxY
        let bottomSafe = max(layout.intrinsicInsets.bottom, layout.safeInsets.bottom)
        let isDark = self.presentationData.theme.overallDarkAppearance

        self.scrollView.frame = CGRect(x: 0.0, y: top, width: w, height: max(0.0, layout.size.height - top))
        let side: CGFloat = 16.0 + layout.safeInsets.left
        let contentW = max(120.0, w - side * 2.0)

        var y: CGFloat = 16.0

        // 1. Live iOS Banner Preview Card
        let previewH: CGFloat = 86.0
        let previewFrame = CGRect(x: side, y: y, width: contentW, height: previewH)
        self.previewGlassContainer.frame = previewFrame
        self.previewGlassContainer.update(size: previewFrame.size, isDark: isDark, transition: .immediate)
        self.previewGlassView.frame = CGRect(origin: .zero, size: previewFrame.size)
        self.previewGlassView.update(size: previewFrame.size, cornerRadius: 24.0, isDark: isDark, tintColor: .init(kind: .panel), isInteractive: false, transition: .immediate)

        let avSide: CGFloat = 44.0
        self.previewAvatarHost.frame = CGRect(x: previewFrame.minX + 16.0, y: previewFrame.midY - avSide * 0.5, width: avSide, height: avSide)
        self.previewAvatarNode.frame = self.previewAvatarHost.bounds
        self.previewFullIconView.frame = self.previewAvatarHost.bounds
        let badgeSide: CGFloat = 19.0
        self.previewBadgeWrap.frame = CGRect(x: avSide - badgeSide + 3.0, y: avSide - badgeSide + 3.0, width: badgeSide, height: badgeSide)
        self.previewBadgeIconView.frame = self.previewBadgeWrap.bounds

        let timeW: CGFloat = 56.0
        self.previewTimeLabel.frame = CGRect(x: previewFrame.maxX - 16.0 - timeW, y: previewFrame.minY + 14.0, width: timeW, height: 16.0)
        let textX = self.previewAvatarHost.frame.maxX + 14.0
        self.previewTitleLabel.frame = CGRect(x: textX, y: previewFrame.minY + 14.0, width: max(40.0, self.previewTimeLabel.frame.minX - textX - 6.0), height: 19.0)
        self.previewBodyLabel.frame = CGRect(x: textX, y: self.previewTitleLabel.frame.maxY + 2.0, width: max(40.0, previewFrame.maxX - 16.0 - textX), height: 36.0)

        y = previewFrame.maxY + 14.0

        // 2. Mode selector
        let modeH: CGFloat = 42.0
        let modeFrame = CGRect(x: side, y: y, width: contentW, height: modeH)
        self.modeGlassContainer.frame = modeFrame
        self.modeGlassContainer.update(size: modeFrame.size, isDark: isDark, transition: .immediate)
        self.modeGlassView.frame = CGRect(origin: .zero, size: modeFrame.size)
        self.modeGlassView.update(size: modeFrame.size, cornerRadius: modeH * 0.5, isDark: isDark, tintColor: .init(kind: .panel), isInteractive: false, transition: .immediate)

        let segW = (contentW - 8.0) / CGFloat(self.modeButtons.count)
        for (idx, btn) in self.modeButtons.enumerated() {
            btn.frame = CGRect(x: side + 4.0 + CGFloat(idx) * segW, y: y, width: segW, height: modeH)
        }
        self.updateModeIndicatorFrame(layout: layout)

        y = modeFrame.maxY + 22.0

        // 3. Icon Grid Card
        self.gridSectionLabel.frame = CGRect(x: side + 12.0, y: y, width: contentW - 24.0, height: 16.0)
        y = self.gridSectionLabel.frame.maxY + 8.0

        let columns = 4
        let innerPad: CGFloat = 14.0
        let colGap: CGFloat = 10.0
        let rowGap: CGFloat = 14.0
        let tileW = floor((contentW - innerPad * 2.0 - colGap * CGFloat(columns - 1)) / CGFloat(columns))
        let tileH = tileW + 22.0
        let rows = Int(ceil(Double(self.iconTiles.count) / Double(columns)))
        let gridH = innerPad * 2.0 + CGFloat(max(1, rows)) * tileH + CGFloat(max(0, rows - 1)) * rowGap

        let gridFrame = CGRect(x: side, y: y, width: contentW, height: gridH)
        self.gridGlassContainer.frame = gridFrame
        self.gridGlassContainer.update(size: gridFrame.size, isDark: isDark, transition: .immediate)
        self.gridGlassView.frame = CGRect(origin: .zero, size: gridFrame.size)
        self.gridGlassView.update(size: gridFrame.size, cornerRadius: 24.0, isDark: isDark, tintColor: .init(kind: .panel), isInteractive: false, transition: .immediate)

        for (idx, tile) in self.iconTiles.enumerated() {
            let r = idx / columns
            let c = idx % columns
            let tx = gridFrame.minX + innerPad + CGFloat(c) * (tileW + colGap)
            let ty = gridFrame.minY + innerPad + CGFloat(r) * (tileH + rowGap)
            tile.frame = CGRect(x: tx, y: ty, width: tileW, height: tileH)
        }

        y = gridFrame.maxY + 18.0

        // 4. Test Notification button
        self.testButton.frame = CGRect(x: side, y: y, width: contentW, height: 48.0)
        y = self.testButton.frame.maxY + bottomSafe + 24.0

        self.contentView.frame = CGRect(x: 0.0, y: 0.0, width: w, height: y)
        self.scrollView.contentSize = CGSize(width: w, height: y)
    }
}

private final class GGNotificationIconTile: UIControl {
    let iconName: String
    var onTap: (() -> Void)?

    private let ringView = UIView()
    private let iconImageView = UIImageView()
    private let checkBadge = UIImageView()
    private let titleLabel = UILabel()

    init(iconName: String, title: String, image: UIImage?) {
        self.iconName = iconName
        super.init(frame: .zero)

        self.ringView.layer.cornerCurve = .continuous
        self.ringView.layer.borderWidth = 2.0
        self.ringView.isUserInteractionEnabled = false
        self.addSubview(self.ringView)

        self.iconImageView.image = image
        self.iconImageView.contentMode = .scaleAspectFill
        self.iconImageView.layer.cornerCurve = .continuous
        self.iconImageView.clipsToBounds = true
        self.iconImageView.isUserInteractionEnabled = false
        self.addSubview(self.iconImageView)

        let cfg = UIImage.SymbolConfiguration(pointSize: 16.0, weight: .bold)
        self.checkBadge.image = UIImage(systemName: "checkmark.circle.fill", withConfiguration: cfg)
        self.checkBadge.contentMode = .scaleAspectFit
        self.checkBadge.isHidden = true
        self.checkBadge.isUserInteractionEnabled = false
        self.addSubview(self.checkBadge)

        self.titleLabel.text = title
        self.titleLabel.font = UIFont.systemFont(ofSize: 11.5, weight: .medium)
        self.titleLabel.textAlignment = .center
        self.titleLabel.lineBreakMode = .byTruncatingTail
        self.titleLabel.isUserInteractionEnabled = false
        self.addSubview(self.titleLabel)

        self.addTarget(self, action: #selector(self.pressed), for: .touchUpInside)
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.14, delay: 0.0, options: [.allowUserInteraction], animations: {
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.92, y: 0.92) : .identity
            })
        }
    }

    @objc private func pressed() {
        self.onTap?()
    }

    func updateSelection(selected: Bool, theme: PresentationTheme, accent: UIColor) {
        let isDark = theme.overallDarkAppearance
        self.ringView.layer.borderColor = selected
            ? accent.cgColor
            : (isDark ? UIColor(white: 1.0, alpha: 0.12) : UIColor(white: 0.0, alpha: 0.08)).cgColor
        self.ringView.layer.borderWidth = selected ? 2.2 : 0.75
        self.checkBadge.isHidden = !selected
        self.checkBadge.tintColor = accent
        self.titleLabel.textColor = selected ? theme.list.itemPrimaryTextColor : theme.list.itemSecondaryTextColor
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = self.bounds.width
        let iconSide = max(36.0, w - 8.0)
        let ix = floor((w - iconSide) * 0.5)
        self.ringView.frame = CGRect(x: ix - 3.0, y: 0.0, width: iconSide + 6.0, height: iconSide + 6.0)
        self.ringView.layer.cornerRadius = (iconSide + 6.0) * 0.25
        self.iconImageView.frame = CGRect(x: ix, y: 3.0, width: iconSide, height: iconSide)
        self.iconImageView.layer.cornerRadius = iconSide * 0.24
        self.checkBadge.frame = CGRect(x: self.ringView.frame.maxX - 15.0, y: self.ringView.frame.maxY - 15.0, width: 18.0, height: 18.0)
        self.titleLabel.frame = CGRect(x: 0.0, y: self.ringView.frame.maxY + 4.0, width: w, height: 15.0)
    }
}
