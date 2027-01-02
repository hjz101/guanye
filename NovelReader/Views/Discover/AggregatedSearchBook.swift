import SwiftUI

/// Per-source telemetry collected during an aggregated search pass.
struct AggregatedSourceMetrics: Sendable, Hashable {
    var responseLatencyMs: Int?
    var updatedHint: String?
    var supportsComments: Bool
    var healthScore: Double

    init(
        responseLatencyMs: Int? = nil,
        updatedHint: String? = nil,
        supportsComments: Bool = false,
        healthScore: Double = 60
    ) {
        self.responseLatencyMs = responseLatencyMs
        self.updatedHint = updatedHint
        self.supportsComments = supportsComments
        self.healthScore = healthScore
    }
}

/// Detailed candidate source row inside an aggregated book group for side-by-side comparison.
struct AggregatedSourceEntry: Identifiable, Hashable, Sendable {
    let result: SearchBookResult
    var responseLatencyMs: Int?
    var latestChapterTitle: String
    var wordCount: String?
    var updatedHint: String?
    var supportsComments: Bool
    var healthScore: Double

    var id: String { "\(result.sourceIdentifier)|\(result.bookURL)" }

    var estimatedChapterNumber: Int? {
        SourceComparisonRanker.extractChapterNumber(from: latestChapterTitle)
    }

    init(result: SearchBookResult, metrics: AggregatedSourceMetrics? = nil) {
        self.result = result
        self.responseLatencyMs = metrics?.responseLatencyMs
        self.latestChapterTitle = result.latestChapter?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.wordCount = result.wordCount?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.updatedHint = metrics?.updatedHint
        self.supportsComments = metrics?.supportsComments ?? SourceComparisonRanker.inferSupportsComments(sourceName: result.sourceName)
        self.healthScore = metrics?.healthScore ?? 60
    }

    init(
        result: SearchBookResult,
        responseLatencyMs: Int?,
        latestChapterTitle: String,
        wordCount: String?,
        updatedHint: String?,
        supportsComments: Bool,
        healthScore: Double
    ) {
        self.result = result
        self.responseLatencyMs = responseLatencyMs
        self.latestChapterTitle = latestChapterTitle
        self.wordCount = wordCount
        self.updatedHint = updatedHint
        self.supportsComments = supportsComments
        self.healthScore = healthScore
    }
}

enum SourceCompareSortMode: String, CaseIterable, Identifiable, Sendable {
    case latestChapter = "最新章进度"
    case fastestLatency = "延迟最速"
    case healthScore = "书源健康分"

    var id: String { rawValue }
}

/// Pure, deterministic ranker for comparing multiple candidate sources of the same book.
enum SourceComparisonRanker {
    nonisolated static let commentHintKeywords: [String] = [
        "段评", "本章说", "想法", "书评", "评论", "起点", "番茄", "微信读书"
    ]

    nonisolated static func inferSupportsComments(
        sourceName: String,
        group: String? = nil,
        comment: String? = nil
    ) -> Bool {
        let haystack = "\(sourceName) \(group ?? "") \(comment ?? "")".lowercased()
        return commentHintKeywords.contains { haystack.contains($0.lowercased()) }
    }

    /// Extracts an estimated chapter index from common Chinese/Arabic chapter headings
    /// (e.g., "第1234章 ...", "第一千二百三十四回", "Chapter 88").
    nonisolated static func extractChapterNumber(from title: String) -> Int? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // 1. Arabic digits after "第" / "Chapter" / "Ch." or leading number.
        let patterns = [
            "第\\s*([0-9]{1,6})\\s*[章回节卷话集]",
            "(?i)(?:chapter|ch\\.?)\\s*([0-9]{1,6})",
            "^([0-9]{1,6})[\\.、\\s\\-]"
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
               match.numberOfRanges > 1,
               let range = Range(match.range(at: 1), in: trimmed),
               let value = Int(trimmed[range]) {
                return value
            }
        }

        // 2. Chinese numerals after "第" (e.g. 第一千二百三十四章).
        if let regex = try? NSRegularExpression(pattern: "第([零〇一二两三四五六七八九十百千万]{1,12})[章回节卷话集]"),
           let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
           match.numberOfRanges > 1,
           let range = Range(match.range(at: 1), in: trimmed),
           let parsed = parseChineseNumeral(String(trimmed[range])) {
            return parsed
        }

        // 3. Fallback: first standalone number in title.
        if let regex = try? NSRegularExpression(pattern: "([0-9]{1,6})"),
           let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
           match.numberOfRanges > 1,
           let range = Range(match.range(at: 1), in: trimmed),
           let value = Int(trimmed[range]) {
            return value
        }

        return nil
    }

    nonisolated static func parseChineseNumeral(_ text: String) -> Int? {
        let digits: [Character: Int] = [
            "零": 0, "〇": 0, "一": 1, "二": 2, "两": 2,
            "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9
        ]
        let units: [Character: Int] = ["十": 10, "百": 100, "千": 1000, "万": 10000]
        var total = 0
        var section = 0
        var current = 0
        var sawToken = false

        for ch in text {
            if let d = digits[ch] {
                current = d
                sawToken = true
            } else if let u = units[ch] {
                sawToken = true
                if u == 10000 {
                    section = (section + current) * u
                    total += section
                    section = 0
                    current = 0
                } else {
                    let factor = (current == 0 && u == 10 && section == 0 && total == 0) ? 1 : current
                    section += factor * u
                    current = 0
                }
            }
        }
        guard sawToken else { return nil }
        return total + section + current
    }

    /// Stable, deterministic comparator for the all-source comparison sheet.
    nonisolated static func sort(
        _ entries: [AggregatedSourceEntry],
        by mode: SourceCompareSortMode
    ) -> [AggregatedSourceEntry] {
        entries.sorted { lhs, rhs in
            switch mode {
            case .latestChapter:
                let lc = lhs.estimatedChapterNumber ?? -1
                let rc = rhs.estimatedChapterNumber ?? -1
                if lc != rc { return lc > rc }
                if lhs.latestChapterTitle.isEmpty != rhs.latestChapterTitle.isEmpty {
                    return !lhs.latestChapterTitle.isEmpty
                }
                if lhs.healthScore != rhs.healthScore { return lhs.healthScore > rhs.healthScore }
                return tieBreak(lhs, rhs)

            case .fastestLatency:
                let ll = lhs.responseLatencyMs ?? Int.max
                let rl = rhs.responseLatencyMs ?? Int.max
                if ll != rl { return ll < rl }
                if lhs.healthScore != rhs.healthScore { return lhs.healthScore > rhs.healthScore }
                return tieBreak(lhs, rhs)

            case .healthScore:
                if lhs.healthScore != rhs.healthScore { return lhs.healthScore > rhs.healthScore }
                let ll = lhs.responseLatencyMs ?? Int.max
                let rl = rhs.responseLatencyMs ?? Int.max
                if ll != rl { return ll < rl }
                return tieBreak(lhs, rhs)
            }
        }
    }

    /// Picks the single highest-value source balancing chapter freshness, health score, and speed.
    nonisolated static func bestSourceID(in entries: [AggregatedSourceEntry]) -> String? {
        guard !entries.isEmpty else { return nil }
        let maxChapter = entries.compactMap(\.estimatedChapterNumber).max() ?? 0
        return entries.max { lhs, rhs in
            compositeScore(lhs, maxChapter: maxChapter) < compositeScore(rhs, maxChapter: maxChapter)
        }?.id
    }

    private nonisolated static func compositeScore(_ entry: AggregatedSourceEntry, maxChapter: Int) -> Double {
        let healthPart = entry.healthScore * 0.55
        let chapterPart: Double
        if maxChapter > 0, let ch = entry.estimatedChapterNumber {
            chapterPart = (Double(ch) / Double(maxChapter)) * 30.0
        } else {
            chapterPart = entry.latestChapterTitle.isEmpty ? 0 : 12.0
        }
        let latencyPart: Double
        if let ms = entry.responseLatencyMs {
            latencyPart = max(0, 15.0 - Double(ms) / 300.0)
        } else {
            latencyPart = 6.0
        }
        return healthPart + chapterPart + latencyPart + (entry.supportsComments ? 2.0 : 0)
    }

    private nonisolated static func tieBreak(_ lhs: AggregatedSourceEntry, _ rhs: AggregatedSourceEntry) -> Bool {
        if lhs.result.sourceName != rhs.result.sourceName {
            return lhs.result.sourceName < rhs.result.sourceName
        }
        return lhs.id < rhs.id
    }
}

/// Aggregated search entry merging the same book (`title + author`) across multiple book sources.
struct AggregatedSearchBook: Identifiable, Sendable {
    let id: String
    let primary: SearchBookResult
    let sources: [SearchBookResult]
    let sourceEntries: [AggregatedSourceEntry]

    init(
        id: String,
        primary: SearchBookResult,
        sources: [SearchBookResult],
        sourceEntries: [AggregatedSourceEntry]? = nil
    ) {
        self.id = id
        self.primary = primary
        self.sources = sources
        self.sourceEntries = sourceEntries ?? sources.map { AggregatedSourceEntry(result: $0) }
    }

    var title: String { primary.title }
    var author: String { primary.author }
    var intro: String {
        sources.map(\.intro).max(by: { $0.count < $1.count }) ?? primary.intro
    }
    var coverSource: SearchBookResult? {
        sources.first {
            guard let c = $0.coverURL else { return false }
            return !c.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
    var coverURL: String? {
        coverSource?.coverURL
    }
    var coverReferer: String? {
        coverSource?.sourceIdentifier
    }
    var latestChapter: String? {
        sources.compactMap(\.latestChapter).first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
    }
    var sourceCount: Int { sources.count }

    static func normalizeTitle(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "《", with: "")
            .replacingOccurrences(of: "》", with: "")
            .lowercased()
    }

    static func normalizeAuthor(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["作者：", "作者:", "著：", "著:", "文/", "by ", "By "] {
            if s.hasPrefix(prefix) {
                s = String(s.dropFirst(prefix.count))
            }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Deduplicates same-book results across multiple sources and ranks by keyword relevance.
    static func aggregate(
        _ rawItems: [SearchBookResult],
        keyword: String,
        metricsBySourceID: [String: AggregatedSourceMetrics] = [:]
    ) -> [AggregatedSearchBook] {
        var buckets: [String: [SearchBookResult]] = [:]
        var keyOrder: [String] = []

        for item in rawItems {
            let normTitle = normalizeTitle(item.title)
            guard !normTitle.isEmpty else { continue }
            let normAuthor = normalizeAuthor(item.author)
            let key = "\(normTitle)|\(normAuthor)"

            if var existing = buckets[key] {
                let duplicate = existing.contains {
                    $0.sourceIdentifier == item.sourceIdentifier && $0.bookURL == item.bookURL
                }
                if !duplicate {
                    existing.append(item)
                    buckets[key] = existing
                }
            } else {
                buckets[key] = [item]
                keyOrder.append(key)
            }
        }

        let normKeyword = normalizeTitle(keyword)

        func itemQualityScore(_ r: SearchBookResult) -> Int {
            var score = 0
            if let cover = r.coverURL, !cover.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { score += 4 }
            if !r.intro.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { score += 2 }
            if let latest = r.latestChapter, !latest.isEmpty { score += 2 }
            if let metrics = metricsBySourceID[r.sourceIdentifier] {
                score += Int(metrics.healthScore / 20.0)
            }
            return score
        }

        let groups: [AggregatedSearchBook] = keyOrder.compactMap { key in
            guard let list = buckets[key], !list.isEmpty else { return nil }
            let sortedSources = list.sorted { itemQualityScore($0) > itemQualityScore($1) }
            guard let best = sortedSources.first else { return nil }
            let entries = sortedSources.map { result in
                AggregatedSourceEntry(result: result, metrics: metricsBySourceID[result.sourceIdentifier])
            }
            return AggregatedSearchBook(id: key, primary: best, sources: sortedSources, sourceEntries: entries)
        }

        guard !normKeyword.isEmpty else {
            return groups.sorted { lhs, rhs in
                if lhs.sourceCount != rhs.sourceCount { return lhs.sourceCount > rhs.sourceCount }
                return lhs.title < rhs.title
            }
        }

        func relevanceTier(_ book: AggregatedSearchBook) -> Int {
            let t = normalizeTitle(book.title)
            let a = normalizeAuthor(book.author)
            if t == normKeyword { return 0 }
            if t.hasPrefix(normKeyword) { return 1 }
            if a == normKeyword { return 2 }
            if t.contains(normKeyword) { return 3 }
            if a.contains(normKeyword) { return 4 }
            return 5
        }

        return groups.sorted { lhs, rhs in
            let lt = relevanceTier(lhs)
            let rt = relevanceTier(rhs)
            if lt != rt { return lt < rt }
            if lhs.sourceCount != rhs.sourceCount { return lhs.sourceCount > rhs.sourceCount }
            let lc = lhs.coverURL != nil
            let rc = rhs.coverURL != nil
            if lc != rc { return lc }
            return lhs.title < rhs.title
        }
    }
}

struct AggregatedSearchRow: View {
    let group: AggregatedSearchBook
    let palette: AppSkinPalette
    var matchBadge: String? = nil
    var onOpenCompare: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            DiscoverHardcoverThumb(
                title: group.title,
                author: group.author,
                coverURL: group.coverURL,
                referer: group.coverReferer,
                badge: group.sourceCount > 1 ? "\(group.sourceCount)源" : nil,
                palette: palette,
                compact: true
            )
            .frame(width: 60, height: 84)

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .center, spacing: 6) {
                    Text(group.title)
                        .font(.bookSerif(size: 16.5, weight: .bold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)

                    if let matchBadge, !matchBadge.isEmpty {
                        Text(matchBadge)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(palette.accent.opacity(0.12), in: Capsule())
                    }

                    Spacer(minLength: 4)

                    if group.sourceCount > 1, let onOpenCompare {
                        Button(action: onOpenCompare) {
                            HStack(spacing: 3) {
                                Image(systemName: "tablecells")
                                    .font(.system(size: 9.5, weight: .semibold))
                                Text("比对 \(group.sourceCount) 源")
                                    .font(.system(size: 10.5, weight: .semibold))
                            }
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(palette.accent.opacity(0.14), in: Capsule())
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("全源比对表，共 \(group.sourceCount) 个书源")
                    } else {
                        Text(group.sourceCount > 1 ? "已聚合 \(group.sourceCount) 源" : group.primary.sourceName)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(palette.accent)
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(palette.accent.opacity(0.12), in: Capsule())
                    }
                }

                Text(group.author.isEmpty ? "佚名" : group.author)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)

                if !group.intro.isEmpty {
                    Text(group.intro)
                        .font(.caption)
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(2)
                        .lineSpacing(2)
                }

                if let latest = group.latestChapter, !latest.isEmpty {
                    Text("最新：\(latest)")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studyCard(palette, cornerRadius: 18)
    }
}

/// Side-by-side comparison sheet for all candidate sources of an aggregated search book.
struct AggregatedSourceCompareSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let group: AggregatedSearchBook
    var onSelectPreferred: ((SearchBookResult) -> Void)? = nil

    @State private var sortMode: SourceCompareSortMode = .latestChapter
    @State private var preferredSourceID: String?
    @State private var selectedBookDetail: BookDetailNavigationTarget?

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var sortedEntries: [AggregatedSourceEntry] {
        SourceComparisonRanker.sort(group.sourceEntries, by: sortMode)
    }

    private var bestID: String? {
        SourceComparisonRanker.bestSourceID(in: group.sourceEntries)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                StudyCanvasBackgroundView(palette: palette).ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        headerCard
                        sortPickerStrip
                        entriesTable
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 26)
                }
            }
            .navigationTitle("全源比对表")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $selectedBookDetail) { target in
                BookDetailView(
                    result: target.result,
                    alternateSources: target.alternateSources,
                    preloadedSource: target.preloadedSource
                )
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(palette.accent)
                }
            }
        }
    }

    private var headerCard: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(group.title)
                    .font(.bookSerif(size: 18, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(1)
                Text("\(group.author.isEmpty ? "佚名" : group.author) · 共聚合 \(group.sourceEntries.count) 个候选书源")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
            }
            Spacer()
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }

    private var sortPickerStrip: some View {
        HStack(spacing: 8) {
            ForEach(SourceCompareSortMode.allCases) { mode in
                let selected = sortMode == mode
                Button {
                    withAnimation(AppMotion.snappy) {
                        sortMode = mode
                    }
                } label: {
                    Text(mode.rawValue)
                        .font(.caption.weight(selected ? .semibold : .medium))
                        .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background {
                            if selected {
                                Capsule().fill(palette.primaryButtonBg)
                            } else {
                                Capsule().fill(palette.cardElevated)
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var entriesTable: some View {
        LazyVStack(spacing: 10) {
            ForEach(sortedEntries) { entry in
                let isBest = entry.id == bestID
                let isPreferred = preferredSourceID == entry.id
                let reorderedAlternates = [entry.result] + group.sources.filter {
                    !($0.sourceIdentifier == entry.result.sourceIdentifier && $0.bookURL == entry.result.bookURL)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Button {
                        guard selectedBookDetail == nil else { return }
                        selectedBookDetail = BookDetailNavigationTarget(
                            result: entry.result,
                            alternateSources: reorderedAlternates
                        )
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 6) {
                                latencyDot(ms: entry.responseLatencyMs)
                                Text(entry.result.sourceName)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.inkPrimary)
                                    .lineLimit(1)

                                if isBest {
                                    Text("推荐")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(palette.primaryButtonFg)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(palette.accent, in: Capsule())
                                }

                                if isPreferred {
                                    Text("首选")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(palette.accent)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(palette.accent.opacity(0.14), in: Capsule())
                                }

                                Spacer()

                                Text(latencyText(ms: entry.responseLatencyMs))
                                    .font(.caption.monospacedDigit().weight(.medium))
                                    .foregroundStyle(palette.inkSecondary)
                            }

                            HStack(spacing: 10) {
                                Label(
                                    entry.latestChapterTitle.isEmpty ? "暂无最新章信息" : entry.latestChapterTitle,
                                    systemImage: "bookmark"
                                )
                                .font(.caption)
                                .foregroundStyle(palette.inkSecondary)
                                .lineLimit(1)

                                Spacer(minLength: 4)

                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(palette.inkMuted)
                            }

                            HStack(spacing: 12) {
                                metricPill(
                                    icon: "heart.text.square",
                                    text: "健康 \(Int(entry.healthScore.rounded()))"
                                )
                                if let wc = entry.wordCount, !wc.isEmpty {
                                    metricPill(icon: "textformat.size", text: wc)
                                }
                                if entry.supportsComments {
                                    metricPill(icon: "text.bubble", text: "段评")
                                }
                                if let ch = entry.estimatedChapterNumber {
                                    metricPill(icon: "number", text: "约\(ch)章")
                                }
                                Spacer()
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if let onSelectPreferred {
                        HStack {
                            Spacer()
                            Button {
                                preferredSourceID = entry.id
                                onSelectPreferred(entry.result)
                            } label: {
                                Text(isPreferred ? "已设为首选源" : "设为首选源")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(isPreferred ? palette.inkMuted : palette.accent)
                                    .frame(minWidth: 88, minHeight: 44)
                                    .padding(.horizontal, 10)
                                    .background(palette.cardElevated, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(14)
                .studyCard(palette, cornerRadius: 16)
            }
        }
    }

    private func metricPill(icon: String, text: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 10))
            Text(text)
                .font(.system(size: 10.5, weight: .medium))
                .monospacedDigit()
        }
        .foregroundStyle(palette.inkMuted)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(palette.cardElevated, in: Capsule())
    }

    private func latencyDot(ms: Int?) -> some View {
        let color: Color
        if let ms {
            if ms < 900 {
                color = palette.accent
            } else if ms < 2500 {
                color = palette.inkSecondary
            } else {
                color = palette.inkMuted
            }
        } else {
            color = palette.inkMuted.opacity(0.6)
        }
        return Circle()
            .fill(color)
            .frame(width: 8, height: 8)
    }

    private func latencyText(ms: Int?) -> String {
        guard let ms else { return "-- ms" }
        return "\(ms) ms"
    }
}
