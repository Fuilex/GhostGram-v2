import Foundation
import UIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramPresentationData
import AccountContext
import GGCore

/// Settings for the Apple Music playlist redesign (Beta).
public enum GGPlaylistSettings {
    public static let appleMusicPlaylist = GGSetting<Bool>("appearance.playlist.appleMusicRedesign", default: false)
    public static let accentColor = GGSetting<String>("appearance.playlist.accentColor", default: "theme")
    public static let followAppGlassInPlaylist = GGSetting<Bool>("appearance.playlist.followAppGlass", default: false)

    private static let mirrorKey = "gg.playlist.appleMusicRedesign"

    public static var isAppleMusicPlaylistEnabled: Bool {
        return GGPlaylistSettings.appleMusicPlaylist.value
    }

    public static func resolvedAccentColor(theme: PresentationTheme) -> UIColor {
        switch GGPlaylistSettings.accentColor.value {
        case "apple":
            return UIColor(red: 0.98, green: 0.176, blue: 0.282, alpha: 1.0)
        case "blue":
            return UIColor(red: 0.0, green: 0.478, blue: 1.0, alpha: 1.0)
        case "purple":
            return UIColor(red: 0.686, green: 0.322, blue: 0.871, alpha: 1.0)
        case "pink":
            return UIColor(red: 1.0, green: 0.176, blue: 0.333, alpha: 1.0)
        case "orange":
            return UIColor(red: 1.0, green: 0.584, blue: 0.0, alpha: 1.0)
        case "green":
            return UIColor(red: 0.204, green: 0.78, blue: 0.349, alpha: 1.0)
        case "mono":
            return theme.overallDarkAppearance ? UIColor.white : UIColor(red: 0.08, green: 0.08, blue: 0.10, alpha: 1.0)
        default:
            return theme.list.itemAccentColor
        }
    }

    public static func syncMirror() {
        UserDefaults.standard.set(GGPlaylistSettings.appleMusicPlaylist.value, forKey: GGPlaylistSettings.mirrorKey)
    }

    public static func declare() {
        let _ = GGPlaylistSettings.appleMusicPlaylist
        let _ = GGPlaylistSettings.accentColor
        let _ = GGPlaylistSettings.followAppGlassInPlaylist
        GGPlaylistSettings.syncMirror()
    }
}

/// Metadata record for a track downloaded for offline playback.
public struct GGOfflineTrackRecord: Codable, Equatable {
    public let fileId: Int64
    public let resourceId: String
    public let title: String
    public let artist: String
    public let duration: Int
    public let sizeBytes: Int64
    public let savedAt: Double

    public init(fileId: Int64, resourceId: String, title: String, artist: String, duration: Int, sizeBytes: Int64, savedAt: Double) {
        self.fileId = fileId
        self.resourceId = resourceId
        self.title = title
        self.artist = artist
        self.duration = duration
        self.sizeBytes = sizeBytes
        self.savedAt = savedAt
    }
}

/// Thread-safe index and download manager for offline cached music tracks.
/// Downloads directly into Telegram's `postbox.mediaBox` so native playback works 100% offline,
/// while tracking exact records so the user can inspect or clear all downloaded tracks in Settings.
public final class GGOfflineMusicStore {
    public static let shared = GGOfflineMusicStore()
    public static let didChangeNotification = Notification.Name("GGOfflineMusicStoreDidChange")

    private let lock = NSLock()
    private var recordsById: [Int64: GGOfflineTrackRecord] = [:]
    private var loaded = false

    private var activeBatchDisposables: [Disposable] = []
    private var isBatchDownloading = false

    private init() {
        self.loadFromDiskLocked()
    }

    private var indexURL: URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = caches.appendingPathComponent("gg_offline_music", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("index.json")
    }

    private func loadFromDiskLocked() {
        guard !self.loaded else {
            return
        }
        self.loaded = true
        guard let url = self.indexURL, let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([GGOfflineTrackRecord].self, from: data) else {
            return
        }
        for rec in decoded {
            self.recordsById[rec.fileId] = rec
        }
    }

    private func saveToDisk(_ snapshot: [GGOfflineTrackRecord]) {
        guard let url = self.indexURL else {
            return
        }
        DispatchQueue.global(qos: .utility).async {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    private func notifyChange() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: GGOfflineMusicStore.didChangeNotification, object: nil)
        }
    }

    public func allRecords() -> [GGOfflineTrackRecord] {
        self.lock.lock()
        let list = Array(self.recordsById.values).sorted(by: { $0.savedAt > $1.savedAt })
        self.lock.unlock()
        return list
    }

    public func isDownloaded(fileId: Int64) -> Bool {
        self.lock.lock()
        let exists = self.recordsById[fileId] != nil
        self.lock.unlock()
        return exists
    }

    public func totalSizeBytes() -> Int64 {
        self.lock.lock()
        let sum = self.recordsById.values.reduce(Int64(0)) { $0 + $1.sizeBytes }
        self.lock.unlock()
        return sum
    }

    public func count() -> Int {
        self.lock.lock()
        let c = self.recordsById.count
        self.lock.unlock()
        return c
    }

    public func recordDownloaded(file: TelegramMediaFile, actualSize: Int64? = nil) {
        let meta = GGOfflineMusicStore.extractMetadata(file)
        let size = actualSize ?? file.size ?? 0
        let record = GGOfflineTrackRecord(
            fileId: file.fileId.id,
            resourceId: file.resource.id.stringRepresentation,
            title: meta.title,
            artist: meta.artist,
            duration: meta.duration,
            sizeBytes: max(0, size),
            savedAt: Date().timeIntervalSince1970
        )
        self.lock.lock()
        self.recordsById[record.fileId] = record
        let snapshot = Array(self.recordsById.values)
        self.lock.unlock()
        self.saveToDisk(snapshot)
        self.notifyChange()
    }

    /// Downloads a single audio file into Telegram's mediaBox for offline playback.
    @discardableResult
    public func downloadTrack(
        context: AccountContext,
        file: TelegramMediaFile,
        reference: FileMediaReference,
        completion: @escaping (Bool) -> Void
    ) -> Disposable {
        let mediaBox = context.account.postbox.mediaBox
        let fetchSignal = fetchedMediaResource(
            mediaBox: mediaBox,
            userLocation: .other,
            userContentType: .audio,
            reference: reference.resourceReference(file.resource)
        )
        let statusSignal = mediaBox.resourceStatus(file.resource)
        let disposable = MetaDisposable()

        let checkAndFetch = (statusSignal
        |> take(1)
        |> deliverOnMainQueue).start(next: { [weak self] status in
            guard let self else {
                completion(false)
                return
            }
            if case .Local = status {
                let path = mediaBox.completedResourcePath(file.resource)
                let bytes = path.flatMap { (try? FileManager.default.attributesOfItem(atPath: $0)[.size] as? NSNumber)?.int64Value }
                self.recordDownloaded(file: file, actualSize: bytes)
                completion(true)
                return
            }
            disposable.set((fetchSignal
            |> deliverOnMainQueue).start(error: { _ in
                completion(false)
            }, completed: { [weak self] in
                guard let self else {
                    completion(false)
                    return
                }
                let path = mediaBox.completedResourcePath(file.resource)
                let bytes = path.flatMap { (try? FileManager.default.attributesOfItem(atPath: $0)[.size] as? NSNumber)?.int64Value }
                self.recordDownloaded(file: file, actualSize: bytes)
                completion(true)
            }))
        })

        return ActionDisposable {
            checkAndFetch.dispose()
            disposable.dispose()
        }
    }

    /// Downloads a list of tracks with low concurrency (2 at a time) so battery and UI stay smooth.
    public func downloadAll(
        context: AccountContext,
        items: [(file: TelegramMediaFile, reference: FileMediaReference)],
        progress: @escaping (_ completed: Int, _ total: Int) -> Void,
        completion: @escaping () -> Void
    ) {
        self.cancelBatchDownload()
        let pending = items.filter { !self.isDownloaded(fileId: $0.file.fileId.id) }
        let total = items.count
        var completed = total - pending.count
        progress(completed, total)
        guard !pending.isEmpty else {
            completion()
            return
        }

        self.isBatchDownloading = true
        var nextIndex = 0
        var inFlight = 0
        let maxConcurrent = 2

        func pump() {
            guard self.isBatchDownloading else {
                return
            }
            if completed >= total && inFlight == 0 {
                self.isBatchDownloading = false
                self.activeBatchDisposables.removeAll()
                completion()
                return
            }
            while inFlight < maxConcurrent && nextIndex < pending.count {
                let item = pending[nextIndex]
                nextIndex += 1
                inFlight += 1
                let d = self.downloadTrack(context: context, file: item.file, reference: item.reference, completion: { _ in
                    inFlight -= 1
                    completed += 1
                    progress(min(completed, total), total)
                    if self.isBatchDownloading {
                        pump()
                    }
                })
                self.activeBatchDisposables.append(d)
            }
        }
        pump()
    }

    public func cancelBatchDownload() {
        self.isBatchDownloading = false
        for d in self.activeBatchDisposables {
            d.dispose()
        }
        self.activeBatchDisposables.removeAll()
    }

    public func removeTrack(fileId: Int64, context: AccountContext) {
        self.lock.lock()
        let removed = self.recordsById.removeValue(forKey: fileId)
        let snapshot = Array(self.recordsById.values)
        self.lock.unlock()
        self.saveToDisk(snapshot)
        if let removed {
            let resId = MediaResourceId(removed.resourceId)
            let _ = context.account.postbox.mediaBox.removeCachedResources([resId]).start()
        }
        self.notifyChange()
    }

    public func clearAll(context: AccountContext) {
        self.cancelBatchDownload()
        self.lock.lock()
        let removed = Array(self.recordsById.values)
        self.recordsById.removeAll()
        self.lock.unlock()
        self.saveToDisk([])
        if !removed.isEmpty {
            let ids = Array(Set(removed.map { MediaResourceId($0.resourceId) }))
            let _ = context.account.postbox.mediaBox.removeCachedResources(ids).start()
        }
        self.notifyChange()
    }

    public static func extractMetadata(_ file: TelegramMediaFile) -> (title: String, artist: String, duration: Int) {
        var title: String?
        var artist: String?
        var duration = 0
        for attr in file.attributes {
            if case let .Audio(_, dur, audioTitle, performer, _) = attr {
                duration = Int(dur)
                if let audioTitle, !audioTitle.isEmpty {
                    title = audioTitle
                }
                if let performer, !performer.isEmpty {
                    artist = performer
                }
                break
            }
        }
        let resolvedTitle = title ?? file.fileName ?? "Unknown Track"
        let resolvedArtist = artist ?? "Unknown Artist"
        return (resolvedTitle, resolvedArtist, duration)
    }

    public static func formattedByteCount(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: max(0, bytes))
    }

    public static func formattedDuration(_ seconds: Int) -> String {
        let s = max(0, seconds)
        let m = s / 60
        let rem = s % 60
        return String(format: "%d:%02d", m, rem)
    }
}

// MARK: - Saved Playlists Store (for Library / Playlists Tab + Pinning)

public struct GGSavedPlaylistRecord: Codable, Equatable {
    public let id: String
    public let kind: String // "savedMusic" or "chat"
    public let peerId: Int64
    public var title: String
    public var subtitle: String
    public var trackCount: Int
    public var isPinned: Bool
    public let savedAt: Double

    public init(id: String, kind: String, peerId: Int64, title: String, subtitle: String, trackCount: Int, isPinned: Bool = false, savedAt: Double = Date().timeIntervalSince1970) {
        self.id = id
        self.kind = kind
        self.peerId = peerId
        self.title = title
        self.subtitle = subtitle
        self.trackCount = trackCount
        self.isPinned = isPinned
        self.savedAt = savedAt
    }

    public static func makeId(kind: String, peerId: Int64) -> String {
        return "\(kind):\(peerId)"
    }
}

public final class GGSavedPlaylistsStore {
    public static let shared = GGSavedPlaylistsStore()
    public static let didChangeNotification = Notification.Name("GGSavedPlaylistsStoreDidChange")

    private let lock = NSLock()
    private var recordsById: [String: GGSavedPlaylistRecord] = [:]
    private var loaded = false

    private init() {
        self.loadLocked()
    }

    private var fileURL: URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = caches.appendingPathComponent("gg_offline_music", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("saved_playlists.json")
    }

    private func loadLocked() {
        guard !self.loaded else {
            return
        }
        self.loaded = true
        guard let url = self.fileURL, let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([GGSavedPlaylistRecord].self, from: data) else {
            return
        }
        for rec in decoded {
            self.recordsById[rec.id] = rec
        }
    }

    private func saveToDisk(_ snapshot: [GGSavedPlaylistRecord]) {
        guard let url = self.fileURL else {
            return
        }
        DispatchQueue.global(qos: .utility).async {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    private func notifyChange() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: GGSavedPlaylistsStore.didChangeNotification, object: nil)
        }
    }

    public func all() -> [GGSavedPlaylistRecord] {
        self.lock.lock()
        let list = Array(self.recordsById.values).sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned {
                return lhs.isPinned && !rhs.isPinned
            }
            return lhs.savedAt > rhs.savedAt
        }
        self.lock.unlock()
        return list
    }

    public func isSaved(id: String) -> Bool {
        self.lock.lock()
        let exists = self.recordsById[id] != nil
        self.lock.unlock()
        return exists
    }

    public func save(_ record: GGSavedPlaylistRecord) {
        self.lock.lock()
        var updated = record
        if let existing = self.recordsById[record.id] {
            updated.isPinned = existing.isPinned
        }
        self.recordsById[updated.id] = updated
        let snapshot = Array(self.recordsById.values)
        self.lock.unlock()
        self.saveToDisk(snapshot)
        self.notifyChange()
    }

    public func remove(id: String) {
        self.lock.lock()
        self.recordsById.removeValue(forKey: id)
        let snapshot = Array(self.recordsById.values)
        self.lock.unlock()
        self.saveToDisk(snapshot)
        self.notifyChange()
    }

    public func togglePin(id: String) {
        self.lock.lock()
        if var rec = self.recordsById[id] {
            rec.isPinned.toggle()
            self.recordsById[id] = rec
        }
        let snapshot = Array(self.recordsById.values)
        self.lock.unlock()
        self.saveToDisk(snapshot)
        self.notifyChange()
    }
}
