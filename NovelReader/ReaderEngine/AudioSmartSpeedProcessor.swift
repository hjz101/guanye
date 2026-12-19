import AVFoundation
import Foundation
import Observation

/// Pure DSP & state-machine helpers for Smart Speed silence compression and short-episode skip protection.
enum AudioSmartSpeedAnalyzer {
    nonisolated static let silenceThresholdDBFS: Float = -38.0
    nonisolated static let minSilenceDurationSeconds: Double = 0.22
    nonisolated static let maxSkipSeconds: Int = 180
    nonisolated static let shortEpisodeSafetyMarginSeconds: Double = 10.0

    nonisolated static func rmsDBFS(samples: [Float]) -> Float {
        guard !samples.isEmpty else { return -100.0 }
        var sumSquares: Double = 0
        for sample in samples {
            let v = Double(sample)
            sumSquares += v * v
        }
        let rms = sqrt(sumSquares / Double(samples.count))
        guard rms > 1e-6 else { return -100.0 }
        let db = Float(20.0 * log10(rms))
        return max(-100.0, min(0.0, db))
    }

    nonisolated static func acceleratedRate(baseRate: Float) -> Float {
        let clampedBase = max(0.5, min(2.0, baseRate))
        return min(2.6, clampedBase * 1.65)
    }

    nonisolated static func computeSavedSeconds(
        elapsedWallSeconds: Double,
        baseRate: Float,
        effectiveRate: Float
    ) -> Double {
        guard elapsedWallSeconds > 0, effectiveRate > baseRate, baseRate > 0 else { return 0 }
        let ratio = Double(effectiveRate / baseRate) - 1.0
        return max(0, elapsedWallSeconds * ratio)
    }

    /// Protects short episodes from being skipped past their end.
    nonisolated static func safeSkipIntro(configuredSeconds: Int, episodeDuration: Double) -> Double {
        let clamped = min(max(0, configuredSeconds), maxSkipSeconds)
        guard clamped > 0 else { return 0 }
        if episodeDuration > 0 && Double(clamped) >= episodeDuration - shortEpisodeSafetyMarginSeconds {
            return 0
        }
        return Double(clamped)
    }

    nonisolated static func shouldTriggerSkipOutro(
        currentTime: Double,
        episodeDuration: Double,
        skipIntro: Int,
        skipOutro: Int
    ) -> Bool {
        let outro = min(max(0, skipOutro), maxSkipSeconds)
        let intro = min(max(0, skipIntro), maxSkipSeconds)
        guard outro > 0, episodeDuration > Double(intro + outro) + shortEpisodeSafetyMarginSeconds else {
            return false
        }
        return (episodeDuration - currentTime) <= Double(outro)
    }
}

/// Deterministic state machine tracking continuous silence windows for Smart Speed acceleration.
struct SmartSpeedStateMachine: Sendable {
    private(set) var consecutiveSilenceSeconds: Double = 0
    private(set) var isCompressing: Bool = false

    mutating func reset() {
        consecutiveSilenceSeconds = 0
        isCompressing = false
    }

    /// Evaluates a new frame's dBFS level and returns the target playback rate.
    mutating func step(levelDBFS: Float, frameDuration: Double, baseRate: Float) -> Float {
        guard frameDuration > 0 else { return baseRate }
        if levelDBFS < AudioSmartSpeedAnalyzer.silenceThresholdDBFS {
            consecutiveSilenceSeconds += frameDuration
            if consecutiveSilenceSeconds >= AudioSmartSpeedAnalyzer.minSilenceDurationSeconds {
                isCompressing = true
                return AudioSmartSpeedAnalyzer.acceleratedRate(baseRate: baseRate)
            }
            return baseRate
        } else {
            consecutiveSilenceSeconds = 0
            isCompressing = false
            return baseRate
        }
    }
}

/// Side-table store for Smart Speed settings, cumulative saved time, and live telemetry.
@Observable
@MainActor
final class AudiobookSkipAndSpeedStore {
    private enum Keys {
        static let smartSpeedEnabled = "audio.smartSpeed.enabled.v1"
        static let savedSecondsTotal = "audio.smartSpeed.savedSeconds.v1"
    }

    static let shared = AudiobookSkipAndSpeedStore()
    /// Fast audio-thread gate so disabled Smart Speed performs zero `@MainActor` task dispatches.
    nonisolated(unsafe) static var isSmartSpeedActiveFlag: Bool = false

    private let defaults: UserDefaults
    private var stateMachine = SmartSpeedStateMachine()
    @ObservationIgnored private var lastPersistedSavedSeconds: Double = 0

    var smartSpeedEnabled: Bool {
        didSet {
            defaults.set(smartSpeedEnabled, forKey: Keys.smartSpeedEnabled)
            if self === Self.shared {
                Self.isSmartSpeedActiveFlag = smartSpeedEnabled
            }
            if !smartSpeedEnabled {
                resetLiveState()
            }
        }
    }

    private(set) var savedSecondsTotal: Double {
        didSet {
            if abs(savedSecondsTotal - lastPersistedSavedSeconds) >= 5.0 || savedSecondsTotal == 0 {
                lastPersistedSavedSeconds = savedSecondsTotal
                defaults.set(savedSecondsTotal, forKey: Keys.savedSecondsTotal)
            }
        }
    }

    private(set) var isCompressingSilence: Bool = false
    private(set) var currentEffectiveRate: Float = 1.0

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let enabled = defaults.bool(forKey: Keys.smartSpeedEnabled)
        let saved = max(0, defaults.double(forKey: Keys.savedSecondsTotal))
        self.smartSpeedEnabled = enabled
        self.savedSecondsTotal = saved
        self.lastPersistedSavedSeconds = saved
        if defaults === UserDefaults.standard {
            Self.isSmartSpeedActiveFlag = enabled
        }
    }

    var formattedSavedTime: String {
        let total = Int(savedSecondsTotal.rounded())
        if total < 60 {
            return "已省 \(total) 秒"
        }
        let hours = total / 3600
        let mins = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return "已省 \(hours)小时 \(mins)分"
        }
        return "已省 \(mins)分 \(secs)秒"
    }

    func resetLiveState(baseRate: Float = 1.0) {
        stateMachine.reset()
        isCompressingSilence = false
        currentEffectiveRate = baseRate
    }

    func resetSavedStats() {
        savedSecondsTotal = 0
    }

    /// Processes a metered audio level sample (dBFS) and returns the rate to apply to `AVPlayer`.
    func evaluateMeter(levelDBFS: Float, frameDuration: Double, baseRate: Float) -> Float {
        guard smartSpeedEnabled else {
            if isCompressingSilence { resetLiveState(baseRate: baseRate) }
            return baseRate
        }
        let targetRate = stateMachine.step(
            levelDBFS: levelDBFS,
            frameDuration: frameDuration,
            baseRate: baseRate
        )
        isCompressingSilence = stateMachine.isCompressing
        currentEffectiveRate = targetRate
        if targetRate > baseRate {
            let saved = AudioSmartSpeedAnalyzer.computeSavedSeconds(
                elapsedWallSeconds: frameDuration,
                baseRate: baseRate,
                effectiveRate: targetRate
            )
            if saved > 0 {
                savedSecondsTotal += saved
            }
        }
        return targetRate
    }
}
