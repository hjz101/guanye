import SwiftUI

/// Cinema Workspace Tab 2: 「影视排行」 (mirrors DiscoverView).
/// Aggregates Douban Rankings, TMDB Rankings, and all enabled JS catalog plugins (`loadList` modules).
struct CinemaDiscoverView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    @State private var store = CinemaStore.shared
    @State private var activeChannel: DiscoverChannel = .douban
    @State private var selectedDoubanCategory: DoubanRankingCategory = .movieShowing
    @State private var selectedTMDBCategory: TMDBRankingCategory = .trendingWeek
    @State private var selectedPluginModuleIndex: Int = 0
    @State private var selectedPluginParamValue: String = ""

    @State private var items: [CinemaItem] = []
    @State private var currentPage: Int = 1
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?
    @State private var showPluginManager = false

    private enum DiscoverChannel: Hashable, Identifiable {
        case douban
        case tmdb
        case jsPlugin(String)

        var id: String {
            switch self {
            case .douban: return "douban"
            case .tmdb: return "tmdb"
            case .jsPlugin(let pid): return "plugin:\(pid)"
            }
        }
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var activePlugin: CinemaPluginRecord? {
        guard case .jsPlugin(let pid) = activeChannel else { return nil }
        return store.plugin(for: pid)
    }

    private var activePluginModule: CinemaPluginModule? {
        guard let plugin = activePlugin, !plugin.listModules.isEmpty else { return nil }
        let safeIdx = min(max(0, selectedPluginModuleIndex), plugin.listModules.count - 1)
        return plugin.listModules[safeIdx]
    }

    private var loadTriggerID: String {
        "\(activeChannel.id)|\(selectedDoubanCategory.rawValue)|\(selectedTMDBCategory.rawValue)|\(selectedPluginModuleIndex)|\(selectedPluginParamValue)|\(store.tmdbAPIKey.count)"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    headerBar
                    channelSelectorBar
                    subCategoryBar
                    contentGrid
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 104)
            }
            .refreshable {
                await loadFirstPage()
            }
            .trackDockScrollCollapse()
            .groupedStudyCanvas(palette)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: CinemaItem.self) { item in
                CinemaDetailView(item: item)
            }
            .sheet(isPresented: $showPluginManager) {
                NavigationStack {
                    CinemaPluginManagerView()
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("完成") { showPluginManager = false }
                            }
                        }
                }
            }
            .task(id: loadTriggerID) {
                await loadFirstPage()
            }
        }
    }

    // MARK: - Header & Channel Selector

    private var headerBar: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("影视排行")
                    .font(.appTitle(size: 30, weight: .bold, palette: palette))
                    .foregroundStyle(palette.inkPrimary)
                Text("聚合豆瓣榜单、TMDB 与 JS 影视片源")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            }

            Spacer()

            Button {
                showPluginManager = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .frame(width: 38, height: 38)
                    .liquidGlassSurface(palette, in: Circle(), interactive: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("管理 JS 影视源")
        }
        .padding(.top, 4)
    }

    private var channelSelectorBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                channelPill(channel: .douban, title: "豆瓣榜", icon: "sparkles")
                channelPill(channel: .tmdb, title: "TMDB", icon: "globe.asia.australia")

                ForEach(store.enabledCatalogPlugins) { plugin in
                    channelPill(channel: .jsPlugin(plugin.id), title: plugin.name, icon: "puzzlepiece.extension")
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func channelPill(channel: DiscoverChannel, title: String, icon: String) -> some View {
        let selected = activeChannel == channel
        return Button {
            withAnimation(AppMotion.snappy) {
                activeChannel = channel
                selectedPluginModuleIndex = 0
                selectedPluginParamValue = ""
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                Text(title)
                    .font(.subheadline.weight(selected ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
            .padding(.horizontal, 14)
            .frame(minHeight: 38)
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

    // MARK: - Sub-Category Bar

    @ViewBuilder
    private var subCategoryBar: some View {
        switch activeChannel {
        case .douban:
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(DoubanRankingCategory.allCases) { cat in
                        subPill(title: cat.title, selected: selectedDoubanCategory == cat) {
                            selectedDoubanCategory = cat
                        }
                    }
                }
            }
        case .tmdb:
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(TMDBRankingCategory.allCases) { cat in
                        subPill(title: cat.title, selected: selectedTMDBCategory == cat) {
                            selectedTMDBCategory = cat
                        }
                    }
                }
            }
        case .jsPlugin:
            if let plugin = activePlugin {
                VStack(alignment: .leading, spacing: 8) {
                    if plugin.listModules.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(Array(plugin.listModules.enumerated()), id: \.element.id) { idx, mod in
                                    subPill(title: mod.title, selected: selectedPluginModuleIndex == idx) {
                                        selectedPluginModuleIndex = idx
                                        selectedPluginParamValue = ""
                                    }
                                }
                            }
                        }
                    }
                    if let mod = activePluginModule,
                       let enumParam = mod.params.first(where: { !$0.options.isEmpty }) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(enumParam.options) { opt in
                                    let currentVal = selectedPluginParamValue.isEmpty ? enumParam.value : selectedPluginParamValue
                                    subPill(title: opt.title, selected: currentVal == opt.value) {
                                        selectedPluginParamValue = opt.value
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func subPill(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(AppMotion.snappy) { action() }
        } label: {
            Text(title)
                .font(.caption.weight(selected ? .semibold : .medium))
                .foregroundStyle(selected ? palette.accent : palette.inkSecondary)
                .padding(.horizontal, 12)
                .frame(minHeight: 32)
                .background(
                    selected ? palette.accent.opacity(0.14) : palette.cardElevated,
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Content Grid

    @ViewBuilder
    private var contentGrid: some View {
        if isLoading && items.isEmpty {
            VStack(spacing: 12) {
                ProgressView()
                Text("正在加载榜单…")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 64)
        } else if let errorMessage, items.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: activeChannel == .tmdb ? "key.fill" : "exclamationmark.triangle")
                    .font(.system(size: 30))
                    .foregroundStyle(palette.accent)
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(palette.inkSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                Button("重试加载") {
                    Task { await loadFirstPage() }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.primaryButtonFg)
                .padding(.horizontal, 18)
                .frame(minHeight: 40)
                .background(palette.primaryButtonBg, in: Capsule())
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
            .groupedStudyCard(palette)
        } else if items.isEmpty {
            Text("当前分类暂无数据")
                .font(.footnote)
                .foregroundStyle(palette.inkSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 48)
        } else {
            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                spacing: 16
            ) {
                ForEach(items) { item in
                    NavigationLink(value: item) {
                        CinemaPosterCard(item: item, palette: palette)
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.96))
                }
            }

            Button {
                Task { await loadNextPage() }
            } label: {
                HStack(spacing: 8) {
                    if isLoadingMore {
                        ProgressView().scaleEffect(0.8)
                    }
                    Text(isLoadingMore ? "加载中…" : "加载更多")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .groupedStudyCard(palette)
            }
            .buttonStyle(.plain)
            .disabled(isLoadingMore)
            .padding(.top, 6)
        }
    }

    // MARK: - Loading Logic

    private func loadFirstPage() async {
        isLoading = true
        errorMessage = nil
        currentPage = 1
        do {
            items = try await fetchPage(1)
        } catch {
            items = []
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func loadNextPage() async {
        guard !isLoadingMore else { return }
        isLoadingMore = true
        let nextPage = currentPage + 1
        do {
            let more = try await fetchPage(nextPage)
            var seen = Set(items.map(\.id))
            let unique = more.filter { seen.insert($0.id).inserted }
            if !unique.isEmpty {
                items.append(contentsOf: unique)
                currentPage = nextPage
            }
        } catch {
            // Keep existing items on pagination error
        }
        isLoadingMore = false
    }

    private func fetchPage(_ page: Int) async throws -> [CinemaItem] {
        switch activeChannel {
        case .douban:
            return try await CinemaRankingService.shared.fetchDoubanRanking(
                category: selectedDoubanCategory,
                page: page
            )
        case .tmdb:
            return try await CinemaRankingService.shared.fetchTMDBRanking(
                category: selectedTMDBCategory,
                page: page,
                config: store.tmdbConfig
            )
        case .jsPlugin:
            guard let plugin = activePlugin, let mod = activePluginModule else {
                return []
            }
            var params: [String: String] = [:]
            for p in mod.params {
                if !p.options.isEmpty && !selectedPluginParamValue.isEmpty {
                    params[p.name] = selectedPluginParamValue
                } else if !p.value.isEmpty {
                    params[p.name] = p.value
                }
            }
            return try await ForwardWidgetRuntime.shared.loadList(
                plugin: plugin,
                functionName: mod.functionName,
                params: params,
                page: page
            )
        }
    }
}
