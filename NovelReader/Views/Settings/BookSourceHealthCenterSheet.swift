import SwiftData
import SwiftUI

/// Dedicated Book Source Health Check Center: configurable multi-stage validation
/// (Search / Explore / TOC / Content), automatic invalid-group tagging, Fast/Normal/Slow/Failed
/// tier breakdown, one-tap disabling of dead sources, and direct AI diagnostic repair.
struct BookSourceHealthCenterSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext
    @Environment(ThemeManager.self) private var themeManager

    let sources: [BookSourceRecord]

    private struct ProbeOutcome: Sendable {
        let url: String
        let latencyMs: Int?
        let resultCount: Int
        let errorReason: String?
        let invalidTags: [BookSourceInvalidTag]
        let debugSteps: [LegadoDebugStep]
    }

    private struct AIDiagnosisTarget: Identifiable {
        let id = UUID()
        let record: BookSourceRecord
        let source: LegadoBookSource
        let debugSteps: [LegadoDebugStep]
    }

    @State private var healthStore = BookSourceHealthStore.shared
    @State private var selectedTier: BookSourceHealthRecord.Tier? = nil
    @State private var showCheckOptions = false
    @State private var isProbing = false
    @State private var completedCount = 0
    @State private var totalCount = 0
    @State private var statusBanner: String? = nil
    @State private var probeTask: Task<Void, Never>? = nil
    @State private var lastDebugStepsByURL: [String: [LegadoDebugStep]] = [:]
    @State private var aiDiagnosisTarget: AIDiagnosisTarget? = nil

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
                    AnyView(kpiStrip)
                    AnyView(checkOptionsCard)
                    AnyView(actionBar)

                    if isProbing {
                        VStack(alignment: .leading, spacing: 6) {
                            ProgressView(value: Double(completedCount), total: Double(max(1, totalCount)))
                                .tint(palette.accent)
                            Text("正在全链路并发体检：\(completedCount) / \(totalCount) 条书源…")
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
                            BookSourceHealthRowView(
                                source: source,
                                record: healthStore.record(for: source.sourceURL),
                                palette: palette,
                                onToggleEnabled: { isEnabled in
                                    source.enabled = isEnabled
                                    try? modelContext.save()
                                },
                                onDiagnose: { parsed in
                                    aiDiagnosisTarget = AIDiagnosisTarget(
                                        record: source,
                                        source: parsed,
                                        debugSteps: lastDebugStepsByURL[source.sourceURL] ?? []
                                    )
                                }
                            )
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
            .sheet(item: $aiDiagnosisTarget) { target in
                BookSourceAIDiagnosticSheet(
                    mode: .diagnose(
                        source: target.source,
                        debugSteps: target.debugSteps,
                        onApply: { patched in
                            target.record.name = patched.bookSourceName
                            target.record.groupName = BookSourceGroupTagHelper.applyingInvalidTags([], to: patched.bookSourceGroup ?? target.record.groupName)
                            var cleanedPatched = patched
                            cleanedPatched.bookSourceGroup = target.record.groupName.isEmpty ? nil : target.record.groupName
                            target.record.rawJSON = cleanedPatched.toPrettyJSONString()
                            target.record.enabled = true
                            target.record.updatedAt = .now
                            try? modelContext.save()
                            statusBanner = "已应用 AI 修复补丁至「\(patched.bookSourceName)」，可重新体检验证。"
                        }
                    )
                )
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

    private var checkOptionsCard: some View {
        DisclosureGroup(isExpanded: $showCheckOptions) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("测试词")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.inkSecondary)
                    TextField("默认：斗破", text: $healthStore.checkConfig.testKeyword)
                        .font(.caption)
                        .textFieldStyle(.plain)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 36)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                HStack(spacing: 8) {
                    stageTogglePill("搜索", isOn: $healthStore.checkConfig.checkSearch)
                    stageTogglePill("发现", isOn: $healthStore.checkConfig.checkExplore)
                    stageTogglePill("目录", isOn: $healthStore.checkConfig.checkToc)
                    stageTogglePill("正文", isOn: $healthStore.checkConfig.checkContent)
                }

                Toggle("失败时自动写入失效分组标签（如「目录失效」）", isOn: $healthStore.checkConfig.autoTagInvalidGroups)
                    .font(.caption)
                    .foregroundStyle(palette.inkPrimary)
                    .tint(palette.accent)

                HStack {
                    Text("并发数：\(healthStore.checkConfig.clampedConcurrency)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(palette.inkSecondary)
                    Spacer()
                    Stepper("", value: $healthStore.checkConfig.concurrency, in: 1...12)
                        .labelsHidden()
                }
            }
            .padding(.top, 8)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "slider.horizontal.3")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                Text("体检项目与失效分组配置")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text(activeStagesSummary)
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            }
        }
        .tint(palette.accent)
        .padding(12)
        .studyCard(palette, cornerRadius: 14)
    }

    private var activeStagesSummary: String {
        var parts: [String] = []
        if healthStore.checkConfig.checkSearch { parts.append("搜索") }
        if healthStore.checkConfig.checkExplore { parts.append("发现") }
        if healthStore.checkConfig.checkToc { parts.append("目录") }
        if healthStore.checkConfig.checkContent { parts.append("正文") }
        return parts.isEmpty ? "搜索" : parts.joined(separator: "·")
    }

    private func stageTogglePill(_ title: String, isOn: Binding<Bool>) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            Text(title)
                .font(.caption.weight(isOn.wrappedValue ? .semibold : .regular))
                .foregroundStyle(isOn.wrappedValue ? palette.primaryButtonFg : palette.inkPrimary)
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(
                    isOn.wrappedValue ? palette.accent : palette.cardElevated,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
        }
        .buttonStyle(.plain)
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


    private func startFullHealthCheck() {
        probeTask?.cancel()
        let config = healthStore.checkConfig
        let recordByURL = Dictionary(uniqueKeysWithValues: sources.map { ($0.sourceURL, $0) })
        let workItems = sources.map { (url: $0.sourceURL, parsed: $0.parsedSource) }
        guard !workItems.isEmpty else { return }

        isProbing = true
        completedCount = 0
        totalCount = workItems.count
        statusBanner = nil

        probeTask = Task {
            let maxConcurrency = config.clampedConcurrency
            var nextIndex = 0
            await withTaskGroup(of: ProbeOutcome.self) { group in
                func enqueueNext() {
                    guard nextIndex < workItems.count else { return }
                    let item = workItems[nextIndex]
                    nextIndex += 1
                    group.addTask {
                        await Self.probe(url: item.url, source: item.parsed, config: config)
                    }
                }

                for _ in 0..<min(maxConcurrency, workItems.count) { enqueueNext() }

                for await outcome in group {
                    if Task.isCancelled { break }
                    lastDebugStepsByURL[outcome.url] = outcome.debugSteps
                    if let ms = outcome.latencyMs, outcome.errorReason == nil {
                        healthStore.recordSuccess(sourceURL: outcome.url, latencyMs: ms, resultCount: outcome.resultCount)
                        if config.autoTagInvalidGroups, let rec = recordByURL[outcome.url] {
                            applyInvalidTags([], to: rec)
                        }
                    } else {
                        healthStore.recordFailure(
                            sourceURL: outcome.url,
                            reason: outcome.errorReason ?? "不可用",
                            invalidTags: outcome.invalidTags
                        )
                        if config.autoTagInvalidGroups, let rec = recordByURL[outcome.url] {
                            applyInvalidTags(outcome.invalidTags, to: rec)
                        }
                    }
                    completedCount += 1
                    enqueueNext()
                }
            }
            guard !Task.isCancelled else { return }
            if config.autoTagInvalidGroups {
                try? modelContext.save()
            }
            isProbing = false
            statusBanner = "全链路体检完成：极速 \(count(for: .fast)) 条，正常 \(count(for: .normal)) 条，缓慢 \(count(for: .slow)) 条，失效 \(count(for: .failed)) 条。"
        }
    }

    private func applyInvalidTags(_ tags: [BookSourceInvalidTag], to record: BookSourceRecord) {
        let updated = BookSourceGroupTagHelper.applyingInvalidTags(tags, to: record.groupName)
        guard updated != record.groupName else { return }
        record.groupName = updated
        if var parsed = record.parsedSource {
            parsed.bookSourceGroup = updated.isEmpty ? nil : updated
            record.rawJSON = parsed.toPrettyJSONString()
        }
    }

    private nonisolated static func probe(
        url: String,
        source: LegadoBookSource?,
        config: BookSourceCheckConfig
    ) async -> ProbeOutcome {
        guard let source else {
            return ProbeOutcome(
                url: url,
                latencyMs: nil,
                resultCount: 0,
                errorReason: "JSON 解析失败",
                invalidTags: [.jsonError],
                debugSteps: []
            )
        }

        let provider = LegadoProvider(source: source)
        let keyword = (source.ruleSearch?.checkKeyWord?.trimmingCharacters(in: .whitespacesAndNewlines))
            .flatMap { $0.isEmpty ? nil : $0 } ?? config.effectiveKeyword
        let overallStart = ContinuousClock.now
        var steps: [LegadoDebugStep] = []
        var sampleBook: SearchBookResult?
        var hitCount = 0

        // 1. Optional Explore check
        if config.checkExplore && source.hasExploreRules {
            let stepStart = ContinuousClock.now
            do {
                let kinds = try await provider.fetchExploreKinds()
                if let firstURLKind = kinds.first(where: { !$0.isHeader && !$0.url.isEmpty }) {
                    let exploreItems = try await provider.explore(urlSpec: firstURLKind.url, page: 1)
                    let durMs = elapsedMs(since: stepStart)
                    if exploreItems.isEmpty {
                        let reason = "发现页「\(firstURLKind.title)」返回空列表"
                        steps.append(LegadoDebugStep(stage: "发现", success: false, summary: reason, detail: firstURLKind.url, durationMs: durMs))
                        return ProbeOutcome(url: url, latencyMs: nil, resultCount: 0, errorReason: reason, invalidTags: [.exploreFailed], debugSteps: steps)
                    }
                    steps.append(LegadoDebugStep(stage: "发现", success: true, summary: "命中 \(exploreItems.count) 本", detail: firstURLKind.title, durationMs: durMs))
                    if sampleBook == nil { sampleBook = exploreItems.first }
                    hitCount = max(hitCount, exploreItems.count)
                }
            } catch {
                let durMs = elapsedMs(since: stepStart)
                let msg = error.localizedDescription
                steps.append(LegadoDebugStep(stage: "发现", success: false, summary: msg, detail: "", durationMs: durMs))
                let tags = BookSourceGroupTagHelper.classifyFailure(stage: .exploreFailed, errorMessage: msg)
                return ProbeOutcome(url: url, latencyMs: nil, resultCount: 0, errorReason: "发现失败：\(msg)", invalidTags: tags, debugSteps: steps)
            }
        }

        // 2. Search check (default on)
        if config.checkSearch || sampleBook == nil {
            let stepStart = ContinuousClock.now
            do {
                let items = try await provider.search(keyword: keyword)
                let durMs = elapsedMs(since: stepStart)
                if items.isEmpty {
                    let reason = "搜索「\(keyword)」返回空结果"
                    steps.append(LegadoDebugStep(stage: "搜索", success: false, summary: reason, detail: keyword, durationMs: durMs))
                    return ProbeOutcome(url: url, latencyMs: nil, resultCount: 0, errorReason: reason, invalidTags: [.searchFailed], debugSteps: steps)
                }
                hitCount = items.count
                sampleBook = items.first
                steps.append(LegadoDebugStep(stage: "搜索", success: true, summary: "命中 \(items.count) 本", detail: items.first?.title ?? "", durationMs: durMs))
            } catch {
                let durMs = elapsedMs(since: stepStart)
                let msg = error.localizedDescription
                steps.append(LegadoDebugStep(stage: "搜索", success: false, summary: msg, detail: keyword, durationMs: durMs))
                let tags = BookSourceGroupTagHelper.classifyFailure(stage: .searchFailed, errorMessage: msg)
                return ProbeOutcome(url: url, latencyMs: nil, resultCount: 0, errorReason: "搜索失败：\(msg)", invalidTags: tags, debugSteps: steps)
            }
        }

        // 3. TOC & optional Content check
        if (config.checkToc || config.checkContent), let book = sampleBook {
            let descriptor = BookDescriptor(
                id: UUID(),
                title: book.title,
                sourceType: .legadoSource,
                sourceIdentifier: url,
                bookURL: book.bookURL,
                tocURL: book.tocURL
            )
            let tocStart = ContinuousClock.now
            var firstChapter: ChapterMeta?
            do {
                let chapters = try await provider.fetchChapters(for: descriptor)
                let durMs = elapsedMs(since: tocStart)
                if chapters.isEmpty {
                    let reason = "目录解析返回 0 章"
                    steps.append(LegadoDebugStep(stage: "目录", success: false, summary: reason, detail: book.bookURL, durationMs: durMs))
                    return ProbeOutcome(url: url, latencyMs: nil, resultCount: hitCount, errorReason: reason, invalidTags: [.tocFailed], debugSteps: steps)
                }
                firstChapter = chapters.first(where: { !$0.url.isEmpty }) ?? chapters.first
                steps.append(LegadoDebugStep(stage: "目录", success: true, summary: "共 \(chapters.count) 章", detail: firstChapter?.title ?? "", durationMs: durMs))
            } catch {
                let durMs = elapsedMs(since: tocStart)
                let msg = error.localizedDescription
                steps.append(LegadoDebugStep(stage: "目录", success: false, summary: msg, detail: book.bookURL, durationMs: durMs))
                let tags = BookSourceGroupTagHelper.classifyFailure(stage: .tocFailed, errorMessage: msg)
                return ProbeOutcome(url: url, latencyMs: nil, resultCount: hitCount, errorReason: "目录失败：\(msg)", invalidTags: tags, debugSteps: steps)
            }

            if config.checkContent, !source.isAudioSource, !source.isVideoSource, let chapter = firstChapter {
                let contentStart = ContinuousClock.now
                do {
                    let text = try await provider.fetchContent(for: descriptor, chapter: chapter)
                    let durMs = elapsedMs(since: contentStart)
                    if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        let reason = "正文提取为空"
                        steps.append(LegadoDebugStep(stage: "正文", success: false, summary: reason, detail: chapter.url, durationMs: durMs))
                        return ProbeOutcome(url: url, latencyMs: nil, resultCount: hitCount, errorReason: reason, invalidTags: [.contentFailed], debugSteps: steps)
                    }
                    steps.append(LegadoDebugStep(stage: "正文", success: true, summary: "提取 \(text.count) 字", detail: String(text.prefix(80)), durationMs: durMs))
                } catch {
                    let durMs = elapsedMs(since: contentStart)
                    let msg = error.localizedDescription
                    steps.append(LegadoDebugStep(stage: "正文", success: false, summary: msg, detail: chapter.url, durationMs: durMs))
                    let tags = BookSourceGroupTagHelper.classifyFailure(stage: .contentFailed, errorMessage: msg)
                    return ProbeOutcome(url: url, latencyMs: nil, resultCount: hitCount, errorReason: "正文失败：\(msg)", invalidTags: tags, debugSteps: steps)
                }
            }
        }

        let totalMs = elapsedMs(since: overallStart)
        return ProbeOutcome(url: url, latencyMs: totalMs, resultCount: hitCount, errorReason: nil, invalidTags: [], debugSteps: steps)
    }

    private nonisolated static func elapsedMs(since start: ContinuousClock.Instant) -> Int {
        let dur = start.duration(to: .now)
        return max(1, Int((Double(dur.components.seconds) + Double(dur.components.attoseconds) / 1e18) * 1000))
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

private struct BookSourceHealthRowView: View {
    let source: BookSourceRecord
    let record: BookSourceHealthRecord?
    let palette: AppSkinPalette
    let onToggleEnabled: (Bool) -> Void
    let onDiagnose: (LegadoBookSource) -> Void

    var body: some View {
        let invalidTags = record?.resolvedInvalidTags ?? []
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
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
                    if let err = record?.lastError, record?.tier == .failed {
                        Text(err)
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                            .lineLimit(1)
                    } else if let record {
                        Text("命中 \(record.resultCount) 本 · 成功 \(record.successCount) 次")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(palette.inkSecondary)
                    } else {
                        Text("尚未体检")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }
                }

                Spacer(minLength: 6)

                if let record {
                    Text(record.latencyMs.map { "\(record.tier.rawValue) \($0)ms" } ?? record.tier.rawValue)
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(record.tier == .fast ? palette.primaryButtonFg : palette.inkPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            record.tier == .fast ? palette.accent : palette.cardElevated,
                            in: Capsule()
                        )
                }

                Toggle("", isOn: Binding(
                    get: { source.enabled },
                    set: { onToggleEnabled($0) }
                ))
                .labelsHidden()
                .tint(palette.accent)
            }

            if record?.tier == .failed {
                HStack(spacing: 6) {
                    ForEach(invalidTags, id: \.self) { tag in
                        Text(tag)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(palette.destructiveInk)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(palette.destructiveInk.opacity(0.10), in: Capsule())
                    }
                    Spacer(minLength: 4)
                    if let parsed = source.parsedSource {
                        Button {
                            onDiagnose(parsed)
                        } label: {
                            Label("AI 诊断修复", systemImage: "sparkles")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(palette.accent)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(palette.accent.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(12)
        .studyCard(palette, cornerRadius: 14)
    }
}
