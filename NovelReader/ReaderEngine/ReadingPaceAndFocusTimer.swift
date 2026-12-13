import Foundation
import Observation
import SwiftUI

/// Smoothly adapts to the user's real page-turning speed (EMA characters/minute)
/// to estimate remaining reading time for the active chapter.
@MainActor
final class ReadingPaceEstimator {
    static let shared = ReadingPaceEstimator()

    private enum Keys {
        static let charsPerMinute = "reader.pace.charsPerMinute"
    }

    static let defaultCharsPerMinute: Double = 520
    static let minCharsPerMinute: Double = 220
    static let maxCharsPerMinute: Double = 1400

    private let defaults: UserDefaults
    private(set) var charsPerMinute: Double
    private var lastPageAnchorTime: Date?
    private var lastPageCharOffset: Int = 0

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = defaults.double(forKey: Keys.charsPerMinute)
        if stored >= Self.minCharsPerMinute && stored <= Self.maxCharsPerMinute {
            self.charsPerMinute = stored
        } else {
            self.charsPerMinute = Self.defaultCharsPerMinute
        }
    }

    func resetPageAnchor(charOffset: Int, now: Date = .now) {
        lastPageAnchorTime = now
        lastPageCharOffset = max(0, charOffset)
    }

    func recordPageAdvance(toCharOffset newOffset: Int, now: Date = .now) {
        defer {
            lastPageAnchorTime = now
            lastPageCharOffset = max(0, newOffset)
        }
        guard let prevTime = lastPageAnchorTime else { return }
        let deltaChars = newOffset - lastPageCharOffset
        let elapsed = now.timeIntervalSince(prevTime)
        // Ignore rapid skimming (< 2s) and idle distractions (> 180s).
        guard deltaChars >= 40, deltaChars <= 4000, elapsed >= 2.0, elapsed <= 180.0 else { return }
        let sampleCPM = Double(deltaChars) / (elapsed / 60.0)
        let clampedSample = min(max(sampleCPM, Self.minCharsPerMinute), Self.maxCharsPerMinute)
        charsPerMinute = charsPerMinute * 0.78 + clampedSample * 0.22
        defaults.set(charsPerMinute, forKey: Keys.charsPerMinute)
    }

    func estimatedRemainingMinutes(remainingCharacters: Int) -> Int {
        guard remainingCharacters > 0 else { return 0 }
        let rawMinutes = Double(remainingCharacters) / max(Self.minCharsPerMinute, charsPerMinute)
        return max(1, Int(ceil(rawMinutes)))
    }

    func estimatedRemainingText(remainingCharacters: Int) -> String {
        guard remainingCharacters > 40 else { return "本章将尽" }
        let mins = estimatedRemainingMinutes(remainingCharacters: remainingCharacters)
        return "本章约 \(mins) 分钟"
    }
}

/// Non-intrusive eye-rest Pomodoro timer for silent reading sessions,
/// optionally fading out ambient soundscapes when a focus block finishes.
@Observable
@MainActor
final class ReadingFocusTimer {
    static let shared = ReadingFocusTimer()

    enum State: Equatable, Sendable {
        case off
        case running(remainingSeconds: Int, totalMinutes: Int)
        case completed(totalMinutes: Int)
    }

    private enum Keys {
        static let fadeOutAmbient = "reader.focusTimer.fadeOutAmbient"
    }

    private let defaults: UserDefaults
    var state: State = .off
    var fadeOutAmbientOnComplete: Bool {
        didSet { defaults.set(fadeOutAmbientOnComplete, forKey: Keys.fadeOutAmbient) }
    }

    private var tickTask: Task<Void, Never>?
    private var isPausedForBackground = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.fadeOutAmbientOnComplete = defaults.object(forKey: Keys.fadeOutAmbient) as? Bool ?? true
    }

    var isRunning: Bool {
        if case .running = state { return true }
        return false
    }

    var formattedRemaining: String? {
        guard case .running(let remaining, _) = state else { return nil }
        let mins = remaining / 60
        let secs = remaining % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    func start(minutes: Int) {
        let clamped = min(max(minutes, 1), 180)
        tickTask?.cancel()
        isPausedForBackground = false
        state = .running(remainingSeconds: clamped * 60, totalMinutes: clamped)
        GuanyeLiveActivityManager.shared.startOrUpdate(
            kind: .focusTimer,
            title: "观页 · 护眼专注阅读",
            subtitle: "专注 \(clamped) 分钟后提醒远眺护眼",
            progress: 0.0,
            statusBadge: String(format: "%02d:00", clamped)
        )
        scheduleLoop()
    }

    func stop() {
        tickTask?.cancel()
        tickTask = nil
        isPausedForBackground = false
        state = .off
        GuanyeLiveActivityManager.shared.end(kind: .focusTimer)
    }

    func dismissCompletedNotice() {
        if case .completed = state {
            state = .off
        }
    }

    func setReaderActive(_ active: Bool) {
        if !active {
            isPausedForBackground = true
            tickTask?.cancel()
            tickTask = nil
        } else if isPausedForBackground {
            isPausedForBackground = false
            if case .running = state {
                scheduleLoop()
            }
        }
    }

    private func scheduleLoop() {
        tickTask?.cancel()
        tickTask = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled, case .running(let remaining, let total) = self.state {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                let next = remaining - 1
                if next <= 0 {
                    self.state = .completed(totalMinutes: total)
                    GuanyeLiveActivityManager.shared.startOrUpdate(
                        kind: .focusTimer,
                        title: "专注阅读完成",
                        subtitle: "已专注 \(total) 分钟，远眺 20 秒护眼吧",
                        progress: 1.0,
                        statusBadge: "完成",
                        isCompleted: true
                    )
                    if self.fadeOutAmbientOnComplete {
                        let ambient = AmbientSoundPlayer.shared
                        if ambient.isAudiblyPlaying && !ambient.isTTSPlaying {
                            ambient.setEnabled(false)
                        }
                    }
                    return
                }
                self.state = .running(remainingSeconds: next, totalMinutes: total)
                if next % 15 == 0 {
                    let totalSecs = max(1, total * 60)
                    let progress = Double(totalSecs - next) / Double(totalSecs)
                    let mins = next / 60
                    let secs = next % 60
                    GuanyeLiveActivityManager.shared.startOrUpdate(
                        kind: .focusTimer,
                        title: "观页 · 护眼专注阅读",
                        subtitle: "专注 \(total) 分钟护眼倒计时",
                        progress: progress,
                        statusBadge: String(format: "%02d:%02d", mins, secs)
                    )
                }
            }
        }
    }
}

/// Compact Liquid Glass settings card for controlling the reading eye-rest Pomodoro inside Reader Settings.
struct ReadingFocusTimerSettingsCard: View {
    let palette: AppSkinPalette
    @State private var timer = ReadingFocusTimer.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("护眼专注番茄钟", systemImage: "timer")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                if let label = timer.formattedRemaining {
                    Text(label)
                        .font(.caption.monospacedDigit().weight(.bold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(palette.accent.opacity(0.14), in: Capsule())
                } else {
                    Text("未开启")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
            }

            HStack(spacing: 8) {
                ForEach([15, 25, 45, 60], id: \.self) { mins in
                    let isSelected: Bool = {
                        if case .running(_, let total) = timer.state { return total == mins }
                        return false
                    }()
                    Button {
                        if isSelected {
                            timer.stop()
                        } else {
                            timer.start(minutes: mins)
                        }
                    } label: {
                        Text("\(mins)分")
                            .font(.caption.weight(isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? palette.primaryButtonFg : palette.inkPrimary)
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .background(
                                isSelected ? palette.accent : palette.cardElevated,
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            Toggle("到点自动淡出伴读白噪音", isOn: Binding(
                get: { timer.fadeOutAmbientOnComplete },
                set: { timer.fadeOutAmbientOnComplete = $0 }
            ))
            .font(.caption)
            .foregroundStyle(palette.inkSecondary)
            .tint(palette.accent)
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }
}
