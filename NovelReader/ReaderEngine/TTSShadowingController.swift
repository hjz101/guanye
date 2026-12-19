import Foundation
import Observation

enum TTSShadowingMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case off
    case pauseForRepeat
    case bilingualEcho

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .off: return "关闭"
        case .pauseForRepeat: return "跟读停顿"
        case .bilingualEcho: return "双语回响"
        }
    }

    var subtitle: String {
        switch self {
        case .off: return "按正常节奏连续朗读"
        case .pauseForRepeat: return "每段读完自动留白，留出跟读复述时间"
        case .bilingualEcho: return "先读原文再自动朗读双语译文，磨耳朵精听"
        }
    }
}

/// Pure calculation & segment-building helpers for bilingual shadowing mode.
enum TTSShadowingPlanner {
    nonisolated static let minPauseSeconds: Double = 1.2
    nonisolated static let maxPauseSeconds: Double = 12.0

    nonisolated static func estimateRepeatPauseSeconds(
        text: String,
        rateMultiplier: Double,
        factor: Double
    ) -> Double {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return minPauseSeconds }
        let cjkCount = trimmed.unicodeScalars.filter { $0.value >= 0x4E00 && $0.value <= 0x9FFF }.count
        let nonCJKCount = max(0, trimmed.count - cjkCount)
        let baseSeconds = (Double(cjkCount) / 4.2) + (Double(nonCJKCount) / 13.0)
        let safeRate = max(0.5, min(2.0, rateMultiplier))
        let safeFactor = max(0.5, min(2.0, factor))
        let scaled = (baseSeconds / safeRate) * safeFactor
        return min(max(scaled, minPauseSeconds), maxPauseSeconds)
    }

    nonisolated static func buildShadowingSegments(
        originalText: String,
        translation: String?,
        mode: TTSShadowingMode
    ) -> [TTSDialogueSegment] {
        let cleanOriginal = originalText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanOriginal.isEmpty else { return [] }
        guard mode == .bilingualEcho,
              let trans = translation?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trans.isEmpty,
              trans != cleanOriginal else {
            return [TTSDialogueSegment(role: .narration, text: cleanOriginal)]
        }
        return [
            TTSDialogueSegment(role: .narration, text: cleanOriginal),
            TTSDialogueSegment(role: .dialogue, text: trans)
        ]
    }
}

/// Persisted preferences and live loop state for TTS bilingual shadowing mode.
@Observable
@MainActor
final class TTSShadowingStore {
    private enum Keys {
        static let mode = "tts.shadowing.mode.v1"
        static let pauseFactor = "tts.shadowing.pauseFactor.v1"
        static let repeatCount = "tts.shadowing.repeatCount.v1"
    }

    static let shared = TTSShadowingStore()
    private let defaults: UserDefaults

    var mode: TTSShadowingMode {
        didSet {
            defaults.set(mode.rawValue, forKey: Keys.mode)
            if mode == .off {
                resetRuntimeState()
            }
        }
    }

    var pauseFactor: Double {
        didSet {
            let clamped = min(max(pauseFactor, 0.5), 2.0)
            if abs(clamped - pauseFactor) > 0.0001 {
                pauseFactor = clamped
                return
            }
            defaults.set(clamped, forKey: Keys.pauseFactor)
        }
    }

    var repeatCount: Int {
        didSet {
            let clamped = min(max(repeatCount, 1), 3)
            if clamped != repeatCount {
                repeatCount = clamped
                return
            }
            defaults.set(clamped, forKey: Keys.repeatCount)
        }
    }

    private(set) var isWaitingForRepeatPause: Bool = false
    private var completedRepeatsByParagraph: [Int: Int] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.mode = TTSShadowingMode(rawValue: defaults.string(forKey: Keys.mode) ?? "") ?? .off
        let savedFactor = defaults.object(forKey: Keys.pauseFactor) as? Double ?? 1.2
        self.pauseFactor = min(max(savedFactor, 0.6), 2.0)
        let savedRepeat = defaults.object(forKey: Keys.repeatCount) as? Int ?? 1
        self.repeatCount = min(max(savedRepeat, 1), 3)
    }

    /// Returns `true` if the paragraph should replay again before advancing.
    func shouldReplayParagraph(_ paragraphIndex: Int) -> Bool {
        guard mode != .off, repeatCount > 1 else { return false }
        let done = (completedRepeatsByParagraph[paragraphIndex] ?? 0) + 1
        if done < repeatCount {
            completedRepeatsByParagraph[paragraphIndex] = done
            return true
        }
        completedRepeatsByParagraph.removeValue(forKey: paragraphIndex)
        return false
    }

    func setWaitingForRepeatPause(_ waiting: Bool) {
        isWaitingForRepeatPause = waiting
    }

    func resetRuntimeState() {
        isWaitingForRepeatPause = false
        completedRepeatsByParagraph.removeAll()
    }
}
