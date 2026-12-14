import SwiftUI

/// Cinema Workspace Search Tab (floating circular search orb in Cinema mode).
/// Concurrently searches enabled JS catalog plugins + TMDB, plus allows direct stream lookup
/// for stream-only JS plugins (like 大师兄(rex).js) by title.
struct CinemaSearchView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    @Binding var searchText: String
    let focusToken: UUID

    @State private var store = CinemaStore.shared
    @State private var results: [CinemaItem] = []
    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var searchSummary: String = ""
    @State private var searchDiagnostics: [String] = []
    @State private var directResolveItem: CinemaItem?
    @FocusState private var isInputFocused: Bool

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    headerBar
                    searchInputBar

                    if hasSearched && !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        directStreamBanner
                    }

                    if isSearching {
                        HStack(spacing: 10) {
                            ProgressView().scaleEffect(0.85)
                            Text("正在全源聚合搜片…")
                                .font(.footnote)
                                .foregroundStyle(palette.inkSecondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 36)
                    } else if results.isEmpty && hasSearched {
                        VStack(spacing: 10) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 30))
                                .foregroundStyle(palette.inkMuted)
                            Text(store.enabledSearchPlugins.isEmpty && !store.tmdbConfig.isConfigured ? "尚未启用任何可搜索的影视源" : "未找到匹配的目录结果")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                            Text("你可以直接点击上方的「用纯解析插件直搜播放」，或在插件管理中导入支持搜索的 JS 影视源。")
                                .font(.caption)
                                .foregroundStyle(palette.inkSecondary)
                                .multilineTextAlignment(.center)
                            if !searchDiagnostics.isEmpty {
                                VStack(alignment: .leading, spacing: 4) {
                                    ForEach(searchDiagnostics, id: \.self) { line in
                                        Text("• \(line)")
                                            .font(.caption2)
                                            .foregroundStyle(palette.inkMuted)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(10)
                                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            NavigationLink {
                                CinemaPluginManagerView()
                            } label: {
                                Label("管理 JS 影视插件", systemImage: "puzzlepiece.extension")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.primaryButtonFg)
                                    .padding(.horizontal, 14)
                                    .frame(minHeight: 36)
                                    .background(palette.primaryButtonBg, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 28)
                        .padding(.horizontal, 16)
                        .groupedStudyCard(palette)
                    } else if !results.isEmpty {
                        if !searchSummary.isEmpty {
                            Text(searchSummary)
                                .font(.caption)
                                .foregroundStyle(palette.inkMuted)
                        }
                        LazyVGrid(
                            columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                            spacing: 16
                        ) {
                            ForEach(results) { item in
                                NavigationLink(value: item) {
                                    CinemaPosterCard(item: item, palette: palette, showSourceBadge: true)
                                }
                                .buttonStyle(StudyCardPressStyle(pressedScale: 0.96))
                            }
                        }
                    } else {
                        idleHintCard
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 104)
            }
            .trackDockScrollCollapse()
            .groupedStudyCanvas(palette)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: CinemaItem.self) { item in
                CinemaDetailView(item: item)
            }
            .navigationDestination(item: $directResolveItem) { item in
                CinemaDetailView(item: item)
            }
            .onChange(of: focusToken) { _, _ in
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(150))
                    isInputFocused = true
                }
            }
        }
    }

    private var headerBar: some View {
        Text("全源搜片")
            .font(.appTitle(size: 30, weight: .bold, palette: palette))
            .foregroundStyle(palette.inkPrimary)
            .padding(.top, 4)
    }

    private var searchInputBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkMuted)

            TextField("输入片名、剧名或关键词…", text: $searchText)
                .font(.subheadline)
                .foregroundStyle(palette.inkPrimary)
                .submitLabel(.search)
                .focused($isInputFocused)
                .onSubmit {
                    Task { await executeSearch() }
                }

            if !searchText.isEmpty {
                Button {
                    searchText = ""
                    results = []
                    hasSearched = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(palette.inkMuted)
                }
                .buttonStyle(.plain)
            }

            Button("搜索") {
                isInputFocused = false
                Task { await executeSearch() }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(palette.primaryButtonFg)
            .padding(.horizontal, 12)
            .frame(minHeight: 32)
            .background(palette.primaryButtonBg, in: Capsule())
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 48)
        .liquidGlassSurface(palette, in: Capsule(), interactive: true)
    }

    private var directStreamBanner: some View {
        let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return Button {
            directResolveItem = CinemaItem(
                id: "direct-search:\(keyword)",
                title: keyword,
                mediaType: .tv,
                overview: "通过已启用的纯流解析插件按片名直接匹配播放线路。",
                originSource: .jsPlugin(pluginID: "direct", pluginName: "直搜解析")
            )
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "bolt.horizontal.circle.fill")
                    .font(.title3)
                    .foregroundStyle(palette.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("用纯解析插件直搜「\(keyword)」")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)
                    Text("直接调用 \(store.enabledStreamPlugins.count) 个已启用解析插件匹配播放线路")
                        .font(.caption2)
                        .foregroundStyle(palette.inkSecondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkMuted)
            }
            .padding(12)
            .groupedStudyCard(palette)
        }
        .buttonStyle(.plain)
    }

    private var idleHintCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("聚合搜索范围")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)
            Text("• 已启用 JS 搜索源：\(store.enabledSearchPlugins.count) 个")
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)
            Text("• 已启用纯流解析源：\(store.enabledStreamPlugins.count) 个")
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)
            Text("• TMDB 影视库：\(store.tmdbConfig.isConfigured ? "已连接" : "未配置密钥")")
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .groupedStudyCard(palette)
    }

    private func executeSearch() async {
        let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return }
        isSearching = true
        hasSearched = true
        results = []
        searchDiagnostics = []

        let searchPlugins = store.enabledSearchPlugins
        let tmdbConfig = store.tmdbConfig

        var merged: [CinemaItem] = []
        var diags: [String] = []
        await withTaskGroup(of: (String, [CinemaItem], String?).self) { group in
            for plugin in searchPlugins {
                group.addTask {
                    do {
                        let items = try await ForwardWidgetRuntime.shared.searchVideos(plugin: plugin, keyword: keyword, page: 1)
                        return (plugin.name, items, items.isEmpty ? "无匹配结果" : nil)
                    } catch {
                        return (plugin.name, [], error.localizedDescription)
                    }
                }
            }
            if tmdbConfig.isConfigured {
                group.addTask {
                    do {
                        let items = try await CinemaRankingService.shared.searchTMDB(keyword: keyword, page: 1, config: tmdbConfig)
                        return ("TMDB", items, nil)
                    } catch {
                        return ("TMDB", [], error.localizedDescription)
                    }
                }
            }
            for await (sourceName, partial, err) in group {
                merged.append(contentsOf: partial)
                if let err { diags.append("\(sourceName)：\(err)") }
            }
        }

        var seen = Set<String>()
        results = merged.filter { seen.insert($0.id).inserted }
        searchDiagnostics = diags
        searchSummary = "共搜到 \(results.count) 条影视结果"
        isSearching = false
    }
}
