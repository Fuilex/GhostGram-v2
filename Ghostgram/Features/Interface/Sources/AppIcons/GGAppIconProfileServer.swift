import Foundation
import UIKit
import Network

/// Stores the last cropped custom Home Screen icon and its label inside the Ghostgram interface directory.
enum GGCustomAppIconStore {
    private static let folderName = "customAppIcon"
    private static let imageFileName = "icon.png"
    private static let labelFileName = "label.txt"

    static func load() -> (image: UIImage, pngData: Data, label: String)? {
        guard let dir = ggInterfaceDirectory(self.folderName) else {
            return nil
        }
        let imagePath = (dir as NSString).appendingPathComponent(self.imageFileName)
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: imagePath)),
              let image = UIImage(data: data) else {
            return nil
        }
        let labelPath = (dir as NSString).appendingPathComponent(self.labelFileName)
        let savedLabel = (try? String(contentsOfFile: labelPath, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let label = savedLabel.isEmpty ? "Ghostgram" : savedLabel
        return (image, data, label)
    }

    static func save(pngData: Data, label: String) {
        guard let dir = ggInterfaceDirectory(self.folderName) else {
            return
        }
        let imageURL = URL(fileURLWithPath: (dir as NSString).appendingPathComponent(self.imageFileName))
        let labelURL = URL(fileURLWithPath: (dir as NSString).appendingPathComponent(self.labelFileName))
        let cleanLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        try? pngData.write(to: imageURL, options: .atomic)
        try? (cleanLabel.isEmpty ? "Ghostgram" : cleanLabel).write(to: labelURL, atomically: true, encoding: .utf8)
    }
}

/// Builds a valid iOS Configuration Profile (`.mobileconfig`) containing a removable Home Screen Web Clip
/// bound to Ghostgram's current `CFBundleIdentifier` so tapping it launches Ghostgram directly.
enum GGAppIconProfileBuilder {
    static func buildProfileData(pngData: Data, label: String) -> Data? {
        let bundleId = Bundle.main.bundleIdentifier ?? "ph.telegra.Telegraph"
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanLabel = trimmed.isEmpty ? "Ghostgram" : trimmed
        let clipUUID = UUID().uuidString
        let profileUUID = UUID().uuidString

        let webClipPayload: [String: Any] = [
            "FullScreen": true,
            "Icon": pngData,
            "IgnoreManifestScope": true,
            "IsRemovable": true,
            "Label": cleanLabel,
            "PayloadDescription": "Custom Ghostgram Home Screen Icon",
            "PayloadDisplayName": cleanLabel,
            "PayloadIdentifier": "\(bundleId).gg.webclip.\(clipUUID)",
            "PayloadOrganization": "Ghostgram",
            "PayloadType": "com.apple.webClip.managed",
            "PayloadUUID": clipUUID,
            "PayloadVersion": 1,
            "Precomposed": true,
            "TargetApplicationBundleIdentifier": bundleId,
            "URL": "tg://"
        ]

        let rootProfile: [String: Any] = [
            "PayloadContent": [webClipPayload],
            "PayloadDescription": "Adds a custom Ghostgram icon to your Home Screen",
            "PayloadDisplayName": "Ghostgram (\(cleanLabel))",
            "PayloadIdentifier": "\(bundleId).gg.iconprofile.\(profileUUID)",
            "PayloadOrganization": "Ghostgram",
            "PayloadRemovalDisallowed": false,
            "PayloadType": "Configuration",
            "PayloadUUID": profileUUID,
            "PayloadVersion": 1
        ]

        return try? PropertyListSerialization.data(fromPropertyList: rootProfile, format: .xml, options: 0)
    }

    static func writeTemporaryProfileFile(profileData: Data) -> URL? {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("GhostgramIcon.mobileconfig")
        do {
            try profileData.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }
}

/// Ephemeral loopback-only HTTP server (`127.0.0.1`) that serves a generated `.mobileconfig` to Safari
/// so iOS opens the native "Download Configuration Profile" flow with zero external servers.
final class GGAppIconProfileServer {
    static let shared = GGAppIconProfileServer()

    private let queue = DispatchQueue(label: "org.ghostgram.interface.iconProfileServer")
    private var listener: NWListener?
    private var currentProfileData: Data = Data()
    private var shutdownWorkItem: DispatchWorkItem?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    private init() {
    }

    func serveAndOpen(profileData: Data, completion: @escaping (Bool) -> Void) {
        self.queue.async { [weak self] in
            guard let self else {
                DispatchQueue.main.async { completion(false) }
                return
            }
            self.stopLocked()
            self.currentProfileData = profileData

            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let task = UIApplication.shared.beginBackgroundTask(withName: "gg.appIconProfile") { [weak self] in
                    self?.queue.async {
                        self?.stopLocked()
                    }
                }
                self.queue.async {
                    self.backgroundTask = task
                }
            }

            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: NWEndpoint.Host("127.0.0.1"), port: .any)

            let listener: NWListener
            do {
                listener = try NWListener(using: parameters)
            } catch {
                self.stopLocked()
                DispatchQueue.main.async { completion(false) }
                return
            }

            var didComplete = false
            let finishOnce: (Bool) -> Void = { ok in
                if didComplete { return }
                didComplete = true
                DispatchQueue.main.async {
                    completion(ok)
                }
            }

            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    guard let port = listener.port?.rawValue, port > 0,
                          let url = URL(string: "http://127.0.0.1:\(port)/GhostgramIcon.mobileconfig") else {
                        self.stopLocked()
                        finishOnce(false)
                        return
                    }
                    DispatchQueue.main.async { [weak self] in
                        UIApplication.shared.open(url, options: [:]) { opened in
                            self?.queue.async {
                                finishOnce(opened)
                            }
                        }
                    }
                case .failed:
                    self.stopLocked()
                    finishOnce(false)
                case .cancelled:
                    finishOnce(false)
                default:
                    break
                }
            }

            listener.newConnectionHandler = { [weak self] connection in
                self?.handleConnection(connection)
            }

            self.listener = listener
            listener.start(queue: self.queue)

            let shutdown = DispatchWorkItem { [weak self] in
                self?.stopLocked()
            }
            self.shutdownWorkItem = shutdown
            self.queue.asyncAfter(deadline: .now() + 25.0, execute: shutdown)
        }
    }

    private func handleConnection(_ connection: NWConnection) {
        let payload = self.currentProfileData
        connection.start(queue: self.queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { data, _, _, _ in
            let requestLine: String
            if let data, let text = String(data: data, encoding: .utf8) {
                requestLine = text.components(separatedBy: "\r\n").first ?? ""
            } else {
                requestLine = ""
            }

            let responseData: Data
            if requestLine.contains("GhostgramIcon.mobileconfig") || requestLine.hasPrefix("GET / ") {
                let headers = [
                    "HTTP/1.1 200 OK",
                    "Content-Type: application/x-apple-aspen-config",
                    "Content-Disposition: attachment; filename=\"GhostgramIcon.mobileconfig\"",
                    "Content-Length: \(payload.count)",
                    "Cache-Control: no-store, no-cache, must-revalidate",
                    "Connection: close",
                    "",
                    ""
                ].joined(separator: "\r\n")
                var full = Data(headers.utf8)
                full.append(payload)
                responseData = full
            } else {
                let notFound = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                responseData = Data(notFound.utf8)
            }

            connection.send(content: responseData, completion: .contentProcessed { _ in
                connection.cancel()
            })
        }
    }

    private func stopLocked() {
        self.shutdownWorkItem?.cancel()
        self.shutdownWorkItem = nil
        self.listener?.stateUpdateHandler = nil
        self.listener?.newConnectionHandler = nil
        self.listener?.cancel()
        self.listener = nil
        let taskToEnd = self.backgroundTask
        self.backgroundTask = .invalid
        if taskToEnd != .invalid {
            DispatchQueue.main.async {
                UIApplication.shared.endBackgroundTask(taskToEnd)
            }
        }
    }
}
