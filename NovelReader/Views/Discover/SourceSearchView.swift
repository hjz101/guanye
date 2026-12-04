import SwiftData
import SwiftUI

/// Dedicated book-source search canvas driven directly by the expanded bottom search bar
/// in `MainTabView`'s 3+1 morphing dock.
struct SourceSearchView: View {
    private enum HistoryKey {
        static let recentQueries = "search.recentQueries"
    }

    private enum SearchScope: Hashable {
        case all
        case customAPI
        case legadoSource(String) // bookSourceUrl
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(CustomAPIConfigStore.self) private var apiConfig
    @Environment(ThemeManager.self) private var themeManager
    @Query(filter: #Predicate<BookSourceRecord> { $0.enabled })
    private var enabledBookSources: [BookSourceRecord]

    @Binding var searchText: String
    let submitToken: UUID

    @State private var scope: SearchScope = .all
    @State private var results: [SearchBookResult] = []
    @State private var isSearching = false
    @State private var statusMessage: String?
    @State private var recentQueries: [String] = []
    @State private var activeSearchTask: Task<Void, Never>?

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
                            subtitle: "底部直接输入 · 支持全部并发或单源定向检索",
                            title: "搜索书源",
                            palette: palette
                        )

                        // Source Scope Filter Capsules
                        sourceScopeStrip

                        if isSearching {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text("正在从\(currentScopeLabel)检索...")
                                    .font(.subheadline)
                                    .foregroundStyle(palette.inkSecondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(18)
                            .studyCard(palette)
                        }

                        if !results.isEmpty {
                            VStack(alignment: .leading, spacing: 12) {
                                HStack {
                                    Text("检索结果（\(results.count)）")
                                        .font(.bookSerif(size: 17, weight: .semibold))
                                        .foregroundStyle(palette.inkSecondary)
                                    Spacer()
                                    Button("清空结果") {
                                        results = []
                                        statusMessage = nil
                                    }
                                    .font(.caption)
                                    .foregroundStyle(palette.accent)
                                }
                                .padding(.horizontal, 2)

                                LazyVStack(spacing: 12) {
                                    ForEach(results) { item in
                                        NavigationLink {
                                            BookDetailView(result: item)
                                        } label: {
                                            DiscoverBookRow(item: item, palette: palette)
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
                        } else {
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

    // MARK: - Source Scope Filter

    private var currentScopeLabel: String {
        switch scope {
        case .all:
            return "全部已启用书源"
        case .customAPI:
            return apiConfig.useMockMode ? "内置示例书库" : "自有 API"
        case .legadoSource(let url):
            return parsedSources.first(where: { $0.bookSourceUrl == url })?.bookSourceName ?? "指定书源"
        }
    }

    private var sourceScopeStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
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

            Text("当前共 \(totalActiveSourcesCount) 个可用源（\(parsedSources.count) 个阅读 3.0 书源\(apiConfig.isEnabled ? " + 自有 API" : "")）。在下方搜索框输入书名或作者即可直接检索，也可点选上方单书源定向搜索。")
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

    // MARK: - Search Execution & History

    private func triggerSearch(keyword: String) {
        activeSearchTask?.cancel()
        activeSearchTask = Task {
            await performSearch(keyword: keyword)
        }
    }

    private func performSearch(keyword: String) async {
        let trimmedKey = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedKey.isEmpty {
            recordQuery(trimmedKey)
        }

        isSearching = true
        statusMessage = nil
        defer { isSearching = false }

        var aggregated: [SearchBookResult] = []
        var errors: [String] = []

        let shouldSearchAPI: Bool = {
            guard apiConfig.isEnabled else { return false }
            switch scope {
            case .all, .customAPI: return true
            case .legadoSource: return false
            }
        }()

        if shouldSearchAPI {
            let provider = CustomAPIProvider(config: apiConfig.snapshot)
            do {
                let apiResults = try await provider.search(keyword: trimmedKey)
                aggregated.append(contentsOf: apiResults)
            } catch {
                errors.append("自有 API：\(error.localizedDescription)")
            }
        }

        let targetLegadoSources: [LegadoBookSource] = {
            switch scope {
            case .all: return parsedSources
            case .customAPI: return []
            case .legadoSource(let url): return parsedSources.filter { $0.bookSourceUrl == url }
            }
        }()

        if !trimmedKey.isEmpty && !targetLegadoSources.isEmpty {
            await withTaskGroup(of: (String, Result<[SearchBookResult], Error>).self) { group in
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
                for await (name, outcome) in group {
                    switch outcome {
                    case .success(let items):
                        aggregated.append(contentsOf: items)
                    case .failure(let err):
                        errors.append("\(name)：\(err.localizedDescription)")
                    }
                }
            }
        }

        guard !Task.isCancelled else { return }
        results = aggregated
        if aggregated.isEmpty {
            if trimmedKey.isEmpty && !shouldSearchAPI {
                statusMessage = "请在下方搜索框输入书名或作者关键词"
            } else {
                statusMessage = errors.isEmpty ? "没有找到匹配「\(trimmedKey)」的书籍" : errors.joined(separator: "\n")
            }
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
