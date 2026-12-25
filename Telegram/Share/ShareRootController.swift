import UIKit
import UniformTypeIdentifiers
import PasscodeCore
import TelegramUI
import BuildConfig
import ShareExtensionContext
import SwiftSignalKit
import TelegramCore

@objc(ShareRootController)
class ShareRootController: UIViewController {
    private var impl: ShareRootControllerImpl?
    private var isSideloadHandoff = false
    private var didStartSideloadHandoff = false
    private var handoffStatusLabel: UILabel?
    private var handoffSpinner: UIActivityIndicatorView?
    private var handoffOpenButton: UIButton?
    private var handoffCancelButton: UIButton?
    private var handoffReady = false
    
    override init(nibName nibNameOrNil: String?, bundle nibBundleOrNil: Bundle?) {
        super.init(nibName: nibNameOrNil, bundle: nibBundleOrNil)
        
        self.modalPresentationStyle = .fullScreen
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func loadView() {
        super.loadView()
        
        if self.impl == nil {
            let appBundleIdentifier = Bundle.main.bundleIdentifier!
            guard let lastDotRange = appBundleIdentifier.range(of: ".", options: [.backwards]) else {
                return
            }
            
            let baseAppBundleId = String(appBundleIdentifier[..<lastDotRange.lowerBound])
            
            let buildConfig = BuildConfig(baseAppBundleId: baseAppBundleId)
            
            let languagesCategory = "ios"
            
            let appGroupName = "group.\(baseAppBundleId)"
            try! PasscodeEnvironment.shared.configure(PasscodeConfiguration(appGroupIdentifier: appGroupName, processRole: .appExtension))
            let maybeAppGroupUrl = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupName)
            
            guard let appGroupUrl = maybeAppGroupUrl else {
                // GHOST: Sideloaded personal/GBox cert has no App Group container.
                // Hand off shared items to the main GhostGram v2 app via local-only pasteboard + URL scheme.
                self.isSideloadHandoff = true
                self.setupSideloadHandoffView()
                return
            }
            
            let rootPath = appGroupUrl.path + "/telegram-data"
            
            let deviceSpecificEncryptionParameters = BuildConfig.deviceSpecificEncryptionParameters(rootPath, baseAppBundleId: baseAppBundleId)
            let encryptionParameters: (Data, Data) = (deviceSpecificEncryptionParameters.key, deviceSpecificEncryptionParameters.salt)
            
            let appVersion = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "unknown"
            
            self.impl = ShareRootControllerImpl(initializationData: ShareRootControllerInitializationData(appBundleId: baseAppBundleId, appBuildType: buildConfig.isAppStoreBuild ? .public : .internal, appGroupPath: appGroupUrl.path, apiId: buildConfig.apiId, apiHash: buildConfig.apiHash, languagesCategory: languagesCategory, encryptionParameters: encryptionParameters, appVersion: appVersion, bundleData: buildConfig.bundleData(withAppToken: nil, tokenType: nil, tokenEnvironment: nil, signatureDict: nil), useBetaFeatures: !buildConfig.isAppStoreBuild, makeTempContext: { accountManager, appLockContext, applicationBindings, InitialPresentationDataAndSettings, networkArguments in
                return makeTempContext(
                    sharedContainerPath: appGroupUrl.path,
                    rootPath: rootPath,
                    appGroupPath: appGroupUrl.path,
                    accountManager: accountManager,
                    appLockContext: appLockContext,
                    encryptionParameters: EngineValueBoxEncryptionParameters(
                        forceEncryptionIfNoSet: false,
                        key: EngineValueBoxEncryptionParameters.Key(data: encryptionParameters.0)!,
                        salt: EngineValueBoxEncryptionParameters.Salt(data: encryptionParameters.1)!
                    ),
                    applicationBindings: applicationBindings,
                    initialPresentationDataAndSettings: InitialPresentationDataAndSettings,
                    networkArguments: networkArguments,
                    buildConfig: buildConfig
                )
            }), getExtensionContext: { [weak self] in
                return self?.extensionContext
            })
            
            self.impl?.openUrl = { [weak self] url in
                guard let self, let url = URL(string: url) else {
                    return
                }
                let _ = self.openURL(url)
            }
        }
        
        self.impl?.loadView()
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        self.impl?.viewWillAppear()
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if self.isSideloadHandoff && !self.didStartSideloadHandoff {
            self.didStartSideloadHandoff = true
            self.performSideloadHandoff()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        self.impl?.viewWillDisappear()
    }
    
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        self.impl?.viewWillDisappear()
    }
    
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        self.impl?.viewDidLayoutSubviews(view: self.view, traitCollection: self.traitCollection)
    }
    
    @objc func openURL(_ url: URL) -> Bool {
        var responder: UIResponder? = self
        while responder != nil {
            if let application = responder as? UIApplication {
                if #available(iOS 18.0, *) {
                    application.open(url, options: [:], completionHandler: nil)
                    return true
                } else {
                    return application.perform(#selector(openURL(_:)), with: url) != nil
                }
            }
            responder = responder?.next
        }
        return false
    }

    // MARK: - Sideload Share Handoff

    private struct SideloadShareManifestItem: Codable {
        var index: Int
        var kind: String
        var fileName: String
        var mimeType: String
        var text: String?
    }

    private func setupSideloadHandoffView() {
        self.view.backgroundColor = UIColor.systemBackground
        let container = UIStackView()
        container.axis = .vertical
        container.alignment = .center
        container.spacing = 14.0
        container.translatesAutoresizingMaskIntoConstraints = false

        let spinner = UIActivityIndicatorView(style: .large)
        spinner.startAnimating()
        self.handoffSpinner = spinner
        container.addArrangedSubview(spinner)

        let label = UILabel()
        label.text = "GhostGram v2"
        label.font = UIFont.systemFont(ofSize: 16.0, weight: .medium)
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.numberOfLines = 2
        self.handoffStatusLabel = label
        container.addArrangedSubview(label)

        var openConfig = UIButton.Configuration.filled()
        openConfig.title = "Open GhostGram v2"
        openConfig.cornerStyle = .capsule
        openConfig.contentInsets = NSDirectionalEdgeInsets(top: 12.0, leading: 24.0, bottom: 12.0, trailing: 24.0)
        let openButton = UIButton(configuration: openConfig)
        openButton.isHidden = true
        openButton.addTarget(self, action: #selector(self.openHandoffAppTapped), for: .touchUpInside)
        self.handoffOpenButton = openButton
        container.addArrangedSubview(openButton)

        var cancelConfig = UIButton.Configuration.plain()
        cancelConfig.title = "Cancel"
        let cancelButton = UIButton(configuration: cancelConfig)
        cancelButton.isHidden = true
        cancelButton.addTarget(self, action: #selector(self.cancelHandoffTapped), for: .touchUpInside)
        self.handoffCancelButton = cancelButton
        container.addArrangedSubview(cancelButton)

        self.view.addSubview(container)
        NSLayoutConstraint.activate([
            container.centerXAnchor.constraint(equalTo: self.view.centerXAnchor),
            container.centerYAnchor.constraint(equalTo: self.view.centerYAnchor),
            container.leadingAnchor.constraint(greaterThanOrEqualTo: self.view.leadingAnchor, constant: 24.0),
            container.trailingAnchor.constraint(lessThanOrEqualTo: self.view.trailingAnchor, constant: -24.0)
        ])
    }

    private func performSideloadHandoff() {
        let inputItems = (self.extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        let group = DispatchGroup()
        let lock = NSLock()
        var collected: [(kind: String, fileName: String, mimeType: String, data: Data?, text: String?)] = []
        let maxBytesPerItem = 45 * 1024 * 1024

        func appendItem(kind: String, fileName: String, mimeType: String, data: Data?, text: String?) {
            lock.lock()
            collected.append((kind: kind, fileName: fileName, mimeType: mimeType, data: data, text: text))
            lock.unlock()
        }

        func readFileURL(_ url: URL) -> (data: Data, fileName: String, mimeType: String, kind: String)? {
            let scoped = url.startAccessingSecurityScopedResource()
            defer {
                if scoped {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), !data.isEmpty, data.count <= maxBytesPerItem else {
                return nil
            }
            let fileName = url.lastPathComponent.isEmpty ? "file.bin" : url.lastPathComponent
            let ext = (fileName as NSString).pathExtension.lowercased()
            let utType = UTType(filenameExtension: ext)
            let mimeType = utType?.preferredMIMEType ?? "application/octet-stream"
            let kind: String
            if utType?.conforms(to: .image) == true && utType != .gif {
                kind = "image"
            } else if utType?.conforms(to: .movie) == true || utType?.conforms(to: .video) == true {
                kind = "video"
            } else {
                kind = "file"
            }
            return (data, fileName, mimeType, kind)
        }

        var hadProviders = false
        for extItem in inputItems {
            let attachments = extItem.attachments ?? []
            if attachments.isEmpty {
                if let text = extItem.attributedContentText?.string, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    appendItem(kind: "text", fileName: "", mimeType: "text/plain", data: nil, text: text)
                }
                continue
            }
            for provider in attachments {
                hadProviders = true
                let registered = provider.registeredTypeIdentifiers
                let suggestedBase = provider.suggestedName?.trimmingCharacters(in: .whitespacesAndNewlines)

                if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                    group.enter()
                    provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                        var resolvedURL: URL?
                        if let url = item as? URL {
                            resolvedURL = url
                        } else if let data = item as? Data, let str = String(data: data, encoding: .utf8) {
                            resolvedURL = URL(string: str)
                        } else if let str = item as? String {
                            resolvedURL = URL(string: str)
                        }
                        if let url = resolvedURL, let loaded = readFileURL(url) {
                            appendItem(kind: loaded.kind, fileName: loaded.fileName, mimeType: loaded.mimeType, data: loaded.data, text: nil)
                            group.leave()
                        } else {
                            let fallbackType = registered.first(where: { $0 != UTType.fileURL.identifier }) ?? UTType.item.identifier
                            provider.loadFileRepresentation(forTypeIdentifier: fallbackType) { copyUrl, _ in
                                defer { group.leave() }
                                if let copyUrl, let loaded = readFileURL(copyUrl) {
                                    appendItem(kind: loaded.kind, fileName: loaded.fileName, mimeType: loaded.mimeType, data: loaded.data, text: nil)
                                }
                            }
                        }
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
                    group.enter()
                    provider.loadFileRepresentation(forTypeIdentifier: UTType.movie.identifier) { url, _ in
                        defer { group.leave() }
                        if let url, let loaded = readFileURL(url) {
                            appendItem(kind: "video", fileName: loaded.fileName, mimeType: loaded.mimeType, data: loaded.data, text: nil)
                        }
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                    group.enter()
                    provider.loadItem(forTypeIdentifier: UTType.image.identifier, options: nil) { item, _ in
                        defer { group.leave() }
                        if let url = item as? URL, let loaded = readFileURL(url) {
                            appendItem(kind: "image", fileName: loaded.fileName, mimeType: loaded.mimeType, data: loaded.data, text: nil)
                        } else if let data = item as? Data, !data.isEmpty, data.count <= maxBytesPerItem {
                            let name = (suggestedBase?.isEmpty == false ? suggestedBase! : "image") + ".jpg"
                            appendItem(kind: "image", fileName: name, mimeType: "image/jpeg", data: data, text: nil)
                        } else if let image = item as? UIImage, let jpeg = image.jpegData(compressionQuality: 0.9), jpeg.count <= maxBytesPerItem {
                            let name = (suggestedBase?.isEmpty == false ? suggestedBase! : "image") + ".jpg"
                            appendItem(kind: "image", fileName: name, mimeType: "image/jpeg", data: jpeg, text: nil)
                        }
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    group.enter()
                    provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, _ in
                        defer { group.leave() }
                        let url = (item as? URL) ?? (item as? String).flatMap(URL.init(string:))
                        if let url {
                            if url.isFileURL, let loaded = readFileURL(url) {
                                appendItem(kind: loaded.kind, fileName: loaded.fileName, mimeType: loaded.mimeType, data: loaded.data, text: nil)
                            } else {
                                appendItem(kind: "text", fileName: "", mimeType: "text/plain", data: nil, text: url.absoluteString)
                            }
                        }
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                    group.enter()
                    provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
                        defer { group.leave() }
                        if let text = item as? String, !text.isEmpty {
                            appendItem(kind: "text", fileName: "", mimeType: "text/plain", data: nil, text: text)
                        }
                    }
                } else if let firstType = registered.first {
                    group.enter()
                    provider.loadFileRepresentation(forTypeIdentifier: firstType) { url, _ in
                        if let url, let loaded = readFileURL(url) {
                            appendItem(kind: loaded.kind, fileName: loaded.fileName, mimeType: loaded.mimeType, data: loaded.data, text: nil)
                            group.leave()
                        } else {
                            provider.loadDataRepresentation(forTypeIdentifier: firstType) { data, _ in
                                defer { group.leave() }
                                if let data, !data.isEmpty, data.count <= maxBytesPerItem {
                                    let utType = UTType(firstType)
                                    let ext = utType?.preferredFilenameExtension ?? "bin"
                                    let baseName = (suggestedBase?.isEmpty == false ? suggestedBase! : "file")
                                    let fileName = baseName.contains(".") ? baseName : "\(baseName).\(ext)"
                                    let mimeType = utType?.preferredMIMEType ?? "application/octet-stream"
                                    appendItem(kind: "file", fileName: fileName, mimeType: mimeType, data: data, text: nil)
                                }
                            }
                        }
                    }
                }
            }
        }

        let finish: () -> Void = { [weak self] in
            guard let self else {
                return
            }
            lock.lock()
            let items = collected
            lock.unlock()

            guard !items.isEmpty else {
                self.handoffSpinner?.stopAnimating()
                self.handoffSpinner?.isHidden = true
                self.handoffStatusLabel?.text = "Could not load file (over 45 MB or unsupported)"
                self.handoffCancelButton?.isHidden = false
                return
            }

            var manifest: [SideloadShareManifestItem] = []
            var pasteboardDict: [String: Any] = [:]
            for (idx, entry) in items.enumerated() {
                manifest.append(SideloadShareManifestItem(
                    index: idx,
                    kind: entry.kind,
                    fileName: entry.fileName,
                    mimeType: entry.mimeType,
                    text: entry.text
                ))
                if let data = entry.data {
                    pasteboardDict["org.ghostgram.share.blob.\(idx)"] = data
                }
            }
            if let manifestData = try? JSONEncoder().encode(manifest) {
                pasteboardDict["org.ghostgram.share.manifest"] = manifestData
                UIPasteboard.general.setItems([pasteboardDict], options: [
                    .localOnly: true,
                    .expirationDate: Date().addingTimeInterval(180.0)
                ])
            }

            self.handoffReady = true
            self.launchHandoffURLs(candidates: [
                "ghostgramv2://share-handoff",
                "ghostgram://share-handoff",
                "gg://share-handoff",
                "tg://gg-share-handoff"
            ], index: 0)
        }

        if hadProviders {
            group.notify(queue: .main, execute: finish)
        } else {
            DispatchQueue.main.async(execute: finish)
        }
    }

    private func launchHandoffURLs(candidates: [String], index: Int) {
        guard index < candidates.count else {
            self.handoffSpinner?.stopAnimating()
            self.handoffSpinner?.isHidden = true
            self.handoffStatusLabel?.text = "Tap to open GhostGram v2"
            self.handoffOpenButton?.isHidden = false
            self.handoffCancelButton?.isHidden = false
            return
        }
        guard let url = URL(string: candidates[index]) else {
            self.launchHandoffURLs(candidates: candidates, index: index + 1)
            return
        }
        self.openHandoffURLAsync(url) { [weak self] success in
            guard let self else {
                return
            }
            if success {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) { [weak self] in
                    self?.extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
                }
            } else {
                self.launchHandoffURLs(candidates: candidates, index: index + 1)
            }
        }
    }

    private func openHandoffURLAsync(_ url: URL, completion: @escaping (Bool) -> Void) {
        var responder: UIResponder? = self
        while let current = responder {
            if let application = current as? UIApplication {
                if #available(iOS 18.0, *) {
                    application.open(url, options: [:]) { success in
                        DispatchQueue.main.async {
                            completion(success)
                        }
                    }
                    return
                } else {
                    let opened = application.perform(#selector(openURL(_:)), with: url) != nil
                    DispatchQueue.main.async {
                        completion(opened)
                    }
                    return
                }
            }
            responder = current.next
        }
        if let extContext = self.extensionContext {
            extContext.open(url) { success in
                DispatchQueue.main.async {
                    completion(success)
                }
            }
        } else {
            completion(false)
        }
    }

    @objc private func openHandoffAppTapped() {
        guard self.handoffReady else {
            return
        }
        self.launchHandoffURLs(candidates: [
            "ghostgramv2://share-handoff",
            "ghostgram://share-handoff",
            "gg://share-handoff",
            "tg://gg-share-handoff"
        ], index: 0)
    }

    @objc private func cancelHandoffTapped() {
        self.extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
    }
}
