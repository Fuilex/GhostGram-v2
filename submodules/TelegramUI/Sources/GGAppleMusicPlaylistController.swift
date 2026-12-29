import Foundation
import UIKit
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

/// Full-screen Apple Music style Playlist controller (Beta).
/// - Uses the real GhostGram Dock Bar + real GGDockMiniPlayerOverlay when embedded on root (zero fake dock bar).
/// - Supports Profile Saved Music playlists (other users' hero avatar & your own playlist) AND Chat/Channel/Saved Messages playlists.
/// - Chat playlists with a person show two avatars side-by-side + "Chat Playlist" title + Liquid Glass search & sort.
/// - Loads ALL tracks with automatic pagination (no 120-track cap).
/// - Zero cover art flashing on track switch + GPU-offloaded equalizer that smoothly fades out on pause.
final class GGAppleMusicPlaylistController: ViewController, OverlayAudioPlayerController, UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate {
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

    private let context: AccountContext
    private let peerId: EnginePeer.Id
    private let savedMusicContext: ProfileSavedMusicContext?
    private let chatLocationSource: ChatLocation?
    private let initialOrder: MusicPlaybackSettingsOrder
    private weak var parentNav: NavigationController?

    /// Set by TelegramRootController when embedded inside the real TabBarController.
    var embeddedDismissHandler: ((Bool) -> Void)?

    private var presentationData: PresentationData
    private var presentationDataDisposable: Disposable?
    private var accentColorDisposable: Disposable?
    private var followGlassDisposable: Disposable?
    private var savedPlaylistsObserver: NSObjectProtocol?
    private var savedMusicDisposable: Disposable?
    private var chatMusicDisposable: Disposable?
    private var peerDisposable: Disposable?
    private var ownPeerDisposable: Disposable?
    private var heroImageDisposable: Disposable?
    private var mediaStateDisposable: Disposable?
    private var offlineObserver: NSObjectProtocol?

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

    override var navigationPresentation: ViewControllerNavigationPresentation {
        get { return .default }
        set { }
    }

    // MARK: - Views

    private let tableView = UITableView(frame: .zero, style: .plain)
    private let headerHost = UIView()

    // Hero background (for other users' profile playlists & channels/groups)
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

    // Liquid Glass Search + Sort bar (shown in own playlist & chat playlists)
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

    // Progressive Apple Music feathered top blur + floating 44pt Liquid Glass buttons
    private let topBlurHost = UIView()
    private let topBlurEffectView = UIVisualEffectView(effect: nil)
    private let topBlurTintLayer = CAGradientLayer()
    private let topBlurMaskLayer = CAGradientLayer()
    private let stickyTitleLabel = UILabel()

    private let topGlassContainer = GlassBackgroundContainerView(spacing: 8.0)
    private let backGlassView = GlassBackgroundView()
    private let backNativeGlass = UIVisualEffectView(effect: nil)
    private let backButton = UIButton(type: .system)
    private let addGlassView = GlassBackgroundView()
    private let addNativeGlass = UIVisualEffectView(effect: nil)
    private let addButton = UIButton(type: .system)
    private let moreGlassView = GlassBackgroundView()
    private let moreNativeGlass = UIVisualEffectView(effect: nil)
    private let moreButton = UIButton(type: .system)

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
            return self.presentationData.theme.overallDarkAppearance ? UIColor(rgb: 0x0E0E12) : .white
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
        self.statusBar.statusBarStyle = .White
        self.ready.set(.single(true))
    }

    required init(coder aDecoder: NSCoder) {
        preconditionFailure()
    }

    deinit {
        self.presentationDataDisposable?.dispose()
        self.accentColorDisposable?.dispose()
        self.followGlassDisposable?.dispose()
        self.savedMusicDisposable?.dispose()
        self.chatMusicDisposable?.dispose()
        self.peerDisposable?.dispose()
        self.ownPeerDisposable?.dispose()
        self.heroImageDisposable?.dispose()
        self.mediaStateDisposable?.dispose()
        if let observer = self.offlineObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = self.savedPlaylistsObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if self.embeddedDismissHandler == nil, let rootNav = self.navigationController as? TelegramRootController {
            rootNav.attachFloatingDockForPushedPlaylist(self)
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if self.embeddedDismissHandler == nil, let rootNav = self.navigationController as? TelegramRootController {
            rootNav.detachFloatingDockForPushedPlaylist(self)
        }
    }

    // MARK: - View Setup

    override func loadDisplayNode() {
        self.displayNode = ASDisplayNode()
        let root = self.displayNode.view
        root.clipsToBounds = true

        self.tableView.dataSource = self
        self.tableView.delegate = self
        self.tableView.register(GGAppleMusicTrackRowCell.self, forCellReuseIdentifier: GGAppleMusicTrackRowCell.reuseId)
        self.tableView.rowHeight = 64.0
        self.tableView.separatorStyle = .singleLine
        self.tableView.separatorInset = UIEdgeInsets(top: 0.0, left: 76.0, bottom: 0.0, right: 16.0)
        self.tableView.contentInsetAdjustmentBehavior = .never
        self.tableView.keyboardDismissMode = .onDrag
        self.tableView.showsVerticalScrollIndicator = true
        root.addSubview(self.tableView)

        self.setupHeaderViews()
        self.setupTopBarViews(in: root)

        // Interactive left-edge swipe back when embedded inside real TabBarController
        let edgePan = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(self.handleEdgeBackPan(_:)))
        edgePan.edges = .left
        root.addGestureRecognizer(edgePan)

        self.bindSignals()
        self.applyTheme()
        self.displayNodeDidLoad()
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

        self.titleLabel.font = UIFont.systemFont(ofSize: 26.0, weight: .bold)
        self.titleLabel.textAlignment = .center
        self.titleLabel.numberOfLines = 2
        self.headerHost.addSubview(self.titleLabel)

        self.subtitleLabel.font = UIFont.systemFont(ofSize: 15.5, weight: .medium)
        self.subtitleLabel.textAlignment = .center
        self.headerHost.addSubview(self.subtitleLabel)

        self.metaLabel.font = UIFont.systemFont(ofSize: 13.0, weight: .regular)
        self.metaLabel.textAlignment = .center
        self.headerHost.addSubview(self.metaLabel)

        self.actionsGlassContainer.isUserInteractionEnabled = false
        self.headerHost.addSubview(self.actionsGlassContainer)
        self.actionsGlassContainer.contentView.addSubview(self.shuffleGlassView)
        self.actionsGlassContainer.contentView.addSubview(self.downloadGlassView)

        let iconCfg = UIImage.SymbolConfiguration(pointSize: 17.5, weight: .semibold)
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

        // Tactile primary Play / Pause pill button
        self.playButton.layer.cornerCurve = .continuous
        self.playButton.clipsToBounds = true
        self.playButton.addTarget(self, action: #selector(self.playButtonTouchDown), for: [.touchDown, .touchDragEnter])
        self.playButton.addTarget(self, action: #selector(self.playButtonTouchUp), for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
        self.playButton.addTarget(self, action: #selector(self.playAllTapped), for: .touchUpInside)
        self.headerHost.addSubview(self.playButton)
        self.updatePlayButtonAppearance(animated: false)
    }

    private func setupTopBarViews(in root: UIView) {
        // Smooth Apple Music progressive feathered blur header (no hard rectangular cutoff!)
        self.topBlurHost.alpha = 0.0
        self.topBlurHost.isUserInteractionEnabled = false
        root.addSubview(self.topBlurHost)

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
        root.addSubview(self.stickyTitleLabel)

        self.topGlassContainer.isUserInteractionEnabled = false
        root.addSubview(self.topGlassContainer)
        self.topGlassContainer.contentView.addSubview(self.backGlassView)
        if self.canAddTracks {
            self.topGlassContainer.contentView.addSubview(self.addGlassView)
        }
        self.topGlassContainer.contentView.addSubview(self.moreGlassView)

        // Native iOS 26 standard Liquid Glass circles (default when followAppGlassInPlaylist is OFF)
        for nativeView in [self.backNativeGlass, self.addNativeGlass, self.moreNativeGlass] {
            nativeView.isUserInteractionEnabled = false
            nativeView.clipsToBounds = true
            nativeView.layer.cornerRadius = 22.0
            root.addSubview(nativeView)
        }
        self.addNativeGlass.isHidden = !self.canAddTracks

        // Larger 44x44 Apple Music Liquid Glass buttons matching reference
        let navCfg = UIImage.SymbolConfiguration(pointSize: 18.5, weight: .semibold)
        self.backButton.setImage(UIImage(systemName: "chevron.left", withConfiguration: navCfg), for: .normal)
        self.backButton.addTarget(self, action: #selector(self.backTapped), for: .touchUpInside)
        self.addSpringTouch(to: self.backButton)
        root.addSubview(self.backButton)

        if self.canAddTracks {
            self.addButton.setImage(UIImage(systemName: "plus", withConfiguration: navCfg), for: .normal)
            self.addButton.addTarget(self, action: #selector(self.addTrackTapped), for: .touchUpInside)
            self.addSpringTouch(to: self.addButton)
            root.addSubview(self.addButton)
        }

        self.moreButton.setImage(UIImage(systemName: "ellipsis", withConfiguration: navCfg), for: .normal)
        self.moreButton.showsMenuAsPrimaryAction = true
        self.addSpringTouch(to: self.moreButton)
        root.addSubview(self.moreButton)
    }

    // MARK: - Signals & Unlimited Pagination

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

        self.followGlassDisposable = (GGPlaylistSettings.followAppGlassInPlaylist.signal
        |> deliverOnMainQueue).start(next: { [weak self] _ in
            self?.applyTheme()
        })

        self.savedPlaylistsObserver = NotificationCenter.default.addObserver(
            forName: GGSavedPlaylistsStore.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.rebuildMenus()
        }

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
                // Smooth incremental append when new page arrives in default order (zero cover flashing!)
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
            limit: 100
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
        // Update ONLY visible cells in-place — NEVER reloadData() so cover art never flashes!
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

    func scrollToCurrentTrack() {
        guard let idx = self.displayedEntries.firstIndex(where: { self.isEntryActive($0) }) else {
            return
        }
        self.tableView.scrollToRow(at: IndexPath(row: idx, section: 0), at: .middle, animated: true)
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
                self.singleAvatarNode.setPeer(context: self.context, theme: theme, peer: peer, displayDimensions: CGSize(width: 72.0, height: 72.0))
            }
        } else if self.isPrivateUserChatPlaylist {
            let title = self.isCyrillic ? "Плейлист чата" : "Chat Playlist"
            self.titleLabel.text = title
            self.stickyTitleLabel.text = title
            self.subtitleLabel.text = name
            if let me = self.ownPeer {
                self.dualLeftAvatarNode.setPeer(context: self.context, theme: theme, peer: me, displayDimensions: CGSize(width: 66.0, height: 66.0))
            }
            if let peer = self.peer {
                self.dualRightAvatarNode.setPeer(context: self.context, theme: theme, peer: peer, displayDimensions: CGSize(width: 66.0, height: 66.0))
            }
        } else if self.isChatPlaylist {
            let title = name.isEmpty ? (self.isCyrillic ? "Плейлист чата" : "Chat Playlist") : name
            self.titleLabel.text = title
            self.stickyTitleLabel.text = title
            self.subtitleLabel.text = self.isCyrillic ? "Плейлист чата" : "Chat Playlist"
            if let peer = self.peer {
                self.singleAvatarNode.setPeer(context: self.context, theme: theme, peer: peer, displayDimensions: CGSize(width: 72.0, height: 72.0))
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
        let iconCfg = UIImage.SymbolConfiguration(pointSize: 17.5, weight: .semibold)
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
        if !self.isOwnPlaylist || self.isChatPlaylist {
            let kind = self.isChatPlaylist ? "chat" : "savedMusic"
            let savedId = GGSavedPlaylistRecord.makeId(kind: kind, peerId: self.peerId.toInt64())
            let alreadySaved = GGSavedPlaylistsStore.shared.isSaved(id: savedId)
            let saveAction = UIAction(
                title: alreadySaved
                    ? (self.isCyrillic ? "Убрать из плейлистов" : "Remove from Playlists")
                    : (self.isCyrillic ? "Сохранить плейлист" : "Save Playlist"),
                image: UIImage(systemName: alreadySaved ? "bookmark.fill" : "bookmark"),
                attributes: alreadySaved ? .destructive : []
            ) { [weak self] _ in
                self?.toggleSavePlaylist()
            }
            moreChildren.insert(saveAction, at: 0)
        }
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

        self.statusBar.statusBarStyle = isDark ? .White : .Black
        self.displayNode.backgroundColor = bg
        self.tableView.backgroundColor = bg
        self.tableView.separatorColor = isDark ? UIColor(white: 1.0, alpha: 0.10) : UIColor(white: 0.0, alpha: 0.08)

        self.heroBottomFade.colors = [
            bg.withAlphaComponent(0.0).cgColor,
            bg.withAlphaComponent(0.55).cgColor,
            bg.withAlphaComponent(0.95).cgColor,
            bg.cgColor
        ]

        // Accent rings around own avatar & dual chat avatars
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

        // Smooth progressive dark/adaptive Apple Music header blur
        self.topBlurEffectView.effect = UIBlurEffect(style: isDark ? .systemUltraThinMaterialDark : .systemUltraThinMaterialLight)
        self.topBlurTintLayer.colors = [
            bg.withAlphaComponent(isDark ? 0.86 : 0.90).cgColor,
            bg.withAlphaComponent(isDark ? 0.58 : 0.65).cgColor,
            bg.withAlphaComponent(0.0).cgColor
        ]
        self.stickyTitleLabel.textColor = primary

        let topTint: UIColor = self.usesHeroImageLayout ? .white : primary
        self.backButton.tintColor = topTint
        self.addButton.tintColor = topTint
        self.moreButton.tintColor = topTint

        // In chat playlists & own playlist: ALWAYS use mod's Liquid Glass settings.
        // In hero-photo playlists: native iOS 26 Liquid Glass by default unless followAppGlassInPlaylist is enabled.
        let useModGlass = !self.usesHeroImageLayout || GGPlaylistSettings.followAppGlassInPlaylist.value
        self.topGlassContainer.isHidden = !useModGlass
        for nativeView in [self.backNativeGlass, self.moreNativeGlass] {
            nativeView.isHidden = useModGlass
            if !useModGlass {
                if #available(iOS 26.0, *) {
                    let g = UIGlassEffect(style: .regular)
                    g.isInteractive = true
                    nativeView.effect = g
                } else {
                    nativeView.effect = UIBlurEffect(style: (self.usesHeroImageLayout || isDark) ? .systemUltraThinMaterialDark : .systemUltraThinMaterialLight)
                }
            }
        }
        self.addNativeGlass.isHidden = useModGlass || !self.canAddTracks
        if !useModGlass && self.canAddTracks {
            if #available(iOS 26.0, *) {
                let g = UIGlassEffect(style: .regular)
                g.isInteractive = true
                self.addNativeGlass.effect = g
            } else {
                self.addNativeGlass.effect = UIBlurEffect(style: isDark ? .systemUltraThinMaterialDark : .systemUltraThinMaterialLight)
            }
        }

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

    private func updateLayout(_ layout: ContainerViewLayout) {
        let w = layout.size.width
        let h = layout.size.height
        let topSafe = max(layout.statusBarHeight ?? 0.0, layout.safeInsets.top)
        let bottomSafe = max(layout.intrinsicInsets.bottom, layout.safeInsets.bottom)
        let isDark = self.presentationData.theme.overallDarkAppearance

        // Extra bottom inset so tracks scroll cleanly above the REAL GhostGram dock bar + mini-player
        let extraBottom: CGFloat = 142.0
        self.tableView.frame = CGRect(x: 0.0, y: 0.0, width: w, height: h)
        self.tableView.contentInset = UIEdgeInsets(top: 0.0, left: 0.0, bottom: bottomSafe + extraBottom, right: 0.0)
        self.tableView.verticalScrollIndicatorInsets = UIEdgeInsets(top: topSafe + 60.0, left: 0.0, bottom: bottomSafe + extraBottom - 8.0, right: 0.0)

        // Progressive Top Blur Header + Larger 44x44 Liquid Glass Buttons
        let btnSide: CGFloat = 44.0
        let btnY = topSafe + 6.0
        let sidePad: CGFloat = 16.0
        let blurH = btnY + btnSide + 30.0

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
        self.backNativeGlass.frame = backFrame
        self.backNativeGlass.layer.cornerRadius = btnSide * 0.5
        self.backButton.frame = backFrame

        let moreFrame = CGRect(x: w - sidePad - btnSide, y: btnY, width: btnSide, height: btnSide)
        self.moreGlassView.frame = moreFrame
        self.moreGlassView.update(size: moreFrame.size, cornerRadius: btnSide * 0.5, isDark: glassIsDark, tintColor: .init(kind: .panel), isInteractive: true, transition: .immediate)
        self.moreNativeGlass.frame = moreFrame
        self.moreNativeGlass.layer.cornerRadius = btnSide * 0.5
        self.moreButton.frame = moreFrame

        if self.canAddTracks {
            let addFrame = CGRect(x: moreFrame.minX - 10.0 - btnSide, y: btnY, width: btnSide, height: btnSide)
            self.addGlassView.frame = addFrame
            self.addGlassView.update(size: addFrame.size, cornerRadius: btnSide * 0.5, isDark: isDark, tintColor: .init(kind: .panel), isInteractive: true, transition: .immediate)
            self.addNativeGlass.frame = addFrame
            self.addNativeGlass.layer.cornerRadius = btnSide * 0.5
            self.addButton.frame = addFrame
        }

        let titleMinX = backFrame.maxX + 12.0
        let titleMaxX = (self.canAddTracks ? self.addButton.frame.minX : moreFrame.minX) - 12.0
        self.stickyTitleLabel.frame = CGRect(x: titleMinX, y: btnY, width: max(60.0, titleMaxX - titleMinX), height: btnSide)

        // Header Layout
        let headerHeight: CGFloat
        if self.usesHeroImageLayout {
            let heroH: CGFloat = 336.0
            self.heroFallbackGradient.frame = CGRect(x: 0.0, y: 0.0, width: w, height: heroH)
            self.heroImageView.frame = CGRect(x: 0.0, y: 0.0, width: w, height: heroH)
            self.heroBottomFade.frame = CGRect(x: 0.0, y: heroH * 0.34, width: w, height: heroH * 0.68)

            let titleTop = heroH - 72.0
            self.titleLabel.frame = CGRect(x: 20.0, y: titleTop, width: w - 40.0, height: 34.0)
            self.subtitleLabel.frame = CGRect(x: 20.0, y: self.titleLabel.frame.maxY + 3.0, width: w - 40.0, height: 20.0)
            self.metaLabel.frame = CGRect(x: 20.0, y: self.subtitleLabel.frame.maxY + 3.0, width: w - 40.0, height: 18.0)

            let actionsY = self.metaLabel.frame.maxY + 18.0
            self.layoutActionButtons(width: w, y: actionsY, isDark: isDark)
            headerHeight = actionsY + 50.0 + 18.0
        } else {
            let searchY = btnY + btnSide + 14.0
            let barH: CGFloat = 42.0
            let sortW: CGFloat = 78.0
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

            let avatarTop = searchFrame.maxY + 20.0
            let avatarBottom: CGFloat
            if self.isPrivateUserChatPlaylist {
                // Two avatars side-by-side, each framed in a crisp accent-colored ring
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
                // Single avatar framed in a crisp accent-colored ring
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

            self.titleLabel.frame = CGRect(x: 20.0, y: avatarBottom + 12.0, width: w - 40.0, height: 32.0)
            if let sub = self.subtitleLabel.text, !sub.isEmpty {
                self.subtitleLabel.frame = CGRect(x: 20.0, y: self.titleLabel.frame.maxY + 2.0, width: w - 40.0, height: 20.0)
                self.metaLabel.frame = CGRect(x: 20.0, y: self.subtitleLabel.frame.maxY + 3.0, width: w - 40.0, height: 18.0)
            } else {
                self.subtitleLabel.frame = .zero
                self.metaLabel.frame = CGRect(x: 20.0, y: self.titleLabel.frame.maxY + 3.0, width: w - 40.0, height: 18.0)
            }

            let actionsY = self.metaLabel.frame.maxY + 18.0
            self.layoutActionButtons(width: w, y: actionsY, isDark: isDark)
            headerHeight = actionsY + 50.0 + 18.0
        }

        if abs(self.headerHost.frame.height - headerHeight) > 0.5 || abs(self.headerHost.frame.width - w) > 0.5 {
            self.headerHost.frame = CGRect(x: 0.0, y: 0.0, width: w, height: headerHeight)
            self.tableView.tableHeaderView = self.headerHost
        }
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

    // MARK: - Actions & Tactile Animations

    private func addSpringTouch(to button: UIButton) {
        button.addTarget(self, action: #selector(self.springDown(_:)), for: [.touchDown, .touchDragEnter])
        button.addTarget(self, action: #selector(self.springUp(_:)), for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
    }

    @objc private func springDown(_ sender: UIButton) {
        UIView.animate(withDuration: 0.11, delay: 0.0, options: [.allowUserInteraction], animations: {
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

    @objc private func handleEdgeBackPan(_ recognizer: UIScreenEdgePanGestureRecognizer) {
        guard self.embeddedDismissHandler != nil else {
            return
        }
        let view = self.displayNode.view
        let width = max(1.0, view.bounds.width)
        let tx = max(0.0, recognizer.translation(in: view).x)
        let vx = recognizer.velocity(in: view).x
        let progress = max(0.0, min(1.0, tx / width))
        switch recognizer.state {
        case .changed:
            let scale = 1.0 - 0.04 * progress
            view.transform = CGAffineTransform(translationX: tx, y: 0.0).scaledBy(x: scale, y: scale)
            view.alpha = max(0.35, 1.0 - progress * 0.65)
        case .ended, .cancelled:
            if tx > width * 0.26 || vx > 420.0 {
                self.embeddedDismissHandler?(true)
            } else {
                let maxHz = view.window?.screen.maximumFramesPerSecond ?? UIScreen.main.maximumFramesPerSecond
                let peak = Float(max(60, min(120, maxHz)))
                let range = CAFrameRateRange(minimum: peak, maximum: peak, preferred: peak)
                let spring = CASpringAnimation(keyPath: "transform")
                spring.fromValue = NSValue(caTransform3D: view.layer.transform)
                spring.toValue = NSValue(caTransform3D: CATransform3DIdentity)
                spring.mass = 1.0
                spring.stiffness = 320.0
                spring.damping = 28.0
                spring.duration = spring.settlingDuration
                spring.preferredFrameRateRange = range
                view.layer.transform = CATransform3DIdentity
                view.layer.add(spring, forKey: "ggEdgeBackReset")
                view.alpha = 1.0
            }
        default:
            break
        }
    }

    @objc private func backTapped() {
        if let dismissEmbedded = self.embeddedDismissHandler {
            dismissEmbedded(true)
        } else if let nav = self.navigationController {
            nav.popViewController(animated: true)
        } else {
            self.dismiss()
        }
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
        guard let savedMusicContext = self.savedMusicContext, let nav = self.navigationController as? NavigationController ?? self.parentNav else {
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

    private func toggleSavePlaylist() {
        let kind = self.isChatPlaylist ? "chat" : "savedMusic"
        let id = GGSavedPlaylistRecord.makeId(kind: kind, peerId: self.peerId.toInt64())
        if GGSavedPlaylistsStore.shared.isSaved(id: id) {
            GGSavedPlaylistsStore.shared.remove(id: id)
            let msg = self.isCyrillic ? "Плейлист удален из сохраненных" : "Removed from Playlists"
            self.present(UndoOverlayController(presentationData: self.presentationData, content: .info(title: nil, text: msg, timeout: 2.0, customUndoText: nil), elevatedLayout: false, action: { _ in true }), in: .current)
        } else {
            let title = self.titleLabel.text ?? (self.isCyrillic ? "Плейлист" : "Playlist")
            let sub = self.subtitleLabel.text ?? ""
            let rec = GGSavedPlaylistRecord(
                id: id,
                kind: kind,
                peerId: self.peerId.toInt64(),
                title: title,
                subtitle: sub,
                trackCount: max(self.allEntries.count, Int(self.totalCount ?? 0))
            )
            GGSavedPlaylistsStore.shared.save(rec)
            let msg = self.isCyrillic ? "Плейлист сохранен в раздел Плейлисты" : "Saved to Playlists"
            self.present(UndoOverlayController(presentationData: self.presentationData, content: .succeed(text: msg, timeout: 2.2, customUndoText: nil), elevatedLayout: false, action: { _ in true }), in: .current)
        }
        self.rebuildMenus()
    }

    // MARK: - UIScrollViewDelegate (Stretchable Hero + Smooth Apple Music Progressive Blur)

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let offsetY = scrollView.contentOffset.y

        // 1. Stretchable full-bleed Hero Avatar on pull-down overscroll
        if self.usesHeroImageLayout {
            let baseH: CGFloat = 336.0
            if offsetY < 0.0 {
                let stretch = -offsetY
                self.heroImageView.frame = CGRect(x: 0.0, y: offsetY, width: scrollView.bounds.width, height: baseH + stretch)
                self.heroFallbackGradient.frame = self.heroImageView.frame
            } else {
                self.heroImageView.frame = CGRect(x: 0.0, y: 0.0, width: scrollView.bounds.width, height: baseH)
                self.heroFallbackGradient.frame = self.heroImageView.frame
            }
        }

        // 2. Smooth progressive feathered Apple Music blur & title glide reveal
        let blurStart: CGFloat = self.usesHeroImageLayout ? 150.0 : 88.0
        let blurSpan: CGFloat = 90.0
        let blurT = max(0.0, min(1.0, (offsetY - blurStart) / blurSpan))
        let smoothBlur = blurT * blurT * (3.0 - 2.0 * blurT)
        self.topBlurHost.alpha = smoothBlur

        let titleStart: CGFloat = self.usesHeroImageLayout ? 236.0 : 148.0
        let titleSpan: CGFloat = 46.0
        let titleT = max(0.0, min(1.0, (offsetY - titleStart) / titleSpan))
        let smoothTitle = titleT * titleT * (3.0 - 2.0 * titleT)
        self.stickyTitleLabel.alpha = smoothTitle
        self.stickyTitleLabel.transform = CGAffineTransform(translationX: 0.0, y: (1.0 - smoothTitle) * 6.0)

        // 3. Smooth on-demand pagination near bottom (prevents CPU spikes & cover flashing on huge playlists)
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
        tableView.deselectRow(at: indexPath, animated: true)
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
            self.backTapped()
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

// MARK: - High-Performance Reused Apple Music Track Cell (Zero Cover Flash + Smooth GPU Equalizer)

private final class GGAppleMusicTrackRowCell: UITableViewCell {
    static let reuseId = "GGAppleMusicTrackRowCell"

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

        if self.selectedBackgroundView == nil {
            let selectedBg = UIView()
            self.selectedBackgroundView = selectedBg
        }
        self.selectedBackgroundView?.backgroundColor = isDark ? UIColor(white: 1.0, alpha: 0.08) : UIColor(white: 0.0, alpha: 0.05)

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

        // Only bind artwork signal when this cell switches to a DIFFERENT track (eliminates cover flashing!)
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

    /// Lightweight in-place update when playback changes — never touches coverNode!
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
            // Smoothly fade out the equalizer when paused or stopped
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
        // Organic staggered multi-peak audio rhythms running purely on CoreAnimation render server (~0% CPU)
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
