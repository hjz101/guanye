import SwiftData
import SwiftUI

struct DiscoverView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(CustomAPIConfigStore.self) private var apiConfig
    @Environment(ThemeManager.self) private var themeManager
    @Query(filter: #Predicate<BookSourceRecord> { $0.enabled })
    private var enabledBookSources: [BookSourceRecord]

    @State private var searchText = ""
    @State private var results: [SearchBookResult] = []
    @State private var isSearching = false
    @State private var statusMessage: String?

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                StudyCanvasBackgroundView(palette: palette).ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        headerSection
                        searchBarCard
                        sourceStatusStrip
                        exploreSourcesSection

                        if !results.isEmpty {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("检索结果（\(results.count)）")
                                    .font(.bookSerif(size: 17, weight: .semibold))
                                    .foregroundStyle(palette.inkSecondary)

                                ForEach(results) { item in
                                    NavigationLink {
                                        BookDetailView(result: item)
                                    } label: {
                                        searchResultCard(item)
                                    }
                                    .buttonStyle(.plain)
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
                            .padding(28)
                            .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(palette.cardBorder, lineWidth: 0.8))
                        } else {
                            quickStartCard
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    .padding(.bottom, 32)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .overlay {
                if isSearching {
                    ProgressView("正在聚合检索...")
                        .padding(20)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
        }
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("多源聚合检索")
                .font(.caption)
                .foregroundStyle(palette.inkMuted)
            Text("发现")
                .font(.bookSerif(size: 32, weight: .bold))
                .foregroundStyle(palette.inkPrimary)
        }
    }

    private var searchBarCard: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(palette.inkMuted)

            TextField("输入书名、作者或快捷词（如 书名@来源）", text: $searchText)
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .foregroundStyle(palette.inkPrimary)
                .onSubmit {
                    Task { await performSearch(keyword: searchText) }
                }

            if !searchText.isEmpty {
                Button { searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(palette.inkMuted)
                }
            }

            Button("搜索") {
                Task { await performSearch(keyword: searchText) }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(palette.primaryButtonFg)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(palette.primaryButtonBg, in: Capsule())
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(palette.cardSurface)
                .shadow(
                    color: palette.usesHardShadow ? palette.shelfShadow : palette.shelfShadow.opacity(0.6),
                    radius: palette.usesHardShadow ? 0 : 8,
                    x: palette.usesHardShadow ? 2.5 : 0,
                    y: palette.usesHardShadow ? 2.5 : 4
                )
        }
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(palette.cardBorder, lineWidth: palette.cardBorderWidth))
    }

    private var sourceStatusStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                statusPill(
                    title: apiConfig.useMockMode ? "自有 API · Mock" : "自有 API",
                    active: apiConfig.isEnabled
                )
                statusPill(
                    title: "书源 3.0 · \(enabledBookSources.count) 启用",
                    active: !enabledBookSources.isEmpty
                )
            }
        }
    }

    private func statusPill(title: String, active: Bool) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(active ? Color.green : palette.inkMuted)
                .frame(width: 7, height: 7)
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(palette.inkSecondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(palette.cardSurface, in: Capsule())
        .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: 0.8))
    }

    @ViewBuilder
    private var exploreSourcesSection: some View {
        let exploreCapable = enabledBookSources.compactMap(\.parsedSource).filter {
            !($0.exploreUrl?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        }
        if !exploreCapable.isEmpty && results.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("书源发现榜单")
                    .font(.bookSerif(size: 17, weight: .semibold))
                    .foregroundStyle(palette.inkSecondary)

                ForEach(exploreCapable, id: \.bookSourceUrl) { src in
                    NavigationLink {
                        SourceExploreView(source: src)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "flame.fill")
                                .font(.system(size: 15))
                                .foregroundStyle(palette.accent)
                                .frame(width: 34, height: 34)
                                .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                            VStack(alignment: .leading, spacing: 2) {
                                Text(src.bookSourceName)
                                    .font(.bookSerif(size: 15.5, weight: .semibold))
                                    .foregroundStyle(palette.inkPrimary)
                                    .lineLimit(1)
                                Text("点击逛分类榜单与热门推荐")
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(palette.inkMuted)
                        }
                        .padding(14)
                        .studyCard(palette, cornerRadius: 18)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var quickStartCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(apiConfig.useMockMode ? "案头推荐 · 示例书库已就绪" : "已连接自定义书库")
                .font(.bookSerif(size: 18, weight: .semibold))
                .foregroundStyle(palette.inkPrimary)

            Text("你可以直接输入书名聚合搜索，或点击下方按钮浏览内置示例书库，体验详情、入架与仿真阅读。")
                .font(.subheadline)
                .foregroundStyle(palette.inkSecondary)

            Button {
                Task { await performSearch(keyword: "") }
            } label: {
                Label("浏览示例书库", systemImage: "sparkles")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.primaryButtonFg)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 11)
                    .background(palette.primaryButtonBg, in: Capsule())
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(palette.cardBorder, lineWidth: 0.9))
    }

    private func searchResultCard(_ item: SearchBookResult) -> some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(red: 0.25, green: 0.34, blue: 0.45), Color(red: 0.14, green: 0.20, blue: 0.29)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                if let cover = item.coverURL, let url = URL(string: cover) {
                    AsyncImage(url: url) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                        } else {
                            Text(String(item.title.prefix(1)))
                                .font(.bookSerif(size: 20, weight: .bold))
                                .foregroundStyle(.white.opacity(0.9))
                        }
                    }
                } else {
                    Text(String(item.title.prefix(1)))
                        .font(.bookSerif(size: 20, weight: .bold))
                        .foregroundStyle(.white.opacity(0.9))
                }
            }
            .frame(width: 56, height: 78)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .top) {
                    Text(item.title)
                        .font(.bookSerif(size: 16.5, weight: .semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Text(item.sourceName)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(palette.accent.opacity(0.12), in: Capsule())
                }

                Text(item.author)
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)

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
        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(palette.cardBorder, lineWidth: 0.8))
    }

    private func performSearch(keyword: String) async {
        isSearching = true
        statusMessage = nil
        defer { isSearching = false }

        var aggregated: [SearchBookResult] = []
        var errors: [String] = []

        if apiConfig.isEnabled {
            let provider = CustomAPIProvider(config: apiConfig.snapshot)
            do {
                let apiResults = try await provider.search(keyword: keyword)
                aggregated.append(contentsOf: apiResults)
            } catch {
                errors.append("自有 API：\(error.localizedDescription)")
            }
        }

        let trimmedKey = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedKey.isEmpty {
            let parsedSources = enabledBookSources.compactMap(\.parsedSource)
            await withTaskGroup(of: (String, Result<[SearchBookResult], Error>).self) { group in
                for source in parsedSources {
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

        results = aggregated
        if aggregated.isEmpty {
            statusMessage = errors.isEmpty ? "没有找到匹配的书籍" : errors.joined(separator: "\n")
        }
    }
}
