import SwiftUI

/// Detail page for any movie/TV item (from Douban, TMDB, or a JS plugin):
/// - Loads plugin detail (`loadDetail`) or TMDB season episodes automatically
/// - Concurrently resolves playback streams across all enabled JS plugins (including `type: "stream"` resolvers like 大师兄)
/// - Launches `CinemaPlayerView` with full episode & multi-line context
struct CinemaDetailView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let initialItem: CinemaItem

    @State private var store = CinemaStore.shared
    @State private var item: CinemaItem
    @State private var episodes: [CinemaEpisode] = []
    @State private var selectedSeason: Int = 1
    @State private var totalSeasons: Int = 1
    @State private var selectedEpisodeIndex: Int = 0
    @State private var resolvedStreams: [CinemaStreamOption] = []
    @State private var selectedStreamIndex: Int = 0
    @State private var isLoadingDetail = false
    @State private var isResolvingStreams = false
    @State private var resolveStatusMessage: String?
    @State private var pluginDiagnostics: [String] = []
    @State private var playbackRequest: CinemaPlaybackRequest?

    init(item: CinemaItem) {
        self.initialItem = item
        self._item = State(initialValue: item)
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var savedEntry: CinemaLibraryEntry? {
        store.entry(for: item.id)
    }

    private var isFav: Bool {
        store.isFavorited(item.id)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                heroHeader
                actionButtonsRow
                streamsSection
                if episodes.count > 1 || (item.tmdbID != nil && item.mediaType != .movie) {
                    episodesSection
                }
                if !item.overview.isEmpty {
                    overviewSection
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, 40)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle(item.title)
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock(when: true)
        .fullScreenCover(item: $playbackRequest) { req in
            CinemaPlayerView(request: req) { ep in
                await resolveStreamsForEpisode(ep)
            }
        }
        .task(id: initialItem.id) {
            await bootstrapDetailAndStreams()
        }
    }

    // MARK: - Hero Section

    private var heroHeader: some View {
        HStack(alignment: .top, spacing: 14) {
            CinemaPosterImage(
                urlString: item.coverURL,
                title: item.title,
                palette: palette,
                cornerRadius: 16
            )
            .frame(width: 112, height: 164)

            VStack(alignment: .leading, spacing: 8) {
                Text(item.title)
                    .font(.bookSerif(size: 20, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(2)

                if let orig = item.originalTitle, !orig.isEmpty, orig != item.title {
                    Text(orig)
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                        .lineLimit(1)
                }

                HStack(spacing: 6) {
                    Text(item.originSource.badgeName)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(palette.accent.opacity(0.14), in: Capsule())

                    Text(item.mediaType.displayName)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(palette.inkSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(palette.cardElevated, in: Capsule())

                    if let year = item.year, !year.isEmpty {
                        Text(year)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(palette.inkMuted)
                    }
                }

                if let rating = item.ratingText {
                    HStack(spacing: 4) {
                        Image(systemName: "star.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(palette.accent)
                        Text(rating)
                            .font(.subheadline.weight(.bold).monospacedDigit())
                            .foregroundStyle(palette.inkPrimary)
                        Text("分")
                            .font(.caption)
                            .foregroundStyle(palette.inkMuted)
                    }
                }

                if let entry = savedEntry, entry.hasWatchProgress {
                    Text("上次看到：\(entry.lastEpisodeTitle ?? "第 \(entry.lastEpisodeIndex + 1) 集") · \(VideoPlayerView.formatClock(entry.lastPositionSeconds))")
                        .font(.caption2)
                        .foregroundStyle(palette.accent)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .groupedStudyCard(palette)
    }

    // MARK: - Action Buttons

    private var actionButtonsRow: some View {
        HStack(spacing: 10) {
            Button {
                launchPlayback()
            } label: {
                HStack(spacing: 8) {
                    if isResolvingStreams && resolvedStreams.isEmpty {
                        ProgressView()
                            .tint(palette.primaryButtonFg)
                            .scaleEffect(0.85)
                    } else {
                        Image(systemName: "play.fill")
                            .font(.subheadline.weight(.bold))
                    }
                    Text(savedEntry?.hasWatchProgress == true ? "继续播放" : "立即播放")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(palette.primaryButtonFg)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(palette.primaryButtonBg, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(resolvedStreams.isEmpty)
            .opacity(resolvedStreams.isEmpty ? 0.55 : 1.0)

            Button {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                    store.toggleFavorite(for: item)
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isFav ? "bookmark.fill" : "bookmark")
                        .font(.subheadline.weight(.semibold))
                    Text(isFav ? "已追剧" : "加入影院")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(isFav ? palette.accent : palette.inkPrimary)
                .padding(.horizontal, 16)
                .frame(minHeight: 46)
                .liquidGlassSurface(
                    palette,
                    in: Capsule(),
                    interactive: true,
                    tintOverride: isFav ? palette.accent.opacity(0.14) : nil
                )
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Stream Resolution Section

    private var streamsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("可用播放线路")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Button {
                    Task { await refreshCurrentEpisodeStreams() }
                } label: {
                    HStack(spacing: 4) {
                        if isResolvingStreams {
                            ProgressView().scaleEffect(0.75)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.caption.weight(.semibold))
                        }
                        Text(isResolvingStreams ? "解析中" : "重新解析")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(palette.accent)
                }
                .buttonStyle(.plain)
                .disabled(isResolvingStreams)
            }

            if resolvedStreams.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(resolveStatusMessage ?? (isResolvingStreams ? "正在并发调用已启用的 JS 影视插件解析线路…" : "暂未解析到播放线路"))
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)

                    if !pluginDiagnostics.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(pluginDiagnostics, id: \.self) { line in
                                Text("• \(line)")
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                                    .lineLimit(3)
                            }
                        }
                    }

                    if store.enabledPlugins.isEmpty && item.directVideoURL == nil {
                        NavigationLink {
                            CinemaPluginManagerView()
                        } label: {
                            Label("前往导入 JS 影视插件", systemImage: "puzzlepiece.extension")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.primaryButtonFg)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 34)
                                .background(palette.primaryButtonBg, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(resolvedStreams.enumerated()), id: \.element.id) { idx, stream in
                            let selected = idx == selectedStreamIndex
                            Button {
                                selectedStreamIndex = idx
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(stream.name)
                                        .font(.caption.weight(.semibold))
                                        .lineLimit(1)
                                    Text(stream.sourcePluginName)
                                        .font(.system(size: 10))
                                        .opacity(0.78)
                                        .lineLimit(1)
                                }
                                .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(
                                    selected ? palette.accent : palette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(14)
        .groupedStudyCard(palette)
    }

    // MARK: - Episodes Section

    private var episodesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("选集")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                if totalSeasons > 1, let tmdbID = item.tmdbID {
                    Menu {
                        ForEach(1...totalSeasons, id: \.self) { season in
                            Button("第 \(season) 季") {
                                selectedSeason = season
                                Task { await loadTMDBSeason(tmdbID: tmdbID, season: season) }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text("第 \(selectedSeason) 季")
                            Image(systemName: "chevron.down")
                                .font(.caption2.weight(.bold))
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                    }
                } else {
                    Text("共 \(episodes.count) 集")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(palette.inkMuted)
                }
            }

            if isLoadingDetail && episodes.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().scaleEffect(0.8)
                    Text("正在获取分集信息…")
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                }
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 8)], spacing: 8) {
                    ForEach(Array(episodes.enumerated()), id: \.element.id) { idx, ep in
                        let selected = idx == selectedEpisodeIndex
                        Button {
                            selectedEpisodeIndex = idx
                            Task { await refreshCurrentEpisodeStreams() }
                        } label: {
                            Text(ep.title)
                                .font(.caption2.weight(selected ? .bold : .medium))
                                .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .padding(.horizontal, 8)
                                .background(
                                    selected ? palette.accent : palette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(14)
        .groupedStudyCard(palette)
    }

    private var overviewSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("简介")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)
            Text(item.overview)
                .font(.footnote)
                .foregroundStyle(palette.inkSecondary)
                .lineSpacing(4)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .groupedStudyCard(palette)
    }

    // MARK: - Detail & Stream Resolution Logic

    private func bootstrapDetailAndStreams() async {
        isLoadingDetail = true
        defer { isLoadingDetail = false }

        // 1. If from JS plugin and has pluginLink, call loadDetail
        if let pluginID = item.originSource.pluginID,
           let plugin = store.plugin(for: pluginID),
           plugin.hasLoadDetail,
           let link = item.pluginLink, !link.isEmpty {
            if let detailed = try? await ForwardWidgetRuntime.shared.loadDetail(plugin: plugin, link: link, fallback: item) {
                item = detailed
            }
        }

        // 2. If from TMDB and TV/Anime, load seasons & episodes
        if let tmdbID = item.tmdbID, item.mediaType != .movie, store.tmdbConfig.isConfigured {
            if let seasons = try? await CinemaRankingService.shared.fetchTMDBTVSeasonCount(tmdbID: tmdbID, config: store.tmdbConfig) {
                totalSeasons = seasons
            }
            if let eps = try? await CinemaRankingService.shared.fetchTMDBSeasonEpisodes(tmdbID: tmdbID, season: selectedSeason, config: store.tmdbConfig),
               !eps.isEmpty {
                episodes = eps
            }
        }

        if episodes.isEmpty {
            if !item.episodes.isEmpty {
                episodes = item.episodes
            } else {
                episodes = [CinemaEpisode(
                    index: 0,
                    title: item.mediaType == .movie ? "正片" : "第 1 集",
                    season: 1,
                    episodeNumber: 1,
                    link: item.pluginLink,
                    directVideoURL: item.directVideoURL
                )]
            }
        }

        if let saved = savedEntry, episodes.indices.contains(saved.lastEpisodeIndex) {
            selectedEpisodeIndex = saved.lastEpisodeIndex
        }

        await refreshCurrentEpisodeStreams()
    }

    private func loadTMDBSeason(tmdbID: Int, season: Int) async {
        isLoadingDetail = true
        defer { isLoadingDetail = false }
        if let eps = try? await CinemaRankingService.shared.fetchTMDBSeasonEpisodes(tmdbID: tmdbID, season: season, config: store.tmdbConfig),
           !eps.isEmpty {
            episodes = eps
            selectedEpisodeIndex = 0
            await refreshCurrentEpisodeStreams()
        }
    }

    private func refreshCurrentEpisodeStreams() async {
        guard episodes.indices.contains(selectedEpisodeIndex) else { return }
        let ep = episodes[selectedEpisodeIndex]
        isResolvingStreams = true
        pluginDiagnostics = []
        resolveStatusMessage = "正在解析播放线路…"
        let (list, diags) = await resolveStreamsWithDiagnostics(for: ep)
        resolvedStreams = list
        pluginDiagnostics = diags
        selectedStreamIndex = 0
        isResolvingStreams = false
        if list.isEmpty {
            if store.enabledPlugins.isEmpty {
                resolveStatusMessage = "尚未导入或启用任何 JS 影视插件"
            } else {
                resolveStatusMessage = "当前启用的 \(store.enabledPlugins.count) 个插件未匹配到「\(item.title)」的可播线路"
            }
        } else {
            resolveStatusMessage = nil
        }
    }

    private func resolveStreamsForEpisode(_ episode: CinemaEpisode) async -> [CinemaStreamOption] {
        await resolveStreamsWithDiagnostics(for: episode).0
    }

    private func resolveStreamsWithDiagnostics(for episode: CinemaEpisode) async -> ([CinemaStreamOption], [String]) {
        var collected: [CinemaStreamOption] = []
        var diagnostics: [String] = []

        // Strategy A: Direct video URL if already present
        if let direct = episode.directVideoURL ?? item.directVideoURL,
           direct.hasPrefix("http://") || direct.hasPrefix("https://") {
            collected.append(CinemaStreamOption(
                name: "直连播放",
                description: "插件直出地址",
                url: direct,
                sourcePluginID: item.originSource.pluginID ?? "direct",
                sourcePluginName: item.originSource.badgeName
            ))
        }

        // Strategy B: Concurrent loadResource across owning plugin + all enabled stream plugins
        var candidates: [CinemaPluginRecord] = []
        if let ownerID = item.originSource.pluginID,
           let owner = store.plugin(for: ownerID),
           owner.enabled && owner.hasLoadResource {
            candidates.append(owner)
        }
        for plugin in store.enabledStreamPlugins {
            if !candidates.contains(where: { $0.id == plugin.id }) {
                candidates.append(plugin)
            }
        }

        let currentItem = item
        await withTaskGroup(of: (String, [CinemaStreamOption], String?).self) { group in
            for plugin in candidates {
                group.addTask {
                    do {
                        let streams = try await ForwardWidgetRuntime.shared.loadResource(
                            plugin: plugin,
                            item: currentItem,
                            episode: episode
                        )
                        return (plugin.name, streams, streams.isEmpty ? "无匹配片源" : nil)
                    } catch {
                        return (plugin.name, [], error.localizedDescription)
                    }
                }
            }
            for await (name, partial, err) in group {
                collected.append(contentsOf: partial)
                if let err { diagnostics.append("\(name)：\(err)") }
            }
        }

        // Strategy C: If still empty (e.g. opened from Douban/TMDB and user has catalog plugins like one-rex.js),
        // search enabled catalog plugins by title, load detail for best match, and extract playable URLs.
        if collected.isEmpty {
            let searchPlugins = store.enabledSearchPlugins.filter { sp in
                !candidates.contains(where: { $0.id == sp.id })
            }
            let targetTitle = currentItem.title
            let targetEpNum = episode.episodeNumber

            await withTaskGroup(of: (String, [CinemaStreamOption], String?).self) { group in
                for plugin in searchPlugins {
                    group.addTask {
                        do {
                            let found = try await ForwardWidgetRuntime.shared.searchVideos(
                                plugin: plugin,
                                keyword: targetTitle,
                                page: 1
                            )
                            guard let best = Self.pickBestMatch(for: targetTitle, from: found) else {
                                return (plugin.name, [], "搜索无匹配结果")
                            }
                            var streams: [CinemaStreamOption] = []
                            if let direct = best.directVideoURL, direct.hasPrefix("http") {
                                streams.append(CinemaStreamOption(
                                    name: "\(plugin.name) 直连",
                                    url: direct,
                                    sourcePluginID: plugin.id,
                                    sourcePluginName: plugin.name
                                ))
                            }
                            if streams.isEmpty, plugin.hasLoadDetail, let link = best.pluginLink, !link.isEmpty {
                                let detailed = try await ForwardWidgetRuntime.shared.loadDetail(
                                    plugin: plugin,
                                    link: link,
                                    fallback: best
                                )
                                if let matchedEp = detailed.episodes.first(where: { $0.episodeNumber == targetEpNum }) ?? detailed.episodes.first,
                                   let epURL = matchedEp.directVideoURL, epURL.hasPrefix("http") {
                                    streams.append(CinemaStreamOption(
                                        name: "\(plugin.name) · \(matchedEp.title)",
                                        url: epURL,
                                        sourcePluginID: plugin.id,
                                        sourcePluginName: plugin.name
                                    ))
                                } else if let detailURL = detailed.directVideoURL, detailURL.hasPrefix("http") {
                                    streams.append(CinemaStreamOption(
                                        name: "\(plugin.name) 详情线路",
                                        url: detailURL,
                                        sourcePluginID: plugin.id,
                                        sourcePluginName: plugin.name
                                    ))
                                } else if plugin.hasLoadResource {
                                    let epToResolve = detailed.episodes.first(where: { $0.episodeNumber == targetEpNum }) ?? detailed.episodes.first
                                    streams = try await ForwardWidgetRuntime.shared.loadResource(
                                        plugin: plugin,
                                        item: detailed,
                                        episode: epToResolve
                                    )
                                }
                            }
                            return (plugin.name, streams, streams.isEmpty ? "已搜到条目但未提取到直链" : nil)
                        } catch {
                            return (plugin.name, [], error.localizedDescription)
                        }
                    }
                }
                for await (name, partial, err) in group {
                    collected.append(contentsOf: partial)
                    if let err { diagnostics.append("\(name)：\(err)") }
                }
            }
        }

        // Deduplicate by URL
        var seen = Set<String>()
        let unique = collected.filter { seen.insert($0.url).inserted }
        return (unique, diagnostics)
    }

    private nonisolated static func pickBestMatch(for title: String, from items: [CinemaItem]) -> CinemaItem? {
        let normalized = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let exact = items.first(where: { $0.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normalized }) {
            return exact
        }
        if let contains = items.first(where: { $0.title.lowercased().contains(normalized) || normalized.contains($0.title.lowercased()) }) {
            return contains
        }
        return items.first
    }

    private func launchPlayback() {
        guard !resolvedStreams.isEmpty else { return }
        let startPos: Double = {
            guard let saved = savedEntry, saved.lastEpisodeIndex == selectedEpisodeIndex else { return 0 }
            return saved.lastPositionSeconds
        }()
        playbackRequest = CinemaPlaybackRequest(
            item: item,
            episodes: episodes,
            initialEpisodeIndex: selectedEpisodeIndex,
            initialStreams: resolvedStreams,
            initialStreamIndex: min(selectedStreamIndex, max(0, resolvedStreams.count - 1)),
            startPositionSeconds: startPos
        )
    }
}
