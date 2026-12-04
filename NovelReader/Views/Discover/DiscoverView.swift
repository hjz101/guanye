import SwiftData
import SwiftUI

/// Dedicated "发现" tab focused on book-source ranking lists & curated explore categories (`exploreUrl`).
struct DiscoverView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(CustomAPIConfigStore.self) private var apiConfig
    @Environment(ThemeManager.self) private var themeManager
    @Query(filter: #Predicate<BookSourceRecord> { $0.enabled })
    private var enabledBookSources: [BookSourceRecord]

    @State private var selectedSourceURL: String?
    @State private var kinds: [LegadoExploreKind] = []
    @State private var selectedKind: LegadoExploreKind?
    @State private var books: [SearchBookResult] = []
    @State private var currentPage = 1
    @State private var isLoadingKinds = false
    @State private var isLoadingBooks = false
    @State private var errorMessage: String?

    @State private var fallbackBooks: [SearchBookResult] = []
    @State private var isLoadingFallback = false

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var exploreSources: [LegadoBookSource] {
        enabledBookSources
            .compactMap(\.parsedSource)
            .filter { !($0.exploreUrl?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) }
    }

    private var activeSource: LegadoBookSource? {
        if let selectedSourceURL,
           let matched = exploreSources.first(where: { $0.bookSourceUrl == selectedSourceURL }) {
            return matched
        }
        return exploreSources.first
    }

    var body: some View {
        NavigationStack {
            ZStack {
                StudyCanvasBackgroundView(palette: palette).ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        headerSection

                        if let source = activeSource {
                            // 1. Source Switcher Strip
                            sourceSwitcherStrip(active: source)

                            // 2. Active Source Explore Categories & Rankings
                            activeSourceExploreContent(for: source)
                        } else {
                            // Graceful fallback when no exploreUrl-capable source is imported yet
                            noExploreSourcesFallback
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    .padding(.bottom, 32)
                }
                .refreshable {
                    if let source = activeSource {
                        if let kind = selectedKind {
                            currentPage = 1
                            await loadBooks(for: kind, from: source, page: 1, append: false)
                        } else {
                            await loadKinds(for: source)
                        }
                    } else {
                        await loadFallbackCatalog()
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .task(id: activeSource?.bookSourceUrl) {
                if let source = activeSource {
                    selectedSourceURL = source.bookSourceUrl
                    await loadKinds(for: source)
                } else {
                    await loadFallbackCatalog()
                }
            }
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(alignment: .bottom) {
            StudyPageHeader(
                subtitle: exploreSources.isEmpty ? "案头精选与书源榜单" : "书源发现榜单 · \(exploreSources.count) 个榜单源",
                title: "发现",
                palette: palette
            )

            Spacer()

            NavigationLink {
                BookSourceManagerView()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.caption.weight(.semibold))
                    Text("管理书源")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(palette.accent)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .studyCard(palette, cornerRadius: 999)
            }
            .buttonStyle(.plain)
            .padding(.bottom, 4)
        }
    }

    // MARK: - Source Switcher & Inline Explore Rankings

    private func sourceSwitcherStrip(active: LegadoBookSource) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(exploreSources, id: \.bookSourceUrl) { src in
                    let isSelected = (src.bookSourceUrl == active.bookSourceUrl)
                    Button {
                        guard selectedSourceURL != src.bookSourceUrl else { return }
                        selectedSourceURL = src.bookSourceUrl
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: isSelected ? "flame.fill" : "flame")
                                .font(.caption2)
                            Text(src.bookSourceName)
                                .font(.caption.weight(isSelected ? .semibold : .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(isSelected ? palette.primaryButtonFg : palette.inkPrimary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(
                            isSelected ? palette.primaryButtonBg : palette.cardSurface,
                            in: Capsule()
                        )
                        .overlay(
                            Capsule().strokeBorder(isSelected ? .clear : palette.cardBorder, lineWidth: 0.8)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private func activeSourceExploreContent(for source: LegadoBookSource) -> some View {
        if isLoadingKinds {
            HStack(spacing: 10) {
                ProgressView()
                Text("正在加载「\(source.bookSourceName)」榜单分类...")
                    .font(.subheadline)
                    .foregroundStyle(palette.inkSecondary)
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .studyCard(palette)
        } else if kinds.isEmpty {
            VStack(spacing: 10) {
                Text("「\(source.bookSourceName)」暂无可用发现分类")
                    .font(.bookSerif(size: 16.5, weight: .semibold))
                    .foregroundStyle(palette.inkPrimary)
                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(palette.accent)
                        .multilineTextAlignment(.center)
                }
                Button("重新拉取") {
                    Task { await loadKinds(for: source) }
                }
                .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
            }
            .frame(maxWidth: .infinity)
            .padding(24)
            .studyCard(palette)
        } else {
            // Ranking / Category Chips Strip
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(kinds.filter { !$0.isHeader }) { kind in
                        let isSelected = (selectedKind?.id == kind.id)
                        Button {
                            selectedKind = kind
                            currentPage = 1
                            Task { await loadBooks(for: kind, from: source, page: 1, append: false) }
                        } label: {
                            Text(kind.title)
                                .font(.caption.weight(isSelected ? .semibold : .regular))
                                .foregroundStyle(isSelected ? palette.accent : palette.inkSecondary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(
                                    isSelected ? palette.accent.opacity(0.13) : palette.cardSurface,
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule().strokeBorder(
                                        isSelected ? palette.accent : palette.cardBorder,
                                        lineWidth: isSelected ? 1.2 : 0.7
                                    )
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if isLoadingBooks && books.isEmpty {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("正在拉取榜单书籍...")
                        .font(.subheadline)
                        .foregroundStyle(palette.inkSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(28)
                .studyCard(palette)
            } else if let errorMessage, books.isEmpty {
                VStack(spacing: 10) {
                    Text(errorMessage)
                        .font(.subheadline)
                        .foregroundStyle(palette.accent)
                        .multilineTextAlignment(.center)
                    if let selectedKind {
                        Button("重试") {
                            Task { await loadBooks(for: selectedKind, from: source, page: 1, append: false) }
                        }
                        .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(24)
                .studyCard(palette)
            } else if books.isEmpty {
                VStack(spacing: 8) {
                    Text("该分类暂时没有返回书籍")
                        .font(.subheadline)
                        .foregroundStyle(palette.inkSecondary)
                    Text("可切换上方其他榜单标签或右上角切换书源。")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
                .frame(maxWidth: .infinity)
                .padding(24)
                .studyCard(palette)
            } else {
                LazyVStack(spacing: 12) {
                    ForEach(Array(books.enumerated()), id: \.element.id) { idx, item in
                        NavigationLink {
                            BookDetailView(result: item)
                        } label: {
                            DiscoverBookRow(item: item, rankNumber: idx + 1, palette: palette)
                        }
                        .buttonStyle(.plain)
                    }

                    if let selectedKind {
                        Button {
                            currentPage += 1
                            Task { await loadBooks(for: selectedKind, from: source, page: currentPage, append: true) }
                        } label: {
                            HStack(spacing: 8) {
                                if isLoadingBooks { ProgressView() }
                                Text(isLoadingBooks ? "加载中..." : "加载下一页（第 \(currentPage + 1) 页）")
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                        .disabled(isLoadingBooks)
                        .padding(.top, 4)
                    }
                }
            }
        }
    }

    // MARK: - Fallback When No Explore Sources Are Enabled

    private var noExploreSourcesFallback: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "flame.fill")
                        .foregroundStyle(palette.accent)
                    Text("尚未启用带发现榜单的书源")
                        .font(.bookSerif(size: 17, weight: .bold))
                        .foregroundStyle(palette.inkPrimary)
                }

                Text("导入包含发现页规则（exploreUrl）的阅读 3.0 书源后，这里会自动展示各大站点的分类榜单与热推；若书源仅支持搜书，可点击底部最右侧的「搜索」按钮直接检索。")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .lineSpacing(3.5)

                NavigationLink {
                    BookSourceManagerView()
                } label: {
                    Label("前往书源管理导入书源", systemImage: "plus.circle.fill")
                }
                .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .studyCard(palette)

            if !fallbackBooks.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text(apiConfig.useMockMode ? "案头示例推荐" : "自有书库推荐")
                        .font(.bookSerif(size: 17, weight: .semibold))
                        .foregroundStyle(palette.inkSecondary)
                        .padding(.leading, 4)

                    ForEach(Array(fallbackBooks.enumerated()), id: \.element.id) { idx, item in
                        NavigationLink {
                            BookDetailView(result: item)
                        } label: {
                            DiscoverBookRow(item: item, rankNumber: idx + 1, palette: palette)
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else if isLoadingFallback {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("正在载入推荐书单...")
                        .font(.subheadline)
                        .foregroundStyle(palette.inkSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(20)
                .studyCard(palette)
            }
        }
    }

    // MARK: - Data Loading

    private func loadKinds(for source: LegadoBookSource) async {
        isLoadingKinds = true
        errorMessage = nil
        kinds = []
        books = []
        selectedKind = nil
        currentPage = 1
        defer { isLoadingKinds = false }

        do {
            let loaded = try await LegadoProvider(source: source).fetchExploreKinds()
            kinds = loaded
            if let firstActionable = loaded.first(where: { !$0.isHeader && !$0.url.contains("startBrowser") }) {
                selectedKind = firstActionable
                await loadBooks(for: firstActionable, from: source, page: 1, append: false)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadBooks(for kind: LegadoExploreKind, from source: LegadoBookSource, page: Int, append: Bool) async {
        isLoadingBooks = true
        errorMessage = nil
        defer { isLoadingBooks = false }

        do {
            let fetched = try await LegadoProvider(source: source).explore(urlSpec: kind.url, page: page)
            if append {
                let existingIDs = Set(books.map(\.id))
                books.append(contentsOf: fetched.filter { !existingIDs.contains($0.id) })
            } else {
                books = fetched
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadFallbackCatalog() async {
        guard apiConfig.isEnabled else {
            fallbackBooks = []
            return
        }
        isLoadingFallback = true
        defer { isLoadingFallback = false }
        let provider = CustomAPIProvider(config: apiConfig.snapshot)
        fallbackBooks = (try? await provider.search(keyword: "")) ?? []
    }
}

/// Shared book card row used by both `DiscoverView` rankings and `SourceSearchView` search results.
struct DiscoverBookRow: View {
    let item: SearchBookResult
    var rankNumber: Int? = nil
    let palette: AppSkinPalette

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack(alignment: .topLeading) {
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

                if let rankNumber, rankNumber <= 20 {
                    Text("\(rankNumber)")
                        .font(.system(size: 10, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(
                            rankNumber <= 3 ? palette.accent : Color.black.opacity(0.65),
                            in: UnevenRoundedRectangle(
                                topLeadingRadius: 8,
                                bottomLeadingRadius: 0,
                                bottomTrailingRadius: 7,
                                topTrailingRadius: 0
                            )
                        )
                }
            }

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
