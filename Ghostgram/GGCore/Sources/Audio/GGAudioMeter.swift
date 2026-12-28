import Foundation

/// Real-time 5-band audio energy snapshot for audio-reactive profile track animations.
public struct GGAudioMeterSample: Equatable {
    public let level: Float
    public let bass: Float
    public let lowMid: Float
    public let mid: Float
    public let highMid: Float
    public let treble: Float
    public let beat: Float
    public let isActive: Bool

    public static let silent = GGAudioMeterSample(
        level: 0.0,
        bass: 0.0,
        lowMid: 0.0,
        mid: 0.0,
        highMid: 0.0,
        treble: 0.0,
        beat: 0.0,
        isActive: false
    )

    public var bands: [Float] {
        return [self.bass, self.lowMid, self.mid, self.highMid, self.treble]
    }
}

/// Real-time, allocation-free 5-band PCM analyzer fed directly from `MediaPlayerAudioRenderer`.
/// Uses `lock.try()` on the audio callback thread so real-time audio rendering never blocks.
public final class GGAudioMeter {
    public static let shared = GGAudioMeter()

    private let lock = NSLock()
    private let observerLock = NSLock()
    private var observerCount: Int = 0

    // Filter state (audio callback thread only).
    private var lp1: Float = 0.0
    private var lp2: Float = 0.0
    private var lp3: Float = 0.0
    private var lp4: Float = 0.0
    private var runningBassAvg: Float = 0.0

    // Published smoothed values (protected by `lock`).
    private var sLevel: Float = 0.0
    private var sBass: Float = 0.0
    private var sLowMid: Float = 0.0
    private var sMid: Float = 0.0
    private var sHighMid: Float = 0.0
    private var sTreble: Float = 0.0
    private var sBeat: Float = 0.0
    private var lastUpdateTime: Double = 0.0

    private init() {
    }

    public func beginObserving() {
        self.observerLock.lock()
        self.observerCount += 1
        self.observerLock.unlock()
    }

    public func endObserving() {
        self.observerLock.lock()
        if self.observerCount > 0 {
            self.observerCount -= 1
        }
        self.observerLock.unlock()
    }

    private func hasActiveObservers() -> Bool {
        if !self.observerLock.try() {
            return false
        }
        let active = self.observerCount > 0
        self.observerLock.unlock()
        return active
    }

    public func feedPCM16Stereo(_ samples: UnsafePointer<Int16>, frameCount: Int) {
        guard frameCount > 0, self.hasActiveObservers() else {
            return
        }
        let stride = frameCount > 512 ? 2 : 1
        var sumFull: Float = 0.0
        var sumBass: Float = 0.0
        var sumLowMid: Float = 0.0
        var sumMid: Float = 0.0
        var sumHighMid: Float = 0.0
        var sumTreble: Float = 0.0
        var count: Int = 0

        let invScale: Float = 1.0 / 32768.0
        var lp1 = self.lp1
        var lp2 = self.lp2
        var lp3 = self.lp3
        var lp4 = self.lp4

        let a1: Float = stride == 2 ? 0.062 : 0.032
        let a2: Float = stride == 2 ? 0.190 : 0.100
        let a3: Float = stride == 2 ? 0.480 : 0.280
        let a4: Float = stride == 2 ? 0.780 : 0.560

        var i = 0
        while i < frameCount {
            let idx = i * 2
            let l = Float(samples[idx])
            let r = Float(samples[idx + 1])
            let x = (l + r) * (0.5 * invScale)

            lp1 += a1 * (x - lp1)
            lp2 += a2 * (x - lp2)
            lp3 += a3 * (x - lp3)
            lp4 += a4 * (x - lp4)

            let b = lp1
            let lm = lp2 - lp1
            let m = lp3 - lp2
            let hm = lp4 - lp3
            let tr = x - lp4

            sumFull += x * x
            sumBass += b * b
            sumLowMid += lm * lm
            sumMid += m * m
            sumHighMid += hm * hm
            sumTreble += tr * tr
            count += 1
            i += stride
        }

        self.lp1 = lp1
        self.lp2 = lp2
        self.lp3 = lp3
        self.lp4 = lp4

        guard count > 0 else {
            return
        }
        let invN = 1.0 / Float(count)
        let rawLevel = Self.shape(sqrtf(sumFull * invN) * 3.4)
        let rawBass = Self.shape(sqrtf(sumBass * invN) * 4.2)
        let rawLowMid = Self.shape(sqrtf(sumLowMid * invN) * 5.6)
        let rawMid = Self.shape(sqrtf(sumMid * invN) * 6.8)
        let rawHighMid = Self.shape(sqrtf(sumHighMid * invN) * 8.4)
        let rawTreble = Self.shape(sqrtf(sumTreble * invN) * 10.5)

        self.runningBassAvg = self.runningBassAvg * 0.92 + rawBass * 0.08
        let onset = max(0.0, (rawBass - self.runningBassAvg * 1.08) * 3.4)
        let rawBeat = min(1.0, onset)

        let now = CFAbsoluteTimeGetCurrent()
        if self.lock.try() {
            self.sLevel = Self.smooth(current: self.sLevel, target: rawLevel)
            self.sBass = Self.smooth(current: self.sBass, target: rawBass)
            self.sLowMid = Self.smooth(current: self.sLowMid, target: rawLowMid)
            self.sMid = Self.smooth(current: self.sMid, target: rawMid)
            self.sHighMid = Self.smooth(current: self.sHighMid, target: rawHighMid)
            self.sTreble = Self.smooth(current: self.sTreble, target: rawTreble)
            self.sBeat = rawBeat > self.sBeat ? (self.sBeat * 0.35 + rawBeat * 0.65) : (self.sBeat * 0.80)
            self.lastUpdateTime = now
            self.lock.unlock()
        }
    }

    public func sample() -> GGAudioMeterSample {
        let now = CFAbsoluteTimeGetCurrent()
        self.lock.lock()
        let age = now - self.lastUpdateTime
        if age > 0.25 || self.lastUpdateTime == 0.0 {
            self.lock.unlock()
            return .silent
        }
        let fade = Float(max(0.0, min(1.0, 1.0 - max(0.0, age - 0.08) / 0.17)))
        let result = GGAudioMeterSample(
            level: self.sLevel * fade,
            bass: self.sBass * fade,
            lowMid: self.sLowMid * fade,
            mid: self.sMid * fade,
            highMid: self.sHighMid * fade,
            treble: self.sTreble * fade,
            beat: self.sBeat * fade,
            isActive: true
        )
        self.lock.unlock()
        return result
    }

    private static func shape(_ value: Float) -> Float {
        let clamped = max(0.0, min(1.0, value))
        return powf(clamped, 0.72)
    }

    private static func smooth(current: Float, target: Float) -> Float {
        let coeff: Float = target > current ? 0.62 : 0.24
        return current + (target - current) * coeff
    }
}
