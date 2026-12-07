import Foundation
import Observation
import SwiftData
import UIKit

struct AdjacentPagePreview: @unchecked Sendable {
    let chapterIndex: Int
    let chapterTitle: String
    let chapterProgressText: String
    let pageIndex: Int
    let pageCount: Int
    let pageAttributedText: NSAttributedString
}

@Observable
@MainActor
final class ReaderViewModel {
    let book: Book
    private let modelContext: ModelContext
    private let settings: ReaderSettingsStore
    private let apiConfigSnapshot: CustomAPISettingsSnapshot
    private let chapterResolver: (@MainActor (Chapter) async throws -> ParsedStructuredChapter)?
    private let chapterListResolver: (@MainActor () async throws -> [ChapterMeta])?
    private let privacyStateProvider: (@MainActor () -> (isLocked: Bool, generation: UInt64))?
    private let now: () -> Date
    private var environmentPrivacyLocked = false
    @ObservationIgnored private var observedLivePrivacyGeneration: UInt64?
    @ObservationIgnored private(set) var privacyGeneration: UInt64 = 0

    var isPrivacyLocked: Bool {
        environmentPrivacyLocked || privacyStateProvider?().isLocked == true
    }

    var chapters: [Chapter] = []
    var currentChapterIndex: Int = 0
    var currentPageIndex: Int = 0
    var currentCharOffset: Int = 0

    var currentChapterTitle: String = ""
    var currentChapterText: String = ""
    private var rawChapterTitle: String = ""
    private var rawChapterText: String = ""
    private var baseChapterComments: ChapterCommentsBundle = .empty
    var chapterComments: ChapterCommentsBundle = .empty
    var currentChapterLocalNotes: [LocalReaderNote] = []
    /// Permanent user highlight ink hex keyed by 0-based body paragraph index.
    var paragraphHighlights: [Int: String] = [:]
    var fullAttributedText: NSAttributedString = NSAttributedString()
    private(set) var activeTypographyConfig: ReaderTypographyConfig
    let verticalStyling = ReaderParagraphStyler()
    var pageSlices: [PageSlice] = []
    var renderToken: UUID = UUID()
    var previousChapterLastPage: AdjacentPagePreview? = nil
    var nextChapterFirstPage: AdjacentPagePreview? = nil

    var hasPreviousChapter: Bool { currentChapterIndex > 0 }
    var hasNextChapter: Bool { currentChapterIndex + 1 < chapters.count }

    var isLoading: Bool = false
    var errorMessage: String?
    private var isChapterLoadInFlight = false
    private var hasPaginationError = false
    private static let paginationErrorMessage = "正文排版失败，请调整字体或页边距后重试"
    var viewportSize: CGSize = .zero

    /// Populated when a `.legadoSource` chapter returns a playable audio stream URL (e.g., aggregate
    /// multi-mode sources switched to 听书) so `ReaderView` immediately hands off to `AudiobookPlayerView`.
    var detectedAudioStream: LegadoProvider.ResolvedAudioStream? = nil
    var detectedMangaImages: [LegadoProvider.ResolvedMangaImage]? = nil
    var detectedVideoStream: LegadoProvider.ResolvedVideoStream? = nil

    /// Batch offline caching progress for online books.
    var isBatchCaching: Bool = false
    var batchCacheCompleted: Int = 0
    var batchCacheTotal: Int = 0
    var isRefreshingTOC: Bool = false
    var tocRefreshMessage: String? = nil

    /// Only the latest chapter request can commit a completed candidate.
    private var chapterLoadGeneration: UInt64 = 0
    /// Bumped on every source switch. The switch recreates every `Chapter` entity, so results that
    /// were fetched for the old source must be dropped instead of landing on same-index chapters.
    private var sourceGeneration: UInt64 = 0
    private var renderedChapterIndex: Int?
    private var visibleAIParagraphs: [Int: String] = [:]
    /// When `true` (used by live `ReaderView`), intra-chapter page turns debounce SwiftData writes
    /// so rapid flipping performs zero disk I/O and never triggers background bookshelf `@Query` reloads.
    /// Chapter changes, bookmarks, backgrounding, and `onDisappear` flush immediately via `flushProgressSave()`.
    @ObservationIgnored var deferIntraChapterPersistence: Bool = false
    @ObservationIgnored private var progressSaveTask: Task<Void, Never>?
    @ObservationIgnored private var hasPendingProgressSave: Bool = false

    private var preloadTask: Task<Void, Never>?
    private var typographyTask: Task<Void, Never>?
    private var batchCacheTask: Task<Void, Never>?

    init(
        book: Book,
        modelContext: ModelContext,
        settings: ReaderSettingsStore,
        apiConfigSnapshot: CustomAPISettingsSnapshot = CustomAPISettingsSnapshot(baseURL: "", bearerToken: "", useMockMode: true, isEnabled: true),
        chapterResolver: (@MainActor (Chapter) async throws -> ParsedStructuredChapter)? = nil,
        chapterListResolver: (@MainActor () async throws -> [ChapterMeta])? = nil,
        privacyStateProvider: (@MainActor () -> (isLocked: Bool, generation: UInt64))? = nil,
        now: @escaping () -> Date = Date.init
    ) {
        self.book = book
        self.modelContext = modelContext
        self.settings = settings
        self.apiConfigSnapshot = apiConfigSnapshot
        self.chapterResolver = chapterResolver
        self.chapterListResolver = chapterListResolver
        self.privacyStateProvider = privacyStateProvider
        self.observedLivePrivacyGeneration = privacyStateProvider?().generation
        self.activeTypographyConfig = settings.typographyConfig(forBookTitle: book.title)
        self.chapters = book.sortedChapters
        self.now = now
        self.currentChapterIndex = min(max(0, book.currentChapterIndex), max(0, chapters.count - 1))
        self.currentCharOffset = max(0, book.currentCharOffset)
        TXTReaderInvalidation.register(self)
    }

    func invalidateTXTDirectory() {
        chapterLoadGeneration &+= 1
        preloadTask?.cancel()
        typographyTask?.cancel()
        cancelBatchCache()
        isChapterLoadInFlight = false
        isLoading = false
        renderedChapterIndex = nil
        previousChapterLastPage = nil
        nextChapterFirstPage = nil
        fullAttributedText = NSAttributedString()
        pageSlices = []
        rawChapterText = ""
        currentChapterText = ""
        renderToken = UUID()
    }

    func reloadTXTDirectory() async {
        chapters = book.sortedChapters
        currentChapterIndex = book.currentChapterIndex
        currentCharOffset = book.currentCharOffset
        await loadChapter(at: currentChapterIndex, targetCharOffset: currentCharOffset)
    }

    /// Unlocking permits new explicit requests; work started before the lock remains invalid.
    func setPrivacyLocked(_ locked: Bool) {
        guard locked != environmentPrivacyLocked else { return }
        environmentPrivacyLocked = locked
        guard locked else { return }
        invalidatePrivacyWork()
    }

    /// Samples the live owner before capturing or validating an operation's epoch.
    /// A missed environment lock/unlock cycle invalidates old work without latching a local lock.
    func currentPrivacyGeneration() -> UInt64 {
        if let state = privacyStateProvider?(), state.generation != observedLivePrivacyGeneration {
            observedLivePrivacyGeneration = state.generation
            invalidatePrivacyWork()
        }
        if isPrivacyLocked { showPrivacyPausedErrorIfNeeded() }
        return privacyGeneration
    }

    private func invalidatePrivacyWork() {
        privacyGeneration &+= 1
        chapterLoadGeneration &+= 1
        preloadTask?.cancel()
        typographyTask?.cancel()
        progressSaveTask?.cancel()
        hasPendingProgressSave = false
        cancelBatchCache()
        isChapterLoadInFlight = false
        isLoading = false
        isRefreshingTOC = false
        showPrivacyPausedErrorIfNeeded()
    }

    private func showPrivacyPausedErrorIfNeeded() {
        if currentChapterText.isEmpty, detectedAudioStream == nil,
           detectedMangaImages == nil, detectedVideoStream == nil, errorMessage == nil {
            errorMessage = "阅读已暂停，请重试"
        }
    }

    private func canContinue(privacyGeneration generation: UInt64) -> Bool {
        generation == currentPrivacyGeneration() && !isPrivacyLocked && !Task.isCancelled
    }

    private func checkPrivacyGeneration(_ generation: UInt64) throws {
        guard canContinue(privacyGeneration: generation) else { throw CancellationError() }
    }

    var chapterProgressText: String {
        guard !chapters.isEmpty else { return "0%" }
        let percent = Double(currentChapterIndex + 1) / Double(chapters.count) * 100
        return String(format: "%.1f%%", percent)
    }

    var isCurrentPositionBookmarked: Bool {
        book.bookmarks.contains {
            ($0.positionKind == .textUTF16 || ($0.positionKind == nil && book.sourceType != .localTXT)) && $0.chapterIndex == currentChapterIndex && abs($0.charOffset - currentCharOffset) < 120
        }
    }

    func loadInitialChapter() async {
        let generation = currentPrivacyGeneration()
        guard canContinue(privacyGeneration: generation) else { return }
        if chapters.isEmpty {
            chapters = book.sortedChapters
        }
        if chapters.isEmpty && (book.sourceType == .legadoSource || book.sourceType == .customAPI) {
            await fetchMissingOnlineChapters()
        }
        guard canContinue(privacyGeneration: generation) else { return }
        guard !chapters.isEmpty else {
            if errorMessage == nil {
                errorMessage = "当前书籍没有可阅读的章节"
            }
            return
        }
        let targetIndex = min(max(0, currentChapterIndex), chapters.count - 1)
        await loadChapter(at: targetIndex, targetCharOffset: currentCharOffset, jumpToLastPage: false)
    }

    private func fetchMissingOnlineChapters() async {
        let generation = currentPrivacyGeneration()
        guard canContinue(privacyGeneration: generation) else { return }
        isLoading = true
        errorMessage = nil
        defer { if generation == privacyGeneration { isLoading = false } }

        let descriptor = BookDescriptor(book: book)
        do {
            let fetched: [ChapterMeta]
            if let chapterListResolver {
                fetched = try await chapterListResolver()
            } else {
                switch book.sourceType {
                case .customAPI:
                    fetched = try await CustomAPIProvider(config: apiConfigSnapshot).fetchChapters(for: descriptor)
                case .legadoSource, .legadoAudio, .legadoManga, .legadoVideo:
                    let sourceURL = book.sourceIdentifier
                    let query = FetchDescriptor<BookSourceRecord>(
                        predicate: #Predicate { $0.sourceURL == sourceURL }
                    )
                    guard let record = try? modelContext.fetch(query).first,
                          let source = record.parsedSource else {
                        throw BookProviderError.notConfigured("未找到该书对应的书源 3.0 配置")
                    }
                    fetched = try await LegadoProvider(source: source).fetchChapters(for: descriptor)
                case .localTXT, .localEPUB, .localAudio, .localPDF, .localCBZ:
                    fetched = []
                }
            }

            guard canContinue(privacyGeneration: generation) else { return }
            guard !fetched.isEmpty else {
                errorMessage = "暂未拉取到章节目录，请重试或检查书源配置"
                return
            }

            var created: [Chapter] = []
            created.reserveCapacity(fetched.count)
            for meta in fetched {
                let ch = Chapter(
                    index: meta.index,
                    title: meta.title,
                    url: meta.url,
                    byteOffset: meta.byteOffset,
                    byteLength: meta.byteLength,
                    book: book
                )
                modelContext.insert(ch)
                created.append(ch)
            }
            book.totalChapters = created.count
            try? modelContext.save()
            chapters = created
        } catch {
            guard canContinue(privacyGeneration: generation) else { return }
            errorMessage = "目录拉取失败：\(error.localizedDescription)"
        }
    }

    @discardableResult
    func loadChapter(at index: Int, targetCharOffset: Int = 0, jumpToLastPage: Bool = false, searchMatch: InBookSearchMatch? = nil) async -> UInt64? {
        let privacyEpoch = currentPrivacyGeneration()
        guard canContinue(privacyGeneration: privacyEpoch), chapters.indices.contains(index) else { return nil }
        typographyTask?.cancel()
        chapterLoadGeneration &+= 1
        let generation = chapterLoadGeneration
        let chapter = chapters[index]
        let directoryConfiguration = book.txtChapterConfigurationData
        let isInstantAvailable = (book.sourceType == .localTXT || book.sourceType == .localEPUB)
            || (chapter.cachedContent?.isEmpty == false)
        isLoading = !isInstantAvailable
        isChapterLoadInFlight = true
        errorMessage = nil
        hasPaginationError = false

        do {
            let structured: ParsedStructuredChapter
            if let chapterResolver {
                structured = try await chapterResolver(chapter)
            } else {
                structured = try await resolveStructuredContent(for: chapter)
            }
            guard generation == chapterLoadGeneration, directoryConfiguration == book.txtChapterConfigurationData else { return nil }
            try checkPrivacyGeneration(privacyEpoch)
            try Task.checkCancellation()

            if book.sourceType.isLegadoBacked {
                let mangaImages = LegadoProvider.detectMangaImageURLs(
                    structured.plainText,
                    baseUrl: book.sourceIdentifier,
                    forceManga: book.isMangaBook || LegadoProvider.isSourceInMangaMode(sourceURL: book.sourceIdentifier)
                )
                if !mangaImages.isEmpty {
                    try Task.checkCancellation()
                    commitMediaHandoff(chapter: chapter, index: index, sourceType: .legadoManga)
                    detectedMangaImages = mangaImages
                    return generation
                }
                if let videoStream = LegadoProvider.detectVideoStreamContent(
                    structured.plainText,
                    baseUrl: book.sourceIdentifier,
                    forceVideo: book.isVideoBook || LegadoProvider.isSourceInVideoMode(sourceURL: book.sourceIdentifier)
                ) {
                    try Task.checkCancellation()
                    commitMediaHandoff(chapter: chapter, index: index, sourceType: .legadoVideo)
                    detectedVideoStream = videoStream
                    return generation
                }
                if let audioStream = LegadoProvider.detectAudioStreamContent(
                    structured.plainText,
                    baseUrl: book.sourceIdentifier
                ) {
                    try Task.checkCancellation()
                    commitMediaHandoff(chapter: chapter, index: index, sourceType: .legadoAudio)
                    detectedAudioStream = audioStream
                    return generation
                }
            }

            // A local CBZ carries its page list in the chapter url; hand off to the existing manga reader.
            if book.sourceType == .localCBZ {
                let urls = LocalCBZProvider().imageURLs(for: book.id, pageList: chapter.url)
                if !urls.isEmpty {
                    try Task.checkCancellation()
                    detectedMangaImages = urls.enumerated().map {
                        LegadoProvider.ResolvedMangaImage(index: $0.offset, url: $0.element, headers: [:])
                    }
                    return generation
                }
            }

            let stripped = TextPaginator.stripDuplicateLeadingTitle(
                chapterTitle: chapter.title, content: structured.plainText, comments: structured.comments
            )
            let prepared = ChapterBodyText.prepare(
                stripped.text, rules: activeReplaceRules(), bookTitle: book.title,
                scriptMode: settings.chineseScriptMode, searchMatch: searchMatch
            )
            let cleaned = prepared.cleanedText
            let title = settings.chineseScriptMode.convert(chapter.title)
            let text = prepared.displayText
            let comments = stripped.comments ?? .empty
            let localState = localNotesAndComments(chapterIndex: index, baseComments: comments)
            let config = settings.typographyConfig(forBookTitle: book.title)
            let attributed = TextPaginator.buildAttributedChapter(
                title: title, content: text, config: config,
                comments: localState.comments, showComments: settings.showInlineComments
            )
            let effectiveSize = viewportSize.width > 40 ? viewportSize : CGSize(width: 390, height: 740)
            let slices = TextPaginator.paginate(attributedText: attributed, pageSize: effectiveSize, config: config)
            guard !slices.isEmpty else { throw BookProviderError.parseError(Self.paginationErrorMessage) }
            try Task.checkCancellation()
            let searchOffset = prepared.searchPosition.flatMap { ChapterBodyText.renderedOffset(for: $0, in: attributed) }
            let page = jumpToLastPage ? slices.count - 1 : TextPaginator.pageIndex(forCharOffset: max(0, searchOffset ?? targetCharOffset), in: slices)

            // The entire candidate is ready. No suspension occurs while committing its visible state.
            activeTypographyConfig = config
            verticalStyling.update(text: text, config: config, accent: settings.readerPalette.accent)
            currentChapterIndex = index
            rawChapterTitle = chapter.title
            currentChapterTitle = title
            rawChapterText = cleaned
            currentChapterText = text
            baseChapterComments = comments
            currentChapterLocalNotes = localState.notes
            paragraphHighlights = localState.highlights
            chapterComments = localState.comments
            activeTypographyConfig = config
        fullAttributedText = attributed
            pageSlices = slices
            currentPageIndex = page
            currentCharOffset = slices[page].range.location
            renderedChapterIndex = index
            visibleAIParagraphs.removeAll()
            renderToken = UUID()
            isChapterLoadInFlight = false
            isLoading = false
            errorMessage = nil
            hasPaginationError = false
            saveProgress()
            schedulePreloadAndAdjacentPages(around: index)
            return generation
        } catch {
            guard generation == chapterLoadGeneration else { return nil }
            isChapterLoadInFlight = false
            isLoading = false
            if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                errorMessage = nil
            } else {
                errorMessage = error.localizedDescription
            }
            return nil
        }
    }

    func loadSearchMatch(_ match: InBookSearchMatch) async {
        await loadChapter(at: match.chapterIndex, searchMatch: match)
    }

    private func commitMediaHandoff(chapter: Chapter, index: Int, sourceType: BookSourceType) {
        currentChapterIndex = index
        rawChapterTitle = chapter.title
        currentChapterTitle = settings.chineseScriptMode.convert(chapter.title)
        chapter.cachedContent = nil
        book.sourceType = sourceType
        book.currentChapterIndex = index
        book.lastReadAt = .now
        isChapterLoadInFlight = false
        isLoading = false
        try? modelContext.save()
    }

    /// Quietly caches the next 2 online chapters and pre-paginates adjacent boundary pages
    /// so horizontal swipe/curl smoothly turns across chapters without getting stuck.
    private func schedulePreloadAndAdjacentPages(around index: Int) {
        let generation = currentPrivacyGeneration()
        guard canContinue(privacyGeneration: generation) else { return }
        preloadTask?.cancel()
        previousChapterLastPage = nil
        nextChapterFirstPage = nil

        preloadTask = Task { [weak self] in
            guard let self, self.canContinue(privacyGeneration: generation) else { return }
            // 1. Build previews immediately for any already-cached / local neighbors
            await self.refreshAdjacentPagePreview(forChapterIndex: index + 1, isNext: true)
            guard self.canContinue(privacyGeneration: generation) else { return }
            await self.refreshAdjacentPagePreview(forChapterIndex: index - 1, isNext: false)
            guard self.canContinue(privacyGeneration: generation) else { return }

            // 2. For online books, quietly cache the next 2 chapters and refresh next-chapter preview once ready
            guard self.book.sourceType == .customAPI || self.book.sourceType == .legadoSource else { return }
            let targets = [index + 1, index + 2].filter { self.chapters.indices.contains($0) }
            for idx in targets {
                guard self.canContinue(privacyGeneration: generation) else { return }
                let ch = self.chapters[idx]
                if ch.cachedContent?.isEmpty != false {
                    _ = try? await self.resolveStructuredContent(for: ch)
                }
                guard self.canContinue(privacyGeneration: generation) else { return }
                if idx == index + 1 {
                    await self.refreshAdjacentPagePreview(forChapterIndex: idx, isNext: true)
                }
            }
        }
    }

    private func refreshAdjacentPagePreview(forChapterIndex targetIndex: Int, isNext: Bool) async {
        let generation = currentPrivacyGeneration()
        guard canContinue(privacyGeneration: generation) else { return }
        guard chapters.indices.contains(targetIndex) else {
            if isNext { nextChapterFirstPage = nil } else { previousChapterLastPage = nil }
            return
        }
        let chapter = chapters[targetIndex]
        // Only build preview from local or already-cached content (never block UI with extra network requests)
        let isReadyLocally = (book.sourceType == .localTXT || book.sourceType == .localEPUB)
            || (chapter.cachedContent?.isEmpty == false)
        guard isReadyLocally else { return }

        guard let structured = try? await resolveStructuredContent(for: chapter) else { return }
        guard canContinue(privacyGeneration: generation) else { return }

        let chapterTitle = chapter.title
        let rawPlainText = structured.plainText
        let rawComments = structured.comments
        let rules = activeReplaceRules()
        let bookTitle = book.title
        let scriptMode = settings.chineseScriptMode
        let config = activeTypographyConfig
        let showComments = settings.showInlineComments
        let effectiveSize = viewportSize.width > 40 ? viewportSize : CGSize(width: 390, height: 740)
        let totalChapters = max(1, chapters.count)

        let preview: AdjacentPagePreview? = await Task.detached(priority: .utility) {
            let stripped = TextPaginator.stripDuplicateLeadingTitle(
                chapterTitle: chapterTitle, content: rawPlainText, comments: rawComments
            )
            let cleaned = ReplaceRuleEngine.apply(rules: rules, to: stripped.text, bookTitle: bookTitle)
            let displayTitle = scriptMode.convert(chapterTitle)
            let displayText = scriptMode.convert(cleaned)
            let attr = TextPaginator.buildAttributedChapter(
                title: displayTitle,
                content: displayText,
                config: config,
                comments: stripped.comments,
                showComments: showComments
            )
            let slices = TextPaginator.paginate(attributedText: attr, pageSize: effectiveSize, config: config)
            guard !slices.isEmpty else { return nil }
            let pageIdx = isNext ? 0 : (slices.count - 1)
            let slice = slices[pageIdx]
            guard NSMaxRange(slice.range) <= attr.length else { return nil }
            let pageAttr = TextPaginator.pageAttributedSubstring(from: attr, range: slice.range)
            let pct = Double(targetIndex + 1) / Double(totalChapters) * 100
            return AdjacentPagePreview(
                chapterIndex: targetIndex,
                chapterTitle: displayTitle,
                chapterProgressText: String(format: "%.1f%%", pct),
                pageIndex: pageIdx,
                pageCount: slices.count,
                pageAttributedText: pageAttr
            )
        }.value

        guard canContinue(privacyGeneration: generation), let preview else { return }
        if isNext {
            nextChapterFirstPage = preview
        } else {
            previousChapterLastPage = preview
        }
    }

    /// Batch caches upcoming chapters (`limit == nil` caches all remaining chapters)
    /// using bounded 4-way concurrency and batched SwiftData saves.
    func startBatchCache(limit: Int?) {
        let generation = currentPrivacyGeneration()
        guard canContinue(privacyGeneration: generation) else { return }
        batchCacheTask?.cancel()
        guard book.sourceType == .customAPI || book.sourceType == .legadoSource else { return }

        let startIndex = max(0, currentChapterIndex)
        let endIndex = limit.map { min(chapters.count, startIndex + $0) } ?? chapters.count
        let pendingItems: [(index: Int, chapterID: UUID, meta: ChapterMeta)] = (startIndex..<endIndex).compactMap { idx in
            let ch = chapters[idx]
            guard ch.cachedContent?.isEmpty != false else { return nil }
            let meta = ChapterMeta(
                index: ch.index,
                title: ch.title,
                url: ch.url,
                byteOffset: ch.byteOffset,
                byteLength: ch.byteLength
            )
            return (idx, ch.id, meta)
        }
        guard !pendingItems.isEmpty else { return }

        let descriptor = BookDescriptor(book: book)
        let sourceType = book.sourceType
        let apiSnapshot = apiConfigSnapshot
        let resolvedLegadoSource: LegadoBookSource? = {
            guard sourceType == .legadoSource else { return nil }
            let sourceURL = book.sourceIdentifier
            let query = FetchDescriptor<BookSourceRecord>(predicate: #Predicate { $0.sourceURL == sourceURL })
            return (try? modelContext.fetch(query).first)?.parsedSource
        }()
        if sourceType == .legadoSource && resolvedLegadoSource == nil { return }

        let capturedSourceGeneration = sourceGeneration
        isBatchCaching = true
        batchCacheCompleted = 0
        batchCacheTotal = pendingItems.count

        batchCacheTask = Task { [weak self] in
            guard let self, self.canContinue(privacyGeneration: generation) else { return }
            defer { if generation == self.privacyGeneration { self.isBatchCaching = false } }

            let maxConcurrency = 4
            var nextCursor = 0
            var unsavedWrites = 0

            await withTaskGroup(of: (Int, UUID, ParsedStructuredChapter?).self) { group in
                func enqueueNext() {
                    guard nextCursor < pendingItems.count else { return }
                    let work = pendingItems[nextCursor]
                    nextCursor += 1
                    group.addTask {
                        let parsed = try? await Self.fetchRemoteStructuredChapter(
                            sourceType: sourceType,
                            descriptor: descriptor,
                            meta: work.meta,
                            apiSnapshot: apiSnapshot,
                            legadoSource: resolvedLegadoSource
                        )
                        return (work.index, work.chapterID, parsed)
                    }
                }

                for _ in 0..<min(maxConcurrency, pendingItems.count) {
                    enqueueNext()
                }

                for await (idx, chapterID, parsed) in group {
                    guard self.canContinue(privacyGeneration: generation) else {
                        group.cancelAll()
                        break
                    }
                    // 换源/目录重建后同一索引可能已指向另一章，必须按源代次与章节身份双重校验。
                    if let parsed, !parsed.plainText.isEmpty,
                       self.sourceGeneration == capturedSourceGeneration,
                       self.chapters.indices.contains(idx),
                       self.chapters[idx].id == chapterID {
                        let ch = self.chapters[idx]
                        ch.cachedContent = parsed.plainText
                        ch.cachedCommentsJSON = self.encodeCommentsJSON(parsed.comments)
                        unsavedWrites += 1
                        if unsavedWrites >= 8 {
                            try? self.modelContext.save()
                            unsavedWrites = 0
                        }
                        if idx == self.currentChapterIndex + 1 {
                            await self.refreshAdjacentPagePreview(forChapterIndex: idx, isNext: true)
                        }
                    }
                    guard self.canContinue(privacyGeneration: generation) else {
                        group.cancelAll()
                        break
                    }
                    self.batchCacheCompleted += 1
                    enqueueNext()
                }
            }

            if unsavedWrites > 0, self.canContinue(privacyGeneration: generation) {
                try? self.modelContext.save()
            }
        }
    }

    private nonisolated static func fetchRemoteStructuredChapter(
        sourceType: BookSourceType,
        descriptor: BookDescriptor,
        meta: ChapterMeta,
        apiSnapshot: CustomAPISettingsSnapshot,
        legadoSource: LegadoBookSource?
    ) async throws -> ParsedStructuredChapter {
        switch sourceType {
        case .customAPI:
            let provider = CustomAPIProvider(config: apiSnapshot)
            let content = try await provider.fetchContent(for: descriptor, chapter: meta)
            try Task.checkCancellation()
            let comments = await provider.fetchComments(for: descriptor, chapter: meta)
            try Task.checkCancellation()
            return ParsedStructuredChapter(plainText: content, comments: comments)
        case .legadoSource, .legadoAudio, .legadoManga, .legadoVideo:
            guard let legadoSource else {
                throw BookProviderError.notConfigured("未找到书源配置")
            }
            return try await LegadoProvider(source: legadoSource).fetchStructuredContent(for: descriptor, chapter: meta)
        case .localTXT, .localEPUB, .localAudio, .localPDF, .localCBZ:
            return ParsedStructuredChapter(plainText: "", comments: .empty)
        }
    }

    func cancelBatchCache() {
        batchCacheTask?.cancel()
        isBatchCaching = false
    }

    /// Re-fetches the latest remote chapter list for online books (preserving cached chapters)
    /// or re-syncs local chapters, updating `chapters` and `tocRefreshMessage`.
    func refreshTOC() async {
        let generation = currentPrivacyGeneration()
        guard canContinue(privacyGeneration: generation), !isRefreshingTOC else { return }
        isRefreshingTOC = true
        tocRefreshMessage = nil
        defer { if generation == privacyGeneration { isRefreshingTOC = false } }

        if book.sourceType == .localTXT || book.sourceType == .localEPUB {
            chapters = book.sortedChapters
            tocRefreshMessage = "目录已同步（共 \(chapters.count) 章）"
            return
        }

        let descriptor = BookDescriptor(book: book)
        do {
            let fetched: [ChapterMeta]
            if let chapterListResolver {
                fetched = try await chapterListResolver()
            } else {
                switch book.sourceType {
                case .customAPI:
                    fetched = try await CustomAPIProvider(config: apiConfigSnapshot).fetchChapters(for: descriptor)
                case .legadoSource, .legadoAudio, .legadoManga, .legadoVideo:
                    let sourceURL = book.sourceIdentifier
                    let query = FetchDescriptor<BookSourceRecord>(
                        predicate: #Predicate { $0.sourceURL == sourceURL }
                    )
                    guard let record = try? modelContext.fetch(query).first,
                          let source = record.parsedSource else {
                        throw BookProviderError.notConfigured("未找到对应书源配置")
                    }
                    fetched = try await LegadoProvider(source: source).fetchChapters(for: descriptor)
                case .localTXT, .localEPUB, .localAudio, .localPDF, .localCBZ:
                    fetched = []
                }
            }

            guard canContinue(privacyGeneration: generation) else { return }
            guard !fetched.isEmpty else {
                tocRefreshMessage = "未获取到章节，请稍后重试"
                return
            }

            let addedCount = book.mergeOnlineDirectory(fetched, in: modelContext, discoveredAt: now())
            try? modelContext.save()
            chapters = book.sortedChapters

            if addedCount > 0 {
                tocRefreshMessage = "已刷新，新增 \(addedCount) 章"
            } else {
                tocRefreshMessage = "已是最新目录（共 \(chapters.count) 章）"
            }
        } catch {
            guard canContinue(privacyGeneration: generation) else { return }
            tocRefreshMessage = "刷新失败：\(error.localizedDescription)"
        }
    }

    func reloadAfterSourceSwitch() async {
        guard canContinue(privacyGeneration: currentPrivacyGeneration()) else { return }
        // 新源会把每个 Chapter 实体全部替换掉：作废进行中的批量缓存及其迟到结果。
        sourceGeneration &+= 1
        cancelBatchCache()
        chapters = book.sortedChapters
        let targetIndex = min(max(0, book.currentChapterIndex), max(0, chapters.count - 1))
        await loadChapter(at: targetIndex, targetCharOffset: 0, jumpToLastPage: false)
    }

    func updateViewportSize(_ size: CGSize) {
        guard size.width.isFinite, size.height.isFinite, size.width > 40, size.height > 80 else { return }
        if abs(size.width - viewportSize.width) > 0.5 || abs(size.height - viewportSize.height) > 0.5 {
            viewportSize = size
            repaginate(preservingOffset: true)
        }
    }

    func applyTypographyChange() {
        guard canContinue(privacyGeneration: currentPrivacyGeneration()) else { return }
        // Debounce continuous slider changes: converting text is cheap, CoreText pagination is not.
        if !rawChapterTitle.isEmpty {
            currentChapterTitle = settings.chineseScriptMode.convert(rawChapterTitle)
        }
        if !rawChapterText.isEmpty {
            currentChapterText = settings.chineseScriptMode.convert(rawChapterText)
        }
        typographyTask?.cancel()
        let generation = chapterLoadGeneration
        typographyTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, generation == self.chapterLoadGeneration else { return }
                self.repaginate(preservingOffset: true)
            }
        }
    }

    func repaginate(preservingOffset: Bool) {
        // Initial layout can arrive before chapter loading. Keep the persisted anchor until real text is ready.
        guard canContinue(privacyGeneration: currentPrivacyGeneration()), renderedChapterIndex != nil else { return }
        let config = settings.typographyConfig(forBookTitle: book.title)
        let attr = TextPaginator.buildAttributedChapter(
            title: currentChapterTitle,
            content: currentChapterText,
            config: config,
            comments: chapterComments,
            showComments: settings.showInlineComments
        )
        let effectiveSize = viewportSize.width > 40 ? viewportSize : CGSize(width: 390, height: 740)
        let slices = TextPaginator.paginate(attributedText: attr, pageSize: effectiveSize, config: config)
        guard !slices.isEmpty else {
            if errorMessage == nil || hasPaginationError {
                errorMessage = Self.paginationErrorMessage
                hasPaginationError = true
            }
            return
        }
        if hasPaginationError, errorMessage == Self.paginationErrorMessage {
            errorMessage = nil
            hasPaginationError = false
        }
        activeTypographyConfig = config
        fullAttributedText = attr
        verticalStyling.update(text: currentChapterText, config: config, accent: settings.readerPalette.accent)
        pageSlices = slices

        if preservingOffset {
            currentPageIndex = TextPaginator.pageIndex(forCharOffset: currentCharOffset, in: pageSlices)
        } else {
            currentPageIndex = 0
        }

        if pageSlices.indices.contains(currentPageIndex) {
            currentCharOffset = pageSlices[currentPageIndex].range.location
        }
        renderToken = UUID()
    }

    func handlePageChanged(to pageIndex: Int) {
        guard canContinue(privacyGeneration: currentPrivacyGeneration()), pageSlices.indices.contains(pageIndex) else { return }
        currentPageIndex = pageIndex
        currentCharOffset = pageSlices[pageIndex].range.location
        if deferIntraChapterPersistence {
            scheduleDebouncedProgressSave()
        } else {
            let shouldTouchTimestamp = Date().timeIntervalSince(book.lastReadAt) >= 30
            saveProgress(updateLastReadAt: shouldTouchTimestamp)
        }
    }

    private func scheduleDebouncedProgressSave() {
        hasPendingProgressSave = true
        progressSaveTask?.cancel()
        let generation = currentPrivacyGeneration()
        progressSaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard let self, !Task.isCancelled, self.canContinue(privacyGeneration: generation) else { return }
            self.flushProgressSave(updateLastReadAt: Date().timeIntervalSince(self.book.lastReadAt) >= 30)
        }
    }

    func flushProgressSave(updateLastReadAt: Bool = true) {
        progressSaveTask?.cancel()
        progressSaveTask = nil
        guard hasPendingProgressSave else { return }
        hasPendingProgressSave = false
        saveProgress(updateLastReadAt: updateLastReadAt)
    }

    var aiReadContextText: String {
        guard renderedChapterIndex == currentChapterIndex, !isLoading else { return "" }
        if settings.pageTurnMode == .vertical {
            let paragraphs = cleanedParagraphs
            return visibleAIParagraphs.keys.sorted().compactMap { index in
                guard paragraphs.indices.contains(index),
                      visibleAIParagraphs[index] == paragraphs[index] else { return nil }
                return paragraphs[index]
            }.joined(separator: "\n")
        }
        guard pageSlices.indices.contains(currentPageIndex) else { return "" }
        return AIReadingContext.readText(from: fullAttributedText, throughUTF16Offset: NSMaxRange(pageSlices[currentPageIndex].range))
    }

    func markVerticalChapterEndVisible(renderToken: UUID) {
        guard settings.pageTurnMode == .vertical, self.renderToken == renderToken,
              renderedChapterIndex == currentChapterIndex else { return }
        saveProgress(finishedChapter: true)
    }

    func markAIParagraphVisible(_ index: Int, text: String) {
        let paragraphs = cleanedParagraphs
        guard renderedChapterIndex == currentChapterIndex, paragraphs.indices.contains(index),
              paragraphs[index] == text else { return }
        visibleAIParagraphs[index] = text
    }

    func turnPageForward() async {
        if currentPageIndex + 1 < pageSlices.count {
            handlePageChanged(to: currentPageIndex + 1)
        } else {
            await goToNextChapter()
        }
    }

    func turnPageBackward() async {
        if currentPageIndex > 0 {
            handlePageChanged(to: currentPageIndex - 1)
        } else {
            await goToPreviousChapter(jumpToLastPage: true)
        }
    }

    func goToNextChapter() async {
        guard currentChapterIndex + 1 < chapters.count else { return }
        await loadChapter(at: currentChapterIndex + 1, targetCharOffset: 0, jumpToLastPage: false)
    }

    func goToPreviousChapter(jumpToLastPage: Bool = true) async {
        guard currentChapterIndex > 0 else { return }
        await loadChapter(at: currentChapterIndex - 1, targetCharOffset: 0, jumpToLastPage: jumpToLastPage)
    }

    func toggleBookmark() {
        if let existing = book.bookmarks.first(where: {
            ($0.positionKind == .textUTF16 || ($0.positionKind == nil && book.sourceType != .localTXT)) && $0.chapterIndex == currentChapterIndex && abs($0.charOffset - currentCharOffset) < 120
        }) {
            modelContext.delete(existing)
        } else {
            let excerpt: String
            if pageSlices.indices.contains(currentPageIndex), !pageSlices[currentPageIndex].plainTextPreview.isEmpty {
                excerpt = pageSlices[currentPageIndex].plainTextPreview
            } else {
                excerpt = String(currentChapterText.prefix(60)).replacingOccurrences(of: "\n", with: " ")
            }
            let bookmark = Bookmark(
                chapterIndex: currentChapterIndex,
                chapterTitle: currentChapterTitle,
                charOffset: currentCharOffset,
                excerpt: excerpt,
                book: book,
                positionKind: .textUTF16
            )
            modelContext.insert(bookmark)
        }
        try? modelContext.save()
    }

    func deleteBookmark(_ bookmark: Bookmark) {
        modelContext.delete(bookmark)
        try? modelContext.save()
    }

    func jumpToBookmark(_ bookmark: Bookmark) async {
        if bookmark.positionKind == .audioSeconds || (book.sourceType == .localTXT && bookmark.positionKind == nil) {
            errorMessage = "请先在修复目录中确认这条旧标记的正文位置或朗读段落。"
            return
        }
        if bookmark.positionKind == .ttsParagraph {
            await loadChapter(at: bookmark.chapterIndex, targetCharOffset: 0)
            guard currentChapterIndex == bookmark.chapterIndex else { return }
            let paragraph = bookmark.charOffset - (currentChapterTitle.isEmpty ? 0 : 1)
            if let page = pageIndex(containingParagraph: paragraph) { jumpToPage(page) }
            return
        }
        await loadChapter(at: bookmark.chapterIndex, targetCharOffset: bookmark.charOffset, jumpToLastPage: false)
    }

    // MARK: - Paragraph / God / Chapter Comments & Local Notes

    struct CommentSelection: Identifiable {
        let anchor: CommentAnchor
        let chapterID: UUID?
        let chapterGeneration: UInt64
        var id: String { anchor.id }
    }

    func commentSelection(for anchor: CommentAnchor) -> CommentSelection {
        CommentSelection(
            anchor: anchor,
            chapterID: chapters.indices.contains(currentChapterIndex) ? chapters[currentChapterIndex].id : nil,
            chapterGeneration: chapterLoadGeneration
        )
    }

    func commentAnchor(for selection: CommentSelection) -> CommentAnchor? {
        guard selection.chapterGeneration == chapterLoadGeneration,
              chapters.indices.contains(currentChapterIndex),
              selection.chapterID == chapters[currentChapterIndex].id,
              !isPrivacyLocked else { return nil }
        if let anchor = chapterComments.anchors.first(where: { $0.id == selection.anchor.id }) {
            return anchor
        }
        let anchor = selection.anchor
        guard anchor.remoteURL == nil else { return nil }
        if anchor.kind == .chapter, anchor.paragraphIndex == -1,
           anchor.id == "local-chapter-\(currentChapterIndex)" {
            return chapterCommentAnchor()
        }
        if anchor.kind == .paragraph, cleanedParagraphs.indices.contains(anchor.paragraphIndex),
           anchor.id == "local-para-\(anchor.paragraphIndex)" {
            return paragraphCommentAnchor(for: anchor.paragraphIndex, paragraphText: cleanedParagraphs[anchor.paragraphIndex])
        }
        return nil
    }

    func submitLocalNote(_ content: String, for selection: CommentSelection) {
        guard let anchor = commentAnchor(for: selection) else { return }
        addLocalNote(paragraphIndex: anchor.paragraphIndex, excerpt: anchor.previewText, content: content)
    }

    var cleanedParagraphs: [String] {
        currentChapterText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    var chapterGodHighlights: [CommentAnchor] {
        chapterComments.anchors.filter { $0.kind == .godComment }
    }

    var totalChapterCommentCount: Int {
        let chapterCount = chapterComments.chapterAnchor?.count ?? 0
        if chapterCount > 0 { return chapterCount }
        return chapterComments.anchors.reduce(0) { $0 + $1.count }
    }

    func chapterCommentAnchor() -> CommentAnchor {
        if let existing = chapterComments.chapterAnchor {
            return existing
        }
        let localCount = localNotes(for: -1).count
        return CommentAnchor(
            id: "local-chapter-\(currentChapterIndex)",
            paragraphIndex: -1,
            kind: .chapter,
            count: localCount,
            previewText: "",
            remoteURL: nil,
            title: "本章说"
        )
    }

    func paragraphCommentAnchor(for paragraphIndex: Int, paragraphText: String) -> CommentAnchor {
        if let existing = chapterComments.paragraphAnchorsByIndex[paragraphIndex] {
            return existing
        }
        return CommentAnchor(
            id: "local-para-\(paragraphIndex)",
            paragraphIndex: paragraphIndex,
            kind: .paragraph,
            count: localNotes(for: paragraphIndex).count,
            previewText: String(paragraphText.prefix(60)),
            remoteURL: nil,
            title: "段评批注"
        )
    }

    func localNotes(for paragraphIndex: Int) -> [LocalReaderNote] {
        currentChapterLocalNotes.filter { $0.paragraphIndex == paragraphIndex }
    }

    func addLocalNote(paragraphIndex: Int, excerpt: String, content: String) {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let note = LocalReaderNote(
            bookID: book.id,
            chapterIndex: currentChapterIndex,
            paragraphIndex: paragraphIndex,
            paragraphExcerpt: excerpt,
            content: trimmed,
            bookTitle: book.title,
            chapterTitle: currentChapterTitle
        )
        modelContext.insert(note)
        try? modelContext.save()
        reloadLocalNotesAndMergeComments()
        repaginate(preservingOffset: true)
    }

    /// Adds, recolors, or clears a multi-color highlight underline on a paragraph.
    func toggleHighlight(paragraphIndex: Int, paragraphText: String, color: HighlightInkColor) {
        let existing = currentChapterLocalNotes.first {
            $0.paragraphIndex == paragraphIndex && !$0.highlightColorHex.isEmpty
        }
        if let existing {
            if existing.highlightColorHex == color.hex {
                if existing.content.isEmpty {
                    modelContext.delete(existing)
                } else {
                    existing.highlightColorHex = ""
                }
            } else {
                existing.highlightColorHex = color.hex
            }
        } else {
            let note = LocalReaderNote(
                bookID: book.id,
                chapterIndex: currentChapterIndex,
                paragraphIndex: paragraphIndex,
                paragraphExcerpt: paragraphText.trimmingCharacters(in: .whitespacesAndNewlines),
                content: "",
                highlightColorHex: color.hex,
                bookTitle: book.title,
                chapterTitle: currentChapterTitle
            )
            modelContext.insert(note)
        }
        try? modelContext.save()
        reloadLocalNotesAndMergeComments()
    }

    /// Finds which 0-based paginated page contains the given 0-based body paragraph index (for TTS auto-follow).
    func pageIndex(containingParagraph targetParagraphIndex: Int) -> Int? {
        guard targetParagraphIndex >= 0, !pageSlices.isEmpty else { return nil }
        let fullLen = fullAttributedText.length
        for (idx, slice) in pageSlices.enumerated() {
            let clamped = NSIntersectionRange(slice.range, NSRange(location: 0, length: fullLen))
            guard clamped.length > 0 else { continue }
            var found = false
            fullAttributedText.enumerateAttribute(.novelParagraphIndex, in: clamped) { value, _, stop in
                if let pIdx = value as? Int, pIdx == targetParagraphIndex {
                    found = true
                    stop.pointee = true
                }
            }
            if found { return idx }
        }
        return nil
    }

    func jumpToPage(_ targetPageIndex: Int) {
        guard canContinue(privacyGeneration: currentPrivacyGeneration()), pageSlices.indices.contains(targetPageIndex) else { return }
        currentPageIndex = targetPageIndex
        currentCharOffset = pageSlices[targetPageIndex].range.location
        saveProgress()
    }

    func deleteLocalNote(_ note: LocalReaderNote) {
        modelContext.delete(note)
        try? modelContext.save()
        reloadLocalNotesAndMergeComments()
        repaginate(preservingOffset: true)
    }

    /// Adds a one-tap plain-text purification rule scoped to this book and immediately refreshes the chapter.
    func addQuickReplaceRule(for targetText: String) {
        let trimmed = targetText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let shortLabel = String(trimmed.prefix(16))
        let rule = ReplaceRule(
            name: "快捷净化：\(shortLabel)",
            pattern: trimmed,
            replacement: "",
            isRegex: false,
            isEnabled: true,
            scope: book.title
        )
        modelContext.insert(rule)
        try? modelContext.save()

        let cleaned = applyActiveReplaceRules(to: rawChapterText)
        rawChapterText = cleaned
        currentChapterText = settings.chineseScriptMode.convert(cleaned)
        repaginate(preservingOffset: true)
    }

    private func reloadLocalNotesAndMergeComments() {
        let state = localNotesAndComments(chapterIndex: currentChapterIndex, baseComments: baseChapterComments)
        currentChapterLocalNotes = state.notes
        paragraphHighlights = state.highlights
        chapterComments = state.comments
    }

    private func localNotesAndComments(
        chapterIndex targetChapterIndex: Int,
        baseComments: ChapterCommentsBundle
    ) -> (notes: [LocalReaderNote], highlights: [Int: String], comments: ChapterCommentsBundle) {
        let targetBookID = book.id
        let descriptor = FetchDescriptor<LocalReaderNote>(
            predicate: #Predicate { $0.bookID == targetBookID && $0.chapterIndex == targetChapterIndex },
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        let notes = (try? modelContext.fetch(descriptor)) ?? []
        var hiMap: [Int: String] = [:]
        for n in notes where n.paragraphIndex >= 0 && !n.highlightColorHex.isEmpty {
            if hiMap[n.paragraphIndex] == nil {
                hiMap[n.paragraphIndex] = n.highlightColorHex
            }
        }
        var mergedAnchors = baseComments.anchors
        let notesByPara = Dictionary(grouping: notes, by: \.paragraphIndex)

        for (paraIdx, paraNotes) in notesByPara {
            guard !paraNotes.isEmpty else { continue }
            if paraIdx < 0 {
                if let existingIdx = mergedAnchors.firstIndex(where: { $0.kind == .chapter }) {
                    let old = mergedAnchors[existingIdx]
                    mergedAnchors[existingIdx] = CommentAnchor(
                        id: old.id,
                        paragraphIndex: -1,
                        kind: .chapter,
                        count: old.count + paraNotes.count,
                        previewText: old.previewText,
                        remoteURL: old.remoteURL,
                        title: old.title,
                        nativeComments: old.nativeComments
                    )
                } else {
                    mergedAnchors.append(CommentAnchor(
                        id: "local-chapter-\(targetChapterIndex)",
                        paragraphIndex: -1,
                        kind: .chapter,
                        count: paraNotes.count,
                        previewText: "",
                        remoteURL: nil,
                        title: "本章说"
                    ))
                }
            } else {
                if let existingIdx = mergedAnchors.firstIndex(where: { $0.kind == .paragraph && $0.paragraphIndex == paraIdx }) {
                    let old = mergedAnchors[existingIdx]
                    mergedAnchors[existingIdx] = CommentAnchor(
                        id: old.id,
                        paragraphIndex: paraIdx,
                        kind: .paragraph,
                        count: old.count + paraNotes.count,
                        previewText: old.previewText,
                        remoteURL: old.remoteURL,
                        title: old.title,
                        nativeComments: old.nativeComments
                    )
                } else {
                    mergedAnchors.append(CommentAnchor(
                        id: "local-para-\(paraIdx)",
                        paragraphIndex: paraIdx,
                        kind: .paragraph,
                        count: paraNotes.count,
                        previewText: paraNotes.first?.paragraphExcerpt ?? "",
                        remoteURL: nil,
                        title: "段评批注"
                    ))
                }
            }
        }

        return (notes, hiMap, ChapterCommentsBundle(anchors: mergedAnchors))
    }

    private func saveProgress(updateLastReadAt: Bool = true, finishedChapter: Bool? = nil) {
        guard canContinue(privacyGeneration: currentPrivacyGeneration()), !isChapterLoadInFlight, errorMessage == nil else { return }
        progressSaveTask?.cancel()
        progressSaveTask = nil
        hasPendingProgressSave = false
        book.updateUnreadProgress(position: currentChapterIndex,
            finishedChapter: finishedChapter ?? (settings.pageTurnMode != .vertical && !pageSlices.isEmpty && currentPageIndex == pageSlices.count - 1))
        book.currentChapterIndex = currentChapterIndex
        book.currentCharOffset = currentCharOffset
        if updateLastReadAt {
            book.lastReadAt = .now
        }
        try? modelContext.save()
    }

    private func applyActiveReplaceRules(to raw: String) -> String {
        ReplaceRuleEngine.apply(rules: activeReplaceRules(), to: raw, bookTitle: book.title)
    }

    private func activeReplaceRules() -> [ReplaceRuleSnapshot] {
        let descriptor = FetchDescriptor<ReplaceRule>(predicate: #Predicate { $0.isEnabled })
        return ((try? modelContext.fetch(descriptor)) ?? []).map(\.snapshot)
    }

    private func decodeCachedComments(from json: String?) -> ChapterCommentsBundle {
        guard let json, let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(ChapterCommentsBundle.self, from: data) else {
            return .empty
        }
        return decoded
    }

    private func encodeCommentsJSON(_ bundle: ChapterCommentsBundle) -> String? {
        guard !bundle.anchors.isEmpty,
              let data = try? JSONEncoder().encode(bundle) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private func resolveStructuredContent(for chapter: Chapter) async throws -> ParsedStructuredChapter {
        let generation = currentPrivacyGeneration()
        try checkPrivacyGeneration(generation)
        if let cached = chapter.cachedContent, !cached.isEmpty {
            var comments = decodeCachedComments(from: chapter.cachedCommentsJSON)
            if comments.anchors.isEmpty && book.sourceType == .customAPI &&
                (apiConfigSnapshot.useMockMode || book.sourceIdentifier.hasPrefix("mock-")) {
                comments = MockCustomAPIProvider.comments(bookID: book.sourceIdentifier, chapterIndex: chapter.index)
                chapter.cachedCommentsJSON = encodeCommentsJSON(comments)
                try? modelContext.save()
            }
            return ParsedStructuredChapter(plainText: cached, comments: comments)
        }

        let descriptor = BookDescriptor(book: book)
        let meta = ChapterMeta(
            index: chapter.index,
            title: chapter.title,
            url: chapter.url,
            byteOffset: chapter.byteOffset,
            byteLength: chapter.byteLength
        )

        switch book.sourceType {
        case .localTXT:
            let text = try await LocalTXTProvider().fetchContent(for: descriptor, chapter: meta)
            try checkPrivacyGeneration(generation)
            return ParsedStructuredChapter(plainText: text, comments: .empty)
        case .localEPUB:
            let text = try await LocalEPUBProvider().fetchContent(for: descriptor, chapter: meta)
            try checkPrivacyGeneration(generation)
            return ParsedStructuredChapter(plainText: text, comments: .empty)
        case .localAudio:
            throw BookProviderError.parseError("本地音频文件请直接通过有声播放器收听")
        case .localPDF:
            throw BookProviderError.parseError("PDF 请通过 PDF 阅读器打开")
        case .localCBZ:
            // Handled before this switch by the manga hand-off; plain text is never requested.
            return ParsedStructuredChapter(plainText: "", comments: .empty)
        case .customAPI:
            let provider = CustomAPIProvider(config: apiConfigSnapshot)
            let content = try await provider.fetchContent(for: descriptor, chapter: meta)
            try checkPrivacyGeneration(generation)
            let comments = await provider.fetchComments(for: descriptor, chapter: meta)
            try checkPrivacyGeneration(generation)
            chapter.cachedContent = content
            chapter.cachedCommentsJSON = encodeCommentsJSON(comments)
            try? modelContext.save()
            return ParsedStructuredChapter(plainText: content, comments: comments)
        case .legadoSource, .legadoAudio, .legadoManga, .legadoVideo:
            let sourceURL = book.sourceIdentifier
            let descriptorQuery = FetchDescriptor<BookSourceRecord>(
                predicate: #Predicate { $0.sourceURL == sourceURL }
            )
            guard let record = try? modelContext.fetch(descriptorQuery).first,
                  let source = record.parsedSource else {
                throw BookProviderError.notConfigured("未找到该书对应的书源 3.0 配置（可能已被删除）")
            }
            let parsed = try await LegadoProvider(source: source).fetchStructuredContent(for: descriptor, chapter: meta)
            try checkPrivacyGeneration(generation)
            chapter.cachedContent = parsed.plainText
            chapter.cachedCommentsJSON = encodeCommentsJSON(parsed.comments)
            try? modelContext.save()
            return parsed
        }
    }
}
