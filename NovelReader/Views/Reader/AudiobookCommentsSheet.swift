import SwiftUI

/// Full-screen Liquid Glass audiobook comments page (本集评论 / 专辑书评) designed for horizontal
/// swipe-left from the Cover stage inside `AudiobookPlayerView` (swipe-right returns to Cover).
/// Supports qimo backend proxy comment endpoints with automatic fallback to Ximalaya public APIs.
struct AudiobookCommentsSheet: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager
    @Environment(TTSPlayer.self) private var player

    let bookTitle: String
    let episodeTitle: String
    let bookURL: String
    let tocURL: String
    let chapterURL: String?
    let sourceIdentifier: String
    var isActivePage: Bool = true
    var onBackToCover: (() -> Void)? = nil

    @State private var scope: AudioCommentScope
    @State private var sort: AudioCommentSort = .hot
    @State private var items: [AudioCommentItem] = []
    @State private var tags: [AudioCommentTag] = []
    @State private var albumScore: Double?
    @State private var totalCount: Int = 0
    @State private var currentPage: Int = 1
    @State private var maxPage: Int = 1
    @State private var providerLabel: String = ""
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?
    @State private var loadGeneration = UUID()

    private let identifiers: AudioSourceIdentifiers

    init(
        bookTitle: String,
        episodeTitle: String,
        bookURL: String,
        tocURL: String,
        chapterURL: String?,
        sourceIdentifier: String,
        isActivePage: Bool = true,
        onBackToCover: (() -> Void)? = nil
    ) {
        self.bookTitle = bookTitle
        self.episodeTitle = episodeTitle
        self.bookURL = bookURL
        self.tocURL = tocURL
        self.chapterURL = chapterURL
        self.sourceIdentifier = sourceIdentifier
        self.isActivePage = isActivePage
        self.onBackToCover = onBackToCover
        let ids = AudioCommentsService.extractIdentifiers(
            bookURL: bookURL,
            tocURL: tocURL,
            chapterURL: chapterURL,
            sourceIdentifier: sourceIdentifier
        )
        self.identifiers = ids
        _scope = State(initialValue: ids.trackID != nil ? .episode : .album)
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var hasMore: Bool {
        currentPage < maxPage && !items.isEmpty
    }

    private var bearerToken: String? {
        let map = LegadoRuntimeStore.shared.getLoginInfoMap(sourceKey: sourceIdentifier)
        let candidate = map["Token"] ?? map["token"] ?? map["Authorization"]
        let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed?.isEmpty == false) ? trimmed : nil
    }

    var body: some View {
        VStack(spacing: 12) {
            // 1. Minimal Liquid Glass Top Header
            topGlassHeader
                .padding(.horizontal, 18)
                .padding(.top, 10)

            // 2. Full-Screen Translucent Liquid Glass Comments Stage
            VStack(spacing: 0) {
                glassPaneMetaBar
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 10)

                Divider().opacity(0.22).padding(.horizontal, 14)

                Group {
                    if !identifiers.hasAny {
                        emptyView(
                            icon: "bubble.left.and.bubble.right",
                            title: "当前有声书暂不支持评论",
                            subtitle: "未在书籍或单集链接中识别到喜马拉雅 ID 或书源评论接口。"
                        )
                        .transition(.opacity)
                    } else if isLoading && items.isEmpty {
                        VStack(spacing: 12) {
                            Spacer()
                            ProgressView().tint(palette.accent)
                            Text("正在加载\(scope.rawValue)…")
                                .font(.caption)
                                .foregroundStyle(palette.inkSecondary)
                            Spacer()
                        }
                        .transition(.opacity)
                    } else if let errorMessage, items.isEmpty {
                        VStack(spacing: 14) {
                            Spacer()
                            Image(systemName: "exclamationmark.bubble")
                                .font(.system(size: 32, weight: .light))
                                .foregroundStyle(palette.inkMuted)
                            Text(errorMessage)
                                .font(.subheadline)
                                .foregroundStyle(palette.inkSecondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 24)
                            HStack(spacing: 10) {
                                Button("重试") {
                                    Task { await loadInitial() }
                                }
                                .buttonStyle(LiquidGlassProminentButtonStyle(palette: palette))

                                if scope == .episode && identifiers.albumID != nil {
                                    Button("看专辑书评") {
                                        withAnimation(AppMotion.snappy) {
                                            scope = .album
                                        }
                                    }
                                    .buttonStyle(LiquidGlassCapsuleButtonStyle(palette: palette))
                                }
                            }
                            Spacer()
                        }
                        .transition(.opacity)
                    } else if items.isEmpty {
                        VStack(spacing: 14) {
                            Spacer()
                            Image(systemName: "text.bubble")
                                .font(.system(size: 32, weight: .light))
                                .foregroundStyle(palette.inkMuted)
                            Text(scope == .episode ? "本集还没有听友评论" : "专辑暂无书评")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.inkSecondary)
                            if scope == .episode && identifiers.albumID != nil {
                                Button("切到专辑书评") {
                                    withAnimation(AppMotion.snappy) {
                                        scope = .album
                                    }
                                }
                                .buttonStyle(LiquidGlassProminentButtonStyle(palette: palette))
                            }
                            Spacer()
                        }
                        .transition(.opacity)
                    } else {
                        commentsScrollList
                            .transition(.opacity)
                    }
                }
                .animation(AppMotion.gentle, value: isLoading)
                .animation(AppMotion.snappy, value: scope)
                .animation(AppMotion.gentle, value: items.count)
                .animation(AppMotion.gentle, value: errorMessage)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 28, style: .continuous), interactive: false)
            .padding(.horizontal, 12)

            // 3. Compact Floating Liquid Glass Mini Playback Capsule
            miniPlaybackBar
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
        }
        .task(id: "\(isActivePage)|\(scope.rawValue)|\(sort.rawValue)|\(chapterURL ?? "")") {
            guard isActivePage else { return }
            await loadInitial()
        }
    }

    // MARK: - Top Glass Header (3 Balanced Controls)

    private var topGlassHeader: some View {
        HStack(spacing: 10) {
            LiquidGlassIconOrb(palette: palette) {
                onBackToCover?()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(palette.inkPrimary)
            }
            .accessibilityLabel("返回封面页")

            Spacer(minLength: 4)

            // Scope Switcher Pill (本集评论 | 专辑书评)
            HStack(spacing: 2) {
                ForEach(AudioCommentScope.allCases) { item in
                    let selected = (scope == item)
                    Button {
                        withAnimation(AppMotion.snappy) {
                            scope = item
                        }
                    } label: {
                        Text(item.rawValue)
                            .font(.caption.weight(selected ? .semibold : .medium))
                            .foregroundStyle(selected ? palette.inkPrimary : palette.inkSecondary)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 7)
                            .background {
                                if selected {
                                    Capsule()
                                        .fill(palette.cardSurface.opacity(0.92))
                                        .shadow(color: palette.shelfShadow.opacity(0.45), radius: 3, y: 1)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .liquidGlassSurface(palette, in: Capsule(), interactive: true)

            Spacer(minLength: 4)

            if scope == .album {
                Menu {
                    ForEach(AudioCommentSort.allCases) { option in
                        Button {
                            sort = option
                        } label: {
                            if sort == option {
                                Label(option.rawValue, systemImage: "checkmark")
                            } else {
                                Text(option.rawValue)
                            }
                        }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                        .liquidGlassSurface(palette, in: Circle(), interactive: true)
                }
                .accessibilityLabel("切换评论排序")
            } else {
                LiquidGlassIconOrb(palette: palette) {
                    Task { await loadInitial() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.inkPrimary)
                }
                .accessibilityLabel("刷新评论")
            }
        }
    }

    private var glassPaneMetaBar: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(bookTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(1)
                Text(scope == .episode ? episodeTitle : "右滑返回封面 · \(sort.rawValue)排序")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if totalCount > 0 {
                Text("\(totalCount) 条")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(palette.accent.opacity(0.14), in: Capsule())
            }
        }
    }

    // MARK: - Comments List

    private var commentsScrollList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if scope == .album && (albumScore != nil || !tags.isEmpty) {
                    albumSummaryStrip
                }

                ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                    if idx > 0 {
                        Divider().opacity(0.18).padding(.horizontal, 4)
                    }
                    commentRow(item)
                }

                if hasMore {
                    Button {
                        Task { await loadNextPage() }
                    } label: {
                        HStack(spacing: 8) {
                            if isLoadingMore {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(palette.accent)
                            }
                            Text(isLoadingMore ? "加载中…" : "加载更多评论")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.accent)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(palette.inkPrimary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(isLoadingMore)
                } else if !providerLabel.isEmpty {
                    Text("已展示当前加载评论 · 来源：\(providerLabel)")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 6)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .refreshable {
            await loadInitial()
        }
    }

    private var albumSummaryStrip: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let albumScore, albumScore > 0 {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "star.fill")
                        .font(.subheadline)
                        .foregroundStyle(palette.accent)
                    Text(String(format: "%.1f", albumScore))
                        .font(.title3.monospacedDigit().weight(.bold))
                        .foregroundStyle(palette.inkPrimary)
                    Text("专辑评分")
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                    Spacer()
                    if !providerLabel.isEmpty {
                        Text(providerLabel)
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }
                }
            }

            if !tags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(tags.prefix(10)) { tag in
                            HStack(spacing: 4) {
                                Text(tag.tag)
                                if tag.count > 0 {
                                    Text("\(tag.count)")
                                        .monospacedDigit()
                                        .foregroundStyle(palette.inkMuted)
                                }
                            }
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(palette.inkPrimary.opacity(0.07), in: Capsule())
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(palette.inkPrimary.opacity(0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func commentRow(_ item: AudioCommentItem) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .center, spacing: 6) {
                Text(item.nickname)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(1)

                if item.isPinned {
                    badge("置顶", tint: palette.accent)
                }
                if item.isHighQuality {
                    badge("精选", tint: palette.accent)
                }
                if item.anchorLiked {
                    badge("主播赞过", tint: palette.accent)
                }

                Spacer(minLength: 4)

                HStack(spacing: 4) {
                    Image(systemName: "hand.thumbsup")
                        .font(.system(size: 10.5))
                    Text("\(item.likes)")
                        .font(.caption2.monospacedDigit())
                }
                .foregroundStyle(palette.inkSecondary)
            }

            Text(item.content)
                .font(.subheadline)
                .foregroundStyle(palette.inkPrimary)
                .lineSpacing(3.5)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

            if !item.replies.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(item.replies) { reply in
                        Text("\(reply.nickname)：\(reply.content)")
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)
                            .lineLimit(3)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.inkPrimary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            HStack(spacing: 10) {
                if let date = item.createdAt {
                    Text(Self.formatDate(date))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(palette.inkMuted)
                }
                if let region = item.region {
                    Text(region)
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
                if item.replyCount > 0 {
                    Text("\(item.replyCount) 条回复")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(palette.inkMuted)
                }
            }
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Mini Floating Playback Bar

    private var miniPlaybackBar: some View {
        HStack(spacing: 10) {
            TTSWaveformView(isPlaying: player.isPlaying, color: palette.accent, height: 14)

            VStack(alignment: .leading, spacing: 1) {
                Text(episodeTitle.isEmpty ? bookTitle : episodeTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(1)
                Text("\(player.formattedAudioCurrentTime) / \(player.audioDuration > 0 ? player.formattedAudioDuration : "--:--")")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(palette.inkSecondary)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                onBackToCover?()
            }

            Spacer(minLength: 4)

            Button {
                player.togglePlayPause()
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(palette.primaryButtonFg)
                    .frame(width: 36, height: 36)
                    .background(palette.primaryButtonBg, in: Circle())
            }
            .buttonStyle(.plain)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .accessibilityLabel(player.isPlaying ? "暂停播放" : "继续播放")

            Button {
                player.nextChapter()
            } label: {
                Image(systemName: "forward.end.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(player.canGoNextChapter ? palette.inkPrimary : palette.inkMuted.opacity(0.4))
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .disabled(!player.canGoNextChapter || player.isLoadingChapter)
            .accessibilityLabel("下一集")
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .frame(height: 54)
        .liquidGlassSurface(palette, in: Capsule(), interactive: true)
    }

    private func badge(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(0.14), in: Capsule())
    }

    private func emptyView(icon: String, title: String, subtitle: String) -> some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: icon)
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(palette.inkMuted)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
            Spacer()
        }
    }

    // MARK: - Loading Actions

    private func loadInitial() async {
        guard identifiers.hasAny else { return }
        let generation = UUID()
        loadGeneration = generation
        isLoading = true
        isLoadingMore = false
        errorMessage = nil
        items = []
        currentPage = 1
        maxPage = 1
        defer {
            if loadGeneration == generation {
                isLoading = false
            }
        }
        do {
            let result = try await AudioCommentsService.fetchComments(
                scope: scope,
                sort: sort,
                page: 1,
                identifiers: identifiers,
                sourceIdentifier: sourceIdentifier,
                bearerToken: bearerToken
            )
            guard !Task.isCancelled, loadGeneration == generation else { return }
            items = result.items
            tags = result.tags
            albumScore = result.albumScore
            totalCount = result.totalCount
            currentPage = result.currentPage
            maxPage = result.maxPage
            providerLabel = result.providerLabel
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, loadGeneration == generation else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func loadNextPage() async {
        guard hasMore, !isLoadingMore, !isLoading else { return }
        let generation = loadGeneration
        isLoadingMore = true
        defer {
            if loadGeneration == generation {
                isLoadingMore = false
            }
        }
        let nextPage = currentPage + 1
        do {
            let result = try await AudioCommentsService.fetchComments(
                scope: scope,
                sort: sort,
                page: nextPage,
                identifiers: identifiers,
                sourceIdentifier: sourceIdentifier,
                bearerToken: bearerToken
            )
            guard !Task.isCancelled, loadGeneration == generation else { return }
            let existingIDs = Set(items.map(\.id))
            let newItems = result.items.filter { !existingIDs.contains($0.id) }
            items.append(contentsOf: newItems)
            currentPage = result.currentPage
            maxPage = result.maxPage
        } catch {
            // Keep existing items on pagination failure
        }
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    private static func formatDate(_ date: Date) -> String {
        dateFormatter.string(from: date)
    }
}
