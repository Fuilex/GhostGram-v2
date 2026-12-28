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
/// - Other users' playlists: full-bleed edge-to-edge hero avatar fading smoothly into background,
///   floating Liquid Glass `<` and `...` buttons, Apple Music Shuffle / Download All / Play actions.
/// - Your own playlist (`peerId == context.account.peerId`): clean Apple Music Library layout with
///   Liquid Glass Search bar + UIKit Liquid Glass Sort menu, centered avatar header, `+` Add button,
///   Shuffle / Play / Download All actions.
/// - Bottom Liquid Glass Mini-Player + Dock Bar stay visible inside the playlist and smoothly
///   collapse on downward scroll, matching Apple Music.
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

    private var presentationData: PresentationData
    private var presentationDataDisposable: Disposable?
    private var savedMusicDisposable: Disposable?
    private var chatMusicDisposable: Disposable?
    private var peerDisposable: Disposable?
    private var heroImageDisposable: Disposable?
    private var mediaStateDisposable: Disposable?
    private var offlineObserver: NSObjectProtocol?

    private var peer: EnginePeer?
    private var allEntries: [TrackEntry] = []
    private var displayedEntries: [TrackEntry] = []
    private var totalCount: Int32?
    private var canLoadMore: Bool = true
    private var sortMode: SortMode = .original
    private var searchQuery: String = ""

    private var currentPlayingFileId: Int64?
    private var currentPlayingMessageId: EngineMessage.Id?
    private var isCurrentlyPlaying: Bool = false
    private var currentPlaybackState: (Account, SharedMediaPlayerItemPlaybackState, MediaManagerPlayerType)?
    private var isDownloadingAll: Bool = false
    private var downloadProgress: CGFloat = 0.0

    // Always push full-screen so native iOS edge-swipe-back and dock bar work seamlessly.
    override var navigationPresentation: ViewControllerNavigationPresentation {
        get { return .default }
        set { }
    }

    // MARK: - Views

    private let tableView = UITableView(frame: .zero, style: .plain)
    private let headerHost = UIView()

    // Hero background (for other users' playlists)
    private let heroImageView = UIImageView()
    private let heroFallbackGradient = CAGradientLayer()
    private let heroBottomFade = CAGradientLayer()

    // Own playlist search + sort bar (for your own playlist)
    private let ownAvatarNode = AvatarNode(font: avatarPlaceholderFont(size: 24.0))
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
    private let playButton = UIButton(type: .system)

    // Sticky top navigation bar
    private let stickyBlurView = UIVisualEffectView(effect: nil)
    private let stickyTitleLabel = UILabel()
    private let topGlassContainer = GlassBackgroundContainerView(spacing: 8.0)
    private let backGlassView = GlassBackgroundView()
    private let backButton = UIButton(type: .system)
    private let addGlassView = GlassBackgroundView()
    private let addButton = UIButton(type: .system)
    private let moreGlassView = GlassBackgroundView()
    private let moreButton = UIButton(type: .system)

    // Embedded bottom Dock Bar + Floating Liquid Glass Mini-Player (stays visible in playlist!)
    private let bottomChromeHost = UIView()
    private let bottomGlassContainer = GlassBackgroundContainerView(spacing: 8.0)
    private let miniGlassView = GlassBackgroundView()
    private let miniHost = UIView()
    private let miniArtContainer = UIView()
    private let miniArtPlaceholder = UIImageView()
    private let miniArtNode = TransformImageNode()
    private let miniTitleLabel = UILabel()
    private let miniArtistLabel = UILabel()
    private let miniPlayButton = UIButton(type: .system)
    private let miniNextButton = UIButton(type: .system)
    private let miniProgressTrack = UIView()
    private let miniProgressFill = UIView()
    private var miniTrackKey: String?

    private let dockGlassView = GlassBackgroundView()
    private let dockHost = UIView()
    private var dockTabButtons: [UIButton] = []
    private var isDockCollapsed: Bool = false
    private var lastScrollOffsetY: CGFloat = 0.0

    private var lastLayout: ContainerViewLayout?
    private let appleAccent = UIColor(rgb: 0xFA2D48)

    private var isOwnPlaylist: Bool {
        return self.peerId == self.context.account.peerId
    }

    private var canAddTracks: Bool {
        return self.isOwnPlaylist && self.savedMusicContext != nil
    }

    private var isCyrillic: Bool {
        return GGStrings.Appearance.Profile.musicDisplay.unicodeScalars.contains(where: { (0x0400...0x04FF).contains($0.value) })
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
        self.savedMusicDisposable?.dispose()
        self.chatMusicDisposable?.dispose()
        self.peerDisposable?.dispose()
        self.heroImageDisposable?.dispose()
        self.mediaStateDisposable?.dispose()
        if let observer = self.offlineObserver {
            NotificationCenter.default.removeObserver(observer)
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
        self.tableView.separatorInset = UIEdgeInsets(top: 0.0, left: 74.0, bottom: 0.0, right: 16.0)
        self.tableView.contentInsetAdjustmentBehavior = .never
        self.tableView.keyboardDismissMode = .onDrag
        self.tableView.showsVerticalScrollIndicator = true
        root.addSubview(self.tableView)

        self.setupHeaderViews()
        self.setupTopBarViews(in: root)
        self.setupBottomDockAndMiniPlayer(in: root)

        self.bindSignals()
        self.applyTheme()
        self.displayNodeDidLoad()
    }

    private func setupHeaderViews() {
        self.headerHost.clipsToBounds = false

        if !self.isOwnPlaylist {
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

            self.headerHost.addSubview(self.ownAvatarNode.view)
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
        self.downloadRingLayer.strokeColor = self.appleAccent.cgColor
        self.downloadRingLayer.lineWidth = 2.5
        self.downloadRingLayer.lineCap = .round
        self.downloadRingLayer.strokeEnd = 0.0
        self.downloadButton.layer.addSublayer(self.downloadRingLayer)

        var playCfg = UIButton.Configuration.filled()
        playCfg.baseBackgroundColor = self.appleAccent
        playCfg.baseForegroundColor = .white
        playCfg.image = UIImage(systemName: "play.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15.0, weight: .semibold))
        playCfg.imagePadding = 8.0
        playCfg.cornerStyle = .capsule
        var playTitle = AttributedString(self.isCyrillic ? "Слушать" : "Play")
        playTitle.font = UIFont.systemFont(ofSize: 16.0, weight: .semibold)
        playCfg.attributedTitle = playTitle
        self.playButton.configuration = playCfg
        self.playButton.addTarget(self, action: #selector(self.playAllTapped), for: .touchUpInside)
        self.addSpringTouch(to: self.playButton)
        self.headerHost.addSubview(self.playButton)
    }

    private func setupTopBarViews(in root: UIView) {
        self.stickyBlurView.alpha = 0.0
        self.stickyBlurView.isUserInteractionEnabled = false
        root.addSubview(self.stickyBlurView)

        self.stickyTitleLabel.font = UIFont.systemFont(ofSize: 17.0, weight: .semibold)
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

        let navCfg = UIImage.SymbolConfiguration(pointSize: 16.5, weight: .semibold)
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

    private func setupBottomDockAndMiniPlayer(in root: UIView) {
        self.bottomChromeHost.backgroundColor = .clear
        root.addSubview(self.bottomChromeHost)

        self.bottomGlassContainer.isUserInteractionEnabled = false
        self.bottomChromeHost.addSubview(self.bottomGlassContainer)
        self.bottomGlassContainer.contentView.addSubview(self.miniGlassView)
        self.bottomGlassContainer.contentView.addSubview(self.dockGlassView)

        // Floating Liquid Glass Mini-Player foreground
        self.miniHost.clipsToBounds = true
        self.miniHost.layer.cornerCurve = .continuous
        let miniTap = UITapGestureRecognizer(target: self, action: #selector(self.miniPlayerTapped))
        self.miniHost.addGestureRecognizer(miniTap)
        self.bottomChromeHost.addSubview(self.miniHost)

        self.miniArtContainer.layer.cornerRadius = 8.0
        self.miniArtContainer.clipsToBounds = true
        self.miniHost.addSubview(self.miniArtContainer)

        let noteCfg = UIImage.SymbolConfiguration(pointSize: 14.0, weight: .semibold)
        self.miniArtPlaceholder.image = UIImage(systemName: "music.note", withConfiguration: noteCfg)
        self.miniArtPlaceholder.contentMode = .center
        self.miniArtContainer.addSubview(self.miniArtPlaceholder)

        self.miniArtNode.clipsToBounds = true
        self.miniArtNode.cornerRadius = 8.0
        self.miniArtContainer.addSubview(self.miniArtNode.view)

        self.miniTitleLabel.font = UIFont.systemFont(ofSize: 14.0, weight: .semibold)
        self.miniTitleLabel.lineBreakMode = .byTruncatingTail
        self.miniHost.addSubview(self.miniTitleLabel)

        self.miniArtistLabel.font = UIFont.systemFont(ofSize: 12.0, weight: .regular)
        self.miniArtistLabel.lineBreakMode = .byTruncatingTail
        self.miniHost.addSubview(self.miniArtistLabel)

        let ctrlCfg = UIImage.SymbolConfiguration(pointSize: 15.0, weight: .semibold)
        self.miniPlayButton.setImage(UIImage(systemName: "play.fill", withConfiguration: ctrlCfg), for: .normal)
        self.miniPlayButton.addTarget(self, action: #selector(self.miniPlayTapped), for: .touchUpInside)
        self.miniHost.addSubview(self.miniPlayButton)

        self.miniNextButton.setImage(UIImage(systemName: "forward.fill", withConfiguration: ctrlCfg), for: .normal)
        self.miniNextButton.addTarget(self, action: #selector(self.miniNextTapped), for: .touchUpInside)
        self.miniHost.addSubview(self.miniNextButton)

        self.miniProgressTrack.layer.cornerRadius = 1.0
        self.miniProgressTrack.clipsToBounds = true
        self.miniHost.addSubview(self.miniProgressTrack)
        self.miniProgressTrack.addSubview(self.miniProgressFill)

        // Dock Bar pill below mini-player
        self.bottomChromeHost.addSubview(self.dockHost)
        let tabDefs: [(String, String, Int)] = [
            ("person.2.fill", self.isCyrillic ? "Контакты" : "Contacts", 0),
            ("bubble.left.and.bubble.right.fill", self.isCyrillic ? "Чаты" : "Chats", 1),
            ("gearshape.fill", self.isCyrillic ? "Настройки" : "Settings", 2)
        ]
        for (sym, title, tag) in tabDefs {
            var cfg = UIButton.Configuration.plain()
            cfg.image = UIImage(systemName: sym, withConfiguration: UIImage.SymbolConfiguration(pointSize: 16.0, weight: .medium))
            cfg.imagePlacement = .top
            cfg.imagePadding = 2.0
            var attr = AttributedString(title)
            attr.font = UIFont.systemFont(ofSize: 10.0, weight: .medium)
            cfg.attributedTitle = attr
            let btn = UIButton(configuration: cfg)
            btn.tag = tag
            btn.addTarget(self, action: #selector(self.dockTabTapped(_:)), for: .touchUpInside)
            self.dockHost.addSubview(btn)
            self.dockTabButtons.append(btn)
        }
    }

    // MARK: - Signals & Data Binding

    private func bindSignals() {
        self.presentationDataDisposable = (self.context.sharedContext.presentationData
        |> deliverOnMainQueue).start(next: { [weak self] data in
            guard let self else {
                return
            }
            self.presentationData = data
            self.applyTheme()
        })

        self.peerDisposable = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: self.peerId))
        |> deliverOnMainQueue).start(next: { [weak self] peer in
            guard let self else {
                return
            }
            self.peer = peer
            self.updatePeerHeader()
        })

        if let savedMusicContext = self.savedMusicContext {
            self.savedMusicDisposable = (savedMusicContext.state
            |> deliverOnMainQueue).start(next: { [weak self] state in
                guard let self else {
                    return
                }
                self.allEntries = state.files.map { TrackEntry(file: $0, message: nil) }
                self.totalCount = state.count
                if case let .ready(more) = state.dataState {
                    self.canLoadMore = more
                } else {
                    self.canLoadMore = false
                }
                self.rebuildDisplayedFiles()
            })
        } else {
            self.canLoadMore = false
            let searchSignal = self.context.engine.messages.searchMessages(
                location: .peer(peerId: self.peerId, fromId: nil, tags: .music, reactions: nil, threadId: nil, minDate: nil, maxDate: nil),
                query: "",
                state: nil,
                limit: 120
            )
            self.chatMusicDisposable = (searchSignal
            |> deliverOnMainQueue).start(next: { [weak self] result, _ in
                guard let self else {
                    return
                }
                var entries: [TrackEntry] = []
                for msg in result.messages {
                    if let file = msg.media.compactMap({ $0 as? TelegramMediaFile }).first(where: { $0.isMusic }) ?? msg.media.compactMap({ $0 as? TelegramMediaFile }).first {
                        entries.append(TrackEntry(file: file, message: msg))
                    }
                }
                self.allEntries = entries
                self.totalCount = max(Int32(entries.count), result.totalCount)
                self.rebuildDisplayedFiles()
            })
        }

        self.mediaStateDisposable = (self.context.sharedContext.mediaManager.globalMediaPlayerState
        |> deliverOnMainQueue).start(next: { [weak self] value in
            guard let self else {
                return
            }
            if let (account, stateOrLoading, type) = value, case .music = type, case let .state(state) = stateOrLoading {
                self.currentPlaybackState = (account, state, type)
                self.applyMiniPlayerState(state)
            } else {
                self.currentPlaybackState = nil
                self.currentPlayingFileId = nil
                self.currentPlayingMessageId = nil
                self.isCurrentlyPlaying = false
                self.updateMiniPlayerVisibility()
                self.tableView.reloadData()
            }
        })

        self.offlineObserver = NotificationCenter.default.addObserver(
            forName: GGOfflineMusicStore.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.updateDownloadAllIcon()
            self?.tableView.reloadData()
        }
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
                self.ownAvatarNode.setPeer(context: self.context, theme: theme, peer: peer, displayDimensions: CGSize(width: 68.0, height: 68.0))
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

        let count = Int(self.totalCount ?? Int32(self.allEntries.count))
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
        self.updateDownloadAllIcon()
        self.rebuildMenus()
        self.tableView.reloadData()
    }

    private func updateDownloadAllIcon() {
        let iconCfg = UIImage.SymbolConfiguration(pointSize: 17.0, weight: .semibold)
        if self.isDownloadingAll {
            self.downloadButton.setImage(UIImage(systemName: "stop.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12.0, weight: .bold)), for: .normal)
            self.downloadButton.tintColor = self.appleAccent
            self.downloadRingLayer.isHidden = false
            self.downloadRingLayer.strokeEnd = max(0.05, self.downloadProgress)
        } else {
            self.downloadRingLayer.isHidden = true
            let allDownloaded = !self.allEntries.isEmpty && self.allEntries.allSatisfy { GGOfflineMusicStore.shared.isDownloaded(fileId: $0.file.fileId.id) }
            if allDownloaded {
                self.downloadButton.setImage(UIImage(systemName: "checkmark", withConfiguration: iconCfg), for: .normal)
                self.downloadButton.tintColor = self.appleAccent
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

        if self.isOwnPlaylist {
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
        let bg = isDark ? UIColor(rgb: 0x0B0B0E) : UIColor(rgb: 0xF7F7FA)
        let primary = isDark ? UIColor.white : UIColor(rgb: 0x111318)
        let secondary = isDark ? UIColor(white: 1.0, alpha: 0.62) : UIColor(white: 0.0, alpha: 0.54)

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

        self.titleLabel.textColor = primary
        self.subtitleLabel.textColor = secondary
        self.metaLabel.textColor = secondary

        self.shuffleButton.tintColor = self.appleAccent
        self.updateDownloadAllIcon()

        self.stickyBlurView.effect = UIBlurEffect(style: isDark ? .systemChromeMaterialDark : .systemChromeMaterialLight)
        self.stickyTitleLabel.textColor = primary

        let topTint: UIColor = self.isOwnPlaylist ? primary : .white
        self.backButton.tintColor = topTint
        self.addButton.tintColor = topTint
        self.moreButton.tintColor = topTint

        if self.isOwnPlaylist {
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

        // Bottom mini-player + dock theme
        self.miniArtContainer.backgroundColor = isDark ? UIColor(white: 1.0, alpha: 0.10) : UIColor(white: 0.0, alpha: 0.07)
        self.miniArtPlaceholder.tintColor = secondary
        self.miniTitleLabel.textColor = primary
        self.miniArtistLabel.textColor = secondary
        self.miniPlayButton.tintColor = primary
        self.miniNextButton.tintColor = primary
        self.miniProgressTrack.backgroundColor = primary.withAlphaComponent(0.14)
        self.miniProgressFill.backgroundColor = self.appleAccent

        for btn in self.dockTabButtons {
            btn.tintColor = primary.withAlphaComponent(0.84)
        }

        self.tableView.reloadData()
        if let layout = self.lastLayout {
            self.updateLayout(layout)
        }
    }

    private func applyMiniPlayerState(_ state: SharedMediaPlayerItemPlaybackState) {
        var title = self.presentationData.strings.MediaPlayer_UnknownTrack
        var artist = self.presentationData.strings.MediaPlayer_UnknownArtist
        var albumArt: SharedMediaPlaybackAlbumArt?
        if let displayData = state.item.displayData, case let .music(t, p, art, _, _) = displayData {
            if let t, !t.isEmpty { title = t }
            if let p, !p.isEmpty { artist = p }
            albumArt = art
        }
        self.miniTitleLabel.text = title
        self.miniArtistLabel.text = artist

        let playing: Bool
        switch state.status.status {
        case .playing:
            playing = true
        case let .buffering(_, whilePlaying, _, _):
            playing = whilePlaying
        case .paused:
            playing = false
        }
        self.isCurrentlyPlaying = playing
        let ctrlCfg = UIImage.SymbolConfiguration(pointSize: 15.0, weight: .semibold)
        self.miniPlayButton.setImage(UIImage(systemName: playing ? "pause.fill" : "play.fill", withConfiguration: ctrlCfg), for: .normal)

        var activeId: Int64?
        var activeMsgId: EngineMessage.Id?
        if let itemId = state.item.id as? PeerMessagesMediaPlaylistItemId {
            activeMsgId = itemId.messageId
            if let match = self.allEntries.first(where: { $0.message?.id == itemId.messageId || Int32(clamping: $0.file.fileId.id % Int64(Int32.max)) == itemId.messageId.id }) {
                activeId = match.file.fileId.id
            }
        }
        if activeId != self.currentPlayingFileId || activeMsgId != self.currentPlayingMessageId {
            self.currentPlayingFileId = activeId
            self.currentPlayingMessageId = activeMsgId
            self.tableView.reloadData()
        }

        let key = "\(String(describing: state.item.id))|\(String(describing: albumArt?.fullSizeResource.file))"
        if key != self.miniTrackKey {
            self.miniTrackKey = key
            self.miniArtNode.setSignal(playerAlbumArt(
                engine: self.context.engine,
                fileReference: albumArt?.fullSizeResource.file,
                albumArt: albumArt,
                thumbnail: true,
                emptyColor: .clear,
                drawPlaceholderWhenEmpty: false
            ))
        }

        if state.status.duration > 0.0 {
            let frac = max(0.0, min(1.0, state.status.timestamp / state.status.duration))
            self.miniProgressFill.frame = CGRect(x: 0.0, y: 0.0, width: self.miniProgressTrack.bounds.width * CGFloat(frac), height: 2.0)
        }
        self.updateMiniPlayerVisibility()
    }

    private func updateMiniPlayerVisibility() {
        let hasMini = self.currentPlaybackState != nil
        self.miniHost.isHidden = !hasMini
        self.miniGlassView.isHidden = !hasMini
        if let layout = self.lastLayout {
            self.layoutBottomChrome(layout, animated: false)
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

        self.tableView.frame = CGRect(x: 0.0, y: 0.0, width: w, height: h)
        self.tableView.contentInset = UIEdgeInsets(top: 0.0, left: 0.0, bottom: bottomSafe + 132.0, right: 0.0)
        self.tableView.verticalScrollIndicatorInsets = UIEdgeInsets(top: topSafe + 54.0, left: 0.0, bottom: bottomSafe + 124.0, right: 0.0)

        // Sticky Top Bar
        let navBarH = topSafe + 54.0
        self.stickyBlurView.frame = CGRect(x: 0.0, y: 0.0, width: w, height: navBarH)
        let btnSide: CGFloat = 40.0
        let btnY = topSafe + 7.0
        let sidePad: CGFloat = 16.0

        self.topGlassContainer.frame = CGRect(x: 0.0, y: 0.0, width: w, height: navBarH)
        self.topGlassContainer.update(size: self.topGlassContainer.bounds.size, isDark: isDark, transition: .immediate)

        let backFrame = CGRect(x: sidePad, y: btnY, width: btnSide, height: btnSide)
        self.backGlassView.frame = backFrame
        self.backGlassView.update(size: backFrame.size, cornerRadius: btnSide * 0.5, isDark: self.isOwnPlaylist ? isDark : true, tintColor: .init(kind: .panel), isInteractive: true, transition: .immediate)
        self.backButton.frame = backFrame

        let moreFrame = CGRect(x: w - sidePad - btnSide, y: btnY, width: btnSide, height: btnSide)
        self.moreGlassView.frame = moreFrame
        self.moreGlassView.update(size: moreFrame.size, cornerRadius: btnSide * 0.5, isDark: self.isOwnPlaylist ? isDark : true, tintColor: .init(kind: .panel), isInteractive: true, transition: .immediate)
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
        if !self.isOwnPlaylist {
            let heroH: CGFloat = 330.0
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
            let searchY = navBarH + 10.0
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

            let avatarSide: CGFloat = 68.0
            self.ownAvatarNode.frame = CGRect(x: floor((w - avatarSide) * 0.5), y: searchFrame.maxY + 18.0, width: avatarSide, height: avatarSide)
            self.ownAvatarNode.updateSize(size: CGSize(width: avatarSide, height: avatarSide))

            self.titleLabel.frame = CGRect(x: 20.0, y: self.ownAvatarNode.frame.maxY + 12.0, width: w - 40.0, height: 32.0)
            self.subtitleLabel.frame = .zero
            self.metaLabel.frame = CGRect(x: 20.0, y: self.titleLabel.frame.maxY + 3.0, width: w - 40.0, height: 18.0)

            let actionsY = self.metaLabel.frame.maxY + 18.0
            self.layoutActionButtons(width: w, y: actionsY, isDark: isDark)
            headerHeight = actionsY + 50.0 + 18.0
        }

        if abs(self.headerHost.frame.height - headerHeight) > 0.5 || abs(self.headerHost.frame.width - w) > 0.5 {
            self.headerHost.frame = CGRect(x: 0.0, y: 0.0, width: w, height: headerHeight)
            self.tableView.tableHeaderView = self.headerHost
        }

        self.layoutBottomChrome(layout, animated: false)
    }

    private func layoutActionButtons(width w: CGFloat, y: CGFloat, isDark: Bool) {
        let btnH: CGFloat = 46.0
        let playW = min(176.0, max(132.0, w - 160.0))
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

        self.playButton.frame = playFrame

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

    private func layoutBottomChrome(_ layout: ContainerViewLayout, animated: Bool) {
        let w = layout.size.width
        let h = layout.size.height
        let bottomSafe = max(12.0, max(layout.intrinsicInsets.bottom, layout.safeInsets.bottom))
        let isDark = self.presentationData.theme.overallDarkAppearance
        let hasMini = self.currentPlaybackState != nil

        let chromeH: CGFloat = 128.0 + bottomSafe
        self.bottomChromeHost.frame = CGRect(x: 0.0, y: h - chromeH, width: w, height: chromeH)
        self.bottomGlassContainer.frame = self.bottomChromeHost.bounds
        self.bottomGlassContainer.update(size: self.bottomGlassContainer.bounds.size, isDark: isDark, transition: .immediate)

        let sidePad: CGFloat = 14.0
        let dockH: CGFloat = 54.0
        let miniH: CGFloat = 48.0
        let dockY = chromeH - bottomSafe - dockH

        let collapsed = self.isDockCollapsed && hasMini
        let targetDockFrame: CGRect
        let targetMiniFrame: CGRect
        if collapsed {
            // Compact Apple Music scrolled state: single clean row with mini-player centered
            targetDockFrame = CGRect(x: sidePad, y: dockY + 20.0, width: w - sidePad * 2.0, height: dockH)
            targetMiniFrame = CGRect(x: sidePad + 12.0, y: dockY + 3.0, width: w - (sidePad + 12.0) * 2.0, height: miniH)
        } else {
            targetDockFrame = CGRect(x: sidePad, y: dockY, width: w - sidePad * 2.0, height: dockH)
            targetMiniFrame = CGRect(x: sidePad, y: dockY - 8.0 - miniH, width: w - sidePad * 2.0, height: miniH)
        }

        let applyFrames = {
            self.dockHost.frame = targetDockFrame
            self.dockHost.alpha = collapsed ? 0.0 : 1.0
            self.dockGlassView.frame = targetDockFrame
            self.dockGlassView.alpha = collapsed ? 0.0 : 1.0
            self.dockGlassView.update(size: targetDockFrame.size, cornerRadius: dockH * 0.5, isDark: isDark, tintColor: .init(kind: .panel), isInteractive: true, transition: .immediate)

            let tabCount = CGFloat(max(1, self.dockTabButtons.count))
            let tabW = targetDockFrame.width / tabCount
            for (idx, btn) in self.dockTabButtons.enumerated() {
                btn.frame = CGRect(x: CGFloat(idx) * tabW, y: 0.0, width: tabW, height: dockH)
            }

            if hasMini {
                self.miniHost.frame = targetMiniFrame
                self.miniHost.layer.cornerRadius = miniH * 0.5
                self.miniGlassView.frame = targetMiniFrame
                self.miniGlassView.update(size: targetMiniFrame.size, cornerRadius: miniH * 0.5, isDark: isDark, tintColor: .init(kind: .panel), isInteractive: true, transition: .immediate)

                let artSide: CGFloat = 34.0
                self.miniArtContainer.frame = CGRect(x: 8.0, y: floor((miniH - artSide) * 0.5), width: artSide, height: artSide)
                self.miniArtPlaceholder.frame = self.miniArtContainer.bounds
                if self.miniArtNode.frame.size != self.miniArtContainer.bounds.size {
                    self.miniArtNode.frame = self.miniArtContainer.bounds
                    let applyArt = self.miniArtNode.asyncLayout()(TransformImageArguments(
                        corners: ImageCorners(radius: 8.0),
                        imageSize: self.miniArtContainer.bounds.size,
                        boundingSize: self.miniArtContainer.bounds.size,
                        intrinsicInsets: .zero
                    ))
                    applyArt()
                }

                let nextW: CGFloat = 34.0
                let playW: CGFloat = 34.0
                self.miniNextButton.frame = CGRect(x: targetMiniFrame.width - 10.0 - nextW, y: 0.0, width: nextW, height: miniH)
                self.miniPlayButton.frame = CGRect(x: self.miniNextButton.frame.minX - 2.0 - playW, y: 0.0, width: playW, height: miniH)

                let textX = self.miniArtContainer.frame.maxX + 10.0
                let textW = max(20.0, self.miniPlayButton.frame.minX - 6.0 - textX)
                self.miniTitleLabel.frame = CGRect(x: textX, y: 7.0, width: textW, height: 17.0)
                self.miniArtistLabel.frame = CGRect(x: textX, y: 24.0, width: textW, height: 15.0)
                self.miniProgressTrack.frame = CGRect(x: 20.0, y: miniH - 3.5, width: max(10.0, targetMiniFrame.width - 40.0), height: 2.0)
            }
        }

        if animated {
            UIView.animate(withDuration: 0.36, delay: 0.0, usingSpringWithDamping: 0.84, initialSpringVelocity: 0.3, options: [.allowUserInteraction, .beginFromCurrentState], animations: applyFrames)
        } else {
            applyFrames()
        }
    }

    // MARK: - Actions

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

    @objc private func backTapped() {
        if let nav = self.navigationController {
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
        guard let first = self.displayedEntries.first else {
            return
        }
        let feedback = UIImpactFeedbackGenerator(style: .medium)
        feedback.impactOccurred()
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
                self.tableView.reloadData()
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

    @objc private func miniPlayTapped() {
        self.context.sharedContext.mediaManager.playlistControl(.playback(.togglePlayPause), type: .music)
    }

    @objc private func miniNextTapped() {
        self.context.sharedContext.mediaManager.playlistControl(.next, type: .music)
    }

    @objc private func miniPlayerTapped() {
        guard let (account, state, _) = self.currentPlaybackState else {
            return
        }
        let controllerContext = account.id == self.context.account.id
            ? self.context
            : self.context.sharedContext.makeTempAccountContext(account: account)
        let nav = self.navigationController as? NavigationController ?? self.parentNav
        if let itemId = state.item.id as? PeerMessagesMediaPlaylistItemId {
            let playerController = OverlayAudioPlayerControllerImpl(
                context: controllerContext,
                chatLocation: .peer(id: itemId.messageId.peerId),
                type: .music,
                initialMessageId: itemId.messageId,
                initialOrder: state.order,
                playlistLocation: state.playlistLocation,
                parentNavigationController: nav
            )
            self.context.sharedContext.mainWindow?.present(playerController, on: .root)
        }
    }

    @objc private func dockTabTapped(_ sender: UIButton) {
        let rootNav = (self.navigationController as? TelegramRootController) ?? (self.parentNav as? TelegramRootController)
        if self.navigationController == nil {
            self.dismiss()
        }
        guard let rootNav else {
            self.navigationController?.popToRootViewController(animated: true)
            return
        }
        rootNav.popToRoot(animated: true)
        if let tabBar = rootNav.rootTabController {
            switch sender.tag {
            case 0:
                if let contacts = rootNav.contactsController, let idx = tabBar.controllers.firstIndex(where: { $0 === contacts }) {
                    tabBar.selectedIndex = idx
                }
            case 1:
                if let chats = rootNav.chatListController, let idx = tabBar.controllers.firstIndex(where: { $0 === chats }) {
                    tabBar.selectedIndex = idx
                }
            default:
                if let settings = rootNav.accountSettingsController, let idx = tabBar.controllers.firstIndex(where: { $0 === settings }) {
                    tabBar.selectedIndex = idx
                }
            }
        }
    }

    // MARK: - UIScrollViewDelegate (Stretchable Hero + Sticky Title + Dock Collapse)

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let offsetY = scrollView.contentOffset.y

        // 1. Stretchable full-bleed Hero Avatar on pull-down overscroll
        if !self.isOwnPlaylist {
            let baseH: CGFloat = 330.0
            if offsetY < 0.0 {
                let stretch = -offsetY
                self.heroImageView.frame = CGRect(x: 0.0, y: offsetY, width: scrollView.bounds.width, height: baseH + stretch)
                self.heroFallbackGradient.frame = self.heroImageView.frame
            } else {
                self.heroImageView.frame = CGRect(x: 0.0, y: 0.0, width: scrollView.bounds.width, height: baseH)
                self.heroFallbackGradient.frame = self.heroImageView.frame
            }
        }

        // 2. Smooth sticky blurred top title reveal
        let threshold: CGFloat = self.isOwnPlaylist ? 140.0 : 240.0
        let progress = max(0.0, min(1.0, (offsetY - (threshold - 44.0)) / 44.0))
        self.stickyBlurView.alpha = progress
        self.stickyTitleLabel.alpha = progress

        // 3. Smooth dock collapse on downward scroll, expand on upward scroll
        let dy = offsetY - self.lastScrollOffsetY
        self.lastScrollOffsetY = offsetY
        if let layout = self.lastLayout, self.currentPlaybackState != nil {
            if offsetY > 80.0 && dy > 6.0 && !self.isDockCollapsed {
                self.isDockCollapsed = true
                self.layoutBottomChrome(layout, animated: true)
            } else if (offsetY <= 20.0 || dy < -10.0) && self.isDockCollapsed {
                self.isDockCollapsed = false
                self.layoutBottomChrome(layout, animated: true)
            }
        }

        // 4. Infinite scroll pagination
        if self.canLoadMore, let savedMusicContext = self.savedMusicContext, scrollView.contentSize.height > 0.0 && offsetY + scrollView.bounds.height > scrollView.contentSize.height - 320.0 {
            self.canLoadMore = false
            savedMusicContext.loadMore()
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
        let isActive = (entry.message != nil && self.currentPlayingMessageId == entry.message?.id) || self.currentPlayingFileId == entry.file.fileId.id
        let isOffline = GGOfflineMusicStore.shared.isDownloaded(fileId: entry.file.fileId.id)
        let menu = self.buildTrackMenu(for: entry, isOffline: isOffline)
        cell.configure(
            context: self.context,
            fileReference: self.fileReference(for: entry),
            file: entry.file,
            isActive: isActive,
            isPlaying: isActive && self.isCurrentlyPlaying,
            isOffline: isOffline,
            theme: self.presentationData.theme,
            menu: menu
        )
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let entry = self.displayedEntries[indexPath.row]
        let isActive = (entry.message != nil && self.currentPlayingMessageId == entry.message?.id) || self.currentPlayingFileId == entry.file.fileId.id
        if isActive {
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

// MARK: - High-Performance Reused Apple Music Track Cell

private final class GGAppleMusicTrackRowCell: UITableViewCell {
    static let reuseId = "GGAppleMusicTrackRowCell"

    private let coverContainer = UIView()
    private let coverPlaceholder = UIImageView()
    private let coverNode = TransformImageNode()
    private let playingOverlay = UIView()
    private let eqBars: [UIView] = [UIView(), UIView(), UIView()]

    private let titleLabel = UILabel()
    private let offlineIcon = UIImageView()
    private let subtitleLabel = UILabel()
    private let moreButton = UIButton(type: .system)

    private var boundFileId: Int64?
    private let appleAccent = UIColor(rgb: 0xFA2D48)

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

        self.playingOverlay.backgroundColor = UIColor(white: 0.0, alpha: 0.44)
        self.playingOverlay.isHidden = true
        self.coverContainer.addSubview(self.playingOverlay)

        for bar in self.eqBars {
            bar.backgroundColor = .white
            bar.layer.cornerRadius = 1.5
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
        for bar in self.eqBars {
            bar.layer.removeAllAnimations()
        }
    }

    func configure(
        context: AccountContext,
        fileReference: FileMediaReference,
        file: TelegramMediaFile,
        isActive: Bool,
        isPlaying: Bool,
        isOffline: Bool,
        theme: PresentationTheme,
        menu: UIMenu
    ) {
        let isDark = theme.overallDarkAppearance
        let primary = isDark ? UIColor.white : UIColor(rgb: 0x111318)
        let secondary = isDark ? UIColor(white: 1.0, alpha: 0.58) : UIColor(white: 0.0, alpha: 0.52)

        let selectedBg = UIView()
        selectedBg.backgroundColor = isDark ? UIColor(white: 1.0, alpha: 0.08) : UIColor(white: 0.0, alpha: 0.05)
        self.selectedBackgroundView = selectedBg

        self.coverContainer.backgroundColor = isDark ? UIColor(white: 1.0, alpha: 0.09) : UIColor(white: 0.0, alpha: 0.06)
        self.coverContainer.layer.borderWidth = 0.5
        self.coverContainer.layer.borderColor = (isDark ? UIColor(white: 1.0, alpha: 0.12) : UIColor(white: 0.0, alpha: 0.08)).cgColor
        self.coverPlaceholder.tintColor = secondary

        let meta = GGOfflineMusicStore.extractMetadata(file)
        self.titleLabel.text = meta.title
        self.titleLabel.textColor = isActive ? self.appleAccent : primary

        let dur = GGOfflineMusicStore.formattedDuration(meta.duration)
        self.subtitleLabel.text = meta.duration > 0 ? "\(meta.artist), \(dur)" : meta.artist
        self.subtitleLabel.textColor = secondary

        self.offlineIcon.isHidden = !isOffline
        self.offlineIcon.tintColor = self.appleAccent.withAlphaComponent(0.92)

        self.moreButton.tintColor = secondary
        self.moreButton.menu = menu

        self.playingOverlay.isHidden = !isActive
        for bar in self.eqBars {
            bar.layer.removeAllAnimations()
        }
        if isActive && isPlaying {
            let durations: [Double] = [0.46, 0.34, 0.52]
            for (idx, bar) in self.eqBars.enumerated() {
                let anim = CABasicAnimation(keyPath: "transform.scale.y")
                anim.fromValue = 0.25
                anim.toValue = 1.0
                anim.duration = durations[idx]
                anim.autoreverses = true
                anim.repeatCount = .infinity
                anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                bar.layer.add(anim, forKey: "eq")
            }
        }

        // Only rebind artwork signal when the cell actually displays a different track (120 FPS smooth!)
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

        let barW: CGFloat = 3.5
        let barH: CGFloat = 15.0
        let barGap: CGFloat = 3.0
        let totalBarsW = barW * 3.0 + barGap * 2.0
        let barStartX = floor((side - totalBarsW) * 0.5)
        let barY = floor((side - barH) * 0.5)
        for (idx, bar) in self.eqBars.enumerated() {
            bar.layer.anchorPoint = CGPoint(x: 0.5, y: 1.0)
            bar.frame = CGRect(x: barStartX + CGFloat(idx) * (barW + barGap), y: barY, width: barW, height: barH)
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
