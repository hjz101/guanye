import SwiftData
import SwiftUI

struct BookDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(CustomAPIConfigStore.self) private var apiConfig
    @Environment(ThemeManager.self) private var themeManager
    @Environment(TTSPlayer.self) private var ttsPlayer
    @Query private var shelfBooks: [Book]
    @Query private var bookSources: [BookSourceRecord]

    let result: SearchBookResult
    let alternateSources: [SearchBookResult]

    @State private var activeResult: SearchBookResult
    @State private var detailKindTags: [String] = []
    @State private var chapters: [ChapterMeta] = []
    @State private var isLoadingChapters = false
    @State private var errorMessage: String?
    @State private var shelfFeedback: String?
    @State private var readerBook: Book?
    @State private var mangaBook: Book?
    @State private var videoBook: Book?
    @State private var showAudioPlayer = false
    @State private var showSourceLogin = false
    @State private var introExpanded = false
    @State private var isTOCReversed = false
    @State private var tocLoadTask: Task<Void, Never>?
    @State private var tocLoadGeneration = UUID()

    init(result: SearchBookResult, alternateSources: [SearchBookResult] = []) {
        self.result = result
        let merged: [SearchBookResult] = {
            if alternateSources.isEmpty { return [result] }
            if alternateSources.contains(where: { $0.sourceIdentifier == result.sourceIdentifier && $0.bookURL == result.bookURL }) {
                return alternateSources
            }
            return [result] + alternateSources
        }()
        self.alternateSources = merged
        self._activeResult = State(initialValue: result)
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var matchingLegadoSource: LegadoBookSource? {
        guard activeResult.sourceType.isLegadoBacked else { return nil }
        return bookSources.first(where: { $0.sourceURL == activeResult.sourceIdentifier })?.parsedSource
    }

    private var matchingLegadoProvider: LegadoProvider? {
        matchingLegadoSource.map { LegadoProvider(source: $0) }
    }

    private func triggerDetailCallback(event: String) {
        guard let provider = matchingLegadoProvider else { return }
        let descriptor = BookDescriptor(
            id: existingBook?.id ?? existingPreviewBook?.id ?? UUID(),
            title: activeResult.title,
            sourceType: resolvedTargetSourceType,
            sourceIdentifier: activeResult.sourceIdentifier,
            bookURL: activeResult.bookURL,
            tocURL: activeResult.tocURL.isEmpty ? (existingBook?.tocURL ?? existingPreviewBook?.tocURL ?? "") : activeResult.tocURL
        )
        Task {
            _ = try? await provider.runContentCallback(event: event, book: descriptor)
        }
    }

    private var existingBook: Book? {
        shelfBooks.first {
            $0.isInBookshelf && matchesActiveResult($0)
        }
    }

    private var existingPreviewBook: Book? {
        shelfBooks.first {
            !$0.isInBookshelf && matchesActiveResult($0)
        }
    }

    private func matchesActiveResult(_ book: Book) -> Bool {
        let compatibleType = book.sourceType == activeResult.sourceType
            || (book.sourceType.isLegadoBacked && activeResult.sourceType.isLegadoBacked)
        return compatibleType
            && book.sourceIdentifier == activeResult.sourceIdentifier
            && book.bookURL == activeResult.bookURL
    }

    private var isAudioTarget: Bool {
        activeResult.sourceType.isAudio
            || existingBook?.isAudioBook == true
            || LegadoProvider.isAudioBookResult(activeResult, chapters: chapters)
    }

    private var isMangaTarget: Bool {
        !isAudioTarget && (
            activeResult.sourceType.isManga
                || existingBook?.isMangaBook == true
                || LegadoProvider.isMangaBookResult(activeResult, chapters: chapters)
        )
    }

    private var isVideoTarget: Bool {
        !isAudioTarget && !isMangaTarget && (
            activeResult.sourceType.isVideo
                || existingBook?.isVideoBook == true
                || LegadoProvider.isVideoBookResult(activeResult, chapters: chapters)
        )
    }

    private var resolvedTargetSourceType: BookSourceType {
        guard activeResult.sourceType.isLegadoBacked else {
            return activeResult.sourceType
        }
        if isAudioTarget { return .legadoAudio }
        if isMangaTarget { return .legadoManga }
        if isVideoTarget { return .legadoVideo }
        return activeResult.sourceType
    }

    private var primaryOpenLabel: String {
        if isAudioTarget { return "立即听书" }
        if isMangaTarget { return "开始看漫" }
        if isVideoTarget { return "立即追剧" }
        return "立即阅读"
    }

    private var primaryOpenIcon: String {
        if isAudioTarget { return "headphones" }
        if isMangaTarget { return "photo.on.rectangle.angled" }
        if isVideoTarget { return "play.rectangle.fill" }
        return "book.pages.fill"
    }

    private var displayedChapterEntries: [(position: Int, chapter: ChapterMeta)] {
        let indexed = chapters.enumerated().map { (position: $0.offset, chapter: $0.element) }
        let ordered = isTOCReversed ? Array(indexed.reversed()) : indexed
        return Array(ordered.prefix(80))
    }

    var body: some View {
        let content = AnyView(
        ZStack {
            StudyCanvasBackgroundView(palette: palette).ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // Hero Detail Card
                    AnyView(
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .top, spacing: 16) {
                            detailCover
                                .frame(width: 88, height: 124)

                            VStack(alignment: .leading, spacing: 6) {
                                Text(activeResult.sourceName)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(palette.accent)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 3)
                                    .background(palette.accent.opacity(0.12), in: Capsule())

                                Text(activeResult.title)
                                    .font(.bookSerif(size: 21, weight: .bold))
                                    .foregroundStyle(palette.inkPrimary)

                                if matchingLegadoProvider?.supportsAuthorCallback == true {
                                    Button {
                                        triggerDetailCallback(event: "clickAuthor")
                                    } label: {
                                        HStack(spacing: 4) {
                                            Label(activeResult.author.isEmpty ? "佚名" : activeResult.author, systemImage: "person")
                                                .font(.subheadline)
                                                .foregroundStyle(palette.accent)
                                            Image(systemName: "chevron.right")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(palette.accent.opacity(0.75))
                                        }
                                        .frame(minHeight: 30, alignment: .leading)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                } else {
                                    Label(activeResult.author.isEmpty ? "佚名" : activeResult.author, systemImage: "person")
                                        .font(.subheadline)
                                        .foregroundStyle(palette.inkSecondary)
                                }

                                if !detailKindTags.isEmpty {
                                    HStack(spacing: 6) {
                                        ForEach(detailKindTags.prefix(3), id: \.self) { tag in
                                            Text(tag)
                                                .font(.system(size: 10.5, weight: .medium))
                                                .foregroundStyle(palette.inkSecondary)
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 2.5)
                                                .background(palette.cardElevated, in: Capsule())
                                        }
                                    }
                                }

                                if !chapters.isEmpty {
                                    Text("共 \(chapters.count) 章")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(palette.inkMuted)
                                } else if let latest = activeResult.latestChapter, !latest.isEmpty {
                                    Text("最新：\(latest)")
                                        .font(.caption2)
                                        .foregroundStyle(palette.inkMuted)
                                        .lineLimit(1)
                                }
                            }
                        }

                        if alternateSources.count > 1 {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("已聚合 \(alternateSources.count) 个候选书源")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(palette.inkMuted)
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 8) {
                                        ForEach(alternateSources) { candidate in
                                            let isSelected = candidate.sourceIdentifier == activeResult.sourceIdentifier &&
                                                candidate.bookURL == activeResult.bookURL
                                            Button {
                                                guard !isSelected else { return }
                                                tocLoadTask?.cancel()
                                                tocLoadGeneration = UUID()
                                                activeResult = candidate
                                                detailKindTags = []
                                                chapters = []
                                                errorMessage = nil
                                                shelfFeedback = nil
                                                isLoadingChapters = false
                                            } label: {
                                                Text(candidate.sourceName)
                                                    .font(.caption.weight(isSelected ? .semibold : .medium))
                                                    .foregroundStyle(isSelected ? palette.primaryButtonFg : palette.inkPrimary)
                                                    .padding(.horizontal, 11)
                                                    .padding(.vertical, 6)
                                                    .background(isSelected ? palette.primaryButtonBg : palette.cardElevated, in: Capsule())
                                                    .overlay(Capsule().strokeBorder(isSelected ? .clear : palette.cardBorder, lineWidth: 0.7))
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }
                        }

                        if !activeResult.intro.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(activeResult.intro)
                                    .font(.subheadline)
                                    .foregroundStyle(palette.inkSecondary)
                                    .lineSpacing(4)
                                    .lineLimit(introExpanded ? nil : 3)

                                if activeResult.intro.count > 85 {
                                    Button {
                                        withAnimation(.easeInOut(duration: 0.2)) {
                                            introExpanded.toggle()
                                        }
                                    } label: {
                                        Text(introExpanded ? "收起简介" : "展开全部简介")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(palette.accent)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        HStack(spacing: 12) {
                            Button {
                                if let book = prepareBookForOpen() {
                                    if book.isAudioBook || isAudioTarget {
                                        ttsPlayer.startAudioBook(
                                            book: book,
                                            modelContext: modelContext,
                                            settings: settings,
                                            apiConfig: apiConfig.snapshot
                                        )
                                        showAudioPlayer = true
                                    } else if book.isMangaBook || isMangaTarget {
                                        mangaBook = book
                                    } else if book.isVideoBook || isVideoTarget {
                                        videoBook = book
                                    } else {
                                        readerBook = book
                                    }
                                }
                            } label: {
                                Label(
                                    primaryOpenLabel,
                                    systemImage: primaryOpenIcon
                                )
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.primaryButtonFg)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .background(palette.primaryButtonBg, in: Capsule())
                            }
                            .buttonStyle(StudyCardPressStyle(pressedScale: 0.96))

                            Button {
                                if ensureBookInShelf() != nil {
                                    withAnimation(AppMotion.snappy) {
                                        shelfFeedback = "已加入书架"
                                    }
                                }
                            } label: {
                                Label(existingBook == nil ? "加入书架" : "已在书架", systemImage: existingBook == nil ? "plus" : "checkmark")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(existingBook == nil ? palette.inkPrimary : palette.accent)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .background(
                                        existingBook == nil ? palette.cardElevated : palette.accent.opacity(0.12),
                                        in: Capsule()
                                    )
                                    .overlay(
                                        Capsule().strokeBorder(
                                            existingBook == nil ? palette.cardBorder : palette.accent.opacity(0.45),
                                            lineWidth: 0.9
                                        )
                                    )
                            }
                            .disabled(existingBook != nil)
                        }

                        if matchingLegadoProvider?.supportsCustomButtonAction == true {
                            Button {
                                triggerDetailCallback(event: "clickCustomButton")
                            } label: {
                                Label("书评与源站扩展", systemImage: "bubble.left.and.bubble.right")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(palette.inkPrimary)
                                    .frame(maxWidth: .infinity)
                                    .frame(minHeight: 44)
                                    .background(palette.cardElevated, in: Capsule())
                                    .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: 0.7))
                            }
                            .buttonStyle(StudyCardPressStyle(pressedScale: 0.97))
                        }

                        if let shelfFeedback {
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(palette.accent)
                                Text(shelfFeedback)
                                    .font(.caption)
                                    .foregroundStyle(palette.inkSecondary)
                            }
                            .transition(.move(edge: .top).combined(with: .opacity))
                        }
                    }
                    .padding(18)
                    .studyCard(palette, cornerRadius: 24)
                    .animation(AppMotion.snappy, value: shelfFeedback)
                    .animation(AppMotion.snappy, value: existingBook != nil)
                    )

                    // Interactive TOC Preview Card
                    AnyView(
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 10) {
                            Text("目录预览（共 \(chapters.count) 章）")
                                .font(.bookSerif(size: 17, weight: .semibold))
                                .foregroundStyle(palette.inkPrimary)
                                .monospacedDigit()
                            Spacer()
                            if !chapters.isEmpty {
                                Button {
                                    withAnimation(.easeInOut(duration: 0.18)) {
                                        isTOCReversed.toggle()
                                    }
                                } label: {
                                    Image(systemName: "arrow.up.arrow.down")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(isTOCReversed ? palette.accent : palette.inkSecondary)
                                        .frame(width: 30, height: 30)
                                        .background(
                                            isTOCReversed ? palette.accent.opacity(0.14) : palette.cardElevated,
                                            in: Circle()
                                        )
                                        .frame(minWidth: 44, minHeight: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(isTOCReversed ? "切换正序" : "切换倒序")
                            }
                            if !isLoadingChapters && (!chapters.isEmpty || errorMessage != nil) {
                                Button {
                                    triggerManualTOCReload()
                                } label: {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(palette.accent)
                                        .frame(width: 30, height: 30)
                                        .background(palette.accent.opacity(0.12), in: Circle())
                                        .frame(minWidth: 44, minHeight: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("刷新目录")
                            }
                        }

                        if isLoadingChapters {
                            HStack(spacing: 12) {
                                AppLoadingIndicator(compact: true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("正在后台解析目录...")
                                        .font(.subheadline)
                                        .foregroundStyle(palette.inkSecondary)
                                    Text("可随时直接点上方「加入书架」，无需等待")
                                        .font(.caption2)
                                        .foregroundStyle(palette.inkMuted)
                                }
                            }
                            .padding(.vertical, 10)
                            .transition(.opacity)
                        } else if let errorMessage {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(errorMessage)
                                    .font(.subheadline)
                                    .foregroundStyle(palette.accent)
                                    .fixedSize(horizontal: false, vertical: true)

                                HStack(spacing: 10) {
                                    Button("重试解析") {
                                        triggerManualTOCReload()
                                    }
                                    .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))

                                    if let src = matchingLegadoSource,
                                       !(src.loginUi?.isEmpty ?? true) || !(src.loginUrl?.isEmpty ?? true) {
                                        Button("书源登录 / 配置") {
                                            showSourceLogin = true
                                        }
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(palette.accent)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 10)
                                        .background(palette.accent.opacity(0.12), in: Capsule())
                                    }
                                }
                            }
                        } else if chapters.isEmpty {
                            Text("暂未解析到目录，可直接加入书架并在阅读时自动重新拉取。")
                                .font(.caption)
                                .foregroundStyle(palette.inkMuted)
                                .padding(.vertical, 6)
                        } else {
                            Text("点击任意章节可直接开始阅读")
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)

                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(displayedChapterEntries, id: \.position) { entry in
                                    Button {
                                        openAtChapter(entry.position)
                                    } label: {
                                        VStack(alignment: .leading, spacing: 0) {
                                            HStack(spacing: 10) {
                                                Text(String(format: "%02d", entry.position + 1))
                                                    .font(.system(size: 11, design: .monospaced))
                                                    .foregroundStyle(palette.inkMuted)
                                                    .frame(minWidth: 24, alignment: .leading)
                                                Text(entry.chapter.title)
                                                    .font(.subheadline)
                                                    .foregroundStyle(palette.inkPrimary)
                                                    .lineLimit(1)
                                                Spacer(minLength: 6)
                                                Image(systemName: "chevron.right")
                                                    .font(.system(size: 10, weight: .semibold))
                                                    .foregroundStyle(palette.inkMuted.opacity(0.6))
                                            }
                                            .padding(.vertical, 11)
                                            .contentShape(Rectangle())
                                            Divider().opacity(0.4)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            if chapters.count > displayedChapterEntries.count {
                                Text("当前显示\(isTOCReversed ? "最新" : "前") \(displayedChapterEntries.count) 章，共 \(chapters.count) 章；点上方倒序图标可速览最新章")
                                    .font(.caption)
                                    .foregroundStyle(palette.inkMuted)
                                    .padding(.top, 4)
                            }
                        }
                    }
                    .padding(18)
                    .studyCard(palette, cornerRadius: 22)
                    )
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
            }
        }
        .navigationTitle("书籍详情")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .task(id: "\(activeResult.sourceIdentifier)|\(activeResult.bookURL)") {
            tocLoadTask?.cancel()
            tocLoadTask = nil
            if let existing = existingBook, !existing.chapters.isEmpty {
                tocLoadGeneration = UUID()
                isLoadingChapters = false
                chapters = existing.sortedChapters.map {
                    ChapterMeta(index: $0.index, title: $0.title, url: $0.url, byteOffset: $0.byteOffset, byteLength: $0.byteLength)
                }
            } else {
                await loadChapters()
            }
        }
        .onDisappear {
            tocLoadTask?.cancel()
            tocLoadTask = nil
        }
        )
        return content
        .fullScreenCover(item: $readerBook) { book in
            ReaderView(book: book)
                .id(book.id)
        }
        .fullScreenCover(item: $mangaBook) { book in
            MangaReaderView(book: book)
        }
        .fullScreenCover(item: $videoBook) { book in
            VideoPlayerView(book: book)
        }
        .fullScreenCover(isPresented: $showAudioPlayer) {
            AudiobookPlayerView {
                showAudioPlayer = false
            }
        }
        .sheet(isPresented: $showSourceLogin) {
            if let src = matchingLegadoSource {
                NavigationStack {
                    BookSourceLoginView(source: src)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("完成") {
                                    showSourceLogin = false
                                    Task { await loadChapters() }
                                }
                                .foregroundStyle(palette.accent)
                            }
                        }
                }
            }
        }
    }

    private var detailCover: some View {
        Color.clear
            .overlay {
                if let cover = activeResult.coverURL, !cover.isEmpty {
                    CachedCoverImage(urlString: cover, referer: activeResult.sourceIdentifier) {
                        detailCoverPlaceholder
                    }
                } else {
                    detailCoverPlaceholder
                }
            }
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(AppSkinPalette.covers.highlight.opacity(0.15), lineWidth: 0.6)
            )
            .shadow(color: palette.shelfShadow, radius: 8, y: 4)
    }

    private var detailCoverPlaceholder: some View {
        let cloth = AppSkinPalette.covers.cloth(for: activeResult.title)
        return LinearGradient(
            colors: [cloth.top, cloth.bottom],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .overlay {
            Text(String(activeResult.title.prefix(1)))
                .font(.bookSerif(size: 30, weight: .bold))
                .foregroundStyle(AppSkinPalette.covers.titleInk)
        }
    }

    private func openAtChapter(_ index: Int) {
        guard let book = prepareBookForOpen() else { return }
        let safeIdx = max(0, min(index, max(0, book.totalChapters - 1)))
        book.currentChapterIndex = safeIdx
        book.currentCharOffset = 0
        book.lastReadAt = .now
        try? modelContext.save()
        if book.isAudioBook {
            ttsPlayer.startAudioBook(
                book: book,
                chapterIndex: safeIdx,
                resumeSeconds: 0,
                modelContext: modelContext,
                settings: settings,
                apiConfig: apiConfig.snapshot
            )
            showAudioPlayer = true
        } else if book.isMangaBook {
            mangaBook = book
        } else if book.isVideoBook {
            videoBook = book
        } else {
            readerBook = book
        }
    }

    private func triggerManualTOCReload() {
        tocLoadTask?.cancel()
        tocLoadTask = Task {
            await loadChapters()
        }
    }

    private func loadChapters() async {
        let generation = UUID()
        tocLoadGeneration = generation
        isLoadingChapters = true
        errorMessage = nil
        defer {
            if tocLoadGeneration == generation {
                isLoadingChapters = false
            }
        }

        let target = activeResult
        let descriptor = BookDescriptor(
            id: UUID(),
            title: target.title,
            sourceType: target.sourceType,
            sourceIdentifier: target.sourceIdentifier,
            bookURL: target.bookURL,
            tocURL: target.tocURL
        )

        do {
            let fetched: [ChapterMeta]
            var fetchedBookInfo: LegadoBookInfoMetadata?
            switch target.sourceType {
            case .customAPI:
                fetched = try await CustomAPIProvider(config: apiConfig.snapshot).fetchChapters(for: descriptor)
            case .legadoSource, .legadoAudio, .legadoManga, .legadoVideo:
                guard let source = matchingLegadoSource else {
                    throw BookProviderError.notConfigured("未找到对应的书源 3.0 配置")
                }
                let loaded = try await LegadoProvider(source: source).fetchChaptersAndBookInfo(for: descriptor)
                fetched = loaded.chapters
                fetchedBookInfo = loaded.bookInfo
            case .localTXT, .localEPUB, .localAudio, .localPDF, .localCBZ:
                fetched = []
            }
            guard !Task.isCancelled, tocLoadGeneration == generation else { return }
            chapters = fetched
            if let info = fetchedBookInfo {
                let mergedIntro = (info.intro?.isEmpty == false) ? info.intro! : activeResult.intro
                let mergedAuthor = (info.author?.isEmpty == false)
                    ? info.author!
                    : activeResult.author
                let mergedLatest = (info.lastChapter?.isEmpty == false) ? info.lastChapter : activeResult.latestChapter
                let mergedCover = (info.coverURL?.isEmpty == false) ? info.coverURL : activeResult.coverURL
                let mergedTocURL = (info.tocURL?.isEmpty == false) ? info.tocURL! : activeResult.tocURL
                activeResult = SearchBookResult(
                    id: activeResult.id,
                    title: activeResult.title,
                    author: mergedAuthor,
                    intro: mergedIntro,
                    coverURL: mergedCover,
                    bookURL: activeResult.bookURL,
                    tocURL: mergedTocURL,
                    latestChapter: mergedLatest,
                    sourceName: activeResult.sourceName,
                    sourceIdentifier: activeResult.sourceIdentifier,
                    sourceType: activeResult.sourceType
                )
                detailKindTags = info.kindTags
            }

            // If user already added or opened the book while TOC/bookInfo was loading, sync metadata & chapters
            if let existing = existingBook ?? existingPreviewBook {
                syncMetadataIfNeeded(existing)
            }
        } catch is CancellationError {
            // View dismissed or switched source before completion
        } catch {
            guard tocLoadGeneration == generation else { return }
            errorMessage = error.localizedDescription
        }
    }

    /// Prepares a book for immediate reading/watching/listening without adding it to the bookshelf.
    /// If already on the shelf, returns the existing shelf book; otherwise creates/reuses a preview-only book.
    private func prepareBookForOpen() -> Book? {
        if let existing = existingBook {
            syncMetadataIfNeeded(existing)
            return existing
        }
        if let preview = existingPreviewBook {
            syncMetadataIfNeeded(preview)
            return preview
        }
        return createBookRecord(isPreviewOnly: true)
    }

    private func ensureBookInShelf() -> Book? {
        if let existing = existingBook {
            syncMetadataIfNeeded(existing)
            return existing
        }
        if let preview = existingPreviewBook {
            syncMetadataIfNeeded(preview)
            BookshelfPreviewCoordinator.promoteToBookshelf(preview, in: modelContext)
            return preview
        }
        if let created = createBookRecord(isPreviewOnly: nil) {
            BookshelfPreviewCoordinator.notifyLegadoShelfEvent("addBookShelf", for: created, in: modelContext)
            return created
        }
        return nil
    }

    private func syncMetadataIfNeeded(_ book: Book) {
        var didMutate = false
        let targetType = resolvedTargetSourceType
        if targetType != book.sourceType && targetType != .legadoSource {
            book.sourceType = targetType
            didMutate = true
        }
        if book.tocURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !activeResult.tocURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            book.tocURL = activeResult.tocURL
            didMutate = true
        }
        if book.author.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !activeResult.author.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            book.author = activeResult.author
            didMutate = true
        }
        if book.intro.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !activeResult.intro.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            book.intro = activeResult.intro
            didMutate = true
        }
        if (book.coverRemoteURL?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true),
           let cover = activeResult.coverURL,
           !cover.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            book.coverRemoteURL = cover
            didMutate = true
        }
        if book.chapters.isEmpty && !chapters.isEmpty {
            attachChapters(chapters, to: book)
        } else if didMutate {
            try? modelContext.save()
        }
    }

    private func createBookRecord(isPreviewOnly: Bool?) -> Book? {
        let book = Book(
            title: activeResult.title,
            author: activeResult.author,
            intro: activeResult.intro,
            sourceType: resolvedTargetSourceType,
            sourceIdentifier: activeResult.sourceIdentifier,
            bookURL: activeResult.bookURL,
            tocURL: activeResult.tocURL,
            coverRemoteURL: activeResult.coverURL,
            totalChapters: chapters.count,
            isPreviewOnly: isPreviewOnly
        )
        modelContext.insert(book)
        for meta in chapters {
            let chapter = Chapter(
                index: meta.index,
                title: meta.title,
                url: meta.url,
                byteOffset: meta.byteOffset,
                byteLength: meta.byteLength,
                book: book
            )
            modelContext.insert(chapter)
        }
        do {
            try modelContext.save()
            return book
        } catch {
            modelContext.delete(book)
            shelfFeedback = "打开书籍失败：\(error.localizedDescription)"
            return nil
        }
    }

    private func attachChapters(_ metas: [ChapterMeta], to book: Book) {
        for meta in metas {
            let chapter = Chapter(
                index: meta.index,
                title: meta.title,
                url: meta.url,
                byteOffset: meta.byteOffset,
                byteLength: meta.byteLength,
                book: book
            )
            modelContext.insert(chapter)
        }
        book.totalChapters = metas.count
        book.recalculateUnreadChapters()
        try? modelContext.save()
    }
}
