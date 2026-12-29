import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramPresentationData
import AccountContext
import LocalizedPeerData
import AvatarNode
import ComponentFlow
import GlassBackgroundComponent
import GGCore
import GGAppearance

/// Apple iOS 26 Liquid Glass "Playlists" library tab that replaces Contacts in the Dock Bar.
/// Follows Telegram's app language (`presentationData.strings.baseLanguageCode`), uses pure OLED black,
/// Liquid Glass chrome (circular search button, filter pills, sort capsule, and featured card),
/// and Qiwi Spotify's `square.stack.fill` tab icon.
final class GGPlaylistsLibraryController: ViewController, UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate {
    private enum FilterMode: Int {
        case all = 0
        case pinned = 1
        case downloaded = 2
    }

    private enum SortOrder: Int {
        case recent = 0
        case alphabetical = 1
    }

    private struct LibraryItem {
        let id: String
        let kind: String // "ownSaved", "savedMusic", "chat"
        let peerId: EnginePeer.Id
        let title: String
        let subtitle: String
        let isPinned: Bool
        let isDownloaded: Bool
        let canRemove: Bool
    }

    private let context: AccountContext
    private weak var rootNav: TelegramRootController?
    private var presentationData: PresentationData
    private var presentationDataDisposable: Disposable?
    private var accentDisposable: Disposable?
    private var savedObserver: NSObjectProtocol?
    private var offlineObserver: NSObjectProtocol?
    private var ownSavedContext: ProfileSavedMusicContext?
    private var ownSavedDisposable: Disposable?
    private var ownSavedCount: Int = 0

    private var items: [LibraryItem] = []
    private var peerCache: [EnginePeer.Id: EnginePeer] = [:]
    private var filterMode: FilterMode = .all
    private var sortOrder: SortOrder = .recent
    private var searchQuery: String = ""
    private var isSearchExpanded: Bool = false
    private var lastLayout: ContainerViewLayout?

    // Progressive top blur on scroll
    private let topBlurHost = UIView()
    private let topBlurEffectView = UIVisualEffectView(effect: nil)
    private let topBlurTintLayer = CAGradientLayer()
    private let topBlurMaskLayer = CAGradientLayer()
    private let compactNavTitle = UILabel()

    // Main list & Liquid Glass header
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let headerHost = UIView()
    private let titleLabel = UILabel()
    private let searchBtnGlassContainer = GlassBackgroundContainerView()
    private let searchBtnGlassView = GlassBackgroundView()
    private let searchToggleButton = UIButton(type: .system)

    private let searchContainer = UIView()
    private let searchGlassContainer = GlassBackgroundContainerView()
    private let searchGlassView = GlassBackgroundView()
    private let searchIconView = UIImageView()
    private let searchField = UITextField()

    private let filtersGlassContainer = GlassBackgroundContainerView(spacing: 8.0)
    private let filterGlassViews: [GlassBackgroundView] = [GlassBackgroundView(), GlassBackgroundView(), GlassBackgroundView()]
    private let filterButtons: [UIButton] = [UIButton(type: .system), UIButton(type: .system), UIButton(type: .system)]

    private let sortGlassContainer = GlassBackgroundContainerView()
    private let sortGlassView = GlassBackgroundView()
    private let sortButton = UIButton(type: .system)
    private let emptyLabel = UILabel()

    /// Follows Telegram's active app language, not GhostGram mod language.
    private var isCyrillic: Bool {
        let code = self.presentationData.strings.baseLanguageCode.lowercased()
        return code.hasPrefix("ru") || code.hasPrefix("uk") || code.hasPrefix("be") || code.hasPrefix("kk")
    }

    private var accentColor: UIColor {
        return GGPlaylistSettings.resolvedAccentColor(theme: self.presentationData.theme)
    }

    init(context: AccountContext, rootController: TelegramRootController?) {
        self.context = context
        self.rootNav = rootController
        self.presentationData = context.sharedContext.currentPresentationData.with { $0 }
        super.init(navigationBarPresentationData: nil)
        self.displayNavigationBar = false

        self.tabBarItem.title = self.isCyrillic ? "Плейлисты" : "Playlists"
        self.tabBarItem.image = Self.makeLibraryTabIcon(filled: false)
        self.tabBarItem.selectedImage = Self.makeLibraryTabIcon(filled: true)
        self.ready.set(.single(true))
    }

    required init(coder aDecoder: NSCoder) {
        preconditionFailure()
    }

    deinit {
        self.presentationDataDisposable?.dispose()
        self.accentDisposable?.dispose()
        self.ownSavedDisposable?.dispose()
        if let obs = self.savedObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        if let obs = self.offlineObserver {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    /// Exact Qiwi Spotify "Your Library" tab icon (`square.stack.fill` from Qiwi TabBar.x).
    static func makeLibraryTabIcon(filled: Bool) -> UIImage {
        let name = filled ? "square.stack.fill" : "square.stack"
        let cfg = UIImage.SymbolConfiguration(pointSize: 20.0, weight: .semibold)
        if let sym = UIImage(systemName: name, withConfiguration: cfg) ?? UIImage(systemName: "square.stack.fill", withConfiguration: cfg) {
            return sym.withRenderingMode(.alwaysTemplate)
        }
        return UIImage()
    }

    // MARK: - View Setup

    override func loadDisplayNode() {
        self.displayNode = ASDisplayNode()
        let root = self.displayNode.view

        self.tableView.dataSource = self
        self.tableView.delegate = self
        self.tableView.register(GGPlaylistLibraryCell.self, forCellReuseIdentifier: GGPlaylistLibraryCell.reuseId)
        self.tableView.rowHeight = 84.0
        self.tableView.separatorStyle = .none
        self.tableView.contentInsetAdjustmentBehavior = .never
        self.tableView.keyboardDismissMode = .onDrag
        root.addSubview(self.tableView)

        self.titleLabel.font = UIFont.systemFont(ofSize: 32.0, weight: .bold)
        self.headerHost.addSubview(self.titleLabel)

        // Circular Liquid Glass search button
        self.searchBtnGlassContainer.isUserInteractionEnabled = false
        self.headerHost.addSubview(self.searchBtnGlassContainer)
        self.searchBtnGlassContainer.contentView.addSubview(self.searchBtnGlassView)

        let searchCfg = UIImage.SymbolConfiguration(pointSize: 17.0, weight: .semibold)
        self.searchToggleButton.setImage(UIImage(systemName: "magnifyingglass", withConfiguration: searchCfg), for: .normal)
        self.searchToggleButton.addTarget(self, action: #selector(self.toggleSearchTapped), for: .touchUpInside)
        self.addSpringTouch(to: self.searchToggleButton)
        self.headerHost.addSubview(self.searchToggleButton)

        // Expandable Liquid Glass search bar
        self.searchContainer.isHidden = true
        self.searchContainer.clipsToBounds = true
        self.headerHost.addSubview(self.searchContainer)
        self.searchGlassContainer.isUserInteractionEnabled = false
        self.searchContainer.addSubview(self.searchGlassContainer)
        self.searchGlassContainer.contentView.addSubview(self.searchGlassView)

        let smallSearchCfg = UIImage.SymbolConfiguration(pointSize: 14.0, weight: .semibold)
        self.searchIconView.image = UIImage(systemName: "magnifyingglass", withConfiguration: smallSearchCfg)
        self.searchIconView.contentMode = .center
        self.searchContainer.addSubview(self.searchIconView)

        self.searchField.font = UIFont.systemFont(ofSize: 15.0, weight: .regular)
        self.searchField.returnKeyType = .search
        self.searchField.delegate = self
        self.searchField.addTarget(self, action: #selector(self.searchChanged), for: .editingChanged)
        self.searchContainer.addSubview(self.searchField)

        // Liquid Glass filter capsules
        self.filtersGlassContainer.isUserInteractionEnabled = false
        self.headerHost.addSubview(self.filtersGlassContainer)
        for gv in self.filterGlassViews {
            self.filtersGlassContainer.contentView.addSubview(gv)
        }

        for (idx, btn) in self.filterButtons.enumerated() {
            btn.tag = idx
            btn.titleLabel?.font = UIFont.systemFont(ofSize: 13.5, weight: .semibold)
            btn.layer.cornerRadius = 17.0
            btn.layer.cornerCurve = .continuous
            btn.addTarget(self, action: #selector(self.filterTapped(_:)), for: .touchUpInside)
            self.addSpringTouch(to: btn)
            self.headerHost.addSubview(btn)
        }

        // Liquid Glass sort capsule
        self.sortGlassContainer.isUserInteractionEnabled = false
        self.headerHost.addSubview(self.sortGlassContainer)
        self.sortGlassContainer.contentView.addSubview(self.sortGlassView)

        let sortCfg = UIImage.SymbolConfiguration(pointSize: 12.0, weight: .semibold)
        self.sortButton.setImage(UIImage(systemName: "arrow.up.arrow.down", withConfiguration: sortCfg), for: .normal)
        self.sortButton.titleLabel?.font = UIFont.systemFont(ofSize: 13.0, weight: .semibold)
        self.sortButton.showsMenuAsPrimaryAction = true
        self.headerHost.addSubview(self.sortButton)

        // Progressive feathered Apple Music top blur on scroll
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
            UIColor.black.withAlphaComponent(0.70).cgColor,
            UIColor.black.withAlphaComponent(0.0).cgColor
        ]
        self.topBlurMaskLayer.locations = [0.0, 0.52, 0.78, 1.0]
        self.topBlurHost.layer.mask = self.topBlurMaskLayer

        self.compactNavTitle.font = UIFont.systemFont(ofSize: 17.5, weight: .semibold)
        self.compactNavTitle.textAlignment = .center
        self.compactNavTitle.alpha = 0.0
        root.addSubview(self.compactNavTitle)

        self.emptyLabel.font = UIFont.systemFont(ofSize: 14.5, weight: .regular)
        self.emptyLabel.textAlignment = .center
        self.emptyLabel.numberOfLines = 0
        self.emptyLabel.isHidden = true
        root.addSubview(self.emptyLabel)

        self.applyLocalizedStrings()
        self.bindSignals()
        self.applyTheme()
        self.rebuildItems()
        self.displayNodeDidLoad()
    }

    private func applyLocalizedStrings() {
        let title = self.isCyrillic ? "Плейлисты" : "Playlists"
        self.tabBarItem.title = title
        self.titleLabel.text = title
        self.compactNavTitle.text = title

        let filterTitles = self.isCyrillic ? ["Все", "Закрепленные", "Скачанные"] : ["All", "Pinned", "Downloaded"]
        for (idx, btn) in self.filterButtons.enumerated() {
            btn.setTitle(filterTitles[idx], for: .normal)
        }
        self.emptyLabel.text = self.isCyrillic
            ? "Откройте любой плейлист и нажмите ... чтобы сохранить его сюда"
            : "Open any playlist and tap ... to save it here"
    }

    private func bindSignals() {
        self.presentationDataDisposable = (self.context.sharedContext.presentationData
        |> deliverOnMainQueue).start(next: { [weak self] data in
            guard let self else {
                return
            }
            let langChanged = data.strings.baseLanguageCode != self.presentationData.strings.baseLanguageCode
            self.presentationData = data
            if langChanged {
                self.applyLocalizedStrings()
                self.rebuildItems()
            }
            self.applyTheme()
        })

        self.accentDisposable = (GGPlaylistSettings.accentColor.signal
        |> deliverOnMainQueue).start(next: { [weak self] _ in
            self?.applyTheme()
        })

        let savedCtx = ProfileSavedMusicContext(account: self.context.account, peerId: self.context.account.peerId)
        self.ownSavedContext = savedCtx
        self.ownSavedDisposable = (savedCtx.state
        |> deliverOnMainQueue).start(next: { [weak self] state in
            guard let self else {
                return
            }
            let c = max(state.files.count, Int(state.count ?? 0))
            if c != self.ownSavedCount {
                self.ownSavedCount = c
                self.rebuildItems()
            }
        })

        self.savedObserver = NotificationCenter.default.addObserver(
            forName: GGSavedPlaylistsStore.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.rebuildItems()
        }

        self.offlineObserver = NotificationCenter.default.addObserver(
            forName: GGOfflineMusicStore.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.rebuildItems()
        }
    }

    private func rebuildItems() {
        let offlineCount = GGOfflineMusicStore.shared.count()
        var list: [LibraryItem] = []

        // 1. User's own Saved Music playlist featured & pinned at top
        let ownTitle = self.isCyrillic ? "Мой плейлист" : "Liked Songs"
        let ownSub = self.ownSavedCount > 0
            ? (self.isCyrillic ? "Плейлист, \(self.ownSavedCount) треков" : "Playlist, \(self.ownSavedCount) songs")
            : (self.isCyrillic ? "Ваш плейлист профиля" : "Your Profile Playlist")
        list.append(LibraryItem(
            id: "own:\(self.context.account.peerId.toInt64())",
            kind: "ownSaved",
            peerId: self.context.account.peerId,
            title: ownTitle,
            subtitle: ownSub,
            isPinned: true,
            isDownloaded: offlineCount > 0,
            canRemove: false
        ))

        // 2. Saved playlists (pinned first, then newest)
        let saved = GGSavedPlaylistsStore.shared.all()
        for rec in saved {
            let pid = EnginePeer.Id(rec.peerId)
            let kindLabel = rec.kind == "chat"
                ? (self.isCyrillic ? "Плейлист чата" : "Chat Playlist")
                : (self.isCyrillic ? "Плейлист" : "Playlist")
            let sub = rec.subtitle.isEmpty ? kindLabel : "\(kindLabel), \(rec.subtitle)"
            list.append(LibraryItem(
                id: rec.id,
                kind: rec.kind,
                peerId: pid,
                title: rec.title,
                subtitle: sub,
                isPinned: rec.isPinned,
                isDownloaded: false,
                canRemove: true
            ))
            if self.peerCache[pid] == nil {
                let _ = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: pid))
                |> deliverOnMainQueue).start(next: { [weak self] peer in
                    guard let self, let peer else {
                        return
                    }
                    self.peerCache[pid] = peer
                    self.tableView.reloadData()
                })
            }
        }

        switch self.filterMode {
        case .all:
            break
        case .pinned:
            list = list.filter { $0.isPinned }
        case .downloaded:
            list = list.filter { $0.isDownloaded }
        }

        let q = self.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !q.isEmpty {
            list = list.filter { $0.title.lowercased().contains(q) || $0.subtitle.lowercased().contains(q) }
        }

        if self.sortOrder == .alphabetical {
            list.sort { lhs, rhs in
                if lhs.isPinned != rhs.isPinned {
                    return lhs.isPinned && !rhs.isPinned
                }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
        }

        self.items = list
        self.emptyLabel.isHidden = !list.isEmpty
        self.rebuildSortMenu()
        self.tableView.reloadData()
        if let layout = self.lastLayout {
            self.updateLayout(layout)
        }
    }

    private func rebuildSortMenu() {
        let sortTitle = self.sortOrder == .recent
            ? (self.isCyrillic ? " Недавние" : " Recents")
            : (self.isCyrillic ? " По названию" : " Alphabetical")
        self.sortButton.setTitle(sortTitle, for: .normal)
        let recentAction = UIAction(
            title: self.isCyrillic ? "Недавние" : "Recents",
            state: self.sortOrder == .recent ? .on : .off
        ) { [weak self] _ in
            self?.sortOrder = .recent
            self?.rebuildItems()
        }
        let alphaAction = UIAction(
            title: self.isCyrillic ? "По названию" : "Alphabetical",
            state: self.sortOrder == .alphabetical ? .on : .off
        ) { [weak self] _ in
            self?.sortOrder = .alphabetical
            self?.rebuildItems()
        }
        self.sortButton.menu = UIMenu(children: [recentAction, alphaAction])
    }

    private func applyTheme() {
        guard self.isNodeLoaded else {
            return
        }
        let theme = self.presentationData.theme
        let isDark = theme.overallDarkAppearance
        let bg = isDark ? UIColor.black : UIColor(rgb: 0xF5F5F8)
        let primary = isDark ? UIColor.white : UIColor(rgb: 0x111318)
        let secondary = isDark ? UIColor(white: 1.0, alpha: 0.60) : UIColor(white: 0.0, alpha: 0.54)
        let accent = self.accentColor

        self.displayNode.backgroundColor = bg
        self.tableView.backgroundColor = bg
        self.titleLabel.textColor = primary
        self.compactNavTitle.textColor = primary
        self.searchToggleButton.tintColor = primary
        self.searchIconView.tintColor = secondary
        self.searchField.textColor = primary
        self.searchField.attributedPlaceholder = NSAttributedString(
            string: self.isCyrillic ? "Поиск плейлистов" : "Search playlists",
            attributes: [.foregroundColor: secondary]
        )
        self.sortButton.tintColor = primary
        self.sortButton.setTitleColor(primary, for: .normal)
        self.emptyLabel.textColor = secondary

        self.topBlurEffectView.effect = UIBlurEffect(style: isDark ? .systemUltraThinMaterialDark : .systemUltraThinMaterialLight)
        self.topBlurTintLayer.colors = [
            bg.withAlphaComponent(isDark ? 0.88 : 0.92).cgColor,
            bg.withAlphaComponent(isDark ? 0.60 : 0.65).cgColor,
            bg.withAlphaComponent(0.0).cgColor
        ]

        for (idx, btn) in self.filterButtons.enumerated() {
            let selected = idx == self.filterMode.rawValue
            btn.backgroundColor = selected ? accent : .clear
            self.filterGlassViews[idx].isHidden = selected
            let fg: UIColor
            if selected {
                fg = (GGPlaylistSettings.accentColor.value == "mono" && isDark) ? UIColor.black : .white
            } else {
                fg = primary
            }
            btn.setTitleColor(fg, for: .normal)
        }
        self.tableView.reloadData()
        if let layout = self.lastLayout {
            self.updateLayout(layout)
        }
    }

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
        self.tableView.contentInset = UIEdgeInsets(top: 0.0, left: 0.0, bottom: bottomSafe + 144.0, right: 0.0)
        self.tableView.verticalScrollIndicatorInsets = UIEdgeInsets(top: topSafe + 48.0, left: 0.0, bottom: bottomSafe + 134.0, right: 0.0)

        let blurH = topSafe + 64.0
        self.topBlurHost.frame = CGRect(x: 0.0, y: 0.0, width: w, height: blurH)
        self.topBlurEffectView.frame = self.topBlurHost.bounds
        self.topBlurTintLayer.frame = self.topBlurHost.bounds
        self.topBlurMaskLayer.frame = self.topBlurHost.bounds
        self.compactNavTitle.frame = CGRect(x: 64.0, y: topSafe + 8.0, width: max(60.0, w - 128.0), height: 34.0)

        let pad: CGFloat = 16.0
        var y = topSafe + 12.0
        let searchBtnSide: CGFloat = 40.0
        let searchBtnFrame = CGRect(x: w - pad - searchBtnSide, y: y, width: searchBtnSide, height: searchBtnSide)
        self.searchBtnGlassContainer.frame = searchBtnFrame
        self.searchBtnGlassContainer.update(size: searchBtnFrame.size, isDark: isDark, transition: .immediate)
        self.searchBtnGlassView.frame = CGRect(origin: .zero, size: searchBtnFrame.size)
        self.searchBtnGlassView.update(size: searchBtnFrame.size, cornerRadius: searchBtnSide * 0.5, isDark: isDark, tintColor: .init(kind: .panel), isInteractive: true, transition: .immediate)
        self.searchToggleButton.frame = searchBtnFrame

        self.titleLabel.frame = CGRect(x: pad, y: y, width: searchBtnFrame.minX - pad - 10.0, height: searchBtnSide)
        y = self.titleLabel.frame.maxY + 14.0

        if self.isSearchExpanded {
            self.searchContainer.isHidden = false
            let sFrame = CGRect(x: pad, y: y, width: w - pad * 2.0, height: 42.0)
            self.searchContainer.frame = sFrame
            self.searchGlassContainer.frame = CGRect(origin: .zero, size: sFrame.size)
            self.searchGlassContainer.update(size: sFrame.size, isDark: isDark, transition: .immediate)
            self.searchGlassView.frame = CGRect(origin: .zero, size: sFrame.size)
            self.searchGlassView.update(size: sFrame.size, cornerRadius: 21.0, isDark: isDark, tintColor: .init(kind: .panel), isInteractive: false, transition: .immediate)
            self.searchIconView.frame = CGRect(x: 12.0, y: 0.0, width: 22.0, height: sFrame.height)
            self.searchField.frame = CGRect(x: 38.0, y: 0.0, width: sFrame.width - 52.0, height: sFrame.height)
            y = sFrame.maxY + 12.0
        } else {
            self.searchContainer.isHidden = true
        }

        // Liquid Glass filter capsules
        let pillH: CGFloat = 34.0
        self.filtersGlassContainer.frame = CGRect(x: 0.0, y: y - 4.0, width: w, height: pillH + 8.0)
        self.filtersGlassContainer.update(size: self.filtersGlassContainer.bounds.size, isDark: isDark, transition: .immediate)
        var fx = pad
        for (idx, btn) in self.filterButtons.enumerated() {
            let fit = btn.sizeThatFits(CGSize(width: 170.0, height: pillH))
            let bw = ceil(fit.width) + 26.0
            let f = CGRect(x: fx, y: y, width: bw, height: pillH)
            btn.frame = f
            let gv = self.filterGlassViews[idx]
            gv.frame = CGRect(x: fx, y: 4.0, width: bw, height: pillH)
            gv.update(size: f.size, cornerRadius: pillH * 0.5, isDark: isDark, tintColor: .init(kind: .panel), isInteractive: true, transition: .immediate)
            fx += bw + 8.0
        }
        y += pillH + 14.0

        // Liquid Glass sort capsule
        let sortH: CGFloat = 30.0
        let sortFit = self.sortButton.sizeThatFits(CGSize(width: 180.0, height: sortH))
        let sortW = max(106.0, ceil(sortFit.width) + 28.0)
        let sortFrame = CGRect(x: pad, y: y, width: sortW, height: sortH)
        self.sortGlassContainer.frame = sortFrame
        self.sortGlassContainer.update(size: sortFrame.size, isDark: isDark, transition: .immediate)
        self.sortGlassView.frame = CGRect(origin: .zero, size: sortFrame.size)
        self.sortGlassView.update(size: sortFrame.size, cornerRadius: sortH * 0.5, isDark: isDark, tintColor: .init(kind: .panel), isInteractive: true, transition: .immediate)
        self.sortButton.frame = sortFrame
        y += sortH + 12.0

        if abs(self.headerHost.frame.height - y) > 0.5 || abs(self.headerHost.frame.width - w) > 0.5 {
            self.headerHost.frame = CGRect(x: 0.0, y: 0.0, width: w, height: y)
            self.tableView.tableHeaderView = self.headerHost
        }

        self.emptyLabel.frame = CGRect(x: 32.0, y: y + 48.0, width: max(100.0, w - 64.0), height: 60.0)
    }

    // MARK: - Scroll (Progressive Top Blur)

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let offsetY = scrollView.contentOffset.y
        let t = max(0.0, min(1.0, (offsetY - 12.0) / 36.0))
        let smooth = t * t * (3.0 - 2.0 * t)
        self.topBlurHost.alpha = smooth
        self.compactNavTitle.alpha = smooth
        self.compactNavTitle.transform = CGAffineTransform(translationX: 0.0, y: (1.0 - smooth) * 6.0)
    }

    // MARK: - Actions

    private func addSpringTouch(to button: UIButton) {
        button.addTarget(self, action: #selector(self.btnDown(_:)), for: [.touchDown, .touchDragEnter])
        button.addTarget(self, action: #selector(self.btnUp(_:)), for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
    }

    @objc private func btnDown(_ sender: UIButton) {
        UIView.animate(withDuration: 0.10, delay: 0.0, options: [.allowUserInteraction], animations: {
            sender.transform = CGAffineTransform(scaleX: 0.92, y: 0.92)
        })
    }

    @objc private func btnUp(_ sender: UIButton) {
        UIView.animate(withDuration: 0.30, delay: 0.0, usingSpringWithDamping: 0.66, initialSpringVelocity: 0.5, options: [.allowUserInteraction], animations: {
            sender.transform = .identity
        })
    }

    @objc private func toggleSearchTapped() {
        self.isSearchExpanded.toggle()
        if !self.isSearchExpanded {
            self.searchField.text = ""
            self.searchQuery = ""
            self.searchField.resignFirstResponder()
            self.rebuildItems()
        }
        if let layout = self.lastLayout {
            UIView.animate(withDuration: 0.28, delay: 0.0, usingSpringWithDamping: 0.86, initialSpringVelocity: 0.4, options: [.allowUserInteraction], animations: {
                self.updateLayout(layout)
            })
        }
        if self.isSearchExpanded {
            self.searchField.becomeFirstResponder()
        }
    }

    @objc private func searchChanged() {
        self.searchQuery = self.searchField.text ?? ""
        self.rebuildItems()
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    @objc private func filterTapped(_ sender: UIButton) {
        self.filterMode = FilterMode(rawValue: sender.tag) ?? .all
        self.applyTheme()
        self.rebuildItems()
    }

    // MARK: - TableView

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return self.items.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let cell = tableView.dequeueReusableCell(withIdentifier: GGPlaylistLibraryCell.reuseId, for: indexPath) as? GGPlaylistLibraryCell else {
            return UITableViewCell()
        }
        let item = self.items[indexPath.row]
        let menu = self.buildMenu(for: item)
        cell.configure(
            context: self.context,
            peer: self.peerCache[item.peerId],
            isOwnPlaylist: item.kind == "ownSaved",
            title: item.title,
            subtitle: item.subtitle,
            isPinned: item.isPinned,
            isDownloaded: item.isDownloaded,
            accentColor: self.accentColor,
            theme: self.presentationData.theme,
            menu: menu
        )
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let item = self.items[indexPath.row]
        let source: GGAppleMusicPlaylistController.Source
        if item.kind == "ownSaved" {
            let ctx = self.ownSavedContext ?? ProfileSavedMusicContext(account: self.context.account, peerId: self.context.account.peerId)
            source = .savedMusic(peerId: self.context.account.peerId, context: ctx)
        } else if item.kind == "savedMusic" {
            let ctx = ProfileSavedMusicContext(account: self.context.account, peerId: item.peerId)
            source = .savedMusic(peerId: item.peerId, context: ctx)
        } else {
            source = .chat(chatLocation: .peer(id: item.peerId), peerId: item.peerId)
        }
        let playlistVC = GGAppleMusicPlaylistController(
            context: self.context,
            source: source,
            initialOrder: .regular,
            parentNavigationController: self.rootNav
        )
        if let rootNav = self.rootNav {
            rootNav.presentAppleMusicPlaylist(playlistVC)
        } else {
            self.push(playlistVC)
        }
    }

    func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        let item = self.items[indexPath.row]
        guard item.canRemove else {
            return nil
        }
        var actions: [UIContextualAction] = []
        let del = UIContextualAction(style: .destructive, title: self.isCyrillic ? "Удалить" : "Remove") { _, _, done in
            GGSavedPlaylistsStore.shared.remove(id: item.id)
            done(true)
        }
        actions.append(del)
        let pin = UIContextualAction(style: .normal, title: item.isPinned ? (self.isCyrillic ? "Открепить" : "Unpin") : (self.isCyrillic ? "Закрепить" : "Pin")) { _, _, done in
            GGSavedPlaylistsStore.shared.togglePin(id: item.id)
            done(true)
        }
        pin.backgroundColor = self.accentColor
        actions.append(pin)
        return UISwipeActionsConfiguration(actions: actions)
    }

    private func buildMenu(for item: LibraryItem) -> UIMenu? {
        guard item.canRemove else {
            return nil
        }
        let pinAction = UIAction(
            title: item.isPinned ? (self.isCyrillic ? "Открепить" : "Unpin") : (self.isCyrillic ? "Закрепить" : "Pin"),
            image: UIImage(systemName: item.isPinned ? "pin.slash" : "pin")
        ) { _ in
            GGSavedPlaylistsStore.shared.togglePin(id: item.id)
        }
        let removeAction = UIAction(
            title: self.isCyrillic ? "Убрать из плейлистов" : "Remove from Playlists",
            image: UIImage(systemName: "trash"),
            attributes: .destructive
        ) { _ in
            GGSavedPlaylistsStore.shared.remove(id: item.id)
        }
        return UIMenu(children: [pinAction, removeAction])
    }
}

// MARK: - Apple Liquid Glass Playlist Card Cell

private final class GGPlaylistLibraryCell: UITableViewCell {
    static let reuseId = "GGPlaylistLibraryCell"

    private let cardHost = UIView()
    private let cardGlassContainer = GlassBackgroundContainerView()
    private let cardGlassView = GlassBackgroundView()

    private let coverContainer = UIView()
    private let heartGradient = CAGradientLayer()
    private let heartIcon = UIImageView()
    private let avatarNode = AvatarNode(font: avatarPlaceholderFont(size: 22.0))

    private let titleLabel = UILabel()
    private let pinIcon = UIImageView()
    private let dlIcon = UIImageView()
    private let subtitleLabel = UILabel()
    private let chevronIcon = UIImageView()
    private let moreButton = UIButton(type: .system)

    private var isDarkTheme: Bool = true
    private var lastCardSize: CGSize = .zero

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        self.backgroundColor = .clear
        self.contentView.backgroundColor = .clear
        self.selectionStyle = .none

        self.cardHost.layer.cornerRadius = 18.0
        self.cardHost.layer.cornerCurve = .continuous
        self.cardHost.clipsToBounds = true
        self.contentView.addSubview(self.cardHost)

        self.cardGlassContainer.isUserInteractionEnabled = false
        self.cardHost.addSubview(self.cardGlassContainer)
        self.cardGlassContainer.contentView.addSubview(self.cardGlassView)

        self.coverContainer.layer.cornerRadius = 12.0
        self.coverContainer.layer.cornerCurve = .continuous
        self.coverContainer.clipsToBounds = true
        self.cardHost.addSubview(self.coverContainer)

        self.heartGradient.startPoint = CGPoint(x: 0.0, y: 0.0)
        self.heartGradient.endPoint = CGPoint(x: 1.0, y: 1.0)
        self.coverContainer.layer.addSublayer(self.heartGradient)

        let heartCfg = UIImage.SymbolConfiguration(pointSize: 22.0, weight: .bold)
        self.heartIcon.image = UIImage(systemName: "heart.fill", withConfiguration: heartCfg)
        self.heartIcon.tintColor = .white
        self.heartIcon.contentMode = .center
        self.coverContainer.addSubview(self.heartIcon)

        self.coverContainer.addSubview(self.avatarNode.view)

        self.titleLabel.font = UIFont.systemFont(ofSize: 16.5, weight: .semibold)
        self.titleLabel.lineBreakMode = .byTruncatingTail
        self.cardHost.addSubview(self.titleLabel)

        let badgeCfg = UIImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)
        self.pinIcon.image = UIImage(systemName: "pin.fill", withConfiguration: badgeCfg)
        self.pinIcon.contentMode = .scaleAspectFit
        self.cardHost.addSubview(self.pinIcon)

        self.dlIcon.image = UIImage(systemName: "arrow.down.circle.fill", withConfiguration: badgeCfg)
        self.dlIcon.contentMode = .scaleAspectFit
        self.cardHost.addSubview(self.dlIcon)

        self.subtitleLabel.font = UIFont.systemFont(ofSize: 13.5, weight: .regular)
        self.subtitleLabel.lineBreakMode = .byTruncatingTail
        self.cardHost.addSubview(self.subtitleLabel)

        let chevCfg = UIImage.SymbolConfiguration(pointSize: 13.0, weight: .semibold)
        self.chevronIcon.image = UIImage(systemName: "chevron.right", withConfiguration: chevCfg)
        self.chevronIcon.contentMode = .center
        self.cardHost.addSubview(self.chevronIcon)

        let moreCfg = UIImage.SymbolConfiguration(pointSize: 15.0, weight: .semibold)
        self.moreButton.setImage(UIImage(systemName: "ellipsis", withConfiguration: moreCfg), for: .normal)
        self.moreButton.showsMenuAsPrimaryAction = true
        self.cardHost.addSubview(self.moreButton)
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    override func setHighlighted(_ highlighted: Bool, animated: Bool) {
        super.setHighlighted(highlighted, animated: animated)
        let target: CGAffineTransform = highlighted ? CGAffineTransform(scaleX: 0.975, y: 0.975) : .identity
        let alpha: CGFloat = highlighted ? 0.86 : 1.0
        if animated {
            UIView.animate(withDuration: 0.16, delay: 0.0, options: [.allowUserInteraction, .beginFromCurrentState], animations: {
                self.cardHost.transform = target
                self.cardHost.alpha = alpha
            })
        } else {
            self.cardHost.transform = target
            self.cardHost.alpha = alpha
        }
    }

    func configure(
        context: AccountContext,
        peer: EnginePeer?,
        isOwnPlaylist: Bool,
        title: String,
        subtitle: String,
        isPinned: Bool,
        isDownloaded: Bool,
        accentColor: UIColor,
        theme: PresentationTheme,
        menu: UIMenu?
    ) {
        let isDark = theme.overallDarkAppearance
        self.isDarkTheme = isDark
        let primary = isDark ? UIColor.white : UIColor(rgb: 0x111318)
        let secondary = isDark ? UIColor(white: 1.0, alpha: 0.60) : UIColor(white: 0.0, alpha: 0.54)

        self.cardHost.layer.borderWidth = 0.5
        self.cardHost.layer.borderColor = (isDark ? UIColor(white: 1.0, alpha: 0.10) : UIColor(white: 0.0, alpha: 0.06)).cgColor

        self.heartGradient.colors = [
            accentColor.cgColor,
            accentColor.withAlphaComponent(0.68).cgColor
        ]
        self.heartGradient.isHidden = !isOwnPlaylist
        self.heartIcon.isHidden = !isOwnPlaylist
        self.heartIcon.tintColor = (GGPlaylistSettings.accentColor.value == "mono" && isDark) ? UIColor.black : .white
        self.avatarNode.view.isHidden = isOwnPlaylist
        if !isOwnPlaylist, let peer {
            self.avatarNode.setPeer(context: context, theme: theme, peer: peer, displayDimensions: CGSize(width: 54.0, height: 54.0))
        }
        self.coverContainer.backgroundColor = isDark ? UIColor(white: 1.0, alpha: 0.08) : UIColor(white: 0.0, alpha: 0.06)

        self.titleLabel.text = title
        self.titleLabel.textColor = primary
        self.subtitleLabel.text = subtitle
        self.subtitleLabel.textColor = secondary

        self.pinIcon.isHidden = !isPinned
        self.pinIcon.tintColor = accentColor
        self.dlIcon.isHidden = !isDownloaded
        self.dlIcon.tintColor = accentColor

        self.chevronIcon.tintColor = secondary.withAlphaComponent(0.65)
        self.chevronIcon.isHidden = (menu != nil)

        self.moreButton.tintColor = secondary
        self.moreButton.isHidden = (menu == nil)
        self.moreButton.menu = menu
        self.lastCardSize = .zero
        self.setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = self.contentView.bounds.width
        let h = self.contentView.bounds.height
        let cardFrame = CGRect(x: 16.0, y: 4.0, width: max(80.0, w - 32.0), height: max(40.0, h - 8.0))

        let savedTransform = self.cardHost.transform
        self.cardHost.transform = .identity
        self.cardHost.frame = cardFrame
        self.cardHost.transform = savedTransform

        if self.lastCardSize != cardFrame.size {
            self.lastCardSize = cardFrame.size
            let inner = CGRect(origin: .zero, size: cardFrame.size)
            self.cardGlassContainer.frame = inner
            self.cardGlassContainer.update(size: inner.size, isDark: self.isDarkTheme, transition: .immediate)
            self.cardGlassView.frame = inner
            self.cardGlassView.update(size: inner.size, cornerRadius: 18.0, isDark: self.isDarkTheme, tintColor: .init(kind: .panel), isInteractive: false, transition: .immediate)
        }

        let ch = cardFrame.height
        let cw = cardFrame.width
        let side: CGFloat = 54.0
        self.coverContainer.frame = CGRect(x: 11.0, y: floor((ch - side) * 0.5), width: side, height: side)
        self.heartGradient.frame = self.coverContainer.bounds
        self.heartIcon.frame = self.coverContainer.bounds
        self.avatarNode.frame = self.coverContainer.bounds
        self.avatarNode.updateSize(size: self.coverContainer.bounds.size)

        self.moreButton.frame = CGRect(x: cw - 42.0, y: 0.0, width: 38.0, height: ch)
        self.chevronIcon.frame = CGRect(x: cw - 34.0, y: 0.0, width: 24.0, height: ch)

        let tx = self.coverContainer.frame.maxX + 13.0
        let rightBound = self.moreButton.isHidden ? self.chevronIcon.frame.minX : self.moreButton.frame.minX
        let maxW = max(60.0, rightBound - tx - 4.0)
        self.titleLabel.frame = CGRect(x: tx, y: floor(ch * 0.5) - 21.0, width: maxW, height: 21.0)

        var sx = tx
        let sy = self.titleLabel.frame.maxY + 4.0
        if !self.pinIcon.isHidden {
            self.pinIcon.frame = CGRect(x: sx, y: sy + 2.0, width: 13.0, height: 13.0)
            sx += 17.0
        }
        if !self.dlIcon.isHidden {
            self.dlIcon.frame = CGRect(x: sx, y: sy + 2.0, width: 13.0, height: 13.0)
            sx += 17.0
        }
        self.subtitleLabel.frame = CGRect(x: sx, y: sy, width: max(40.0, (tx + maxW) - sx), height: 18.0)
    }
}
