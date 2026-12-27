import Foundation
import UIKit
import Darwin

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

/// Builds a valid iOS Configuration Profile (`.mobileconfig`) containing a removable Home Screen Web Clip.
/// Uses `FullScreen = false` with `TargetApplicationBundleIdentifier` + `tg://` so tapping the installed
/// Home Screen icon launches Ghostgram cleanly instead of opening an empty WebClip webview.
enum GGAppIconProfileBuilder {
    static func buildProfileData(pngData: Data, label: String) -> Data? {
        let bundleId = Bundle.main.bundleIdentifier ?? "ph.telegra.Telegraph"
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanLabel = trimmed.isEmpty ? "Ghostgram" : trimmed
        let clipUUID = UUID().uuidString
        let profileUUID = UUID().uuidString

        let webClipPayload: [String: Any] = [
            "FullScreen": false,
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

/// Pure POSIX loopback (`127.0.0.1`) HTTP server that serves an installer landing page + `.mobileconfig`
/// profile to Safari without triggering iOS Local Network permission prompts, keeping a foreground-acquired
/// background task alive while Safari downloads the profile.
final class GGAppIconProfileServer {
    static let shared = GGAppIconProfileServer()

    private let stateLock = NSLock()
    private let acceptQueue = DispatchQueue(label: "org.ghostgram.interface.iconProfileAccept", qos: .userInitiated)
    private var serverFd: Int32 = -1
    private var generation: UInt64 = 0
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var shutdownWorkItem: DispatchWorkItem?

    private init() {
    }

    func serveAndOpen(profileData: Data, label: String, completion: @escaping (Bool) -> Void) {
        if Thread.isMainThread {
            self.startOnMain(profileData: profileData, label: label, completion: completion)
        } else {
            DispatchQueue.main.async { [weak self] in
                guard let self else {
                    completion(false)
                    return
                }
                self.startOnMain(profileData: profileData, label: label, completion: completion)
            }
        }
    }

    private func startOnMain(profileData: Data, label: String, completion: @escaping (Bool) -> Void) {
            // Acquire background execution time synchronously BEFORE switching to Safari.
            let bgTask = UIApplication.shared.beginBackgroundTask(withName: "gg.appIconProfile") { [weak self] in
                self?.stop()
            }

            let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
            guard fd >= 0 else {
                if bgTask != .invalid {
                    UIApplication.shared.endBackgroundTask(bgTask)
                }
                completion(false)
                return
            }

            var reuse: Int32 = 1
            Darwin.setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
            var noSigPipe: Int32 = 1
            Darwin.setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = 0
            addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

            let bindResult = withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            guard bindResult == 0, Darwin.listen(fd, 8) == 0 else {
                Darwin.close(fd)
                if bgTask != .invalid {
                    UIApplication.shared.endBackgroundTask(bgTask)
                }
                completion(false)
                return
            }

            var boundAddr = sockaddr_in()
            var boundLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let nameResult = withUnsafeMutablePointer(to: &boundAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.getsockname(fd, sockPtr, &boundLen)
                }
            }
            let port = UInt16(bigEndian: boundAddr.sin_port)
            guard nameResult == 0, port > 0,
                  let installURL = URL(string: "http://127.0.0.1:\(port)/") else {
                Darwin.close(fd)
                if bgTask != .invalid {
                    UIApplication.shared.endBackgroundTask(bgTask)
                }
                completion(false)
                return
            }

            self.stop()

            self.stateLock.lock()
            self.generation &+= 1
            let activeGen = self.generation
            self.serverFd = fd
            self.backgroundTask = bgTask
            let shutdown = DispatchWorkItem { [weak self] in
                self?.stop(ifGeneration: activeGen)
            }
            self.shutdownWorkItem = shutdown
            self.stateLock.unlock()

            let htmlPage = Self.makeLandingHTML(label: label, port: port)
            self.acceptQueue.async { [weak self] in
                self?.acceptLoop(listenFd: fd, generation: activeGen, profileData: profileData, htmlData: Data(htmlPage.utf8))
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 45.0, execute: shutdown)

            UIApplication.shared.open(installURL, options: [:]) { opened in
                DispatchQueue.main.async {
                    completion(opened)
                }
            }
    }

    private func acceptLoop(listenFd: Int32, generation: UInt64, profileData: Data, htmlData: Data) {
        while self.isCurrent(generation: generation) {
            var clientAddr = sockaddr_in()
            var clientLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let clientFd = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.accept(listenFd, sockPtr, &clientLen)
                }
            }
            if clientFd < 0 {
                break
            }
            var noSigPipe: Int32 = 1
            Darwin.setsockopt(clientFd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
            var tv = timeval(tv_sec: 4, tv_usec: 0)
            Darwin.setsockopt(clientFd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
            Darwin.setsockopt(clientFd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

            Self.handleClient(clientFd, profileData: profileData, htmlData: htmlData)
            Darwin.close(clientFd)
        }
    }

    private static func handleClient(_ clientFd: Int32, profileData: Data, htmlData: Data) {
        var buffer = [UInt8](repeating: 0, count: 4096)
        let bytesRead = Darwin.recv(clientFd, &buffer, buffer.count, 0)
        guard bytesRead > 0 else {
            return
        }
        let requestText = String(bytes: buffer[0 ..< bytesRead], encoding: .utf8) ?? ""
        let firstLine = requestText.components(separatedBy: "\r\n").first ?? ""
        let parts = firstLine.split(separator: " ")
        let method = parts.first.map(String.init) ?? "GET"
        let path = parts.count > 1 ? String(parts[1]) : "/"
        let isHead = method.uppercased() == "HEAD"

        let headers: String
        let body: Data
        if path.contains("GhostgramIcon.mobileconfig") {
            headers = [
                "HTTP/1.1 200 OK",
                "Content-Type: application/x-apple-aspen-config",
                "Content-Disposition: attachment; filename=\"GhostgramIcon.mobileconfig\"",
                "Content-Length: \(profileData.count)",
                "Cache-Control: no-store, no-cache, must-revalidate",
                "Connection: close",
                "",
                ""
            ].joined(separator: "\r\n")
            body = isHead ? Data() : profileData
        } else if path == "/" || path.hasPrefix("/?") {
            headers = [
                "HTTP/1.1 200 OK",
                "Content-Type: text/html; charset=utf-8",
                "Content-Length: \(htmlData.count)",
                "Cache-Control: no-store, no-cache, must-revalidate",
                "Connection: close",
                "",
                ""
            ].joined(separator: "\r\n")
            body = isHead ? Data() : htmlData
        } else {
            headers = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            body = Data()
        }

        var response = Data(headers.utf8)
        response.append(body)
        Self.writeAll(clientFd, data: response)
    }

    private static func writeAll(_ fd: Int32, data: Data) {
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var total = 0
            while total < data.count {
                let written = Darwin.send(fd, base.advanced(by: total), data.count - total, 0)
                if written <= 0 {
                    break
                }
                total += written
            }
        }
    }

    private static func makeLandingHTML(label: String, port: UInt16) -> String {
        let escaped = label
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
        return """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
        <title>Ghostgram Icon</title>
        <style>
        body{margin:0;padding:32px 22px;background:#0a0a0c;color:#fff;font-family:-apple-system,BlinkMacSystemFont,sans-serif;text-align:center}
        .card{max-width:360px;margin:40px auto;background:#17171c;border-radius:22px;padding:26px 20px;border:1px solid rgba(255,255,255,.08)}
        h1{font-size:20px;margin:0 0 8px}
        p{font-size:14px;line-height:1.45;color:rgba(255,255,255,.72);margin:0 0 18px}
        a.btn{display:block;padding:14px 18px;border-radius:14px;background:#007aff;color:#fff;text-decoration:none;font-weight:600;font-size:16px}
        .hint{margin-top:16px;font-size:12px;color:rgba(255,255,255,.45)}
        </style>
        </head>
        <body>
        <div class="card">
        <h1>\(escaped)</h1>
        <p>Нажмите «Разрешить», затем откройте Настройки iOS -> Профиль загружен -> Установить.<br><br>Tap Allow, then open iOS Settings -> Profile Downloaded -> Install.</p>
        <a class="btn" href="/GhostgramIcon.mobileconfig">Установить профиль / Install Profile</a>
        <div class="hint">Открывайте в Safari (http://127.0.0.1:\(port)/)</div>
        </div>
        <script>setTimeout(function(){window.location.href="/GhostgramIcon.mobileconfig";},250);</script>
        </body>
        </html>
        """
    }

    private func isCurrent(generation: UInt64) -> Bool {
        self.stateLock.lock()
        let ok = self.generation == generation && self.serverFd >= 0
        self.stateLock.unlock()
        return ok
    }

    private func stop(ifGeneration expected: UInt64? = nil) {
        self.stateLock.lock()
        if let expected, self.generation != expected {
            self.stateLock.unlock()
            return
        }
        self.shutdownWorkItem?.cancel()
        self.shutdownWorkItem = nil
        let fd = self.serverFd
        self.serverFd = -1
        let bgTask = self.backgroundTask
        self.backgroundTask = .invalid
        self.stateLock.unlock()

        if fd >= 0 {
            Darwin.shutdown(fd, SHUT_RDWR)
            Darwin.close(fd)
        }
        if bgTask != .invalid {
            DispatchQueue.main.async {
                UIApplication.shared.endBackgroundTask(bgTask)
            }
        }
    }
}
