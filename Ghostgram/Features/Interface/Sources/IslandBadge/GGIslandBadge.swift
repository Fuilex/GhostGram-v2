import Foundation
import UIKit
import Display
import SwiftSignalKit
import Postbox
import TelegramCore
import AccountContext
import DeviceModel
import GGCore
import GGHooks

/// «Бейдж под островом» (app_icons_badges, SG-I2/I3): a pill drawn behind the cutout / Dynamic
/// Island. It is invisible to the eye (the cutout covers it) and shows up on screenshots and
/// screen recordings.
///
/// Telegram has a badge of its own there (`Window1.badgeView`, the blue «Telegram» pill, notch
/// phones only, fixed y = 5). It is never shown (owner, 2026-10-28: only the Ghostgram badge): its
/// image is dropped and it is faded out (`alpha`, which Telegram never touches — it only drives
/// `isHidden`); the view itself stays, Telegram inserts controllers below it. Our badge lives in a
/// full-window pass-through host; with the feature off there is no badge at all. Visibility
/// follows Telegram's own rules: phone with a cutout, app active, portrait.
final class GGIslandBadge {
    static let shared = GGIslandBadge()

    private weak var window: Window1?
    private var hostView: GGIslandBadgeHostView?
    private var isActive = true
    private var lifecycleObservers: [NSObjectProtocol] = []
    private var activeDisposable: Disposable?
    private var settingsDisposable: Disposable?
    private var peerDisposable: Disposable?
    private var themeDisposable: Disposable?
    private var storeDisposable: Disposable?
    private var accountPeer: EnginePeer?
    private var appIsDark = true
    private var boundAccountId: AccountRecordId?

    private init() {
    }

    func register() {
        GGLifecycleHooks.rootControllersDidLoad.register({ context, _ in
            GGIslandBadge.shared.attach(context: context)
        })
        GGLifecycleHooks.applicationWillResignActive.register({
            GGIslandBadge.shared.setAppActiveImmediately(false)
        })
        GGLifecycleHooks.applicationDidEnterBackground.register({
            GGIslandBadge.shared.setAppActiveImmediately(false)
        })
        GGLifecycleHooks.applicationDidBecomeActive.register({
            GGIslandBadge.shared.setAppActiveImmediately(true)
        })
        GGBadgeStore.shared.migrateLegacyBadgesIfNeeded()
    }

    private func registerLifecycleObserversIfNeeded() {
        if !self.lifecycleObservers.isEmpty {
            return
        }
        let center = NotificationCenter.default
        var deactivateNames: [NSNotification.Name] = [
            UIApplication.willResignActiveNotification,
            UIApplication.didEnterBackgroundNotification
        ]
        var activateNames: [NSNotification.Name] = [
            UIApplication.didBecomeActiveNotification
        ]
        if #available(iOS 13.0, *) {
            deactivateNames.append(UIScene.willDeactivateNotification)
            deactivateNames.append(UIScene.didEnterBackgroundNotification)
            activateNames.append(UIScene.didActivateNotification)
        }
        // `queue: nil` delivers synchronously on the posting (main) thread so the badge hides
        // before iOS starts scaling the window or captures the App Switcher snapshot.
        for name in deactivateNames {
            self.lifecycleObservers.append(center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                self?.setAppActiveImmediately(false)
            })
        }
        for name in activateNames {
            self.lifecycleObservers.append(center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                self?.setAppActiveImmediately(true)
            })
        }
    }

    /// Synchronous visibility switch with `CATransaction.flush()` on deactivate so the badge
    /// disappears before iOS shrinks the app window or captures the App Switcher snapshot.
    private func setAppActiveImmediately(_ active: Bool) {
        let apply = {
            self.isActive = active
            self.hostView?.setAppActive(active, flushImmediately: !active)
        }
        if Thread.isMainThread {
            apply()
        } else {
            DispatchQueue.main.async(execute: apply)
        }
    }

    /// Main thread. The window is the same for every account; the first call wires everything.
    private func attach(context: AccountContext) {
        guard context.sharedContext.applicationBindings.isMainApp, let window = context.sharedContext.mainWindow else {
            return
        }
        if self.boundAccountId != context.account.id {
            self.boundAccountId = context.account.id
            self.peerDisposable?.dispose()
            self.peerDisposable = (context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
            |> deliverOnMainQueue).start(next: { [weak self] peer in
                guard let self else {
                    return
                }
                self.accountPeer = peer
                self.applyCurrent()
            })
        }
        if self.window === window {
            return
        }
        self.window = window
        self.isActive = UIApplication.shared.applicationState == .active
        self.registerLifecycleObserversIfNeeded()
        // Telegram shows its badge only once the root controller exists (`setForceBadgeHidden`,
        // after a 0.4 s delay), i.e. after this point.
        window.badgeView.image = nil
        window.badgeView.alpha = 0.0

        self.activeDisposable = (context.sharedContext.applicationBindings.applicationIsActive
        |> distinctUntilChanged
        |> deliverOnMainQueue).start(next: { [weak self] value in
            guard let self else {
                return
            }
            self.setAppActiveImmediately(value)
        })

        self.themeDisposable?.dispose()
        self.themeDisposable = (context.sharedContext.presentationData
        |> map { $0.theme.overallDarkAppearance }
        |> distinctUntilChanged
        |> deliverOnMainQueue).start(next: { [weak self] isDark in
            guard let self else {
                return
            }
            self.appIsDark = isDark
            self.applyCurrent()
        })

        let badgeSignal = combineLatest(
            InterfaceSettings.islandBadge.signal,
            InterfaceSettings.islandBadgeMode.signal,
            InterfaceSettings.islandBadgeSelection.signal,
            InterfaceSettings.islandBadgeCustomText.signal,
            InterfaceSettings.islandBadgeShowAtSign.signal,
            InterfaceSettings.islandBadgeTheme.signal,
            InterfaceSettings.islandBadgeBgColor.signal,
            InterfaceSettings.islandBadgeTextColor.signal,
            InterfaceSettings.islandBadgeFitIsland.signal,
            InterfaceSettings.islandBadgeScale.signal,
            InterfaceSettings.islandBadgeLogoScale.signal,
            InterfaceSettings.islandBadgeFontSize.signal,
            InterfaceSettings.islandBadgeBorder.signal
        )
        self.settingsDisposable = (badgeSignal
        |> deliverOnMainQueue).start(next: { [weak self] _, _, _, _, _, _, _, _, _, _, _, _, _ in
            self?.applyCurrent()
        })
    }

    private func applyCurrent() {
        guard let window = self.window else {
            return
        }
        let config = GGIslandBadgeRenderer.Configuration.current(accountPeer: self.accountPeer, appIsDark: self.appIsDark)
        guard config.enabled, GGIslandBadgeGeometry.isSupported else {
            if let hostView = self.hostView {
                hostView.removeFromSuperview()
                self.hostView = nil
            }
            return
        }
        let hostView: GGIslandBadgeHostView
        if let current = self.hostView {
            hostView = current
        } else {
            hostView = GGIslandBadgeHostView(frame: window.hostView.containerView.bounds)
            hostView.setAppActive(self.isActive, flushImmediately: false)
            window.hostView.containerView.addSubview(hostView)
            self.hostView = hostView
        }
        if let rendered = GGIslandBadgeRenderer.render(config) {
            hostView.fitIsland = config.fitIsland
            hostView.badgeSize = rendered.size
            hostView.image = rendered.image
        } else {
            hostView.image = nil
        }
    }

    /// Called after the studio re-renders the selected badge.
    func reloadImage() {
        if self.hostView != nil {
            self.applyCurrent()
        }
    }
}

/// Where the pill goes. Offsets are the measured ones of the old client (top of the pill from the
/// top of the screen, in points at native scale); a phone this build does not know falls back to
/// the safe area: ≥ 59 pt is a Dynamic Island, ≥ 44 pt a notch.
enum GGIslandBadgeGeometry {
    static var isSupported: Bool {
        return GGIslandBadgeGeometry.topOffset(safeTop: GGIslandBadgeGeometry.systemSafeTop) != nil
    }

    static var systemSafeTop: CGFloat {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
        return windows.first(where: { $0.isKeyWindow })?.safeAreaInsets.top ?? windows.first?.safeAreaInsets.top ?? 0.0
    }

    static func topOffset(safeTop: CGFloat) -> CGFloat? {
        if UIDevice.current.userInterfaceIdiom != .phone {
            return nil
        }
        let offset: CGFloat
        switch DeviceModel.current {
        case .iPhoneX, .iPhoneXS, .iPhone11Pro, .iPhone12Mini, .iPhone13Mini:
            offset = 2.0
        case .iPhone11, .iPhoneXR, .iPhone12ProMax, .iPhone13ProMax, .iPhone14Plus:
            offset = 6.0
        case .iPhone11ProMax, .iPhoneXSMax, .iPhone12, .iPhone12Pro, .iPhone13, .iPhone13Pro, .iPhone14, .iPhone16e:
            offset = 4.0
        case .iPhone14Pro, .iPhone15, .iPhone15Pro, .iPhone16, .iPhone17:
            offset = 18.0
        case .iPhone14ProMax, .iPhone15Plus, .iPhone15ProMax, .iPhone16Plus:
            offset = 19.0
        case .iPhone16Pro, .iPhone17Pro, .iPhoneAir:
            offset = 21.0
        case .iPhone16ProMax, .iPhone17ProMax:
            offset = 22.0
        default:
            // Unknown or newer phone: decide by the cutout the system reports.
            if safeTop >= 59.0 {
                offset = 20.0
            } else if safeTop >= 44.0 {
                offset = 4.0
            } else {
                return nil
            }
        }
        // Display Zoom scales the whole interface; the cutout does not move.
        let scaleFactor = UIScreen.main.scale / max(1.0, UIScreen.main.nativeScale)
        return floorToScreenPixels(offset * scaleFactor)
    }
}

/// Full-window, touch-transparent host; positions the pill on every size change (rotation).
private final class GGIslandBadgeHostView: UIView {
    private let imageView = UIImageView()

    var badgeSize: CGSize = GGBadgeDocument.canvasSize
    var fitIsland = false

    var image: UIImage? {
        didSet {
            self.imageView.image = self.image
            self.setNeedsLayout()
        }
    }

    private(set) var isAppActive = true

    func setAppActive(_ active: Bool, flushImmediately: Bool) {
        self.isAppActive = active
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if active {
            self.isHidden = false
            self.alpha = 1.0
            self.layer.opacity = 1.0
            self.setNeedsLayout()
            self.layoutIfNeeded()
        } else {
            self.isHidden = true
            self.alpha = 0.0
            self.layer.opacity = 0.0
            self.imageView.isHidden = true
        }
        CATransaction.commit()
        if flushImmediately {
            CATransaction.flush()
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        self.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        self.accessibilityElementsHidden = true
        self.imageView.contentMode = .scaleAspectFit
        self.addSubview(self.imageView)
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = self.bounds.size
        let isPortrait = size.width < size.height
        let safeTop = self.window?.safeAreaInsets.top ?? GGIslandBadgeGeometry.systemSafeTop
        var sceneActive = true
        if #available(iOS 13.0, *), let scene = self.window?.windowScene {
            sceneActive = scene.activationState == .foregroundActive
        } else {
            sceneActive = UIApplication.shared.applicationState == .active
        }
        guard isPortrait, self.isAppActive, sceneActive, self.image != nil, let baseTop = GGIslandBadgeGeometry.topOffset(safeTop: safeTop) else {
            self.imageView.isHidden = true
            return
        }
        self.imageView.isHidden = false
        let badgeSize = self.badgeSize
        // `baseTop + 11 * scaleFactor` is the exact calibrated vertical center of the Dynamic Island / notch
        // across all iPhone models (both 59 pt and 62 pt safeTop devices).
        let scaleFactor = UIScreen.main.scale / max(1.0, UIScreen.main.nativeScale)
        let originalCenterY = baseTop + (GGBadgeDocument.canvasSize.height * 0.5) * scaleFactor
        let top = max(2.0, floorToScreenPixels(originalCenterY - badgeSize.height * 0.5))
        self.imageView.frame = CGRect(origin: CGPoint(x: floorToScreenPixels((size.width - badgeSize.width) / 2.0), y: top), size: badgeSize)
    }
}
