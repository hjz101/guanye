import SwiftData
import SwiftUI

/// Redesigned "发现书馆":
/// - **✦ 全部聚合 (Plan A)**: Concurrent multi-source storefront with Cross-Source Spotlight + one dedicated
///   horizontal shelf per enabled book source (alternating Hardcover Gallery & 3-row App Store rank columns).
/// - **单个书源 (Plan 5)**: Single-source Multi-Shelf Bookstore (Editorial Spotlight + top 3 ranking shelves +
///   half-screen `☰ 分类` drawer to drill into any category's full paginated rank list).
struct DiscoverView: View {
    enum SelectionMode: Hashable {
        case allAggregated
        case singleSource(String) // bookSourceUrl
        case customAPI
    }

    private struct LoadTaskSignature: Equatable {
        let selection: SelectionMode
        let sources: [BookSourceRuleSignature]
        let hasCustomAPI: Bool
        let cacheRevision: Int
        let isPrivacyLocked: Bool
    }

    enum AggregatedMediaMode: String, CaseIterable, Identifiable {
        case novel = "小说"
        case audio = "听书"
        case manga = "漫画"
        case video = "短剧"

        var id: String { rawValue }

        var mediaCategory: BookMediaCategory {
            switch self {
            case .novel: return .novel
            case .audio: return .audio
            case .manga: return .manga
            case .video: return .video
            }
        }

        init(mediaCategory: BookMediaCategory) {
            switch mediaCategory {
            case .novel: self = .novel
            case .audio: self = .audio
            case .manga: self = .manga
            case .video: self = .video
            }
        }

        static func match(label: String) -> AggregatedMediaMode? {
            let lower = label.lowercased()
            if lower.contains("短剧") || lower.contains("视频") || lower.contains("影视") || lower.contains("video") || lower.contains("drama") {
                return .video
            }
            if lower.contains("漫画") || lower.contains("comic") || lower.contains("manga") {
                return .manga
            }
            if lower.contains("听书") || lower.contains("有声") || lower.contains("audio") {
                return .audio
            }
            if lower.contains("小说") || lower.contains("novel") {
                return .novel
            }
            return nil
        }
    }

    @Environment(\.colorScheme) var colorScheme
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appPrivacyLocked) private var appPrivacyLocked
    @Environment(\.horizontalSizeClass) var horizontalSizeClass
    @Environment(ReaderSettingsStore.self) var settings
    @Environment(CustomAPIConfigStore.self) var apiConfig
    @Environment(ThemeManager.self) private var themeManager
    @Query(filter: #Predicate<BookSourceRecord> { $0.enabled })
    private var enabledBookSources: [BookSourceRecord]

    @State var selection: SelectionMode = .allAggregated
    @State var aggregatedMediaMode: AggregatedMediaMode? = nil
    @State var aggregatedShelves: [DiscoverShelfState] = []
    @State var singleSourceKinds: [LegadoExploreKind] = []
    @State var singleSourceShelves: [DiscoverShelfState] = []
    @State var isLoadingSingleKinds = false
    @State var singleKindsError: String?

    /// When non-nil inside single-source mode, displays the full paginated list for that specific category.
    @State var focusedKind: LegadoExploreKind?
    @State var focusedBooks: [SearchBookResult] = []
    @State var focusedPage = 1
    @State var focusedHasMore = true
    @State var isLoadingFocused = false
    @State var focusedError: String?

    @State var customAPIBooks: [SearchBookResult] = []
    @State var isLoadingCustomAPI = false

    @State var spotlightIndex = 0
    @State var showCategorySheet = false
    @State var showSourceOrderSheet = false
    @State var selectedBookDetail: BookDetailNavigationTarget?
    @State var isApplyingFilter = false
    @State var filterStatusNotice: String?
    @State var loadGeneration = UUID()
    @State var filterOperationID = UUID()
    @State var activeReloadToken = UUID()
    @State var activeFilterTask: Task<Void, Never>?
    @State var activeReloadTask: Task<Void, Never>?
    @State var focusedLoadTask: Task<Void, Never>?
    @State var focusedLoadGeneration = UUID()
    @State var lazyShelfTasks: [String: Task<Void, Never>] = [:]
    @State var exploreCache = DiscoverExploreCache.shared
    @State private var cachedExploreSources: [LegadoBookSource] = []
    @State private var cachedSearchOnlySourcesCount: Int = 0
    @State private var hasHydratedExploreSources = false

    var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme, forTabKey: "discover")
    }

    var exploreSources: [LegadoBookSource] {
        if hasHydratedExploreSources {
            return cachedExploreSources
        }
        return settings.sortSourcesForDiscover(
            enabledBookSources
                .compactMap(\.parsedSource)
                .filter(\.hasExploreRules)
        )
    }

    private var searchOnlySourcesCount: Int {
        if hasHydratedExploreSources {
            return cachedSearchOnlySourcesCount
        }
        return enabledBookSources
            .compactMap(\.parsedSource)
            .filter { !$0.hasExploreRules }
            .count
    }

    private func rebuildExploreSourcesCache() {
        let parsed = enabledBookSources.compactMap(\.parsedSource)
        cachedExploreSources = settings.sortSourcesForDiscover(parsed.filter(\.hasExploreRules))
        cachedSearchOnlySourcesCount = parsed.filter { !$0.hasExploreRules }.count
        hasHydratedExploreSources = true
    }

    /// Only include Custom API when the user explicitly configured a real non-mock backend URL
    /// (never show the built-in mock/sample book source in Discover).
    var hasRealCustomAPI: Bool {
        apiConfig.isEnabled
            && !apiConfig.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var totalActiveDiscoverSources: Int {
        exploreSources.count + (hasRealCustomAPI ? 1 : 0)
    }

    var activeSingleSource: LegadoBookSource? {
        guard case .singleSource(let url) = selection else { return nil }
        return exploreSources.first(where: { $0.bookSourceUrl == url })
    }

    nonisolated static func primaryMediaModeSelectFilter(in filters: [LegadoExploreKind]) -> LegadoExploreKind? {
        filters.first { f in
            (f.title.contains("模式") || f.options.contains(where: { $0.contains("听书") || $0.contains("小说") }))
                && f.options.count >= 2 && f.options.count <= 6
        }
    }

    /// Primary source providing quick select filters or mode-switch buttons (`模式`、`线路`、`频道`、`平台` etc.).
    private var activeFilterContext: (source: LegadoBookSource, filters: [LegadoExploreKind], modeButtons: [LegadoExploreKind])? {
        func extract(from kinds: [LegadoExploreKind]) -> ([LegadoExploreKind], [LegadoExploreKind]) {
            let selects = kinds.filter(\.isSelectFilter)
            let modeButtons = kinds.filter { Self.isModeSwitchButton($0) }
            return (selects, modeButtons)
        }
        if let single = activeSingleSource {
            let (selects, modeButtons) = extract(from: singleSourceKinds)
            return (selects.isEmpty && modeButtons.isEmpty) ? nil : (single, selects, modeButtons)
        }
        if selection == .allAggregated {
            for src in exploreSources {
                let (selects, modeButtons) = extract(from: exploreCache.kindsBySource[src.bookSourceUrl] ?? [])
                if Self.primaryMediaModeSelectFilter(in: selects) != nil || !modeButtons.isEmpty {
                    return (src, selects, modeButtons)
                }
            }
        }
        return nil
    }

    private var loadTaskSignature: LoadTaskSignature {
        LoadTaskSignature(
            selection: selection,
            sources: enabledBookSources.map(\.discoverySignature).sorted {
                if $0.sourceURL != $1.sourceURL { return $0.sourceURL < $1.sourceURL }
                return $0.rawJSONDigest < $1.rawJSONDigest
            },
            hasCustomAPI: hasRealCustomAPI,
            cacheRevision: exploreCache.revision,
            isPrivacyLocked: appPrivacyLocked
        )
    }

    func resolvePreloadedLegadoSource(for book: SearchBookResult) -> LegadoBookSource? {
        guard book.sourceType.isLegadoBacked else { return nil }
        let key = book.sourceIdentifier
        guard !key.isEmpty else { return nil }
        if let matched = exploreSources.first(where: { $0.bookSourceUrl == key }) {
            return matched
        }
        return enabledBookSources.first(where: { $0.sourceURL == key })?.parsedSource
    }

    /// Immediately cancels all in-flight Discover fetches/filters so all 4 `LegadoExecutor` workers
    /// are freed for `BookDetailView` and no `@MainActor` shelf mutations fire mid-push.
    func suspendBackgroundDiscoverTasks() {
        let hadActiveWork = activeFilterTask != nil
            || activeReloadTask != nil
            || focusedLoadTask != nil
            || !lazyShelfTasks.isEmpty
            || isApplyingFilter
            || isLoadingFocused
        if hadActiveWork {
            loadGeneration = UUID()
            focusedLoadGeneration = UUID()
            filterOperationID = UUID()
        }
        activeFilterTask?.cancel()
        activeFilterTask = nil
        activeReloadToken = UUID()
        activeReloadTask?.cancel()
        activeReloadTask = nil
        focusedLoadTask?.cancel()
        focusedLoadTask = nil
        isLoadingFocused = false
        isLoadingSingleKinds = false
        isLoadingCustomAPI = false
        cancelAllLazySingleStoreShelfLoads()
        isApplyingFilter = false
        for idx in aggregatedShelves.indices where !aggregatedShelves[idx].hasLoaded && aggregatedShelves[idx].isLoading {
            aggregatedShelves[idx].isLoading = false
        }
        for idx in singleSourceShelves.indices where !singleSourceShelves[idx].hasLoaded && singleSourceShelves[idx].isLoading {
            singleSourceShelves[idx].isLoading = false
        }
    }

    var hasUnfinishedStorefrontWork: Bool {
        switch selection {
        case .allAggregated:
            if totalActiveDiscoverSources == 0 { return false }
            return aggregatedShelves.isEmpty
                || aggregatedShelves.contains(where: { !$0.hasLoaded && $0.errorMessage == nil })
        case .singleSource:
            guard activeSingleSource != nil else { return false }
            if focusedKind != nil {
                return focusedBooks.isEmpty && focusedError == nil
            }
            return (singleSourceKinds.isEmpty && singleKindsError == nil)
                || singleSourceShelves.prefix(3).contains(where: { !$0.hasLoaded && $0.errorMessage == nil })
        case .customAPI:
            return hasRealCustomAPI && customAPIBooks.isEmpty
        }
    }

    func openBookDetail(_ book: SearchBookResult, alternateSources: [SearchBookResult] = []) {
        guard selectedBookDetail == nil else { return }
        suspendBackgroundDiscoverTasks()
        selectedBookDetail = BookDetailNavigationTarget(
            result: book,
            alternateSources: alternateSources,
            preloadedSource: resolvePreloadedLegadoSource(for: book)
        )
    }

    var body: some View {
        NavigationStack {
            discoverMainStage
                .navigationDestination(item: $selectedBookDetail) { target in
                    BookDetailView(
                        result: target.result,
                        alternateSources: target.alternateSources,
                        preloadedSource: target.preloadedSource
                    )
                }
                .sheet(isPresented: $showCategorySheet) {
                    if let source = activeSingleSource {
                        AnyView(categoryPickerSheet(for: source))
                            .presentationDetents([.medium, .large])
                            .presentationDragIndicator(.visible)
                            .presentationCornerRadius(28)
                    }
                }
                .sheet(isPresented: $showSourceOrderSheet) {
                    AnyView(discoverSourceOrderSheet)
                        .presentationDetents([.medium, .large])
                        .presentationDragIndicator(.visible)
                        .presentationCornerRadius(28)
                }
        }
    }

    private var discoverMainStage: some View {
        // iOS 1 MB stack guard: single AnyView barrier keeps DiscoverView.Body < 8 KB while exposing
        // toolbar and navigationDestination directly to NavigationStack.
        AnyView(discoverScrollCanvas)
            .toolbar(.hidden, for: .navigationBar)
            .onDisappear {
                suspendBackgroundDiscoverTasks()
            }
            .onChange(of: selectedBookDetail) { _, next in
                if next == nil,
                   !appPrivacyLocked,
                   activeReloadTask == nil,
                   activeFilterTask == nil,
                   hasUnfinishedStorefrontWork {
                    launchBackgroundReload(forceRefresh: false)
                }
            }
            .onAppear {
                TasteProfileStore.shared.rebuildIfNeeded(modelContext: modelContext)
            }
            .onChange(of: settings.discoverSourceOrder) { _, _ in
                rebuildExploreSourcesCache()
                applyDiscoverSourceOrderingToLoadedShelves()
            }
            .task(id: loadTaskSignature) {
                rebuildExploreSourcesCache()
                guard !appPrivacyLocked else { return }
                let changedSources = exploreCache.synchronizeSources(loadTaskSignature.sources)
                if case .singleSource(let url) = selection, changedSources.contains(url) {
                    focusedKind = nil
                    singleSourceKinds = []
                }
                if case .singleSource(let url) = selection,
                   !exploreSources.contains(where: { $0.bookSourceUrl == url }) {
                    selection = .allAggregated
                    focusedKind = nil
                }
                if case .customAPI = selection, !hasRealCustomAPI {
                    selection = .allAggregated
                    focusedKind = nil
                }
                await runManagedReload(forceRefresh: false)
            }
    }

    private var discoverScrollCanvas: some View {
        ZStack {
            StudyCanvasBackgroundView(palette: palette).ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    headerSection

                    if totalActiveDiscoverSources == 0 {
                        emptySourcesCard
                            .padding(.horizontal, 18)
                    } else {
                        if !palette.usesLiquidGlassChrome {
                            sourceSelectorStrip
                        }

                        if let ctx = activeFilterContext {
                            quickExploreFilterPanel(
                                source: ctx.source,
                                filters: ctx.filters,
                                modeButtons: ctx.modeButtons
                            )
                            .padding(.horizontal, 18)
                        }

                        if case .customAPI = selection {
                            customAPIStorefrontBody
                        } else if case .singleSource = selection, let source = activeSingleSource {
                            singleSourceStorefrontBody(for: source)
                        } else {
                            aggregatedStorefrontBody
                        }
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 104)
                .adaptiveCenteredContent(maxWidth: 960)
            }
            .trackDockScrollCollapse()
            .tabForegroundEntrance(for: .discover)
            .refreshable {
                guard !appPrivacyLocked else { return }
                await runManagedReload(forceRefresh: true)
            }
        }
    }

    // MARK: - Slim Unified Header with Source Dropdown & Liquid Glass Controls

    private var activeSourceBadgeTitle: String {
        switch selection {
        case .allAggregated: return "全部源"
        case .singleSource:
            if let src = activeSingleSource {
                return Self.shortSourceTitle(src.bookSourceName)
            }
            return "单源"
        case .customAPI: return "自有书库"
        }
    }

    private var headerSection: some View {
        HStack(alignment: .center, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(focusedKind?.title ?? "发现")
                    .font(.appTitle(size: 32, weight: .bold, palette: palette))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(1)

                if totalActiveDiscoverSources > 0 {
                    Menu {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                selection = .allAggregated
                                focusedKind = nil
                                spotlightIndex = 0
                            }
                        } label: {
                            if selection == .allAggregated {
                                Label("全部聚合", systemImage: "checkmark")
                            } else {
                                Text("全部聚合")
                            }
                        }

                        if exploreSources.count > 1 {
                            Button {
                                showSourceOrderSheet = true
                            } label: {
                                Label("聚合书源排序…", systemImage: "arrow.up.arrow.down")
                            }
                        }

                        if !exploreSources.isEmpty {
                            Section("单个书源") {
                                ForEach(exploreSources, id: \.bookSourceUrl) { src in
                                    let isSelected = (selection == .singleSource(src.bookSourceUrl))
                                    Button {
                                        withAnimation(.easeInOut(duration: 0.2)) {
                                            selection = .singleSource(src.bookSourceUrl)
                                            focusedKind = nil
                                            spotlightIndex = 0
                                        }
                                    } label: {
                                        if isSelected {
                                            Label(src.bookSourceName, systemImage: "checkmark")
                                        } else {
                                            Text(src.bookSourceName)
                                        }
                                    }
                                }
                            }
                        }

                        if hasRealCustomAPI {
                            Button {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    selection = .customAPI
                                    focusedKind = nil
                                }
                            } label: {
                                if selection == .customAPI {
                                    Label("自有书库", systemImage: "checkmark")
                                } else {
                                    Text("自有书库")
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(activeSourceBadgeTitle)
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .bold))
                        }
                        .foregroundStyle(selection == .allAggregated ? palette.inkSecondary : palette.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .liquidGlassSurface(
                            palette,
                            in: Capsule(),
                            interactive: true,
                            tintOverride: selection == .allAggregated ? nil : palette.accent.opacity(0.12)
                        )
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer(minLength: 6)

            HStack(spacing: 0) {
                if selection == .allAggregated && exploreSources.count > 1 {
                    Button {
                        showSourceOrderSheet = true
                    } label: {
                        HStack(spacing: 4) {
                            ThemeSlotIconView(slot: .discoverSort, size: 12.5, weight: .semibold)
                            Text("排序")
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        .foregroundStyle(!settings.discoverSourceOrder.isEmpty ? palette.accent : palette.inkPrimary)
                        .padding(.horizontal, 8)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("聚合书源排序")
                }

                if activeSingleSource != nil && !singleSourceKinds.isEmpty {
                    Button {
                        showCategorySheet = true
                    } label: {
                        HStack(spacing: 4) {
                            ThemeSlotIconView(slot: .discoverFilter, size: 13.5, weight: .semibold)
                            Text("分类")
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        .foregroundStyle(focusedKind != nil ? palette.accent : palette.inkPrimary)
                        .padding(.horizontal, 8)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                NavigationLink {
                    BooklistPlazaView()
                } label: {
                    ThemeSlotIconView(slot: .discoverBooklistPlaza, size: 14, weight: .semibold, customImageSize: 20)
                        .foregroundStyle(palette.accent)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("书荒广场：社区书单与短评")

                TasteProfileToolbarButton()

                NavigationLink {
                    BookSourceManagerView()
                } label: {
                    ThemeSlotIconView(slot: .discoverManage, size: 15, weight: .semibold)
                        .foregroundStyle(palette.inkPrimary)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("管理书源")
            }
            .fixedSize(horizontal: true, vertical: false)
            .layoutPriority(1)
            .padding(.horizontal, 4)
            .liquidGlassSurface(palette, in: Capsule(), interactive: true)
        }
        .padding(.horizontal, 18)
    }

    private var headerSubtitle: String {
        switch selection {
        case .allAggregated:
            if searchOnlySourcesCount > 0 {
                return "\(totalActiveDiscoverSources) 个榜单源 · 另 \(searchOnlySourcesCount) 源仅支持右下角搜索"
            }
            return "\(totalActiveDiscoverSources) 个活跃书源 · 并发聚合"
        case .singleSource:
            if let source = activeSingleSource {
                return focusedKind != nil ? "\(source.bookSourceName) · 分类排行" : "\(source.bookSourceName) · 多榜展柜"
            }
            return "书源多榜展柜"
        case .customAPI:
            return "自有后端书库"
        }
    }

    private var headerTitle: String {
        switch selection {
        case .allAggregated: return "发现书馆"
        case .singleSource: return focusedKind?.title ?? "书馆"
        case .customAPI: return "自有书库"
        }
    }

    // MARK: - Source Selector Pill Strip

    private var sourceSelectorStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                sourcePill(
                    title: "全部聚合",
                    icon: "sparkles",
                    isSelected: selection == .allAggregated
                ) {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        selection = .allAggregated
                        focusedKind = nil
                        spotlightIndex = 0
                    }
                }

                ForEach(exploreSources, id: \.bookSourceUrl) { src in
                    let isSelected = (selection == .singleSource(src.bookSourceUrl))
                    sourcePill(
                        title: Self.shortSourceTitle(src.bookSourceName),
                        icon: nil,
                        isSelected: isSelected
                    ) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            selection = .singleSource(src.bookSourceUrl)
                            focusedKind = nil
                            spotlightIndex = 0
                        }
                    }
                }

                if hasRealCustomAPI {
                    sourcePill(
                        title: "自有书库",
                        icon: nil,
                        isSelected: selection == .customAPI
                    ) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            selection = .customAPI
                            focusedKind = nil
                        }
                    }
                }
            }
            .padding(.horizontal, 18)
        }
    }
}
