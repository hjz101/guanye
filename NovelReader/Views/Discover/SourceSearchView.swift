import SwiftData
import SwiftUI

/// Pure helper for routing and filtering search sources & results by media category.
enum SourceSearchMediaFilter {
    static let orderedCategories: [BookMediaCategory] = [.novel, .manga, .video, .audio]

    /// Returns every media category a book source supports.
    /// Dedicated single-media sources (`bookSourceType` 1/2/3/4) return their exact category;
    /// multi-mode aggregate sources (`bookSourceType == 0`, e.g. UXX聚合 / 云端聚合 / 书山聚合 / 魔丸)
    /// return all supported media modes so they remain selectable and searchable under 漫画/短剧/听书 too.
    static func supportedCategories(
        for source: LegadoBookSource,
        cachedKinds: [LegadoExploreKind] = [],
        store: LegadoRuntimeStore = .shared
    ) -> Set<BookMediaCategory> {
        if source.bookSourceType != 0 {
            return [source.preferredBookSourceType.mediaCategory]
        }

        var categories: Set<BookMediaCategory> = []

        // 1. Cached explore kinds (authoritative when Discover or Search has fetched exploreUrl)
        var discoveredControlCategories: Set<BookMediaCategory> = []
        if !cachedKinds.isEmpty {
            for mode in DiscoverView.AggregatedMediaMode.allCases {
                if DiscoverView.matchingModeControl(in: cachedKinds, for: mode) != nil {
                    discoveredControlCategories.insert(mode.mediaCategory)
                }
            }
            categories.formUnion(discoveredControlCategories)
        }

        // 2. Active runtime mode stored in source variable / login map
        if LegadoProvider.isSourceInVideoMode(sourceURL: source.bookSourceUrl, store: store) {
            categories.insert(.video)
        }
        if LegadoProvider.isSourceInMangaMode(sourceURL: source.bookSourceUrl, store: store) {
            categories.insert(.manga)
        }
        if LegadoProvider.isSourceInAudioMode(sourceURL: source.bookSourceUrl, store: store) {
            categories.insert(.audio)
        }

        // 3. Static multi-mode aggregate detection (handles cold launch before Discover caches exploreKinds)
        let nameGroup = "\(source.bookSourceName) \(source.bookSourceGroup ?? "")".lowercased()
        let rulesText = [
            source.exploreUrl ?? "",
            source.loginUi ?? "",
            source.searchUrl ?? "",
            source.jsLib ?? ""
        ].joined(separator: "\n").lowercased()

        let aggregateRuleMarkers = [
            "find_tab", "discover_mode", "currentmode", "uxt=", "/type/1/", "/type/2/", "/type/3/",
            "\"type\":\"select\"", "\"type\": \"select\"", "refreshexplore", "setvariable"
        ]
        let looksLikeAggregate = !discoveredControlCategories.isEmpty
            || aggregateRuleMarkers.contains(where: { rulesText.contains($0) })

        if looksLikeAggregate && discoveredControlCategories.isEmpty {
            if rulesText.contains("小说") || rulesText.contains("novel") {
                categories.insert(.novel)
            }
            if rulesText.contains("\"漫画\"") || rulesText.contains("'漫画'") || rulesText.contains("tab=漫画")
                || rulesText.contains("uxt=2") || rulesText.contains("/type/2/")
                || rulesText.contains("\"manga\"") || rulesText.contains("\"comic\"") {
                categories.insert(.manga)
            }
            if rulesText.contains("\"短剧\"") || rulesText.contains("'短剧'") || rulesText.contains("tab=短剧")
                || rulesText.contains("\"视频\"") || rulesText.contains("'视频'")
                || rulesText.contains("uxt=1") || rulesText.contains("/type/1/")
                || rulesText.contains("\"video\"") || rulesText.contains("\"drama\"") {
                categories.insert(.video)
            }
            if rulesText.contains("\"听书\"") || rulesText.contains("'听书'") || rulesText.contains("tab=听书")
                || rulesText.contains("\"有声\"") || rulesText.contains("'有声'")
                || rulesText.contains("uxt=3") || rulesText.contains("/type/3/")
                || rulesText.contains("\"audio\"") {
                categories.insert(.audio)
            }
        }

        if !categories.isEmpty {
            return categories
        }

        // 4. Single-category type-0 fallback by name/group hint
        if nameGroup.contains("短剧") || nameGroup.contains("影视") || nameGroup.contains("视频") || nameGroup.contains("drama") {
            return [.video]
        }
        if nameGroup.contains("漫画") || nameGroup.contains("comic") || nameGroup.contains("manga") {
            return [.manga]
        }
        if nameGroup.contains("听书") || nameGroup.contains("有声") || nameGroup.contains("audio") {
            return [.audio]
        }
        return [.novel]
    }

    static func isMultiMediaAggregate(
        _ source: LegadoBookSource,
        cachedKinds: [LegadoExploreKind] = [],
        store: LegadoRuntimeStore = .shared
    ) -> Bool {
        supportedCategories(for: source, cachedKinds: cachedKinds, store: store).count > 1
    }

    static func category(
        for source: LegadoBookSource,
        cachedKinds: [LegadoExploreKind] = [],
        store: LegadoRuntimeStore = .shared
    ) -> BookMediaCategory {
        if source.bookSourceType != 0 {
            return source.preferredBookSourceType.mediaCategory
        }
        if LegadoProvider.isSourceInVideoMode(sourceURL: source.bookSourceUrl, store: store) { return .video }
        if LegadoProvider.isSourceInMangaMode(sourceURL: source.bookSourceUrl, store: store) { return .manga }
        if LegadoProvider.isSourceInAudioMode(sourceURL: source.bookSourceUrl, store: store) { return .audio }
        let cats = supportedCategories(for: source, cachedKinds: cachedKinds, store: store)
        if cats.count == 1, let only = cats.first { return only }
        return .novel
    }

    static func matches(
        _ source: LegadoBookSource,
        category target: BookMediaCategory?,
        cachedKinds: [LegadoExploreKind] = [],
        store: LegadoRuntimeStore = .shared
    ) -> Bool {
        guard let target else { return true }
        return supportedCategories(for: source, cachedKinds: cachedKinds, store: store).contains(target)
    }

    static func matches(_ result: SearchBookResult, category target: BookMediaCategory?) -> Bool {
        guard let target else { return true }
        if target != .novel,
           LegadoRuleEngine.looksLikeNovelChannelItem(
               latestChapter: result.latestChapter,
               intro: result.intro,
               kind: result.kind,
               bookURL: result.bookURL
           ) {
            return false
        }
        return result.sourceType.mediaCategory == target
    }

    /// True when a type-0 aggregate source's search pipeline reads runtime mode variables
    /// (as opposed to novel-only search endpoints that ignore Discover's `find_tab`).
    static func searchUsesRuntimeMode(_ source: LegadoBookSource) -> Bool {
        let searchBlob = "\(source.searchUrl ?? "")\n\(source.ruleSearch?.bookList ?? "")\n\(source.jsLib ?? "")".lowercased()
        let markers = ["getvariable", "find_tab", "discover_mode", "currentmode", "logininfo", "infomap"]
        return markers.contains(where: { searchBlob.contains($0) })
    }
}

/// Dedicated book-source & local-library search canvas with an always-visible search field
/// and media-type sub-bar (小说 / 漫画 / 短剧 / 听书).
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
    @Query private var allLibraryBooks: [Book]

    var externalSearchKeyword: String = ""
    let submitToken: UUID
    var focusToken: UUID = UUID()
    var onSubmitSearch: (() -> Void)? = nil
    /// Opens a local book at a chapter/paragraph when the user taps a local hit.
    var onOpenLocalBook: ((Book, LocalLibraryReadingTarget) -> Void)? = nil

    @State private var searchText: String = ""
    @State private var scope: SearchScope = .all
    @State private var selectedMediaCategory: BookMediaCategory? = nil
    @State private var rawResults: [SearchBookResult] = []
    @State private var aggregatedResults: [AggregatedSearchBook] = []
    @State private var isSearching = false
    @State private var searchGeneration = UUID()
    @State private var completedSourceCount = 0
    @State private var totalSourceCount = 0
    @State private var statusMessage: String?
    @State private var recentQueries: [String] = []
    @State private var activeSearchTask: Task<Void, Never>?
    @State private var localService = LocalLibrarySearchService()
    @State private var localHits: [LocalLibraryHit] = []
    @State private var exploreCache = DiscoverExploreCache.shared
    @State private var cachedSourceFilter: (signature: String, sources: [LegadoBookSource])?
    @State private var comparingGroup: AggregatedSearchBook?
    @State private var selectedBookDetail: BookDetailNavigationTarget?
    @FocusState private var isSearchFieldFocused: Bool

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var sourceFilterSignature: String {
        let newest = enabledBookSources.max(by: { $0.updatedAt < $1.updatedAt })?.updatedAt.timeIntervalSince1970 ?? 0
        return "\(enabledBookSources.count)|\(newest)|\(selectedMediaCategory?.rawValue ?? "all")|\(exploreCache.revision)"
    }

    private var parsedSources: [LegadoBookSource] {
        enabledBookSources.compactMap(\.parsedSource)
    }

    private var filteredParsedSources: [LegadoBookSource] {
        let sig = sourceFilterSignature
        if let cached = cachedSourceFilter, cached.signature == sig {
            return cached.sources
        }
        return enabledBookSources.compactMap(\.parsedSource).filter {
            SourceSearchMediaFilter.matches(
                $0,
                category: selectedMediaCategory,
                cachedKinds: exploreCache.kindsBySource[$0.bookSourceUrl] ?? []
            )
        }
    }

    private var hasConfiguredCustomAPI: Bool {
        apiConfig.isEnabled && !apiConfig.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var customAPIMatchesCategory: Bool {
        hasConfiguredCustomAPI && (selectedMediaCategory == nil || selectedMediaCategory == .novel)
    }

    private var totalActiveSourcesCount: Int {
        filteredParsedSources.count + (customAPIMatchesCategory ? 1 : 0)
    }

    private var filteredLocalHits: [LocalLibraryHit] {
        guard let cat = selectedMediaCategory else { return localHits }
        let matchedBookIDs = Set(allLibraryBooks.filter { $0.resolvedMediaCategory == cat }.map(\.id))
        return localHits.filter { matchedBookIDs.contains($0.bookID) }
    }

    private func resolvePreloadedLegadoSource(for book: SearchBookResult) -> LegadoBookSource? {
        guard book.sourceType.isLegadoBacked else { return nil }
        let key = book.sourceIdentifier
        guard !key.isEmpty else { return nil }
        if let matched = cachedSourceFilter?.sources.first(where: { $0.bookSourceUrl == key }) {
            return matched
        }
        return enabledBookSources.first(where: { $0.sourceURL == key })?.parsedSource
    }

    private func suspendActiveSearchForDetailPush() {
        guard isSearching || activeSearchTask != nil else { return }
        searchGeneration = UUID()
        activeSearchTask?.cancel()
        activeSearchTask = nil
        localService.cancel()
        isSearching = false
    }

    var body: some View {
        NavigationStack {
            AnyView(
                ZStack {
                StudyCanvasBackgroundView(palette: palette).ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .center) {
                            Text("搜索")
                                .font(.appTitle(size: 30, weight: .bold, palette: palette))
                                .foregroundStyle(palette.inkPrimary)
                            Spacer()
                            TasteProfileToolbarButton()
                                .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                        }
                        .padding(.horizontal, 2)
                        .padding(.top, 4)

                        searchInputBar
                        mediaCategoryStrip
                        sourceScopeStrip

                        let cooledCount = SourceCircuitBreakerStore.shared.cooledDownCount()
                        if scope == .all && cooledCount > 0 {
                            HStack(spacing: 8) {
                                Image(systemName: "bolt.slash.circle")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.inkMuted)
                                Text("已自动熔断跳过 \(cooledCount) 个连续超时书源（10 分钟后恢复）")
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkSecondary)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Button("恢复全部") {
                                    SourceCircuitBreakerStore.shared.resetAll()
                                }
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(palette.accent)
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .studyCard(palette, cornerRadius: 12)
                        }

                        if isSearching {
                            HStack(spacing: 10) {
                                AppLoadingIndicator(compact: true)
                                Text(
                                    totalSourceCount > 1
                                        ? "正在检索\(currentScopeLabel)（\(completedSourceCount)/\(totalSourceCount) 源已完成）..."
                                        : "正在从\(currentScopeLabel)检索..."
                                )
                                .font(.caption)
                                .foregroundStyle(palette.inkSecondary)
                                .monospacedDigit()
                                Spacer()
                                Button {
                                    activeSearchTask?.cancel()
                                    searchGeneration = UUID()
                                    isSearching = false
                                } label: {
                                    Text("停止")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(palette.accent)
                                        .frame(minWidth: 44, minHeight: 36)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("停止检索")
                            }
                            .padding(.leading, 14)
                            .padding(.trailing, 8)
                            .padding(.vertical, 6)
                            .studyCard(palette, cornerRadius: 14)
                        }

                        if scope == .localLibrary {
                            localResultsSection
                        } else if !aggregatedResults.isEmpty {
                            LazyVStack(alignment: .leading, spacing: 12) {
                                HStack {
                                    Text("聚合结果（\(aggregatedResults.count) 本 · \(rawResults.count) 条源记录）")
                                        .font(.bookSerif(size: 16, weight: .semibold))
                                        .foregroundStyle(palette.inkSecondary)
                                        .monospacedDigit()
                                    Spacer()
                                    Button("清空结果") {
                                        activeSearchTask?.cancel()
                                        searchGeneration = UUID()
                                        completedSourceCount = 0
                                        rawResults = []
                                        aggregatedResults = []
                                        statusMessage = nil
                                        isSearching = false
                                    }
                                    .font(.caption)
                                    .foregroundStyle(palette.accent)
                                }
                                .padding(.horizontal, 2)

                                TasteFilteredSearchResultsView(
                                    groups: aggregatedResults,
                                    palette: palette,
                                    onSelectGroup: { group in
                                        guard selectedBookDetail == nil else { return }
                                        suspendActiveSearchForDetailPush()
                                        selectedBookDetail = BookDetailNavigationTarget(
                                            result: group.primary,
                                            alternateSources: group.sources,
                                            preloadedSource: resolvePreloadedLegadoSource(for: group.primary)
                                        )
                                    },
                                    onOpenCompare: { comparingGroup = $0 }
                                )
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
                            .transition(.opacity.combined(with: .scale(scale: 0.98)))
                        } else if !isSearching {
                            if !recentQueries.isEmpty {
                                recentSearchesCard
                                    .transition(.opacity)
                            }
                            activeSourcesOverviewCard
                                .transition(.opacity)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    .padding(.bottom, 48)
                    .adaptiveCenteredContent(maxWidth: 920)
                    .animation(AppMotion.snappy, value: selectedMediaCategory)
                    .animation(AppMotion.snappy, value: scope)
                    .animation(AppMotion.gentle, value: isSearching)
                    .animation(AppMotion.gentle, value: aggregatedResults.isEmpty)
                    .animation(AppMotion.snappy, value: statusMessage)
                }
                .trackDockScrollCollapse()
                .scrollDismissesKeyboard(.interactively)
                .tabForegroundEntrance(for: .search)
            }
            )
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $selectedBookDetail) { target in
                BookDetailView(
                    result: target.result,
                    alternateSources: target.alternateSources,
                    preloadedSource: target.preloadedSource
                )
            }
            .onAppear {
                loadRecentQueries()
                if searchText.isEmpty {
                    isSearchFieldFocused = true
                }
            }
            .task(id: sourceFilterSignature) {
                let sig = sourceFilterSignature
                if cachedSourceFilter?.signature != sig {
                    let matched = enabledBookSources.compactMap(\.parsedSource).filter {
                        SourceSearchMediaFilter.matches(
                            $0,
                            category: selectedMediaCategory,
                            cachedKinds: exploreCache.kindsBySource[$0.bookSourceUrl] ?? []
                        )
                    }
                    cachedSourceFilter = (sig, matched)
                }
            }
            .onDisappear {
                activeSearchTask?.cancel()
                localService.cancel()
            }
            .onAppear {
                if !externalSearchKeyword.isEmpty && searchText.isEmpty {
                    searchText = externalSearchKeyword
                }
            }
            .onChange(of: submitToken) { _, _ in
                if !externalSearchKeyword.isEmpty {
                    searchText = externalSearchKeyword
                }
                triggerSearch(keyword: searchText)
            }
            .onChange(of: focusToken) { _, _ in
                isSearchFieldFocused = true
            }
            .sheet(item: $comparingGroup) { group in
                AggregatedSourceCompareSheet(group: group) { preferred in
                    promotePreferredSource(preferred, in: group)
                }
            }
        }
    }

    // MARK: - Search Input & Media Filter Sub-bar

    private var searchInputBar: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(palette.accent)

            TextField("搜书名、作者或本地藏书", text: $searchText)
                .textFieldStyle(.plain)
                .font(.subheadline)
                .foregroundStyle(palette.inkPrimary)
                .focused($isSearchFieldFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .onSubmit {
                    isSearchFieldFocused = false
                    triggerSearch(keyword: searchText, forceRefresh: !aggregatedResults.isEmpty)
                }
                .accessibilityIdentifier("source-search-input")

            if !searchText.isEmpty {
                Button {
                    activeSearchTask?.cancel()
                    localService.cancel()
                    searchGeneration = UUID()
                    isSearching = false
                    searchText = ""
                    rawResults = []
                    aggregatedResults = []
                    statusMessage = nil
                    localHits = []
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(palette.inkMuted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空搜索关键词")
            }

            Button {
                isSearchFieldFocused = false
                triggerSearch(keyword: searchText, forceRefresh: !aggregatedResults.isEmpty)
            } label: {
                Text("搜索")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.primaryButtonFg)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 7)
                    .background(palette.primaryButtonBg, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .liquidGlassSurface(palette, in: Capsule(), interactive: true)
    }

    private var mediaCategoryStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                mediaChip(title: "全部", systemImage: "square.grid.2x2", selected: selectedMediaCategory == nil) {
                    selectMediaCategory(nil)
                }
                ForEach(SourceSearchMediaFilter.orderedCategories) { cat in
                    mediaChip(title: cat.label, systemImage: cat.systemImage, selected: selectedMediaCategory == cat) {
                        selectMediaCategory(cat)
                    }
                }
            }
        }
    }

    private func mediaChip(title: String, systemImage: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.caption2.weight(.semibold))
                Text(title)
                    .font(.caption.weight(selected ? .semibold : .medium))
            }
            .foregroundStyle(selected ? palette.accent : palette.inkSecondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .liquidGlassSurface(
                palette,
                in: Capsule(),
                interactive: true,
                tintOverride: selected ? palette.accent.opacity(0.16) : nil
            )
            .overlay(
                Capsule().strokeBorder(selected ? palette.accent.opacity(0.65) : .clear, lineWidth: 0.9)
            )
        }
        .buttonStyle(.plain)
    }

    private func selectMediaCategory(_ category: BookMediaCategory?) {
        guard selectedMediaCategory != category else { return }
        selectedMediaCategory = category
        if case .legadoSource(let url) = scope,
           let src = parsedSources.first(where: { $0.bookSourceUrl == url }),
           !SourceSearchMediaFilter.matches(
                src,
                category: category,
                cachedKinds: exploreCache.kindsBySource[src.bookSourceUrl] ?? []
           ) {
            scope = .all
        } else if scope == .customAPI, category != nil && category != .novel {
            scope = .all
        }
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            triggerSearch(keyword: trimmed)
        }
    }

    // MARK: - Local Library Results

    private var localResultsSection: some View {
        let displayedHits = filteredLocalHits
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(displayedHits.isEmpty ? "本地藏书" : "本地命中（\(displayedHits.count)）")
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

            if displayedHits.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "books.vertical")
                        .font(.title2)
                        .foregroundStyle(palette.inkMuted)
                    Text(localHits.isEmpty ? "在上方输入关键词，检索已缓存正文、书签与笔记" : "当前媒体分类下暂无本地命中结果")
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(24)
                .studyCard(palette)
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(displayedHits) { hit in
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
            onOpenLocalBook?(book, hit.readingTarget)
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
            if let cat = selectedMediaCategory {
                return "「\(cat.label)」书源"
            }
            return "全部已启用书源"
        case .customAPI:
            return "自有 API"
        case .legadoSource(let url):
            return parsedSources.first(where: { $0.bookSourceUrl == url })?.bookSourceName ?? "指定书源"
        case .localLibrary:
            return "本地藏书"
        }
    }

    private var sourceScopeStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 8) {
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

                if customAPIMatchesCategory {
                    scopeChip(
                        title: "自有 API",
                        selected: scope == .customAPI
                    ) {
                        scope = .customAPI
                        if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            triggerSearch(keyword: searchText)
                        }
                    }
                }

                ForEach(filteredParsedSources, id: \.bookSourceUrl) { src in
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
                .background {
                    if selected {
                        Capsule().fill(palette.primaryButtonBg)
                    }
                }
                .liquidGlassSurface(
                    palette,
                    in: Capsule(),
                    interactive: true,
                    tintOverride: selected ? palette.primaryButtonBg.opacity(0.24) : nil
                )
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

            Text("当前共 \(totalActiveSourcesCount) 个可用源（\(filteredParsedSources.count) 个阅读 3.0 书源\(customAPIMatchesCategory ? " + 自有 API" : "")）。在上方搜索框输入书名或作者即可并发检索并按分类筛选。")
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)
                .lineSpacing(3.5)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studyCard(palette)
    }

    // MARK: - Streaming Search Execution & History

    private var scopeCacheKey: String {
        switch scope {
        case .all: return "all"
        case .customAPI: return "api"
        case .legadoSource(let url): return "src:\(url)"
        case .localLibrary: return "local"
        }
    }

    private func triggerSearch(keyword: String, forceRefresh: Bool = false) {
        activeSearchTask?.cancel()
        localService.cancel()
        localHits = []
        let gen = UUID()
        searchGeneration = gen
        if scope == .localLibrary {
            isSearching = false
            let trimmedLocal = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedLocal.isEmpty else { return }
            recordQuery(trimmedLocal)
            _ = localService.search(
                keyword: trimmedLocal,
                in: modelContext,
                onBatch: { batch in
                    guard searchGeneration == gen else { return }
                    localHits.append(contentsOf: batch)
                },
                onFinish: {}
            )
            return
        }
        activeSearchTask = Task {
            await performSearch(keyword: keyword, generation: gen, forceRefresh: forceRefresh)
        }
    }

    private func performSearch(keyword: String, generation: UUID, forceRefresh: Bool = false) async {
        let trimmedKey = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedKey.isEmpty {
            recordQuery(trimmedKey)
        }

        let cacheKey = "\(trimmedKey.lowercased())|\(scopeCacheKey)|\(sourceFilterSignature)|\(customAPIMatchesCategory ? 1 : 0)"
        if !forceRefresh, !trimmedKey.isEmpty,
           let cached = SourceSearchResultCache.shared.lookup(key: cacheKey) {
            isSearching = false
            statusMessage = nil
            completedSourceCount = cached.sourceCount
            totalSourceCount = cached.sourceCount
            rawResults = cached.rawResults
            aggregatedResults = cached.aggregatedResults
            return
        }

        let shouldSearchAPI: Bool = {
            guard customAPIMatchesCategory else { return false }
            switch scope {
            case .all, .customAPI: return true
            case .legadoSource, .localLibrary: return false
            }
        }()

        let targetLegadoSources: [LegadoBookSource] = {
            switch scope {
            case .all: return filteredParsedSources
            case .customAPI: return []
            case .legadoSource(let url): return filteredParsedSources.filter { $0.bookSourceUrl == url }
            case .localLibrary: return []
            }
        }()

        let taskTotal = (shouldSearchAPI && !trimmedKey.isEmpty ? 1 : 0) + (trimmedKey.isEmpty ? 0 : targetLegadoSources.count)

        isSearching = true
        rawResults = []
        aggregatedResults = []
        statusMessage = nil
        completedSourceCount = 0
        totalSourceCount = taskTotal
        defer {
            if searchGeneration == generation {
                isSearching = false
            }
        }

        if taskTotal == 0 {
            if trimmedKey.isEmpty {
                statusMessage = "请在上方搜索框输入书名或作者关键词"
            } else if let cat = selectedMediaCategory {
                statusMessage = "暂无支持「\(cat.label)」的已启用书源，请切换分类或前往「设置 → 开源书源 3.0」导入启用。"
            } else {
                statusMessage = "暂无已启用的书源或 API，请先到「设置」导入书源或配置自有后端 API。"
            }
            return
        }

        var collected: [SearchBookResult] = []
        var errors: [String] = []
        let apiSnapshot = apiConfig.snapshot
        let activeCategory = selectedMediaCategory

        enum SearchJob: Sendable {
            case customAPI
            case legado(LegadoBookSource, BookMediaCategory, [LegadoExploreKind], Bool)
        }
        var jobs: [SearchJob] = []
        if shouldSearchAPI && !trimmedKey.isEmpty {
            jobs.append(.customAPI)
        }
        if !trimmedKey.isEmpty {
            let kindsSnapshot = exploreCache.kindsBySource
            let orderedLegadoSources: [LegadoBookSource]
            if scope == .all {
                let partitioned = SourceCircuitBreakerStore.shared.partitionForAggregate(targetLegadoSources)
                orderedLegadoSources = partitioned.active
            } else {
                orderedLegadoSources = targetLegadoSources
            }
            jobs.append(contentsOf: orderedLegadoSources.map { src in
                let kinds = kindsSnapshot[src.bookSourceUrl] ?? []
                let cat = SourceSearchMediaFilter.category(for: src, cachedKinds: kinds)
                let multi = SourceSearchMediaFilter.isMultiMediaAggregate(src, cachedKinds: kinds)
                return .legado(src, cat, kinds, multi)
            })
        }

        let maxConcurrentSources = 8
        let perSourceTimeoutSeconds: Double = 12
        var nextJobIndex = 0
        var lastAggregateCommitUptime: TimeInterval = 0
        var hasUnflushedResults = false
        var metricsBySourceID: [String: AggregatedSourceMetrics] = [:]
        let healthSnapshot = BookSourceHealthStore.shared.records

        await withTaskGroup(of: (String, String, BookMediaCategory?, Bool, Int, Bool, Result<[SearchBookResult], Error>).self) { group in
            func enqueueNextJob() {
                guard nextJobIndex < jobs.count else { return }
                let job = jobs[nextJobIndex]
                nextJobIndex += 1
                group.addTask {
                    let startUptime = ProcessInfo.processInfo.systemUptime
                    switch job {
                    case .customAPI:
                        do {
                            let items = try await Self.runWithSourceTimeout(seconds: perSourceTimeoutSeconds) {
                                try await CustomAPIProvider(config: apiSnapshot).search(keyword: trimmedKey)
                            }
                            let elapsedMs = max(1, Int((ProcessInfo.processInfo.systemUptime - startUptime) * 1000))
                            return ("自有 API", apiSnapshot.baseURL, nil, false, elapsedMs, false, .success(items))
                        } catch {
                            let elapsedMs = max(1, Int((ProcessInfo.processInfo.systemUptime - startUptime) * 1000))
                            return ("自有 API", apiSnapshot.baseURL, nil, false, elapsedMs, false, .failure(error))
                        }
                    case .legado(let source, let sourceCategory, let cachedKinds, let isMultiMedia):
                        let supportsComments = SourceComparisonRanker.inferSupportsComments(
                            sourceName: source.bookSourceName,
                            group: source.bookSourceGroup,
                            comment: source.bookSourceComment
                        )
                        do {
                            let items = try await Self.runWithSourceTimeout(seconds: perSourceTimeoutSeconds) {
                                let provider = LegadoProvider(source: source)
                                if let activeCategory, source.bookSourceType == 0, isMultiMedia,
                                   SourceSearchMediaFilter.searchUsesRuntimeMode(source) {
                                    let targetMode = DiscoverView.AggregatedMediaMode(mediaCategory: activeCategory)
                                    var kinds = cachedKinds
                                    if kinds.isEmpty && source.hasExploreRules {
                                        kinds = (try? await provider.fetchExploreKinds()) ?? []
                                        if !kinds.isEmpty {
                                            let fetchedKinds = kinds
                                            await MainActor.run {
                                                DiscoverExploreCache.shared.storeKinds(fetchedKinds, for: source.bookSourceUrl)
                                            }
                                        }
                                    }
                                    if let matched = DiscoverView.matchingModeControl(in: kinds, for: targetMode) {
                                        let currentCat = SourceSearchMediaFilter.category(for: source, cachedKinds: kinds)
                                        if currentCat != activeCategory {
                                            _ = try? await provider.executeExploreFilterAction(
                                                kind: matched.filter,
                                                selectedOption: matched.option,
                                                allFilters: matched.allFilters,
                                                executionTimeout: 6
                                            )
                                        }
                                    }
                                }
                                var rawItems = try await provider.search(keyword: trimmedKey)
                                // Multi-season short-drama expansion: if user searched e.g. "国师定大明第一季",
                                // also search the base series title ("国师定大明") on video sources so Season 2/3 appear too.
                                let parsedQuery = DramaSeriesSeasonMatcher.parse(trimmedKey)
                                if parsedQuery.hasExplicitSeasonSuffix,
                                   parsedQuery.normalizedBaseKey.count >= 2,
                                   (source.isVideoSource || activeCategory == .video) {
                                    if let baseItems = try? await provider.search(keyword: parsedQuery.baseTitle),
                                       !baseItems.isEmpty {
                                        var seenURLs = Set(rawItems.map(\.bookURL))
                                        for item in baseItems where seenURLs.insert(item.bookURL).inserted {
                                            rawItems.append(item)
                                        }
                                    }
                                }
                                return rawItems
                            }
                            let elapsedMs = max(1, Int((ProcessInfo.processInfo.systemUptime - startUptime) * 1000))
                            return (source.bookSourceName, source.bookSourceUrl, sourceCategory, isMultiMedia, elapsedMs, supportsComments, .success(items))
                        } catch {
                            let elapsedMs = max(1, Int((ProcessInfo.processInfo.systemUptime - startUptime) * 1000))
                            return (source.bookSourceName, source.bookSourceUrl, sourceCategory, isMultiMedia, elapsedMs, supportsComments, .failure(error))
                        }
                    }
                }
            }

            for _ in 0..<min(maxConcurrentSources, jobs.count) {
                enqueueNextJob()
            }

            for await (name, sourceID, sourceCategory, isMultiMedia, elapsedMs, supportsComments, outcome) in group {
                if Task.isCancelled || searchGeneration != generation {
                    group.cancelAll()
                    break
                }
                completedSourceCount += 1
                enqueueNextJob()
                switch outcome {
                case .success(let items):
                    if !sourceID.isEmpty, sourceID != apiSnapshot.baseURL {
                        SourceCircuitBreakerStore.shared.recordSuccess(sourceURL: sourceID)
                    }
                    let historicalScore = healthSnapshot[sourceID]?.healthScore ?? (elapsedMs < 900 ? 92 : elapsedMs < 2500 ? 75 : 52)
                    let metric = AggregatedSourceMetrics(
                        responseLatencyMs: elapsedMs,
                        updatedHint: nil,
                        supportsComments: supportsComments,
                        healthScore: historicalScore
                    )
                    metricsBySourceID[sourceID] = metric
                    for item in items where item.sourceIdentifier != sourceID {
                        metricsBySourceID[item.sourceIdentifier] = metric
                    }
                    let matching = items.filter {
                        SourceSearchMediaFilter.matches($0, category: activeCategory)
                            || (!isMultiMedia && $0.sourceType == .legadoSource && sourceCategory != nil && sourceCategory == activeCategory)
                    }
                    if !matching.isEmpty {
                        collected.append(contentsOf: matching)
                        hasUnflushedResults = true
                        let now = ProcessInfo.processInfo.systemUptime
                        if lastAggregateCommitUptime == 0 || (now - lastAggregateCommitUptime) >= 0.18 {
                            lastAggregateCommitUptime = now
                            hasUnflushedResults = false
                            rawResults = collected
                            aggregatedResults = AggregatedSearchBook.aggregate(
                                collected,
                                keyword: trimmedKey,
                                metricsBySourceID: metricsBySourceID
                            )
                        }
                    }
                case .failure(let err):
                    if !sourceID.isEmpty, sourceID != apiSnapshot.baseURL {
                        SourceCircuitBreakerStore.shared.recordFailure(sourceURL: sourceID, reason: err.localizedDescription)
                    }
                    errors.append("\(name)：\(err.localizedDescription)")
                }
            }
        }

        guard !Task.isCancelled, searchGeneration == generation else { return }
        if hasUnflushedResults {
            rawResults = collected
            aggregatedResults = AggregatedSearchBook.aggregate(
                collected,
                keyword: trimmedKey,
                metricsBySourceID: metricsBySourceID
            )
        }
        if !aggregatedResults.isEmpty {
            SourceSearchResultCache.shared.store(
                key: cacheKey,
                rawResults: rawResults,
                aggregatedResults: aggregatedResults,
                sourceCount: taskTotal
            )
        }
        if aggregatedResults.isEmpty {
            statusMessage = errors.isEmpty ? "没有找到匹配「\(trimmedKey)」的书籍" : errors.prefix(3).joined(separator: "\n")
        }
    }

    private nonisolated static func runWithSourceTimeout<T: Sendable>(
        seconds: Double,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask {
                try await operation()
            }
            group.addTask {
                try await Task.sleep(for: .seconds(seconds))
                throw BookProviderError.networkError("单源检索超时（\(Int(seconds))s）")
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else {
                throw CancellationError()
            }
            return first
        }
    }

    private func promotePreferredSource(_ preferred: SearchBookResult, in group: AggregatedSearchBook) {
        guard let idx = aggregatedResults.firstIndex(where: { $0.id == group.id }) else { return }
        let existing = aggregatedResults[idx]
        let reorderedSources = [preferred] + existing.sources.filter {
            !($0.sourceIdentifier == preferred.sourceIdentifier && $0.bookURL == preferred.bookURL)
        }
        let reorderedEntries = existing.sourceEntries.sorted { lhs, rhs in
            let lMatch = lhs.result.sourceIdentifier == preferred.sourceIdentifier && lhs.result.bookURL == preferred.bookURL
            let rMatch = rhs.result.sourceIdentifier == preferred.sourceIdentifier && rhs.result.bookURL == preferred.bookURL
            if lMatch != rMatch { return lMatch }
            return false
        }
        aggregatedResults[idx] = AggregatedSearchBook(
            id: existing.id,
            primary: preferred,
            sources: reorderedSources,
            sourceEntries: reorderedEntries
        )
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

/// Short-lived in-memory LRU cache (24 entries, 5-minute TTL) for aggregated search queries so
/// toggling media filters or revisiting recent searches renders instantaneously at 0ms.
@MainActor
private final class SourceSearchResultCache {
    static let shared = SourceSearchResultCache()

    struct Entry {
        let rawResults: [SearchBookResult]
        let aggregatedResults: [AggregatedSearchBook]
        let sourceCount: Int
        let storedAtUptime: TimeInterval
    }

    private let maxEntries = 24
    private let ttlSeconds: TimeInterval = 300
    private var storage: [String: Entry] = [:]
    private var accessOrder: [String] = []

    func lookup(key: String) -> Entry? {
        guard let entry = storage[key] else { return nil }
        let now = ProcessInfo.processInfo.systemUptime
        guard (now - entry.storedAtUptime) <= ttlSeconds else {
            storage.removeValue(forKey: key)
            accessOrder.removeAll { $0 == key }
            return nil
        }
        touch(key)
        return entry
    }

    func store(
        key: String,
        rawResults: [SearchBookResult],
        aggregatedResults: [AggregatedSearchBook],
        sourceCount: Int
    ) {
        storage[key] = Entry(
            rawResults: rawResults,
            aggregatedResults: aggregatedResults,
            sourceCount: sourceCount,
            storedAtUptime: ProcessInfo.processInfo.systemUptime
        )
        touch(key)
        while accessOrder.count > maxEntries {
            let evicted = accessOrder.removeFirst()
            storage.removeValue(forKey: evicted)
        }
    }

    private func touch(_ key: String) {
        accessOrder.removeAll { $0 == key }
        accessOrder.append(key)
    }
}
