import Foundation
import UIKit
import MediaPlayer
import AVFoundation
import Display
import AsyncDisplayKit
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import AccountContext
import LocalizedPeerData
import UniversalMediaPlayer
import PeerMessagesMediaPlaylist
import ComponentFlow
import GlassBackgroundComponent
import MusicAlbumArtResources
import PhotoResources
import AvatarNode
import UndoUI
import AttachmentFileController
import LegacyMediaPickerUI
import ICloudResources
import GGCore
import GGAppearance

/// Apple Music style Playlist controller (Beta).
/// - Floating rounded card (almost full-screen with continuous top & bottom squircle corners) matching Telegram's modal player geometry.
/// - Opens & closes via closed-form 120 FPS ProMotion `GGSpring1D` + `SharedDisplayLinkDriver(.max)`:
///   - When opened from the dock mini-player (`dockSource != nil`), morphs straight out of and back into the dock pill seamlessly.
///   - When opened from a Profile or Chat (`dockSource == nil`), rises & dismisses on a fluid 120 Hz Telegram spring with interactive pull-down velocity handoff.
/// - Built-in floating Liquid Glass bottom mini-controls card (artwork + track/artist + scrub bar + transport + system volume)
///   that smoothly 120 Hz spring-collapses into a sleek 52pt mini-player pill on scroll down and expands on scroll up or tap.
/// - Pure OLED black dark mode, accent avatar rings (own / dual chat), stretched hero avatar (other users),
///   Telegram app language live, all Glass controls obeying GhostGram's Liquid Glass mod settings, subtle track press highlight,
///   smooth non-flashing pagination, and low-power GPU equalizer that fades out on pause.
final class GGAppleMusicPlaylistController: ViewController, OverlayAudioPlayerController, UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate, UIGestureRecognizerDelegate {
    enum Source {
        case savedMusic(peerId: EnginePeer.Id, context: ProfileSavedMusicContext)
        case chat(chatLocation: ChatLocation, peerId: EnginePeer.Id)

        var peerId: EnginePeer.Id {
            switch self {
            case let .savedMusic(peerId, _):
                return peerId
            case let .chat(_, peerId):
                return peerId
            }
        }
    }

    private struct TrackEntry {
        let file: TelegramMediaFile
        let message: Message?
    }

    private enum SortMode: Int {
        case original = 0
        case title = 1
        case artist = 2
        case downloadedFirst = 3
    }

    /// Set by `GGDockMiniPlayerOverlay` when opened from the floating dock mini-player.
    weak var dockSource: GGDockMiniPlayerTransitionSource?

    private let context: AccountContext
    private let peerId: EnginePeer.Id
    private let savedMusicContext: ProfileSavedMusicContext?
    private let chatLocationSource: ChatLocation?
    private let initialOrder: MusicPlaybackSettingsOrder
    private weak var parentNav: NavigationController?

    private var presentationData: PresentationData
    private var presentationDataDisposable: Disposable?
    private var accentColorDisposable: Disposable?
    private var savedMusicDisposable: Disposable?
    private var chatMusicDisposable: Disposable?
    private var peerDisposable: Disposable?
    private var ownPeerDisposable: Disposable?
    private var heroImageDisposable: Disposable?
    private var mediaStateDisposable: Disposable?
    private var offlineObserver: NSObjectProtocol?
    private var accountInUseDisposable: Disposable?

    private var peer: EnginePeer?
    private var ownPeer: EnginePeer?
    private var allEntries: [TrackEntry] = []
    private var displayedEntries: [TrackEntry] = []
    private var seenChatMessageIds: Set<EngineMessage.Id> = []
    private var chatSearchState: SearchMessagesState?
    private var isLoadingChatPage: Bool = false
    private var chatSearchCompleted: Bool = false

    private var totalCount: Int32?
    private var canLoadMoreSaved: Bool = true
    private var sortMode: SortMode = .original
    private var searchQuery: String = ""

    private var currentPlayingFileId: Int64?
    private var currentPlayingMessageId: EngineMessage.Id?
    private var isCurrentlyPlaying: Bool = false
    private var isThisPlaylistActive: Bool = false
    private var isDownloadingAll: Bool = false
    private var downloadProgress: CGFloat = 0.0

    // MARK: - Presentation & 120 Hz Spring Morph State

    private var animatedIn: Bool = false
    private var isDismissing: Bool = false
    private var isTransitioning: Bool = false
    private var dockOrigin: CGRect = .zero
    private var morphStartSheet: CGRect?
    private var morphStartRadius: CGFloat?
    private var pendingDismissDragY: CGFloat = 0.0
    private var pendingDismissVelocityY: CGFloat = 0.0
    private var springState: GGSpring1D?
    private var springLink: SharedDisplayLinkDriver.Link?
    private var springCompletion: (() -> Void)?

    private var morphSheetView: UIView?
    private var morphGlassContainer: GlassBackgroundContainerView?
    private var morphGlassView: GlassBackgroundView?
    private var morphFieldFill: UIView?
    private var morphRimLayer: CALayer?
    private var barRiderWrap: UIView?
    private var barRiderView: UIImageView?

    private var dismissPanGesture: UIPanGestureRecognizer?
    private var isInteractiveDraggingDismiss: Bool = false
    private var lastScrollOffsetY: CGFloat = 0.0

    // MARK: - Views

    private let dimView = UIView()
    private let sheetShadowHost = UIView()
    private let sheetClipView = UIView()
    private let contentAnchorView = UIView()
    private let grabberView = UIView()

    private let tableView = UITableView(frame: .zero, style: .plain)
    private let headerHost = UIView()

    // Hero background (other users' profile playlists)
    private let heroImageView = UIImageView()
    private let heroFallbackGradient = CAGradientLayer()
    private let heroBottomFade = CAGradientLayer()

    // Avatars (own avatar with accent ring OR paired dual avatars in accent rings for 1-on-1 chat)
    private let singleAvatarRing = UIView()
    private let singleAvatarInnerGap = UIView()
    private let singleAvatarNode = AvatarNode(font: avatarPlaceholderFont(size: 26.0))
    private let dualAvatarHost = UIView()
    private let dualLeftAvatarRing = UIView()
    private let dualLeftAvatarGap = UIView()
    private let dualLeftAvatarNode = AvatarNode(font: avatarPlaceholderFont(size: 22.0))
    private let dualRightAvatarRing = UIView()
    private let dualRightAvatarGap = UIView()
    private let dualRightAvatarNode = AvatarNode(font: avatarPlaceholderFont(size: 22.0))

    // Liquid Glass Search + Sort bar (own playlist & chat playlists)
    private let searchGlassContainer = GlassBackgroundContainerView()
    private let searchGlassView = GlassBackgroundView()
    private let searchIconView = UIImageView()
    private let searchField = UITextField()
    private let clearSearchButton = UIButton(type: .system)
    private let sortGlassContainer = GlassBackgroundContainerView()
    private let sortGlassView = GlassBackgroundView()
    private let sortButton = UIButton(type: .system)

    // Header text & action controls
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let metaLabel = UILabel()

    private let actionsGlassContainer = GlassBackgroundContainerView(spacing: 10.0)
    private let shuffleGlassView = GlassBackgroundView()
    private let shuffleButton = UIButton(type: .system)
    private let downloadGlassView = GlassBackgroundView()
    private let downloadButton = UIButton(type: .system)
    private let downloadRingLayer = CAShapeLayer()
    private let playButton = UIButton(type: .custom)

    // Progressive Apple Music feathered top blur + floating Liquid Glass buttons (ALL obey mod Glass settings!)
    private let topBlurHost = UIView()
    private let topBlurEffectView = UIVisualEffectView(effect: nil)
    private let topBlurTintLayer = CAGradientLayer()
    private let topBlurMaskLayer = CAGradientLayer()
    private let stickyTitleLabel = UILabel()

    private let topGlassContainer = GlassBackgroundContainerView(spacing: 8.0)
    private let backGlassView = GlassBackgroundView()
    private let backButton = UIButton(type: .system)
    private let addGlassView = GlassBackgroundView()
    private let addButton = UIButton(type: .system)
    private let moreGlassView = GlassBackgroundView()
    private let moreButton = UIButton(type: .system)

    // Built-in floating Liquid Glass bottom mini-controls card (smoothly collapses to 52pt mini pill on scroll!)
    private lazy var bottomPlayerCard = GGPlaylistBottomPlayerCard(context: self.context)

    private var lastLayout: ContainerViewLayout?

    private var isOwnPlaylist: Bool {
        return self.peerId == self.context.account.peerId
    }

    private var isChatPlaylist: Bool {
        return self.chatLocationSource != nil
    }

    private var isPrivateUserChatPlaylist: Bool {
        guard self.isChatPlaylist && !self.isOwnPlaylist else {
            return false
        }
        if case .user = self.peer {
            return true
        }
        return self.peerId.namespace == Namespaces.Peer.CloudUser
    }

    private var showsSearchBar: Bool {
        return self.isOwnPlaylist || self.isChatPlaylist
    }

    private var usesHeroImageLayout: Bool {
        return !self.isOwnPlaylist && !self.isPrivateUserChatPlaylist && !self.isChatPlaylist
    }

    private var canAddTracks: Bool {
        return self.isOwnPlaylist && self.savedMusicContext != nil
    }

    private var accentColor: UIColor {
        return GGPlaylistSettings.resolvedAccentColor(theme: self.presentationData.theme)
    }

    private var accentForegroundColor: UIColor {
        if GGPlaylistSettings.accentColor.value == "mono" {
            return self.presentationData.theme.overallDarkAppearance ? UIColor.black : .white
        }
        return .white
    }

    private var isCyrillic: Bool {
        let code = self.presentationData.strings.baseLanguageCode.lowercased()
        return code.hasPrefix("ru") || code.hasPrefix("uk") || code.hasPrefix("be") || code.hasPrefix("kk")
    }

    init(
        context: AccountContext,
        source: Source,
        initialOrder: MusicPlaybackSettingsOrder,
        parentNavigationController: NavigationController?
    ) {
        self.context = context
        self.peerId = source.peerId
        switch source {
        case let .savedMusic(_, ctx):
            self.savedMusicContext = ctx
            self.chatLocationSource = nil
        case let .chat(loc, _):
            self.savedMusicContext = nil
            self.chatLocationSource = loc
        }
        self.initialOrder = initialOrder
        self.parentNav = parentNavigationController
        self.presentationData = context.sharedContext.currentPresentationData.with { $0 }
        super.init(navigationBarPresentationData: nil)
        self.displayNavigationBar = false
        self.statusBar.statusBarStyle = .Ignore
        self.automaticallyControlPresentationContextLayout = false
        self.ready.set(.single(true))
        self.accountInUseDisposable = context.sharedContext.setAccountUserInterfaceInUse(context.account.id)
    }

    required init(coder aDecoder: NSCoder) {
        preconditionFailure()
    }

    deinit {
        self.springLink?.invalidate()
        self.presentationDataDisposable?.dispose()
        self.accentColorDisposable?.dispose()
        self.savedMusicDisposable?.dispose()
        self.chatMusicDisposable?.dispose()
        self.peerDisposable?.dispose()
        self.ownPeerDisposable?.dispose()
        self.heroImageDisposable?.dispose()
        self.mediaStateDisposable?.dispose()
        self.accountInUseDisposable?.dispose()
        if let observer = self.offlineObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: - View Setup

    override func loadDisplayNode() {
        self.displayNode = ASDisplayNode()
        let root = self.displayNode.view
        root.backgroundColor = .clear
        root.clipsToBounds = false

        // Dimming scrim behind the floating rounded playlist card
        self.dimView.alpha = 0.0
        let dimTap = UITapGestureRecognizer(target: self, action: #selector(self.dimTapped))
        self.dimView.addGestureRecognizer(dimTap)
        root.addSubview(self.dimView)

        // Floating card shadow & clip host (rounded top AND bottom squircle corners)
        self.sheetShadowHost.backgroundColor = .clear
        self.sheetShadowHost.layer.shadowColor = UIColor.black.cgColor
        self.sheetShadowHost.layer.shadowOpacity = 0.34
        self.sheetShadowHost.layer.shadowRadius = 26.0
        self.sheetShadowHost.layer.shadowOffset = CGSize(width: 0.0, height: 8.0)
        root.addSubview(self.sheetShadowHost)

        self.sheetClipView.layer.cornerCurve = .continuous
        self.sheetClipView.clipsToBounds = true
        self.sheetShadowHost.addSubview(self.sheetClipView)

        self.contentAnchorView.backgroundColor = .clear
        self.sheetClipView.addSubview(self.contentAnchorView)

        self.tableView.dataSource = self
        self.tableView.delegate = self
        self.tableView.register(GGAppleMusicTrackRowCell.self, forCellReuseIdentifier: GGAppleMusicTrackRowCell.reuseId)
        self.tableView.rowHeight = 64.0
        self.tableView.separatorStyle = .singleLine
        self.tableView.separatorInset = UIEdgeInsets(top: 0.0, left: 76.0, bottom: 0.0, right: 16.0)
        self.tableView.contentInsetAdjustmentBehavior = .never
        self.tableView.keyboardDismissMode = .onDrag
        self.tableView.showsVerticalScrollIndicator = true
        self.tableView.backgroundColor = .clear
        self.contentAnchorView.addSubview(self.tableView)

        self.setupHeaderViews()
        self.setupTopBarViews(in: self.contentAnchorView)

        self.grabberView.layer.cornerRadius = 2.0
        self.grabberView.isUserInteractionEnabled = false
        self.contentAnchorView.addSubview(self.grabberView)

        // Built-in floating Liquid Glass bottom mini-controls card (NO dock bar!)
        self.bottomPlayerCard.onVisibilityChanged = { [weak self] _ in
            if let self, let layout = self.lastLayout {
                self.updateTableInsets(for: layout)
            }
        }
        self.sheetClipView.addSubview(self.bottomPlayerCard)

        // Interactive pull-down-to-dismiss gesture (hands velocity straight into 120 Hz GGSpring1D!)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(self.handleDismissPan(_:)))
        pan.delegate = self
        self.sheetClipView.addGestureRecognizer(pan)
        self.dismissPanGesture = pan

        self.bindSignals()
        self.applyTheme()

        // Hide until viewDidAppear kicks off our 120 Hz spring animation
        self.sheetShadowHost.alpha = 0.0
        self.displayNodeDidLoad()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !self.animatedIn {
            self.animatedIn = true
            if let layout = self.lastLayout {
                self.updateLayout(layout)
            }
            self.animateIn()
        }
    }

    override func dismiss(completion: (() -> Void)? = nil) {
        if self.isDismissing {
            return
        }
        self.isDismissing = true
        self.view.endEditing(true)
        self.animateOut { [weak self] in
            if let self {
                if self.navigationController != nil {
                    self.dismiss(animated: false, completion: nil)
                } else {
                    self.presentingViewController?.dismiss(animated: false, completion: nil)
                }
            }
            completion?()
        }
    }

    private func setupHeaderViews() {
        self.headerHost.clipsToBounds = false

        if self.usesHeroImageLayout {
            self.heroFallbackGradient.startPoint = CGPoint(x: 0.15, y: 0.0)
            self.heroFallbackGradient.endPoint = CGPoint(x: 0.85, y: 1.0)
            self.heroFallbackGradient.colors = [
                UIColor(rgb: 0x3A2D5C).cgColor,
                UIColor(rgb: 0x5C2C4B).cgColor,
                UIColor(rgb: 0x1A1E2B).cgColor
            ]
            self.headerHost.layer.addSublayer(self.heroFallbackGradient)

            self.heroImageView.contentMode = .scaleAspectFill
            self.heroImageView.clipsToBounds = true
            self.headerHost.addSubview(self.heroImageView)

            self.heroBottomFade.startPoint = CGPoint(x: 0.5, y: 0.0)
            self.heroBottomFade.endPoint = CGPoint(x: 0.5, y: 1.0)
            self.headerHost.layer.addSublayer(self.heroBottomFade)
        } else {
            if self.showsSearchBar {
                self.searchGlassContainer.isUserInteractionEnabled = false
                self.headerHost.addSubview(self.searchGlassContainer)
                self.searchGlassContainer.contentView.addSubview(self.searchGlassView)

                let searchCfg = UIImage.SymbolConfiguration(pointSize: 14.5, weight: .semibold)
                self.searchIconView.image = UIImage(systemName: "magnifyingglass", withConfiguration: searchCfg)
                self.searchIconView.contentMode = .center
                self.headerHost.addSubview(self.searchIconView)

                self.searchField.font = UIFont.systemFont(ofSize: 15.0, weight: .regular)
                self.searchField.returnKeyType = .search
                self.searchField.delegate = self
                self.searchField.addTarget(self, action: #selector(self.searchChanged), for: .editingChanged)
                self.headerHost.addSubview(self.searchField)

                let clearCfg = UIImage.SymbolConfiguration(pointSize: 12.0, weight: .bold)
                self.clearSearchButton.setImage(UIImage(systemName: "xmark.circle.fill", withConfiguration: clearCfg), for: .normal)
                self.clearSearchButton.isHidden = true
                self.clearSearchButton.addTarget(self, action: #selector(self.clearSearchTapped), for: .touchUpInside)
                self.headerHost.addSubview(self.clearSearchButton)

                self.sortGlassContainer.isUserInteractionEnabled = false
                self.headerHost.addSubview(self.sortGlassContainer)
                self.sortGlassContainer.contentView.addSubview(self.sortGlassView)

                self.sortButton.titleLabel?.font = UIFont.systemFont(ofSize: 14.5, weight: .semibold)
                self.sortButton.showsMenuAsPrimaryAction = true
                self.headerHost.addSubview(self.sortButton)
            }

            if self.isPrivateUserChatPlaylist {
                self.headerHost.addSubview(self.dualAvatarHost)

                self.dualLeftAvatarRing.layer.borderWidth = 2.5
                self.dualLeftAvatarRing.clipsToBounds = true
                self.dualAvatarHost.addSubview(self.dualLeftAvatarRing)
                self.dualLeftAvatarGap.clipsToBounds = true
                self.dualLeftAvatarRing.addSubview(self.dualLeftAvatarGap)
                self.dualLeftAvatarGap.addSubview(self.dualLeftAvatarNode.view)

                self.dualRightAvatarRing.layer.borderWidth = 2.5
                self.dualRightAvatarRing.clipsToBounds = true
                self.dualAvatarHost.addSubview(self.dualRightAvatarRing)
                self.dualRightAvatarGap.clipsToBounds = true
                self.dualRightAvatarRing.addSubview(self.dualRightAvatarGap)
                self.dualRightAvatarGap.addSubview(self.dualRightAvatarNode.view)
            } else {
                self.singleAvatarRing.layer.borderWidth = 2.5
                self.singleAvatarRing.clipsToBounds = true
                self.headerHost.addSubview(self.singleAvatarRing)
                self.singleAvatarInnerGap.clipsToBounds = true
                self.singleAvatarRing.addSubview(self.singleAvatarInnerGap)
                self.singleAvatarInnerGap.addSubview(self.singleAvatarNode.view)
            }
        }

        self.titleLabel.font = UIFont.systemFont(ofSize: 25.0, weight: .bold)
        self.titleLabel.textAlignment = .center
        self.titleLabel.numberOfLines = 2
        self.headerHost.addSubview(self.titleLabel)

        self.subtitleLabel.font = UIFont.systemFont(ofSize: 15.0, weight: .medium)
        self.subtitleLabel.textAlignment = .center
        self.headerHost.addSubview(self.subtitleLabel)

        self.metaLabel.font = UIFont.systemFont(ofSize: 13.0, weight: .regular)
        self.metaLabel.textAlignment = .center
        self.headerHost.addSubview(self.metaLabel)

        self.actionsGlassContainer.isUserInteractionEnabled = false
        self.headerHost.addSubview(self.actionsGlassContainer)
        self.actionsGlassContainer.contentView.addSubview(self.shuffleGlassView)
        self.actionsGlassContainer.contentView.addSubview(self.downloadGlassView)

        let iconCfg = UIImage.SymbolConfiguration(pointSize: 17.0, weight: .semibold)
        self.shuffleButton.setImage(UIImage(systemName: "shuffle", withConfiguration: iconCfg), for: .normal)
        self.shuffleButton.addTarget(self, action: #selector(self.shuffleTapped), for: .touchUpInside)
        self.addSpringTouch(to: self.shuffleButton)
        self.headerHost.addSubview(self.shuffleButton)

        self.downloadButton.setImage(UIImage(systemName: "arrow.down", withConfiguration: iconCfg), for: .normal)
        self.downloadButton.addTarget(self, action: #selector(self.downloadAllTapped), for: .touchUpInside)
        self.addSpringTouch(to: self.downloadButton)
        self.headerHost.addSubview(self.downloadButton)

        self.downloadRingLayer.fillColor = UIColor.clear.cgColor
        self.downloadRingLayer.lineWidth = 2.5
        self.downloadRingLayer.lineCap = .round
        self.downloadRingLayer.strokeEnd = 0.0
        self.downloadButton.layer.addSublayer(self.downloadRingLayer)

        self.playButton.layer.cornerCurve = .continuous
        self.playButton.clipsToBounds = true
        self.playButton.addTarget(self, action: #selector(self.playButtonTouchDown), for: [.touchDown, .touchDragEnter])
        self.playButton.addTarget(self, action: #selector(self.playButtonTouchUp), for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
        self.playButton.addTarget(self, action: #selector(self.playAllTapped), for: .touchUpInside)
        self.headerHost.addSubview(self.playButton)
        self.updatePlayButtonAppearance(animated: false)
    }

    private func setupTopBarViews(in container: UIView) {
        self.topBlurHost.alpha = 0.0
        self.topBlurHost.isUserInteractionEnabled = false
        container.addSubview(self.topBlurHost)

        self.topBlurEffectView.isUserInteractionEnabled = false
        self.topBlurHost.addSubview(self.topBlurEffectView)

        self.topBlurTintLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        self.topBlurTintLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        self.topBlurHost.layer.addSublayer(self.topBlurTintLayer)

        self.topBlurMaskLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        self.topBlurMaskLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        self.topBlurMaskLayer.colors = [
            UIColor.black.cgColor,
            UIColor.black.cgColor,
            UIColor.black.withAlphaComponent(0.72).cgColor,
            UIColor.black.withAlphaComponent(0.0).cgColor
        ]
        self.topBlurMaskLayer.locations = [0.0, 0.52, 0.78, 1.0]
        self.topBlurHost.layer.mask = self.topBlurMaskLayer

        self.stickyTitleLabel.font = UIFont.systemFont(ofSize: 17.5, weight: .semibold)
        self.stickyTitleLabel.textAlignment = .center
        self.stickyTitleLabel.lineBreakMode = .byTruncatingTail
        self.stickyTitleLabel.alpha = 0.0
        container.addSubview(self.stickyTitleLabel)

        // ALL top buttons use GhostGram's GlassBackgroundView (fully obeying mod Liquid Glass settings!)
        self.topGlassContainer.isUserInteractionEnabled = false
        container.addSubview(self.topGlassContainer)
        self.topGlassContainer.contentView.addSubview(self.backGlassView)
        if self.canAddTracks {
            self.topGlassContainer.contentView.addSubview(self.addGlassView)
        }
        self.topGlassContainer.contentView.addSubview(self.moreGlassView)

        let navCfg = UIImage.SymbolConfiguration(pointSize: 17.0, weight: .semibold)
        self.backButton.setImage(UIImage(systemName: "xmark", withConfiguration: navCfg), for: .normal)
        self.backButton.addTarget(self, action: #selector(self.backTapped), for: .touchUpInside)
        self.addSpringTouch(to: self.backButton)
        container.addSubview(self.backButton)

        if self.canAddTracks {
            self.addButton.setImage(UIImage(systemName: "plus", withConfiguration: navCfg), for: .normal)
            self.addButton.addTarget(self, action: #selector(self.addTrackTapped), for: .touchUpInside)
            self.addSpringTouch(to: self.addButton)
            container.addSubview(self.addButton)
        }

        self.moreButton.setImage(UIImage(systemName: "ellipsis", withConfiguration: navCfg), for: .normal)
        self.moreButton.showsMenuAsPrimaryAction = true
        self.addSpringTouch(to: self.moreButton)
        container.addSubview(self.moreButton)
    }

    // MARK: - 120 FPS ProMotion Open/Close Morph Engine (Exact GGSpring1D Choreography)

    private func resolvedTargetSheet() -> (rect: CGRect, radius: CGFloat) {
        let full = self.displayNode.bounds
        let layout = self.lastLayout
        let topSafe = max(layout?.statusBarHeight ?? 0.0, layout?.safeInsets.top ?? 0.0)
        let sideInset: CGFloat = 6.0
        let top = max(topSafe + 4.0, 20.0)
        let bottomInset: CGFloat = 6.0
        let rect = CGRect(
            x: sideInset,
            y: top,
            width: max(120.0, full.width - sideInset * 2.0),
            height: max(220.0, full.height - top - bottomInset)
        )
        let screenCorner = layout?.deviceMetrics.screenCornerRadius ?? 38.0
        let radius = max(34.0, screenCorner - 4.0)
        return (rect, radius)
    }

    private func setupMorphHierarchy(opening: Bool, startRect: CGRect, startRadius: CGFloat) {
        let isDark = self.presentationData.theme.overallDarkAppearance
        let sheetBg = isDark ? UIColor.black : UIColor(rgb: 0xF7F7FA)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        UIView.performWithoutAnimation {
            if self.morphSheetView == nil {
                let sheet = UIView(frame: startRect)
                sheet.layer.cornerCurve = .continuous
                sheet.layer.cornerRadius = startRadius
                sheet.clipsToBounds = false
                sheet.isUserInteractionEnabled = false
                self.displayNode.view.insertSubview(sheet, belowSubview: self.sheetShadowHost)
                self.morphSheetView = sheet

                let glassContainer = GlassBackgroundContainerView()
                glassContainer.frame = CGRect(origin: .zero, size: startRect.size)
                glassContainer.isUserInteractionEnabled = false
                sheet.addSubview(glassContainer)
                self.morphGlassContainer = glassContainer

                let glassView = GlassBackgroundView()
                glassView.frame = CGRect(origin: .zero, size: startRect.size)
                glassView.isUserInteractionEnabled = false
                glassContainer.contentView.addSubview(glassView)
                self.morphGlassView = glassView

                let fill = UIView(frame: CGRect(origin: .zero, size: startRect.size))
                fill.backgroundColor = sheetBg
                fill.layer.cornerCurve = .continuous
                fill.layer.cornerRadius = startRadius
                fill.clipsToBounds = true
                fill.alpha = opening ? 0.0 : 1.0
                sheet.addSubview(fill)
                self.morphFieldFill = fill

                let rim = CALayer()
                rim.frame = CGRect(origin: .zero, size: startRect.size)
                rim.cornerCurve = .continuous
                rim.cornerRadius = startRadius
                rim.borderWidth = 1.0 / UIScreen.main.scale
                rim.borderColor = UIColor.white.cgColor
                rim.opacity = 0.0
                sheet.layer.addSublayer(rim)
                self.morphRimLayer = rim
            }

            let barSnapshot = self.dockSource?.captureMiniBarSnapshot()
            if self.barRiderWrap == nil, let barSnapshot {
                let wrap = UIView(frame: startRect)
                wrap.clipsToBounds = true
                wrap.layer.cornerCurve = .continuous
                wrap.layer.cornerRadius = startRadius
                wrap.isUserInteractionEnabled = false
                self.displayNode.view.addSubview(wrap)
                self.barRiderWrap = wrap

                let rider = UIImageView(image: barSnapshot)
                rider.contentMode = .scaleToFill
                rider.frame = CGRect(origin: .zero, size: startRect.size)
                rider.alpha = opening ? 1.0 : 0.0
                wrap.addSubview(rider)
                self.barRiderView = rider
            } else if let barSnapshot {
                self.barRiderView?.image = barSnapshot
            }
        }
        CATransaction.commit()
    }

    private func teardownMorphHierarchy(restoreVisible: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        UIView.performWithoutAnimation {
            self.morphSheetView?.removeFromSuperview()
            self.barRiderWrap?.removeFromSuperview()
            self.morphSheetView = nil
            self.morphGlassContainer = nil
            self.morphGlassView = nil
            self.morphFieldFill = nil
            self.morphRimLayer = nil
            self.barRiderWrap = nil
            self.barRiderView = nil
            self.morphStartSheet = nil
            self.morphStartRadius = nil

            let target = self.resolvedTargetSheet()
            let isDark = self.presentationData.theme.overallDarkAppearance
            let sheetBg = isDark ? UIColor.black : UIColor(rgb: 0xF7F7FA)
            if restoreVisible {
                self.sheetShadowHost.isHidden = false
                self.sheetShadowHost.alpha = 1.0
                self.sheetShadowHost.frame = target.rect
                self.sheetClipView.frame = CGRect(origin: .zero, size: target.rect.size)
                self.sheetClipView.layer.cornerRadius = target.radius
                self.sheetClipView.backgroundColor = sheetBg
                self.sheetClipView.alpha = 1.0
                self.contentAnchorView.frame = CGRect(origin: .zero, size: target.rect.size)
                self.contentAnchorView.alpha = 1.0
                self.bottomPlayerCard.layer.transform = CATransform3DIdentity
                self.bottomPlayerCard.alpha = self.bottomPlayerCard.hasActiveTrack ? 1.0 : 0.0
                if let layout = self.lastLayout {
                    let bottomSafe = max(12.0, min(28.0, max(layout.intrinsicInsets.bottom, layout.safeInsets.bottom)))
                    self.bottomPlayerCard.updateContainerBounds(sheetWidth: target.rect.width, sheetHeight: target.rect.height, bottomInset: bottomSafe)
                }
                self.dimView.alpha = 1.0
            } else {
                self.sheetShadowHost.isHidden = true
                self.sheetShadowHost.alpha = 0.0
                self.dimView.alpha = 0.0
            }
        }
        CATransaction.commit()
    }

    private func animateIn() {
        self.startSpringTransition(opening: true, completion: nil)
    }

    private func animateOut(completion: @escaping () -> Void) {
        self.startSpringTransition(opening: false, completion: completion)
    }

    private func startSpringTransition(opening: Bool, completion: (() -> Void)?) {
        self.springLink?.invalidate()
        self.springLink = nil
        self.springCompletion = completion
        self.isTransitioning = true

        let dragY = opening ? 0.0 : self.pendingDismissDragY
        let releaseVelY = opening ? 0.0 : self.pendingDismissVelocityY
        self.pendingDismissDragY = 0.0
        self.pendingDismissVelocityY = 0.0

        let full = self.displayNode.bounds
        let target = self.resolvedTargetSheet()

        if let source = self.dockSource, full.width > 0.0 {
            let liveFrame = source.transitionFrame(in: self.displayNode.view)
            if liveFrame.width > 20.0 && liveFrame.height > 20.0 {
                self.dockOrigin = liveFrame
            }
        }

        let hasDockMorph = self.dockSource != nil && self.dockOrigin.width > 20.0 && self.dockOrigin.height > 20.0
        if hasDockMorph {
            let startOrigin = self.dockOrigin
            let startRadius = startOrigin.height * 0.5

            if !opening && dragY > 1.0 {
                let dragged = CGRect(
                    x: target.rect.minX,
                    y: min(startOrigin.minY, target.rect.minY + dragY),
                    width: target.rect.width,
                    height: max(startOrigin.height, target.rect.height - dragY)
                )
                self.morphStartSheet = dragged
                self.morphStartRadius = target.radius
            } else if opening {
                self.morphStartSheet = nil
                self.morphStartRadius = nil
            }

            let initialRect = opening ? startOrigin : (self.morphStartSheet ?? target.rect)
            let initialRadius = opening ? startRadius : (self.morphStartRadius ?? target.radius)
            self.setupMorphHierarchy(opening: opening, startRect: initialRect, startRadius: initialRadius)
            self.sheetShadowHost.isHidden = false
            self.sheetShadowHost.alpha = 1.0
        } else {
            // Native Telegram spring sheet rise/fall (opened from Profile or Chat)
            self.sheetShadowHost.isHidden = false
            self.sheetShadowHost.alpha = 1.0
            self.sheetClipView.alpha = 1.0
            self.sheetClipView.layer.cornerRadius = target.radius
            if !opening && dragY > 1.0 {
                self.morphStartSheet = target.rect.offsetBy(dx: 0.0, dy: dragY)
            } else if opening {
                self.morphStartSheet = nil
            }
        }

        let initialPos = self.springState?.position ?? (opening ? 0.0 : 1.0)
        let targetPos: Double = opening ? 1.0 : 0.0
        let usedRelease = !opening && (dragY > 1.0 || releaseVelY > 150.0)
        let response = opening ? GGSpring1D.openResponse : (usedRelease ? GGSpring1D.releaseCloseResponse : GGSpring1D.closeResponse)
        let damping = opening ? GGSpring1D.openDamping : (usedRelease ? GGSpring1D.releaseCloseDamping : GGSpring1D.closeDamping)

        let initialVel: Double
        if let prevVel = self.springState?.velocity {
            initialVel = prevVel
        } else if usedRelease {
            let travel = max(180.0, hasDockMorph ? abs(self.dockOrigin.minY - target.rect.minY) : max(240.0, full.height - target.rect.minY))
            initialVel = -min(4.8, max(0.35, Double(releaseVelY / travel)))
        } else {
            initialVel = 0.0
        }

        self.springState = GGSpring1D(position: initialPos, velocity: initialVel, target: targetPos, response: response, damping: damping)
        self.applySpringProgress(CGFloat(initialPos), opening: opening, hasDockMorph: hasDockMorph)

        var elapsed: Double = 0.0
        self.springLink = SharedDisplayLinkDriver.shared.add(framesPerSecond: .max, { [weak self] rawDt in
            guard let self, var spring = self.springState else {
                return
            }
            let dt = Double(rawDt)
            elapsed += min(dt, 0.05)
            spring.step(dt: dt)
            self.springState = spring
            self.applySpringProgress(CGFloat(spring.position), opening: opening, hasDockMorph: hasDockMorph)

            if spring.isSettled || elapsed >= 1.35 {
                self.springLink?.invalidate()
                self.springLink = nil
                self.springState = nil
                self.isTransitioning = false
                if opening {
                    self.applySpringProgress(1.0, opening: true, hasDockMorph: hasDockMorph)
                    self.teardownMorphHierarchy(restoreVisible: true)
                } else {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    self.applySpringProgress(0.0, opening: false, hasDockMorph: hasDockMorph)
                    self.dockSource?.setPlaylistProgress(0.0)
                    self.teardownMorphHierarchy(restoreVisible: false)
                    CATransaction.commit()
                }
                let done = self.springCompletion
                self.springCompletion = nil
                done?()
            }
        })
    }

    private func applySpringProgress(_ rawP: CGFloat, opening: Bool, hasDockMorph: Bool) {
        let full = self.displayNode.bounds
        guard full.width > 0.0, full.height > 0.0 else {
            return
        }
        let p = max(0.0, min(1.0, rawP))
        let target = self.resolvedTargetSheet()

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        if hasDockMorph {
            let travelY = opening ? max(-0.006, min(1.024, rawP)) : max(-0.004, min(1.015, rawP))
            let topSheet = self.morphStartSheet ?? target.rect
            let topRadius = self.morphStartRadius ?? target.radius
            let start = self.dockOrigin
            let startRadius = start.height * 0.5

            let sheet = CGRect(
                x: start.minX + (topSheet.minX - start.minX) * p,
                y: start.minY + (topSheet.minY - start.minY) * travelY,
                width: max(24.0, start.width + (topSheet.width - start.width) * p),
                height: max(24.0, start.height + (topSheet.height - start.height) * p)
            )
            let radius = max(0.0, startRadius + (topRadius - startRadius) * p)

            let isDark = self.presentationData.theme.overallDarkAppearance
            let fieldAlpha = GGSpring1D.smoothstep(0.16, 0.72, p)
            let rimAlpha = Float(0.10 * GGSpring1D.smoothstep(0.05, 0.24, p) * (1.0 - GGSpring1D.smoothstep(0.32, 0.80, p)))
            let miniAlpha = 1.0 - GGSpring1D.smoothstep(0.08, 0.46, p)
            let contentAlpha = GGSpring1D.smoothstep(0.24, 0.78, p)
            let bottomControlsAlpha = GGSpring1D.smoothstep(0.36, 0.86, p)

            self.dimView.alpha = p

            if let sheetView = self.morphSheetView {
                sheetView.frame = sheet
                sheetView.alpha = 1.0
                let innerBounds = CGRect(origin: .zero, size: sheet.size)
                if let gc = self.morphGlassContainer, let gv = self.morphGlassView {
                    gc.frame = innerBounds
                    gc.update(size: sheet.size, isDark: isDark, transition: .immediate)
                    gv.frame = innerBounds
                    gv.update(size: sheet.size, cornerRadius: radius, isDark: isDark, tintColor: .init(kind: .panel), isInteractive: false, transition: .immediate)
                }
                if let fill = self.morphFieldFill {
                    fill.frame = innerBounds
                    fill.layer.cornerRadius = radius
                    fill.alpha = fieldAlpha
                }
                if let rim = self.morphRimLayer {
                    rim.frame = innerBounds
                    rim.cornerRadius = radius
                    rim.opacity = rimAlpha
                }
            }

            // Keep sheetClipView transparent during morph so morphFieldFill blooms seamlessly with zero double-darkening!
            self.sheetShadowHost.frame = sheet
            self.sheetClipView.frame = CGRect(origin: .zero, size: sheet.size)
            self.sheetClipView.layer.cornerRadius = radius
            self.sheetClipView.backgroundColor = .clear
            self.sheetClipView.alpha = 1.0

            // Keep playlist content horizontally centered inside the morphing pill so nothing clips lopsided
            self.contentAnchorView.frame = CGRect(
                x: (sheet.width - target.rect.width) * 0.5,
                y: 0.0,
                width: target.rect.width,
                height: target.rect.height
            )
            self.contentAnchorView.alpha = contentAlpha

            // Bottom floating mini-controls ride gracefully with the bottom edge of the morphing card
            let bottomLift = 16.0 * (1.0 - GGSpring1D.smoothstep(0.38, 1.0, p))
            let bottomSafe = max(12.0, min(28.0, max(self.lastLayout?.intrinsicInsets.bottom ?? 12.0, self.lastLayout?.safeInsets.bottom ?? 12.0)))
            self.bottomPlayerCard.updateContainerBounds(sheetWidth: sheet.width, sheetHeight: sheet.height, bottomInset: bottomSafe)
            self.bottomPlayerCard.layer.transform = CATransform3DMakeTranslation(0.0, bottomLift, 0.0)
            self.bottomPlayerCard.alpha = self.bottomPlayerCard.hasActiveTrack ? bottomControlsAlpha : 0.0

            if let wrap = self.barRiderWrap, let rider = self.barRiderView {
                wrap.frame = sheet
                wrap.layer.cornerRadius = radius
                wrap.alpha = 1.0
                let riderLift = 2.0 * GGSpring1D.smoothstep(0.0, 0.35, p)
                rider.frame = CGRect(
                    x: (sheet.width - start.width) * 0.5,
                    y: -riderLift,
                    width: start.width,
                    height: start.height
                )
                rider.alpha = miniAlpha
            }

            self.dockSource?.setPlaylistProgress(p)
        } else {
            // Native Telegram-style 120 Hz spring sheet slide up/down
            let isDark = self.presentationData.theme.overallDarkAppearance
            let sheetBg = isDark ? UIColor.black : UIColor(rgb: 0xF7F7FA)
            let startY = full.height + 24.0
            let topY = self.morphStartSheet?.minY ?? target.rect.minY
            let curY = startY + (topY - startY) * rawP
            self.dimView.alpha = p
            self.sheetShadowHost.frame = CGRect(x: target.rect.minX, y: curY, width: target.rect.width, height: target.rect.height)
            self.sheetClipView.frame = CGRect(origin: .zero, size: target.rect.size)
            self.sheetClipView.layer.cornerRadius = target.radius
            self.sheetClipView.backgroundColor = sheetBg
            self.sheetClipView.alpha = 1.0
            self.contentAnchorView.frame = CGRect(origin: .zero, size: target.rect.size)
            self.contentAnchorView.alpha = 1.0
            self.bottomPlayerCard.layer.transform = CATransform3DIdentity
            self.bottomPlayerCard.alpha = self.bottomPlayerCard.hasActiveTrack ? 1.0 : 0.0
        }

        CATransaction.commit()
    }

    // MARK: - Interactive Pull-Down-To-Dismiss

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === self.dismissPanGesture && otherGestureRecognizer === self.tableView.panGestureRecognizer {
            return true
        }
        return false
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === self.dismissPanGesture, let pan = gestureRecognizer as? UIPanGestureRecognizer else {
            return true
        }
        guard !self.isTransitioning && !self.isDismissing else {
            return false
        }
        let loc = pan.location(in: self.sheetClipView)
        if !self.bottomPlayerCard.isHidden && self.bottomPlayerCard.frame.contains(loc) {
            return false
        }
        let vel = pan.velocity(in: self.sheetClipView)
        guard vel.y > 0.0 && vel.y > abs(vel.x) * 1.15 else {
            return false
        }
        // Allow pulling down from top header/grabber OR when list is scrolled to top
        return loc.y < 88.0 || self.tableView.contentOffset.y <= 1.0
    }

    @objc private func handleDismissPan(_ recognizer: UIPanGestureRecognizer) {
        let target = self.resolvedTargetSheet()
        let ty = max(0.0, recognizer.translation(in: self.displayNode.view).y)
        let vy = recognizer.velocity(in: self.displayNode.view).y

        switch recognizer.state {
        case .began:
            self.isInteractiveDraggingDismiss = true
            self.view.endEditing(true)
        case .changed:
            if self.tableView.contentOffset.y != 0.0 {
                self.tableView.contentOffset.y = 0.0
            }
            let dampedY = ty
            let scale = max(0.955, 1.0 - dampedY / 3800.0)
            let w = target.rect.width * scale
            let x = target.rect.midX - w * 0.5
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.sheetShadowHost.frame = CGRect(x: x, y: target.rect.minY + dampedY, width: w, height: target.rect.height)
            self.sheetClipView.frame = CGRect(origin: .zero, size: CGSize(width: w, height: target.rect.height))
            self.contentAnchorView.frame = CGRect(x: (w - target.rect.width) * 0.5, y: 0.0, width: target.rect.width, height: target.rect.height)
            self.dimView.alpha = max(0.0, 1.0 - dampedY / 360.0)
            CATransaction.commit()
        case .ended, .cancelled:
            self.isInteractiveDraggingDismiss = false
            if ty > 105.0 || vy > 520.0 {
                self.pendingDismissDragY = ty
                self.pendingDismissVelocityY = max(0.0, vy)
                self.dismiss()
            } else {
                // Smooth 120 Hz spring snap-back to resting sheet
                let fromY = self.sheetShadowHost.frame.minY
                let fromX = self.sheetShadowHost.frame.minX
                let fromW = self.sheetShadowHost.frame.width
                let fromDim = self.dimView.alpha
                var snap = GGSpring1D(position: 0.0, velocity: 0.0, target: 1.0, response: 0.36, damping: 0.86)
                self.springLink?.invalidate()
                self.springLink = SharedDisplayLinkDriver.shared.add(framesPerSecond: .max, { [weak self] rawDt in
                    guard let self else { return }
                    snap.step(dt: Double(rawDt))
                    let t = CGFloat(snap.position)
                    let curW = fromW + (target.rect.width - fromW) * t
                    let curX = fromX + (target.rect.minX - fromX) * t
                    let curY = fromY + (target.rect.minY - fromY) * t
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    self.sheetShadowHost.frame = CGRect(x: curX, y: curY, width: curW, height: target.rect.height)
                    self.sheetClipView.frame = CGRect(origin: .zero, size: CGSize(width: curW, height: target.rect.height))
                    self.contentAnchorView.frame = CGRect(x: (curW - target.rect.width) * 0.5, y: 0.0, width: target.rect.width, height: target.rect.height)
                    self.dimView.alpha = fromDim + (1.0 - fromDim) * max(0.0, min(1.0, t))
                    CATransaction.commit()
                    if snap.isSettled {
                        self.springLink?.invalidate()
                        self.springLink = nil
                        self.sheetShadowHost.frame = target.rect
                        self.sheetClipView.frame = CGRect(origin: .zero, size: target.rect.size)
                        self.contentAnchorView.frame = CGRect(origin: .zero, size: target.rect.size)
                        self.dimView.alpha = 1.0
                    }
                })
            }
        default:
            break
        }
    }

    // MARK: - Signals & Smooth Pagination

    private func bindSignals() {
        self.presentationDataDisposable = (self.context.sharedContext.presentationData
        |> deliverOnMainQueue).start(next: { [weak self] data in
            guard let self else {
                return
            }
            let langChanged = data.strings.baseLanguageCode != self.presentationData.strings.baseLanguageCode
            self.presentationData = data
            self.applyTheme()
            if langChanged {
                self.updatePeerHeader()
                self.updateHeaderMetaCount()
                self.rebuildMenus()
                self.updatePlayButtonAppearance(animated: false)
            }
        })

        self.accentColorDisposable = (GGPlaylistSettings.accentColor.signal
        |> deliverOnMainQueue).start(next: { [weak self] _ in
            self?.applyTheme()
        })

        self.peerDisposable = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: self.peerId))
        |> deliverOnMainQueue).start(next: { [weak self] peer in
            guard let self else {
                return
            }
            self.peer = peer
            self.updatePeerHeader()
        })

        if self.isPrivateUserChatPlaylist {
            self.ownPeerDisposable = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: self.context.account.peerId))
            |> deliverOnMainQueue).start(next: { [weak self] me in
                guard let self else {
                    return
                }
                self.ownPeer = me
                self.updatePeerHeader()
            })
        }

        if let savedMusicContext = self.savedMusicContext {
            self.savedMusicDisposable = (savedMusicContext.state
            |> deliverOnMainQueue).start(next: { [weak self] state in
                guard let self else {
                    return
                }
                let prevCount = self.allEntries.count
                let newEntries = state.files.map { TrackEntry(file: $0, message: nil) }
                self.totalCount = state.count
                if case let .ready(more) = state.dataState {
                    self.canLoadMoreSaved = more
                } else {
                    self.canLoadMoreSaved = false
                }
                if prevCount > 0 && newEntries.count > prevCount && self.sortMode == .original && self.searchQuery.isEmpty {
                    let appended = Array(newEntries[prevCount..<newEntries.count])
                    self.allEntries = newEntries
                    let startRow = self.displayedEntries.count
                    self.displayedEntries.append(contentsOf: appended)
                    let indexPaths = (startRow..<self.displayedEntries.count).map { IndexPath(row: $0, section: 0) }
                    UIView.performWithoutAnimation {
                        self.tableView.insertRows(at: indexPaths, with: .none)
                    }
                    self.updateHeaderMetaCount()
                    self.updateDownloadAllIcon()
                } else if newEntries.count != prevCount || prevCount == 0 {
                    self.allEntries = newEntries
                    self.rebuildDisplayedFiles()
                }
            })
        } else {
            self.loadNextChatMusicPage()
        }

        self.mediaStateDisposable = (self.context.sharedContext.mediaManager.globalMediaPlayerState
        |> deliverOnMainQueue).start(next: { [weak self] value in
            guard let self else {
                return
            }
            if let (_, stateOrLoading, type) = value, case .music = type, case let .state(state) = stateOrLoading {
                self.handleMediaStateUpdate(state)
            } else {
                self.currentPlayingFileId = nil
                self.currentPlayingMessageId = nil
                self.isCurrentlyPlaying = false
                self.isThisPlaylistActive = false
                self.updatePlayButtonAppearance(animated: true)
                self.updateVisibleCellsPlaybackState(animated: true)
            }
        })

        self.offlineObserver = NotificationCenter.default.addObserver(
            forName: GGOfflineMusicStore.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.updateDownloadAllIcon()
            self?.updateVisibleCellsOfflineBadges()
        }
    }

    private func loadNextChatMusicPage() {
        guard !self.isLoadingChatPage && !self.chatSearchCompleted else {
            return
        }
        self.isLoadingChatPage = true
        let searchSignal = self.context.engine.messages.searchMessages(
            location: .peer(peerId: self.peerId, fromId: nil, tags: .music, reactions: nil, threadId: nil, minDate: nil, maxDate: nil),
            query: "",
            state: self.chatSearchState,
            limit: 80
        )
        self.chatMusicDisposable?.dispose()
        self.chatMusicDisposable = (searchSignal
        |> deliverOnMainQueue).start(next: { [weak self] result, nextState in
            guard let self else {
                return
            }
            self.isLoadingChatPage = false
            self.chatSearchState = nextState
            self.chatSearchCompleted = result.completed || result.messages.isEmpty

            var newlyAdded: [TrackEntry] = []
            for msg in result.messages {
                if self.seenChatMessageIds.insert(msg.id).inserted {
                    if let file = msg.media.compactMap({ $0 as? TelegramMediaFile }).first(where: { $0.isMusic }) ?? msg.media.compactMap({ $0 as? TelegramMediaFile }).first {
                        newlyAdded.append(TrackEntry(file: file, message: msg))
                    }
                }
            }
            self.totalCount = max(Int32(self.allEntries.count + newlyAdded.count), result.totalCount)
            if !newlyAdded.isEmpty {
                let wasEmpty = self.allEntries.isEmpty
                self.allEntries.append(contentsOf: newlyAdded)
                if !wasEmpty && self.sortMode == .original && self.searchQuery.isEmpty {
                    let startRow = self.displayedEntries.count
                    self.displayedEntries.append(contentsOf: newlyAdded)
                    let indexPaths = (startRow..<self.displayedEntries.count).map { IndexPath(row: $0, section: 0) }
                    UIView.performWithoutAnimation {
                        self.tableView.insertRows(at: indexPaths, with: .none)
                    }
                    self.updateHeaderMetaCount()
                    self.updateDownloadAllIcon()
                } else {
                    self.rebuildDisplayedFiles()
                }
            } else if self.displayedEntries.isEmpty {
                self.rebuildDisplayedFiles()
            }
        })
    }

    private func handleMediaStateUpdate(_ state: SharedMediaPlayerItemPlaybackState) {
        let playing: Bool
        switch state.status.status {
        case .playing:
            playing = true
        case let .buffering(_, whilePlaying, _, _):
            playing = whilePlaying
        case .paused:
            playing = false
        }

        var activeId: Int64?
        var activeMsgId: EngineMessage.Id?
        var belongsToThisPlaylist = false
        if let itemId = state.item.id as? PeerMessagesMediaPlaylistItemId {
            activeMsgId = itemId.messageId
            if let match = self.allEntries.first(where: { $0.message?.id == itemId.messageId || Int32(clamping: $0.file.fileId.id % Int64(Int32.max)) == itemId.messageId.id }) {
                activeId = match.file.fileId.id
                belongsToThisPlaylist = true
            }
        }

        let stateChanged = (activeId != self.currentPlayingFileId)
            || (activeMsgId != self.currentPlayingMessageId)
            || (playing != self.isCurrentlyPlaying)
            || (belongsToThisPlaylist != self.isThisPlaylistActive)

        guard stateChanged else {
            return
        }

        self.currentPlayingFileId = activeId
        self.currentPlayingMessageId = activeMsgId
        self.isCurrentlyPlaying = playing
        self.isThisPlaylistActive = belongsToThisPlaylist

        self.updatePlayButtonAppearance(animated: true)
        self.updateVisibleCellsPlaybackState(animated: true)
    }

    private func updateVisibleCellsPlaybackState(animated: Bool) {
        let accent = self.accentColor
        let primary = self.presentationData.theme.overallDarkAppearance ? UIColor.white : UIColor(rgb: 0x111318)
        for cell in self.tableView.visibleCells {
            guard let rowCell = cell as? GGAppleMusicTrackRowCell,
                  let indexPath = self.tableView.indexPath(for: cell),
                  indexPath.row < self.displayedEntries.count else {
                continue
            }
            let entry = self.displayedEntries[indexPath.row]
            let isActive = self.isEntryActive(entry)
            rowCell.updatePlaybackState(
                isActive: isActive,
                isPlaying: isActive && self.isCurrentlyPlaying,
                accentColor: accent,
                primaryColor: primary,
                animated: animated
            )
        }
    }

    private func updateVisibleCellsOfflineBadges() {
        let accent = self.accentColor
        for cell in self.tableView.visibleCells {
            guard let rowCell = cell as? GGAppleMusicTrackRowCell,
                  let indexPath = self.tableView.indexPath(for: cell),
                  indexPath.row < self.displayedEntries.count else {
                continue
            }
            let entry = self.displayedEntries[indexPath.row]
            let isOffline = GGOfflineMusicStore.shared.isDownloaded(fileId: entry.file.fileId.id)
            rowCell.updateOfflineState(isOffline: isOffline, accentColor: accent, menu: self.buildTrackMenu(for: entry, isOffline: isOffline))
        }
    }

    private func isEntryActive(_ entry: TrackEntry) -> Bool {
        if let msg = entry.message, self.currentPlayingMessageId == msg.id {
            return true
        }
        return self.currentPlayingFileId == entry.file.fileId.id
    }

    private func updatePeerHeader() {
        let theme = self.presentationData.theme
        let name = self.peer?.displayTitle(strings: self.presentationData.strings, displayOrder: self.presentationData.nameDisplayOrder)
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if self.isOwnPlaylist {
            let title = self.isCyrillic ? "Мой плейлист" : "Your Playlist"
            self.titleLabel.text = title
            self.stickyTitleLabel.text = title
            self.subtitleLabel.text = ""
            if let peer = self.peer {
                self.singleAvatarNode.setPeer(context: self.context, theme: theme, peer: peer, displayDimensions: CGSize(width: 71.0, height: 71.0))
            }
        } else if self.isPrivateUserChatPlaylist {
            let title = self.isCyrillic ? "Плейлист чата" : "Chat Playlist"
            self.titleLabel.text = title
            self.stickyTitleLabel.text = title
            self.subtitleLabel.text = name
            if let me = self.ownPeer {
                self.dualLeftAvatarNode.setPeer(context: self.context, theme: theme, peer: me, displayDimensions: CGSize(width: 65.0, height: 65.0))
            }
            if let peer = self.peer {
                self.dualRightAvatarNode.setPeer(context: self.context, theme: theme, peer: peer, displayDimensions: CGSize(width: 65.0, height: 65.0))
            }
        } else if self.isChatPlaylist {
            let title = name.isEmpty ? (self.isCyrillic ? "Плейлист чата" : "Chat Playlist") : name
            self.titleLabel.text = title
            self.stickyTitleLabel.text = title
            self.subtitleLabel.text = self.isCyrillic ? "Плейлист чата" : "Chat Playlist"
            if let peer = self.peer {
                self.singleAvatarNode.setPeer(context: self.context, theme: theme, peer: peer, displayDimensions: CGSize(width: 71.0, height: 71.0))
            }
        } else {
            let title = name.isEmpty
                ? (self.isCyrillic ? "Плейлист" : "Playlist")
                : (self.isCyrillic ? "Плейлист \(name)" : "\(name)'s Playlist")
            self.titleLabel.text = title
            self.stickyTitleLabel.text = title
            if let username = self.peer?.addressName, !username.isEmpty {
                self.subtitleLabel.text = "@\(username)"
            } else {
                self.subtitleLabel.text = name
            }
            self.loadHeroAvatarImage()
        }
        self.rebuildMenus()
        if let layout = self.lastLayout {
            self.updateLayout(layout)
        }
    }

    private func loadHeroAvatarImage() {
        guard let peer = self.peer else {
            return
        }
        let bestRep = peer.largeProfileImage ?? peer.profileImageRepresentations.last ?? peer.profileImageRepresentations.first
        guard let bestRep, let peerRef = PeerReference(peer._asPeer()) else {
            return
        }
        let mediaBox = self.context.account.postbox.mediaBox
        let fetch = fetchedMediaResource(
            mediaBox: mediaBox,
            userLocation: .other,
            userContentType: .avatar,
            reference: .avatar(peer: peerRef, resource: bestRep.resource)
        )
        let dataSignal = mediaBox.resourceData(bestRep.resource)
        |> map { data -> UIImage? in
            guard data.complete, let raw = try? Data(contentsOf: URL(fileURLWithPath: data.path)) else {
                return nil
            }
            return UIImage(data: raw)
        }
        let combined = Signal<UIImage?, NoError> { subscriber in
            let fetchDisp = fetch.start()
            let dataDisp = (dataSignal |> deliverOnMainQueue).start(next: { img in
                subscriber.putNext(img)
            })
            return ActionDisposable {
                fetchDisp.dispose()
                dataDisp.dispose()
            }
        }
        self.heroImageDisposable?.dispose()
        self.heroImageDisposable = combined.start(next: { [weak self] image in
            guard let self, let image else {
                return
            }
            UIView.transition(with: self.heroImageView, duration: 0.25, options: [.transitionCrossDissolve], animations: {
                self.heroImageView.image = image
            })
        })
    }

    private func rebuildDisplayedFiles() {
        var list = self.allEntries
        let query = self.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !query.isEmpty {
            list = list.filter { entry in
                let meta = GGOfflineMusicStore.extractMetadata(entry.file)
                return meta.title.lowercased().contains(query) || meta.artist.lowercased().contains(query)
            }
        }
        switch self.sortMode {
        case .original:
            break
        case .title:
            list.sort { GGOfflineMusicStore.extractMetadata($0.file).title.localizedCaseInsensitiveCompare(GGOfflineMusicStore.extractMetadata($1.file).title) == .orderedAscending }
        case .artist:
            list.sort { GGOfflineMusicStore.extractMetadata($0.file).artist.localizedCaseInsensitiveCompare(GGOfflineMusicStore.extractMetadata($1.file).artist) == .orderedAscending }
        case .downloadedFirst:
            list.sort {
                let d0 = GGOfflineMusicStore.shared.isDownloaded(fileId: $0.file.fileId.id)
                let d1 = GGOfflineMusicStore.shared.isDownloaded(fileId: $1.file.fileId.id)
                return d0 && !d1
            }
        }
        self.displayedEntries = list
        self.updateHeaderMetaCount()
        self.updateDownloadAllIcon()
        self.rebuildMenus()
        self.tableView.reloadData()
    }

    private func updateHeaderMetaCount() {
        let count = max(self.allEntries.count, Int(self.totalCount ?? 0))
        let totalSecs = self.allEntries.reduce(0) { $0 + GGOfflineMusicStore.extractMetadata($1.file).duration }
        let hours = totalSecs / 3600
        let mins = (totalSecs % 3600) / 60
        let durationText: String
        if hours > 0 {
            durationText = self.isCyrillic ? "\(hours) ч \(mins) мин" : "\(hours)h \(mins)m"
        } else {
            durationText = self.isCyrillic ? "\(max(1, mins)) мин" : "\(max(1, mins))m"
        }
        if count > 0 {
            self.metaLabel.text = self.isCyrillic ? "\(count) треков, \(durationText)" : "\(count) songs, \(durationText)"
        } else {
            self.metaLabel.text = self.isCyrillic ? "Нет треков" : "No songs"
        }
    }

    private func updatePlayButtonAppearance(animated: Bool) {
        let showingPause = self.isThisPlaylistActive && self.isCurrentlyPlaying
        let title = showingPause
            ? (self.isCyrillic ? "Пауза" : "Pause")
            : (self.isCyrillic ? "Слушать" : "Play")
        let symbol = showingPause ? "pause.fill" : "play.fill"

        var playCfg = UIButton.Configuration.filled()
        playCfg.baseBackgroundColor = self.accentColor
        playCfg.baseForegroundColor = self.accentForegroundColor
        playCfg.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15.0, weight: .semibold))
        playCfg.imagePadding = 8.0
        playCfg.cornerStyle = .capsule
        var playTitle = AttributedString(title)
        playTitle.font = UIFont.systemFont(ofSize: 16.0, weight: .semibold)
        playCfg.attributedTitle = playTitle

        if animated {
            UIView.transition(with: self.playButton, duration: 0.18, options: [.transitionCrossDissolve, .allowUserInteraction], animations: {
                self.playButton.configuration = playCfg
            })
        } else {
            self.playButton.configuration = playCfg
        }
    }

    private func updateDownloadAllIcon() {
        let iconCfg = UIImage.SymbolConfiguration(pointSize: 17.0, weight: .semibold)
        let accent = self.accentColor
        self.downloadRingLayer.strokeColor = accent.cgColor
        if self.isDownloadingAll {
            self.downloadButton.setImage(UIImage(systemName: "stop.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12.0, weight: .bold)), for: .normal)
            self.downloadButton.tintColor = accent
            self.downloadRingLayer.isHidden = false
            self.downloadRingLayer.strokeEnd = max(0.05, self.downloadProgress)
        } else {
            self.downloadRingLayer.isHidden = true
            let allDownloaded = !self.allEntries.isEmpty && self.allEntries.allSatisfy { GGOfflineMusicStore.shared.isDownloaded(fileId: $0.file.fileId.id) }
            if allDownloaded {
                self.downloadButton.setImage(UIImage(systemName: "checkmark", withConfiguration: iconCfg), for: .normal)
                self.downloadButton.tintColor = accent
            } else {
                self.downloadButton.setImage(UIImage(systemName: "arrow.down", withConfiguration: iconCfg), for: .normal)
                self.downloadButton.tintColor = self.presentationData.theme.list.itemPrimaryTextColor
            }
        }
    }

    private func rebuildMenus() {
        let downloadTitle = self.isDownloadingAll
            ? (self.isCyrillic ? "Остановить загрузку" : "Stop Downloading")
            : (self.isCyrillic ? "Скачать все треки" : "Download All Tracks")
        let downloadAction = UIAction(
            title: downloadTitle,
            image: UIImage(systemName: self.isDownloadingAll ? "stop.circle" : "arrow.down.circle")
        ) { [weak self] _ in
            self?.downloadAllTapped()
        }
        let shuffleAction = UIAction(
            title: self.isCyrillic ? "Перемешать" : "Shuffle",
            image: UIImage(systemName: "shuffle")
        ) { [weak self] _ in
            self?.shuffleTapped()
        }
        var moreChildren: [UIMenuElement] = [shuffleAction, downloadAction]
        if self.canAddTracks {
            let addAction = UIAction(
                title: self.isCyrillic ? "Добавить трек" : "Add Track",
                image: UIImage(systemName: "plus.circle")
            ) { [weak self] _ in
                self?.addTrackTapped()
            }
            moreChildren.insert(addAction, at: 0)
        }
        self.moreButton.menu = UIMenu(children: moreChildren)

        if self.showsSearchBar {
            let sortItems: [(SortMode, String, String)] = [
                (.original, self.isCyrillic ? "По порядку" : "Default Order", "list.bullet"),
                (.title, self.isCyrillic ? "По названию" : "Title", "textformat.abc"),
                (.artist, self.isCyrillic ? "По исполнителю" : "Artist", "music.mic"),
                (.downloadedFirst, self.isCyrillic ? "Сначала скачанные" : "Downloaded First", "arrow.down.circle")
            ]
            let actions = sortItems.map { mode, title, icon in
                UIAction(
                    title: title,
                    image: UIImage(systemName: icon),
                    state: self.sortMode == mode ? .on : .off
                ) { [weak self] _ in
                    self?.sortMode = mode
                    self?.rebuildDisplayedFiles()
                }
            }
            self.sortButton.menu = UIMenu(children: actions)
        }
    }

    private func applyTheme() {
        guard self.isNodeLoaded else {
            return
        }
        let theme = self.presentationData.theme
        let isDark = theme.overallDarkAppearance
        let bg = isDark ? UIColor.black : UIColor(rgb: 0xF7F7FA)
        let primary = isDark ? UIColor.white : UIColor(rgb: 0x111318)
        let secondary = isDark ? UIColor(white: 1.0, alpha: 0.62) : UIColor(white: 0.0, alpha: 0.54)
        let accent = self.accentColor

        self.dimView.backgroundColor = UIColor(white: 0.0, alpha: isDark ? 0.52 : 0.34)
        if !self.isTransitioning {
            self.sheetClipView.backgroundColor = bg
        }
        self.tableView.backgroundColor = .clear
        self.tableView.separatorColor = isDark ? UIColor(white: 1.0, alpha: 0.09) : UIColor(white: 0.0, alpha: 0.07)
        self.grabberView.backgroundColor = primary.withAlphaComponent(0.28)

        self.heroBottomFade.colors = [
            bg.withAlphaComponent(0.0).cgColor,
            bg.withAlphaComponent(0.55).cgColor,
            bg.withAlphaComponent(0.95).cgColor,
            bg.cgColor
        ]

        self.singleAvatarRing.layer.borderColor = accent.cgColor
        self.singleAvatarRing.backgroundColor = bg
        self.singleAvatarInnerGap.backgroundColor = bg

        self.dualLeftAvatarRing.layer.borderColor = accent.cgColor
        self.dualLeftAvatarRing.backgroundColor = bg
        self.dualLeftAvatarGap.backgroundColor = bg

        self.dualRightAvatarRing.layer.borderColor = accent.cgColor
        self.dualRightAvatarRing.backgroundColor = bg
        self.dualRightAvatarGap.backgroundColor = bg

        self.titleLabel.textColor = primary
        self.subtitleLabel.textColor = secondary
        self.metaLabel.textColor = secondary

        self.shuffleButton.tintColor = accent
        self.updatePlayButtonAppearance(animated: false)
        self.updateDownloadAllIcon()

        self.topBlurEffectView.effect = UIBlurEffect(style: isDark ? .systemUltraThinMaterialDark : .systemUltraThinMaterialLight)
        self.topBlurTintLayer.colors = [
            bg.withAlphaComponent(isDark ? 0.88 : 0.90).cgColor,
            bg.withAlphaComponent(isDark ? 0.58 : 0.65).cgColor,
            bg.withAlphaComponent(0.0).cgColor
        ]
        self.stickyTitleLabel.textColor = primary

        let topTint: UIColor = self.usesHeroImageLayout ? .white : primary
        self.backButton.tintColor = topTint
        self.addButton.tintColor = topTint
        self.moreButton.tintColor = topTint

        if self.showsSearchBar {
            self.searchIconView.tintColor = secondary
            self.searchField.textColor = primary
            self.searchField.attributedPlaceholder = NSAttributedString(
                string: self.isCyrillic ? "Поиск в плейлисте" : "Find in Playlist",
                attributes: [.foregroundColor: secondary]
            )
            self.clearSearchButton.tintColor = secondary
            self.sortButton.setTitle(self.isCyrillic ? "Сорт." : "Sort", for: .normal)
            self.sortButton.setTitleColor(primary, for: .normal)
        }

        self.bottomPlayerCard.applyTheme(theme: theme, accentColor: accent)
        self.updateVisibleCellsPlaybackState(animated: false)
        self.updateVisibleCellsOfflineBadges()
        if let layout = self.lastLayout {
            self.updateLayout(layout)
        }
    }

    // MARK: - Layout

    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        self.lastLayout = layout
        self.updateLayout(layout)
    }

    private func updateTableInsets(for layout: ContainerViewLayout) {
        let bottomSafe = max(layout.intrinsicInsets.bottom, layout.safeInsets.bottom)
        let playerAllowance: CGFloat = self.bottomPlayerCard.hasActiveTrack ? 174.0 : 24.0
        self.tableView.contentInset = UIEdgeInsets(top: 0.0, left: 0.0, bottom: bottomSafe + playerAllowance, right: 0.0)
        self.tableView.verticalScrollIndicatorInsets = UIEdgeInsets(top: 68.0, left: 0.0, bottom: bottomSafe + playerAllowance - 10.0, right: 0.0)
    }

    private func updateLayout(_ layout: ContainerViewLayout) {
        let fullW = layout.size.width
        let fullH = layout.size.height
        self.dimView.frame = CGRect(x: 0.0, y: 0.0, width: fullW, height: fullH)

        let target = self.resolvedTargetSheet()
        if !self.isTransitioning && !self.isInteractiveDraggingDismiss {
            self.sheetShadowHost.frame = target.rect
            self.sheetClipView.frame = CGRect(origin: .zero, size: target.rect.size)
            self.sheetClipView.layer.cornerRadius = target.radius
            self.contentAnchorView.frame = CGRect(origin: .zero, size: target.rect.size)
        }

        let w = target.rect.width
        let h = target.rect.height
        let isDark = self.presentationData.theme.overallDarkAppearance
        let bottomSafe = max(12.0, min(28.0, max(layout.intrinsicInsets.bottom, layout.safeInsets.bottom)))

        self.tableView.frame = CGRect(x: 0.0, y: 0.0, width: w, height: h)
        self.updateTableInsets(for: layout)

        self.grabberView.frame = CGRect(x: floor((w - 36.0) * 0.5), y: 8.0, width: 36.0, height: 4.0)

        // Progressive Top Blur Header + 42x42 Liquid Glass Buttons (ALL follow mod Glass settings!)
        let btnSide: CGFloat = 42.0
        let btnY: CGFloat = 18.0
        let sidePad: CGFloat = 16.0
        let blurH = btnY + btnSide + 28.0

        self.topBlurHost.frame = CGRect(x: 0.0, y: 0.0, width: w, height: blurH)
        self.topBlurEffectView.frame = self.topBlurHost.bounds
        self.topBlurTintLayer.frame = self.topBlurHost.bounds
        self.topBlurMaskLayer.frame = self.topBlurHost.bounds

        self.topGlassContainer.frame = CGRect(x: 0.0, y: 0.0, width: w, height: btnY + btnSide + 8.0)
        self.topGlassContainer.update(size: self.topGlassContainer.bounds.size, isDark: isDark, transition: .immediate)

        let glassIsDark = self.usesHeroImageLayout ? true : isDark
        let backFrame = CGRect(x: sidePad, y: btnY, width: btnSide, height: btnSide)
        self.backGlassView.frame = backFrame
        self.backGlassView.update(size: backFrame.size, cornerRadius: btnSide * 0.5, isDark: glassIsDark, tintColor: .init(kind: .panel), isInteractive: true, transition: .immediate)
        self.backButton.frame = backFrame

        let moreFrame = CGRect(x: w - sidePad - btnSide, y: btnY, width: btnSide, height: btnSide)
        self.moreGlassView.frame = moreFrame
        self.moreGlassView.update(size: moreFrame.size, cornerRadius: btnSide * 0.5, isDark: glassIsDark, tintColor: .init(kind: .panel), isInteractive: true, transition: .immediate)
        self.moreButton.frame = moreFrame

        if self.canAddTracks {
            let addFrame = CGRect(x: moreFrame.minX - 10.0 - btnSide, y: btnY, width: btnSide, height: btnSide)
            self.addGlassView.frame = addFrame
            self.addGlassView.update(size: addFrame.size, cornerRadius: btnSide * 0.5, isDark: isDark, tintColor: .init(kind: .panel), isInteractive: true, transition: .immediate)
            self.addButton.frame = addFrame
        }

        let titleMinX = backFrame.maxX + 12.0
        let titleMaxX = (self.canAddTracks ? self.addButton.frame.minX : moreFrame.minX) - 12.0
        self.stickyTitleLabel.frame = CGRect(x: titleMinX, y: btnY, width: max(60.0, titleMaxX - titleMinX), height: btnSide)

        // Header Layout
        let headerHeight: CGFloat
        if self.usesHeroImageLayout {
            let heroH: CGFloat = 296.0
            self.heroFallbackGradient.frame = CGRect(x: 0.0, y: 0.0, width: w, height: heroH)
            self.heroImageView.frame = CGRect(x: 0.0, y: 0.0, width: w, height: heroH)
            self.heroBottomFade.frame = CGRect(x: 0.0, y: heroH * 0.34, width: w, height: heroH * 0.68)

            let titleTop = heroH - 70.0
            self.titleLabel.frame = CGRect(x: 20.0, y: titleTop, width: w - 40.0, height: 32.0)
            self.subtitleLabel.frame = CGRect(x: 20.0, y: self.titleLabel.frame.maxY + 3.0, width: w - 40.0, height: 20.0)
            self.metaLabel.frame = CGRect(x: 20.0, y: self.subtitleLabel.frame.maxY + 3.0, width: w - 40.0, height: 18.0)

            let actionsY = self.metaLabel.frame.maxY + 16.0
            self.layoutActionButtons(width: w, y: actionsY, isDark: isDark)
            headerHeight = actionsY + 50.0 + 16.0
        } else {
            let searchY = btnY + btnSide + 14.0
            let barH: CGFloat = 42.0
            let sortW: CGFloat = 76.0
            let searchW = max(120.0, w - sidePad * 2.0 - sortW - 10.0)
            let searchFrame = CGRect(x: sidePad, y: searchY, width: searchW, height: barH)
            self.searchGlassContainer.frame = searchFrame
            self.searchGlassContainer.update(size: searchFrame.size, isDark: isDark, transition: .immediate)
            self.searchGlassView.frame = CGRect(origin: .zero, size: searchFrame.size)
            self.searchGlassView.update(size: searchFrame.size, cornerRadius: barH * 0.5, isDark: isDark, tintColor: .init(kind: .panel), isInteractive: false, transition: .immediate)

            self.searchIconView.frame = CGRect(x: searchFrame.minX + 12.0, y: searchY, width: 22.0, height: barH)
            self.clearSearchButton.frame = CGRect(x: searchFrame.maxX - 34.0, y: searchY, width: 28.0, height: barH)
            self.searchField.frame = CGRect(x: self.searchIconView.frame.maxX + 6.0, y: searchY, width: max(40.0, self.clearSearchButton.frame.minX - self.searchIconView.frame.maxX - 8.0), height: barH)

            let sortFrame = CGRect(x: searchFrame.maxX + 10.0, y: searchY, width: sortW, height: barH)
            self.sortGlassContainer.frame = sortFrame
            self.sortGlassContainer.update(size: sortFrame.size, isDark: isDark, transition: .immediate)
            self.sortGlassView.frame = CGRect(origin: .zero, size: sortFrame.size)
            self.sortGlassView.update(size: sortFrame.size, cornerRadius: barH * 0.5, isDark: isDark, tintColor: .init(kind: .panel), isInteractive: true, transition: .immediate)
            self.sortButton.frame = sortFrame

            let avatarTop = searchFrame.maxY + 18.0
            let avatarBottom: CGFloat
            if self.isPrivateUserChatPlaylist {
                let ringSide: CGFloat = 76.0
                let gapSide: CGFloat = 71.0
                let imgSide: CGFloat = 65.0
                let spacing: CGFloat = -10.0
                let pairW = ringSide * 2.0 + spacing
                self.dualAvatarHost.frame = CGRect(x: floor((w - pairW) * 0.5), y: avatarTop, width: pairW, height: ringSide)

                self.dualLeftAvatarRing.frame = CGRect(x: 0.0, y: 0.0, width: ringSide, height: ringSide)
                self.dualLeftAvatarRing.layer.cornerRadius = ringSide * 0.5
                self.dualLeftAvatarGap.frame = CGRect(x: (ringSide - gapSide) * 0.5, y: (ringSide - gapSide) * 0.5, width: gapSide, height: gapSide)
                self.dualLeftAvatarGap.layer.cornerRadius = gapSide * 0.5
                let leftImgRect = CGRect(x: (gapSide - imgSide) * 0.5, y: (gapSide - imgSide) * 0.5, width: imgSide, height: imgSide)
                self.dualLeftAvatarNode.frame = leftImgRect
                self.dualLeftAvatarNode.updateSize(size: leftImgRect.size)

                self.dualRightAvatarRing.frame = CGRect(x: ringSide + spacing, y: 0.0, width: ringSide, height: ringSide)
                self.dualRightAvatarRing.layer.cornerRadius = ringSide * 0.5
                self.dualRightAvatarGap.frame = CGRect(x: (ringSide - gapSide) * 0.5, y: (ringSide - gapSide) * 0.5, width: gapSide, height: gapSide)
                self.dualRightAvatarGap.layer.cornerRadius = gapSide * 0.5
                let rightImgRect = CGRect(x: (gapSide - imgSide) * 0.5, y: (gapSide - imgSide) * 0.5, width: imgSide, height: imgSide)
                self.dualRightAvatarNode.frame = rightImgRect
                self.dualRightAvatarNode.updateSize(size: rightImgRect.size)

                avatarBottom = self.dualAvatarHost.frame.maxY
            } else {
                let ringSide: CGFloat = 82.0
                let gapSide: CGFloat = 77.0
                let imgSide: CGFloat = 71.0
                self.singleAvatarRing.frame = CGRect(x: floor((w - ringSide) * 0.5), y: avatarTop, width: ringSide, height: ringSide)
                self.singleAvatarRing.layer.cornerRadius = ringSide * 0.5
                self.singleAvatarInnerGap.frame = CGRect(x: (ringSide - gapSide) * 0.5, y: (ringSide - gapSide) * 0.5, width: gapSide, height: gapSide)
                self.singleAvatarInnerGap.layer.cornerRadius = gapSide * 0.5
                let imgRect = CGRect(x: (gapSide - imgSide) * 0.5, y: (gapSide - imgSide) * 0.5, width: imgSide, height: imgSide)
                self.singleAvatarNode.frame = imgRect
                self.singleAvatarNode.updateSize(size: imgRect.size)
                avatarBottom = self.singleAvatarRing.frame.maxY
            }

            self.titleLabel.frame = CGRect(x: 20.0, y: avatarBottom + 12.0, width: w - 40.0, height: 30.0)
            if let sub = self.subtitleLabel.text, !sub.isEmpty {
                self.subtitleLabel.frame = CGRect(x: 20.0, y: self.titleLabel.frame.maxY + 2.0, width: w - 40.0, height: 19.0)
                self.metaLabel.frame = CGRect(x: 20.0, y: self.subtitleLabel.frame.maxY + 3.0, width: w - 40.0, height: 17.0)
            } else {
                self.subtitleLabel.frame = .zero
                self.metaLabel.frame = CGRect(x: 20.0, y: self.titleLabel.frame.maxY + 3.0, width: w - 40.0, height: 17.0)
            }

            let actionsY = self.metaLabel.frame.maxY + 16.0
            self.layoutActionButtons(width: w, y: actionsY, isDark: isDark)
            headerHeight = actionsY + 50.0 + 16.0
        }

        if abs(self.headerHost.frame.height - headerHeight) > 0.5 || abs(self.headerHost.frame.width - w) > 0.5 {
            self.headerHost.frame = CGRect(x: 0.0, y: 0.0, width: w, height: headerHeight)
            self.tableView.tableHeaderView = self.headerHost
        }

        // Bottom floating Liquid Glass mini-controls card (anchored inside rounded sheet!)
        self.bottomPlayerCard.updateContainerBounds(sheetWidth: w, sheetHeight: h, bottomInset: bottomSafe)
    }

    private func layoutActionButtons(width w: CGFloat, y: CGFloat, isDark: Bool) {
        let btnH: CGFloat = 46.0
        let playW = min(176.0, max(136.0, w - 160.0))
        let spacing: CGFloat = 12.0
        let totalW = btnH + spacing + playW + spacing + btnH
        let startX = floor((w - totalW) * 0.5)

        let shuffleFrame = CGRect(x: startX, y: y, width: btnH, height: btnH)
        let playFrame = CGRect(x: shuffleFrame.maxX + spacing, y: y, width: playW, height: btnH)
        let downloadFrame = CGRect(x: playFrame.maxX + spacing, y: y, width: btnH, height: btnH)

        self.actionsGlassContainer.frame = CGRect(x: 0.0, y: y - 6.0, width: w, height: btnH + 12.0)
        self.actionsGlassContainer.update(size: self.actionsGlassContainer.bounds.size, isDark: isDark, transition: .immediate)

        self.shuffleGlassView.frame = shuffleFrame.offsetBy(dx: 0.0, dy: -(y - 6.0))
        self.shuffleGlassView.update(size: shuffleFrame.size, cornerRadius: btnH * 0.5, isDark: isDark, tintColor: .init(kind: .panel), isInteractive: true, transition: .immediate)
        self.shuffleButton.frame = shuffleFrame

        let savedTransform = self.playButton.transform
        self.playButton.transform = .identity
        self.playButton.frame = playFrame
        self.playButton.layer.cornerRadius = btnH * 0.5
        self.playButton.transform = savedTransform

        self.downloadGlassView.frame = downloadFrame.offsetBy(dx: 0.0, dy: -(y - 6.0))
        self.downloadGlassView.update(size: downloadFrame.size, cornerRadius: btnH * 0.5, isDark: isDark, tintColor: .init(kind: .panel), isInteractive: true, transition: .immediate)
        self.downloadButton.frame = downloadFrame

        let ringRect = self.downloadButton.bounds.insetBy(dx: 3.0, dy: 3.0)
        self.downloadRingLayer.path = UIBezierPath(
            arcCenter: CGPoint(x: ringRect.midX, y: ringRect.midY),
            radius: ringRect.width * 0.5,
            startAngle: -.pi * 0.5,
            endAngle: .pi * 1.5,
            clockwise: true
        ).cgPath
    }

    // MARK: - Actions

    private func addSpringTouch(to button: UIButton) {
        button.addTarget(self, action: #selector(self.springDown(_:)), for: [.touchDown, .touchDragEnter])
        button.addTarget(self, action: #selector(self.springUp(_:)), for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
    }

    @objc private func springDown(_ sender: UIButton) {
        UIView.animate(withDuration: 0.10, delay: 0.0, options: [.allowUserInteraction], animations: {
            sender.transform = CGAffineTransform(scaleX: 0.90, y: 0.90)
        })
    }

    @objc private func springUp(_ sender: UIButton) {
        UIView.animate(withDuration: 0.34, delay: 0.0, usingSpringWithDamping: 0.66, initialSpringVelocity: 0.5, options: [.allowUserInteraction], animations: {
            sender.transform = .identity
        })
    }

    @objc private func playButtonTouchDown() {
        UIView.animate(withDuration: 0.10, delay: 0.0, options: [.allowUserInteraction, .beginFromCurrentState], animations: {
            self.playButton.transform = CGAffineTransform(scaleX: 0.93, y: 0.93)
            self.playButton.alpha = 0.84
        })
    }

    @objc private func playButtonTouchUp() {
        UIView.animate(withDuration: 0.36, delay: 0.0, usingSpringWithDamping: 0.62, initialSpringVelocity: 0.6, options: [.allowUserInteraction, .beginFromCurrentState], animations: {
            self.playButton.transform = .identity
            self.playButton.alpha = 1.0
        })
    }

    @objc private func dimTapped() {
        self.dismiss()
    }

    @objc private func backTapped() {
        self.dismiss()
    }

    @objc private func searchChanged() {
        self.searchQuery = self.searchField.text ?? ""
        self.clearSearchButton.isHidden = self.searchQuery.isEmpty
        self.rebuildDisplayedFiles()
    }

    @objc private func clearSearchTapped() {
        self.searchField.text = ""
        self.searchQuery = ""
        self.clearSearchButton.isHidden = true
        self.searchField.resignFirstResponder()
        self.rebuildDisplayedFiles()
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    private func fileReference(for entry: TrackEntry) -> FileMediaReference {
        if let message = entry.message {
            return .message(message: MessageReference(message), media: entry.file)
        }
        if let peer = self.peer, let peerRef = PeerReference(peer._asPeer()) {
            return .savedMusic(peer: peerRef, media: entry.file)
        }
        return .standalone(media: entry.file)
    }

    private func playEntry(_ entry: TrackEntry, shuffle: Bool = false) {
        let location: PeerMessagesPlaylistLocation
        if let savedMusicContext = self.savedMusicContext {
            let localId = Int32(clamping: entry.file.fileId.id % Int64(Int32.max))
            location = .savedMusic(context: savedMusicContext, at: localId, canReorder: self.isOwnPlaylist)
        } else if let chatLoc = self.chatLocationSource, let msg = entry.message {
            location = .messages(chatLocation: chatLoc, tagMask: .music, at: msg.id)
        } else {
            return
        }
        let playlist = PeerMessagesMediaPlaylist(context: self.context, location: location, chatLocationContextHolder: nil)
        self.context.sharedContext.mediaManager.setPlaylist((self.context, playlist), type: .music, control: .playback(.play))
        let order: MusicPlaybackSettingsOrder = shuffle ? .random : self.initialOrder
        if order != .regular {
            self.context.sharedContext.mediaManager.playlistControl(.setOrder(order), type: .music)
        }
    }

    @objc private func playAllTapped() {
        let feedback = UIImpactFeedbackGenerator(style: .medium)
        feedback.impactOccurred()

        if self.isThisPlaylistActive {
            if self.isCurrentlyPlaying {
                self.context.sharedContext.mediaManager.playlistControl(.playback(.pause), type: .music)
            } else {
                self.context.sharedContext.mediaManager.playlistControl(.playback(.play), type: .music)
            }
            return
        }
        guard let first = self.displayedEntries.first else {
            return
        }
        self.playEntry(first, shuffle: false)
    }

    @objc private func shuffleTapped() {
        guard !self.displayedEntries.isEmpty else {
            return
        }
        let feedback = UIImpactFeedbackGenerator(style: .light)
        feedback.impactOccurred()
        let picked = self.displayedEntries.randomElement() ?? self.displayedEntries[0]
        self.playEntry(picked, shuffle: true)
    }

    @objc private func downloadAllTapped() {
        if self.isDownloadingAll {
            GGOfflineMusicStore.shared.cancelBatchDownload()
            self.isDownloadingAll = false
            self.downloadProgress = 0.0
            self.updateDownloadAllIcon()
            self.rebuildMenus()
            return
        }
        guard !self.allEntries.isEmpty else {
            return
        }
        let feedback = UIImpactFeedbackGenerator(style: .light)
        feedback.impactOccurred()

        let items: [(file: TelegramMediaFile, reference: FileMediaReference)] = self.allEntries.map { entry in
            (file: entry.file, reference: self.fileReference(for: entry))
        }
        self.isDownloadingAll = true
        self.downloadProgress = 0.05
        self.updateDownloadAllIcon()
        self.rebuildMenus()

        GGOfflineMusicStore.shared.downloadAll(
            context: self.context,
            items: items,
            progress: { [weak self] done, total in
                guard let self else {
                    return
                }
                self.downloadProgress = total > 0 ? CGFloat(done) / CGFloat(total) : 1.0
                self.updateDownloadAllIcon()
            },
            completion: { [weak self] in
                guard let self else {
                    return
                }
                self.isDownloadingAll = false
                self.downloadProgress = 1.0
                self.updateDownloadAllIcon()
                self.rebuildMenus()
                self.updateVisibleCellsOfflineBadges()
                let msg = self.isCyrillic ? "Треки скачаны для оффлайн прослушивания" : "Tracks downloaded for offline playback"
                self.present(UndoOverlayController(presentationData: self.presentationData, content: .succeed(text: msg, timeout: 2.5, customUndoText: nil), elevatedLayout: false, action: { _ in true }), in: .current)
            }
        )
    }

    @objc private func addTrackTapped() {
        guard let savedMusicContext = self.savedMusicContext, let nav = self.parentNav ?? (self.navigationController as? NavigationController) else {
            return
        }
        var dismissImpl: (() -> Void)?
        let controller = makeAttachmentFileControllerImpl(
            context: self.context,
            mode: .audio(.savedMusic),
            presentFiles: { [weak self] in
                guard let self else {
                    return
                }
                dismissImpl?()
                let picker = legacyICloudFilePicker(theme: self.presentationData.theme, mode: .default, documentTypes: ["public.mp3", "public.mpeg-4-audio", "public.aac-audio", "org.xiph.flac"], completion: { [weak self] urls in
                    guard let self, let url = urls.first else {
                        return
                    }
                    let _ = (iCloudFileDescription(url)
                    |> deliverOnMainQueue).start(next: { [weak self] item in
                        guard let self, let item else {
                            return
                        }
                        let fileId = Int64.random(in: Int64.min ... Int64.max)
                        let mimeType = guessMimeTypeByFileExtension((item.fileName as NSString).pathExtension)
                        var attributes: [TelegramMediaFileAttribute] = [.FileName(fileName: item.fileName)]
                        if let audioMeta = item.audioMetadata {
                            attributes.append(.Audio(isVoice: false, duration: audioMeta.duration, title: audioMeta.title, performer: audioMeta.performer, waveform: nil))
                        }
                        let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: fileId), partialReference: nil, resource: ICloudFileResource(urlData: item.urlData, thumbnail: false), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: Int64(item.fileSize), attributes: attributes, alternativeRepresentations: [])
                        let _ = (standaloneUploadedFile(
                            postbox: self.context.account.postbox,
                            network: self.context.account.network,
                            peerId: self.context.account.peerId,
                            text: "",
                            source: .resource(.media(media: .standalone(media: file), resource: file.resource)),
                            thumbnailData: nil,
                            mimeType: file.mimeType,
                            attributes: file.attributes,
                            hintFileIsLarge: false
                        )
                        |> deliverOnMainQueue).start(next: { [weak self] value in
                            guard let self else {
                                return
                            }
                            if case let .result(.media(resultMedia)) = value, let resultFile = resultMedia.media as? TelegramMediaFile {
                                self.context.engine.resources.moveResourceData(from: EngineMediaResource.Id(file.resource.id), to: EngineMediaResource.Id(resultFile.resource.id), synchronous: true)
                                let _ = savedMusicContext.addMusic(file: .standalone(media: resultFile)).start()
                            }
                        })
                    })
                })
                self.present(picker, in: .window(.root))
            },
            send: { [weak self] mediaReferences, _, _, _ in
                guard let self, let savedMusicContext = self.savedMusicContext, let reference = mediaReferences.first?.concrete(TelegramMediaFile.self) else {
                    return
                }
                let _ = savedMusicContext.addMusic(file: reference).start()
            }
        ) as! AttachmentFileControllerImpl
        controller.navigationPresentation = .modal
        nav.pushViewController(controller)
        dismissImpl = { [weak controller] in
            controller?.dismiss()
        }
    }

    // MARK: - UIScrollViewDelegate (Hero Stretch + Progressive Top Blur + 120 Hz Bottom Mini-Player Collapse)

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let offsetY = scrollView.contentOffset.y

        // 1. Stretchable full-bleed Hero Avatar on pull-down overscroll
        if self.usesHeroImageLayout {
            let baseH: CGFloat = 296.0
            if offsetY < 0.0 {
                let stretch = -offsetY
                self.heroImageView.frame = CGRect(x: 0.0, y: offsetY, width: scrollView.bounds.width, height: baseH + stretch)
                self.heroFallbackGradient.frame = self.heroImageView.frame
            } else {
                self.heroImageView.frame = CGRect(x: 0.0, y: 0.0, width: scrollView.bounds.width, height: baseH)
                self.heroFallbackGradient.frame = self.heroImageView.frame
            }
        }

        // 2. Smooth progressive feathered top blur & title glide reveal
        let blurStart: CGFloat = self.usesHeroImageLayout ? 130.0 : 80.0
        let blurSpan: CGFloat = 80.0
        let blurT = max(0.0, min(1.0, (offsetY - blurStart) / blurSpan))
        let smoothBlur = blurT * blurT * (3.0 - 2.0 * blurT)
        self.topBlurHost.alpha = smoothBlur

        let titleStart: CGFloat = self.usesHeroImageLayout ? 205.0 : 140.0
        let titleSpan: CGFloat = 44.0
        let titleT = max(0.0, min(1.0, (offsetY - titleStart) / titleSpan))
        let smoothTitle = titleT * titleT * (3.0 - 2.0 * titleT)
        self.stickyTitleLabel.alpha = smoothTitle
        self.stickyTitleLabel.transform = CGAffineTransform(translationX: 0.0, y: (1.0 - smoothTitle) * 6.0)

        // 3. Fluid 120 Hz spring collapse/expand of bottom floating mini-controls card on scroll
        let dy = offsetY - self.lastScrollOffsetY
        self.lastScrollOffsetY = offsetY
        if !self.isInteractiveDraggingDismiss && scrollView.isTracking {
            if offsetY > 36.0 && dy > 4.5 {
                self.bottomPlayerCard.setCollapsed(true, animated: true)
            } else if offsetY <= 12.0 || dy < -9.0 {
                self.bottomPlayerCard.setCollapsed(false, animated: true)
            }
        } else if offsetY <= 4.0 && !self.isInteractiveDraggingDismiss {
            self.bottomPlayerCard.setCollapsed(false, animated: true)
        }

        // 4. Smooth on-demand pagination near bottom
        if scrollView.contentSize.height > 0.0 && offsetY + scrollView.bounds.height > scrollView.contentSize.height - 700.0 {
            if self.canLoadMoreSaved, let savedMusicContext = self.savedMusicContext {
                self.canLoadMoreSaved = false
                savedMusicContext.loadMore()
            } else if self.isChatPlaylist && !self.isLoadingChatPage && !self.chatSearchCompleted {
                self.loadNextChatMusicPage()
            }
        }
    }

    // MARK: - UITableViewDataSource & UITableViewDelegate

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return self.displayedEntries.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let cell = tableView.dequeueReusableCell(withIdentifier: GGAppleMusicTrackRowCell.reuseId, for: indexPath) as? GGAppleMusicTrackRowCell else {
            return UITableViewCell()
        }
        let entry = self.displayedEntries[indexPath.row]
        let isActive = self.isEntryActive(entry)
        let isOffline = GGOfflineMusicStore.shared.isDownloaded(fileId: entry.file.fileId.id)
        let menu = self.buildTrackMenu(for: entry, isOffline: isOffline)
        cell.configure(
            context: self.context,
            fileReference: self.fileReference(for: entry),
            file: entry.file,
            isActive: isActive,
            isPlaying: isActive && self.isCurrentlyPlaying,
            isOffline: isOffline,
            accentColor: self.accentColor,
            theme: self.presentationData.theme,
            menu: menu
        )
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let entry = self.displayedEntries[indexPath.row]
        if self.isEntryActive(entry) {
            self.context.sharedContext.mediaManager.playlistControl(.playback(.togglePlayPause), type: .music)
        } else {
            self.playEntry(entry, shuffle: false)
        }
    }

    private func buildTrackMenu(for entry: TrackEntry, isOffline: Bool) -> UIMenu {
        let file = entry.file
        let meta = GGOfflineMusicStore.extractMetadata(file)
        let fileRef = self.fileReference(for: entry)

        let playAction = UIAction(
            title: self.isCyrillic ? "Воспроизвести" : "Play",
            image: UIImage(systemName: "play.fill")
        ) { [weak self] _ in
            self?.playEntry(entry, shuffle: false)
        }

        let offlineAction = UIAction(
            title: isOffline
                ? (self.isCyrillic ? "Удалить из оффлайн" : "Remove Offline")
                : (self.isCyrillic ? "Скачать оффлайн" : "Download Offline"),
            image: UIImage(systemName: isOffline ? "trash" : "arrow.down.circle"),
            attributes: isOffline ? .destructive : []
        ) { [weak self] _ in
            guard let self else {
                return
            }
            if isOffline {
                GGOfflineMusicStore.shared.removeTrack(fileId: file.fileId.id, context: self.context)
            } else {
                let _ = GGOfflineMusicStore.shared.downloadTrack(context: self.context, file: file, reference: fileRef) { _ in }
            }
        }

        let searchArtistAction = UIAction(
            title: self.isCyrillic ? "Найти исполнителя" : "Search Artist",
            image: UIImage(systemName: "magnifyingglass")
        ) { [weak self] _ in
            guard let self else {
                return
            }
            self.context.sharedContext.openSearch(filter: .music, query: meta.artist)
            self.dismiss()
        }

        let isOwnSaved = self.savedMusicContext != nil && self.isOwnPlaylist
        let profileAction = UIAction(
            title: isOwnSaved
                ? (self.isCyrillic ? "Убрать из профиля" : "Remove from Profile")
                : (self.isCyrillic ? "Добавить в профиль" : "Add to Profile"),
            image: UIImage(systemName: isOwnSaved ? "minus.circle" : "plus.circle"),
            attributes: isOwnSaved ? .destructive : []
        ) { [weak self] _ in
            guard let self else {
                return
            }
            if let savedMusicContext = self.savedMusicContext, self.isOwnPlaylist {
                let _ = savedMusicContext.removeMusic(file: fileRef).start()
            } else {
                let _ = self.context.engine.peers.addSavedMusic(file: fileRef).start()
                let msg = self.isCyrillic ? "Добавлено в ваш профиль" : "Added to your profile"
                self.present(UndoOverlayController(presentationData: self.presentationData, content: .succeed(text: msg, timeout: 2.0, customUndoText: nil), elevatedLayout: false, action: { _ in true }), in: .current)
            }
        }

        return UIMenu(title: meta.title, children: [playAction, offlineAction, searchArtistAction, profileAction])
    }
}

// MARK: - Floating Liquid Glass Bottom Mini-Controls Card (120 Hz Spring Morph: Expanded 152pt <-> Collapsed 52pt)

private final class GGPlaylistBottomPlayerCard: UIView, UIGestureRecognizerDelegate {
    private static let expandedHeight: CGFloat = 152.0
    private static let collapsedHeight: CGFloat = 52.0

    private let context: AccountContext
    var onVisibilityChanged: ((Bool) -> Void)?
    private(set) var hasActiveTrack: Bool = false

    private let glassContainer = GlassBackgroundContainerView()
    private let glassView = GlassBackgroundView()
    private let contentClip = UIView()

    // Always-visible compact track row (morphs seamlessly from top strip -> 52pt mini pill!)
    private let artContainer = UIView()
    private let artPlaceholder = UIImageView()
    private let artNode = TransformImageNode()
    private let titleLabel = UILabel()
    private let artistLabel = UILabel()
    private let collapseToggleButton = UIButton(type: .system)

    // Collapsed-only inline buttons + bottom thin progress line
    private let miniPlayButton = UIButton(type: .system)
    private let miniNextButton = UIButton(type: .system)
    private let miniProgressTrack = UIView()
    private let miniProgressFill = UIView()

    // Expanded-only controls (scrub bar + transport + hardware volume)
    private let expandedControlsWrap = UIView()
    private let scrubTrackBg = UIView()
    private let scrubTrackFill = UIView()
    private let scrubPanOverlay = UIView()
    private let elapsedLabel = UILabel()
    private let remainingLabel = UILabel()

    private let prevButton = UIButton(type: .system)
    private let playPauseButton = UIButton(type: .system)
    private let nextButton = UIButton(type: .system)

    private let volLowIcon = UIImageView()
    private let volHighIcon = UIImageView()
    private let volTrackBg = UIView()
    private let volTrackFill = UIView()
    private let volPanOverlay = UIView()
    private let hiddenVolumeView = MPVolumeView(frame: CGRect(x: -2000.0, y: -2000.0, width: 120.0, height: 24.0))

    // 120 FPS ProMotion closed-form spring state (0.0 = Expanded, 1.0 = Collapsed)
    private var isCollapsedTarget: Bool = false
    private var collapseProgress: CGFloat = 0.0
    private var collapseSpring: GGSpring1D?
    private var collapseLink: SharedDisplayLinkDriver.Link?

    private var sheetWidth: CGFloat = 0.0
    private var sheetHeight: CGFloat = 0.0
    private var bottomInset: CGFloat = 12.0
    private var isDarkTheme: Bool = true
    private var cardSwipeGesture: UIPanGestureRecognizer?

    private var mediaStateDisposable: Disposable?
    private var pollTimer: DispatchSourceTimer?
    private var volumeObservation: NSKeyValueObservation?

    private var currentTrackKey: String?
    private var currentDuration: Double = 0.0
    private var currentTimestamp: Double = 0.0
    private var currentBaseTime: Double = 0.0
    private var isPlaying: Bool = false
    private var isScrubbing: Bool = false
    private var scrubFraction: CGFloat = 0.0
    private var isDraggingVolume: Bool = false
    private var volumeFraction: CGFloat = 0.5

    init(context: AccountContext) {
        self.context = context
        super.init(frame: .zero)
        self.isHidden = true
        self.setupViews()
        self.bindMediaAndVolume()
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    deinit {
        self.collapseLink?.invalidate()
        self.mediaStateDisposable?.dispose()
        self.pollTimer?.cancel()
        self.volumeObservation?.invalidate()
    }

    private func setupViews() {
        self.backgroundColor = .clear
        self.layer.shadowColor = UIColor.black.cgColor
        self.layer.shadowOpacity = 0.28
        self.layer.shadowRadius = 20.0
        self.layer.shadowOffset = CGSize(width: 0.0, height: 8.0)

        self.glassContainer.isUserInteractionEnabled = false
        self.glassView.isUserInteractionEnabled = false
        self.addSubview(self.glassContainer)
        self.glassContainer.contentView.addSubview(self.glassView)

        self.contentClip.clipsToBounds = true
        self.contentClip.layer.cornerCurve = .continuous
        self.addSubview(self.contentClip)

        // Tap anywhere on the collapsed pill to spring it open!
        let expandTap = UITapGestureRecognizer(target: self, action: #selector(self.cardTapped(_:)))
        expandTap.cancelsTouchesInView = false
        self.contentClip.addGestureRecognizer(expandTap)

        // Vertical swipe directly on the card to smoothly collapse/expand it!
        let cardSwipe = UIPanGestureRecognizer(target: self, action: #selector(self.handleCardSwipe(_:)))
        cardSwipe.cancelsTouchesInView = false
        cardSwipe.delegate = self
        self.contentClip.addGestureRecognizer(cardSwipe)
        self.cardSwipeGesture = cardSwipe

        // Compact artwork + title + artist strip
        self.artContainer.layer.cornerRadius = 8.0
        self.artContainer.layer.cornerCurve = .continuous
        self.artContainer.clipsToBounds = true
        self.contentClip.addSubview(self.artContainer)

        let noteCfg = UIImage.SymbolConfiguration(pointSize: 14.0, weight: .semibold)
        self.artPlaceholder.image = UIImage(systemName: "music.note", withConfiguration: noteCfg)
        self.artPlaceholder.contentMode = .center
        self.artContainer.addSubview(self.artPlaceholder)

        self.artNode.clipsToBounds = true
        self.artNode.cornerRadius = 8.0
        self.artContainer.addSubview(self.artNode.view)

        self.titleLabel.font = UIFont.systemFont(ofSize: 13.5, weight: .semibold)
        self.titleLabel.lineBreakMode = .byTruncatingTail
        self.contentClip.addSubview(self.titleLabel)

        self.artistLabel.font = UIFont.systemFont(ofSize: 11.5, weight: .regular)
        self.artistLabel.lineBreakMode = .byTruncatingTail
        self.contentClip.addSubview(self.artistLabel)

        let chevCfg = UIImage.SymbolConfiguration(pointSize: 12.5, weight: .bold)
        self.collapseToggleButton.setImage(UIImage(systemName: "chevron.down", withConfiguration: chevCfg), for: .normal)
        self.collapseToggleButton.addTarget(self, action: #selector(self.collapseButtonTapped), for: .touchUpInside)
        self.contentClip.addSubview(self.collapseToggleButton)

        // Collapsed-only inline controls
        let miniCtrlCfg = UIImage.SymbolConfiguration(pointSize: 15.0, weight: .semibold)
        self.miniPlayButton.setImage(UIImage(systemName: "play.fill", withConfiguration: miniCtrlCfg), for: .normal)
        self.miniPlayButton.addTarget(self, action: #selector(self.playPauseTapped), for: .touchUpInside)
        self.addSpringTouch(to: self.miniPlayButton)
        self.miniPlayButton.alpha = 0.0
        self.contentClip.addSubview(self.miniPlayButton)

        self.miniNextButton.setImage(UIImage(systemName: "forward.fill", withConfiguration: miniCtrlCfg), for: .normal)
        self.miniNextButton.addTarget(self, action: #selector(self.nextTapped), for: .touchUpInside)
        self.addSpringTouch(to: self.miniNextButton)
        self.miniNextButton.alpha = 0.0
        self.contentClip.addSubview(self.miniNextButton)

        self.miniProgressTrack.layer.cornerRadius = 1.0
        self.miniProgressTrack.clipsToBounds = true
        self.miniProgressTrack.alpha = 0.0
        self.contentClip.addSubview(self.miniProgressTrack)
        self.miniProgressTrack.addSubview(self.miniProgressFill)

        // Expanded controls container (scrub + transport + volume)
        self.expandedControlsWrap.backgroundColor = .clear
        self.contentClip.addSubview(self.expandedControlsWrap)

        self.scrubTrackBg.layer.cornerRadius = 2.5
        self.scrubTrackBg.clipsToBounds = true
        self.scrubTrackBg.isUserInteractionEnabled = false
        self.expandedControlsWrap.addSubview(self.scrubTrackBg)

        self.scrubTrackFill.layer.cornerRadius = 2.5
        self.scrubTrackFill.isUserInteractionEnabled = false
        self.scrubTrackBg.addSubview(self.scrubTrackFill)

        self.scrubPanOverlay.backgroundColor = .clear
        let scrubPan = UIPanGestureRecognizer(target: self, action: #selector(self.handleScrubPan(_:)))
        self.scrubPanOverlay.addGestureRecognizer(scrubPan)
        let scrubTap = UITapGestureRecognizer(target: self, action: #selector(self.handleScrubTap(_:)))
        self.scrubPanOverlay.addGestureRecognizer(scrubTap)
        self.expandedControlsWrap.addSubview(self.scrubPanOverlay)

        self.elapsedLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
        self.elapsedLabel.text = "0:00"
        self.expandedControlsWrap.addSubview(self.elapsedLabel)

        self.remainingLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
        self.remainingLabel.textAlignment = .right
        self.remainingLabel.text = "-0:00"
        self.expandedControlsWrap.addSubview(self.remainingLabel)

        let sideCfg = UIImage.SymbolConfiguration(pointSize: 19.0, weight: .bold)
        let centerCfg = UIImage.SymbolConfiguration(pointSize: 25.0, weight: .bold)
        self.prevButton.setImage(UIImage(systemName: "backward.fill", withConfiguration: sideCfg), for: .normal)
        self.prevButton.addTarget(self, action: #selector(self.prevTapped), for: .touchUpInside)
        self.addSpringTouch(to: self.prevButton)
        self.expandedControlsWrap.addSubview(self.prevButton)

        self.playPauseButton.setImage(UIImage(systemName: "play.fill", withConfiguration: centerCfg), for: .normal)
        self.playPauseButton.addTarget(self, action: #selector(self.playPauseTapped), for: .touchUpInside)
        self.addSpringTouch(to: self.playPauseButton)
        self.expandedControlsWrap.addSubview(self.playPauseButton)

        self.nextButton.setImage(UIImage(systemName: "forward.fill", withConfiguration: sideCfg), for: .normal)
        self.nextButton.addTarget(self, action: #selector(self.nextTapped), for: .touchUpInside)
        self.addSpringTouch(to: self.nextButton)
        self.expandedControlsWrap.addSubview(self.nextButton)

        let volCfg = UIImage.SymbolConfiguration(pointSize: 11.0, weight: .semibold)
        self.volLowIcon.image = UIImage(systemName: "speaker.fill", withConfiguration: volCfg)
        self.volLowIcon.contentMode = .center
        self.expandedControlsWrap.addSubview(self.volLowIcon)

        self.volHighIcon.image = UIImage(systemName: "speaker.wave.3.fill", withConfiguration: volCfg)
        self.volHighIcon.contentMode = .center
        self.expandedControlsWrap.addSubview(self.volHighIcon)

        self.volTrackBg.layer.cornerRadius = 2.5
        self.volTrackBg.clipsToBounds = true
        self.volTrackBg.isUserInteractionEnabled = false
        self.expandedControlsWrap.addSubview(self.volTrackBg)

        self.volTrackFill.layer.cornerRadius = 2.5
        self.volTrackFill.isUserInteractionEnabled = false
        self.volTrackBg.addSubview(self.volTrackFill)

        self.volPanOverlay.backgroundColor = .clear
        let volPan = UIPanGestureRecognizer(target: self, action: #selector(self.handleVolumePan(_:)))
        self.volPanOverlay.addGestureRecognizer(volPan)
        let volTap = UITapGestureRecognizer(target: self, action: #selector(self.handleVolumeTap(_:)))
        self.volPanOverlay.addGestureRecognizer(volTap)
        self.expandedControlsWrap.addSubview(self.volPanOverlay)

        self.hiddenVolumeView.alpha = 0.001
        self.hiddenVolumeView.isUserInteractionEnabled = false
        self.addSubview(self.hiddenVolumeView)
    }

    private func bindMediaAndVolume() {
        self.volumeFraction = CGFloat(AVAudioSession.sharedInstance().outputVolume)
        self.volumeObservation = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new]) { [weak self] _, change in
            guard let self, !self.isDraggingVolume, let newVal = change.newValue else {
                return
            }
            DispatchQueue.main.async {
                self.volumeFraction = max(0.0, min(1.0, CGFloat(newVal)))
                self.updateVolumeFill(animated: true)
            }
        }

        self.mediaStateDisposable = (self.context.sharedContext.mediaManager.globalMediaPlayerState
        |> deliverOnMainQueue).start(next: { [weak self] value in
            guard let self else {
                return
            }
            guard let (_, stateOrLoading, type) = value, case .music = type, case let .state(state) = stateOrLoading else {
                if self.hasActiveTrack {
                    self.hasActiveTrack = false
                    self.isHidden = true
                    self.onVisibilityChanged?(false)
                }
                return
            }
            let wasHidden = !self.hasActiveTrack
            self.hasActiveTrack = true
            self.isHidden = false
            if wasHidden {
                self.onVisibilityChanged?(true)
            }

            let strings = self.context.sharedContext.currentPresentationData.with { $0 }.strings
            var title = strings.MediaPlayer_UnknownTrack
            var artist = strings.MediaPlayer_UnknownArtist
            var albumArt: SharedMediaPlaybackAlbumArt?
            if let displayData = state.item.displayData, case let .music(t, p, art, _, _) = displayData {
                if let t, !t.isEmpty { title = t }
                if let p, !p.isEmpty { artist = p }
                albumArt = art
            }
            self.titleLabel.text = title
            self.artistLabel.text = artist

            let key = "\(String(describing: state.item.id))|\(String(describing: albumArt?.fullSizeResource.file))"
            if key != self.currentTrackKey {
                self.currentTrackKey = key
                self.artNode.setSignal(playerAlbumArt(
                    engine: self.context.engine,
                    fileReference: albumArt?.fullSizeResource.file,
                    albumArt: albumArt,
                    thumbnail: true,
                    emptyColor: .clear,
                    drawPlaceholderWhenEmpty: false
                ))
            }

            self.currentDuration = max(0.0, state.status.duration)
            self.currentTimestamp = max(0.0, state.status.timestamp)
            self.currentBaseTime = CACurrentMediaTime()
            switch state.status.status {
            case .playing:
                self.isPlaying = true
            case let .buffering(_, whilePlaying, _, _):
                self.isPlaying = whilePlaying
            case .paused:
                self.isPlaying = false
            }

            let centerCfg = UIImage.SymbolConfiguration(pointSize: 25.0, weight: .bold)
            let miniCfg = UIImage.SymbolConfiguration(pointSize: 15.0, weight: .semibold)
            let symbol = self.isPlaying ? "pause.fill" : "play.fill"
            self.playPauseButton.setImage(UIImage(systemName: symbol, withConfiguration: centerCfg), for: .normal)
            self.miniPlayButton.setImage(UIImage(systemName: symbol, withConfiguration: miniCfg), for: .normal)

            if !self.isScrubbing {
                self.refreshScrubUI()
            }
        })

        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + .milliseconds(250), repeating: .milliseconds(250), leeway: .milliseconds(60))
        timer.setEventHandler { [weak self] in
            guard let self, self.isPlaying, !self.isScrubbing else {
                return
            }
            self.refreshScrubUI()
        }
        timer.resume()
        self.pollTimer = timer
    }

    func applyTheme(theme: PresentationTheme, accentColor: UIColor) {
        let isDark = theme.overallDarkAppearance
        self.isDarkTheme = isDark
        let primary = isDark ? UIColor.white : UIColor(rgb: 0x111318)
        let secondary = isDark ? UIColor(white: 1.0, alpha: 0.58) : UIColor(white: 0.0, alpha: 0.52)

        self.artContainer.backgroundColor = isDark ? UIColor(white: 1.0, alpha: 0.10) : UIColor(white: 0.0, alpha: 0.07)
        self.artPlaceholder.tintColor = secondary
        self.titleLabel.textColor = primary
        self.artistLabel.textColor = secondary
        self.collapseToggleButton.tintColor = secondary.withAlphaComponent(0.75)

        self.miniPlayButton.tintColor = primary
        self.miniNextButton.tintColor = primary
        self.miniProgressTrack.backgroundColor = primary.withAlphaComponent(0.14)
        self.miniProgressFill.backgroundColor = accentColor

        self.scrubTrackBg.backgroundColor = primary.withAlphaComponent(0.20)
        self.scrubTrackFill.backgroundColor = primary.withAlphaComponent(0.92)
        self.elapsedLabel.textColor = secondary
        self.remainingLabel.textColor = secondary

        self.prevButton.tintColor = primary
        self.playPauseButton.tintColor = primary
        self.nextButton.tintColor = primary

        self.volLowIcon.tintColor = secondary
        self.volHighIcon.tintColor = secondary
        self.volTrackBg.backgroundColor = primary.withAlphaComponent(0.20)
        self.volTrackFill.backgroundColor = primary.withAlphaComponent(0.92)

        self.applyCollapseProgress(self.collapseProgress)
    }

    func updateContainerBounds(sheetWidth: CGFloat, sheetHeight: CGFloat, bottomInset: CGFloat) {
        self.sheetWidth = sheetWidth
        self.sheetHeight = sheetHeight
        self.bottomInset = bottomInset
        self.applyCollapseProgress(self.collapseProgress)
    }

    /// 120 FPS ProMotion closed-form spring morph between Expanded (152pt) and Collapsed (52pt mini-player pill).
    func setCollapsed(_ collapsed: Bool, animated: Bool) {
        guard collapsed != self.isCollapsedTarget else {
            return
        }
        self.isCollapsedTarget = collapsed
        let goal: Double = collapsed ? 1.0 : 0.0

        if !animated {
            self.collapseLink?.invalidate()
            self.collapseLink = nil
            self.collapseSpring = nil
            self.collapseProgress = CGFloat(goal)
            self.applyCollapseProgress(self.collapseProgress)
            return
        }

        let currentPos = self.collapseSpring?.position ?? Double(self.collapseProgress)
        let currentVel = self.collapseSpring?.velocity ?? 0.0
        self.collapseSpring = GGSpring1D(position: currentPos, velocity: currentVel, target: goal, response: 0.40, damping: 0.85)
        self.collapseLink?.invalidate()
        self.collapseLink = SharedDisplayLinkDriver.shared.add(framesPerSecond: .max, { [weak self] rawDt in
            guard let self, var s = self.collapseSpring else {
                return
            }
            s.step(dt: Double(rawDt))
            self.collapseSpring = s
            self.collapseProgress = CGFloat(s.position)
            self.applyCollapseProgress(self.collapseProgress)
            if s.isSettled {
                self.collapseLink?.invalidate()
                self.collapseLink = nil
                self.collapseSpring = nil
                self.collapseProgress = CGFloat(goal)
                self.applyCollapseProgress(self.collapseProgress)
            }
        })
    }

    private func applyCollapseProgress(_ rawT: CGFloat) {
        guard self.sheetWidth > 40.0, self.sheetHeight > 100.0 else {
            return
        }
        let t = max(0.0, min(1.0, rawT))
        let springT = max(-0.04, min(1.04, rawT))

        let pad: CGFloat = 12.0 + 10.0 * t
        let cardW = max(120.0, self.sheetWidth - pad * 2.0)
        let cardH = max(44.0, Self.expandedHeight + (Self.collapsedHeight - Self.expandedHeight) * springT)
        let radius = 24.0 + (26.0 - 24.0) * t
        let bottomY = self.sheetHeight - self.bottomInset
        let cardFrame = CGRect(x: floor((self.sheetWidth - cardW) * 0.5), y: bottomY - cardH, width: cardW, height: cardH)

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        self.frame = cardFrame
        let inner = CGRect(origin: .zero, size: cardFrame.size)
        self.glassContainer.frame = inner
        self.glassContainer.update(size: inner.size, isDark: self.isDarkTheme, transition: .immediate)
        self.glassView.frame = inner
        self.glassView.update(size: inner.size, cornerRadius: radius, isDark: self.isDarkTheme, tintColor: .init(kind: .panel), isInteractive: false, transition: .immediate)

        self.contentClip.frame = inner
        self.contentClip.layer.cornerRadius = radius

        // Top compact track row (art + title + artist) stays seamlessly anchored at top of card
        let artSide: CGFloat = 34.0
        let artX: CGFloat = 11.0 - 1.0 * t
        let artY: CGFloat = 9.0
        self.artContainer.frame = CGRect(x: artX, y: artY, width: artSide, height: artSide)
        self.artPlaceholder.frame = self.artContainer.bounds
        if self.artNode.frame.size != self.artContainer.bounds.size {
            self.artNode.frame = self.artContainer.bounds
            let apply = self.artNode.asyncLayout()(TransformImageArguments(
                corners: ImageCorners(radius: 8.0),
                imageSize: self.artContainer.bounds.size,
                boundingSize: self.artContainer.bounds.size,
                intrinsicInsets: .zero
            ))
            apply()
        }

        let miniAlpha = GGSpring1D.smoothstep(0.45, 1.0, t)
        let expandedAlpha = 1.0 - GGSpring1D.smoothstep(0.0, 0.44, t)

        // Collapsed right-side mini play & next buttons
        let miniBtnW: CGFloat = 34.0
        let miniBtnH: CGFloat = 36.0
        self.miniNextButton.frame = CGRect(x: cardW - 10.0 - miniBtnW, y: 8.0, width: miniBtnW, height: miniBtnH)
        self.miniPlayButton.frame = CGRect(x: self.miniNextButton.frame.minX - 2.0 - miniBtnW, y: 8.0, width: miniBtnW, height: miniBtnH)
        self.miniPlayButton.alpha = miniAlpha
        self.miniNextButton.alpha = miniAlpha
        self.miniPlayButton.isUserInteractionEnabled = t > 0.5
        self.miniNextButton.isUserInteractionEnabled = t > 0.5

        // Expanded right-side subtle collapse chevron
        self.collapseToggleButton.frame = CGRect(x: cardW - 40.0, y: 10.0, width: 32.0, height: 32.0)
        self.collapseToggleButton.alpha = expandedAlpha
        self.collapseToggleButton.isUserInteractionEnabled = t < 0.5

        // Track title & artist text smoothly accommodates mini buttons on right
        let textX = self.artContainer.frame.maxX + 10.0
        let rightLimit = (cardW - 42.0) + ((self.miniPlayButton.frame.minX - 4.0) - (cardW - 42.0)) * t
        let textW = max(40.0, rightLimit - textX)
        self.titleLabel.frame = CGRect(x: textX, y: 9.0, width: textW, height: 17.0)
        self.artistLabel.frame = CGRect(x: textX, y: 26.0, width: textW, height: 15.0)

        // Thin progress line at bottom of collapsed 52pt pill
        self.miniProgressTrack.frame = CGRect(x: 20.0, y: cardH - 3.5, width: max(10.0, cardW - 40.0), height: 2.0)
        self.miniProgressTrack.alpha = GGSpring1D.smoothstep(0.55, 1.0, t)
        self.miniProgressFill.frame = CGRect(x: 0.0, y: 0.0, width: self.miniProgressTrack.bounds.width * self.scrubFraction, height: 2.0)

        // Expanded controls (scrub + transport + volume) tuck smoothly downward & fade out
        self.expandedControlsWrap.frame = CGRect(x: 0.0, y: 46.0 + 10.0 * t, width: cardW, height: Self.expandedHeight - 46.0)
        self.expandedControlsWrap.alpha = expandedAlpha
        self.expandedControlsWrap.isUserInteractionEnabled = t < 0.35

        let cPad: CGFloat = 14.0
        let trackW = max(40.0, cardW - cPad * 2.0)
        let scrubH: CGFloat = self.isScrubbing ? 8.0 : 5.0
        self.scrubTrackBg.frame = CGRect(x: cPad, y: 6.0 - (scrubH - 5.0) * 0.5, width: trackW, height: scrubH)
        self.scrubTrackBg.layer.cornerRadius = scrubH * 0.5
        self.scrubTrackFill.layer.cornerRadius = scrubH * 0.5
        self.scrubPanOverlay.frame = CGRect(x: cPad - 8.0, y: -4.0, width: trackW + 16.0, height: 28.0)
        self.updateScrubFill()

        self.elapsedLabel.frame = CGRect(x: cPad, y: 15.0, width: 60.0, height: 14.0)
        self.remainingLabel.frame = CGRect(x: cardW - cPad - 60.0, y: 15.0, width: 60.0, height: 14.0)

        // Transport row
        let tY: CGFloat = 31.0
        let centerW: CGFloat = 48.0
        let sideW: CGFloat = 44.0
        let tH: CGFloat = 36.0
        let gap: CGFloat = 30.0
        let cx = cardW * 0.5
        self.playPauseButton.frame = CGRect(x: cx - centerW * 0.5, y: tY, width: centerW, height: tH)
        self.prevButton.frame = CGRect(x: self.playPauseButton.frame.minX - gap - sideW, y: tY, width: sideW, height: tH)
        self.nextButton.frame = CGRect(x: self.playPauseButton.frame.maxX + gap, y: tY, width: sideW, height: tH)

        // Volume row
        let volY: CGFloat = 78.0
        self.volLowIcon.frame = CGRect(x: cPad, y: volY - 9.0, width: 16.0, height: 22.0)
        self.volHighIcon.frame = CGRect(x: cardW - cPad - 18.0, y: volY - 9.0, width: 18.0, height: 22.0)
        let volX = self.volLowIcon.frame.maxX + 8.0
        let volW = max(40.0, self.volHighIcon.frame.minX - 8.0 - volX)
        let volH: CGFloat = self.isDraggingVolume ? 8.0 : 5.0
        self.volTrackBg.frame = CGRect(x: volX, y: volY - (volH - 5.0) * 0.5, width: volW, height: volH)
        self.volTrackBg.layer.cornerRadius = volH * 0.5
        self.volTrackFill.layer.cornerRadius = volH * 0.5
        self.volPanOverlay.frame = CGRect(x: volX - 8.0, y: volY - 14.0, width: volW + 16.0, height: 32.0)
        self.updateVolumeFill(animated: false)

        CATransaction.commit()
    }

    private func refreshScrubUI() {
        let elapsed: Double
        if self.isScrubbing {
            elapsed = Double(self.scrubFraction) * self.currentDuration
        } else if self.isPlaying {
            elapsed = min(self.currentDuration, self.currentTimestamp + max(0.0, CACurrentMediaTime() - self.currentBaseTime))
        } else {
            elapsed = self.currentTimestamp
        }
        let frac: CGFloat = self.currentDuration > 0.0 ? max(0.0, min(1.0, CGFloat(elapsed / self.currentDuration))) : 0.0
        self.scrubFraction = frac
        self.elapsedLabel.text = Self.formatTime(elapsed)
        self.remainingLabel.text = "-\(Self.formatTime(max(0.0, self.currentDuration - elapsed)))"
        self.updateScrubFill()
    }

    private func updateScrubFill() {
        let w = self.scrubTrackBg.bounds.width
        let h = self.scrubTrackBg.bounds.height
        self.scrubTrackFill.frame = CGRect(x: 0.0, y: 0.0, width: max(0.0, w * self.scrubFraction), height: h)
        self.miniProgressFill.frame = CGRect(x: 0.0, y: 0.0, width: self.miniProgressTrack.bounds.width * self.scrubFraction, height: 2.0)
    }

    private func updateVolumeFill(animated: Bool) {
        let w = self.volTrackBg.bounds.width
        let h = self.volTrackBg.bounds.height
        let target = CGRect(x: 0.0, y: 0.0, width: max(0.0, w * self.volumeFraction), height: h)
        if animated {
            UIView.animate(withDuration: 0.12) {
                self.volTrackFill.frame = target
            }
        } else {
            self.volTrackFill.frame = target
        }
    }

    private func applySystemVolume(_ fraction: CGFloat) {
        let clamped = Float(max(0.0, min(1.0, fraction)))
        for subview in self.hiddenVolumeView.subviews {
            if let slider = subview as? UISlider {
                slider.value = clamped
                slider.sendActions(for: .touchUpInside)
                break
            }
        }
    }

    @objc private func cardTapped(_ recognizer: UITapGestureRecognizer) {
        guard self.isCollapsedTarget else {
            return
        }
        let loc = recognizer.location(in: self.contentClip)
        if self.miniPlayButton.frame.contains(loc) || self.miniNextButton.frame.contains(loc) {
            return
        }
        let feedback = UIImpactFeedbackGenerator(style: .light)
        feedback.impactOccurred()
        self.setCollapsed(false, animated: true)
    }

    @objc private func collapseButtonTapped() {
        let feedback = UIImpactFeedbackGenerator(style: .light)
        feedback.impactOccurred()
        self.setCollapsed(true, animated: true)
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === self.cardSwipeGesture, let pan = gestureRecognizer as? UIPanGestureRecognizer {
            let loc = pan.location(in: self.expandedControlsWrap)
            if !self.isCollapsedTarget && (self.scrubPanOverlay.frame.contains(loc) || self.volPanOverlay.frame.contains(loc)) {
                return false
            }
            let v = pan.velocity(in: self.contentClip)
            return abs(v.y) > abs(v.x)
        }
        return true
    }

    @objc private func handleCardSwipe(_ recognizer: UIPanGestureRecognizer) {
        guard recognizer.state == .ended else {
            return
        }
        let loc = recognizer.location(in: self.expandedControlsWrap)
        if !self.isCollapsedTarget && (self.scrubPanOverlay.frame.contains(loc) || self.volPanOverlay.frame.contains(loc)) {
            return
        }
        let v = recognizer.velocity(in: self.contentClip)
        let t = recognizer.translation(in: self.contentClip)
        guard abs(v.y) > abs(v.x) else {
            return
        }
        if !self.isCollapsedTarget && (t.y > 22.0 || v.y > 220.0) {
            self.setCollapsed(true, animated: true)
        } else if self.isCollapsedTarget && (t.y < -18.0 || v.y < -220.0) {
            self.setCollapsed(false, animated: true)
        }
    }

    @objc private func handleScrubTap(_ recognizer: UITapGestureRecognizer) {
        let x = recognizer.location(in: self.scrubTrackBg).x
        let frac = max(0.0, min(1.0, x / max(1.0, self.scrubTrackBg.bounds.width)))
        self.scrubFraction = frac
        self.refreshScrubUI()
        if self.currentDuration > 0.0 {
            self.context.sharedContext.mediaManager.playlistControl(.seek(Double(frac) * self.currentDuration), type: .music)
        }
    }

    @objc private func handleScrubPan(_ recognizer: UIPanGestureRecognizer) {
        let x = recognizer.location(in: self.scrubTrackBg).x
        let frac = max(0.0, min(1.0, x / max(1.0, self.scrubTrackBg.bounds.width)))
        switch recognizer.state {
        case .began:
            self.isScrubbing = true
            self.scrubFraction = frac
            self.applyCollapseProgress(self.collapseProgress)
            self.refreshScrubUI()
        case .changed:
            self.scrubFraction = frac
            self.refreshScrubUI()
        case .ended, .cancelled:
            self.isScrubbing = false
            if self.currentDuration > 0.0 {
                self.context.sharedContext.mediaManager.playlistControl(.seek(Double(frac) * self.currentDuration), type: .music)
            }
            self.applyCollapseProgress(self.collapseProgress)
        default:
            break
        }
    }

    @objc private func handleVolumeTap(_ recognizer: UITapGestureRecognizer) {
        let x = recognizer.location(in: self.volTrackBg).x
        self.volumeFraction = max(0.0, min(1.0, x / max(1.0, self.volTrackBg.bounds.width)))
        self.updateVolumeFill(animated: true)
        self.applySystemVolume(self.volumeFraction)
    }

    @objc private func handleVolumePan(_ recognizer: UIPanGestureRecognizer) {
        let x = recognizer.location(in: self.volTrackBg).x
        let frac = max(0.0, min(1.0, x / max(1.0, self.volTrackBg.bounds.width)))
        switch recognizer.state {
        case .began:
            self.isDraggingVolume = true
            self.volumeFraction = frac
            self.applyCollapseProgress(self.collapseProgress)
            self.applySystemVolume(frac)
        case .changed:
            self.volumeFraction = frac
            self.updateVolumeFill(animated: false)
            self.applySystemVolume(frac)
        case .ended, .cancelled:
            self.isDraggingVolume = false
            self.applySystemVolume(frac)
            self.applyCollapseProgress(self.collapseProgress)
        default:
            break
        }
    }

    @objc private func prevTapped() {
        let feedback = UIImpactFeedbackGenerator(style: .light)
        feedback.impactOccurred()
        self.context.sharedContext.mediaManager.playlistControl(.previous, type: .music)
    }

    @objc private func playPauseTapped() {
        let feedback = UIImpactFeedbackGenerator(style: .medium)
        feedback.impactOccurred()
        self.context.sharedContext.mediaManager.playlistControl(.playback(.togglePlayPause), type: .music)
    }

    @objc private func nextTapped() {
        let feedback = UIImpactFeedbackGenerator(style: .light)
        feedback.impactOccurred()
        self.context.sharedContext.mediaManager.playlistControl(.next, type: .music)
    }

    private func addSpringTouch(to button: UIButton) {
        button.addTarget(self, action: #selector(self.btnDown(_:)), for: [.touchDown, .touchDragEnter])
        button.addTarget(self, action: #selector(self.btnUp(_:)), for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
    }

    @objc private func btnDown(_ sender: UIButton) {
        UIView.animate(withDuration: 0.10, delay: 0.0, options: [.allowUserInteraction], animations: {
            sender.transform = CGAffineTransform(scaleX: 0.86, y: 0.86)
        })
    }

    @objc private func btnUp(_ sender: UIButton) {
        UIView.animate(withDuration: 0.30, delay: 0.0, usingSpringWithDamping: 0.64, initialSpringVelocity: 0.6, options: [.allowUserInteraction], animations: {
            sender.transform = .identity
        })
    }

    private static func formatTime(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let m = total / 60
        let s = total % 60
        return String(format: "%d:%02d", m, s)
    }
}

// MARK: - High-Performance Reused Apple Music Track Cell (Subtle Press Highlight + Zero Cover Flash + GPU Equalizer)

private final class GGAppleMusicTrackRowCell: UITableViewCell {
    static let reuseId = "GGAppleMusicTrackRowCell"

    private let highlightOverlay = UIView()
    private let coverContainer = UIView()
    private let coverPlaceholder = UIImageView()
    private let coverNode = TransformImageNode()
    private let playingOverlay = UIView()
    private let eqBars: [UIView] = [UIView(), UIView(), UIView(), UIView()]

    private let titleLabel = UILabel()
    private let offlineIcon = UIImageView()
    private let subtitleLabel = UILabel()
    private let moreButton = UIButton(type: .system)

    private var boundFileId: Int64?
    private var isAnimatingEq: Bool = false

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        self.backgroundColor = .clear
        self.contentView.backgroundColor = .clear
        self.selectionStyle = .none

        self.highlightOverlay.layer.cornerRadius = 12.0
        self.highlightOverlay.layer.cornerCurve = .continuous
        self.highlightOverlay.alpha = 0.0
        self.highlightOverlay.isUserInteractionEnabled = false
        self.contentView.addSubview(self.highlightOverlay)

        self.coverContainer.layer.cornerRadius = 8.0
        self.coverContainer.layer.cornerCurve = .continuous
        self.coverContainer.clipsToBounds = true
        self.contentView.addSubview(self.coverContainer)

        let noteCfg = UIImage.SymbolConfiguration(pointSize: 18.0, weight: .semibold)
        self.coverPlaceholder.image = UIImage(systemName: "music.note", withConfiguration: noteCfg)
        self.coverPlaceholder.contentMode = .center
        self.coverContainer.addSubview(self.coverPlaceholder)

        self.coverNode.clipsToBounds = true
        self.coverNode.cornerRadius = 8.0
        self.coverContainer.addSubview(self.coverNode.view)

        self.playingOverlay.backgroundColor = UIColor(white: 0.0, alpha: 0.42)
        self.playingOverlay.alpha = 0.0
        self.playingOverlay.isUserInteractionEnabled = false
        self.coverContainer.addSubview(self.playingOverlay)

        for bar in self.eqBars {
            bar.backgroundColor = .white
            bar.layer.cornerRadius = 1.5
            bar.layer.anchorPoint = CGPoint(x: 0.5, y: 1.0)
            self.playingOverlay.addSubview(bar)
        }

        self.titleLabel.font = UIFont.systemFont(ofSize: 16.0, weight: .medium)
        self.titleLabel.lineBreakMode = .byTruncatingTail
        self.contentView.addSubview(self.titleLabel)

        let dlCfg = UIImage.SymbolConfiguration(pointSize: 12.0, weight: .semibold)
        self.offlineIcon.image = UIImage(systemName: "arrow.down.circle.fill", withConfiguration: dlCfg)
        self.offlineIcon.contentMode = .scaleAspectFit
        self.offlineIcon.isHidden = true
        self.contentView.addSubview(self.offlineIcon)

        self.subtitleLabel.font = UIFont.systemFont(ofSize: 13.5, weight: .regular)
        self.subtitleLabel.lineBreakMode = .byTruncatingTail
        self.contentView.addSubview(self.subtitleLabel)

        let dotsCfg = UIImage.SymbolConfiguration(pointSize: 15.0, weight: .semibold)
        self.moreButton.setImage(UIImage(systemName: "ellipsis", withConfiguration: dotsCfg), for: .normal)
        self.moreButton.showsMenuAsPrimaryAction = true
        self.contentView.addSubview(self.moreButton)
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        self.stopEqualizerAnimations()
        self.playingOverlay.alpha = 0.0
        self.highlightOverlay.alpha = 0.0
        self.contentView.transform = .identity
    }

    /// Refined, subtle Apple Music tap highlight (never harsh or bright!).
    override func setHighlighted(_ highlighted: Bool, animated: Bool) {
        super.setHighlighted(highlighted, animated: animated)
        let targetAlpha: CGFloat = highlighted ? 1.0 : 0.0
        let targetTransform: CGAffineTransform = highlighted ? CGAffineTransform(scaleX: 0.988, y: 0.988) : .identity
        let duration: TimeInterval = highlighted ? 0.11 : 0.24
        if animated {
            UIView.animate(withDuration: duration, delay: 0.0, options: [.allowUserInteraction, .beginFromCurrentState, .curveEaseOut], animations: {
                self.highlightOverlay.alpha = targetAlpha
                self.contentView.transform = targetTransform
            })
        } else {
            self.highlightOverlay.alpha = targetAlpha
            self.contentView.transform = targetTransform
        }
    }

    func configure(
        context: AccountContext,
        fileReference: FileMediaReference,
        file: TelegramMediaFile,
        isActive: Bool,
        isPlaying: Bool,
        isOffline: Bool,
        accentColor: UIColor,
        theme: PresentationTheme,
        menu: UIMenu
    ) {
        let isDark = theme.overallDarkAppearance
        let primary = isDark ? UIColor.white : UIColor(rgb: 0x111318)
        let secondary = isDark ? UIColor(white: 1.0, alpha: 0.58) : UIColor(white: 0.0, alpha: 0.52)

        self.highlightOverlay.backgroundColor = isDark ? UIColor(white: 1.0, alpha: 0.045) : UIColor(white: 0.0, alpha: 0.035)

        self.coverContainer.backgroundColor = isDark ? UIColor(white: 1.0, alpha: 0.09) : UIColor(white: 0.0, alpha: 0.06)
        self.coverContainer.layer.borderWidth = 0.5
        self.coverContainer.layer.borderColor = (isDark ? UIColor(white: 1.0, alpha: 0.12) : UIColor(white: 0.0, alpha: 0.08)).cgColor
        self.coverPlaceholder.tintColor = secondary

        let meta = GGOfflineMusicStore.extractMetadata(file)
        self.titleLabel.text = meta.title

        let dur = GGOfflineMusicStore.formattedDuration(meta.duration)
        self.subtitleLabel.text = meta.duration > 0 ? "\(meta.artist), \(dur)" : meta.artist
        self.subtitleLabel.textColor = secondary

        self.offlineIcon.isHidden = !isOffline
        self.offlineIcon.tintColor = accentColor.withAlphaComponent(0.92)

        self.moreButton.tintColor = secondary
        self.moreButton.menu = menu

        self.updatePlaybackState(isActive: isActive, isPlaying: isPlaying, accentColor: accentColor, primaryColor: primary, animated: false)

        if self.boundFileId != file.fileId.id {
            self.boundFileId = file.fileId.id
            let art = SharedMediaPlaybackAlbumArt(
                thumbnailResource: ExternalMusicAlbumArtResource(file: fileReference, title: meta.title, performer: meta.artist, isThumbnail: true),
                fullSizeResource: ExternalMusicAlbumArtResource(file: fileReference, title: meta.title, performer: meta.artist, isThumbnail: false)
            )
            self.coverNode.setSignal(playerAlbumArt(
                engine: context.engine,
                fileReference: fileReference,
                albumArt: art,
                thumbnail: true,
                emptyColor: .clear,
                drawPlaceholderWhenEmpty: false
            ))
        }
        self.setNeedsLayout()
    }

    func updateOfflineState(isOffline: Bool, accentColor: UIColor, menu: UIMenu) {
        self.offlineIcon.isHidden = !isOffline
        self.offlineIcon.tintColor = accentColor.withAlphaComponent(0.92)
        self.moreButton.menu = menu
        self.setNeedsLayout()
    }

    func updatePlaybackState(isActive: Bool, isPlaying: Bool, accentColor: UIColor, primaryColor: UIColor, animated: Bool) {
        self.titleLabel.textColor = isActive ? accentColor : primaryColor

        let showEqualizer = isActive && isPlaying
        if showEqualizer {
            self.startEqualizerAnimationsIfNeeded()
            if animated {
                UIView.animate(withDuration: 0.22, delay: 0.0, options: [.curveEaseOut, .beginFromCurrentState], animations: {
                    self.playingOverlay.alpha = 1.0
                })
            } else {
                self.playingOverlay.alpha = 1.0
            }
        } else {
            if animated && self.playingOverlay.alpha > 0.01 {
                UIView.animate(withDuration: 0.28, delay: 0.0, options: [.curveEaseOut, .beginFromCurrentState], animations: {
                    self.playingOverlay.alpha = 0.0
                }, completion: { [weak self] finished in
                    if finished && self?.playingOverlay.alpha == 0.0 {
                        self?.stopEqualizerAnimations()
                    }
                })
            } else {
                self.playingOverlay.alpha = 0.0
                self.stopEqualizerAnimations()
            }
        }
    }

    private func startEqualizerAnimationsIfNeeded() {
        guard !self.isAnimatingEq else {
            return
        }
        self.isAnimatingEq = true
        let patterns: [[CGFloat]] = [
            [0.24, 0.88, 0.42, 0.96, 0.30, 0.72, 0.24],
            [0.62, 0.26, 0.98, 0.48, 0.85, 0.32, 0.62],
            [0.35, 0.94, 0.55, 0.25, 0.90, 0.44, 0.35],
            [0.76, 0.34, 0.68, 0.92, 0.28, 0.82, 0.76]
        ]
        let durations: [Double] = [1.05, 0.92, 1.18, 0.98]
        for (idx, bar) in self.eqBars.enumerated() {
            let anim = CAKeyframeAnimation(keyPath: "transform.scale.y")
            anim.values = patterns[idx]
            anim.duration = durations[idx]
            anim.repeatCount = .infinity
            anim.calculationMode = .cubic
            anim.isRemovedOnCompletion = false
            bar.layer.add(anim, forKey: "ggEq")
        }
    }

    private func stopEqualizerAnimations() {
        self.isAnimatingEq = false
        for bar in self.eqBars {
            bar.layer.removeAnimation(forKey: "ggEq")
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = self.contentView.bounds.width
        let h = self.contentView.bounds.height
        self.highlightOverlay.frame = CGRect(x: 8.0, y: 2.0, width: max(0.0, w - 16.0), height: max(0.0, h - 4.0))

        let side: CGFloat = 48.0
        self.coverContainer.frame = CGRect(x: 16.0, y: floor((h - side) * 0.5), width: side, height: side)
        self.coverPlaceholder.frame = self.coverContainer.bounds
        self.playingOverlay.frame = self.coverContainer.bounds

        if self.coverNode.frame.size != self.coverContainer.bounds.size {
            self.coverNode.frame = self.coverContainer.bounds
            let apply = self.coverNode.asyncLayout()(TransformImageArguments(
                corners: ImageCorners(radius: 8.0),
                imageSize: self.coverContainer.bounds.size,
                boundingSize: self.coverContainer.bounds.size,
                intrinsicInsets: .zero
            ))
            apply()
        }

        let barW: CGFloat = 3.0
        let barH: CGFloat = 17.0
        let barGap: CGFloat = 2.5
        let totalBarsW = barW * 4.0 + barGap * 3.0
        let barStartX = floor((side - totalBarsW) * 0.5)
        let barBottomY = floor((side + barH) * 0.5)
        for (idx, bar) in self.eqBars.enumerated() {
            bar.bounds = CGRect(x: 0.0, y: 0.0, width: barW, height: barH)
            bar.layer.position = CGPoint(x: barStartX + CGFloat(idx) * (barW + barGap) + barW * 0.5, y: barBottomY)
        }

        self.moreButton.frame = CGRect(x: w - 44.0, y: 0.0, width: 38.0, height: h)

        let textX = self.coverContainer.frame.maxX + 12.0
        let textW = max(60.0, self.moreButton.frame.minX - textX - 4.0)
        self.titleLabel.frame = CGRect(x: textX, y: 12.0, width: textW, height: 21.0)

        let subY = self.titleLabel.frame.maxY + 3.0
        if !self.offlineIcon.isHidden {
            self.offlineIcon.frame = CGRect(x: textX, y: subY + 2.0, width: 14.0, height: 14.0)
            self.subtitleLabel.frame = CGRect(x: self.offlineIcon.frame.maxX + 5.0, y: subY, width: max(40.0, textW - 19.0), height: 18.0)
        } else {
            self.subtitleLabel.frame = CGRect(x: textX, y: subY, width: textW, height: 18.0)
        }
    }
}
