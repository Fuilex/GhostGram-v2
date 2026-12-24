import Foundation
import AVFoundation
import UIKit

/// Maintains a low-overhead silent playback audio session while the app is in the background
/// so iOS keeps the MTProto socket alive for local notifications when enabled by the user.
/// Uses `.mixWithOthers` to avoid interrupting music, podcasts, or calls, and automatically
/// stops while the app is in the foreground.
final class GGBackgroundKeepAlive {
    static let shared = GGBackgroundKeepAlive()

    private let lock = NSLock()
    private var player: AVAudioPlayer?
    private var isRunning = false
    private var isInterrupted = false
    private var observerRegistered = false

    private init() {}

    func startIfEnabled() {
        guard GGSideloadPushSettings.localKeepAlive.value else {
            self.stop()
            return
        }
        self.lock.lock()
        defer { self.lock.unlock() }

        self.registerObserversLocked()
        if self.isRunning, let player = self.player, player.isPlaying {
            return
        }
        self.startPlayerLocked()
    }

    func stop() {
        self.lock.lock()
        defer { self.lock.unlock() }

        self.player?.stop()
        self.player = nil
        self.isRunning = false
        self.isInterrupted = false
    }

    private func registerObserversLocked() {
        if self.observerRegistered {
            return
        }
        self.observerRegistered = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(self.handleAudioInterruption(_:)),
            name: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance()
        )
    }

    private func startPlayerLocked() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)

            let wavData = GGSideloadPushCrypto.makeSilentWavData(durationSeconds: 2, sampleRate: 8000)
            let audioPlayer = try AVAudioPlayer(data: wavData, fileTypeHint: AVFileType.wav.rawValue)
            audioPlayer.numberOfLoops = -1
            audioPlayer.volume = 0.0
            audioPlayer.prepareToPlay()
            if audioPlayer.play() {
                self.player = audioPlayer
                self.isRunning = true
                self.isInterrupted = false
            }
        } catch {
            self.isRunning = false
        }
    }

    @objc private func handleAudioInterruption(_ notification: Notification) {
        guard let userInfo = notification.userInfo,
              let typeValue = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else {
            return
        }

        self.lock.lock()
        defer { self.lock.unlock() }

        switch type {
        case .began:
            if self.isRunning {
                self.isInterrupted = true
                self.player?.pause()
            }
        case .ended:
            if self.isInterrupted && GGSideloadPushSettings.localKeepAlive.value {
                self.isInterrupted = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    if UIApplication.shared.applicationState != .active {
                        self.startIfEnabled()
                    }
                }
            }
        @unknown default:
            break
        }
    }
}
