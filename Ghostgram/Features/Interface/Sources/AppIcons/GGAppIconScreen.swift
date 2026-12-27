import Foundation
import UIKit
import PhotosUI
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramPresentationData
import AccountContext
import AppBundle
import GGCore

private var ggGalleryIconPickerKey: UInt8 = 0

/// App icon picker inside Ghostgram settings: custom icon from Gallery (with crop & Home Screen install),
/// Ghostgram Dark & Light icons, and all built-in Telegram icons.
enum GGAppIconScreens {
    static func makeScreen(context: AccountContext) -> ViewController {
        return GGAppIconController(context: context)
    }

    static func currentIconDisplayName(context: AccountContext) -> String {
        let icons = context.sharedContext.applicationBindings.getAvailableAlternateIcons()
        let activeName = GGAppIconScreens.resolvedActiveIconName(context: context, icons: icons)
        let current = icons.first(where: { $0.name == activeName }) ?? icons.first(where: { $0.isDefault })
        guard let current else {
            return GGStrings.Interface.Menu.ghostIconName
        }
        let strings = context.sharedContext.currentPresentationData.with { $0 }.strings
        return GGAppIconScreens.iconDisplayName(current, strings: strings)
    }

    static func resolvedActiveIconName(context: AccountContext, icons: [PresentationAppIcon]) -> String {
        if let systemActive = context.sharedContext.applicationBindings.getAlternateIconName(),
           icons.contains(where: { $0.name == systemActive }) {
            return systemActive
        }
        let saved = GGDockSettings.selectedAppIcon.value
        if !saved.isEmpty, icons.contains(where: { $0.name == saved }) {
            return saved
        }
        if let defaultIcon = icons.first(where: { $0.isDefault }) {
            return defaultIcon.name
        }
        return icons.first?.name ?? "Ghost"
    }

    static func iconDisplayName(_ icon: PresentationAppIcon, strings: PresentationStrings) -> String {
        switch icon.name {
        case "Ghost":
            return GGStrings.Interface.Menu.ghostIconName
        case "GhostLight":
            return GGStrings.Interface.Menu.ghostLightIconName
        case "BlueIcon":
            return strings.Appearance_AppIconDefault
        case "BlackIcon":
            return strings.Appearance_AppIconDefaultX
        case "BlueClassicIcon":
            return strings.Appearance_AppIconClassic
        case "BlackClassicIcon":
            return strings.Appearance_AppIconClassicX
        case "BlueFilledIcon":
            return strings.Appearance_AppIconFilled
        case "BlackFilledIcon":
            return strings.Appearance_AppIconFilledX
        case "WhiteFilled", "WhiteFilledIcon":
            return "White"
        case "New1":
            return strings.Appearance_AppIconNew1
        case "New2":
            return strings.Appearance_AppIconNew2
        case "Premium":
            return strings.Appearance_AppIconPremium
        case "PremiumBlack":
            return strings.Appearance_AppIconBlack
        case "PremiumTurbo":
            return strings.Appearance_AppIconTurbo
        default:
            return icon.name
        }
    }

    fileprivate static func needsHairlineBorder(_ icon: PresentationAppIcon) -> Bool {
        switch icon.name {
        case "GhostLight", "WhiteFilled", "WhiteFilledIcon", "BlueIcon", "BlackIcon", "BlueClassicIcon", "BlackClassicIcon", "Ghost":
            return true
        default:
            return false
        }
    }
}

private final class GGCustomGalleryIconSectionView: UIView {
    private let headerLabel = UILabel()
    private let cardView = UIView()
    private let iconFrameView = UIView()
    private let iconImageView = UIImageView()
    private let placeholderGlyph = UIImageView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let pickButton = UIButton(type: .system)
    private let reinstallButton = UIButton(type: .system)
    private let footerLabel = UILabel()

    private var hasSavedIcon = false

    var onPickPhoto: (() -> Void)?
    var onReinstall: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)

        self.headerLabel.font = UIFont.systemFont(ofSize: 13.0, weight: .regular)
        self.addSubview(self.headerLabel)

        self.cardView.layer.cornerRadius = 16.0
        self.cardView.layer.cornerCurve = .continuous
        self.addSubview(self.cardView)

        self.iconFrameView.clipsToBounds = true
        self.iconFrameView.layer.cornerRadius = 14.0
        self.iconFrameView.layer.cornerCurve = .continuous
        self.cardView.addSubview(self.iconFrameView)

        self.iconImageView.contentMode = .scaleAspectFill
        self.iconFrameView.addSubview(self.iconImageView)

        let symbolConfig = UIImage.SymbolConfiguration(pointSize: 24.0, weight: .medium)
        self.placeholderGlyph.image = UIImage(systemName: "photo.badge.plus", withConfiguration: symbolConfig)
        self.placeholderGlyph.contentMode = .center
        self.iconFrameView.addSubview(self.placeholderGlyph)

        self.titleLabel.font = UIFont.systemFont(ofSize: 16.0, weight: .semibold)
        self.titleLabel.numberOfLines = 1
        self.cardView.addSubview(self.titleLabel)

        self.subtitleLabel.font = UIFont.systemFont(ofSize: 13.0, weight: .regular)
        self.subtitleLabel.numberOfLines = 2
        self.cardView.addSubview(self.subtitleLabel)

        self.pickButton.titleLabel?.font = UIFont.systemFont(ofSize: 14.5, weight: .semibold)
        self.pickButton.layer.cornerRadius = 11.0
        self.pickButton.layer.cornerCurve = .continuous
        self.pickButton.addTarget(self, action: #selector(self.pickTapped), for: .touchUpInside)
        self.cardView.addSubview(self.pickButton)

        self.reinstallButton.titleLabel?.font = UIFont.systemFont(ofSize: 14.5, weight: .medium)
        self.reinstallButton.layer.cornerRadius = 11.0
        self.reinstallButton.layer.cornerCurve = .continuous
        self.reinstallButton.addTarget(self, action: #selector(self.reinstallTapped), for: .touchUpInside)
        self.cardView.addSubview(self.reinstallButton)

        self.footerLabel.font = UIFont.systemFont(ofSize: 12.5, weight: .regular)
        self.footerLabel.numberOfLines = 0
        self.addSubview(self.footerLabel)
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    func configure(saved: (image: UIImage, pngData: Data, label: String)?, presentationData: PresentationData) {
        let theme = presentationData.theme
        self.hasSavedIcon = saved != nil

        self.headerLabel.text = GGStrings.Interface.AppIcon.gallerySection.uppercased()
        self.headerLabel.textColor = theme.list.sectionHeaderTextColor
        self.cardView.backgroundColor = theme.list.itemBlocksBackgroundColor

        self.titleLabel.text = GGStrings.Interface.AppIcon.galleryTitle
        self.titleLabel.textColor = theme.list.itemPrimaryTextColor

        if let saved {
            self.iconImageView.image = saved.image
            self.iconImageView.isHidden = false
            self.placeholderGlyph.isHidden = true
            self.iconFrameView.backgroundColor = .clear
            self.iconFrameView.layer.borderWidth = 0.5
            self.iconFrameView.layer.borderColor = (theme.overallDarkAppearance ? UIColor(white: 1.0, alpha: 0.16) : UIColor(white: 0.0, alpha: 0.12)).cgColor
            self.subtitleLabel.text = saved.label
        } else {
            self.iconImageView.image = nil
            self.iconImageView.isHidden = true
            self.placeholderGlyph.isHidden = false
            self.placeholderGlyph.tintColor = theme.list.itemAccentColor
            self.iconFrameView.backgroundColor = theme.list.itemAccentColor.withAlphaComponent(theme.overallDarkAppearance ? 0.18 : 0.12)
            self.iconFrameView.layer.borderWidth = 1.0
            self.iconFrameView.layer.borderColor = theme.list.itemAccentColor.withAlphaComponent(0.32).cgColor
            self.subtitleLabel.text = GGStrings.Interface.AppIcon.gallerySubtitle
        }
        self.subtitleLabel.textColor = theme.list.itemSecondaryTextColor

        self.pickButton.setTitle(GGStrings.Interface.AppIcon.galleryPick, for: .normal)
        self.pickButton.setTitleColor(.white, for: .normal)
        self.pickButton.backgroundColor = theme.list.itemAccentColor

        self.reinstallButton.isHidden = !self.hasSavedIcon
        self.reinstallButton.setTitle(GGStrings.Interface.AppIcon.galleryReinstall, for: .normal)
        self.reinstallButton.setTitleColor(theme.list.itemAccentColor, for: .normal)
        self.reinstallButton.backgroundColor = theme.list.itemAccentColor.withAlphaComponent(theme.overallDarkAppearance ? 0.18 : 0.11)

        self.footerLabel.text = GGStrings.Interface.AppIcon.galleryFooter
        self.footerLabel.textColor = theme.list.freeTextColor
    }

    func updateLayout(width: CGFloat, sideInset: CGFloat) -> CGFloat {
        let cardWidth = max(0.0, width - sideInset * 2.0)
        let headerSize = self.headerLabel.sizeThatFits(CGSize(width: cardWidth - 32.0, height: 40.0))
        self.headerLabel.frame = CGRect(x: sideInset + 16.0, y: 0.0, width: cardWidth - 32.0, height: ceil(headerSize.height))

        let cardTop = self.headerLabel.frame.maxY + 8.0
        let pad: CGFloat = 14.0
        let iconSide: CGFloat = 60.0
        self.iconFrameView.frame = CGRect(x: pad, y: pad, width: iconSide, height: iconSide)
        self.iconImageView.frame = self.iconFrameView.bounds
        self.placeholderGlyph.frame = self.iconFrameView.bounds

        let textX = self.iconFrameView.frame.maxX + 14.0
        let textWidth = max(60.0, cardWidth - textX - pad)
        let titleSize = self.titleLabel.sizeThatFits(CGSize(width: textWidth, height: 30.0))
        let subtitleSize = self.subtitleLabel.sizeThatFits(CGSize(width: textWidth, height: 44.0))
        let totalTextHeight = ceil(titleSize.height) + 3.0 + ceil(subtitleSize.height)
        let textTop = pad + max(0.0, floor((iconSide - totalTextHeight) * 0.5))
        self.titleLabel.frame = CGRect(x: textX, y: textTop, width: textWidth, height: ceil(titleSize.height))
        self.subtitleLabel.frame = CGRect(x: textX, y: self.titleLabel.frame.maxY + 3.0, width: textWidth, height: ceil(subtitleSize.height))

        let buttonTop = max(self.iconFrameView.frame.maxY, self.subtitleLabel.frame.maxY) + 14.0
        let buttonHeight: CGFloat = 40.0
        let buttonsWidth = max(100.0, cardWidth - pad * 2.0)
        if self.hasSavedIcon {
            let spacing: CGFloat = 10.0
            let halfWidth = floor((buttonsWidth - spacing) * 0.5)
            self.pickButton.frame = CGRect(x: pad, y: buttonTop, width: halfWidth, height: buttonHeight)
            self.reinstallButton.frame = CGRect(x: pad + halfWidth + spacing, y: buttonTop, width: buttonsWidth - halfWidth - spacing, height: buttonHeight)
        } else {
            self.pickButton.frame = CGRect(x: pad, y: buttonTop, width: buttonsWidth, height: buttonHeight)
        }

        let cardHeight = buttonTop + buttonHeight + pad
        self.cardView.frame = CGRect(x: sideInset, y: cardTop, width: cardWidth, height: cardHeight)

        let footerSize = self.footerLabel.sizeThatFits(CGSize(width: cardWidth - 32.0, height: 200.0))
        self.footerLabel.frame = CGRect(x: sideInset + 16.0, y: self.cardView.frame.maxY + 8.0, width: cardWidth - 32.0, height: ceil(footerSize.height))
        return self.footerLabel.frame.maxY
    }

    @objc private func pickTapped() {
        self.onPickPhoto?()
    }

    @objc private func reinstallTapped() {
        self.onReinstall?()
    }
}

private final class GGAppIconTileControl: UIControl {
    let icon: PresentationAppIcon

    private let ringView = UIView()
    private let iconContainer = UIView()
    private let imageView = UIImageView()
    private let badgeView = UIView()
    private let badgeCheck = UIImageView()
    private let titleLabel = UILabel()

    var onSelect: ((PresentationAppIcon) -> Void)?

    init(icon: PresentationAppIcon) {
        self.icon = icon
        super.init(frame: .zero)

        self.ringView.isUserInteractionEnabled = false
        self.ringView.backgroundColor = .clear
        self.ringView.layer.cornerCurve = .continuous
        self.addSubview(self.ringView)

        self.iconContainer.isUserInteractionEnabled = false
        self.iconContainer.clipsToBounds = true
        self.iconContainer.layer.cornerCurve = .continuous
        self.addSubview(self.iconContainer)

        self.imageView.isUserInteractionEnabled = false
        self.imageView.contentMode = .scaleAspectFill
        self.imageView.image = UIImage(named: icon.imageName, in: getAppBundle(), compatibleWith: nil)
        self.iconContainer.addSubview(self.imageView)

        self.badgeView.isUserInteractionEnabled = false
        self.badgeView.isHidden = true
        self.addSubview(self.badgeView)

        self.badgeCheck.isUserInteractionEnabled = false
        self.badgeCheck.contentMode = .scaleAspectFit
        let checkConfig = UIImage.SymbolConfiguration(pointSize: 10.0, weight: .bold)
        self.badgeCheck.image = UIImage(systemName: "checkmark", withConfiguration: checkConfig)
        self.badgeCheck.tintColor = .white
        self.badgeView.addSubview(self.badgeCheck)

        self.titleLabel.isUserInteractionEnabled = false
        self.titleLabel.textAlignment = .center
        self.titleLabel.numberOfLines = 2
        self.titleLabel.lineBreakMode = .byTruncatingTail
        self.addSubview(self.titleLabel)

        self.addTarget(self, action: #selector(self.touchDown), for: [.touchDown, .touchDragEnter])
        self.addTarget(self, action: #selector(self.touchUp), for: [.touchUpOutside, .touchCancel, .touchDragExit])
        self.addTarget(self, action: #selector(self.tapped), for: .touchUpInside)
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    func update(title: String, selected: Bool, theme: PresentationTheme) {
        self.titleLabel.text = title
        self.titleLabel.font = UIFont.systemFont(ofSize: 11.5, weight: selected ? .semibold : .regular)
        self.titleLabel.textColor = selected ? theme.list.itemAccentColor : theme.list.itemPrimaryTextColor

        if selected {
            self.ringView.layer.borderWidth = 2.5
            self.ringView.layer.borderColor = theme.list.itemAccentColor.cgColor
            self.badgeView.isHidden = false
            self.badgeView.backgroundColor = theme.list.itemAccentColor
            self.badgeView.layer.borderWidth = 2.0
            self.badgeView.layer.borderColor = theme.list.itemBlocksBackgroundColor.cgColor
        } else {
            self.ringView.layer.borderWidth = 0.0
            self.ringView.layer.borderColor = UIColor.clear.cgColor
            self.badgeView.isHidden = true
        }

        if GGAppIconScreens.needsHairlineBorder(self.icon) {
            self.iconContainer.layer.borderWidth = 0.5
            self.iconContainer.layer.borderColor = (theme.overallDarkAppearance ? UIColor(white: 1.0, alpha: 0.16) : UIColor(white: 0.0, alpha: 0.12)).cgColor
        } else {
            self.iconContainer.layer.borderWidth = 0.0
            self.iconContainer.layer.borderColor = UIColor.clear.cgColor
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let iconSide: CGFloat = min(64.0, max(54.0, floor(self.bounds.width - 14.0)))
        let iconOriginX = floor((self.bounds.width - iconSide) * 0.5)
        let iconOriginY: CGFloat = 6.0
        let iconFrame = CGRect(x: iconOriginX, y: iconOriginY, width: iconSide, height: iconSide)

        let ringInset: CGFloat = 4.0
        self.ringView.frame = iconFrame.insetBy(dx: -ringInset, dy: -ringInset)
        self.ringView.layer.cornerRadius = floor(iconSide * 0.225) + ringInset

        self.iconContainer.frame = iconFrame
        self.iconContainer.layer.cornerRadius = floor(iconSide * 0.225)
        self.imageView.frame = self.iconContainer.bounds

        let badgeSide: CGFloat = 20.0
        self.badgeView.frame = CGRect(
            x: iconFrame.maxX - badgeSide * 0.65,
            y: iconFrame.maxY - badgeSide * 0.65,
            width: badgeSide,
            height: badgeSide
        )
        self.badgeView.layer.cornerRadius = badgeSide * 0.5
        self.badgeCheck.frame = self.badgeView.bounds.insetBy(dx: 4.0, dy: 4.0)

        let labelTop = iconFrame.maxY + 8.0
        self.titleLabel.frame = CGRect(x: 2.0, y: labelTop, width: max(0.0, self.bounds.width - 4.0), height: max(0.0, self.bounds.height - labelTop))
    }

    @objc private func touchDown() {
        UIView.animate(withDuration: 0.14, delay: 0.0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.iconContainer.transform = CGAffineTransform(scaleX: 0.91, y: 0.91)
        }
    }

    @objc private func touchUp() {
        UIView.animate(withDuration: 0.34, delay: 0.0, usingSpringWithDamping: 0.62, initialSpringVelocity: 0.4, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.iconContainer.transform = .identity
        }
    }

    @objc private func tapped() {
        self.touchUp()
        self.onSelect?(self.icon)
    }
}

private final class GGAppIconSectionView: UIView {
    private let headerLabel = UILabel()
    private let cardView = UIView()
    private var tiles: [GGAppIconTileControl] = []

    var onSelect: ((PresentationAppIcon) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.headerLabel.font = UIFont.systemFont(ofSize: 13.0, weight: .regular)
        self.addSubview(self.headerLabel)

        self.cardView.layer.cornerRadius = 16.0
        self.cardView.layer.cornerCurve = .continuous
        self.addSubview(self.cardView)
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    func configure(header: String, icons: [PresentationAppIcon], selectedName: String, presentationData: PresentationData) {
        self.headerLabel.text = header.uppercased()
        self.headerLabel.textColor = presentationData.theme.list.sectionHeaderTextColor
        self.cardView.backgroundColor = presentationData.theme.list.itemBlocksBackgroundColor

        if self.tiles.map(\.icon.name) != icons.map(\.name) {
            self.tiles.forEach { $0.removeFromSuperview() }
            self.tiles = icons.map { icon in
                let tile = GGAppIconTileControl(icon: icon)
                tile.onSelect = { [weak self] picked in
                    self?.onSelect?(picked)
                }
                self.cardView.addSubview(tile)
                return tile
            }
        }

        for tile in self.tiles {
            let title = GGAppIconScreens.iconDisplayName(tile.icon, strings: presentationData.strings)
            tile.update(title: title, selected: tile.icon.name == selectedName, theme: presentationData.theme)
        }
    }

    func updateLayout(width: CGFloat, sideInset: CGFloat) -> CGFloat {
        let cardWidth = max(0.0, width - sideInset * 2.0)
        let headerSize = self.headerLabel.sizeThatFits(CGSize(width: cardWidth - 16.0, height: 40.0))
        self.headerLabel.frame = CGRect(x: sideInset + 16.0, y: 0.0, width: cardWidth - 32.0, height: ceil(headerSize.height))

        let cardTop = self.headerLabel.frame.maxY + 8.0
        let innerPaddingX: CGFloat = 12.0
        let innerPaddingY: CGFloat = 14.0
        let availableWidth = max(120.0, cardWidth - innerPaddingX * 2.0)
        let columns: Int
        if self.tiles.count <= 2 {
            columns = max(2, self.tiles.count)
        } else {
            columns = cardWidth >= 460.0 ? 5 : (cardWidth >= 340.0 ? 4 : 3)
        }
        let colSpacing: CGFloat = 8.0
        let rowSpacing: CGFloat = 12.0
        let tileWidth = floor((availableWidth - colSpacing * CGFloat(columns - 1)) / CGFloat(columns))
        let tileHeight: CGFloat = 104.0

        let rowCount = max(1, (self.tiles.count + columns - 1) / columns)
        for (index, tile) in self.tiles.enumerated() {
            let row = index / columns
            let col = index % columns
            let x = innerPaddingX + CGFloat(col) * (tileWidth + colSpacing)
            let y = innerPaddingY + CGFloat(row) * (tileHeight + rowSpacing)
            tile.frame = CGRect(x: x, y: y, width: tileWidth, height: tileHeight)
        }

        let cardHeight = innerPaddingY * 2.0 + CGFloat(rowCount) * tileHeight + CGFloat(max(0, rowCount - 1)) * rowSpacing
        self.cardView.frame = CGRect(x: sideInset, y: cardTop, width: cardWidth, height: cardHeight)
        return self.cardView.frame.maxY
    }
}

private final class GGAppIconController: ViewController {
    private let context: AccountContext
    private var presentationData: PresentationData
    private var presentationDataDisposable: Disposable?

    private let scrollView = UIScrollView()
    private let gallerySection = GGCustomGalleryIconSectionView()
    private let ghostSection = GGAppIconSectionView()
    private let telegramSection = GGAppIconSectionView()

    private var allIcons: [PresentationAppIcon] = []
    private var selectedIconName: String = "Ghost"
    private var savedGalleryIcon: (image: UIImage, pngData: Data, label: String)?
    private var lastLayout: ContainerViewLayout?

    init(context: AccountContext) {
        self.context = context
        self.presentationData = context.sharedContext.currentPresentationData.with { $0 }
        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationData: self.presentationData))
        self.title = GGStrings.Interface.Menu.appIcon
        self.reloadIconsState()

        self.presentationDataDisposable = (context.sharedContext.presentationData
        |> deliverOnMainQueue).start(next: { [weak self] data in
            guard let self else {
                return
            }
            self.presentationData = data
            self.navigationBar?.updatePresentationData(NavigationBarPresentationData(presentationData: data), transition: .immediate)
            self.applyState()
        })
    }

    required init(coder aDecoder: NSCoder) {
        preconditionFailure()
    }

    deinit {
        self.presentationDataDisposable?.dispose()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        self.reloadIconsState()
        self.applyState()
    }

    private func reloadIconsState() {
        self.allIcons = self.context.sharedContext.applicationBindings.getAvailableAlternateIcons()
        self.savedGalleryIcon = GGCustomAppIconStore.load()
        self.selectedIconName = GGAppIconScreens.resolvedActiveIconName(context: self.context, icons: self.allIcons)
    }

    override func loadDisplayNode() {
        self.displayNode = ASDisplayNode()
        self.scrollView.alwaysBounceVertical = true
        self.scrollView.showsVerticalScrollIndicator = true
        self.displayNode.view.addSubview(self.scrollView)

        self.gallerySection.onPickPhoto = { [weak self] in
            self?.pickGalleryPhoto()
        }
        self.gallerySection.onReinstall = { [weak self] in
            guard let self, let saved = self.savedGalleryIcon else {
                return
            }
            self.installCustomProfile(pngData: saved.pngData, label: saved.label, shareOnly: false)
        }
        self.ghostSection.onSelect = { [weak self] icon in
            self?.selectIcon(icon)
        }
        self.telegramSection.onSelect = { [weak self] icon in
            self?.selectIcon(icon)
        }

        self.scrollView.addSubview(self.gallerySection)
        self.scrollView.addSubview(self.ghostSection)
        self.scrollView.addSubview(self.telegramSection)

        self.applyState()
        self.displayNodeDidLoad()
    }

    private func applyState() {
        guard self.isNodeLoaded else {
            return
        }
        let theme = self.presentationData.theme
        self.displayNode.backgroundColor = theme.list.blocksBackgroundColor
        self.scrollView.backgroundColor = theme.list.blocksBackgroundColor

        self.gallerySection.configure(saved: self.savedGalleryIcon, presentationData: self.presentationData)

        let ghostIcons = self.allIcons.filter { $0.name == "Ghost" || $0.name == "GhostLight" }
        let telegramIcons = self.allIcons.filter { $0.name != "Ghost" && $0.name != "GhostLight" }

        self.ghostSection.isHidden = ghostIcons.isEmpty
        if !ghostIcons.isEmpty {
            self.ghostSection.configure(
                header: GGStrings.Interface.AppIcon.ghostgramSection,
                icons: ghostIcons,
                selectedName: self.selectedIconName,
                presentationData: self.presentationData
            )
        }

        self.telegramSection.isHidden = telegramIcons.isEmpty
        if !telegramIcons.isEmpty {
            self.telegramSection.configure(
                header: GGStrings.Interface.AppIcon.telegramSection,
                icons: telegramIcons,
                selectedName: self.selectedIconName,
                presentationData: self.presentationData
            )
        }

        if let layout = self.lastLayout {
            self.layoutContent(layout)
        }
    }

    private func pickGalleryPhoto() {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 1
        let picker = PHPickerViewController(configuration: config)
        let delegate = GGPhotoThumbnailPickerDelegate(maxPixelSize: 2048, completion: { [weak self] image in
            Queue.mainQueue().async {
                self?.presentCropper(for: image)
            }
        })
        picker.delegate = delegate
        objc_setAssociatedObject(picker, &ggGalleryIconPickerKey, delegate, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        ggPresentNative(picker, from: self)
    }

    private func presentCropper(for image: UIImage) {
        let initialLabel = self.savedGalleryIcon?.label ?? "Ghostgram"
        let cropper = GGCustomAppIconCropController(
            image: image,
            initialLabel: initialLabel,
            theme: self.presentationData.theme,
            strings: self.presentationData.strings,
            onComplete: { [weak self] pngData, label, shareOnly in
                guard let self else {
                    return
                }
                GGCustomAppIconStore.save(pngData: pngData, label: label)
                self.savedGalleryIcon = GGCustomAppIconStore.load()
                self.applyState()
                self.installCustomProfile(pngData: pngData, label: label, shareOnly: shareOnly)
            }
        )
        let nav = UINavigationController(rootViewController: cropper)
        nav.modalPresentationStyle = .fullScreen
        ggPresentNative(nav, from: self)
    }

    private func installCustomProfile(pngData: Data, label: String, shareOnly: Bool) {
        guard let profileData = GGAppIconProfileBuilder.buildProfileData(pngData: pngData, label: label) else {
            self.present(ggToast(context: self.context, text: GGStrings.Interface.AppIcon.failed), in: .window(.root))
            return
        }

        if shareOnly {
            self.shareProfile(profileData: profileData)
            return
        }

        GGAppIconProfileServer.shared.serveAndOpen(profileData: profileData, label: label) { [weak self] opened in
            guard let self else {
                return
            }
            if opened {
                let alert = UIAlertController(
                    title: GGStrings.Interface.AppIcon.profileHintTitle,
                    message: GGStrings.Interface.AppIcon.profileHintBody,
                    preferredStyle: .alert
                )
                alert.addAction(UIAlertAction(title: self.presentationData.strings.Common_OK, style: .default))
                ggPresentNative(alert, from: self)
            } else {
                self.shareProfile(profileData: profileData)
            }
        }
    }

    private func shareProfile(profileData: Data) {
        guard let fileURL = GGAppIconProfileBuilder.writeTemporaryProfileFile(profileData: profileData) else {
            self.present(ggToast(context: self.context, text: GGStrings.Interface.AppIcon.failed), in: .window(.root))
            return
        }
        let activity = UIActivityViewController(activityItems: [fileURL], applicationActivities: nil)
        ggPresentNative(activity, from: self)
    }

    private func selectIcon(_ icon: PresentationAppIcon) {
        guard icon.name != self.selectedIconName else {
            return
        }
        let previous = self.selectedIconName
        self.selectedIconName = icon.name
        self.applyState()

        let feedback = UIImpactFeedbackGenerator(style: .light)
        feedback.impactOccurred()

        let targetName: String? = icon.isDefault ? nil : icon.name
        self.context.sharedContext.applicationBindings.requestSetAlternateIconName(targetName, { [weak self] success in
            Queue.mainQueue().async {
                guard let self else {
                    return
                }
                if success {
                    GGDockSettings.selectedAppIcon.set(icon.name)
                    self.present(ggToast(context: self.context, text: GGStrings.Interface.AppIcon.applied), in: .window(.root))
                } else {
                    self.selectedIconName = previous
                    self.applyState()
                    self.present(ggToast(context: self.context, text: GGStrings.Interface.AppIcon.failed), in: .window(.root))
                }
            }
        })
    }

    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        self.lastLayout = layout
        self.layoutContent(layout)
    }

    private func layoutContent(_ layout: ContainerViewLayout) {
        let top = self.navigationLayout(layout: layout).navigationFrame.maxY
        self.scrollView.frame = CGRect(x: 0.0, y: top, width: layout.size.width, height: max(0.0, layout.size.height - top))

        let sideInset: CGFloat = 16.0 + layout.safeInsets.left
        let width = layout.size.width
        var y: CGFloat = 20.0

        let galleryHeight = self.gallerySection.updateLayout(width: width, sideInset: sideInset)
        self.gallerySection.frame = CGRect(x: 0.0, y: y, width: width, height: galleryHeight)
        y += galleryHeight + 24.0

        if !self.ghostSection.isHidden {
            let sectionHeight = self.ghostSection.updateLayout(width: width, sideInset: sideInset)
            self.ghostSection.frame = CGRect(x: 0.0, y: y, width: width, height: sectionHeight)
            y += sectionHeight + 24.0
        }

        if !self.telegramSection.isHidden {
            let sectionHeight = self.telegramSection.updateLayout(width: width, sideInset: sideInset)
            self.telegramSection.frame = CGRect(x: 0.0, y: y, width: width, height: sectionHeight)
            y += sectionHeight + 24.0
        }

        self.scrollView.contentSize = CGSize(width: width, height: y + layout.intrinsicInsets.bottom + 16.0)
    }
}
