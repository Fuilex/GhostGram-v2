import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramPresentationData
import AccountContext
import AppBundle
import ComponentFlow
import GlassBackgroundComponent
import GGCore

/// Apple Liquid Glass app icon studio inside Ghostgram settings.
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
            return "Dark"
        case "GhostLight":
            return "Light"
        case "GhostMidnight":
            return "Midnight"
        case "GhostSteel":
            return "Titanium"
        case "GhostBlue":
            return "Blue"
        case "GhostV2":
            return "Dark V2"
        case "GhostLightV2":
            return "Light V2"
        case "GhostMidnightV2":
            return "Midnight V2"
        case "GhostSteelV2":
            return "Titanium V2"
        case "GhostBlueV2":
            return "Blue V2"
        case "GhostPeek":
            return "GG Peek"
        case "GhostPeekClean":
            return "Peek"
        case "GhostPeekV2":
            return "Peek V2"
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
        case "Ghost", "GhostLight", "GhostMidnight", "GhostSteel",
             "GhostV2", "GhostLightV2", "GhostMidnightV2", "GhostSteelV2",
             "GhostPeek", "GhostPeekClean", "GhostPeekV2",
             "WhiteFilled", "WhiteFilledIcon", "BlueIcon", "BlackIcon", "BlueClassicIcon", "BlackClassicIcon":
            return true
        default:
            return false
        }
    }

    fileprivate enum Category: Int, CaseIterable {
        case classic = 0
        case v2 = 1
        case peek = 2
        case telegram = 3

        var title: String {
            switch self {
            case .classic:
                return "Ghost"
            case .v2:
                return "V2"
            case .peek:
                return "Peek"
            case .telegram:
                return "Telegram"
            }
        }

        func matches(_ icon: PresentationAppIcon) -> Bool {
            switch self {
            case .classic:
                return ["Ghost", "GhostLight", "GhostMidnight", "GhostSteel", "GhostBlue"].contains(icon.name)
            case .v2:
                return ["GhostV2", "GhostLightV2", "GhostMidnightV2", "GhostSteelV2", "GhostBlueV2"].contains(icon.name)
            case .peek:
                return ["GhostPeek", "GhostPeekClean", "GhostPeekV2"].contains(icon.name)
            case .telegram:
                return !Category.classic.matches(icon) && !Category.v2.matches(icon) && !Category.peek.matches(icon)
            }
        }

        static func category(for iconName: String) -> Category {
            if ["GhostV2", "GhostLightV2", "GhostMidnightV2", "GhostSteelV2", "GhostBlueV2"].contains(iconName) {
                return .v2
            }
            if ["GhostPeek", "GhostPeekClean", "GhostPeekV2"].contains(iconName) {
                return .peek
            }
            if ["Ghost", "GhostLight", "GhostMidnight", "GhostSteel", "GhostBlue"].contains(iconName) {
                return .classic
            }
            return .telegram
        }
    }
}

private func ggAppIconIsCyrillic() -> Bool {
    return GGStrings.Interface.Menu.appIcon.unicodeScalars.contains(where: { (0x0400...0x04FF).contains($0.value) })
}

// MARK: - Hero Liquid Glass Showcase Card

private final class GGAppIconHeroView: UIView {
    private let glassContainer = GlassBackgroundContainerView()
    private let glassView = GlassBackgroundView()
    private let iconShadowHost = UIView()
    private let iconContainer = UIView()
    private let iconImageView = UIImageView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let statusPill = UIView()
    private let statusDot = UIView()
    private let statusLabel = UILabel()

    private var currentIconName: String?

    override init(frame: CGRect) {
        super.init(frame: frame)

        self.glassContainer.isUserInteractionEnabled = false
        self.addSubview(self.glassContainer)
        self.glassContainer.contentView.addSubview(self.glassView)

        self.iconShadowHost.backgroundColor = .clear
        self.iconShadowHost.layer.shadowColor = UIColor.black.cgColor
        self.iconShadowHost.layer.shadowOpacity = 0.28
        self.iconShadowHost.layer.shadowRadius = 14.0
        self.iconShadowHost.layer.shadowOffset = CGSize(width: 0.0, height: 6.0)
        self.addSubview(self.iconShadowHost)

        self.iconContainer.clipsToBounds = true
        self.iconContainer.layer.cornerCurve = .continuous
        self.iconContainer.layer.cornerRadius = 19.0
        self.iconShadowHost.addSubview(self.iconContainer)

        self.iconImageView.contentMode = .scaleAspectFill
        self.iconContainer.addSubview(self.iconImageView)

        self.titleLabel.font = UIFont.systemFont(ofSize: 20.0, weight: .bold)
        self.titleLabel.numberOfLines = 1
        self.addSubview(self.titleLabel)

        self.subtitleLabel.font = UIFont.systemFont(ofSize: 13.5, weight: .regular)
        self.subtitleLabel.numberOfLines = 1
        self.addSubview(self.subtitleLabel)

        self.statusPill.layer.cornerCurve = .continuous
        self.addSubview(self.statusPill)

        self.statusDot.layer.cornerRadius = 3.5
        self.statusPill.addSubview(self.statusDot)

        self.statusLabel.font = UIFont.systemFont(ofSize: 12.0, weight: .semibold)
        self.statusPill.addSubview(self.statusLabel)
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    func configure(icon: PresentationAppIcon?, presentationData: PresentationData, animated: Bool) {
        let theme = presentationData.theme
        let isDark = theme.overallDarkAppearance
        let name = icon.map { GGAppIconScreens.iconDisplayName($0, strings: presentationData.strings) } ?? "Ghostgram"
        let categoryTitle = icon.map { GGAppIconScreens.Category.category(for: $0.name).title } ?? "Ghostgram"
        let subtitle = categoryTitle == "Telegram" ? "Telegram" : "Ghostgram · \(categoryTitle)"
        let image = icon.flatMap { UIImage(named: $0.imageName, in: getAppBundle(), compatibleWith: nil) }

        self.titleLabel.textColor = theme.list.itemPrimaryTextColor
        self.subtitleLabel.textColor = theme.list.itemSecondaryTextColor

        let accent = theme.list.itemAccentColor
        self.statusPill.backgroundColor = accent.withAlphaComponent(isDark ? 0.20 : 0.12)
        self.statusDot.backgroundColor = accent
        self.statusLabel.textColor = accent
        self.statusLabel.text = ggAppIconIsCyrillic() ? "Активная иконка" : "Active Icon"

        let needsBorder = icon.map { GGAppIconScreens.needsHairlineBorder($0) } ?? false
        self.iconContainer.layer.borderWidth = needsBorder ? 0.5 : 0.0
        self.iconContainer.layer.borderColor = (isDark ? UIColor(white: 1.0, alpha: 0.18) : UIColor(white: 0.0, alpha: 0.12)).cgColor

        let changed = self.currentIconName != icon?.name
        self.currentIconName = icon?.name

        if animated && changed {
            UIView.transition(with: self.iconImageView, duration: 0.22, options: [.transitionCrossDissolve], animations: {
                self.iconImageView.image = image
            })
            UIView.transition(with: self.titleLabel, duration: 0.18, options: [.transitionCrossDissolve], animations: {
                self.titleLabel.text = name
            })
            UIView.transition(with: self.subtitleLabel, duration: 0.18, options: [.transitionCrossDissolve], animations: {
                self.subtitleLabel.text = subtitle
            })
            self.iconShadowHost.transform = CGAffineTransform(scaleX: 0.84, y: 0.84)
            UIView.animate(withDuration: 0.48, delay: 0.0, usingSpringWithDamping: 0.62, initialSpringVelocity: 0.7, options: [.allowUserInteraction, .beginFromCurrentState], animations: {
                self.iconShadowHost.transform = .identity
            })
        } else {
            self.iconImageView.image = image
            self.titleLabel.text = name
            self.subtitleLabel.text = subtitle
        }
    }

    func updateLayout(width: CGFloat, sideInset: CGFloat, isDark: Bool) -> CGFloat {
        let cardWidth = max(0.0, width - sideInset * 2.0)
        let cardHeight: CGFloat = 114.0
        let cardFrame = CGRect(x: sideInset, y: 0.0, width: cardWidth, height: cardHeight)

        self.glassContainer.frame = cardFrame
        self.glassContainer.update(size: cardFrame.size, isDark: isDark, transition: .immediate)
        self.glassView.frame = CGRect(origin: .zero, size: cardFrame.size)
        self.glassView.update(size: cardFrame.size, cornerRadius: 26.0, isDark: isDark, tintColor: .init(kind: .panel), isInteractive: false, transition: .immediate)

        let iconSide: CGFloat = 78.0
        let iconX = sideInset + 18.0
        let iconY = floor((cardHeight - iconSide) * 0.5)
        self.iconShadowHost.frame = CGRect(x: iconX, y: iconY, width: iconSide, height: iconSide)
        self.iconContainer.frame = self.iconShadowHost.bounds
        self.iconImageView.frame = self.iconContainer.bounds

        let textX = self.iconShadowHost.frame.maxX + 16.0
        let textWidth = max(80.0, cardFrame.maxX - textX - 18.0)

        let titleSize = self.titleLabel.sizeThatFits(CGSize(width: textWidth, height: 28.0))
        let subtitleSize = self.subtitleLabel.sizeThatFits(CGSize(width: textWidth, height: 22.0))
        let pillTextSize = self.statusLabel.sizeThatFits(CGSize(width: textWidth, height: 20.0))
        let pillHeight: CGFloat = 22.0
        let pillWidth = min(textWidth, ceil(pillTextSize.width) + 28.0)

        let blockHeight = ceil(titleSize.height) + 2.0 + ceil(subtitleSize.height) + 8.0 + pillHeight
        let startY = floor((cardHeight - blockHeight) * 0.5)

        self.titleLabel.frame = CGRect(x: textX, y: startY, width: textWidth, height: ceil(titleSize.height))
        self.subtitleLabel.frame = CGRect(x: textX, y: self.titleLabel.frame.maxY + 2.0, width: textWidth, height: ceil(subtitleSize.height))

        self.statusPill.frame = CGRect(x: textX, y: self.subtitleLabel.frame.maxY + 8.0, width: pillWidth, height: pillHeight)
        self.statusPill.layer.cornerRadius = pillHeight * 0.5
        self.statusDot.frame = CGRect(x: 9.0, y: floor((pillHeight - 7.0) * 0.5), width: 7.0, height: 7.0)
        self.statusLabel.frame = CGRect(x: 20.0, y: floor((pillHeight - ceil(pillTextSize.height)) * 0.5), width: pillWidth - 26.0, height: ceil(pillTextSize.height))

        return cardHeight
    }
}

// MARK: - Liquid Glass Segmented Category Picker

private final class GGAppIconCategoryBar: UIView {
    private let glassContainer = GlassBackgroundContainerView()
    private let glassView = GlassBackgroundView()
    private let selectionPill = UIView()
    private var buttons: [UIButton] = []

    var selectedCategory: GGAppIconScreens.Category = .classic
    var onSelect: ((GGAppIconScreens.Category) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)

        self.glassContainer.isUserInteractionEnabled = false
        self.addSubview(self.glassContainer)
        self.glassContainer.contentView.addSubview(self.glassView)

        self.selectionPill.isUserInteractionEnabled = false
        self.selectionPill.layer.cornerCurve = .continuous
        self.addSubview(self.selectionPill)

        for category in GGAppIconScreens.Category.allCases {
            let button = UIButton(type: .system)
            button.tag = category.rawValue
            button.setTitle(category.title, for: .normal)
            button.titleLabel?.font = UIFont.systemFont(ofSize: 13.5, weight: .semibold)
            button.addTarget(self, action: #selector(self.buttonTapped(_:)), for: .touchUpInside)
            self.addSubview(button)
            self.buttons.append(button)
        }
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    func update(selected: GGAppIconScreens.Category, theme: PresentationTheme, animated: Bool) {
        self.selectedCategory = selected
        let isDark = theme.overallDarkAppearance
        self.selectionPill.backgroundColor = isDark ? UIColor(white: 1.0, alpha: 0.16) : UIColor(white: 1.0, alpha: 0.88)
        self.selectionPill.layer.shadowColor = UIColor.black.cgColor
        self.selectionPill.layer.shadowOpacity = isDark ? 0.22 : 0.08
        self.selectionPill.layer.shadowRadius = 6.0
        self.selectionPill.layer.shadowOffset = CGSize(width: 0.0, height: 2.0)

        for button in self.buttons {
            let active = button.tag == selected.rawValue
            button.setTitleColor(active ? theme.list.itemPrimaryTextColor : theme.list.itemSecondaryTextColor, for: .normal)
        }

        self.layoutSelectionPill(animated: animated)
    }

    func updateLayout(width: CGFloat, sideInset: CGFloat, isDark: Bool) -> CGFloat {
        let barWidth = max(0.0, width - sideInset * 2.0)
        let barHeight: CGFloat = 44.0
        let barFrame = CGRect(x: sideInset, y: 0.0, width: barWidth, height: barHeight)

        self.glassContainer.frame = barFrame
        self.glassContainer.update(size: barFrame.size, isDark: isDark, transition: .immediate)
        self.glassView.frame = CGRect(origin: .zero, size: barFrame.size)
        self.glassView.update(size: barFrame.size, cornerRadius: barHeight * 0.5, isDark: isDark, tintColor: .init(kind: .panel), isInteractive: false, transition: .immediate)

        let inset: CGFloat = 4.0
        let innerWidth = max(0.0, barWidth - inset * 2.0)
        let count = CGFloat(max(1, self.buttons.count))
        let itemWidth = innerWidth / count
        for (idx, button) in self.buttons.enumerated() {
            button.frame = CGRect(x: sideInset + inset + CGFloat(idx) * itemWidth, y: inset, width: itemWidth, height: barHeight - inset * 2.0)
        }
        self.layoutSelectionPill(animated: false)
        return barHeight
    }

    private func layoutSelectionPill(animated: Bool) {
        guard let activeButton = self.buttons.first(where: { $0.tag == self.selectedCategory.rawValue }) else {
            return
        }
        let targetFrame = activeButton.frame
        let radius = targetFrame.height * 0.5
        if animated {
            UIView.animate(withDuration: 0.36, delay: 0.0, usingSpringWithDamping: 0.78, initialSpringVelocity: 0.4, options: [.allowUserInteraction, .beginFromCurrentState], animations: {
                self.selectionPill.frame = targetFrame
                self.selectionPill.layer.cornerRadius = radius
            })
        } else {
            self.selectionPill.frame = targetFrame
            self.selectionPill.layer.cornerRadius = radius
        }
    }

    @objc private func buttonTapped(_ sender: UIButton) {
        guard let category = GGAppIconScreens.Category(rawValue: sender.tag), category != self.selectedCategory else {
            return
        }
        let feedback = UISelectionFeedbackGenerator()
        feedback.selectionChanged()
        self.onSelect?(category)
    }
}

// MARK: - Animated App Icon Tile

private final class GGAppIconTileControl: UIControl {
    let icon: PresentationAppIcon

    private let ringView = UIView()
    private let iconContainer = UIView()
    private let imageView = UIImageView()
    private let badgeView = UIView()
    private let badgeCheck = UIImageView()
    private let titleLabel = UILabel()

    private var wasSelected = false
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
        let checkConfig = UIImage.SymbolConfiguration(pointSize: 9.5, weight: .bold)
        self.badgeCheck.image = UIImage(systemName: "checkmark", withConfiguration: checkConfig)
        self.badgeCheck.tintColor = .white
        self.badgeView.addSubview(self.badgeCheck)

        self.titleLabel.isUserInteractionEnabled = false
        self.titleLabel.textAlignment = .center
        self.titleLabel.numberOfLines = 1
        self.titleLabel.adjustsFontSizeToFitWidth = true
        self.titleLabel.minimumScaleFactor = 0.78
        self.addSubview(self.titleLabel)

        self.addTarget(self, action: #selector(self.touchDown), for: [.touchDown, .touchDragEnter])
        self.addTarget(self, action: #selector(self.touchUp), for: [.touchUpOutside, .touchCancel, .touchDragExit])
        self.addTarget(self, action: #selector(self.tapped), for: .touchUpInside)
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    func update(title: String, selected: Bool, theme: PresentationTheme, animated: Bool) {
        self.titleLabel.text = title
        self.titleLabel.font = UIFont.systemFont(ofSize: 12.0, weight: selected ? .semibold : .medium)
        self.titleLabel.textColor = selected ? theme.list.itemAccentColor : theme.list.itemPrimaryTextColor

        let accent = theme.list.itemAccentColor
        self.badgeView.backgroundColor = accent
        self.badgeView.layer.borderWidth = 2.0
        self.badgeView.layer.borderColor = (theme.overallDarkAppearance ? UIColor(rgb: 0x16161A) : UIColor.white).cgColor

        if selected {
            self.ringView.layer.borderWidth = 2.5
            self.ringView.layer.borderColor = accent.cgColor
            self.badgeView.isHidden = false
            if animated && !self.wasSelected {
                self.badgeView.transform = CGAffineTransform(scaleX: 0.25, y: 0.25)
                UIView.animate(withDuration: 0.42, delay: 0.0, usingSpringWithDamping: 0.56, initialSpringVelocity: 0.8, options: [.allowUserInteraction], animations: {
                    self.badgeView.transform = .identity
                })
            } else {
                self.badgeView.transform = .identity
            }
        } else {
            self.ringView.layer.borderWidth = 0.0
            self.badgeView.isHidden = true
        }
        self.wasSelected = selected

        if GGAppIconScreens.needsHairlineBorder(self.icon) {
            self.iconContainer.layer.borderWidth = 0.5
            self.iconContainer.layer.borderColor = (theme.overallDarkAppearance ? UIColor(white: 1.0, alpha: 0.16) : UIColor(white: 0.0, alpha: 0.12)).cgColor
        } else {
            self.iconContainer.layer.borderWidth = 0.0
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let iconSide: CGFloat = min(68.0, max(54.0, self.bounds.width - 10.0))
        let iconX = floor((self.bounds.width - iconSide) * 0.5)
        let iconY: CGFloat = 6.0
        self.iconContainer.frame = CGRect(x: iconX, y: iconY, width: iconSide, height: iconSide)
        self.iconContainer.layer.cornerRadius = floor(iconSide * 0.228)
        self.imageView.frame = self.iconContainer.bounds

        let ringInset: CGFloat = -4.5
        self.ringView.frame = self.iconContainer.frame.insetBy(dx: ringInset, dy: ringInset)
        self.ringView.layer.cornerRadius = self.iconContainer.layer.cornerRadius + 4.5

        let badgeSide: CGFloat = 21.0
        self.badgeView.frame = CGRect(
            x: self.iconContainer.frame.maxX - badgeSide + 5.0,
            y: self.iconContainer.frame.maxY - badgeSide + 5.0,
            width: badgeSide,
            height: badgeSide
        )
        self.badgeView.layer.cornerRadius = badgeSide * 0.5
        self.badgeCheck.frame = self.badgeView.bounds.insetBy(dx: 4.5, dy: 4.5)

        self.titleLabel.frame = CGRect(
            x: 0.0,
            y: self.iconContainer.frame.maxY + 9.0,
            width: self.bounds.width,
            height: 16.0
        )
    }

    @objc private func touchDown() {
        UIView.animate(withDuration: 0.14, delay: 0.0, options: [.allowUserInteraction, .curveEaseOut], animations: {
            self.transform = CGAffineTransform(scaleX: 0.88, y: 0.88)
        })
    }

    @objc private func touchUp() {
        UIView.animate(withDuration: 0.36, delay: 0.0, usingSpringWithDamping: 0.62, initialSpringVelocity: 0.5, options: [.allowUserInteraction], animations: {
            self.transform = .identity
        })
    }

    @objc private func tapped() {
        UIView.animate(withDuration: 0.42, delay: 0.0, usingSpringWithDamping: 0.58, initialSpringVelocity: 0.8, options: [.allowUserInteraction], animations: {
            self.transform = .identity
        })
        self.onSelect?(self.icon)
    }
}

// MARK: - Liquid Glass Icon Grid Card

private final class GGAppIconGridCardView: UIView {
    private let glassContainer = GlassBackgroundContainerView()
    private let glassView = GlassBackgroundView()
    private let tilesHost = UIView()
    private var tiles: [GGAppIconTileControl] = []
    private var iconNames: [String] = []

    var onSelect: ((PresentationAppIcon) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)

        self.glassContainer.isUserInteractionEnabled = false
        self.addSubview(self.glassContainer)
        self.glassContainer.contentView.addSubview(self.glassView)
        self.addSubview(self.tilesHost)
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    func configure(icons: [PresentationAppIcon], selectedName: String, presentationData: PresentationData, animateTransition: Bool) {
        let theme = presentationData.theme
        let names = icons.map { $0.name }
        let rebuilt = names != self.iconNames
        if rebuilt {
            self.iconNames = names
            for tile in self.tiles {
                tile.removeFromSuperview()
            }
            self.tiles = icons.map { icon in
                let tile = GGAppIconTileControl(icon: icon)
                tile.onSelect = { [weak self] picked in
                    self?.onSelect?(picked)
                }
                self.tilesHost.addSubview(tile)
                return tile
            }
        }

        for tile in self.tiles {
            let title = GGAppIconScreens.iconDisplayName(tile.icon, strings: presentationData.strings)
            tile.update(title: title, selected: tile.icon.name == selectedName, theme: theme, animated: !rebuilt)
        }

        if animateTransition && rebuilt {
            for (index, tile) in self.tiles.enumerated() {
                tile.alpha = 0.0
                tile.transform = CGAffineTransform(translationX: 0.0, y: 12.0).scaledBy(x: 0.92, y: 0.92)
                let delay = min(0.18, Double(index) * 0.025)
                UIView.animate(withDuration: 0.40, delay: delay, usingSpringWithDamping: 0.76, initialSpringVelocity: 0.4, options: [.allowUserInteraction, .beginFromCurrentState], animations: {
                    tile.alpha = 1.0
                    tile.transform = .identity
                })
            }
        }
    }

    func updateLayout(width: CGFloat, sideInset: CGFloat, isDark: Bool) -> CGFloat {
        let cardWidth = max(0.0, width - sideInset * 2.0)
        let innerPaddingX: CGFloat = 14.0
        let innerPaddingY: CGFloat = 18.0
        let columns: Int = self.tiles.count <= 3 ? max(1, self.tiles.count) : (cardWidth >= 320.0 ? 4 : 3)
        let colSpacing: CGFloat = 10.0
        let rowSpacing: CGFloat = 14.0
        let available = max(120.0, cardWidth - innerPaddingX * 2.0 - CGFloat(columns - 1) * colSpacing)
        let tileWidth = floor(available / CGFloat(columns))
        let tileHeight: CGFloat = 100.0

        let rowCount = max(1, (self.tiles.count + columns - 1) / columns)
        let cardHeight = innerPaddingY * 2.0 + CGFloat(rowCount) * tileHeight + CGFloat(max(0, rowCount - 1)) * rowSpacing
        let cardFrame = CGRect(x: sideInset, y: 0.0, width: cardWidth, height: cardHeight)

        self.glassContainer.frame = cardFrame
        self.glassContainer.update(size: cardFrame.size, isDark: isDark, transition: .immediate)
        self.glassView.frame = CGRect(origin: .zero, size: cardFrame.size)
        self.glassView.update(size: cardFrame.size, cornerRadius: 24.0, isDark: isDark, tintColor: .init(kind: .panel), isInteractive: false, transition: .immediate)

        self.tilesHost.frame = cardFrame
        for (index, tile) in self.tiles.enumerated() {
            let row = index / columns
            let col = index % columns
            let x = innerPaddingX + CGFloat(col) * (tileWidth + colSpacing)
            let y = innerPaddingY + CGFloat(row) * (tileHeight + rowSpacing)
            tile.frame = CGRect(x: x, y: y, width: tileWidth, height: tileHeight)
        }
        return cardHeight
    }
}

// MARK: - Main Controller

private final class GGAppIconController: ViewController {
    private let context: AccountContext
    private var presentationData: PresentationData
    private var presentationDataDisposable: Disposable?

    private let scrollView = UIScrollView()
    private let heroView = GGAppIconHeroView()
    private let categoryBar = GGAppIconCategoryBar()
    private let gridCard = GGAppIconGridCardView()

    private var allIcons: [PresentationAppIcon] = []
    private var selectedIconName: String = "Ghost"
    private var selectedCategory: GGAppIconScreens.Category = .classic
    private var didInitialAppear = false
    private var lastLayout: ContainerViewLayout?

    init(context: AccountContext) {
        self.context = context
        self.presentationData = context.sharedContext.currentPresentationData.with { $0 }
        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationData: self.presentationData))
        self.title = GGStrings.Interface.Menu.appIcon
        self.reloadIconsState(syncCategory: true)

        self.presentationDataDisposable = (context.sharedContext.presentationData
        |> deliverOnMainQueue).start(next: { [weak self] data in
            guard let self else {
                return
            }
            self.presentationData = data
            self.navigationBar?.updatePresentationData(NavigationBarPresentationData(presentationData: data), transition: .immediate)
            self.applyState(animateCategory: false, animateHero: false)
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
        self.reloadIconsState(syncCategory: !self.didInitialAppear)
        self.applyState(animateCategory: !self.didInitialAppear, animateHero: false)
        self.didInitialAppear = true
    }

    private func reloadIconsState(syncCategory: Bool) {
        self.allIcons = self.context.sharedContext.applicationBindings.getAvailableAlternateIcons()
        self.selectedIconName = GGAppIconScreens.resolvedActiveIconName(context: self.context, icons: self.allIcons)
        if syncCategory {
            self.selectedCategory = GGAppIconScreens.Category.category(for: self.selectedIconName)
        }
    }

    override func loadDisplayNode() {
        self.displayNode = ASDisplayNode()
        self.scrollView.alwaysBounceVertical = true
        self.scrollView.showsVerticalScrollIndicator = false
        self.displayNode.view.addSubview(self.scrollView)

        self.categoryBar.onSelect = { [weak self] category in
            guard let self else {
                return
            }
            self.selectedCategory = category
            self.applyState(animateCategory: true, animateHero: false)
        }
        self.gridCard.onSelect = { [weak self] icon in
            self?.selectIcon(icon)
        }

        self.scrollView.addSubview(self.heroView)
        self.scrollView.addSubview(self.categoryBar)
        self.scrollView.addSubview(self.gridCard)

        self.applyState(animateCategory: false, animateHero: false)
        self.displayNodeDidLoad()
    }

    private func applyState(animateCategory: Bool, animateHero: Bool) {
        guard self.isNodeLoaded else {
            return
        }
        let theme = self.presentationData.theme
        self.displayNode.backgroundColor = theme.list.blocksBackgroundColor
        self.scrollView.backgroundColor = theme.list.blocksBackgroundColor

        let activeIcon = self.allIcons.first(where: { $0.name == self.selectedIconName }) ?? self.allIcons.first
        self.heroView.configure(icon: activeIcon, presentationData: self.presentationData, animated: animateHero)
        self.categoryBar.update(selected: self.selectedCategory, theme: theme, animated: animateCategory)

        let filtered = self.allIcons.filter { self.selectedCategory.matches($0) }
        self.gridCard.configure(icons: filtered, selectedName: self.selectedIconName, presentationData: self.presentationData, animateTransition: animateCategory)

        if let layout = self.lastLayout {
            self.layoutContent(layout, animated: animateCategory)
        }
    }

    private func selectIcon(_ icon: PresentationAppIcon) {
        guard icon.name != self.selectedIconName else {
            return
        }
        let previous = self.selectedIconName
        self.selectedIconName = icon.name
        self.applyState(animateCategory: false, animateHero: true)

        let feedback = UIImpactFeedbackGenerator(style: .medium)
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
                    self.applyState(animateCategory: false, animateHero: true)
                    self.present(ggToast(context: self.context, text: GGStrings.Interface.AppIcon.failed), in: .window(.root))
                }
            }
        })
    }

    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        self.lastLayout = layout
        self.layoutContent(layout, animated: false)
    }

    private func layoutContent(_ layout: ContainerViewLayout, animated: Bool) {
        let top = self.navigationLayout(layout: layout).navigationFrame.maxY
        self.scrollView.frame = CGRect(x: 0.0, y: top, width: layout.size.width, height: max(0.0, layout.size.height - top))

        let isDark = self.presentationData.theme.overallDarkAppearance
        let sideInset: CGFloat = 16.0 + layout.safeInsets.left
        let width = layout.size.width
        var y: CGFloat = 16.0

        let heroHeight = self.heroView.updateLayout(width: width, sideInset: sideInset, isDark: isDark)
        self.heroView.frame = CGRect(x: 0.0, y: y, width: width, height: heroHeight)
        y += heroHeight + 14.0

        let barHeight = self.categoryBar.updateLayout(width: width, sideInset: sideInset, isDark: isDark)
        self.categoryBar.frame = CGRect(x: 0.0, y: y, width: width, height: barHeight)
        y += barHeight + 14.0

        let gridHeight = self.gridCard.updateLayout(width: width, sideInset: sideInset, isDark: isDark)
        let targetGridFrame = CGRect(x: 0.0, y: y, width: width, height: gridHeight)
        if animated {
            UIView.animate(withDuration: 0.34, delay: 0.0, usingSpringWithDamping: 0.84, initialSpringVelocity: 0.3, options: [.allowUserInteraction, .beginFromCurrentState], animations: {
                self.gridCard.frame = targetGridFrame
            })
        } else {
            self.gridCard.frame = targetGridFrame
        }
        y += gridHeight + 24.0

        self.scrollView.contentSize = CGSize(width: width, height: y + layout.intrinsicInsets.bottom + 16.0)
    }
}
