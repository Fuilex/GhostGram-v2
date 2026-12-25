import Foundation
import UIKit
import ObjectiveC
import PhotosUI
import UniformTypeIdentifiers
import Display
import GGCore
import GGSettingsUI
import GGAppearanceSettings

/// In-process color picker for one color setting (`GGColorPickerSheet`).
enum GGColorPicker {
    static func present(context: GGMenuContext, setting: GGSetting<String>, fallback: UIColor) {
        let initialColor: UIColor
        if let rgb = ggAppearanceParseColor(setting.value) {
            initialColor = UIColor(rgb: rgb)
        } else {
            initialColor = fallback
        }
        let picker = GGColorPickerSheet.makeController(
            initialColor: initialColor,
            theme: context.presentationData.theme,
            strings: context.presentationData.strings,
            onApply: { picked in
                guard let comps = GGColorPickerSheet.srgbComponents(of: picked) else {
                    return
                }
                let hex = ggAppearanceColorString((comps.r << 16) | (comps.g << 8) | comps.b)
                if setting.value != hex {
                    setting.set(hex)
                }
            }
        )
        context.presentNative(picker)
    }
}

/// File and photo pickers for animated backgrounds. The delegates live as long as their picker
/// (associated object); the work after a pick runs off the main thread.
enum GGPickers {
    private static var key: UInt8 = 0

    static func pickBackground(context: GGMenuContext, kind: GGAnimatedBackgroundKind) {
        let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: GGStrings.Appearance.Background.fromPhotos, style: .default, handler: { _ in
            GGPickers.pickBackgroundFromPhotos(context: context, kind: kind)
        }))
        sheet.addAction(UIAlertAction(title: GGStrings.Appearance.Background.fromFiles, style: .default, handler: { _ in
            GGPickers.pickBackgroundFromFiles(context: context, kind: kind)
        }))
        sheet.addAction(UIAlertAction(title: context.presentationData.strings.Common_Cancel, style: .cancel, handler: nil))
        context.presentNative(sheet)
    }

    private static func startImport(_ url: URL, context: GGMenuContext, kind: GGAnimatedBackgroundKind, cleanup: (() -> Void)?) {
        context.presentToast(GGStrings.Appearance.Background.preparing)
        GGAnimatedBackgrounds.importFile(at: url, kind: kind, completion: { success in
            cleanup?()
            context.presentToast(success ? GGStrings.Appearance.Background.ready : GGStrings.Appearance.Background.failed)
        })
    }

    private static func pickBackgroundFromFiles(context: GGMenuContext, kind: GGAnimatedBackgroundKind) {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.gif, .movie, .mpeg4Movie, .quickTimeMovie], asCopy: true)
        picker.allowsMultipleSelection = false
        let delegate = GGDocumentPickerDelegate(pick: { url in
            GGPickers.startImport(url, context: context, kind: kind, cleanup: {
                try? FileManager.default.removeItem(at: url)
            })
        })
        picker.delegate = delegate
        objc_setAssociatedObject(picker, &GGPickers.key, delegate, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        context.presentNative(picker)
    }

    /// «Добавить шрифт…»: a font file from Files (owner 2026-10-27). The picked copy is temporary;
    /// GGCustomFonts copies it into the app's container.
    static func pickFont(context: GGMenuContext) {
        var types: [UTType] = [.font]
        for fileExtension in ["ttf", "otf", "ttc"] {
            if let type = UTType(filenameExtension: fileExtension), !types.contains(type) {
                types.append(type)
            }
        }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = false
        let delegate = GGDocumentPickerDelegate(pick: { url in
            GGCustomFonts.importFont(at: url, completion: { result in
                try? FileManager.default.removeItem(at: url)
                switch result {
                case let .added(font):
                    context.presentToast(GGStrings.Appearance.Font.added(name: font.familyName))
                case .notAFont:
                    context.presentToast(GGStrings.Appearance.Font.notAFont)
                case .tooMany:
                    context.presentToast(GGStrings.Appearance.Font.tooMany)
                }
            })
        })
        picker.delegate = delegate
        objc_setAssociatedObject(picker, &GGPickers.key, delegate, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        context.presentNative(picker)
    }

    private static func pickBackgroundFromPhotos(context: GGMenuContext, kind: GGAnimatedBackgroundKind) {
        var configuration = PHPickerConfiguration()
        configuration.selectionLimit = 1
        configuration.filter = .any(of: [.videos, .images])
        let picker = PHPickerViewController(configuration: configuration)
        let delegate = GGPhotoPickerDelegate(pick: { url in
            GGPickers.startImport(url, context: context, kind: kind, cleanup: {
                try? FileManager.default.removeItem(at: url)
            })
        }, failed: {
            context.presentToast(GGStrings.Appearance.Background.failed)
        })
        picker.delegate = delegate
        objc_setAssociatedObject(picker, &GGPickers.key, delegate, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        context.presentNative(picker)
    }
}

private final class GGDocumentPickerDelegate: NSObject, UIDocumentPickerDelegate {
    private let pick: (URL) -> Void

    init(pick: @escaping (URL) -> Void) {
        self.pick = pick
        super.init()
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        if let url = urls.first {
            self.pick(url)
        }
    }
}

/// Photos hands out GIFs as images: the GIF representation is asked for first, then a movie. The
/// provided file is temporary, so it is copied before the callback returns.
private final class GGPhotoPickerDelegate: NSObject, PHPickerViewControllerDelegate {
    private let pick: (URL) -> Void
    private let failed: () -> Void

    init(pick: @escaping (URL) -> Void, failed: @escaping () -> Void) {
        self.pick = pick
        self.failed = failed
        super.init()
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let provider = results.first?.itemProvider else {
            return
        }
        let typeIdentifier: String
        let fileExtension: String
        if provider.hasItemConformingToTypeIdentifier(UTType.gif.identifier) {
            typeIdentifier = UTType.gif.identifier
            fileExtension = "gif"
        } else if provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
            typeIdentifier = UTType.movie.identifier
            fileExtension = "mov"
        } else {
            self.failed()
            return
        }
        let pick = self.pick
        let failed = self.failed
        provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { url, _ in
            guard let url else {
                DispatchQueue.main.async {
                    failed()
                }
                return
            }
            let copyURL = FileManager.default.temporaryDirectory.appendingPathComponent("gg-background-\(UInt32.random(in: 0 ... UInt32.max)).\(fileExtension)")
            do {
                try FileManager.default.copyItem(at: url, to: copyURL)
            } catch {
                DispatchQueue.main.async {
                    failed()
                }
                return
            }
            DispatchQueue.main.async {
                pick(copyURL)
            }
        }
    }
}
