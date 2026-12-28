import Foundation
import AVFoundation
import UIKit

/// Maintains a low-power silent playback audio session while the app is in the background
/// so iOS keeps the main MTProto socket alive for local notifications when enabled by the user.
/// Uses a cached 60-second 8-bit 8 kHz mono silent buffer with a maximized hardware I/O buffer
/// duration (~93 ms vs default ~23 ms, ~4× fewer CoreAudio CPU/DSP wakeups) and `.mixWithOthers`
/// so it never interrupts music, podcasts, or calls.
final class GGBackgroundKeepAlive {
    static let shared = GGBackgroundKeepAlive()

    private static let silentWavData: Data = GGSideloadPushCrypto.makeLowPowerSilentWavData(
        durationSeconds: 120,
        sampleRate: 8000
    )

    private let lock = NSLock()
    private var player: AVAudioPlayer?
    private var isRunning = false
    private var isInterrupted = false
    private var observerRegistered = false

    private init() {}

    func startIfEnabled() {
        guard GGSideloadPushSettings.localKeepAlive.value else {
            self.stop(deactivateSessionIfIdle: true)
            return
        }
        guard UIApplication.shared.applicationState != .active else {
            return
        }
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
        let startedTask = UIApplication.shared.beginBackgroundTask(withName: "gg.keepAliveStart") {
            finishBgTask()
        }
        taskLock.lock()
        bgTask = startedTask
        taskLock.unlock()
        defer { finishBgTask() }

        self.lock.lock()
        defer { self.lock.unlock() }

        self.registerObserversLocked()
        if self.isRunning, let player = self.player, player.isPlaying {
            return
        }
        self.startPlayerLocked()
    }

    func stop(deactivateSessionIfIdle: Bool = false) {
        self.lock.lock()
        let wasRunning = self.isRunning || self.player != nil
        self.player?.stop()
        self.player = nil
        self.isRunning = false
        self.isInterrupted = false
        self.lock.unlock()

        if deactivateSessionIfIdle && wasRunning {
            let session = AVAudioSession.sharedInstance()
            if !session.isOtherAudioPlaying {
                try? session.setActive(false, options: .notifyOthersOnDeactivation)
            }
        }
    }

    private func registerObserversLocked() {
        if self.observerRegistered {
            return
        }
        self.observerRegistered = true
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        center.addObserver(
            self,
            selector: #selector(self.handleAudioInterruption(_:)),
            name: AVAudioSession.interruptionNotification,
            object: session
        )
        center.addObserver(
            self,
            selector: #selector(self.handleRouteChange(_:)),
            name: AVAudioSession.routeChangeNotification,
            object: session
        )
        center.addObserver(
            self,
            selector: #selector(self.handleMediaServicesReset(_:)),
            name: AVAudioSession.mediaServicesWereResetNotification,
            object: session
        )
    }

    private func startPlayerLocked() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            // Request maximum hardware IO buffer duration (up to 0.5 s) to minimize CoreAudio DSP wakeups/sec.
            try? session.setPreferredIOBufferDuration(0.5)
            if !session.isOtherAudioPlaying {
                try? session.setPreferredSampleRate(8000.0)
            }
            try session.setActive(true)

            let audioPlayer = try AVAudioPlayer(data: Self.silentWavData, fileTypeHint: AVFileType.wav.rawValue)
            audioPlayer.numberOfLoops = -1
            audioPlayer.volume = 0.0
            audioPlayer.isMeteringEnabled = false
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
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    if UIApplication.shared.applicationState != .active {
                        self.startIfEnabled()
                    }
                }
            }
        @unknown default:
            break
        }
    }

    @objc private func handleRouteChange(_ notification: Notification) {
        guard GGSideloadPushSettings.localKeepAlive.value,
              let userInfo = notification.userInfo,
              let reasonValue = userInfo[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: reasonValue) else {
            return
        }
        guard reason == .oldDeviceUnavailable || reason == .newDeviceAvailable else {
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            if UIApplication.shared.applicationState != .active {
                self.startIfEnabled()
            }
        }
    }

    @objc private func handleMediaServicesReset(_ notification: Notification) {
        self.lock.lock()
        self.player = nil
        self.isRunning = false
        self.isInterrupted = false
        self.lock.unlock()

        guard GGSideloadPushSettings.localKeepAlive.value else {
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            if UIApplication.shared.applicationState != .active {
                self.startIfEnabled()
            }
        }
    }
}
