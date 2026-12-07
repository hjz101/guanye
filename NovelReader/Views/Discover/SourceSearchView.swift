import SwiftData
import SwiftUI

/// Aggregated search entry merging the same book (`title + author`) across multiple book sources.
struct AggregatedSearchBook: Identifiable, Sendable {
    let id: String
    let primary: SearchBookResult
    let sources: [SearchBookResult]

    var title: String { primary.title }
    var author: String { primary.author }
    var intro: String {
        sources.map(\.intro).max(by: { $0.count < $1.count }) ?? primary.intro
    }
    var coverURL: String? {
        sources.compactMap(\.coverURL).first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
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
    static func aggregate(_ rawItems: [SearchBookResult], keyword: String) -> [AggregatedSearchBook] {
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
            return score
        }

        let groups: [AggregatedSearchBook] = keyOrder.compactMap { key in
            guard let list = buckets[key], !list.isEmpty else { return nil }
            let sortedSources = list.sorted { itemQualityScore($0) > itemQualityScore($1) }
            guard let best = sortedSources.first else { return nil }
            return AggregatedSearchBook(id: key, primary: best, sources: sortedSources)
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

/// Dedicated book-source search canvas driven directly by the expanded bottom search bar
/// in `MainTabView`'s 3+1 morphing dock. Streams results concurrently and merges duplicate titles.
struct SourceSearchView: View {
    private enum HistoryKey {
        static let recentQueries = "search.recentQueries"
    }

    private enum SearchScope: Hashable {
        case all
        case customAPI
        case legadoSource(String) // bookSourceUrl
        case localLibrary
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(CustomAPIConfigStore.self) private var apiConfig
    @Environment(ThemeManager.self) private var themeManager
    @Query(filter: #Predicate<BookSourceRecord> { $0.enabled })
    private var enabledBookSources: [BookSourceRecord]

    @Binding var searchText: String
    let submitToken: UUID
    /// Opens a local book at a chapter/paragraph when the user taps a local hit.
    var onOpenLocalBook: ((Book, Int, Int) -> Void)? = nil

    @State private var scope: SearchScope = .all
    @State private var rawResults: [SearchBookResult] = []
    @State private var aggregatedResults: [AggregatedSearchBook] = []
    @State private var isSearching = false
    @State private var completedSourceCount = 0
    @State private var totalSourceCount = 0
    @State private var statusMessage: String?
    @State private var recentQueries: [String] = []
    @State private var activeSearchTask: Task<Void, Never>?
    @State private var localService = LocalLibrarySearchService()
    @State private var localHits: [LocalLibraryHit] = []

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var parsedSources: [LegadoBookSource] {
        enabledBookSources.compactMap(\.parsedSource)
    }

    private var totalActiveSourcesCount: Int {
        parsedSources.count + (apiConfig.isEnabled ? 1 : 0)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                StudyCanvasBackgroundView(palette: palette).ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        StudyPageHeader(
                            subtitle: "多源并发聚合 · 同名书籍自动合并去重",
                            title: "搜索书源",
                            palette: palette
                        )

                        sourceScopeStrip

                        if isSearching {
                            HStack(spacing: 10) {
                                ProgressView()
                                    .tint(palette.accent)
                                Text(
                                    totalSourceCount > 1
                                        ? "正在检索\(currentScopeLabel)（\(completedSourceCount)/\(totalSourceCount) 源已完成）..."
                                        : "正在从\(currentScopeLabel)检索..."
                                )
                                .font(.caption)
                                .foregroundStyle(palette.inkSecondary)
                                .monospacedDigit()
                                Spacer()
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 11)
                            .studyCard(palette, cornerRadius: 14)
                        }

                        if scope == .localLibrary {
                            localResultsSection
                        } else if !aggregatedResults.isEmpty {
                            VStack(alignment: .leading, spacing: 12) {
                                HStack {
                                    Text("聚合结果（\(aggregatedResults.count) 本 · \(rawResults.count) 条源记录）")
                                        .font(.bookSerif(size: 16, weight: .semibold))
                                        .foregroundStyle(palette.inkSecondary)
                                        .monospacedDigit()
                                    Spacer()
                                    Button("清空结果") {
                                        activeSearchTask?.cancel()
                                        rawResults = []
                                        aggregatedResults = []
                                        statusMessage = nil
                                        isSearching = false
                                    }
                                    .font(.caption)
                                    .foregroundStyle(palette.accent)
                                }
                                .padding(.horizontal, 2)

                                LazyVStack(spacing: 11) {
                                    ForEach(aggregatedResults) { group in
                                        NavigationLink {
                                            BookDetailView(result: group.primary, alternateSources: group.sources)
                                        } label: {
                                            AggregatedSearchRow(group: group, palette: palette)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        } else if let statusMessage {
                            VStack(spacing: 10) {
                                Image(systemName: "text.magnifyingglass")
                                    .font(.title2)
                                    .foregroundStyle(palette.inkMuted)
                                Text(statusMessage)
                                    .font(.subheadline)
                                    .foregroundStyle(palette.inkSecondary)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(26)
                            .studyCard(palette)
                        } else if !isSearching {
                            if !recentQueries.isEmpty {
                                recentSearchesCard
                            }
                            activeSourcesOverviewCard
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    .padding(.bottom, 24)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .toolbar(.hidden, for: .navigationBar)
            .onAppear {
                loadRecentQueries()
            }
            .onDisappear {
                activeSearchTask?.cancel()
            }
            .onChange(of: submitToken) { _, _ in
                triggerSearch(keyword: searchText)
            }
        }
    }

    // MARK: - Local Library Results

    private var localResultsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(localHits.isEmpty ? "本地藏书" : "本地命中（\(localHits.count)）")
                    .font(.bookSerif(size: 16, weight: .semibold))
                    .foregroundStyle(palette.inkSecondary)
                    .monospacedDigit()
                Spacer()
                if !localHits.isEmpty {
                    Button("清空") {
                        localService.cancel()
                        localHits = []
                    }
                    .font(.caption)
                    .foregroundStyle(palette.accent)
                }
            }
            .padding(.horizontal, 2)

            if localHits.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "books.vertical")
                        .font(.title2)
                        .foregroundStyle(palette.inkMuted)
                    Text("在上方输入关键词，检索已缓存正文、书签与笔记")
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(24)
                .studyCard(palette)
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(localHits) { hit in
                        localHitRow(hit)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func localHitRow(_ hit: LocalLibraryHit) -> some View {
        Button {
            let targetID = hit.bookID
            guard let book = try? modelContext.fetch(
                FetchDescriptor<Book>(predicate: #Predicate { $0.id == targetID })
            ).first else { return }
            onOpenLocalBook?(book, hit.chapterIndex, hit.paragraphIndex)
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Text(hit.bookTitle)
                        .font(.bookSerif(size: 14, weight: .semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)
                    StudyBadge(text: hit.kind == .content ? "正文" : hit.kind == .note ? "笔记" : "书签", palette: palette)
                    Spacer()
                    Text(hit.chapterTitle)
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                }
                highlightedSnippet(hit)
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(3)
            }
            .padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .studyCard(palette, cornerRadius: 13)
        }
        .buttonStyle(.plain)
    }

    private func highlightedSnippet(_ hit: LocalLibraryHit) -> some View {
        var attributed = AttributedString(hit.snippet)
        if let range = LocalLibraryMatcher.stringRange(for: hit.highlightRange, in: hit.snippet),
           let start = AttributedString.Index(range.lowerBound, within: attributed),
           let end = AttributedString.Index(range.upperBound, within: attributed) {
            attributed[start..<end].foregroundColor = palette.accent
            attributed[start..<end].font = .caption.weight(.semibold)
        }
        return Text(attributed)
    }

    // MARK: - Source Scope Filter

    private var currentScopeLabel: String {
        switch scope {
        case .all:
            return "全部已启用书源"
        case .customAPI:
            return apiConfig.useMockMode ? "内置示例书库" : "自有 API"
        case .legadoSource(let url):
            return parsedSources.first(where: { $0.bookSourceUrl == url })?.bookSourceName ?? "指定书源"
        case .localLibrary:
            return "本地藏书"
        }
    }

    private var sourceScopeStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                scopeChip(
                    title: "本地藏书",
                    selected: scope == .localLibrary
                ) {
                    scope = .localLibrary
                    if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        triggerSearch(keyword: searchText)
                    }
                }

                scopeChip(
                    title: "全部书源（\(totalActiveSourcesCount)）",
                    selected: scope == .all
                ) {
                    scope = .all
                    if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        triggerSearch(keyword: searchText)
                    }
                }

                if apiConfig.isEnabled {
                    scopeChip(
                        title: apiConfig.useMockMode ? "示例书库" : "自有 API",
                        selected: scope == .customAPI
                    ) {
                        scope = .customAPI
                        if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            triggerSearch(keyword: searchText)
                        }
                    }
                }

                ForEach(parsedSources, id: \.bookSourceUrl) { src in
                    scopeChip(
                        title: src.bookSourceName,
                        selected: scope == .legadoSource(src.bookSourceUrl)
                    ) {
                        scope = .legadoSource(src.bookSourceUrl)
                        if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            triggerSearch(keyword: searchText)
                        }
                    }
                }
            }
        }
    }

    private func scopeChip(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(selected ? .semibold : .medium))
                .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                .padding(.horizontal, 13)
                .padding(.vertical, 7.5)
                .background(selected ? palette.primaryButtonBg : palette.cardSurface, in: Capsule())
                .overlay(Capsule().strokeBorder(selected ? .clear : palette.cardBorder, lineWidth: 0.8))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Recent Searches & Overview Cards

    private var recentSearchesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("最近搜索")
                    .font(.bookSerif(size: 16, weight: .semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Button("清空") {
                    recentQueries = []
                    UserDefaults.standard.removeObject(forKey: HistoryKey.recentQueries)
                }
                .font(.caption)
                .foregroundStyle(palette.inkMuted)
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), alignment: .leading)], alignment: .leading, spacing: 8) {
                ForEach(recentQueries, id: \.self) { query in
                    Button {
                        searchText = query
                        triggerSearch(keyword: query)
                    } label: {
                        Text(query)
                            .font(.caption)
                            .foregroundStyle(palette.inkPrimary)
                            .lineLimit(1)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6.5)
                            .background(palette.cardElevated, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studyCard(palette)
    }

    private var activeSourcesOverviewCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("已就绪的检索源")
                    .font(.bookSerif(size: 16, weight: .semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                NavigationLink {
                    BookSourceManagerView()
                } label: {
                    Text("管理书源 ›")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                }
                .buttonStyle(.plain)
            }

            Text("当前共 \(totalActiveSourcesCount) 个可用源（\(parsedSources.count) 个阅读 3.0 书源\(apiConfig.isEnabled ? " + 自有 API" : "")）。在下方搜索框输入书名或作者即可并发检索并自动按书名聚合，点进详情可自由切换候选书源。")
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)
                .lineSpacing(3.5)

            if apiConfig.isEnabled && apiConfig.useMockMode {
                Button {
                    searchText = ""
                    scope = .customAPI
                    triggerSearch(keyword: "")
                } label: {
                    Label("查看内置示例书库", systemImage: "sparkles")
                }
                .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                .padding(.top, 2)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studyCard(palette)
    }

    // MARK: - Streaming Search Execution & History

    private func triggerSearch(keyword: String) {
        activeSearchTask?.cancel()
        localService.cancel()
        localHits = []
        if scope == .localLibrary {
            recordQuery(keyword.trimmingCharacters(in: .whitespacesAndNewlines))
            _ = localService.search(
                keyword: keyword,
                in: modelContext,
                onBatch: { batch in
                    localHits.append(contentsOf: batch)
                },
                onFinish: {}
            )
            return
        }
        activeSearchTask = Task {
            await performSearch(keyword: keyword)
        }
    }

    private func performSearch(keyword: String) async {
        let trimmedKey = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedKey.isEmpty {
            recordQuery(trimmedKey)
        }

        let shouldSearchAPI: Bool = {
            guard apiConfig.isEnabled else { return false }
            switch scope {
            case .all, .customAPI: return true
            case .legadoSource, .localLibrary: return false
            }
        }()

        let targetLegadoSources: [LegadoBookSource] = {
            switch scope {
            case .all: return parsedSources
            case .customAPI: return []
            case .legadoSource(let url): return parsedSources.filter { $0.bookSourceUrl == url }
            case .localLibrary: return []
            }
        }()

        let taskTotal = (shouldSearchAPI ? 1 : 0) + (trimmedKey.isEmpty ? 0 : targetLegadoSources.count)

        isSearching = true
        rawResults = []
        aggregatedResults = []
        statusMessage = nil
        completedSourceCount = 0
        totalSourceCount = taskTotal
        defer { isSearching = false }

        if taskTotal == 0 {
            statusMessage = trimmedKey.isEmpty ? "请在下方搜索框输入书名或作者关键词" : "暂无已启用的书源，请先到「设置 → 书源 3.0 管理」导入或启用书源。"
            return
        }

        var collected: [SearchBookResult] = []
        var errors: [String] = []
        let apiSnapshot = apiConfig.snapshot

        await withTaskGroup(of: (String, Result<[SearchBookResult], Error>).self) { group in
            if shouldSearchAPI {
                group.addTask {
                    do {
                        let items = try await CustomAPIProvider(config: apiSnapshot).search(keyword: trimmedKey)
                        return ("自有 API", .success(items))
                    } catch {
                        return ("自有 API", .failure(error))
                    }
                }
            }

            if !trimmedKey.isEmpty {
                for source in targetLegadoSources {
                    group.addTask {
                        do {
                            let items = try await LegadoProvider(source: source).search(keyword: trimmedKey)
                            return (source.bookSourceName, .success(items))
                        } catch {
                            return (source.bookSourceName, .failure(error))
                        }
                    }
                }
            }

            for await (name, outcome) in group {
                if Task.isCancelled { break }
                completedSourceCount += 1
                switch outcome {
                case .success(let items):
                    if !items.isEmpty {
                        collected.append(contentsOf: items)
                        rawResults = collected
                        aggregatedResults = AggregatedSearchBook.aggregate(collected, keyword: trimmedKey)
                    }
                case .failure(let err):
                    errors.append("\(name)：\(err.localizedDescription)")
                }
            }
        }

        guard !Task.isCancelled else { return }
        if aggregatedResults.isEmpty {
            statusMessage = errors.isEmpty ? "没有找到匹配「\(trimmedKey)」的书籍" : errors.prefix(3).joined(separator: "\n")
        }
    }

    private func loadRecentQueries() {
        recentQueries = UserDefaults.standard.stringArray(forKey: HistoryKey.recentQueries) ?? []
    }

    private func recordQuery(_ query: String) {
        var updated = recentQueries.filter { $0 != query }
        updated.insert(query, at: 0)
        if updated.count > 12 {
            updated = Array(updated.prefix(12))
        }
        recentQueries = updated
        UserDefaults.standard.set(updated, forKey: HistoryKey.recentQueries)
    }
}

private struct AggregatedSearchRow: View {
    let group: AggregatedSearchBook
    let palette: AppSkinPalette

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            DiscoverHardcoverThumb(
                title: group.title,
                author: group.author,
                coverURL: group.coverURL,
                badge: group.sourceCount > 1 ? "\(group.sourceCount)源" : nil,
                palette: palette,
                compact: true
            )
            .frame(width: 60, height: 84)

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(group.title)
                        .font(.bookSerif(size: 16.5, weight: .bold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(group.sourceCount > 1 ? "已聚合 \(group.sourceCount) 源" : group.primary.sourceName)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(palette.accent)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(palette.accent.opacity(0.12), in: Capsule())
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
