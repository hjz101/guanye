import Foundation
import Observation
import SwiftUI

// MARK: - Incense & Hourglass Focus Ritual (Feature 13)

enum FocusRitualStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case incense
    case hourglass

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .incense: return "一炷清香"
        case .hourglass: return "流金沙漏"
        }
    }

    var systemImage: String {
        switch self {
        case .incense: return "flame.fill"
        case .hourglass: return "hourglass"
        }
    }
}

@Observable
@MainActor
final class FocusRitualStore {
    static let shared = FocusRitualStore()

    private enum Keys {
        static let style = "reader.focusRitual.style.v1"
        static let completedCount = "reader.focusRitual.completedCount.v1"
        static let lastCompletedDay = "reader.focusRitual.lastCompletedDay.v1"
    }

    private let defaults: UserDefaults
    private var tickTask: Task<Void, Never>? = nil

    var style: FocusRitualStyle {
        didSet { defaults.set(style.rawValue, forKey: Keys.style) }
    }
    private(set) var isRunning: Bool = false
    private(set) var totalSeconds: Int = 25 * 60
    private(set) var remainingSeconds: Int = 0
    private(set) var completedSessionsCount: Int = 0
    private(set) var showCompletionSealBanner: Bool = false

    var progress: Double {
        guard totalSeconds > 0 else { return 0 }
        return min(max(1.0 - Double(remainingSeconds) / Double(totalSeconds), 0), 1)
    }

    var formattedRemaining: String {
        let mins = remainingSeconds / 60
        let secs = remainingSeconds % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.style = FocusRitualStyle(rawValue: defaults.string(forKey: Keys.style) ?? "") ?? .incense
        self.completedSessionsCount = defaults.integer(forKey: Keys.completedCount)
    }

    func start(minutes: Int, style: FocusRitualStyle) {
        self.style = style
        self.totalSeconds = max(1, minutes) * 60
        self.remainingSeconds = totalSeconds
        self.isRunning = true
        self.showCompletionSealBanner = false
        tickTask?.cancel()
        tickTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled, self.isRunning else { break }
                if self.remainingSeconds > 1 {
                    self.remainingSeconds -= 1
                } else {
                    self.remainingSeconds = 0
                    self.isRunning = false
                    self.completedSessionsCount += 1
                    self.defaults.set(self.completedSessionsCount, forKey: Keys.completedCount)
                    self.showCompletionSealBanner = true
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    break
                }
            }
        }
    }

    func stop() {
        tickTask?.cancel()
        tickTask = nil
        isRunning = false
        remainingSeconds = 0
    }

    func dismissCompletionBanner() {
        showCompletionSealBanner = false
    }
}

/// Minimalist top indicator showing burning incense stick or hourglass sand progress during reading.
struct FocusRitualOverlayBar: View {
    let store: FocusRitualStore
    let palette: AppSkinPalette

    var body: some View {
        VStack {
            if store.isRunning {
                HStack(spacing: 8) {
                    Image(systemName: store.style.systemImage)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.accent)

                    // Burning incense / hourglass visual progress bar
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(palette.inkMuted.opacity(0.22))
                            Capsule()
                                .fill(palette.accent)
                                .frame(width: max(4, geo.size.width * (1.0 - store.progress)))
                        }
                    }
                    .frame(width: 68, height: 4)

                    Text(store.formattedRemaining)
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(palette.inkSecondary)

                    Button {
                        store.stop()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(palette.inkMuted)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .liquidGlassSurface(palette, in: Capsule())
                .padding(.top, 8)
            } else if store.showCompletionSealBanner {
                HStack(spacing: 10) {
                    Image(systemName: "seal.fill")
                        .font(.title3)
                        .foregroundStyle(palette.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("一炷香尽 · 已盖专注阅读印章")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                        Text("累计完成 \(store.completedSessionsCount) 次深度阅读挑战")
                            .font(.caption2)
                            .foregroundStyle(palette.inkSecondary)
                    }
                    Spacer(minLength: 4)
                    Button("收下") {
                        store.dismissCompletionBanner()
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.primaryButtonFg)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(palette.accent, in: Capsule())
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .padding(.horizontal, 18)
                .padding(.top, 12)
            }
            Spacer()
        }
    }
}

struct FocusRitualSetupSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    @State private var store = FocusRitualStore.shared
    @State private var selectedMinutes: Int = 25
    @State private var selectedStyle: FocusRitualStyle = FocusRitualStore.shared.style

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                VStack(spacing: 6) {
                    Image(systemName: selectedStyle.systemImage)
                        .font(.system(size: 36))
                        .foregroundStyle(palette.accent)
                    Text("焚香 / 沙漏深度阅读挑战")
                        .font(.bookSerif(size: 19, weight: .bold))
                        .foregroundStyle(palette.inkPrimary)
                    Text("已累计完成 \(store.completedSessionsCount) 次专注契约")
                        .font(.caption)
                        .foregroundStyle(palette.inkMuted)
                }
                .padding(.top, 8)

                // Style picker
                HStack(spacing: 10) {
                    ForEach(FocusRitualStyle.allCases) { s in
                        let active = selectedStyle == s
                        Button {
                            selectedStyle = s
                        } label: {
                            Label(s.displayName, systemImage: s.systemImage)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(active ? palette.primaryButtonFg : palette.inkPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(active ? palette.accent : palette.cardElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }

                // Duration pills
                HStack(spacing: 10) {
                    ForEach([15, 25, 45, 60], id: \.self) { mins in
                        let active = selectedMinutes == mins
                        Button {
                            selectedMinutes = mins
                        } label: {
                            Text("\(mins) 分钟")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(active ? palette.primaryButtonFg : palette.inkPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(active ? palette.accent : palette.cardElevated, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }

                Spacer()

                Button {
                    store.start(minutes: selectedMinutes, style: selectedStyle)
                    dismiss()
                } label: {
                    Text("点香开卷（\(selectedMinutes) 分钟）")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(palette.accent, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(20)
            .studyCanvas(palette)
            .navigationTitle("专注阅读仪式")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(palette.inkSecondary)
                }
            }
        }
    }
}
