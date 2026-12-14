import SwiftUI

/// Cinema Workspace Tab 1: 「影院」 (mirrors BookshelfView).
/// Shows Continue Watching horizontal hero cards + Favorited / Bookmarked films & series grid.
struct CinemaShelfView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    @State private var store = CinemaStore.shared
    @State private var workspace = AppWorkspaceStore.shared
    @State private var selectedFilter: MediaFilter = .all
    @State private var showPluginManager = false

    private enum MediaFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case movie = "电影"
        case tv = "剧集"
        case anime = "动漫"
        case variety = "综艺"

        var id: String { rawValue }

        func matches(_ type: CinemaMediaType) -> Bool {
            switch self {
            case .all: return true
            case .movie: return type == .movie
            case .tv: return type == .tv || type == .shortDrama
            case .anime: return type == .anime
            case .variety: return type == .variety
            }
        }
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var filteredFavorites: [CinemaLibraryEntry] {
        store.favoritedEntries.filter { selectedFilter.matches($0.item.mediaType) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    headerBar

                    if !store.continueWatchingEntries.isEmpty {
                        continueWatchingSection
                    }

                    favoritesSection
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
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("影院")
                    .font(.appTitle(size: 30, weight: .bold, palette: palette))
                    .foregroundStyle(palette.inkPrimary)
                Text("长按底部「影院」可随时切回书架")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            }

            Spacer()

            Button {
                showPluginManager = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "puzzlepiece.extension")
                        .font(.system(size: 13, weight: .semibold))
                    Text("\(store.enabledPlugins.count) 源")
                        .font(.caption.weight(.semibold).monospacedDigit())
                }
                .foregroundStyle(palette.inkPrimary)
                .padding(.horizontal, 12)
                .frame(minHeight: 36)
                .liquidGlassSurface(palette, in: Capsule(), interactive: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("管理 JS 影视插件")
        }
        .padding(.top, 4)
    }

    // MARK: - Continue Watching

    private var continueWatchingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("继续观看")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text("\(store.continueWatchingEntries.count) 部")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(palette.inkMuted)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(store.continueWatchingEntries.prefix(10)) { entry in
                        NavigationLink(value: entry.item) {
                            continueWatchingCard(entry: entry)
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.97))
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func continueWatchingCard(entry: CinemaLibraryEntry) -> some View {
        HStack(spacing: 10) {
            CinemaPosterImage(
                urlString: entry.item.coverURL,
                title: entry.item.title,
                palette: palette,
                cornerRadius: 10
            )
            .frame(width: 58, height: 84)

            VStack(alignment: .leading, spacing: 5) {
                Text(entry.item.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(1)

                Text(entry.lastEpisodeTitle ?? "第 \(entry.lastEpisodeIndex + 1) 集")
                    .font(.caption2)
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)

                Spacer(minLength: 2)

                VStack(alignment: .leading, spacing: 4) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(palette.inkPrimary.opacity(0.1))
                            Capsule()
                                .fill(palette.accent)
                                .frame(width: max(6, geo.size.width * entry.progressRatio))
                        }
                    }
                    .frame(height: 4)

                    Text("已看 \(VideoPlayerView.formatClock(entry.lastPositionSeconds))")
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(palette.inkMuted)
                }
            }
            .frame(width: 138, alignment: .leading)
        }
        .padding(10)
        .groupedStudyCard(palette)
        .contextMenu {
            Button(role: .destructive) {
                store.removeFromLibrary(itemID: entry.id)
            } label: {
                Label("移出观看记录", systemImage: "trash")
            }
        }
    }

    // MARK: - Favorites Grid

    private var favoritesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("我的片单")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text("\(filteredFavorites.count) 部")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(palette.inkMuted)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(MediaFilter.allCases) { filter in
                        let selected = selectedFilter == filter
                        Button {
                            withAnimation(AppMotion.snappy) {
                                selectedFilter = filter
                            }
                        } label: {
                            Text(filter.rawValue)
                                .font(.caption.weight(selected ? .semibold : .medium))
                                .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                                .padding(.horizontal, 13)
                                .frame(minHeight: 34)
                                .background(
                                    selected ? palette.primaryButtonBg : palette.cardElevated,
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if filteredFavorites.isEmpty {
                emptyShelfCard
            } else {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                    spacing: 16
                ) {
                    ForEach(filteredFavorites) { entry in
                        NavigationLink(value: entry.item) {
                            CinemaPosterCard(item: entry.item, palette: palette, showSourceBadge: true)
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.96))
                        .contextMenu {
                            Button(role: .destructive) {
                                store.toggleFavorite(for: entry.item)
                            } label: {
                                Label("移出片单", systemImage: "bookmark.slash")
                            }
                        }
                    }
                }
            }
        }
    }

    private var emptyShelfCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "film.stack")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(palette.inkMuted)
            Text(store.plugins.isEmpty ? "影院还没有影视片单与 JS 插件" : "片单还是空的")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)
            Text("去「排行」浏览豆瓣、TMDB 与 JS 聚合片源，点「加入影院」即可追剧收藏。")
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)

            if store.plugins.isEmpty {
                Button {
                    showPluginManager = true
                } label: {
                    Label("导入 JS 影视插件", systemImage: "plus.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .padding(.horizontal, 18)
                        .frame(minHeight: 42)
                        .background(palette.primaryButtonBg, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .groupedStudyCard(palette)
    }
}
