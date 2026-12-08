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
    }

    enum AggregatedMediaMode: String, CaseIterable, Identifiable {
        case novel = "小说"
        case audio = "听书"
        case manga = "漫画"
        case video = "短剧"

        var id: String { rawValue }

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
    @Environment(ReaderSettingsStore.self) private var settings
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
    @State var isLoadingFocused = false
    @State var focusedError: String?

    @State var customAPIBooks: [SearchBookResult] = []
    @State var isLoadingCustomAPI = false

    @State var spotlightIndex = 0
    @State var showCategorySheet = false
    @State var isApplyingFilter = false
    @State var filterStatusNotice: String?
    @State var loadGeneration = UUID()
    @State var exploreCache = DiscoverExploreCache.shared

    var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var exploreSources: [LegadoBookSource] {
        enabledBookSources
            .compactMap(\.parsedSource)
            .filter(\.hasExploreRules)
    }

    private var searchOnlySourcesCount: Int {
        enabledBookSources
            .compactMap(\.parsedSource)
            .filter { !$0.hasExploreRules }
            .count
    }

    /// Only include Custom API when the user explicitly configured a real non-mock backend URL
    /// (never show the built-in mock/sample book source in Discover).
    var hasRealCustomAPI: Bool {
        apiConfig.isEnabled
            && !apiConfig.useMockMode
            && !apiConfig.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var totalActiveDiscoverSources: Int {
        exploreSources.count + (hasRealCustomAPI ? 1 : 0)
    }

    var activeSingleSource: LegadoBookSource? {
        guard case .singleSource(let url) = selection else { return nil }
        return exploreSources.first(where: { $0.bookSourceUrl == url })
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
                if !selects.isEmpty || !modeButtons.isEmpty {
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
                return $0.rawJSON < $1.rawJSON
            },
            hasCustomAPI: hasRealCustomAPI,
            cacheRevision: exploreCache.revision
        )
    }

    var body: some View {
        NavigationStack {
            ZStack {
                StudyCanvasBackgroundView(palette: palette).ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        headerSection

                        if totalActiveDiscoverSources == 0 {
                            emptySourcesCard
                                .padding(.horizontal, 18)
                        } else {
                            sourceSelectorStrip

                            if let ctx = activeFilterContext {
                                quickExploreFilterPanel(
                                    source: ctx.source,
                                    filters: ctx.filters,
                                    modeButtons: ctx.modeButtons
                                )
                                .padding(.horizontal, 18)
                            }

                            switch selection {
                            case .allAggregated:
                                aggregatedStorefrontBody
                            case .singleSource:
                                if let source = activeSingleSource {
                                    singleSourceStorefrontBody(for: source)
                                } else {
                                    aggregatedStorefrontBody
                                }
                            case .customAPI:
                                customAPIStorefrontBody
                            }
                        }
                    }
                    .padding(.top, 8)
                    .padding(.bottom, 34)
                }
                .refreshable {
                    await triggerReload(forceRefresh: true)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .task(id: loadTaskSignature) {
                let changedSources = exploreCache.synchronizeSources(loadTaskSignature.sources)
                if case .singleSource(let url) = selection, changedSources.contains(url) {
                    focusedKind = nil
                    singleSourceKinds = []
                }
                // If only 1 source exists and user hasn't picked anything else, All Aggregated still works gracefully;
                // if a previously selected single source was disabled/deleted, fall back cleanly to `.allAggregated`.
                if case .singleSource(let url) = selection,
                   !exploreSources.contains(where: { $0.bookSourceUrl == url }) {
                    selection = .allAggregated
                    focusedKind = nil
                }
                if case .customAPI = selection, !hasRealCustomAPI {
                    selection = .allAggregated
                    focusedKind = nil
                }
                await triggerReload(forceRefresh: false)
            }
            .sheet(isPresented: $showCategorySheet) {
                if let source = activeSingleSource {
                    categoryPickerSheet(for: source)
                        .presentationDetents([.medium, .large])
                        .presentationDragIndicator(.visible)
                        .presentationCornerRadius(28)
                }
            }
        }
    }

    // MARK: - Top Header

    private var headerSection: some View {
        HStack(alignment: .bottom, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(headerSubtitle)
                    .font(.caption)
                    .foregroundStyle(palette.inkMuted)
                    .lineLimit(1)
                Text(headerTitle)
                    .font(.bookSerif(size: 30, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            HStack(spacing: 8) {
                if activeSingleSource != nil && !singleSourceKinds.isEmpty {
                    Button {
                        showCategorySheet = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "line.3.horizontal.decrease")
                                .font(.caption.weight(.semibold))
                            Text("分类")
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(focusedKind != nil ? palette.primaryButtonFg : palette.inkPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(
                            focusedKind != nil ? palette.accent : palette.cardSurface,
                            in: Capsule()
                        )
                        .overlay(
                            Capsule().strokeBorder(
                                focusedKind != nil ? Color.clear : palette.cardBorder,
                                lineWidth: palette.cardBorderWidth
                            )
                        )
                    }
                    .buttonStyle(.plain)
                }

                NavigationLink {
                    BookSourceManagerView()
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .frame(width: 36, height: 36)
                        .background(palette.cardSurface, in: Circle())
                        .overlay(Circle().strokeBorder(palette.cardBorder, lineWidth: palette.cardBorderWidth))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("管理书源")
            }
            .padding(.bottom, 2)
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
