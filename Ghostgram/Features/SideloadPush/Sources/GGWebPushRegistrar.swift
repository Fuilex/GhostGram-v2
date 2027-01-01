import Foundation
import UIKit
import Postbox
import SwiftSignalKit
import TelegramCore
import AccountContext
import GGCore

/// Manages Telegram Web Push (`token_type = 10`) registration against both the user's self-hosted
/// relay server (Cloudflare Worker / Node) and Telegram's `account.registerDevice`.
final class GGWebPushRegistrar {
    static let shared = GGWebPushRegistrar()

    private let lock = NSLock()
    private var activeContexts: [AccountRecordId: AccountContext] = [:]
    private var statusTextValue: String = ""
    private let session: URLSession
    private let presenceQueue = DispatchQueue(label: "gg.webpush.presence", qos: .utility)
    private var presenceTimer: DispatchSourceTimer?
    private var isForegroundReported: Bool = false

    private static let presenceTtlSeconds: Int = 65
    private static let presenceHeartbeatInterval: Double = 30.0

    private init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15.0
        config.timeoutIntervalForResource = 20.0
        self.session = URLSession(configuration: config)
    }

    var currentStatus: String {
        self.lock.lock()
        defer { self.lock.unlock() }
        if !self.statusTextValue.isEmpty {
            return self.statusTextValue
        }
        if !GGSideloadPushSettings.webPushEnabled.value {
            return GGStrings.SideloadPush.Status.disabled
        }
        if GGSideloadPushSettings.lastRegisteredJson.value.isEmpty {
            return GGStrings.SideloadPush.Status.notConfigured
        }
        return GGStrings.SideloadPush.Status.active
    }

    private func setStatus(_ text: String) {
        self.lock.lock()
        self.statusTextValue = text
        self.lock.unlock()
    }

    func attach(context: AccountContext) {
        self.lock.lock()
        self.activeContexts[context.account.id] = context
        self.lock.unlock()

        if GGSideloadPushSettings.webPushEnabled.value {
            self.syncAll(completion: nil)
            self.syncCurrentForegroundState()
        }
    }

    func detach(accountId: AccountRecordId) {
        self.lock.lock()
        self.activeContexts.removeValue(forKey: accountId)
        self.lock.unlock()
    }

    /// Reports the current UIApplication foreground state to the relay so external Web Push
    /// banners are suppressed while GhostGram is open on screen and resume immediately on exit.
    func syncCurrentForegroundState(force: Bool = false) {
        let report = { [weak self] in
            let isActive = UIApplication.shared.applicationState == .active
            self?.setAppForeground(isActive, force: force)
        }
        if Thread.isMainThread {
            report()
        } else {
            DispatchQueue.main.async(execute: report)
        }
    }

    func setAppForeground(_ active: Bool, force: Bool = false) {
        let webPushOn = GGSideloadPushSettings.webPushEnabled.value
        if active {
            guard webPushOn else {
                self.stopPresenceTimer()
                return
            }
            self.lock.lock()
            let alreadyReported = self.isForegroundReported
            self.isForegroundReported = true
            self.lock.unlock()
            if !force && alreadyReported {
                return
            }
            self.startPresenceTimer()
            self.sendPresenceUpdate(active: true, ttlSec: Self.presenceTtlSeconds, useBackgroundTask: false)
        } else {
            self.stopPresenceTimer()
            self.lock.lock()
            let wasReported = self.isForegroundReported
            self.isForegroundReported = false
            self.lock.unlock()
            guard force || wasReported else {
                return
            }
            self.sendPresenceUpdate(active: false, ttlSec: 0, useBackgroundTask: true)
        }
    }

    private func startPresenceTimer() {
        self.presenceQueue.async { [weak self] in
            guard let self else { return }
            self.presenceTimer?.cancel()
            let timer = DispatchSource.makeTimerSource(queue: self.presenceQueue)
            timer.schedule(
                deadline: .now() + Self.presenceHeartbeatInterval,
                repeating: Self.presenceHeartbeatInterval,
                leeway: .seconds(5)
            )
            timer.setEventHandler { [weak self] in
                guard let self else { return }
                guard GGSideloadPushSettings.webPushEnabled.value else {
                    self.stopPresenceTimer()
                    return
                }
                self.lock.lock()
                let stillForeground = self.isForegroundReported
                self.lock.unlock()
                guard stillForeground else {
                    self.stopPresenceTimer()
                    return
                }
                self.sendPresenceUpdate(active: true, ttlSec: Self.presenceTtlSeconds, useBackgroundTask: false)
            }
            self.presenceTimer = timer
            timer.resume()
        }
    }

    private func stopPresenceTimer() {
        self.presenceQueue.async { [weak self] in
            self?.presenceTimer?.cancel()
            self?.presenceTimer = nil
        }
    }

    private func sendPresenceUpdate(active: Bool, ttlSec: Int, useBackgroundTask: Bool) {
        guard let relayBase = GGSideloadPushCrypto.normalizedRelayBaseUrl(GGSideloadPushSettings.relayUrl.value) else {
            return
        }
        let channelId = GGSideloadPushSettings.channelId.value.trimmingCharacters(in: .whitespacesAndNewlines)
        let authSecret = GGSideloadPushSettings.authSecret.value.trimmingCharacters(in: .whitespacesAndNewlines)
        let pubKey = GGSideloadPushSettings.p256PublicKey.value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !channelId.isEmpty, (!authSecret.isEmpty || !pubKey.isEmpty),
              let url = URL(string: "\(relayBase)/presence/\(channelId)") else {
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 6.0
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let secret = GGSideloadPushSettings.relaySecret.value.trimmingCharacters(in: .whitespacesAndNewlines)
        if !secret.isEmpty {
            request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
        }
        var body: [String: Any] = [
            "active": active,
            "ttlSec": ttlSec
        ]
        if !authSecret.isEmpty {
            body["auth"] = authSecret
        }
        if !pubKey.isEmpty {
            body["p256dh"] = pubKey
        }
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)

        let taskLock = NSLock()
        var bgTask = UIBackgroundTaskIdentifier.invalid
        let finishBgTask: () -> Void = {
            taskLock.lock()
            let taskToEnd = bgTask
            bgTask = .invalid
            taskLock.unlock()
            if taskToEnd != .invalid {
                UIApplication.shared.endBackgroundTask(taskToEnd)
            }
        }
        if useBackgroundTask {
            let started = UIApplication.shared.beginBackgroundTask(withName: "gg.webpush.presence") {
                finishBgTask()
            }
            taskLock.lock()
            bgTask = started
            taskLock.unlock()
        }

        let runRequest: (Bool) -> Void = { retryOnError in
            self.session.dataTask(with: request) { _, response, error in
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if retryOnError && (error != nil || status >= 500 || status == 0) {
                    self.presenceQueue.asyncAfter(deadline: .now() + 0.35) {
                        self.session.dataTask(with: request) { _, _, _ in
                            finishBgTask()
                        }.resume()
                    }
                    return
                }
                finishBgTask()
            }.resume()
        }
        runRequest(!active)
    }

    private func ensureKeyMaterial() -> (channelId: String, keys: GGSideloadPushCrypto.WebPushKeyMaterial) {
        var channelId = GGSideloadPushSettings.channelId.value
        if channelId.isEmpty {
            channelId = UUID().uuidString.lowercased()
            GGSideloadPushSettings.channelId.set(channelId)
        }
        let priv = GGSideloadPushSettings.p256PrivateKey.value
        let pub = GGSideloadPushSettings.p256PublicKey.value
        let auth = GGSideloadPushSettings.authSecret.value
        if !priv.isEmpty && !pub.isEmpty && !auth.isEmpty {
            return (channelId, GGSideloadPushCrypto.WebPushKeyMaterial(
                privateKeyBase64Url: priv,
                publicKeyBase64Url: pub,
                authSecretBase64Url: auth
            ))
        }
        let generated = GGSideloadPushCrypto.generateWebPushKeyMaterial()
        GGSideloadPushSettings.p256PrivateKey.set(generated.privateKeyBase64Url)
        GGSideloadPushSettings.p256PublicKey.set(generated.publicKeyBase64Url)
        GGSideloadPushSettings.authSecret.set(generated.authSecretBase64Url)
        return (channelId, generated)
    }

    func syncAll(completion: ((Bool, String) -> Void)?) {
        self.lock.lock()
        let contexts = Array(self.activeContexts.values)
        self.lock.unlock()

        guard !contexts.isEmpty else {
            let msg = GGStrings.SideloadPush.Status.notConfigured
            self.setStatus(msg)
            completion?(false, msg)
            return
        }

        if !GGSideloadPushSettings.webPushEnabled.value {
            self.unregisterCurrent(contexts: contexts, completion: completion)
            return
        }

        guard let relayBase = GGSideloadPushCrypto.normalizedRelayBaseUrl(GGSideloadPushSettings.relayUrl.value) else {
            let msg = GGStrings.SideloadPush.Status.missingRelay
            self.setStatus(msg)
            completion?(false, msg)
            return
        }

        let targetEndpoint = GGSideloadPushSettings.targetEndpoint.value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !targetEndpoint.isEmpty else {
            let msg = GGStrings.SideloadPush.Status.missingTarget
            self.setStatus(msg)
            completion?(false, msg)
            return
        }

        let (channelId, keys) = self.ensureKeyMaterial()
        let pushEndpoint = "\(relayBase)/push/\(channelId)"
        guard let subscriptionJson = GGSideloadPushCrypto.makeTelegramWebPushSubscriptionJson(
            endpoint: pushEndpoint,
            p256dh: keys.publicKeyBase64Url,
            auth: keys.authSecretBase64Url
        ) else {
            let msg = GGStrings.SideloadPush.Status.registrationFailed
            self.setStatus(msg)
            completion?(false, msg)
            return
        }

        self.registerChannelOnRelay(
            relayBase: relayBase,
            channelId: channelId,
            keys: keys,
            target: GGSideloadDeliveryTarget(rawValue: GGSideloadPushSettings.deliveryTarget.value) ?? .pwa,
            targetEndpoint: targetEndpoint,
            targetToken: GGSideloadPushSettings.targetToken.value.trimmingCharacters(in: .whitespacesAndNewlines),
            shareDecryptKey: GGSideloadPushSettings.shareDecryptKey.value,
            showSenderName: GGSideloadPushSettings.showSenderName.value,
            showMessageText: GGSideloadPushSettings.showMessageText.value,
            includeMuted: GGSideloadPushSettings.includeMuted.value
        ) { [weak self] relayOk in
            guard let self else {
                return
            }
            guard relayOk else {
                let msg = GGStrings.SideloadPush.Status.relayError
                self.setStatus(msg)
                DispatchQueue.main.async {
                    completion?(false, msg)
                }
                return
            }

            self.registerWithTelegram(contexts: contexts, subscriptionJson: subscriptionJson) { tgOk in
                let msg = tgOk ? GGStrings.SideloadPush.Status.active : GGStrings.SideloadPush.Status.registrationFailed
                self.setStatus(msg)
                if tgOk {
                    GGSideloadPushSettings.lastRegisteredJson.set(subscriptionJson)
                    self.syncCurrentForegroundState(force: true)
                }
                DispatchQueue.main.async {
                    completion?(tgOk, msg)
                }
            }
        }
    }

    func sendTestRelayNotification(completion: @escaping (Bool, String) -> Void) {
        guard let relayBase = GGSideloadPushCrypto.normalizedRelayBaseUrl(GGSideloadPushSettings.relayUrl.value) else {
            completion(false, GGStrings.SideloadPush.Status.missingRelay)
            return
        }
        let channelId = GGSideloadPushSettings.channelId.value
        guard !channelId.isEmpty, let url = URL(string: "\(relayBase)/test/\(channelId)") else {
            completion(false, GGStrings.SideloadPush.Status.notConfigured)
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let secret = GGSideloadPushSettings.relaySecret.value.trimmingCharacters(in: .whitespacesAndNewlines)
        if !secret.isEmpty {
            request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
        }
        let body: [String: Any] = [
            "title": "GhostGram v2",
            "body": GGStrings.SideloadPush.Test.relayBody
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)

        self.session.dataTask(with: request) { _, response, error in
            let ok = (error == nil) && ((response as? HTTPURLResponse)?.statusCode ?? 500) < 300
            let msg = ok ? GGStrings.SideloadPush.Test.sent : GGStrings.SideloadPush.Status.relayError
            DispatchQueue.main.async {
                completion(ok, msg)
            }
        }.resume()
    }

    private func registerChannelOnRelay(
        relayBase: String,
        channelId: String,
        keys: GGSideloadPushCrypto.WebPushKeyMaterial,
        target: GGSideloadDeliveryTarget,
        targetEndpoint: String,
        targetToken: String,
        shareDecryptKey: Bool,
        showSenderName: Bool,
        showMessageText: Bool,
        includeMuted: Bool,
        completion: @escaping (Bool) -> Void
    ) {
        guard let url = URL(string: "\(relayBase)/register") else {
            completion(false)
            return
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let secret = GGSideloadPushSettings.relaySecret.value.trimmingCharacters(in: .whitespacesAndNewlines)
        if !secret.isEmpty {
            request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
        }

        var payload: [String: Any] = [
            "channelId": channelId,
            "target": target.rawValue,
            "targetEndpoint": targetEndpoint,
            "hidePreview": !showMessageText,
            "showSenderName": showSenderName,
            "showMessageText": showMessageText,
            "includeMuted": includeMuted,
            "p256dh": keys.publicKeyBase64Url,
            "auth": keys.authSecretBase64Url
        ]
        if !targetToken.isEmpty {
            payload["targetToken"] = targetToken
        }
        if shareDecryptKey {
            payload["privateKey"] = keys.privateKeyBase64Url
        }
        request.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        self.session.dataTask(with: request) { _, response, error in
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            completion(error == nil && statusCode >= 200 && statusCode < 300)
        }.resume()
    }

    private func registerWithTelegram(
        contexts: [AccountContext],
        subscriptionJson: String,
        completion: @escaping (Bool) -> Void
    ) {
        let allUserIds = contexts.map { $0.account.peerId.id }
        let excludeMuted = !GGSideloadPushSettings.includeMuted.value
        let previousJson = GGSideloadPushSettings.lastRegisteredJson.value

        let signals: [Signal<Bool, NoError>] = contexts.map { context in
            let otherIds = allUserIds.filter { $0 != context.account.peerId.id }
            let unregisterOld: Signal<Void, NoError>
            if !previousJson.isEmpty && previousJson != subscriptionJson {
                unregisterOld = context.engine.accountData.unregisterWebPushToken(
                    subscriptionJson: previousJson,
                    otherAccountUserIds: otherIds
                )
                |> map { _ -> Void in }
                |> then(.single(Void()))
            } else {
                unregisterOld = .single(Void())
            }
            return unregisterOld
            |> mapToSignal { _ -> Signal<Bool, NoError> in
                return context.engine.accountData.registerWebPushToken(
                    subscriptionJson: subscriptionJson,
                    otherAccountUserIds: otherIds,
                    excludeMutedChats: excludeMuted
                )
            }
        }

        let _ = (combineLatest(signals)
        |> take(1)
        |> deliverOnMainQueue).start(next: { results in
            completion(!results.isEmpty && results.allSatisfy { $0 })
        })
    }

    private func unregisterCurrent(contexts: [AccountContext], completion: ((Bool, String) -> Void)?) {
        self.setAppForeground(false, force: true)
        let previousJson = GGSideloadPushSettings.lastRegisteredJson.value
        let disabledMsg = GGStrings.SideloadPush.Status.disabled
        guard !previousJson.isEmpty else {
            self.setStatus(disabledMsg)
            completion?(true, disabledMsg)
            return
        }

        let allUserIds = contexts.map { $0.account.peerId.id }
        let signals: [Signal<Void, NoError>] = contexts.map { context in
            let otherIds = allUserIds.filter { $0 != context.account.peerId.id }
            return context.engine.accountData.unregisterWebPushToken(
                subscriptionJson: previousJson,
                otherAccountUserIds: otherIds
            )
            |> map { _ -> Void in }
            |> then(.single(Void()))
        }

        let _ = (combineLatest(signals)
        |> take(1)
        |> deliverOnMainQueue).start(next: { [weak self] _ in
            GGSideloadPushSettings.lastRegisteredJson.set("")
            self?.setStatus(disabledMsg)
            completion?(true, disabledMsg)
        })
    }
}
