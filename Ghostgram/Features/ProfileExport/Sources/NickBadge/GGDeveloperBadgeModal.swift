import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import LocalizedPeerData
import AvatarNode
import ComponentFlow
import GlassBackgroundComponent
import GGCore

/// Native UIKit spring transition animator for the developer Liquid Glass card (zero delay on tap).
private final class GGDeveloperCardTransitionAnimator: NSObject, UIViewControllerAnimatedTransitioning {
    let isPresenting: Bool

    init(isPresenting: Bool) {
        self.isPresenting = isPresenting
        super.init()
    }

    func transitionDuration(using transitionContext: UIViewControllerContextTransitioning?) -> TimeInterval {
        return self.isPresenting ? 0.42 : 0.22
    }

    func animateTransition(using transitionContext: UIViewControllerContextTransitioning) {
        let container = transitionContext.containerView
        if self.isPresenting {
            guard let toVC = transitionContext.viewController(forKey: .to) as? GGDeveloperBadgeModalController else {
                transitionContext.completeTransition(false)
                return
            }
            let toView = toVC.view!
            toView.frame = container.bounds
            container.addSubview(toView)
            toView.layoutIfNeeded()

            toVC.prepareForPresentTransition()
            let animator = UIViewPropertyAnimator(duration: 0.42, dampingRatio: 0.78) {
                toVC.applyPresentedTransitionState()
            }
            animator.addCompletion { _ in
                transitionContext.completeTransition(!transitionContext.transitionWasCancelled)
            }
            animator.startAnimation()
        } else {
            guard let fromVC = transitionContext.viewController(forKey: .from) as? GGDeveloperBadgeModalController else {
                transitionContext.completeTransition(false)
                return
            }
            let animator = UIViewPropertyAnimator(duration: 0.22, curve: .easeIn) {
                fromVC.applyDismissedTransitionState()
            }
            animator.addCompletion { _ in
                fromVC.view.removeFromSuperview()
                transitionContext.completeTransition(!transitionContext.transitionWasCancelled)
            }
            animator.startAnimation()
        }
    }
}

/// Apple Liquid Glass developer card shown when tapping the verified developer checkmark.
/// Uses a custom UIKit spring transition so the card appears immediately with zero delay.
final class GGDeveloperBadgeModalController: UIViewController, UIViewControllerTransitioningDelegate {
    private let context: AccountContext
    private let peerId: EnginePeer.Id
    private let presentationData: PresentationData
    private var peerDisposable: Disposable?

    private let dimView = UIView()
    private let cardHost = UIView()
    private let glassContainer = GlassBackgroundContainerView()
    private let glassView = GlassBackgroundView()

    private let closeButton = UIButton(type: .system)
    private let avatarShadowHost = UIView()
    private let avatarNode = AvatarNode(font: avatarPlaceholderFont(size: 32.0))
    private let verifiedSealView = UIImageView()

    private let nameRow = UIView()
    private let nameLabel = UILabel()
    private let devPill = UIView()
    private let devLabel = UILabel()

    private let roleLabel = UILabel()
    private let metaLabel = UILabel()

    private let githubButton = UIButton(type: .system)
    private let repoButton = UIButton(type: .system)

    init(context: AccountContext, peerId: EnginePeer.Id, presentationData: PresentationData) {
        self.context = context
        self.peerId = peerId
        self.presentationData = presentationData
        super.init(nibName: nil, bundle: nil)
        self.modalPresentationStyle = .custom
        self.transitioningDelegate = self
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    deinit {
        self.peerDisposable?.dispose()
    }

    // MARK: - UIViewControllerTransitioningDelegate

    func animationController(forPresented presented: UIViewController, presenting: UIViewController, source: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        return GGDeveloperCardTransitionAnimator(isPresenting: true)
    }

    func animationController(forDismissed dismissed: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        return GGDeveloperCardTransitionAnimator(isPresenting: false)
    }

    // MARK: - Transition Hooks

    func prepareForPresentTransition() {
        let feedback = UIImpactFeedbackGenerator(style: .light)
        feedback.impactOccurred()
        self.dimView.alpha = 0.0
        self.cardHost.alpha = 0.0
        self.cardHost.transform = CGAffineTransform(translationX: 0.0, y: 16.0).scaledBy(x: 0.88, y: 0.88)
    }

    func applyPresentedTransitionState() {
        self.dimView.alpha = 1.0
        self.cardHost.alpha = 1.0
        self.cardHost.transform = .identity
    }

    func applyDismissedTransitionState() {
        self.dimView.alpha = 0.0
        self.cardHost.alpha = 0.0
        self.cardHost.transform = CGAffineTransform(translationX: 0.0, y: 12.0).scaledBy(x: 0.92, y: 0.92)
    }

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        self.view.backgroundColor = .clear

        let theme = self.presentationData.theme
        let isDark = theme.overallDarkAppearance
        let isCyrillic = GGStrings.NickBadge.Status.developer.unicodeScalars.contains(where: { (0x0400...0x04FF).contains($0.value) })
        let primaryText = isDark ? UIColor.white : UIColor(rgb: 0x111318)
        let secondaryText = isDark ? UIColor(white: 1.0, alpha: 0.66) : UIColor(white: 0.0, alpha: 0.56)
        let surfaceFill = isDark ? UIColor(white: 1.0, alpha: 0.11) : UIColor(white: 0.0, alpha: 0.06)
        let tgBlue = UIColor(red: 0.20, green: 0.56, blue: 0.93, alpha: 1.0)

        self.dimView.backgroundColor = UIColor(white: 0.0, alpha: isDark ? 0.46 : 0.30)
        let dismissTap = UITapGestureRecognizer(target: self, action: #selector(self.dismissAnimated))
        self.dimView.addGestureRecognizer(dismissTap)
        self.view.addSubview(self.dimView)

        self.cardHost.backgroundColor = .clear
        self.cardHost.layer.shadowColor = UIColor.black.cgColor
        self.cardHost.layer.shadowOpacity = isDark ? 0.36 : 0.18
        self.cardHost.layer.shadowRadius = 28.0
        self.cardHost.layer.shadowOffset = CGSize(width: 0.0, height: 14.0)
        self.view.addSubview(self.cardHost)

        self.glassContainer.isUserInteractionEnabled = false
        self.cardHost.addSubview(self.glassContainer)
        self.glassContainer.contentView.addSubview(self.glassView)

        let closeCfg = UIImage.SymbolConfiguration(pointSize: 12.0, weight: .bold)
        self.closeButton.setImage(UIImage(systemName: "xmark", withConfiguration: closeCfg), for: .normal)
        self.closeButton.tintColor = secondaryText
        self.closeButton.backgroundColor = surfaceFill
        self.closeButton.layer.cornerRadius = 15.0
        self.closeButton.addTarget(self, action: #selector(self.dismissAnimated), for: .touchUpInside)
        self.cardHost.addSubview(self.closeButton)

        self.avatarShadowHost.layer.shadowColor = UIColor.black.cgColor
        self.avatarShadowHost.layer.shadowOpacity = 0.22
        self.avatarShadowHost.layer.shadowRadius = 12.0
        self.avatarShadowHost.layer.shadowOffset = CGSize(width: 0.0, height: 5.0)
        self.cardHost.addSubview(self.avatarShadowHost)

        self.avatarNode.frame = CGRect(origin: .zero, size: CGSize(width: 84.0, height: 84.0))
        self.avatarNode.updateSize(size: CGSize(width: 84.0, height: 84.0))
        self.avatarShadowHost.addSubview(self.avatarNode.view)

        let devBadge = GGNickBadge(kind: .developer, imageId: nil, tinted: false, colorRGB: 0x3390EC, text: nil)
        self.verifiedSealView.image = GGNickBadgeArt.image(for: devBadge, height: 26.0)
        self.verifiedSealView.contentMode = .scaleAspectFit
        self.cardHost.addSubview(self.verifiedSealView)

        self.nameLabel.text = "Fuilex"
        self.nameLabel.font = UIFont.systemFont(ofSize: 21.0, weight: .bold)
        self.nameLabel.textColor = primaryText
        self.nameRow.addSubview(self.nameLabel)

        self.devPill.backgroundColor = tgBlue.withAlphaComponent(isDark ? 0.22 : 0.14)
        self.devPill.layer.cornerRadius = 7.0
        self.devPill.layer.cornerCurve = .continuous
        self.nameRow.addSubview(self.devPill)

        self.devLabel.text = "DEV"
        self.devLabel.font = UIFont.systemFont(ofSize: 11.5, weight: .bold)
        self.devLabel.textColor = tgBlue
        self.devLabel.textAlignment = .center
        self.devPill.addSubview(self.devLabel)
        self.cardHost.addSubview(self.nameRow)

        self.roleLabel.text = isCyrillic ? "Разработчик Ghostgram v2" : "Ghostgram v2 Developer"
        self.roleLabel.font = UIFont.systemFont(ofSize: 15.0, weight: .medium)
        self.roleLabel.textColor = primaryText.withAlphaComponent(0.90)
        self.roleLabel.textAlignment = .center
        self.cardHost.addSubview(self.roleLabel)

        self.metaLabel.text = isCyrillic ? "Автор реворка для iOS" : "iOS Rework Author"
        self.metaLabel.font = UIFont.systemFont(ofSize: 13.0, weight: .regular)
        self.metaLabel.textColor = secondaryText
        self.metaLabel.textAlignment = .center
        self.cardHost.addSubview(self.metaLabel)

        self.configureActionButton(
            self.githubButton,
            title: "GitHub",
            image: GGDeveloperBadgeModalController.makeGitHubIcon(side: 17.0, color: primaryText),
            tint: primaryText,
            background: surfaceFill
        )
        self.githubButton.addTarget(self, action: #selector(self.openGitHubProfile), for: .touchUpInside)
        self.cardHost.addSubview(self.githubButton)

        let codeCfg = UIImage.SymbolConfiguration(pointSize: 14.0, weight: .semibold)
        self.configureActionButton(
            self.repoButton,
            title: isCyrillic ? "Проект v2" : "GhostGram v2",
            image: UIImage(systemName: "chevron.left.forwardslash.chevron.right", withConfiguration: codeCfg),
            tint: primaryText,
            background: surfaceFill
        )
        self.repoButton.addTarget(self, action: #selector(self.openRepo), for: .touchUpInside)
        self.cardHost.addSubview(self.repoButton)

        self.peerDisposable = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: self.peerId))
        |> deliverOnMainQueue).start(next: { [weak self] peer in
            guard let self, let peer else {
                return
            }
            self.avatarNode.setPeer(context: self.context, theme: self.presentationData.theme, peer: peer, displayDimensions: CGSize(width: 84.0, height: 84.0))
            let displayName = peer.displayTitle(strings: self.presentationData.strings, displayOrder: self.presentationData.nameDisplayOrder)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !displayName.isEmpty {
                self.nameLabel.text = displayName
                self.view.setNeedsLayout()
            }
        })
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let bounds = self.view.bounds
        self.dimView.frame = bounds

        let isDark = self.presentationData.theme.overallDarkAppearance
        let cardWidth = min(334.0, bounds.width - 40.0)
        let cardHeight: CGFloat = 274.0
        let cardFrame = CGRect(
            x: floor((bounds.width - cardWidth) * 0.5),
            y: floor((bounds.height - cardHeight) * 0.5),
            width: cardWidth,
            height: cardHeight
        )

        let savedTransform = self.cardHost.transform
        self.cardHost.transform = .identity
        self.cardHost.frame = cardFrame
        self.cardHost.transform = savedTransform

        let inner = CGRect(origin: .zero, size: cardFrame.size)
        self.glassContainer.frame = inner
        self.glassContainer.update(size: inner.size, isDark: isDark, transition: .immediate)
        self.glassView.frame = inner
        self.glassView.update(size: inner.size, cornerRadius: 32.0, isDark: isDark, tintColor: .init(kind: .panel), isInteractive: false, transition: .immediate)

        self.closeButton.frame = CGRect(x: cardWidth - 16.0 - 30.0, y: 16.0, width: 30.0, height: 30.0)

        let avatarSide: CGFloat = 84.0
        let avatarX = floor((cardWidth - avatarSide) * 0.5)
        let avatarY: CGFloat = 28.0
        self.avatarShadowHost.frame = CGRect(x: avatarX, y: avatarY, width: avatarSide, height: avatarSide)
        self.avatarNode.frame = self.avatarShadowHost.bounds

        let sealSide: CGFloat = 26.0
        self.verifiedSealView.frame = CGRect(
            x: self.avatarShadowHost.frame.maxX - sealSide + 2.0,
            y: self.avatarShadowHost.frame.maxY - sealSide + 2.0,
            width: sealSide,
            height: sealSide
        )

        // Centered name + DEV pill lockup
        let nameSize = self.nameLabel.sizeThatFits(CGSize(width: cardWidth - 108.0, height: 28.0))
        let pillW: CGFloat = 38.0
        let pillH: CGFloat = 20.0
        let gap: CGFloat = 7.0
        let rowW = ceil(nameSize.width) + gap + pillW
        let rowH = max(ceil(nameSize.height), pillH)
        self.nameRow.frame = CGRect(x: floor((cardWidth - rowW) * 0.5), y: self.avatarShadowHost.frame.maxY + 14.0, width: rowW, height: rowH)
        self.nameLabel.frame = CGRect(x: 0.0, y: floor((rowH - ceil(nameSize.height)) * 0.5), width: ceil(nameSize.width), height: ceil(nameSize.height))
        self.devPill.frame = CGRect(x: self.nameLabel.frame.maxX + gap, y: floor((rowH - pillH) * 0.5) + 1.0, width: pillW, height: pillH)
        self.devLabel.frame = self.devPill.bounds

        self.roleLabel.frame = CGRect(x: 20.0, y: self.nameRow.frame.maxY + 6.0, width: cardWidth - 40.0, height: 20.0)
        self.metaLabel.frame = CGRect(x: 20.0, y: self.roleLabel.frame.maxY + 3.0, width: cardWidth - 40.0, height: 17.0)

        let pad: CGFloat = 20.0
        let btnSpacing: CGFloat = 10.0
        let rowTop = self.metaLabel.frame.maxY + 22.0
        let halfW = floor((cardWidth - pad * 2.0 - btnSpacing) * 0.5)
        let btnH: CGFloat = 44.0
        self.githubButton.frame = CGRect(x: pad, y: rowTop, width: halfW, height: btnH)
        self.repoButton.frame = CGRect(x: pad + halfW + btnSpacing, y: rowTop, width: cardWidth - pad * 2.0 - halfW - btnSpacing, height: btnH)
    }

    private func configureActionButton(_ button: UIButton, title: String, image: UIImage?, tint: UIColor, background: UIColor) {
        var config = UIButton.Configuration.filled()
        config.baseBackgroundColor = background
        config.baseForegroundColor = tint
        config.image = image
        config.imagePadding = 7.0
        config.cornerStyle = .fixed
        config.background.cornerRadius = 14.0
        var attr = AttributedString(title)
        attr.font = UIFont.systemFont(ofSize: 14.5, weight: .semibold)
        config.attributedTitle = attr
        button.configuration = config
        self.addSpringTouch(to: button)
    }

    private func addSpringTouch(to button: UIButton) {
        button.addTarget(self, action: #selector(self.buttonDown(_:)), for: [.touchDown, .touchDragEnter])
        button.addTarget(self, action: #selector(self.buttonUp(_:)), for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
    }

    @objc private func buttonDown(_ sender: UIButton) {
        UIView.animate(withDuration: 0.12, delay: 0.0, options: [.allowUserInteraction], animations: {
            sender.transform = CGAffineTransform(scaleX: 0.95, y: 0.95)
        })
    }

    @objc private func buttonUp(_ sender: UIButton) {
        UIView.animate(withDuration: 0.30, delay: 0.0, usingSpringWithDamping: 0.68, initialSpringVelocity: 0.5, options: [.allowUserInteraction], animations: {
            sender.transform = .identity
        })
    }

    @objc private func openGitHubProfile() {
        self.dismissThenOpen("https://github.com/Fuilex")
    }

    @objc private func openRepo() {
        self.dismissThenOpen("https://github.com/Fuilex/GhostGram-v2")
    }

    private func dismissThenOpen(_ url: String) {
        self.dismiss(animated: true) { [weak self] in
            self?.context.sharedContext.applicationBindings.openUrl(url)
        }
    }

    @objc private func dismissAnimated() {
        self.dismiss(animated: true, completion: nil)
    }

    /// Clean vector GitHub mark silhouette rendered at screen scale.
    private static func makeGitHubIcon(side: CGFloat, color: UIColor) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = UIScreen.main.scale
        format.opaque = false
        let img = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { ctx in
            let cg = ctx.cgContext
            let s = side / 24.0
            cg.scaleBy(x: s, y: s)
            cg.setFillColor(color.cgColor)
            let p = UIBezierPath()
            p.move(to: CGPoint(x: 12.0, y: 1.5))
            p.addCurve(to: CGPoint(x: 1.5, y: 12.25), controlPoint1: CGPoint(x: 6.2, y: 1.5), controlPoint2: CGPoint(x: 1.5, y: 6.3))
            p.addCurve(to: CGPoint(x: 8.68, y: 22.45), controlPoint1: CGPoint(x: 1.5, y: 17.0), controlPoint2: CGPoint(x: 4.5, y: 21.02))
            p.addCurve(to: CGPoint(x: 9.38, y: 21.75), controlPoint1: CGPoint(x: 9.2, y: 22.55), controlPoint2: CGPoint(x: 9.38, y: 22.22))
            p.addLine(to: CGPoint(x: 9.38, y: 19.35))
            p.addCurve(to: CGPoint(x: 5.75, y: 18.25), controlPoint1: CGPoint(x: 6.45, y: 20.0), controlPoint2: CGPoint(x: 5.83, y: 18.38))
            p.addCurve(to: CGPoint(x: 4.48, y: 16.9), controlPoint1: CGPoint(x: 5.27, y: 17.0), controlPoint2: CGPoint(x: 4.58, y: 16.65))
            p.addCurve(to: CGPoint(x: 6.18, y: 16.95), controlPoint1: CGPoint(x: 3.52, y: 16.25), controlPoint2: CGPoint(x: 4.55, y: 16.28))
            p.addCurve(to: CGPoint(x: 7.78, y: 18.08), controlPoint1: CGPoint(x: 7.25, y: 17.02), controlPoint2: CGPoint(x: 7.8, y: 18.08))
            p.addCurve(to: CGPoint(x: 11.45, y: 18.65), controlPoint1: CGPoint(x: 8.72, y: 19.7), controlPoint2: CGPoint(x: 10.25, y: 19.22))
            p.addCurve(to: CGPoint(x: 12.1, y: 16.85), controlPoint1: CGPoint(x: 11.55, y: 17.95), controlPoint2: CGPoint(x: 11.82, y: 17.32))
            p.addCurve(to: CGPoint(x: 6.75, y: 12.2), controlPoint1: CGPoint(x: 9.75, y: 16.58), controlPoint2: CGPoint(x: 6.75, y: 15.65))
            p.addCurve(to: CGPoint(x: 7.82, y: 9.25), controlPoint1: CGPoint(x: 6.75, y: 10.9), controlPoint2: CGPoint(x: 7.2, y: 9.85))
            p.addCurve(to: CGPoint(x: 7.95, y: 6.32), controlPoint1: CGPoint(x: 7.7, y: 8.95), controlPoint2: CGPoint(x: 7.35, y: 7.75))
            p.addCurve(to: CGPoint(x: 10.82, y: 7.42), controlPoint1: CGPoint(x: 7.95, y: 6.32), controlPoint2: CGPoint(x: 8.92, y: 6.0))
            p.addCurve(to: CGPoint(x: 15.18, y: 7.42), controlPoint1: CGPoint(x: 11.75, y: 7.15), controlPoint2: CGPoint(x: 14.25, y: 7.15))
            p.addCurve(to: CGPoint(x: 18.05, y: 6.32), controlPoint1: CGPoint(x: 17.08, y: 6.0), controlPoint2: CGPoint(x: 18.05, y: 6.32))
            p.addCurve(to: CGPoint(x: 18.18, y: 9.25), controlPoint1: CGPoint(x: 18.65, y: 7.75), controlPoint2: CGPoint(x: 18.3, y: 8.95))
            p.addCurve(to: CGPoint(x: 19.25, y: 12.2), controlPoint1: CGPoint(x: 18.8, y: 9.85), controlPoint2: CGPoint(x: 19.25, y: 10.9))
            p.addCurve(to: CGPoint(x: 13.88, y: 16.85), controlPoint1: CGPoint(x: 19.25, y: 15.65), controlPoint2: CGPoint(x: 16.25, y: 16.58))
            p.addCurve(to: CGPoint(x: 14.62, y: 19.0), controlPoint1: CGPoint(x: 14.32, y: 17.25), controlPoint2: CGPoint(x: 14.62, y: 18.0))
            p.addLine(to: CGPoint(x: 14.62, y: 21.75))
            p.addCurve(to: CGPoint(x: 15.32, y: 22.45), controlPoint1: CGPoint(x: 14.62, y: 22.22), controlPoint2: CGPoint(x: 14.8, y: 22.55))
            p.addCurve(to: CGPoint(x: 22.5, y: 12.25), controlPoint1: CGPoint(x: 19.5, y: 21.02), controlPoint2: CGPoint(x: 22.5, y: 17.0))
            p.addCurve(to: CGPoint(x: 12.0, y: 1.5), controlPoint1: CGPoint(x: 22.5, y: 6.3), controlPoint2: CGPoint(x: 17.8, y: 1.5))
            p.close()
            cg.addPath(p.cgPath)
            cg.fillPath()
        }
        return img.withRenderingMode(.alwaysTemplate)
    }
}
