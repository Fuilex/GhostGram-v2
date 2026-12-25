import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import LegacyMediaPickerUI

/// Handles `ghostgramv2://share-handoff` and `tg://gg-share-handoff` launched by the Share Extension
/// when running under a sideloaded certificate without an App Group container.
enum GGShareHandoff {
    private static var lastHandledAt: TimeInterval = 0.0

    private struct ManifestItem: Codable {
        var index: Int
        var kind: String
        var fileName: String
        var mimeType: String
        var text: String?
    }

    private struct StagedItem {
        var kind: String
        var fileName: String
        var mimeType: String
        var fileURL: URL?
        var data: Data?
        var text: String?
    }

    static func handlePendingPasteboardIfPresent(context: AccountContext, navigationController: NavigationController) {
        let now = CACurrentMediaTime()
        guard now - GGShareHandoff.lastHandledAt > 1.5 else {
            return
        }
        guard UIPasteboard.general.contains(pasteboardTypes: ["org.ghostgram.share.manifest"]) else {
            return
        }
        GGShareHandoff.presentFromPasteboard(context: context, navigationController: navigationController)
    }

    static func handleURL(_ url: URL, context: AccountContext, navigationController: NavigationController) -> Bool {
        let scheme = url.scheme?.lowercased() ?? ""
        let host = url.host?.lowercased() ?? ""
        let isHandoff = (
            (scheme == "ghostgram" || scheme == "ghostgramv2" || scheme == "gg") && host == "share-handoff"
        ) || (scheme == "tg" && host == "gg-share-handoff")
        guard isHandoff else {
            return false
        }
        GGShareHandoff.presentFromPasteboard(context: context, navigationController: navigationController)
        return true
    }

    private static func presentFromPasteboard(context: AccountContext, navigationController: NavigationController) {
        let now = CACurrentMediaTime()
        guard now - GGShareHandoff.lastHandledAt > 1.5 else {
            return
        }
        let pasteboard = UIPasteboard.general
        guard let manifestData = pasteboard.data(forPasteboardType: "org.ghostgram.share.manifest"),
              let manifest = try? JSONDecoder().decode([ManifestItem].self, from: manifestData),
              !manifest.isEmpty else {
            return
        }
        GGShareHandoff.lastHandledAt = now

        let stagingRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("gg-share-handoff", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: stagingRoot, withIntermediateDirectories: true)

        var staged: [StagedItem] = []
        for entry in manifest {
            if entry.kind == "text" {
                if let text = entry.text, !text.isEmpty {
                    staged.append(StagedItem(kind: "text", fileName: "", mimeType: "text/plain", fileURL: nil, data: nil, text: text))
                }
                continue
            }
            guard let blob = pasteboard.data(forPasteboardType: "org.ghostgram.share.blob.\(entry.index)"), !blob.isEmpty else {
                continue
            }
            let safeName = (entry.fileName as NSString).lastPathComponent
            let resolvedName = safeName.isEmpty ? "file-\(entry.index).bin" : safeName
            let targetURL = stagingRoot.appendingPathComponent("\(entry.index)-\(resolvedName)")
            do {
                try blob.write(to: targetURL, options: .atomic)
                staged.append(StagedItem(kind: entry.kind, fileName: resolvedName, mimeType: entry.mimeType, fileURL: targetURL, data: blob, text: nil))
            } catch {
                continue
            }
        }

        if pasteboard.contains(pasteboardTypes: ["org.ghostgram.share.manifest"]) {
            pasteboard.items = []
        }

        guard !staged.isEmpty else {
            return
        }

        let controller = context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(
            context: context,
            filter: [.onlyWriteable, .excludeDisabled],
            selectForumThreads: true
        ))
        controller.peerSelected = { [weak controller] peer, threadId in
            controller?.dismiss()

            var messages: [EnqueueMessage] = []
            for item in staged {
                if item.kind == "text", let text = item.text {
                    messages.append(.message(
                        text: text,
                        attributes: [],
                        inlineStickers: [:],
                        mediaReference: nil,
                        threadId: threadId,
                        replyToMessageId: nil,
                        replyToStoryId: nil,
                        localGroupingKey: nil,
                        correlationId: nil,
                        bubbleUpEmojiOrStickersets: []
                    ))
                    continue
                }

                if item.kind == "image", let data = item.data, let image = UIImage(data: data) {
                    let upright = image.fixedOrientation()
                    if let jpegData = upright.jpegData(compressionQuality: 0.88) {
                        let resourceId = Int64.random(in: Int64.min ... Int64.max)
                        let resource = LocalFileMediaResource(fileId: resourceId)
                        context.engine.resources.storeResourceData(id: EngineMediaResource.Id(resource.id), data: jpegData)
                        let dimensions = PixelDimensions(
                            width: max(1, Int32(round(upright.size.width * upright.scale))),
                            height: max(1, Int32(round(upright.size.height * upright.scale)))
                        )
                        let representation = TelegramMediaImageRepresentation(
                            dimensions: dimensions,
                            resource: resource,
                            progressiveSizes: [],
                            immediateThumbnailData: nil,
                            hasVideo: false,
                            isPersonal: false
                        )
                        let media = TelegramMediaImage(
                            imageId: EngineMedia.Id(namespace: Namespaces.Media.LocalImage, id: Int64.random(in: Int64.min ... Int64.max)),
                            representations: [representation],
                            immediateThumbnailData: nil,
                            reference: nil,
                            partialReference: nil,
                            flags: []
                        )
                        messages.append(.message(
                            text: "",
                            attributes: [],
                            inlineStickers: [:],
                            mediaReference: .standalone(media: media),
                            threadId: threadId,
                            replyToMessageId: nil,
                            replyToStoryId: nil,
                            localGroupingKey: nil,
                            correlationId: nil,
                            bubbleUpEmojiOrStickersets: []
                        ))
                        continue
                    }
                }

                if let fileURL = item.fileURL {
                    let randomId = Int64.random(in: Int64.min ... Int64.max)
                    let ext = (item.fileName as NSString).pathExtension
                    let mimeType = item.mimeType.isEmpty ? guessMimeTypeByFileExtension(ext) : item.mimeType
                    let fileSize = item.data.map { Int64($0.count) }
                    let file = TelegramMediaFile(
                        fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: randomId),
                        partialReference: nil,
                        resource: LocalFileReferenceMediaResource(localFilePath: fileURL.path, randomId: randomId),
                        previewRepresentations: [],
                        videoThumbnails: [],
                        immediateThumbnailData: nil,
                        mimeType: mimeType,
                        size: fileSize,
                        attributes: [.FileName(fileName: item.fileName)],
                        alternativeRepresentations: []
                    )
                    messages.append(.message(
                        text: "",
                        attributes: [],
                        inlineStickers: [:],
                        mediaReference: .standalone(media: file),
                        threadId: threadId,
                        replyToMessageId: nil,
                        replyToStoryId: nil,
                        localGroupingKey: nil,
                        correlationId: nil,
                        bubbleUpEmojiOrStickersets: []
                    ))
                }
            }

            guard !messages.isEmpty else {
                return
            }
            let _ = enqueueMessages(account: context.account, peerId: peer.id, messages: messages).startStandalone()
            context.sharedContext.navigateToChatController(NavigateToChatControllerParams(
                navigationController: navigationController,
                context: context,
                chatLocation: .peer(peer),
                forceOpenChat: true
            ))
        }

        navigationController.pushViewController(controller)
        return true
    }
}
