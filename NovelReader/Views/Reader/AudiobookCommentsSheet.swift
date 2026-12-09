import SwiftUI

/// Native bottom sheet for Audiobook Episode Comments (本集评论) & Album Reviews (专辑书评).
/// Supports qimo backend proxy comment endpoints with automatic fallback to Ximalaya public APIs.
struct AudiobookCommentsSheet: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(ThemeManager.self) private var themeManager

    let bookTitle: String
    let episodeTitle: String
    let bookURL: String
    let tocURL: String
    let chapterURL: String?
    let sourceIdentifier: String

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

    private let identifiers: AudioSourceIdentifiers

    init(
        bookTitle: String,
        episodeTitle: String,
        bookURL: String,
        tocURL: String,
        chapterURL: String?,
        sourceIdentifier: String
    ) {
        self.bookTitle = bookTitle
        self.episodeTitle = episodeTitle
        self.bookURL = bookURL
        self.tocURL = tocURL
        self.chapterURL = chapterURL
        self.sourceIdentifier = sourceIdentifier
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
        NavigationStack {
            VStack(spacing: 0) {
                headerControls
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 10)

                Divider().opacity(0.28)

                Group {
                    if !identifiers.hasAny {
                        emptyView(
                            icon: "bubble.left.and.bubble.right",
                            title: "当前有声书暂不支持评论",
                            subtitle: "未在书籍或单集链接中识别到喜马拉雅 ID 或书源评论接口。"
                        )
                    } else if isLoading && items.isEmpty {
                        VStack(spacing: 12) {
                            Spacer()
                            ProgressView()
                                .tint(palette.accent)
                            Text("正在加载\(scope.rawValue)…")
                                .font(.caption)
                                .foregroundStyle(palette.inkMuted)
                            Spacer()
                        }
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
                                .padding(.horizontal, 28)
                            HStack(spacing: 10) {
                                Button("重试") {
                                    Task { await loadInitial() }
                                }
                                .buttonStyle(LiquidGlassProminentButtonStyle(palette: palette))

                                if scope == .episode && identifiers.albumID != nil {
                                    Button("看专辑书评") {
                                        scope = .album
                                    }
                                    .buttonStyle(LiquidGlassCapsuleButtonStyle(palette: palette))
                                }
                            }
                            Spacer()
                        }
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
                                    scope = .album
                                }
                                .buttonStyle(LiquidGlassProminentButtonStyle(palette: palette))
                            }
                            Spacer()
                        }
                    } else {
                        commentsScrollList
                    }
                }
            }
            .studyCanvas(palette)
            .navigationTitle("听友评论")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(palette.accent)
                }
            }
        }
        .task(id: "\(scope.rawValue)|\(sort.rawValue)|\(chapterURL ?? "")") {
            await loadInitial()
        }
    }

    // MARK: - Header Controls

    private var headerControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(bookTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)
                    Text(episodeTitle)
                        .font(.caption)
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                if totalCount > 0 {
                    Text("\(totalCount) 条")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(palette.accent.opacity(0.12), in: Capsule())
                }
            }

            HStack(spacing: 10) {
                Picker("评论范围", selection: $scope) {
                    ForEach(AudioCommentScope.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)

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
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.arrow.down")
                                .font(.caption2.weight(.semibold))
                            Text(sort.rawValue)
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(palette.inkPrimary)
                        .padding(.horizontal, 11)
                        .frame(minHeight: 32)
                        .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                    }
                }
            }
        }
    }

    // MARK: - Comments List

    private var commentsScrollList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if scope == .album && (albumScore != nil || !tags.isEmpty) {
                    albumSummaryCard
                }

                ForEach(items) { item in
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
                        .studyCard(palette, cornerRadius: 14)
                    }
                    .buttonStyle(.plain)
                    .disabled(isLoadingMore)
                } else if !providerLabel.isEmpty {
                    Text("已显示全部加载内容 · 来源：\(providerLabel)")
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

    private var albumSummaryCard: some View {
        VStack(alignment: .leading, spacing: 10) {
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
                        .foregroundStyle(palette.inkMuted)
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
                            .background(palette.cardElevated, in: Capsule())
                        }
                    }
                }
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }

    private func commentRow(_ item: AudioCommentItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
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
                .foregroundStyle(palette.inkMuted)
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
                .background(palette.cardElevated.opacity(0.85), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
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
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studyCard(palette, cornerRadius: 16)
    }

    private func badge(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(0.12), in: Capsule())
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
                .foregroundStyle(palette.inkMuted)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
            Spacer()
        }
    }

    // MARK: - Loading Actions

    private func loadInitial() async {
        guard identifiers.hasAny else { return }
        isLoading = true
        errorMessage = nil
        do {
            let result = try await AudioCommentsService.fetchComments(
                scope: scope,
                sort: sort,
                page: 1,
                identifiers: identifiers,
                sourceIdentifier: sourceIdentifier,
                bearerToken: bearerToken
            )
            guard !Task.isCancelled else { return }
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
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func loadNextPage() async {
        guard hasMore, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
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
            guard !Task.isCancelled else { return }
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
