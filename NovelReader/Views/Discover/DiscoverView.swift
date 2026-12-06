import SwiftData
import SwiftUI

/// Lightweight in-memory session cache so returning to Discover or toggling between
/// "全部聚合" and individual sources renders instantaneously (0ms) without re-running heavy JS.
@Observable
@MainActor
final class DiscoverExploreCache {
    static let shared = DiscoverExploreCache()

    var kindsBySource: [String: [LegadoExploreKind]] = [:]
    var booksByKey: [String: [SearchBookResult]] = [:]
    var revision: Int = 0

    @ObservationIgnored private var sourceSignatures: [String: BookSourceRuleSignature] = [:]

    /// Invalidate URL-keyed results when the exact rules change, including invalid JSON.
    @discardableResult
    func synchronizeSources(_ signatures: [BookSourceRuleSignature]) -> Set<String> {
        var next: [String: BookSourceRuleSignature] = [:]
        for signature in signatures where next[signature.sourceURL] == nil {
            next[signature.sourceURL] = signature
        }
        let changed = Set(sourceSignatures.keys).union(next.keys).filter { sourceSignatures[$0] != next[$0] }
        for url in changed { invalidate(sourceURL: url, notify: false) }
        sourceSignatures = next
        return changed
    }

    func cacheKey(sourceURL: String, kindID: String) -> String {
        "\(sourceURL)::\(kindID)"
    }

    func invalidate(sourceURL: String? = nil, notify: Bool = true) {
        if let sourceURL {
            kindsBySource.removeValue(forKey: sourceURL)
            let prefix = "\(sourceURL)::"
            booksByKey = booksByKey.filter { !$0.key.hasPrefix(prefix) }
        } else {
            kindsBySource.removeAll()
            booksByKey.removeAll()
        }
        if notify {
            revision &+= 1
        }
    }
}

private struct DiscoverShelfState: Identifiable {
    let id: String
    let sourceURL: String
    let sourceName: String
    let kind: LegadoExploreKind?
    var title: String
    var books: [SearchBookResult]
    var isLoading: Bool
    var hasLoaded: Bool = true
    var errorMessage: String?
}

/// Redesigned "发现书馆":
/// - **✦ 全部聚合 (Plan A)**: Concurrent multi-source storefront with Cross-Source Spotlight + one dedicated
///   horizontal shelf per enabled book source (alternating Hardcover Gallery & 3-row App Store rank columns).
/// - **单个书源 (Plan 5)**: Single-source Multi-Shelf Bookstore (Editorial Spotlight + top 3 ranking shelves +
///   half-screen `☰ 分类` drawer to drill into any category's full paginated rank list).
struct DiscoverView: View {
    private enum SelectionMode: Hashable {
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

    private enum AggregatedMediaMode: String, CaseIterable, Identifiable {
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

    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(CustomAPIConfigStore.self) private var apiConfig
    @Environment(ThemeManager.self) private var themeManager
    @Query(filter: #Predicate<BookSourceRecord> { $0.enabled })
    private var enabledBookSources: [BookSourceRecord]

    @State private var selection: SelectionMode = .allAggregated
    @State private var aggregatedMediaMode: AggregatedMediaMode? = nil
    @State private var aggregatedShelves: [DiscoverShelfState] = []
    @State private var singleSourceKinds: [LegadoExploreKind] = []
    @State private var singleSourceShelves: [DiscoverShelfState] = []
    @State private var isLoadingSingleKinds = false
    @State private var singleKindsError: String?

    /// When non-nil inside single-source mode, displays the full paginated list for that specific category.
    @State private var focusedKind: LegadoExploreKind?
    @State private var focusedBooks: [SearchBookResult] = []
    @State private var focusedPage = 1
    @State private var isLoadingFocused = false
    @State private var focusedError: String?

    @State private var customAPIBooks: [SearchBookResult] = []
    @State private var isLoadingCustomAPI = false

    @State private var spotlightIndex = 0
    @State private var showCategorySheet = false
    @State private var isApplyingFilter = false
    @State private var filterStatusNotice: String?
    @State private var loadGeneration = UUID()
    @State private var exploreCache = DiscoverExploreCache.shared

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var exploreSources: [LegadoBookSource] {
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
    private var hasRealCustomAPI: Bool {
        apiConfig.isEnabled
            && !apiConfig.useMockMode
            && !apiConfig.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var totalActiveDiscoverSources: Int {
        exploreSources.count + (hasRealCustomAPI ? 1 : 0)
    }

    private var activeSingleSource: LegadoBookSource? {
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

    // MARK: - Quick Explore Mode & Server Filter Bar (小说/听书/漫画/短剧 · 线路 · 平台)

    private func quickExploreFilterPanel(
        source: LegadoBookSource,
        filters: [LegadoExploreKind],
        modeButtons: [LegadoExploreKind] = []
    ) -> some View {
        let primaryModeFilter = filters.first { f in
            (f.title.contains("模式") || f.options.contains(where: { $0.contains("听书") || $0.contains("小说") }))
                && f.options.count >= 2 && f.options.count <= 6
        }
        let secondaryFilters = filters.filter { $0.id != primaryModeFilter?.id }

        return VStack(alignment: .leading, spacing: 10) {
            // Row 1A: Direct 1-tap mode switcher from `select` filter (e.g. 小说 / 听书 / 短剧 / 漫画)
            if let modeFilter = primaryModeFilter {
                HStack(spacing: 6) {
                    ForEach(modeFilter.options, id: \.self) { option in
                        let isSelected = (modeFilter.selectedValue == option)
                        Button {
                            guard !isSelected, !isApplyingFilter else { return }
                            Task {
                                await applyExploreFilter(
                                    source: source,
                                    filter: modeFilter,
                                    option: option,
                                    allFilters: filters
                                )
                            }
                        } label: {
                            HStack(spacing: 3.5) {
                                if !Self.startsWithEmoji(option) {
                                    Image(systemName: Self.modeSymbol(for: option))
                                        .font(.system(size: 11, weight: .semibold))
                                }
                                Text(option)
                                    .font(.caption.weight(isSelected ? .bold : .medium))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                            }
                            .foregroundStyle(isSelected ? palette.primaryButtonFg : palette.inkPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7.5)
                            .padding(.horizontal, 4)
                            .background(
                                isSelected ? palette.accent : palette.cardElevated,
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(isApplyingFilter)
                    }
                }
            } else if !modeButtons.isEmpty {
                // Row 1B: Direct 1-tap mode switcher from `type: "button"` items (e.g. UXX 📖小说 / 🎧有声 / 🖼漫画 / 🎬视频)
                HStack(spacing: 6) {
                    ForEach(modeButtons) { btn in
                        let isSelected = btn.title.contains("✅") || btn.title.contains("✓")
                        let cleanLabel = btn.title
                            .replacingOccurrences(of: "✅", with: "")
                            .replacingOccurrences(of: "✓", with: "")
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        Button {
                            guard !isSelected, !isApplyingFilter else { return }
                            Task {
                                await applyExploreFilter(
                                    source: source,
                                    filter: btn,
                                    option: cleanLabel,
                                    allFilters: filters
                                )
                            }
                        } label: {
                            Text(cleanLabel)
                                .font(.caption.weight(isSelected ? .bold : .medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                                .foregroundStyle(isSelected ? palette.primaryButtonFg : palette.inkPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7.5)
                                .padding(.horizontal, 4)
                                .background(
                                    isSelected ? palette.accent : palette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(isApplyingFilter)
                    }
                }
            }

            // Row 2: Compact horizontal Menus for Server (线路), Platform (平台), Channel (频道), etc. + Login shortcut
            if !secondaryFilters.isEmpty || source.hasLoginConfig || isApplyingFilter {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        if isApplyingFilter {
                            HStack(spacing: 5) {
                                ProgressView()
                                    .tint(palette.accent)
                                    .scaleEffect(0.7)
                                Text("切换中")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(palette.inkSecondary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(palette.cardElevated, in: Capsule())
                        }

                        ForEach(secondaryFilters) { filter in
                            Menu {
                                ForEach(filter.options, id: \.self) { option in
                                    Button {
                                        guard option != filter.selectedValue else { return }
                                        Task {
                                            await applyExploreFilter(
                                                source: source,
                                                filter: filter,
                                                option: option,
                                                allFilters: filters
                                            )
                                        }
                                    } label: {
                                        HStack {
                                            Text(Self.menuOptionLabel(for: option, filterTitle: filter.title))
                                            if option == filter.selectedValue {
                                                Image(systemName: "checkmark")
                                            }
                                        }
                                    }
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: Self.filterSymbol(for: filter.title))
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(palette.accent)
                                    Text(filter.title)
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(palette.inkMuted)
                                    Text(Self.compactFilterValue(filter.selectedValue, filterTitle: filter.title))
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(palette.inkPrimary)
                                        .lineLimit(1)
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 8.5, weight: .bold))
                                        .foregroundStyle(palette.inkMuted)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6.5)
                                .background(palette.cardElevated, in: Capsule())
                                .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: 0.6))
                            }
                            .disabled(isApplyingFilter)
                        }

                        if source.hasLoginConfig {
                            NavigationLink {
                                BookSourceLoginView(source: source)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "person.badge.key")
                                        .font(.system(size: 10.5, weight: .semibold))
                                    Text("登录/配置")
                                        .font(.caption2.weight(.semibold))
                                }
                                .foregroundStyle(palette.accent)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6.5)
                                .background(palette.accent.opacity(0.11), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            if let notice = filterStatusNotice {
                Text(notice)
                    .font(.caption2)
                    .foregroundStyle(palette.accent)
                    .lineLimit(2)
            }
        }
        .padding(12)
        .studyCard(palette, cornerRadius: 16)
    }

    private func applyExploreFilter(
        source: LegadoBookSource,
        filter: LegadoExploreKind,
        option: String,
        allFilters: [LegadoExploreKind]
    ) async {
        isApplyingFilter = true
        filterStatusNotice = nil
        defer { isApplyingFilter = false }

        do {
            _ = try await LegadoProvider(source: source).executeExploreFilterAction(
                kind: filter,
                selectedOption: option,
                allFilters: allFilters
            )
            exploreCache.invalidate(sourceURL: source.bookSourceUrl, notify: false)

            // In 「全部聚合」 mode, switching 小说/听书/漫画/短剧 must broadcast to ALL multi-mode sources
            // and filter out pure-novel sources so the aggregated storefront actually shows the chosen media type!
            let isModeAction = filter.title.contains("模式")
                || Self.isModeSwitchButton(filter)
                || filter.options.contains(where: { Self.mediaModeMatchesAny($0) })
            if selection == .allAggregated, isModeAction, let targetMode = AggregatedMediaMode.match(label: option) {
                aggregatedMediaMode = targetMode
                for other in exploreSources where other.bookSourceUrl != source.bookSourceUrl {
                    let otherKinds = exploreCache.kindsBySource[other.bookSourceUrl] ?? []
                    if let (otherFilter, matchedOpt, otherSelects) = Self.matchingModeControl(in: otherKinds, for: targetMode) {
                        _ = try? await LegadoProvider(source: other).executeExploreFilterAction(
                            kind: otherFilter,
                            selectedOption: matchedOpt,
                            allFilters: otherSelects
                        )
                        exploreCache.invalidate(sourceURL: other.bookSourceUrl, notify: false)
                    }
                }
                filterStatusNotice = "已切换全部聚合为「\(targetMode.rawValue)」模式"
            }

            focusedKind = nil
            spotlightIndex = 0
            await triggerReload(forceRefresh: true)
        } catch {
            filterStatusNotice = "切换「\(filter.title)」失败：\(error.localizedDescription)"
        }
    }

    private static func mediaModeMatchesAny(_ label: String) -> Bool {
        AggregatedMediaMode.match(label: label) != nil
    }

    private static func matchingModeControl(
        in kinds: [LegadoExploreKind],
        for targetMode: AggregatedMediaMode
    ) -> (filter: LegadoExploreKind, option: String, allFilters: [LegadoExploreKind])? {
        let selects = kinds.filter(\.isSelectFilter)
        if let modeSelect = selects.first(where: { f in
            (f.title.contains("模式") || f.options.contains(where: { $0.contains("听书") || $0.contains("小说") }))
                && f.options.count >= 2 && f.options.count <= 6
        }),
           let opt = modeSelect.options.first(where: { AggregatedMediaMode.match(label: $0) == targetMode }) {
            return (modeSelect, opt, selects)
        }
        let buttons = kinds.filter { Self.isModeSwitchButton($0) }
        if let btn = buttons.first(where: { AggregatedMediaMode.match(label: $0.title) == targetMode }) {
            let clean = btn.title
                .replacingOccurrences(of: "✅", with: "")
                .replacingOccurrences(of: "✓", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return (btn, clean, selects)
        }
        return nil
    }

    private func sourceMatchesAggregatedMode(_ src: LegadoBookSource, mode: AggregatedMediaMode, cachedKinds: [LegadoExploreKind]) -> Bool {
        switch mode {
        case .video:
            return src.isVideoSource
                || LegadoProvider.isSourceInVideoMode(sourceURL: src.bookSourceUrl)
                || Self.matchingModeControl(in: cachedKinds, for: .video) != nil
        case .manga:
            return src.isMangaSource
                || LegadoProvider.isSourceInMangaMode(sourceURL: src.bookSourceUrl)
                || Self.matchingModeControl(in: cachedKinds, for: .manga) != nil
        case .audio:
            return src.isAudioSource
                || LegadoProvider.isSourceInAudioMode(sourceURL: src.bookSourceUrl)
                || Self.matchingModeControl(in: cachedKinds, for: .audio) != nil
        case .novel:
            return !src.isAudioSource && !src.isMangaSource && !src.isVideoSource
        }
    }

    private static func isModeSwitchButton(_ kind: LegadoExploreKind) -> Bool {
        guard kind.kindType == "button", let action = kind.action, !action.isEmpty else { return false }
        let act = action.lowercased()
        guard act.contains("setvariable") || act.contains("refreshexplore") else { return false }
        let t = kind.title
        return t.contains("小说") || t.contains("有声") || t.contains("听书") || t.contains("漫画") || t.contains("视频") || t.contains("短剧")
    }

    private static func startsWithEmoji(_ text: String) -> Bool {
        guard let first = text.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.first else {
            return false
        }
        return first.properties.isEmojiPresentation || first.properties.isEmoji && first.value > 0x2300
    }

    private static func modeSymbol(for option: String) -> String {
        if option.contains("听书") || option.contains("有声") { return "headphones" }
        if option.contains("漫画") { return "photo.on.rectangle" }
        if option.contains("短剧") || option.contains("视频") || option.contains("影视") { return "play.rectangle" }
        return "book.closed"
    }

    private static func filterSymbol(for title: String) -> String {
        if title.contains("线路") || title.contains("服务器") || title.contains("节点") { return "server.rack" }
        if title.contains("平台") || title.contains("来源") { return "square.stack.3d.up" }
        if title.contains("频道") { return "person.2" }
        if title.contains("排序") { return "arrow.up.arrow.down" }
        return "line.3.horizontal.decrease"
    }

    private static func compactFilterValue(_ value: String, filterTitle: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "默认" }
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://"),
           let url = URL(string: trimmed), let host = url.host, !host.isEmpty {
            return host.count > 16 ? String(host.prefix(16)) + "…" : host
        }
        return trimmed.count > 10 ? String(trimmed.prefix(10)) + "…" : trimmed
    }

    private static func menuOptionLabel(for option: String, filterTitle: String) -> String {
        let trimmed = option.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://"),
           let url = URL(string: trimmed), let host = url.host, !host.isEmpty {
            if let port = url.port {
                return "\(host):\(port)"
            }
            return host
        }
        return trimmed
    }

    private func sourcePill(
        title: String,
        icon: String?,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon {
                    Image(systemName: icon)
                        .font(.caption2.weight(.semibold))
                }
                Text(title)
                    .font(.caption.weight(isSelected ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? palette.primaryButtonFg : palette.inkSecondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(
                isSelected ? palette.primaryButtonBg : palette.cardSurface,
                in: Capsule()
            )
            .overlay(
                Capsule().strokeBorder(
                    isSelected ? Color.clear : palette.cardBorder,
                    lineWidth: palette.cardBorderWidth
                )
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - MODE 1: All Sources Aggregated Storefront (Plan A)

    @ViewBuilder
    private var aggregatedStorefrontBody: some View {
        let spotlightItems: [(book: SearchBookResult, tag: String)] = aggregatedShelves.compactMap { shelf in
            guard let top = shelf.books.first else { return nil }
            return (top, Self.shortSourceTitle(shelf.sourceName))
        }

        if !spotlightItems.isEmpty {
            editorialSpotlightCarousel(items: spotlightItems, subtitlePrefix: "各源主推")
                .padding(.horizontal, 18)
        }

        if aggregatedShelves.isEmpty {
            loadingPlaceholderCard(text: "正在并发载入多书源热榜...")
                .padding(.horizontal, 18)
        } else {
            ForEach(Array(aggregatedShelves.enumerated()), id: \.element.id) { idx, shelf in
                VStack(alignment: .leading, spacing: 12) {
                    shelfSectionHeader(
                        title: shelf.title,
                        actionTitle: "全部榜单"
                    ) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            if shelf.sourceURL == "__custom_api__" {
                                selection = .customAPI
                            } else {
                                selection = .singleSource(shelf.sourceURL)
                            }
                            focusedKind = nil
                            spotlightIndex = 0
                        }
                    }

                    shelfBooksDisplay(
                        shelf: shelf,
                        useCompactColumns: idx % 2 == 1,
                        onRetry: {
                            Task { await reloadSingleAggregatedShelf(shelfID: shelf.id, forceRefresh: true) }
                        }
                    )
                }
            }
        }
    }

    // MARK: - MODE 2: Single-Source Multi-Shelf Bookstore (Plan 5)

    @ViewBuilder
    private func singleSourceStorefrontBody(for source: LegadoBookSource) -> some View {
        if let kind = focusedKind {
            focusedCategoryBody(for: source, kind: kind)
        } else if isLoadingSingleKinds && singleSourceShelves.isEmpty {
            loadingPlaceholderCard(text: "正在加载「\(Self.shortSourceTitle(source.bookSourceName))」多榜展柜...")
                .padding(.horizontal, 18)
        } else if singleSourceKinds.isEmpty {
            VStack(spacing: 12) {
                Text("「\(Self.shortSourceTitle(source.bookSourceName))」暂未返回发现分类")
                    .font(.bookSerif(size: 16, weight: .semibold))
                    .foregroundStyle(palette.inkPrimary)
                if let err = singleKindsError {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(palette.accent)
                        .multilineTextAlignment(.center)
                }
                Button("重新拉取") {
                    Task { await loadSingleSourceStorefront(for: source, forceRefresh: true) }
                }
                .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
            }
            .frame(maxWidth: .infinity)
            .padding(24)
            .studyCard(palette)
            .padding(.horizontal, 18)
        } else {
            // 1. Editorial Spotlight cycling top 3 books of the primary shelf
            let primaryBooks = singleSourceShelves.first?.books.prefix(3) ?? []
            let spotlightItems = primaryBooks.enumerated().map { idx, book in
                (book: book, tag: "\(singleSourceShelves.first?.kind?.title ?? "热榜") · NO.0\(idx + 1)")
            }
            if !spotlightItems.isEmpty {
                editorialSpotlightCarousel(items: spotlightItems, subtitlePrefix: "今日主推")
                    .padding(.horizontal, 18)
            }

            // 2. Directly expand ALL ranking shelves vertically (lazy-loaded on scroll; top-right 「分类」 handles direct jumping)
            LazyVStack(alignment: .leading, spacing: 20) {
                ForEach(Array(singleSourceShelves.enumerated()), id: \.element.id) { idx, shelf in
                    VStack(alignment: .leading, spacing: 12) {
                        shelfSectionHeader(
                            title: shelf.title,
                            actionTitle: "查看全部"
                        ) {
                            if let k = shelf.kind {
                                openFocusedCategory(k, from: source)
                            }
                        }

                        shelfBooksDisplay(
                            shelf: shelf,
                            useCompactColumns: idx % 2 == 1,
                            onRetry: {
                                Task { await reloadSingleStoreShelf(shelfID: shelf.id, source: source, forceRefresh: true) }
                            }
                        )
                    }
                    .onAppear {
                        ensureSingleStoreShelfLoaded(shelfID: shelf.id, source: source)
                    }
                }
            }
        }
    }

    // MARK: - Single-Source Focused Category Full Paginated List

    @ViewBuilder
    private func focusedCategoryBody(for source: LegadoBookSource, kind: LegadoExploreKind) -> some View {
        // Back to Multi-Shelf Bookstore + quick sibling category pills
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        focusedKind = nil
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.caption2.weight(.bold))
                        Text("返回书馆")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(palette.accent.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)

                ForEach(Self.rankingKinds(in: singleSourceKinds).prefix(12)) { sibling in
                    let isSelected = (sibling.id == kind.id)
                    Button {
                        openFocusedCategory(sibling, from: source)
                    } label: {
                        Text(sibling.title)
                            .font(.caption.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? palette.inkPrimary : palette.inkSecondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(
                                isSelected ? palette.cardElevated : palette.cardSurface,
                                in: Capsule()
                            )
                            .overlay(
                                Capsule().strokeBorder(
                                    isSelected ? palette.accent : palette.cardBorder,
                                    lineWidth: isSelected ? 1.2 : palette.cardBorderWidth
                                )
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 18)
        }

        if isLoadingFocused && focusedBooks.isEmpty {
            loadingPlaceholderCard(text: "正在加载「\(kind.title)」榜单...")
                .padding(.horizontal, 18)
        } else if let err = focusedError, focusedBooks.isEmpty {
            VStack(spacing: 10) {
                Text(err)
                    .font(.subheadline)
                    .foregroundStyle(palette.accent)
                    .multilineTextAlignment(.center)
                Button("重试") {
                    Task { await loadFocusedBooks(kind: kind, source: source, page: 1, append: false, forceRefresh: true) }
                }
                .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
            }
            .frame(maxWidth: .infinity)
            .padding(24)
            .studyCard(palette)
            .padding(.horizontal, 18)
        } else if focusedBooks.isEmpty {
            Text("该分类暂时没有返回书籍")
                .font(.subheadline)
                .foregroundStyle(palette.inkSecondary)
                .frame(maxWidth: .infinity)
                .padding(28)
                .studyCard(palette)
                .padding(.horizontal, 18)
        } else {
            // Clean Borderless Paper Rank Feed (zero duplicate source pills!)
            LazyVStack(spacing: 0) {
                ForEach(Array(focusedBooks.enumerated()), id: \.element.id) { idx, item in
                    NavigationLink {
                        BookDetailView(result: item)
                    } label: {
                        cleanPaperRankRow(item: item, rank: idx + 1)
                    }
                    .buttonStyle(.plain)

                    if idx + 1 < focusedBooks.count {
                        Divider()
                            .opacity(0.32)
                            .padding(.leading, 44)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .studyCard(palette, cornerRadius: 20)
            .padding(.horizontal, 18)

            Button {
                focusedPage += 1
                Task { await loadFocusedBooks(kind: kind, source: source, page: focusedPage, append: true, forceRefresh: true) }
            } label: {
                HStack(spacing: 8) {
                    if isLoadingFocused { ProgressView() }
                    Text(isLoadingFocused ? "加载中..." : "加载下一页（第 \(focusedPage + 1) 页）")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
            .disabled(isLoadingFocused)
            .padding(.horizontal, 18)
        }
    }

    // MARK: - MODE 3: Custom API Storefront

    @ViewBuilder
    private var customAPIStorefrontBody: some View {
        if isLoadingCustomAPI && customAPIBooks.isEmpty {
            loadingPlaceholderCard(text: "正在载入自有书库...")
                .padding(.horizontal, 18)
        } else if customAPIBooks.isEmpty {
            Text("自有书库暂无返回书籍")
                .font(.subheadline)
                .foregroundStyle(palette.inkSecondary)
                .frame(maxWidth: .infinity)
                .padding(24)
                .studyCard(palette)
                .padding(.horizontal, 18)
        } else {
            let spotItems = customAPIBooks.prefix(3).enumerated().map { idx, b in
                (book: b, tag: "精选 · NO.0\(idx + 1)")
            }
            editorialSpotlightCarousel(items: spotItems, subtitlePrefix: "案头推荐")
                .padding(.horizontal, 18)

            LazyVStack(spacing: 0) {
                ForEach(Array(customAPIBooks.enumerated()), id: \.element.id) { idx, item in
                    NavigationLink {
                        BookDetailView(result: item)
                    } label: {
                        cleanPaperRankRow(item: item, rank: idx + 1)
                    }
                    .buttonStyle(.plain)
                    if idx + 1 < customAPIBooks.count {
                        Divider().opacity(0.32).padding(.leading, 44)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .studyCard(palette, cornerRadius: 20)
            .padding(.horizontal, 18)
        }
    }

    // MARK: - Shared Storefront Visual Components

    private func editorialSpotlightCarousel(
        items: [(book: SearchBookResult, tag: String)],
        subtitlePrefix: String
    ) -> some View {
        let safeIdx = min(spotlightIndex, max(0, items.count - 1))
        let current = items[safeIdx]

        return VStack(spacing: 10) {
            NavigationLink {
                BookDetailView(result: current.book)
            } label: {
                HStack(spacing: 15) {
                    DiscoverHardcoverThumb(
                        title: current.book.title,
                        author: current.book.author,
                        coverURL: current.book.coverURL,
                        badge: subtitlePrefix,
                        palette: palette
                    )
                    .frame(width: 86, height: 120)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Text(current.tag)
                                .font(.system(size: 10, weight: .bold).monospacedDigit())
                                .foregroundStyle(palette.primaryButtonFg)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(palette.accent, in: Capsule())
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }

                        Text(current.book.title)
                            .font(.bookSerif(size: 19, weight: .bold))
                            .foregroundStyle(palette.inkPrimary)
                            .lineLimit(1)

                        Text(current.book.author)
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)
                            .lineLimit(1)

                        if !current.book.intro.isEmpty {
                            Text("“\(current.book.intro)”")
                                .font(.bookSerif(size: 12, weight: .regular))
                                .foregroundStyle(palette.inkMuted)
                                .lineLimit(2)
                                .lineSpacing(2)
                        } else if let latest = current.book.latestChapter, !latest.isEmpty {
                            Text("最新：\(latest)")
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                                .lineLimit(2)
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [palette.accent.opacity(colorScheme == .dark ? 0.16 : 0.08), palette.cardSurface],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .shadow(
                            color: palette.shelfShadow,
                            radius: palette.usesHardShadow ? 0 : 12,
                            x: palette.usesHardShadow ? 2.5 : 0,
                            y: palette.usesHardShadow ? 2.5 : 6
                        )
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(palette.cardBorder, lineWidth: palette.cardBorderWidth)
                )
            }
            .buttonStyle(.plain)

            if items.count > 1 {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        ForEach(0..<items.count, id: \.self) { idx in
                            Button {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                                    spotlightIndex = idx
                                }
                            } label: {
                                Capsule()
                                    .fill(idx == safeIdx ? palette.accent : palette.inkMuted.opacity(0.35))
                                    .frame(width: idx == safeIdx ? 18 : 6, height: 6)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Spacer()

                    Button {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                            spotlightIndex = (safeIdx + 1) % items.count
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text("换一本主推")
                                .font(.caption2.weight(.medium))
                            Image(systemName: "arrow.right")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        .foregroundStyle(palette.inkSecondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 6)
            }
        }
    }

    private func shelfSectionHeader(
        title: String,
        actionTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(alignment: .center, spacing: 8) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(palette.accent)
                .frame(width: 3.5, height: 15)

            Text(title)
                .font(.bookSerif(size: 17, weight: .bold))
                .foregroundStyle(palette.inkPrimary)
                .lineLimit(1)

            Spacer(minLength: 6)

            Button(action: action) {
                HStack(spacing: 2) {
                    Text(actionTitle)
                        .font(.caption.weight(.semibold))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(palette.accent)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 18)
    }

    @ViewBuilder
    private func shelfBooksDisplay(
        shelf: DiscoverShelfState,
        useCompactColumns: Bool,
        onRetry: @escaping () -> Void
    ) -> some View {
        if (shelf.isLoading || !shelf.hasLoaded) && shelf.books.isEmpty {
            HStack(spacing: 10) {
                ProgressView()
                    .tint(palette.accent)
                    .scaleEffect(0.85)
                Text("正在拉取「\(shelf.title)」...")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 18)
            .studyCard(palette, cornerRadius: 16)
            .padding(.horizontal, 18)
        } else if let err = shelf.errorMessage, shelf.books.isEmpty {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(palette.accent)
                Text(err)
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(2)
                Spacer()
                Button("重试", action: onRetry)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 14)
            .studyCard(palette, cornerRadius: 16)
            .padding(.horizontal, 18)
        } else if shelf.books.isEmpty {
            Text("该展柜暂时没有返回书籍")
                .font(.caption)
                .foregroundStyle(palette.inkMuted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .studyCard(palette, cornerRadius: 16)
                .padding(.horizontal, 18)
        } else if useCompactColumns {
            // App Store-style 3-Row Horizontal Paged Rank Columns
            let capped = Array(shelf.books.prefix(12))
            let columnCount = Int(ceil(Double(capped.count) / 3.0))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(0..<columnCount, id: \.self) { col in
                        let start = col * 3
                        let end = min(start + 3, capped.count)
                        let slice = Array(capped[start..<end])

                        VStack(spacing: 0) {
                            ForEach(Array(slice.enumerated()), id: \.element.id) { localIdx, item in
                                let rank = start + localIdx + 1
                                NavigationLink {
                                    BookDetailView(result: item)
                                } label: {
                                    HStack(spacing: 10) {
                                        Text("\(rank)")
                                            .font(.caption.monospacedDigit().weight(.bold))
                                            .foregroundStyle(rank <= 3 ? palette.accent : palette.inkMuted)
                                            .frame(width: 18)

                                        DiscoverHardcoverThumb(
                                            title: item.title,
                                            author: item.author,
                                            coverURL: item.coverURL,
                                            badge: nil,
                                            palette: palette,
                                            compact: true
                                        )
                                        .frame(width: 42, height: 58)

                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(item.title)
                                                .font(.bookSerif(size: 14, weight: .bold))
                                                .foregroundStyle(palette.inkPrimary)
                                                .lineLimit(1)
                                            Text(item.author)
                                                .font(.caption2)
                                                .foregroundStyle(palette.inkSecondary)
                                                .lineLimit(1)
                                            if !item.intro.isEmpty {
                                                Text(item.intro)
                                                    .font(.caption2)
                                                    .foregroundStyle(palette.inkMuted)
                                                    .lineLimit(1)
                                            }
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.vertical, 8)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if localIdx + 1 < slice.count {
                                    Divider().opacity(0.28).padding(.leading, 28)
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .frame(width: 286)
                        .studyCard(palette, cornerRadius: 18)
                    }
                }
                .padding(.horizontal, 18)
            }
        } else {
            // Horizontal 3D Hardcover Gallery Shelf
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 13) {
                    ForEach(Array(shelf.books.prefix(12).enumerated()), id: \.element.id) { idx, item in
                        NavigationLink {
                            BookDetailView(result: item)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                DiscoverHardcoverThumb(
                                    title: item.title,
                                    author: item.author,
                                    coverURL: item.coverURL,
                                    badge: idx < 3 ? "TOP \(idx + 1)" : nil,
                                    palette: palette
                                )
                                .frame(width: 96, height: 132)

                                Text(item.title)
                                    .font(.bookSerif(size: 13, weight: .semibold))
                                    .foregroundStyle(palette.inkPrimary)
                                    .lineLimit(1)

                                Text(item.author)
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                                    .lineLimit(1)
                            }
                            .frame(width: 96, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 18)
            }
        }
    }

    private func cleanPaperRankRow(item: SearchBookResult, rank: Int) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Text(String(format: "%02d", rank))
                .font(.bookSerif(size: 16, weight: .bold).monospacedDigit())
                .foregroundStyle(rank <= 3 ? palette.accent : palette.inkMuted)
                .frame(width: 26, alignment: .center)

            DiscoverHardcoverThumb(
                title: item.title,
                author: item.author,
                coverURL: item.coverURL,
                badge: nil,
                palette: palette,
                compact: true
            )
            .frame(width: 48, height: 66)

            VStack(alignment: .leading, spacing: 3.5) {
                Text(item.title)
                    .font(.bookSerif(size: 15.5, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(1)

                Text(item.author)
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)

                if !item.intro.isEmpty {
                    Text(item.intro)
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(2)
                } else if let latest = item.latestChapter, !latest.isEmpty {
                    Text("最新：\(latest)")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(palette.inkMuted)
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    private func loadingPlaceholderCard(text: String) -> some View {
        HStack(spacing: 10) {
            ProgressView().tint(palette.accent)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(palette.inkSecondary)
            Spacer()
        }
        .padding(20)
        .studyCard(palette, cornerRadius: 18)
    }

    private var emptySourcesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .foregroundStyle(palette.accent)
                Text("尚未启用发现书源")
                    .font(.bookSerif(size: 17.5, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
            }
            Text("导入带有发现榜单（exploreUrl）的书源 3.0 后，这里会自动并发聚合各源热门展柜；也可点底部右侧放大镜直接搜书。")
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)
                .lineSpacing(3.5)
            NavigationLink {
                BookSourceManagerView()
            } label: {
                Label("前往书源管理导入书源", systemImage: "plus.circle.fill")
            }
            .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .studyCard(palette, cornerRadius: 20)
    }

    // MARK: - Half-Screen Category Sheet (for Single-Source Multi-Shelf Bookstore)

    private func categoryPickerSheet(for source: LegadoBookSource) -> some View {
        let rankingList = Self.rankingKinds(in: singleSourceKinds)
        let actionList = singleSourceKinds.filter { !$0.isHeader && !$0.isSelectFilter && !$0.url.isEmpty && Self.isSettingsActionKind($0) }

        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !rankingList.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("榜单与分类（共 \(rankingList.count) 项）")
                                .font(.bookSerif(size: 15, weight: .semibold))
                                .foregroundStyle(palette.inkSecondary)

                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                                ForEach(rankingList) { kind in
                                    let isSelected = (focusedKind?.id == kind.id)
                                    Button {
                                        showCategorySheet = false
                                        openFocusedCategory(kind, from: source)
                                    } label: {
                                        Text(kind.title)
                                            .font(.caption.weight(isSelected ? .semibold : .medium))
                                            .foregroundStyle(isSelected ? palette.primaryButtonFg : palette.inkPrimary)
                                            .lineLimit(1)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 10)
                                            .padding(.horizontal, 8)
                                            .background(
                                                isSelected ? palette.accent : palette.cardSurface,
                                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            )
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                    .strokeBorder(isSelected ? Color.clear : palette.cardBorder, lineWidth: palette.cardBorderWidth)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    if !actionList.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("书源工具与登录")
                                .font(.bookSerif(size: 15, weight: .semibold))
                                .foregroundStyle(palette.inkSecondary)

                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                                ForEach(actionList) { kind in
                                    Button {
                                        showCategorySheet = false
                                        Task {
                                            _ = try? await LegadoProvider(source: source).explore(urlSpec: kind.url, page: 1)
                                            await loadSingleSourceStorefront(for: source, forceRefresh: true)
                                        }
                                    } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: "wrench.and.screwdriver")
                                                .font(.caption2)
                                                .foregroundStyle(palette.accent)
                                            Text(kind.title)
                                                .font(.caption.weight(.medium))
                                                .foregroundStyle(palette.inkPrimary)
                                                .lineLimit(1)
                                        }
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                        .padding(.horizontal, 10)
                                        .studyCard(palette, cornerRadius: 12)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
            }
            .studyCanvas(palette)
            .navigationTitle("\(Self.shortSourceTitle(source.bookSourceName)) · 全部分类")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    // MARK: - Concurrent Loading Engine

    private func triggerReload(forceRefresh: Bool) async {
        switch selection {
        case .allAggregated:
            await loadAllAggregatedShelves(forceRefresh: forceRefresh)
        case .singleSource:
            if let source = activeSingleSource {
                if let kind = focusedKind {
                    focusedPage = 1
                    await loadFocusedBooks(kind: kind, source: source, page: 1, append: false, forceRefresh: forceRefresh)
                } else {
                    await loadSingleSourceStorefront(for: source, forceRefresh: forceRefresh)
                }
            }
        case .customAPI:
            await loadCustomAPIBooks(forceRefresh: forceRefresh)
        }
    }

    private func loadAllAggregatedShelves(forceRefresh: Bool) async {
        let gen = UUID()
        loadGeneration = gen
        let cache = DiscoverExploreCache.shared
        let activeMode = aggregatedMediaMode
        let sources: [LegadoBookSource] = {
            guard let activeMode else { return exploreSources }
            let matched = exploreSources.filter { src in
                sourceMatchesAggregatedMode(src, mode: activeMode, cachedKinds: cache.kindsBySource[src.bookSourceUrl] ?? [])
            }
            return matched.isEmpty ? exploreSources : matched
        }()

        // Build initial skeleton shelves immediately so UI renders instantaneously
        var initialShelves: [DiscoverShelfState] = sources.map { src in
            let cachedKinds = cache.kindsBySource[src.bookSourceUrl] ?? []
            let firstKind = Self.preferredInitialKind(in: cachedKinds)
            let cachedBooks: [SearchBookResult]
            if !forceRefresh, let k = firstKind {
                cachedBooks = cache.booksByKey[cache.cacheKey(sourceURL: src.bookSourceUrl, kindID: k.id)] ?? []
            } else {
                cachedBooks = []
            }
            let title = firstKind != nil
                ? "\(Self.shortSourceTitle(src.bookSourceName)) · \(firstKind!.title)"
                : Self.shortSourceTitle(src.bookSourceName)
            return DiscoverShelfState(
                id: src.bookSourceUrl,
                sourceURL: src.bookSourceUrl,
                sourceName: src.bookSourceName,
                kind: firstKind,
                title: title,
                books: cachedBooks,
                isLoading: cachedBooks.isEmpty,
                errorMessage: nil
            )
        }

        let includeCustomAPI = hasRealCustomAPI && (activeMode == nil || activeMode == .novel)
        if includeCustomAPI {
            let cachedAPI = !forceRefresh ? customAPIBooks : []
            initialShelves.append(
                DiscoverShelfState(
                    id: "__custom_api__",
                    sourceURL: "__custom_api__",
                    sourceName: "自有书库",
                    kind: nil,
                    title: "自有书库 · 站长精选",
                    books: cachedAPI,
                    isLoading: cachedAPI.isEmpty,
                    errorMessage: nil
                )
            )
        }

        aggregatedShelves = initialShelves

        // Stream each source concurrently so fast sources render immediately without waiting on slow ones!
        await withTaskGroup(of: Void.self) { group in
            for src in sources {
                group.addTask {
                    await self.fetchAndUpdateAggregatedShelf(for: src, generation: gen, forceRefresh: forceRefresh)
                }
            }
            if includeCustomAPI {
                group.addTask {
                    await self.fetchAndUpdateCustomAPIAggregatedShelf(generation: gen, forceRefresh: forceRefresh)
                }
            }
        }
    }

    private func fetchAndUpdateAggregatedShelf(
        for source: LegadoBookSource,
        generation: UUID,
        forceRefresh: Bool
    ) async {
        let cache = DiscoverExploreCache.shared
        do {
            let kinds: [LegadoExploreKind]
            if !forceRefresh, let cached = cache.kindsBySource[source.bookSourceUrl], !cached.isEmpty {
                kinds = cached
            } else {
                kinds = try await LegadoProvider(source: source).fetchExploreKinds()
                guard !Task.isCancelled, loadGeneration == generation else { return }
                cache.kindsBySource[source.bookSourceUrl] = kinds
            }

            guard loadGeneration == generation else { return }
            guard let targetKind = Self.preferredInitialKind(in: kinds) else {
                updateAggregatedShelf(id: source.bookSourceUrl) {
                    $0.isLoading = false
                    $0.errorMessage = "该书源暂无可解析榜单"
                }
                return
            }

            let key = cache.cacheKey(sourceURL: source.bookSourceUrl, kindID: targetKind.id)
            let fetchedBooks: [SearchBookResult]
            if !forceRefresh, let cached = cache.booksByKey[key], !cached.isEmpty {
                fetchedBooks = cached
            } else {
                fetchedBooks = try await LegadoProvider(source: source).explore(urlSpec: targetKind.url, page: 1)
                guard !Task.isCancelled, loadGeneration == generation else { return }
                if !fetchedBooks.isEmpty {
                    cache.booksByKey[key] = fetchedBooks
                }
            }

            guard loadGeneration == generation else { return }
            updateAggregatedShelf(id: source.bookSourceUrl) {
                $0.title = "\(Self.shortSourceTitle(source.bookSourceName)) · \(targetKind.title)"
                $0.books = fetchedBooks
                $0.isLoading = false
                $0.errorMessage = nil
            }
        } catch is CancellationError {
            return
        } catch {
            guard loadGeneration == generation else { return }
            updateAggregatedShelf(id: source.bookSourceUrl) {
                $0.isLoading = false
                $0.errorMessage = error.localizedDescription
            }
        }
    }

    private func fetchAndUpdateCustomAPIAggregatedShelf(generation: UUID, forceRefresh: Bool) async {
        if !forceRefresh && !customAPIBooks.isEmpty {
            updateAggregatedShelf(id: "__custom_api__") {
                $0.books = customAPIBooks
                $0.isLoading = false
            }
            return
        }
        let provider = CustomAPIProvider(config: apiConfig.snapshot)
        let fetched = (try? await provider.search(keyword: "")) ?? []
        guard loadGeneration == generation else { return }
        customAPIBooks = fetched
        updateAggregatedShelf(id: "__custom_api__") {
            $0.books = fetched
            $0.isLoading = false
        }
    }

    private func reloadSingleAggregatedShelf(shelfID: String, forceRefresh: Bool) async {
        let gen = loadGeneration
        if shelfID == "__custom_api__" {
            updateAggregatedShelf(id: shelfID) { $0.isLoading = true; $0.errorMessage = nil }
            await fetchAndUpdateCustomAPIAggregatedShelf(generation: gen, forceRefresh: forceRefresh)
        } else if let src = exploreSources.first(where: { $0.bookSourceUrl == shelfID }) {
            updateAggregatedShelf(id: shelfID) { $0.isLoading = true; $0.errorMessage = nil }
            await fetchAndUpdateAggregatedShelf(for: src, generation: gen, forceRefresh: forceRefresh)
        }
    }

    private func updateAggregatedShelf(id: String, mutate: (inout DiscoverShelfState) -> Void) {
        if let idx = aggregatedShelves.firstIndex(where: { $0.id == id }) {
            mutate(&aggregatedShelves[idx])
        }
    }

    // MARK: - Single-Source Multi-Shelf Loading (Plan 5)

    private func loadSingleSourceStorefront(for source: LegadoBookSource, forceRefresh: Bool) async {
        let gen = UUID()
        loadGeneration = gen
        let cache = DiscoverExploreCache.shared
        singleKindsError = nil

        let loadedKinds: [LegadoExploreKind]
        if !forceRefresh, let cached = cache.kindsBySource[source.bookSourceUrl], !cached.isEmpty {
            loadedKinds = cached
            singleSourceKinds = cached
        } else {
            isLoadingSingleKinds = true
            do {
                loadedKinds = try await LegadoProvider(source: source).fetchExploreKinds()
                guard !Task.isCancelled, loadGeneration == gen else { return }
                cache.kindsBySource[source.bookSourceUrl] = loadedKinds
                singleSourceKinds = loadedKinds
                isLoadingSingleKinds = false
            } catch is CancellationError {
                guard loadGeneration == gen else { return }
                isLoadingSingleKinds = false
                return
            } catch {
                guard !Task.isCancelled, loadGeneration == gen else { return }
                isLoadingSingleKinds = false
                singleKindsError = error.localizedDescription
                singleSourceKinds = []
                singleSourceShelves = []
                return
            }
        }

        let allRankingKinds = Self.rankingKinds(in: loadedKinds)
        guard !allRankingKinds.isEmpty else {
            singleSourceShelves = []
            return
        }

        let eagerCount = 3
        // Seed all ranking shelves directly so scrolling expands every ranking smoothly without a redundant picker;
        // top 3 fetch immediately while deeper shelves lazy-load on appear (or render at 0ms if cached).
        singleSourceShelves = allRankingKinds.enumerated().map { idx, kind in
            let key = cache.cacheKey(sourceURL: source.bookSourceUrl, kindID: kind.id)
            let cached = !forceRefresh ? (cache.booksByKey[key] ?? []) : []
            let isEager = idx < eagerCount
            return DiscoverShelfState(
                id: kind.id,
                sourceURL: source.bookSourceUrl,
                sourceName: source.bookSourceName,
                kind: kind,
                title: kind.title,
                books: cached,
                isLoading: isEager && cached.isEmpty,
                hasLoaded: !cached.isEmpty,
                errorMessage: nil
            )
        }

        // Concurrently populate the initial top 3 ranking shelves immediately!
        await withTaskGroup(of: Void.self) { group in
            for kind in allRankingKinds.prefix(eagerCount) {
                group.addTask {
                    await self.fetchSingleStoreShelf(kind: kind, source: source, generation: gen, forceRefresh: forceRefresh)
                }
            }
        }
    }

    private func ensureSingleStoreShelfLoaded(shelfID: String, source: LegadoBookSource) {
        guard let shelf = singleSourceShelves.first(where: { $0.id == shelfID }),
              !shelf.hasLoaded,
              !shelf.isLoading,
              let kind = shelf.kind else { return }
        let gen = loadGeneration
        updateSingleStoreShelf(id: shelfID) { $0.isLoading = true; $0.errorMessage = nil }
        Task {
            await fetchSingleStoreShelf(kind: kind, source: source, generation: gen, forceRefresh: false)
        }
    }

    private func fetchSingleStoreShelf(
        kind: LegadoExploreKind,
        source: LegadoBookSource,
        generation: UUID,
        forceRefresh: Bool
    ) async {
        let cache = DiscoverExploreCache.shared
        let key = cache.cacheKey(sourceURL: source.bookSourceUrl, kindID: kind.id)

        if !forceRefresh, let cached = cache.booksByKey[key], !cached.isEmpty {
            updateSingleStoreShelf(id: kind.id) {
                $0.books = cached
                $0.isLoading = false
                $0.hasLoaded = true
                $0.errorMessage = nil
            }
            return
        }

        do {
            let fetched = try await LegadoProvider(source: source).explore(urlSpec: kind.url, page: 1)
            guard !Task.isCancelled, loadGeneration == generation else { return }
            if !fetched.isEmpty {
                cache.booksByKey[key] = fetched
            }
            updateSingleStoreShelf(id: kind.id) {
                $0.books = fetched
                $0.isLoading = false
                $0.hasLoaded = true
                $0.errorMessage = nil
            }
        } catch is CancellationError {
            return
        } catch {
            guard loadGeneration == generation else { return }
            updateSingleStoreShelf(id: kind.id) {
                $0.isLoading = false
                $0.hasLoaded = true
                $0.errorMessage = error.localizedDescription
            }
        }
    }

    private func reloadSingleStoreShelf(shelfID: String, source: LegadoBookSource, forceRefresh: Bool) async {
        guard let shelf = singleSourceShelves.first(where: { $0.id == shelfID }),
              let kind = shelf.kind else { return }
        updateSingleStoreShelf(id: shelfID) { $0.isLoading = true; $0.errorMessage = nil }
        await fetchSingleStoreShelf(kind: kind, source: source, generation: loadGeneration, forceRefresh: forceRefresh)
    }

    private func updateSingleStoreShelf(id: String, mutate: (inout DiscoverShelfState) -> Void) {
        if let idx = singleSourceShelves.firstIndex(where: { $0.id == id }) {
            mutate(&singleSourceShelves[idx])
        }
    }

    private func openFocusedCategory(_ kind: LegadoExploreKind, from source: LegadoBookSource) {
        focusedKind = kind
        focusedPage = 1
        Task {
            await loadFocusedBooks(kind: kind, source: source, page: 1, append: false, forceRefresh: false)
        }
    }

    private func loadFocusedBooks(
        kind: LegadoExploreKind,
        source: LegadoBookSource,
        page: Int,
        append: Bool,
        forceRefresh: Bool
    ) async {
        let cache = DiscoverExploreCache.shared
        let key = cache.cacheKey(sourceURL: source.bookSourceUrl, kindID: kind.id)
        let generation = loadGeneration

        if !append && !forceRefresh, let cached = cache.booksByKey[key], !cached.isEmpty {
            focusedBooks = cached
            focusedError = nil
            isLoadingFocused = false
            return
        }

        isLoadingFocused = true
        focusedError = nil
        if !append { focusedBooks = [] }
        defer { if loadGeneration == generation { isLoadingFocused = false } }

        do {
            let fetched = try await LegadoProvider(source: source).explore(urlSpec: kind.url, page: page)
            guard !Task.isCancelled, loadGeneration == generation else { return }
            if append {
                let existing = Set(focusedBooks.map(\.id))
                focusedBooks.append(contentsOf: fetched.filter { !existing.contains($0.id) })
            } else {
                focusedBooks = fetched
                if !fetched.isEmpty { cache.booksByKey[key] = fetched }
            }
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, loadGeneration == generation else { return }
            focusedError = error.localizedDescription
        }
    }

    private func loadCustomAPIBooks(forceRefresh: Bool) async {
        guard hasRealCustomAPI else {
            customAPIBooks = []
            return
        }
        if !forceRefresh && !customAPIBooks.isEmpty { return }
        isLoadingCustomAPI = true
        defer { isLoadingCustomAPI = false }
        let provider = CustomAPIProvider(config: apiConfig.snapshot)
        customAPIBooks = (try? await provider.search(keyword: "")) ?? []
    }

    // MARK: - Helpers

    private static func isSettingsActionKind(_ kind: LegadoExploreKind) -> Bool {
        if kind.isSelectFilter || kind.kindType == "button" { return true }
        let u = kind.url
        let t = kind.title
        return u.contains("setVariable")
            || u.contains("refreshExplore")
            || u.contains("startBrowser")
            || u.contains("longToast")
            || t.contains("个人中心")
            || t.hasPrefix("登录")
            || t.hasPrefix("登陆")
    }

    private static func rankingKinds(in loaded: [LegadoExploreKind]) -> [LegadoExploreKind] {
        let primary = loaded.filter { !$0.isHeader && !$0.isSelectFilter && $0.kindType != "button" && !isSettingsActionKind($0) && !$0.url.hasPrefix("{{") }
        if !primary.isEmpty { return primary }
        return loaded.filter { !$0.isHeader && !$0.isSelectFilter && $0.kindType != "button" && !isSettingsActionKind($0) }
    }

    private static func preferredInitialKind(in loaded: [LegadoExploreKind]) -> LegadoExploreKind? {
        rankingKinds(in: loaded).first ?? loaded.first(where: { !$0.isHeader && !$0.isSelectFilter && !$0.url.isEmpty })
    }

    /// Trims noisy emoji/version suffixes from long Legado source names for crisp pills and shelf titles.
    private static func shortSourceTitle(_ raw: String) -> String {
        let stripped = raw
            .replacingOccurrences(of: #"[\(\（][^)\）]*[\)\）]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s*\d+\.\d+(\.\d+)*"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate = stripped.isEmpty ? raw : stripped
        return candidate.count > 12 ? String(candidate.prefix(12)) : candidate
    }
}

// MARK: - Tactile 3D Hardcover Thumbnail for Discover Books (Layout-Isolated, Zero Overflow)

struct DiscoverHardcoverThumb: View {
    let title: String
    let author: String
    let coverURL: String?
    var badge: String? = nil
    let palette: AppSkinPalette
    var compact: Bool = false

    var body: some View {
        ZStack(alignment: .trailing) {
            // Subtle stacked paper page-edge depth
            RoundedRectangle(cornerRadius: compact ? 5 : 8, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.93, green: 0.90, blue: 0.84),
                            Color(red: 0.83, green: 0.79, blue: 0.72)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .padding(.vertical, 2)
                .offset(x: compact ? 2 : 3)

            // Layout-neutral cover box: Color.clear.overlay guarantees `.scaledToFill()` NEVER expands parent bounds
            Color.clear
                .overlay {
                    coverSurface
                }
                .clipped()
                .clipShape(
                    UnevenRoundedRectangle(
                        topLeadingRadius: 2.5,
                        bottomLeadingRadius: 2.5,
                        bottomTrailingRadius: compact ? 5 : 8,
                        topTrailingRadius: compact ? 5 : 8
                    )
                )
                .overlay(alignment: .leading) {
                    HStack(spacing: 0) {
                        LinearGradient(
                            colors: [Color.black.opacity(0.28), Color.clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: compact ? 4 : 6)
                        Rectangle()
                            .fill(Color.white.opacity(0.20))
                            .frame(width: 0.8)
                    }
                    .allowsHitTesting(false)
                }
                .overlay(alignment: .topLeading) {
                    if let badge, !badge.isEmpty {
                        Text(badge)
                            .font(.system(size: 8.5, weight: .bold).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 2.5)
                            .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                            .padding(5)
                    }
                }
        }
        .padding(.trailing, compact ? 2 : 3)
        .shadow(color: Color.black.opacity(0.18), radius: compact ? 4 : 7, x: 2, y: compact ? 2 : 4)
    }

    @ViewBuilder
    private var coverSurface: some View {
        if let coverURL, !coverURL.isEmpty {
            CachedCoverImage(urlString: coverURL) {
                clothFallback
            }
        } else {
            clothFallback
        }
    }

    private var clothFallback: some View {
        let style = clothColors(for: title)
        return ZStack {
            LinearGradient(
                colors: [style.top, style.bottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            VStack(spacing: compact ? 2 : 4) {
                Spacer(minLength: 4)
                Text(title)
                    .font(.bookSerif(size: compact ? 10 : 12.5, weight: .bold))
                    .foregroundStyle(Color(red: 0.97, green: 0.94, blue: 0.89))
                    .multilineTextAlignment(.center)
                    .lineLimit(compact ? 2 : 3)
                    .padding(.horizontal, compact ? 4 : 7)
                if !compact && !author.isEmpty {
                    Text(author)
                        .font(.system(size: 8.5))
                        .foregroundStyle(Color.white.opacity(0.72))
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                }
                Spacer(minLength: 4)
            }
        }
    }

    private func clothColors(for seed: String) -> (top: Color, bottom: Color) {
        let pairs: [(Color, Color)] = [
            (Color(red: 0.20, green: 0.29, blue: 0.40), Color(red: 0.10, green: 0.16, blue: 0.25)),
            (Color(red: 0.17, green: 0.32, blue: 0.29), Color(red: 0.09, green: 0.19, blue: 0.17)),
            (Color(red: 0.48, green: 0.24, blue: 0.19), Color(red: 0.27, green: 0.12, blue: 0.09)),
            (Color(red: 0.30, green: 0.24, blue: 0.40), Color(red: 0.17, green: 0.13, blue: 0.25)),
            (Color(red: 0.36, green: 0.30, blue: 0.21), Color(red: 0.20, green: 0.16, blue: 0.11))
        ]
        var hash = 5381
        for byte in seed.utf8 {
            hash = ((hash << 5) &+ hash) &+ Int(byte)
        }
        return pairs[abs(hash) % pairs.count]
    }
}

/// Shared book card row used by `SourceSearchView` cross-source search results.
struct DiscoverBookRow: View {
    let item: SearchBookResult
    var rankNumber: Int? = nil
    var showSourceBadge: Bool = true
    let palette: AppSkinPalette

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            DiscoverHardcoverThumb(
                title: item.title,
                author: item.author,
                coverURL: item.coverURL,
                badge: rankNumber.map { $0 <= 20 ? "\($0)" : "" },
                palette: palette,
                compact: true
            )
            .frame(width: 56, height: 78)

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .top) {
                    Text(item.title)
                        .font(.bookSerif(size: 16.5, weight: .semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)
                    if showSourceBadge {
                        Spacer(minLength: 6)
                        Text(item.sourceName)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(palette.accent.opacity(0.12), in: Capsule())
                            .lineLimit(1)
                    }
                }

                Text(item.author)
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)

                if !item.intro.isEmpty {
                    Text(item.intro)
                        .font(.caption)
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(2)
                }

                if let latest = item.latestChapter, !latest.isEmpty {
                    Text("最新：\(latest)")
                        .font(.caption2)
                        .foregroundStyle(palette.inkSecondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(14)
        .studyCard(palette)
    }
}
