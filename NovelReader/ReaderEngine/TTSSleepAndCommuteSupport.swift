import Foundation
import Observation
import SwiftUI
import UIKit

// MARK: - Sleep Fade & Smart Rewind Store (Feature 10)

@Observable
@MainActor
final class TTSSleepFadeStore {
    static let shared = TTSSleepFadeStore()

    private enum Keys {
        static let sleepFadeEnabled = "tts.sleepFadeEnabled.v1"
        static let smartRewindSeconds = "tts.smartRewindSeconds.v1"
        static let shakeToExtendMinutes = "tts.shakeToExtendMinutes.v1"
        static let pendingSmartRewindBookID = "tts.pendingSmartRewindBookID.v1"
    }

    private let defaults: UserDefaults

    var sleepFadeEnabled: Bool {
        didSet { defaults.set(sleepFadeEnabled, forKey: Keys.sleepFadeEnabled) }
    }
    var smartRewindSeconds: Int {
        didSet { defaults.set(smartRewindSeconds, forKey: Keys.smartRewindSeconds) }
    }
    var shakeToExtendMinutes: Int {
        didSet { defaults.set(shakeToExtendMinutes, forKey: Keys.shakeToExtendMinutes) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.sleepFadeEnabled = defaults.object(forKey: Keys.sleepFadeEnabled) as? Bool ?? true
        let savedRewind = defaults.object(forKey: Keys.smartRewindSeconds) as? Int
        self.smartRewindSeconds = savedRewind ?? 90
        let savedExtend = defaults.object(forKey: Keys.shakeToExtendMinutes) as? Int
        self.shakeToExtendMinutes = savedExtend ?? 15
    }

    func recordSleepTimerExpired(for bookID: UUID?) {
        guard let bookID else { return }
        defaults.set(bookID.uuidString, forKey: Keys.pendingSmartRewindBookID)
    }

    /// Returns rewind seconds once when resuming playback after a sleep-timer stop.
    func consumePendingSmartRewind(for bookID: UUID?) -> Int {
        guard let bookID, smartRewindSeconds > 0 else { return 0 }
        guard defaults.string(forKey: Keys.pendingSmartRewindBookID) == bookID.uuidString else { return 0 }
        defaults.removeObject(forKey: Keys.pendingSmartRewindBookID)
        return smartRewindSeconds
    }
}

// MARK: - Car & Commute Blind-Control Mode (Feature 11)

/// High-contrast, large-touch-target blind-control overlay for listening while commuting or driving.
/// Tap anywhere to play/pause, swipe left/right to skip, vertical swipe to adjust speed,
/// and big bottom button to drop a quick bookmark with haptic confirmation.
struct TTSCommuteModeView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(TTSPlayer.self) private var ttsPlayer

    let bookTitle: String
    let chapterTitle: String
    let onAddBookmark: () -> Void

    @State private var feedbackBanner: String? = nil
    @State private var feedbackTask: Task<Void, Never>? = nil
    @State private var sleepStore = TTSSleepFadeStore.shared

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 24) {
                // Top bar
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("盲操驾驶模式")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Color(red: 0.90, green: 0.56, blue: 0.34))
                        Text(bookTitle)
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Text("退出")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .background(.white.opacity(0.16), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 22)
                .padding(.top, 14)

                Spacer()

                // Huge gesture status area
                VStack(spacing: 18) {
                    Image(systemName: ttsPlayer.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 92))
                        .foregroundStyle(.white)

                    Text(ttsPlayer.isPlaying ? "正在朗读 · 轻点屏幕暂停" : "已暂停 · 轻点屏幕继续")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.white)

                    Text(chapterTitle)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.72))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)

                    if let feedbackBanner {
                        Text(feedbackBanner)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 8)
                            .background(Color(red: 0.94, green: 0.72, blue: 0.44), in: Capsule())
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture {
                    let wasPlaying = ttsPlayer.isPlaying
                    ttsPlayer.togglePlayPause()
                    showFeedback(wasPlaying ? "已暂停" : "继续播放")
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                }
                .gesture(
                    DragGesture(minimumDistance: 36)
                        .onEnded { value in
                            let dx = value.translation.width
                            let dy = value.translation.height
                            if abs(dx) > abs(dy) {
                                if dx < -36 {
                                    ttsPlayer.nextParagraph()
                                    showFeedback("下一段 ›")
                                } else if dx > 36 {
                                    ttsPlayer.previousParagraph()
                                    showFeedback("‹ 回退上一段")
                                }
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            } else {
                                // Vertical swipe changes playback rate
                                let delta: Double = dy < 0 ? 0.1 : -0.1
                                let nextRate = min(max(ttsPlayer.rateMultiplier + delta, 0.5), 2.0)
                                ttsPlayer.rateMultiplier = nextRate
                                showFeedback(String(format: "语速 %.1fx", nextRate))
                                UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                            }
                        }
                )

                // Gesture hint legend
                HStack(spacing: 18) {
                    Label("左右滑切句", systemImage: "arrow.left.arrow.right")
                    Label("上下滑调速", systemImage: "arrow.up.arrow.down")
                }
                .font(.caption)
                .foregroundStyle(.white.opacity(0.55))

                // Bottom giant action buttons
                HStack(spacing: 14) {
                    Button {
                        onAddBookmark()
                        showFeedback("已打下听书书签")
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                    } label: {
                        Label("一键打书签", systemImage: "bookmark.fill")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity)
                            .frame(height: 62)
                            .background(.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button {
                        let mins = sleepStore.shakeToExtendMinutes
                        ttsPlayer.setSleepTimer(minutes: mins)
                        showFeedback("睡眠定时已设 \(mins) 分钟（渐弱开启）")
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    } label: {
                        Label("定时 \(sleepStore.shakeToExtendMinutes)分", systemImage: "moon.zzz.fill")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 126, height: 62)
                            .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            feedbackTask?.cancel()
        }
    }

    private func showFeedback(_ text: String) {
        feedbackTask?.cancel()
        withAnimation(.easeInOut(duration: 0.16)) {
            feedbackBanner = text
        }
        feedbackTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.2)) {
                feedbackBanner = nil
            }
        }
    }
}
