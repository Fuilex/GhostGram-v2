import Foundation
import UIKit
import Display
import SwiftSignalKit
import GGCore

/// Lightweight GitHub Releases update checker for GhostGram v2.
/// Infrequent background check (at most once per 24h) + manual check in About.
final class GGUpdateChecker {
    static let shared = GGUpdateChecker()

    static let autoCheckEnabled = GGSetting<Bool>("about.autoCheckUpdates", default: true)

    private static let releaseEndpoint = URL(string: "https://api.github.com/repos/Fuilex/GhostGram-v2/releases/latest")!
    private static let lastCheckKey = "gg.updater.lastCheckTimestamp"
    private static let latestBuildKey = "gg.updater.latestBuild"
    private static let latestUrlKey = "gg.updater.latestUrl"
    private static let checkInterval: TimeInterval = 24.0 * 3600.0

    struct ReleaseInfo {
        let buildNumber: Int
        let tagName: String
        let title: String
        let notes: String
        let htmlUrl: String
    }

    private var isChecking = false

    private init() {}

    var currentBuildNumber: Int {
        let raw = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"
        return Int(raw) ?? 0
    }

    var cachedLatestBuild: Int {
        return UserDefaults.standard.integer(forKey: GGUpdateChecker.latestBuildKey)
    }

    func statusLabel(isCyrillic: Bool) -> String? {
        if self.isChecking {
            return isCyrillic ? "Проверка…" : "Checking…"
        }
        let latest = self.cachedLatestBuild
        if latest > self.currentBuildNumber {
            return isCyrillic ? "Новый build \(latest)" : "Build \(latest) available"
        }
        if latest > 0 {
            return isCyrillic ? "Актуально" : "Up to date"
        }
        return nil
    }

    func checkIfDueSilently() {
        guard GGUpdateChecker.autoCheckEnabled.value, !self.isChecking else {
            return
        }
        let last = UserDefaults.standard.double(forKey: GGUpdateChecker.lastCheckKey)
        let now = Date().timeIntervalSince1970
        guard now - last >= GGUpdateChecker.checkInterval else {
            return
        }
        self.performCheck(completion: nil)
    }

    func checkManually(menuContext: GGMenuContext, isCyrillic: Bool) {
        if self.isChecking {
            return
        }
        menuContext.presentToast(isCyrillic ? "Проверка обновлений…" : "Checking for updates…")
        self.performCheck { [weak self] result in
            guard let self else {
                return
            }
            switch result {
            case let .success(info):
                if info.buildNumber > self.currentBuildNumber {
                    let title = isCyrillic
                        ? "Доступно обновление (build \(info.buildNumber))"
                        : "Update Available (build \(info.buildNumber))"
                    let trimmedNotes = String(info.notes.trimmingCharacters(in: .whitespacesAndNewlines).prefix(420))
                    let message = trimmedNotes.isEmpty
                        ? (isCyrillic ? "Новая сборка GhostGram v2 уже на GitHub." : "A new GhostGram v2 build is ready on GitHub.")
                        : trimmedNotes
                    let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
                    alert.addAction(UIAlertAction(title: isCyrillic ? "Открыть на GitHub" : "Open on GitHub", style: .default, handler: { _ in
                        menuContext.context.sharedContext.applicationBindings.openUrl(info.htmlUrl)
                    }))
                    alert.addAction(UIAlertAction(title: isCyrillic ? "Позже" : "Later", style: .cancel))
                    menuContext.context.sharedContext.applicationBindings.presentNativeController(alert)
                } else {
                    menuContext.presentToast(isCyrillic ? "У вас последняя версия (build \(self.currentBuildNumber))" : "You are up to date (build \(self.currentBuildNumber))")
                }
            case .failure:
                menuContext.presentToast(isCyrillic ? "Не удалось проверить обновления" : "Failed to check for updates")
            }
        }
    }

    private func performCheck(completion: ((Result<ReleaseInfo, Error>) -> Void)?) {
        self.isChecking = true
        var request = URLRequest(url: GGUpdateChecker.releaseEndpoint)
        request.timeoutInterval = 12.0
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("GhostGram-v2-iOS", forHTTPHeaderField: "User-Agent")

        let task = URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            let parsed: Result<ReleaseInfo, Error>
            if let error {
                parsed = .failure(error)
            } else if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                parsed = .failure(NSError(domain: "GGUpdateChecker", code: http.statusCode))
            } else if let data,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let tagName = json["tag_name"] as? String {
                let htmlUrl = (json["html_url"] as? String) ?? "https://github.com/Fuilex/GhostGram-v2/releases/latest"
                let name = (json["name"] as? String) ?? tagName
                let body = (json["body"] as? String) ?? ""
                let build = GGUpdateChecker.extractBuildNumber(from: tagName) ?? GGUpdateChecker.extractBuildNumber(from: name) ?? 0
                parsed = .success(ReleaseInfo(buildNumber: build, tagName: tagName, title: name, notes: body, htmlUrl: htmlUrl))
            } else {
                parsed = .failure(NSError(domain: "GGUpdateChecker", code: -1))
            }

            Queue.mainQueue().async {
                guard let self else {
                    return
                }
                self.isChecking = false
                if case let .success(info) = parsed {
                    UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: GGUpdateChecker.lastCheckKey)
                    UserDefaults.standard.set(info.buildNumber, forKey: GGUpdateChecker.latestBuildKey)
                    UserDefaults.standard.set(info.htmlUrl, forKey: GGUpdateChecker.latestUrlKey)
                }
                completion?(parsed)
            }
        }
        task.resume()
    }

    private static func extractBuildNumber(from text: String) -> Int? {
        // Matches e.g. "v2.0.0-build.20017" or "build 20017" -> 20017
        let digits = text.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap { Int($0) }
        return digits.first(where: { $0 >= 10000 })
    }
}
