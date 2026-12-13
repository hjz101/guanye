import SwiftData
import SwiftUI

/// Dedicated Book Source Health Check Center: concurrent latency probing, Fast/Normal/Slow/Failed
/// tier breakdown, one-tap disabling of dead sources, and priority sorting.
struct BookSourceHealthCenterSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext
    @Environment(ThemeManager.self) private var themeManager

    let sources: [BookSourceRecord]

    @State private var healthStore = BookSourceHealthStore.shared
    @State private var selectedTier: BookSourceHealthRecord.Tier? = nil
    @State private var isProbing = false
    @State private var completedCount = 0
    @State private var totalCount = 0
    @State private var statusBanner: String? = nil
    @State private var probeTask: Task<Void, Never>? = nil

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private func count(for tier: BookSourceHealthRecord.Tier) -> Int {
        sources.filter { healthStore.record(for: $0.sourceURL)?.tier == tier }.count
    }

    private var filteredSources: [BookSourceRecord] {
        let base: [BookSourceRecord]
        if let selectedTier {
            base = sources.filter { healthStore.record(for: $0.sourceURL)?.tier == selectedTier }
        } else {
            base = sources
        }
        return base.sorted { lhs, rhs in
            let lScore = healthStore.record(for: lhs.sourceURL)?.healthScore ?? -1
            let rScore = healthStore.record(for: rhs.sourceURL)?.healthScore ?? -1
            if lScore != rScore { return lScore > rScore }
            return lhs.name < rhs.name
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    kpiStrip
                    actionBar

                    if isProbing {
                        VStack(alignment: .leading, spacing: 6) {
                            ProgressView(value: Double(completedCount), total: Double(max(1, totalCount)))
                                .tint(palette.accent)
                            Text("正在并发体检：\(completedCount) / \(totalCount) 条书源…")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(palette.inkSecondary)
                        }
                        .padding(14)
                        .studyCard(palette, cornerRadius: 14)
                    }

                    if let statusBanner {
                        Text(statusBanner)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .studyCard(palette, cornerRadius: 12)
                    }

                    tierFilterBar

                    LazyVStack(spacing: 10) {
                        ForEach(filteredSources) { source in
                            sourceRow(source)
                        }
                    }
                }
                .padding(16)
            }
            .studyCanvas(palette)
            .navigationTitle("书源健康体检中心")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") {
                        probeTask?.cancel()
                        dismiss()
                    }
                }
            }
            .onDisappear { probeTask?.cancel() }
        }
    }

    private var kpiStrip: some View {
        HStack(spacing: 10) {
            kpiTile(title: "极速", value: count(for: .fast), accent: true)
            kpiTile(title: "正常", value: count(for: .normal), accent: false)
            kpiTile(title: "缓慢", value: count(for: .slow), accent: false)
            kpiTile(title: "失效", value: count(for: .failed), accent: false)
        }
    }

    private func kpiTile(title: String, value: Int, accent: Bool) -> some View {
        VStack(spacing: 4) {
            Text("\(value)")
                .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(accent ? palette.accent : palette.inkPrimary)
            Text(title)
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .studyCard(palette, cornerRadius: 14)
    }

    private var actionBar: some View {
        HStack(spacing: 10) {
            Button {
                if isProbing {
                    probeTask?.cancel()
                    isProbing = false
                } else {
                    startFullHealthCheck()
                }
            } label: {
                Label(isProbing ? "停止体检" : "一键全面体检", systemImage: isProbing ? "stop.fill" : "stethoscope")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
            .disabled(sources.isEmpty)

            if count(for: .failed) > 0 {
                Button {
                    disableAllFailed()
                } label: {
                    Text("停用失效源")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .background(palette.accent.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var tierFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterChip(title: "全部（\(sources.count)）", active: selectedTier == nil) {
                    selectedTier = nil
                }
                ForEach(BookSourceHealthRecord.Tier.allCases) { tier in
                    filterChip(title: "\(tier.rawValue)（\(count(for: tier))）", active: selectedTier == tier) {
                        selectedTier = (selectedTier == tier) ? nil : tier
                    }
                }
            }
        }
    }

    private func filterChip(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(active ? .semibold : .regular))
                .foregroundStyle(active ? palette.primaryButtonFg : palette.inkPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(active ? palette.primaryButtonBg : palette.cardSurface, in: Capsule())
                .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: active ? 0 : 0.7))
        }
        .buttonStyle(.plain)
    }

    private func sourceRow(_ source: BookSourceRecord) -> some View {
        let rec = healthStore.record(for: source.sourceURL)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(source.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(source.enabled ? palette.inkPrimary : palette.inkMuted)
                        .lineLimit(1)
                    if !source.enabled {
                        Text("已停用")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(palette.inkMuted)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(palette.cardElevated, in: Capsule())
                    }
                }
                if let err = rec?.lastError, rec?.tier == .failed {
                    Text(err)
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                } else if let rec {
                    Text("命中 \(rec.resultCount) 本 · 成功 \(rec.successCount) 次")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(palette.inkSecondary)
                } else {
                    Text("尚未体检")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
            }

            Spacer(minLength: 6)

            if let rec {
                Text(rec.latencyMs.map { "\(rec.tier.rawValue) \($0)ms" } ?? rec.tier.rawValue)
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(rec.tier == .fast ? palette.primaryButtonFg : palette.inkPrimary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        rec.tier == .fast ? palette.accent : palette.cardElevated,
                        in: Capsule()
                    )
            }

            Toggle("", isOn: Binding(
                get: { source.enabled },
                set: {
                    source.enabled = $0
                    try? modelContext.save()
                }
            ))
            .labelsHidden()
            .tint(palette.accent)
        }
        .padding(12)
        .studyCard(palette, cornerRadius: 14)
    }

    private func startFullHealthCheck() {
        probeTask?.cancel()
        let workItems = sources.map { (url: $0.sourceURL, parsed: $0.parsedSource) }
        guard !workItems.isEmpty else { return }

        isProbing = true
        completedCount = 0
        totalCount = workItems.count
        statusBanner = nil

        probeTask = Task {
            let maxConcurrency = 6
            var nextIndex = 0
            await withTaskGroup(of: (String, Int?, Int, String?).self) { group in
                func enqueueNext() {
                    guard nextIndex < workItems.count else { return }
                    let item = workItems[nextIndex]
                    nextIndex += 1
                    group.addTask {
                        await Self.probe(url: item.url, source: item.parsed)
                    }
                }

                for _ in 0..<min(maxConcurrency, workItems.count) { enqueueNext() }

                for await (url, ms, hits, error) in group {
                    if Task.isCancelled { break }
                    if let ms, error == nil {
                        healthStore.recordSuccess(sourceURL: url, latencyMs: ms, resultCount: hits)
                    } else {
                        healthStore.recordFailure(sourceURL: url, reason: error ?? "不可用")
                    }
                    completedCount += 1
                    enqueueNext()
                }
            }
            guard !Task.isCancelled else { return }
            isProbing = false
            statusBanner = "体检完成：极速 \(count(for: .fast)) 条，正常 \(count(for: .normal)) 条，缓慢 \(count(for: .slow)) 条，失效 \(count(for: .failed)) 条。"
        }
    }

    private nonisolated static func probe(url: String, source: LegadoBookSource?) async -> (String, Int?, Int, String?) {
        guard let source else { return (url, nil, 0, "JSON 解析失败") }
        let keyword = (source.ruleSearch?.checkKeyWord?.trimmingCharacters(in: .whitespacesAndNewlines))
            .flatMap { $0.isEmpty ? nil : $0 } ?? "斗破"
        let start = ContinuousClock.now
        do {
            let items = try await LegadoProvider(source: source).search(keyword: keyword)
            let dur = start.duration(to: .now)
            let ms = max(1, Int((Double(dur.components.seconds) + Double(dur.components.attoseconds) / 1e18) * 1000))
            if items.isEmpty {
                return (url, nil, 0, "搜索返回空结果")
            }
            return (url, ms, items.count, nil)
        } catch {
            return (url, nil, 0, error.localizedDescription)
        }
    }

    private func disableAllFailed() {
        var count = 0
        for source in sources {
            if healthStore.record(for: source.sourceURL)?.tier == .failed && source.enabled {
                source.enabled = false
                count += 1
            }
        }
        try? modelContext.save()
        statusBanner = "已一键停用 \(count) 条失效书源。"
    }
}
