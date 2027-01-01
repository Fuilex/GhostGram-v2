import Foundation
import UIKit
import Display
import AccountContext
import TelegramPresentationData
import GlassBackgroundComponent
import GGHooks

/// Non-intrusive, one-time Liquid Glass floating pill shown shortly after the user's first
/// entry into the main app, inviting them to star GhostGram v2 on GitHub.
///
/// The host view passes through all touches outside the pill so it never blocks scrolling or
/// tapping chats underneath. Swipe up, tap the close button, tap Star, or simply ignore it
/// (auto-dismisses after 11 seconds).
final class GGGitHubStarPrompt {
    static let shared = GGGitHubStarPrompt()

    private static let shownKey = "gg.githubStarPrompt.shown.v1"
    private static let repoURLString = "https://github.com/Fuilex/GhostGram-v2"

    private var scheduled = false
    private weak var hostView: GGGitHubStarPromptHostView?

    private init() {
    }

    func register() {
        GGLifecycleHooks.rootControllersDidLoad.register({ context, _ in
            GGGitHubStarPrompt.shared.scheduleIfNeeded(context: context)
        })
    }

    private func scheduleIfNeeded(context: AccountContext) {
        assert(Thread.isMainThread)
        guard context.sharedContext.applicationBindings.isMainApp else {
            return
        }
        guard !self.scheduled, !UserDefaults.standard.bool(forKey: Self.shownKey) else {
            return
        }
        self.scheduled = true

        let work = DispatchWorkItem { [weak self, weak sharedContext = context.sharedContext] in
            guard let self, let sharedContext else {
                return
            }
            guard !UserDefaults.standard.bool(forKey: Self.shownKey) else {
                return
            }
            guard UIApplication.shared.applicationState == .active,
                  let window = sharedContext.mainWindow else {
                self.scheduled = false
                return
            }
            UserDefaults.standard.set(true, forKey: Self.shownKey)
            let presentationData = sharedContext.currentPresentationData.with { $0 }
            let isRussian = Self.isRussianLocale(presentationData: presentationData)
            self.present(in: window, theme: presentationData.theme, isRussian: isRussian)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4, execute: work)
    }

    private static func isRussianLocale(presentationData: PresentationData) -> Bool {
        let code = presentationData.strings.baseLanguageCode.lowercased()
        if code.hasPrefix("ru") || code.hasPrefix("uk") || code.hasPrefix("be") {
            return true
        }
        if let preferred = Locale.preferredLanguages.first?.lowercased(), preferred.hasPrefix("ru") {
            return true
        }
        return false
    }

    private func present(in window: Window1, theme: PresentationTheme, isRussian: Bool) {
        self.hostView?.removeFromSuperview()
        let container = window.hostView.containerView
        let host = GGGitHubStarPromptHostView(
            frame: container.bounds,
            theme: theme,
            isRussian: isRussian,
            onStar: {
                if let url = URL(string: Self.repoURLString) {
                    UIApplication.shared.open(url, options: [:], completionHandler: nil)
                }
            },
            onFinished: { [weak self] in
                self?.hostView = nil
            }
        )
        host.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(host)
        self.hostView = host
        host.animateIn()
    }
}

private final class GGGitHubStarPromptHostView: UIView {
    private let cardShadowView = UIView()
    private let glassView = GlassBackgroundView()
    private let iconBadgeView = UIView()
    private let iconImageView = UIImageView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let starButton = UIButton(type: .system)
    private let closeButton = UIButton(type: .system)

    private let theme: PresentationTheme
    private let onStar: () -> Void
    private let onFinished: () -> Void

    private var autoDismissWorkItem: DispatchWorkItem?
    private var isDismissing = false
    private var dragOffsetY: CGFloat = 0.0

    init(
        frame: CGRect,
        theme: PresentationTheme,
        isRussian: Bool,
        onStar: @escaping () -> Void,
        onFinished: @escaping () -> Void
    ) {
        self.theme = theme
        self.onStar = onStar
        self.onFinished = onFinished
        super.init(frame: frame)

        self.backgroundColor = .clear
        self.isUserInteractionEnabled = true

        let isDark = theme.overallDarkAppearance
        let primaryText = isDark ? UIColor.white : UIColor(white: 0.08, alpha: 1.0)
        let secondaryText = isDark ? UIColor(white: 1.0, alpha: 0.72) : UIColor(white: 0.12, alpha: 0.68)
        let accentColor = theme.list.itemAccentColor
        let starGold = isDark
            ? UIColor(red: 1.0, green: 0.84, blue: 0.04, alpha: 1.0)
            : UIColor(red: 0.92, green: 0.65, blue: 0.0, alpha: 1.0)

        self.cardShadowView.backgroundColor = .clear
        self.cardShadowView.layer.shadowColor = UIColor.black.cgColor
        self.cardShadowView.layer.shadowOpacity = isDark ? 0.36 : 0.16
        self.cardShadowView.layer.shadowRadius = 18.0
        self.cardShadowView.layer.shadowOffset = CGSize(width: 0.0, height: 8.0)
        self.addSubview(self.cardShadowView)

        self.cardShadowView.addSubview(self.glassView)

        self.iconBadgeView.backgroundColor = starGold.withAlphaComponent(isDark ? 0.18 : 0.15)
        self.iconBadgeView.layer.cornerRadius = 18.0
        self.iconBadgeView.layer.cornerCurve = .continuous
        self.iconBadgeView.isUserInteractionEnabled = false
        self.glassView.contentView.addSubview(self.iconBadgeView)

        let starConfig = UIImage.SymbolConfiguration(pointSize: 16.0, weight: .semibold)
        self.iconImageView.image = UIImage(systemName: "star.fill", withConfiguration: starConfig)
        self.iconImageView.tintColor = starGold
        self.iconImageView.contentMode = .scaleAspectFit
        self.iconImageView.isUserInteractionEnabled = false
        self.iconBadgeView.addSubview(self.iconImageView)

        self.titleLabel.text = "GhostGram v2"
        self.titleLabel.font = UIFont.systemFont(ofSize: 14.0, weight: .semibold)
        self.titleLabel.textColor = primaryText
        self.titleLabel.lineBreakMode = .byTruncatingTail
        self.glassView.contentView.addSubview(self.titleLabel)

        self.subtitleLabel.text = isRussian
            ? "Поддержи проект звездой на GitHub"
            : "Support the project with a GitHub star"
        self.subtitleLabel.font = UIFont.systemFont(ofSize: 12.0, weight: .regular)
        self.subtitleLabel.textColor = secondaryText
        self.subtitleLabel.lineBreakMode = .byTruncatingTail
        self.glassView.contentView.addSubview(self.subtitleLabel)

        self.starButton.setTitle(isRussian ? "GitHub ★" : "Star ★", for: .normal)
        self.starButton.setTitleColor(.white, for: .normal)
        self.starButton.titleLabel?.font = UIFont.systemFont(ofSize: 13.0, weight: .semibold)
        self.starButton.backgroundColor = accentColor
        self.starButton.layer.cornerRadius = 15.0
        self.starButton.layer.cornerCurve = .continuous
        self.starButton.addTarget(self, action: #selector(self.starPressed), for: .touchUpInside)
        self.starButton.addTarget(self, action: #selector(self.buttonTouchDown(_:)), for: .touchDown)
        self.starButton.addTarget(self, action: #selector(self.buttonTouchUp(_:)), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        self.glassView.contentView.addSubview(self.starButton)

        let closeConfig = UIImage.SymbolConfiguration(pointSize: 11.0, weight: .bold)
        self.closeButton.setImage(UIImage(systemName: "xmark", withConfiguration: closeConfig), for: .normal)
        self.closeButton.tintColor = secondaryText
        self.closeButton.backgroundColor = (isDark ? UIColor.white : UIColor.black).withAlphaComponent(isDark ? 0.10 : 0.07)
        self.closeButton.layer.cornerRadius = 12.0
        self.closeButton.addTarget(self, action: #selector(self.closePressed), for: .touchUpInside)
        self.glassView.contentView.addSubview(self.closeButton)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(self.handlePan(_:)))
        self.cardShadowView.addGestureRecognizer(pan)

        self.layoutCard()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !self.isDismissing else {
            return nil
        }
        let local = self.cardShadowView.convert(point, from: self)
        if self.cardShadowView.bounds.contains(local) {
            return self.cardShadowView.hitTest(local, with: event)
        }
        return nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if !self.isDismissing {
            self.layoutCard()
        }
    }

    private func layoutCard() {
        let safeTop = self.safeAreaInsets.top > 0.0 ? self.safeAreaInsets.top : 44.0
        let horizontalInset: CGFloat = 14.0
        let cardWidth = min(self.bounds.width - horizontalInset * 2.0, 396.0)
        let cardHeight: CGFloat = 60.0
        let cornerRadius: CGFloat = cardHeight * 0.5
        let cardFrame = CGRect(
            x: floor((self.bounds.width - cardWidth) * 0.5),
            y: safeTop + 8.0,
            width: cardWidth,
            height: cardHeight
        )

        self.cardShadowView.bounds = CGRect(origin: .zero, size: cardFrame.size)
        self.cardShadowView.center = CGPoint(x: cardFrame.midX, y: cardFrame.midY + self.dragOffsetY)
        self.cardShadowView.layer.shadowPath = UIBezierPath(roundedRect: self.cardShadowView.bounds, cornerRadius: cornerRadius).cgPath

        self.glassView.frame = self.cardShadowView.bounds
        self.glassView.update(
            size: cardFrame.size,
            cornerRadius: cornerRadius,
            isDark: self.theme.overallDarkAppearance,
            tintColor: .init(kind: .panel),
            isInteractive: true,
            transition: .immediate
        )

        let badgeSize: CGFloat = 36.0
        self.iconBadgeView.frame = CGRect(
            x: 12.0,
            y: floor((cardHeight - badgeSize) * 0.5),
            width: badgeSize,
            height: badgeSize
        )
        self.iconImageView.frame = self.iconBadgeView.bounds.insetBy(dx: 8.0, dy: 8.0)

        let closeSize: CGFloat = 24.0
        self.closeButton.frame = CGRect(
            x: cardWidth - 12.0 - closeSize,
            y: floor((cardHeight - closeSize) * 0.5),
            width: closeSize,
            height: closeSize
        )

        let starSize = self.starButton.sizeThatFits(CGSize(width: 120.0, height: 30.0))
        let starWidth = max(72.0, ceil(starSize.width) + 22.0)
        let starHeight: CGFloat = 30.0
        self.starButton.frame = CGRect(
            x: self.closeButton.frame.minX - 8.0 - starWidth,
            y: floor((cardHeight - starHeight) * 0.5),
            width: starWidth,
            height: starHeight
        )

        let textX = self.iconBadgeView.frame.maxX + 10.0
        let textWidth = max(40.0, self.starButton.frame.minX - 8.0 - textX)
        self.titleLabel.frame = CGRect(x: textX, y: 12.0, width: textWidth, height: 18.0)
        self.subtitleLabel.frame = CGRect(x: textX, y: 31.0, width: textWidth, height: 16.0)
    }

    func animateIn() {
        self.layoutCard()
        self.cardShadowView.alpha = 0.0
        self.cardShadowView.transform = CGAffineTransform(translationX: 0.0, y: -38.0).scaledBy(x: 0.92, y: 0.92)

        UIView.animate(
            withDuration: 0.56,
            delay: 0.0,
            usingSpringWithDamping: 0.80,
            initialSpringVelocity: 0.35,
            options: [.allowUserInteraction],
            animations: {
                self.cardShadowView.alpha = 1.0
                self.cardShadowView.transform = .identity
            }
        )

        self.scheduleAutoDismiss(after: 11.0)
    }

    private func scheduleAutoDismiss(after delay: TimeInterval) {
        self.autoDismissWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.dismiss(upward: true)
        }
        self.autoDismissWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func dismiss(upward: Bool) {
        guard !self.isDismissing else {
            return
        }
        self.isDismissing = true
        self.autoDismissWorkItem?.cancel()
        self.autoDismissWorkItem = nil

        let dy: CGFloat = upward ? -44.0 : 20.0
        UIView.animate(
            withDuration: 0.30,
            delay: 0.0,
            options: [.curveEaseIn],
            animations: {
                self.cardShadowView.alpha = 0.0
                self.cardShadowView.transform = CGAffineTransform(translationX: 0.0, y: dy).scaledBy(x: 0.94, y: 0.94)
            },
            completion: { [weak self] _ in
                self?.removeFromSuperview()
                self?.onFinished()
            }
        )
    }

    @objc private func starPressed() {
        let feedback = UIImpactFeedbackGenerator(style: .light)
        feedback.impactOccurred()
        self.onStar()
        self.dismiss(upward: true)
    }

    @objc private func closePressed() {
        self.dismiss(upward: true)
    }

    @objc private func buttonTouchDown(_ sender: UIButton) {
        UIView.animate(withDuration: 0.14, delay: 0.0, options: [.allowUserInteraction, .curveEaseOut], animations: {
            sender.transform = CGAffineTransform(scaleX: 0.93, y: 0.93)
        })
    }

    @objc private func buttonTouchUp(_ sender: UIButton) {
        UIView.animate(withDuration: 0.24, delay: 0.0, usingSpringWithDamping: 0.72, initialSpringVelocity: 0.2, options: [.allowUserInteraction], animations: {
            sender.transform = .identity
        })
    }

    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        guard !self.isDismissing else {
            return
        }
        let translation = recognizer.translation(in: self)
        let velocity = recognizer.velocity(in: self)
        switch recognizer.state {
        case .began:
            self.autoDismissWorkItem?.cancel()
            self.autoDismissWorkItem = nil
        case .changed:
            if translation.y < 0.0 {
                self.dragOffsetY = translation.y
            } else {
                self.dragOffsetY = translation.y * 0.22
            }
            self.layoutCard()
        case .ended, .cancelled:
            if self.dragOffsetY < -18.0 || velocity.y < -320.0 {
                self.dismiss(upward: true)
            } else {
                self.dragOffsetY = 0.0
                UIView.animate(
                    withDuration: 0.42,
                    delay: 0.0,
                    usingSpringWithDamping: 0.78,
                    initialSpringVelocity: 0.3,
                    options: [.allowUserInteraction],
                    animations: {
                        self.layoutCard()
                    }
                )
                self.scheduleAutoDismiss(after: 6.0)
            }
        default:
            break
        }
    }
}
