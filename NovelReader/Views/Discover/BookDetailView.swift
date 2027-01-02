import SwiftData
import SwiftUI
import UIKit

struct BookDetailNavigationTarget: Identifiable, Hashable, Sendable {
    let navigationID = UUID()
    let result: SearchBookResult
    let alternateSources: [SearchBookResult]
    let preloadedSource: LegadoBookSource?

    var id: UUID { navigationID }

    init(
        result: SearchBookResult,
        alternateSources: [SearchBookResult] = [],
        preloadedSource: LegadoBookSource? = nil
    ) {
        self.result = result
        self.alternateSources = alternateSources
        self.preloadedSource = preloadedSource
    }

    static func == (lhs: BookDetailNavigationTarget, rhs: BookDetailNavigationTarget) -> Bool {
        lhs.navigationID == rhs.navigationID
            && lhs.result == rhs.result
            && lhs.alternateSources == rhs.alternateSources
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(navigationID)
        hasher.combine(result)
        hasher.combine(alternateSources)
    }
}

/// Non-observable reference memo that coalesces repeated first-frame SwiftData lookups
/// inside `BookDetailView.body` (before `.task` runs) without mutating `@State` during view updates.
@MainActor
final class BookDetailLookupMemo {
    private let initialPreloadedSource: LegadoBookSource?
    private(set) var sourceKey: String?
    private(set) var legadoSource: LegadoBookSource?
    private(set) var booksKey: String?
    private(set) var matchedBooks: [Book] = []
    private(set) var sourceStoreFetchCount: Int = 0
    private(set) var booksStoreFetchCount: Int = 0

    init(preloadedSource: LegadoBookSource? = nil, initialSourceIdentifier: String = "") {
        self.initialPreloadedSource = preloadedSource
        if let preloadedSource,
           !initialSourceIdentifier.isEmpty,
           preloadedSource.bookSourceUrl == initialSourceIdentifier {
            self.sourceKey = initialSourceIdentifier
            self.legadoSource = preloadedSource
        }
    }

    func resolveSource(
        isLegadoBacked: Bool,
        sourceIdentifier: String,
        in modelContext: ModelContext,
        forceReload: Bool = false
    ) -> LegadoBookSource? {
        guard isLegadoBacked, !sourceIdentifier.isEmpty else {
            sourceKey = sourceIdentifier
            legadoSource = nil
            return nil
        }
        if !forceReload, sourceKey == sourceIdentifier {
            return legadoSource
        }
        sourceStoreFetchCount += 1
        var descriptor = FetchDescriptor<BookSourceRecord>(
            predicate: #Predicate<BookSourceRecord> { $0.sourceURL == sourceIdentifier }
        )
        descriptor.fetchLimit = 1
        let fetched = (try? modelContext.fetch(descriptor).first)?.parsedSource
            ?? (initialPreloadedSource?.bookSourceUrl == sourceIdentifier ? initialPreloadedSource : nil)
        sourceKey = sourceIdentifier
        legadoSource = fetched
        return fetched
    }

    func resolveMatchedBooks(
        lookupKey: String,
        bookURL: String,
        sourceIdentifier: String,
        in modelContext: ModelContext,
        forceReload: Bool = false
    ) -> [Book] {
        if !forceReload, booksKey == lookupKey {
            return matchedBooks.filter { !$0.isDeleted && $0.modelContext != nil }
        }
        booksStoreFetchCount += 1
        var descriptor = FetchDescriptor<Book>(
            predicate: #Predicate<Book> {
                $0.bookURL == bookURL && $0.sourceIdentifier == sourceIdentifier
            }
        )
        descriptor.fetchLimit = 4
        let fetched = (try? modelContext.fetch(descriptor)) ?? []
        booksKey = lookupKey
        matchedBooks = fetched
        return fetched.filter { !$0.isDeleted && $0.modelContext != nil }
    }
}

struct BookDetailView: View {
    @Environment(\.modelContext) var modelContext
    @Environment(\.colorScheme) var colorScheme
    @Environment(ReaderSettingsStore.self) var settings
    @Environment(CustomAPIConfigStore.self) var apiConfig
    @Environment(ThemeManager.self) var themeManager
    @Environment(TTSPlayer.self) var ttsPlayer

    let result: SearchBookResult
    let alternateSources: [SearchBookResult]

    @State var activeResult: SearchBookResult
    @State var discoveredSources: [SearchBookResult]
    @State var detailWordCount: String?
    @State var detailStatus: String?
    @State var detailRankBadge: String?
    @State var detailKindTags: [String] = []
    @State var chapters: [ChapterMeta] = []
    @State var isLoadingChapters = false
    @State var errorMessage: String?
    @State var shelfFeedback: String?
    @State var readerBook: Book?
    @State var mangaBook: Book?
    @State var videoBook: Book?
    @State var showAudioPlayer = false
    @State var isStartingTTS = false
    @State var showSourceLogin = false
    @State var showSourcePicker = false
    @State var showFullTOC = false
    @State var showCustomizer = false
    @State var introExpanded = false
    @State var aiAnalysis: BookDetailAIAnalysis?
    @State var isLoadingAI = false
    @State var aiErrorMessage: String?
    @State var tocLoadTask: Task<Void, Never>?
    @State var tocLoadGeneration = UUID()
    @State var relatedSeasons: [DramaSeasonItem] = []
    @State var isLoadingSeasons = false
    @State var seasonSearchTask: Task<Void, Never>?
    @State var containerWidth: CGFloat = 390
    @State var lookupMemo: BookDetailLookupMemo
    @State var lookupRevision: Int = 0
    @State var fallbackAnchorBookID = UUID()
    @Namespace var detailNamespace

    var isTwoColumnLayout: Bool {
        AdaptiveLayoutMetrics.isBookDetailTwoColumn(width: containerWidth)
    }

    init(
        result: SearchBookResult,
        alternateSources: [SearchBookResult] = [],
        preloadedSource: LegadoBookSource? = nil
    ) {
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
        self._discoveredSources = State(initialValue: merged)
        let seedMeta = LegadoBookInfoMetadata(kind: result.kind, wordCount: result.wordCount)
        self._detailWordCount = State(initialValue: result.wordCount)
        self._detailStatus = State(initialValue: seedMeta.parsedStatus)
        self._detailRankBadge = State(initialValue: seedMeta.parsedRankBadge)
        self._detailKindTags = State(initialValue: seedMeta.displayTags)
        self._lookupMemo = State(
            initialValue: BookDetailLookupMemo(
                preloadedSource: preloadedSource,
                initialSourceIdentifier: result.sourceIdentifier
            )
        )
    }

    var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var detailConfig: BookDetailThemeConfig {
        themeManager.activePack.resolvedBookDetail
    }

    var resolvedStyle: ResolvedBookDetailStyle {
        BookDetailCSSResolver.resolve(config: detailConfig, isDark: colorScheme == .dark)
    }

    var cardRadius: CGFloat {
        resolvedStyle.cardCornerRadius ?? 20
    }

    var activeLookupKey: String {
        "\(activeResult.sourceIdentifier)|\(activeResult.bookURL)"
    }

    func refreshCachedLookup(force: Bool = true) {
        let sourceKey = activeResult.sourceIdentifier
        let key = activeLookupKey
        let needsSourceFetch = force || lookupMemo.sourceKey != sourceKey
        let needsBooksFetch = force || lookupMemo.booksKey != key
        guard needsSourceFetch || needsBooksFetch else { return }

        if needsSourceFetch {
            _ = lookupMemo.resolveSource(
                isLegadoBacked: activeResult.sourceType.isLegadoBacked,
                sourceIdentifier: sourceKey,
                in: modelContext,
                forceReload: force
            )
        }
        if needsBooksFetch {
            _ = lookupMemo.resolveMatchedBooks(
                lookupKey: key,
                bookURL: activeResult.bookURL,
                sourceIdentifier: sourceKey,
                in: modelContext,
                forceReload: force
            )
        }
        lookupRevision &+= 1
    }

    var matchingLegadoSource: LegadoBookSource? {
        _ = lookupRevision
        return lookupMemo.resolveSource(
            isLegadoBacked: activeResult.sourceType.isLegadoBacked,
            sourceIdentifier: activeResult.sourceIdentifier,
            in: modelContext,
            forceReload: false
        )
    }

    var matchingLegadoProvider: LegadoProvider? {
        matchingLegadoSource.map { LegadoProvider(source: $0) }
    }

    func fetchMatchingBooks() -> [Book] {
        _ = lookupRevision
        return lookupMemo.resolveMatchedBooks(
            lookupKey: activeLookupKey,
            bookURL: activeResult.bookURL,
            sourceIdentifier: activeResult.sourceIdentifier,
            in: modelContext,
            forceReload: false
        )
    }

    var existingBook: Book? {
        fetchMatchingBooks().first { $0.isInBookshelf && matchesActiveResult($0) }
    }

    var existingPreviewBook: Book? {
        fetchMatchingBooks().first { !$0.isInBookshelf && matchesActiveResult($0) }
    }

    func matchesActiveResult(_ book: Book) -> Bool {
        let compatibleType = book.sourceType == activeResult.sourceType
            || (book.sourceType.isLegadoBacked && activeResult.sourceType.isLegadoBacked)
        return compatibleType
            && book.sourceIdentifier == activeResult.sourceIdentifier
            && book.bookURL == activeResult.bookURL
    }

    var expectedMediaCategory: BookMediaCategory {
        let source = matchingLegadoSource
        let shelfBook = existingBook
        if activeResult.sourceType.isAudio
            || source?.isAudioSource == true
            || shelfBook?.isAudioBook == true
            || LegadoProvider.isAudioBookResult(activeResult, chapters: chapters) {
            return .audio
        }
        if activeResult.sourceType.isManga
            || source?.isMangaSource == true
            || shelfBook?.isMangaBook == true
            || LegadoProvider.isMangaBookResult(activeResult, chapters: chapters) {
            return .manga
        }
        if activeResult.sourceType.isVideo
            || source?.isVideoSource == true
            || shelfBook?.isVideoBook == true
            || LegadoProvider.isVideoBookResult(activeResult, chapters: chapters) {
            return .video
        }
        return .novel
    }

    var isAudioTarget: Bool { expectedMediaCategory == .audio }
    var isMangaTarget: Bool { expectedMediaCategory == .manga }
    var isVideoTarget: Bool { expectedMediaCategory == .video }

    var resolvedTargetSourceType: BookSourceType {
        guard activeResult.sourceType.isLegadoBacked else { return activeResult.sourceType }
        switch expectedMediaCategory {
        case .audio: return .legadoAudio
        case .manga: return .legadoManga
        case .video: return .legadoVideo
        case .novel: return activeResult.sourceType
        }
    }

    var mediaKindLabel: String {
        switch expectedMediaCategory {
        case .audio: return "有声"
        case .manga: return "漫画"
        case .video: return "影视"
        case .novel: return "小说"
        }
    }

    var primaryOpenLabel: String {
        switch expectedMediaCategory {
        case .audio: return "立即听书"
        case .manga: return "开始看漫"
        case .video: return "立即追剧"
        case .novel:
            if let book = existingBook, (book.currentChapterIndex > 0 || book.currentCharOffset > 0) {
                return "继续阅读"
            }
            return "立即阅读"
        }
    }

    var primaryOpenIcon: String {
        switch expectedMediaCategory {
        case .audio: return "headphones"
        case .manga: return "photo.on.rectangle.angled"
        case .video: return "play.rectangle.fill"
        case .novel: return "book.pages.fill"
        }
    }

    var supportsCommentsCard: Bool {
        matchingLegadoProvider?.supportsCustomButtonAction == true
    }

    var aiCacheKey: String {
        "\(activeResult.sourceIdentifier)|\(activeResult.bookURL)|\(activeResult.title)"
    }

    var primaryCategorySubtitle: String {
        let nonRank = detailKindTags.filter { $0 != detailRankBadge }
        if !nonRank.isEmpty {
            return nonRank.prefix(2).joined(separator: " · ")
        }
        return mediaKindLabel
    }

    var latestChapterDisplay: String {
        if let last = chapters.last?.title, !last.isEmpty { return last }
        if let latest = activeResult.latestChapter, !latest.isEmpty { return latest }
        return isLoadingChapters ? "正在解析最新章…" : "查看全部章节"
    }

    var templateValues: BookDetailTemplateValues {
        BookDetailTemplateValues(
            title: activeResult.title,
            author: activeResult.author.isEmpty ? "佚名" : activeResult.author,
            wordCount: detailWordCount ?? "",
            status: detailStatus ?? mediaKindLabel,
            chapterCount: chapters.isEmpty ? "" : "\(chapters.count)\(expectedMediaCategory.unitLabel)",
            latestChapter: latestChapterDisplay,
            sourceName: activeResult.sourceName,
            sourceCount: "\(discoveredSources.count)个书源",
            rankBadge: detailRankBadge ?? "",
            tags: detailKindTags,
            intro: BookDetailUseWebIntroHelper.plainText(from: activeResult.intro),
            coverDataURL: ""
        )
    }

    func makeDetailMainStage() -> some View {
        ZStack {
            StudyCanvasBackgroundView(palette: palette).ignoresSafeArea()

            if isTwoColumnLayout {
                HStack(alignment: .top, spacing: 20) {
                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 14) {
                            renderModule(.hero, style: resolvedStyle)
                            if let shelfFeedback {
                                shelfFeedbackPill(shelfFeedback)
                            }
                            bottomLiquidGlassDock
                        }
                        .padding(.top, 12)
                        .padding(.bottom, 24)
                    }
                    .frame(width: 344)

                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            moduleFeed(excludingHero: true)
                        }
                        .padding(.top, 12)
                        .padding(.bottom, 36)
                    }
                    .frame(maxWidth: .infinity)
                }
                .adaptiveCenteredContent(maxWidth: 1080)
                .padding(.horizontal, 20)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        moduleFeed(excludingHero: false)
                        if let shelfFeedback {
                            shelfFeedbackPill(shelfFeedback)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 32)
                }
            }
        }
        .animation(AppMotion.snappy, value: shelfFeedback)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            if newWidth > 0, abs(containerWidth - newWidth) > 2 {
                containerWidth = newWidth
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !isTwoColumnLayout {
                bottomLiquidGlassDock
            }
        }
        .navigationTitle("书籍详情")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                topMoreMenu
            }
        }
        .task(id: "\(activeResult.sourceIdentifier)|\(activeResult.bookURL)") {
            refreshCachedLookup(force: false)
            aiAnalysis = BookDetailAICharacterService.shared.cached(for: aiCacheKey)
            aiErrorMessage = nil
            tocLoadTask?.cancel()
            tocLoadTask = nil
            discoverRelatedSeasonsIfNeeded()
            if let existing = existingBook, !existing.chapters.isEmpty {
                tocLoadGeneration = UUID()
                isLoadingChapters = false
                chapters = existing.sortedChapters.map {
                    ChapterMeta(index: $0.index, title: $0.title, url: $0.url, byteOffset: $0.byteOffset, byteLength: $0.byteLength)
                }
                if detailWordCount == nil && detailKindTags.isEmpty && detailConfig.autoPreloadTOC {
                    await loadChapters(preserveExistingChaptersOnError: true)
                }
            } else if detailConfig.autoPreloadTOC {
                await loadChapters(preserveExistingChaptersOnError: false)
            }
        }
        .onDisappear {
            tocLoadTask?.cancel()
            tocLoadTask = nil
            seasonSearchTask?.cancel()
            seasonSearchTask = nil
        }
    }

    var body: some View {
        let content = AnyView(makeDetailMainStage())

        let detailZoomID = "detail-cover-\(activeResult.id)"
        return content
            .fullScreenCover(item: $readerBook, onDismiss: { refreshCachedLookup() }) { book in
                ReaderView(book: book, onRequestClose: {
                    if UIAccessibility.isReduceMotionEnabled {
                        readerBook = nil
                    } else {
                        BookTransitionOverlayStore.shared.startClosing(
                            book: book,
                            zoomSourceID: detailZoomID,
                            isManga: false,
                            to3DSpine: false
                        ) {
                            var tx = Transaction()
                            tx.disablesAnimations = true
                            withTransaction(tx) { readerBook = nil }
                        }
                    }
                })
                .id(book.id)
                .navigationTransition(.zoom(sourceID: detailZoomID, in: detailNamespace))
            }
            .fullScreenCover(item: $mangaBook, onDismiss: { refreshCachedLookup() }) { book in
                MangaReaderView(book: book, onRequestClose: {
                    if UIAccessibility.isReduceMotionEnabled {
                        mangaBook = nil
                    } else {
                        BookTransitionOverlayStore.shared.startClosing(
                            book: book,
                            zoomSourceID: detailZoomID,
                            isManga: true,
                            to3DSpine: false
                        ) {
                            var tx = Transaction()
                            tx.disablesAnimations = true
                            withTransaction(tx) { mangaBook = nil }
                        }
                    }
                })
                .navigationTransition(.zoom(sourceID: detailZoomID, in: detailNamespace))
            }
            .fullScreenCover(item: $videoBook, onDismiss: { refreshCachedLookup() }) { book in
                VideoPlayerView(book: book)
                    .navigationTransition(.zoom(sourceID: detailZoomID, in: detailNamespace))
            }
            .fullScreenCover(isPresented: $showAudioPlayer, onDismiss: { refreshCachedLookup() }) {
                AudiobookPlayerView { showAudioPlayer = false }
                    .navigationTransition(.zoom(sourceID: detailZoomID, in: detailNamespace))
            }
            .sheet(isPresented: $showFullTOC) {
                BookDetailFullTOCSheet(
                    bookTitle: activeResult.title,
                    chapters: chapters,
                    currentChapterIndex: existingBook?.currentChapterIndex,
                    palette: palette,
                    onSelectChapter: { openAtChapter($0) },
                    onReload: { triggerManualTOCReload() }
                )
            }
            .sheet(isPresented: $showCustomizer) {
                BookDetailCustomizeSheet(
                    initialConfig: detailConfig,
                    palette: palette
                )
            }
            .sheet(isPresented: $showSourcePicker) {
                BookDetailSourcePickerSheet(
                    currentResult: activeResult,
                    initialCandidates: discoveredSources,
                    expectedCategory: expectedMediaCategory,
                    palette: palette
                ) { selected, allDiscovered in
                    discoveredSources = allDiscovered
                    if selected.sourceIdentifier != activeResult.sourceIdentifier || selected.bookURL != activeResult.bookURL {
                        switchSource(to: selected)
                    }
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showSourceLogin, onDismiss: { refreshCachedLookup() }) {
                if let src = matchingLegadoSource {
                    NavigationStack {
                        BookSourceLoginView(source: src)
                            .toolbar {
                                ToolbarItem(placement: .topBarTrailing) {
                                    Button("完成") {
                                        showSourceLogin = false
                                        triggerManualTOCReload()
                                    }
                                    .foregroundStyle(palette.accent)
                                }
                            }
                    }
                }
            }
    }

}
