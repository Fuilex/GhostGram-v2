import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramPresentationData
import AccountContext
import ComponentFlow
import GlassBackgroundComponent
import GGCore

/// Settings screen listing all tracks downloaded for offline listening, with per-track deletion
/// (including UIKit Liquid Glass `...` menu) and a one-tap "Clear All" action.
final class GGOfflineTracksController: ViewController, UITableViewDataSource, UITableViewDelegate {
    private let context: AccountContext
    private var presentationData: PresentationData
    private var presentationDataDisposable: Disposable?
    private var storeObserver: NSObjectProtocol?

    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let headerContainer = UIView()
    private let summaryGlassContainer = GlassBackgroundContainerView()
    private let summaryGlassView = GlassBackgroundView()
    private let summaryCountLabel = UILabel()
    private let summarySizeLabel = UILabel()
    private let clearButton = UIButton(type: .system)

    private let emptyLabel = UILabel()

    private var tracks: [GGOfflineTrackRecord] = []
    private var lastLayout: ContainerViewLayout?

    init(context: AccountContext) {
        self.context = context
        self.presentationData = context.sharedContext.currentPresentationData.with { $0 }
        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationData: self.presentationData))
        let isCyrillic = GGStrings.Appearance.Profile.musicDisplay.unicodeScalars.contains(where: { (0x0400...0x04FF).contains($0.value) })
        self.title = isCyrillic ? "Скачанные треки" : "Downloaded Tracks"

        self.presentationDataDisposable = (context.sharedContext.presentationData
        |> deliverOnMainQueue).start(next: { [weak self] data in
            guard let self else {
                return
            }
            self.presentationData = data
            self.navigationBar?.updatePresentationData(NavigationBarPresentationData(presentationData: data), transition: .immediate)
            self.applyTheme()
        })

        self.storeObserver = NotificationCenter.default.addObserver(
            forName: GGOfflineMusicStore.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.reloadData()
        }
    }

    required init(coder aDecoder: NSCoder) {
        preconditionFailure()
    }

    deinit {
        self.presentationDataDisposable?.dispose()
        if let observer = self.storeObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private var isCyrillic: Bool {
        return GGStrings.Appearance.Profile.musicDisplay.unicodeScalars.contains(where: { (0x0400...0x04FF).contains($0.value) })
    }

    override func loadDisplayNode() {
        self.displayNode = ASDisplayNode()

        self.tableView.dataSource = self
        self.tableView.delegate = self
        self.tableView.register(GGOfflineTrackCell.self, forCellReuseIdentifier: GGOfflineTrackCell.reuseId)
        self.tableView.rowHeight = 62.0
        self.tableView.separatorInset = UIEdgeInsets(top: 0.0, left: 62.0, bottom: 0.0, right: 16.0)
        self.displayNode.view.addSubview(self.tableView)

        self.summaryGlassContainer.isUserInteractionEnabled = false
        self.headerContainer.addSubview(self.summaryGlassContainer)
        self.summaryGlassContainer.contentView.addSubview(self.summaryGlassView)

        self.summaryCountLabel.font = UIFont.systemFont(ofSize: 17.0, weight: .semibold)
        self.headerContainer.addSubview(self.summaryCountLabel)

        self.summarySizeLabel.font = UIFont.systemFont(ofSize: 13.5, weight: .regular)
        self.headerContainer.addSubview(self.summarySizeLabel)

        var btnConfig = UIButton.Configuration.filled()
        btnConfig.baseBackgroundColor = UIColor(rgb: 0xFF3B30).withAlphaComponent(0.16)
        btnConfig.baseForegroundColor = UIColor(rgb: 0xFF3B30)
        btnConfig.cornerStyle = .capsule
        var titleAttr = AttributedString(self.isCyrillic ? "Очистить все" : "Clear All")
        titleAttr.font = UIFont.systemFont(ofSize: 14.0, weight: .semibold)
        btnConfig.attributedTitle = titleAttr
        self.clearButton.configuration = btnConfig
        self.clearButton.addTarget(self, action: #selector(self.clearAllTapped), for: .touchUpInside)
        self.headerContainer.addSubview(self.clearButton)

        self.emptyLabel.font = UIFont.systemFont(ofSize: 15.0, weight: .regular)
        self.emptyLabel.textAlignment = .center
        self.emptyLabel.numberOfLines = 0
        self.emptyLabel.text = self.isCyrillic
            ? "Здесь появятся треки, скачанные для оффлайн прослушивания из плейлиста"
            : "Tracks downloaded for offline listening from playlists will appear here"
        self.displayNode.view.addSubview(self.emptyLabel)

        self.reloadData()
        self.applyTheme()
        self.displayNodeDidLoad()
    }

    private func reloadData() {
        self.tracks = GGOfflineMusicStore.shared.allRecords()
        let count = self.tracks.count
        let sizeText = GGOfflineMusicStore.formattedByteCount(GGOfflineMusicStore.shared.totalSizeBytes())
        self.summaryCountLabel.text = self.isCyrillic ? "Треков: \(count)" : "\(count) Tracks"
        self.summarySizeLabel.text = self.isCyrillic ? "Занято в кэше: \(sizeText)" : "Cache size: \(sizeText)"
        self.clearButton.isEnabled = count > 0
        self.clearButton.alpha = count > 0 ? 1.0 : 0.45
        self.emptyLabel.isHidden = count > 0
        self.tableView.reloadData()
        if let layout = self.lastLayout {
            self.updateLayout(layout)
        }
    }

    private func applyTheme() {
        guard self.isNodeLoaded else {
            return
        }
        let theme = self.presentationData.theme
        self.displayNode.backgroundColor = theme.list.blocksBackgroundColor
        self.tableView.backgroundColor = theme.list.blocksBackgroundColor
        self.tableView.separatorColor = theme.list.itemBlocksSeparatorColor
        self.summaryCountLabel.textColor = theme.list.itemPrimaryTextColor
        self.summarySizeLabel.textColor = theme.list.itemSecondaryTextColor
        self.emptyLabel.textColor = theme.list.itemSecondaryTextColor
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
        let top = self.navigationLayout(layout: layout).navigationFrame.maxY
        let tableFrame = CGRect(x: 0.0, y: top, width: layout.size.width, height: max(0.0, layout.size.height - top))
        self.tableView.frame = tableFrame
        self.tableView.contentInset = UIEdgeInsets(top: 0.0, left: 0.0, bottom: layout.intrinsicInsets.bottom + 20.0, right: 0.0)

        let isDark = self.presentationData.theme.overallDarkAppearance
        let sideInset: CGFloat = 16.0 + layout.safeInsets.left
        let headerH: CGFloat = 96.0
        self.headerContainer.frame = CGRect(x: 0.0, y: 0.0, width: layout.size.width, height: headerH)
        let cardFrame = CGRect(x: sideInset, y: 12.0, width: max(120.0, layout.size.width - sideInset * 2.0), height: 74.0)
        self.summaryGlassContainer.frame = cardFrame
        self.summaryGlassContainer.update(size: cardFrame.size, isDark: isDark, transition: .immediate)
        self.summaryGlassView.frame = CGRect(origin: .zero, size: cardFrame.size)
        self.summaryGlassView.update(size: cardFrame.size, cornerRadius: 22.0, isDark: isDark, tintColor: .init(kind: .panel), isInteractive: false, transition: .immediate)

        let btnW: CGFloat = 126.0
        let btnH: CGFloat = 34.0
        self.clearButton.frame = CGRect(x: cardFrame.maxX - btnW - 14.0, y: cardFrame.midY - btnH * 0.5, width: btnW, height: btnH)
        let textW = max(60.0, self.clearButton.frame.minX - (cardFrame.minX + 18.0) - 10.0)
        self.summaryCountLabel.frame = CGRect(x: cardFrame.minX + 18.0, y: cardFrame.minY + 16.0, width: textW, height: 22.0)
        self.summarySizeLabel.frame = CGRect(x: cardFrame.minX + 18.0, y: self.summaryCountLabel.frame.maxY + 3.0, width: textW, height: 18.0)

        self.tableView.tableHeaderView = self.headerContainer

        self.emptyLabel.frame = CGRect(
            x: 36.0,
            y: top + headerH + 64.0,
            width: max(100.0, layout.size.width - 72.0),
            height: 60.0
        )
    }

    @objc private func clearAllTapped() {
        guard !self.tracks.isEmpty else {
            return
        }
        let alert = UIAlertController(
            title: self.isCyrillic ? "Очистить скачанные треки?" : "Clear Downloaded Tracks?",
            message: self.isCyrillic
                ? "Все оффлайн копии треков будут удалены из кэша устройства."
                : "All offline copies of tracks will be removed from device cache.",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: self.isCyrillic ? "Отмена" : "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: self.isCyrillic ? "Очистить" : "Clear", style: .destructive, handler: { [weak self] _ in
            guard let self else {
                return
            }
            GGOfflineMusicStore.shared.clearAll(context: self.context)
        }))
        self.context.sharedContext.applicationBindings.presentNativeController(alert)
    }

    // MARK: - UITableViewDataSource & Delegate

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return self.tracks.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let cell = tableView.dequeueReusableCell(withIdentifier: GGOfflineTrackCell.reuseId, for: indexPath) as? GGOfflineTrackCell else {
            return UITableViewCell()
        }
        let record = self.tracks[indexPath.row]
        cell.configure(
            record: record,
            theme: self.presentationData.theme,
            isCyrillic: self.isCyrillic,
            onDelete: { [weak self] in
                guard let self else {
                    return
                }
                GGOfflineMusicStore.shared.removeTrack(fileId: record.fileId, context: self.context)
            }
        )
        return cell
    }

    func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        let record = self.tracks[indexPath.row]
        let deleteAction = UIContextualAction(style: .destructive, title: self.isCyrillic ? "Удалить" : "Delete") { [weak self] _, _, done in
            guard let self else {
                done(false)
                return
            }
            GGOfflineMusicStore.shared.removeTrack(fileId: record.fileId, context: self.context)
            done(true)
        }
        return UISwipeActionsConfiguration(actions: [deleteAction])
    }
}

private final class GGOfflineTrackCell: UITableViewCell {
    static let reuseId = "GGOfflineTrackCell"

    private let iconBox = UIView()
    private let iconGlyph = UIImageView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let sizeLabel = UILabel()
    private let moreButton = UIButton(type: .system)

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        self.selectionStyle = .none

        self.iconBox.layer.cornerRadius = 9.0
        self.iconBox.layer.cornerCurve = .continuous
        self.contentView.addSubview(self.iconBox)

        let cfg = UIImage.SymbolConfiguration(pointSize: 16.0, weight: .semibold)
        self.iconGlyph.image = UIImage(systemName: "music.note", withConfiguration: cfg)
        self.iconGlyph.contentMode = .center
        self.iconBox.addSubview(self.iconGlyph)

        self.titleLabel.font = UIFont.systemFont(ofSize: 15.5, weight: .medium)
        self.titleLabel.lineBreakMode = .byTruncatingTail
        self.contentView.addSubview(self.titleLabel)

        self.subtitleLabel.font = UIFont.systemFont(ofSize: 13.0, weight: .regular)
        self.subtitleLabel.lineBreakMode = .byTruncatingTail
        self.contentView.addSubview(self.subtitleLabel)

        self.sizeLabel.font = UIFont.systemFont(ofSize: 12.5, weight: .medium)
        self.sizeLabel.textAlignment = .right
        self.contentView.addSubview(self.sizeLabel)

        let moreCfg = UIImage.SymbolConfiguration(pointSize: 15.0, weight: .semibold)
        self.moreButton.setImage(UIImage(systemName: "ellipsis", withConfiguration: moreCfg), for: .normal)
        self.moreButton.showsMenuAsPrimaryAction = true
        self.contentView.addSubview(self.moreButton)
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    func configure(record: GGOfflineTrackRecord, theme: PresentationTheme, isCyrillic: Bool, onDelete: @escaping () -> Void) {
        self.backgroundColor = theme.list.itemBlocksBackgroundColor
        let accent = GGPlaylistSettings.resolvedAccentColor(theme: theme)
        self.iconBox.backgroundColor = accent.withAlphaComponent(theme.overallDarkAppearance ? 0.18 : 0.12)
        self.iconGlyph.tintColor = accent
        self.titleLabel.text = record.title
        self.titleLabel.textColor = theme.list.itemPrimaryTextColor
        let dur = GGOfflineMusicStore.formattedDuration(record.duration)
        self.subtitleLabel.text = "\(record.artist), \(dur)"
        self.subtitleLabel.textColor = theme.list.itemSecondaryTextColor
        self.sizeLabel.text = GGOfflineMusicStore.formattedByteCount(record.sizeBytes)
        self.sizeLabel.textColor = theme.list.itemSecondaryTextColor
        self.moreButton.tintColor = theme.list.itemSecondaryTextColor

        let deleteAction = UIAction(
            title: isCyrillic ? "Удалить из оффлайн" : "Remove Offline",
            image: UIImage(systemName: "trash"),
            attributes: .destructive
        ) { _ in
            onDelete()
        }
        self.moreButton.menu = UIMenu(children: [deleteAction])
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = self.contentView.bounds.width
        let h = self.contentView.bounds.height
        self.iconBox.frame = CGRect(x: 14.0, y: floor((h - 40.0) * 0.5), width: 40.0, height: 40.0)
        self.iconGlyph.frame = self.iconBox.bounds

        self.moreButton.frame = CGRect(x: w - 40.0, y: 0.0, width: 34.0, height: h)
        self.sizeLabel.frame = CGRect(x: self.moreButton.frame.minX - 66.0, y: 0.0, width: 62.0, height: h)

        let textX = self.iconBox.frame.maxX + 12.0
        let textW = max(60.0, self.sizeLabel.frame.minX - textX - 8.0)
        self.titleLabel.frame = CGRect(x: textX, y: 11.0, width: textW, height: 20.0)
        self.subtitleLabel.frame = CGRect(x: textX, y: self.titleLabel.frame.maxY + 2.0, width: textW, height: 17.0)
    }
}
