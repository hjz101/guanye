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

struct PrepaginatedChapterCacheEntry: @unchecked Sendable {
    let chapterID: UUID
    let sourceGeneration: UInt64
    let directoryGeneration: UInt64
    let config: ReaderTypographyConfig
    let viewportSize: CGSize
    let scriptMode: ChineseScriptMode
    let showComments: Bool
    let rulesSignature: String
    let cleanedText: String
    let displayTitle: String
    let displayText: String
    let baseComments: ChapterCommentsBundle
    let mergedComments: ChapterCommentsBundle
    let attributedText: NSAttributedString
    let slices: [PageSlice]
}

private struct PreparedChapterLayout: @unchecked Sendable {
    let cleanedText: String
    let displayTitle: String
    let displayText: String
    let baseComments: ChapterCommentsBundle
    let mergedComments: ChapterCommentsBundle
    let attributedText: NSAttributedString
    let slices: [PageSlice]
    let pageIndex: Int
    let scrollCharOffset: Int
}

@Observable
@MainActor
final class ReaderViewModel {
    struct ProgressSnapshot {
        let chapterID: UUID
        let meta: ChapterMeta
        let charOffset: Int
        let finishedChapter: Bool
    }

    struct ReaderJumpOrigin: Equatable, Sendable {
        let chapterIndex: Int
        let chapterTitle: String
        let charOffset: Int
    }

    struct ScrollAnchor: Equatable {
        let id = UUID()
        let chapterIndex: Int
        let renderToken: UUID
        let charOffset: Int
        let startsNewViewport: Bool
    }

    struct VerticalScrollChapterSegment: Identifiable {
        let chapterIndex: Int
        let chapterID: UUID
        let title: String
        let rawText: String
        let displayText: String
        let paragraphs: [ReaderParagraphStyler.Paragraph]
        let baseComments: ChapterCommentsBundle
        let comments: ChapterCommentsBundle
        let localNotes: [LocalReaderNote]
        let highlights: [Int: String]
        let renderToken: UUID
        var id: String { "\(chapterIndex)-\(chapterID.uuidString)" }
    }

    enum VerticalStreamLoadState: Equatable {
        case idle
        case loading
        case failed(String)
    }

    let book: Book
    let modelContext: ModelContext
    let settings: ReaderSettingsStore
    let apiConfigSnapshot: CustomAPISettingsSnapshot
    let chapterResolver: (@MainActor (Chapter) async throws -> ParsedStructuredChapter)?
    let chapterListResolver: (@MainActor () async throws -> [ChapterMeta])?
    private let privacyStateProvider: (@MainActor () -> (isLocked: Bool, generation: UInt64))?
    let now: () -> Date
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
    var rawChapterTitle: String = ""
    var rawChapterText: String = ""
    var baseChapterComments: ChapterCommentsBundle = .empty
    var chapterComments: ChapterCommentsBundle = .empty
    var currentChapterLocalNotes: [LocalReaderNote] = []
    var localNotesRevision: UInt64 = 0
    /// Permanent user highlight ink hex keyed by 0-based body paragraph index.
    var paragraphHighlights: [Int: String] = [:]
    var fullAttributedText: NSAttributedString = NSAttributedString()
    var activeTypographyConfig: ReaderTypographyConfig
    let verticalStyling = ReaderParagraphStyler()
    var verticalHeadSegment: VerticalScrollChapterSegment? = nil
    var verticalTailSegments: [VerticalScrollChapterSegment] = []
    var verticalNextLoadState: VerticalStreamLoadState = .idle
    var verticalStreamResetToken: UUID = UUID()
    /// 0-based active body paragraph index tracked in continuous vertical scroll mode.
    var currentVerticalParagraphIndex: Int = 0
    @ObservationIgnored var activeTailAttributedCache: (chapterIndex: Int, renderToken: UUID, attributed: NSAttributedString)? = nil
    var pageSlices: [PageSlice] = []
    var renderToken: UUID = UUID()
    private(set) var scrollAnchor: ScrollAnchor?
    var pendingVerticalScrollAnchor: ScrollAnchor?
    var applyingVerticalScrollAnchor: ScrollAnchor?
    var previousChapterLastPage: AdjacentPagePreview? = nil
    var nextChapterFirstPage: AdjacentPagePreview? = nil

    var hasPreviousChapter: Bool { currentChapterIndex > 0 }
    var hasNextChapter: Bool { currentChapterIndex + 1 < chapters.count }
    var reachedBookEndSignal: UUID? = nil
    @ObservationIgnored private var lastNotifiedBookEndChapterIndex: Int? = nil

    /// Non-sequential jump-back history (TOC, search, bookmark, foreshadowing, etc.) capped at 8 entries.
    private(set) var jumpBackStack: [ReaderJumpOrigin] = []
    private(set) var jumpBackRevision: UInt64 = 0
    var latestJumpBackOrigin: ReaderJumpOrigin? { jumpBackStack.last }

    nonisolated static func shouldRecordJumpOrigin(
        from previousChapter: Int,
        to targetChapter: Int,
        hasLoadedContent: Bool,
        recordJumpOrigin: Bool
    ) -> Bool {
        recordJumpOrigin && hasLoadedContent && abs(targetChapter - previousChapter) > 1
    }

    func pushJumpBackOrigin(_ origin: ReaderJumpOrigin) {
        if jumpBackStack.last?.chapterIndex == origin.chapterIndex
            && jumpBackStack.last?.charOffset == origin.charOffset {
            return
        }
        jumpBackStack.append(origin)
        if jumpBackStack.count > 8 {
            jumpBackStack.removeFirst(jumpBackStack.count - 8)
        }
        jumpBackRevision &+= 1
    }

    @discardableResult
    func jumpBackToPreviousOrigin() async -> ReaderJumpOrigin? {
        guard let origin = jumpBackStack.popLast() else { return nil }
        jumpBackRevision &+= 1
        _ = await loadChapter(
            at: origin.chapterIndex,
            targetCharOffset: origin.charOffset,
            jumpToLastPage: false,
            recordJumpOrigin: false
        )
        return origin
    }

    func dismissJumpBackHistory() {
        guard !jumpBackStack.isEmpty else { return }
        jumpBackStack.removeAll()
        jumpBackRevision &+= 1
    }

    func notifyReachedBookEnd() {
        guard !chapters.isEmpty, !hasNextChapter else { return }
        guard lastNotifiedBookEndChapterIndex != currentChapterIndex else { return }
        lastNotifiedBookEndChapterIndex = currentChapterIndex
        saveProgress(updateLastReadAt: true, finishedChapter: true)
        reachedBookEndSignal = UUID()
    }

    var isLoading: Bool = false
    var errorMessage: String?
    var isChapterLoadInFlight = false
    var lastFailedChapterIndex: Int? = nil
    var hasPaginationError = false
    static let paginationErrorMessage = "正文排版失败，请调整字体或页边距后重试"
    var viewportSize: CGSize = .zero
    @ObservationIgnored var lastOverflowRepaginationToken: UUID?
    var lastPaginatedViewportSize: CGSize = .zero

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
    var chapterLoadGeneration: UInt64 = 0
    /// Bumped on every source switch. The switch recreates every `Chapter` entity, so results that
    /// were fetched for the old source must be dropped instead of landing on same-index chapters.
    var sourceGeneration: UInt64 = 0
    var directoryGeneration: UInt64 = 0
    var renderedChapterIndex: Int?
    @ObservationIgnored var fullAttributedTextChapterIndex: Int?
    @ObservationIgnored var visibleAIParagraphs: [Int: String] = [:]
    @ObservationIgnored var visibleAIParagraphsByChapter: [Int: [Int: String]] = [:]
    @ObservationIgnored var lastVerticalPositionByChapter: [Int: (paragraphIndex: Int, charOffset: Int)] = [:]
    @ObservationIgnored var cachedCleanedParagraphsText: String?
    @ObservationIgnored var cachedCleanedParagraphs: [String] = []
    @ObservationIgnored var cachedParagraphPageMapToken: UUID?
    @ObservationIgnored var cachedParagraphPageMap: [Int: Int] = [:]
    /// When `true` (used by live `ReaderView`), intra-chapter page turns debounce SwiftData writes
    /// so rapid flipping performs zero disk I/O and never triggers background bookshelf `@Query` reloads.
    /// Chapter changes, bookmarks, backgrounding, and `onDisappear` flush immediately via `flushProgressSave()`.
    @ObservationIgnored var deferIntraChapterPersistence: Bool = false
    @ObservationIgnored var progressSaveTask: Task<Void, Never>?
    @ObservationIgnored var hasPendingProgressSave: Bool = false
    @ObservationIgnored var pendingProgressSnapshot: ProgressSnapshot?
    @ObservationIgnored var prepaginatedNeighbors: [UUID: PrepaginatedChapterCacheEntry] = [:]

    var preloadTask: Task<Void, Never>?
    var typographyTask: Task<Void, Never>?
    var batchCacheTask: Task<Void, Never>?
    @ObservationIgnored var verticalAppendTask: Task<Void, Never>?
    @ObservationIgnored var remoteChapterCommentTask: Task<Void, Never>?
    @ObservationIgnored var activeChapterLoadCancel: (() -> Void)?
    @ObservationIgnored var chapterLoadTimeoutSeconds: Double = 20

    private final class SingleShotRace<Value: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Value, Error>?
        private var result: Result<Value, Error>?

        func attach(_ continuation: CheckedContinuation<Value, Error>) {
            lock.lock()
            if let result {
                lock.unlock()
                continuation.resume(with: result)
            } else {
                self.continuation = continuation
                lock.unlock()
            }
        }

        func finish(_ result: Result<Value, Error>) {
            lock.lock()
            guard self.result == nil else { lock.unlock(); return }
            self.result = result
            let cont = self.continuation
            self.continuation = nil
            lock.unlock()
            cont?.resume(with: result)
        }
    }

    func cancelChapterLoading() {
        chapterLoadGeneration &+= 1
        activeChapterLoadCancel?()
        activeChapterLoadCancel = nil
        preloadTask?.cancel()
        preloadTask = nil
        typographyTask?.cancel()
        verticalAppendTask?.cancel()
        verticalAppendTask = nil
        remoteChapterCommentTask?.cancel()
        remoteChapterCommentTask = nil
        verticalNextLoadState = .idle
        isChapterLoadInFlight = false
        isLoading = false
        errorMessage = nil
        lastFailedChapterIndex = nil
        renderToken = UUID()
    }

    func dismissChapterError() {
        errorMessage = nil
        renderToken = UUID()
    }

    private func runWithChapterTimeout<T: Sendable>(
        seconds: Double,
        operation: @escaping @MainActor () async throws -> T
    ) async throws -> T {
        let clampedSeconds = max(0.05, seconds)
        let race = SingleShotRace<T>()
        let workTask = Task { @MainActor in
            do {
                let value = try await operation()
                race.finish(.success(value))
            } catch {
                race.finish(.failure(error))
            }
        }
        let timeoutTask = Task {
            try? await Task.sleep(for: .seconds(clampedSeconds))
            guard !Task.isCancelled else { return }
            workTask.cancel()
            race.finish(.failure(BookProviderError.networkError("章节加载超时，请点击重试或切换书源")))
        }
        let cancelBoth: @Sendable () -> Void = {
            workTask.cancel()
            timeoutTask.cancel()
            race.finish(.failure(CancellationError()))
        }
        activeChapterLoadCancel?()
        activeChapterLoadCancel = cancelBoth
        defer {
            timeoutTask.cancel()
            workTask.cancel()
        }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                race.attach(continuation)
            }
        } onCancel: {
            cancelBoth()
        }
    }

    init(
        book: Book,
        modelContext: ModelContext,
        settings: ReaderSettingsStore,
        apiConfigSnapshot: CustomAPISettingsSnapshot = CustomAPISettingsSnapshot(baseURL: "", bearerToken: "", isEnabled: true),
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
        self.activeTypographyConfig = settings.typographyConfig(forBookID: book.id, bookTitle: book.title)
        self.chapters = book.sortedChapters
        self.now = now
        self.currentChapterIndex = min(max(0, book.currentChapterIndex), max(0, chapters.count - 1))
        self.currentCharOffset = max(0, book.currentCharOffset)
        TXTReaderInvalidation.register(self)
    }

    func invalidateTXTDirectory() {
        directoryGeneration &+= 1
        prepaginatedNeighbors.removeAll()
        scrollAnchor = nil
        pendingVerticalScrollAnchor = nil
        applyingVerticalScrollAnchor = nil
        chapterLoadGeneration &+= 1
        activeChapterLoadCancel?()
        activeChapterLoadCancel = nil
        preloadTask?.cancel()
        preloadTask = nil
        typographyTask?.cancel()
        verticalAppendTask?.cancel()
        verticalAppendTask = nil
        verticalHeadSegment = nil
        verticalTailSegments = []
        verticalNextLoadState = .idle
        verticalStreamResetToken = UUID()
        cancelBatchCache()
        isChapterLoadInFlight = false
        isLoading = false
        renderedChapterIndex = nil
        fullAttributedTextChapterIndex = nil
        visibleAIParagraphs.removeAll()
        visibleAIParagraphsByChapter.removeAll()
        lastVerticalPositionByChapter.removeAll()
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
        flushProgressSave()
        scrollAnchor = nil
        pendingVerticalScrollAnchor = nil
        applyingVerticalScrollAnchor = nil
        privacyGeneration &+= 1
        chapterLoadGeneration &+= 1
        activeChapterLoadCancel?()
        activeChapterLoadCancel = nil
        preloadTask?.cancel()
        preloadTask = nil
        typographyTask?.cancel()
        verticalAppendTask?.cancel()
        verticalAppendTask = nil
        verticalTailSegments = []
        verticalNextLoadState = .idle
        progressSaveTask?.cancel()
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

    func canContinue(privacyGeneration generation: UInt64) -> Bool {
        generation == currentPrivacyGeneration() && !isPrivacyLocked && !Task.isCancelled
    }

    func checkPrivacyGeneration(_ generation: UInt64) throws {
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
        var directoryEpoch = directoryGeneration
        let sourceEpoch = sourceGeneration
        guard canContinue(privacyGeneration: generation) else { return }
        isLoading = true
        errorMessage = nil
        defer {
            if generation == privacyGeneration, directoryEpoch == directoryGeneration { isLoading = false }
        }

        let descriptor = BookDescriptor(book: book)
        do {
            let fetched: [ChapterMeta] = try await runWithChapterTimeout(seconds: chapterLoadTimeoutSeconds) {
                if let chapterListResolver = self.chapterListResolver {
                    return try await chapterListResolver()
                }
                switch self.book.sourceType {
                case .customAPI:
                    return try await CustomAPIProvider(config: self.apiConfigSnapshot).fetchChapters(for: descriptor)
                case .legadoSource, .legadoAudio, .legadoManga, .legadoVideo:
                    let sourceURL = self.book.sourceIdentifier
                    let query = FetchDescriptor<BookSourceRecord>(
                        predicate: #Predicate { $0.sourceURL == sourceURL }
                    )
                    guard let record = try? self.modelContext.fetch(query).first,
                          let source = record.parsedSource else {
                        throw BookProviderError.notConfigured("未找到该书对应的书源 3.0 配置")
                    }
                    return try await LegadoProvider(source: source).fetchChapters(for: descriptor)
                case .localTXT, .localEPUB, .localAudio, .localPDF, .localCBZ:
                    return []
                }
            }

            guard canContinue(privacyGeneration: generation), directoryGeneration == directoryEpoch,
                  sourceGeneration == sourceEpoch else { return }
            guard !fetched.isEmpty else {
                errorMessage = "暂未拉取到章节目录，请重试或检查书源配置"
                return
            }

            invalidateDirectoryWork()
            directoryEpoch = directoryGeneration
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
            guard canContinue(privacyGeneration: generation), directoryGeneration == directoryEpoch,
                  sourceGeneration == sourceEpoch else { return }
            errorMessage = "目录拉取失败：\(error.localizedDescription)"
        }
    }

    func refreshCurrentChapter() async {
        let generation = currentPrivacyGeneration()
        guard canContinue(privacyGeneration: generation) else { return }
        if chapters.isEmpty {
            await loadInitialChapter()
            return
        }
        let targetIndex = min(max(0, lastFailedChapterIndex ?? currentChapterIndex), chapters.count - 1)
        let targetOffset = (lastFailedChapterIndex != nil && lastFailedChapterIndex != currentChapterIndex) ? 0 : currentCharOffset
        await loadChapter(
            at: targetIndex,
            targetCharOffset: targetOffset,
            jumpToLastPage: false,
            ignoreCache: true
        )
    }

    @discardableResult
    func loadChapter(
        at index: Int,
        targetCharOffset: Int = 0,
        jumpToLastPage: Bool = false,
        searchMatch: InBookSearchMatch? = nil,
        ignoreCache: Bool = false,
        recordJumpOrigin: Bool = true
    ) async -> UInt64? {
        let privacyEpoch = currentPrivacyGeneration()
        guard canContinue(privacyGeneration: privacyEpoch), chapters.indices.contains(index) else { return nil }
        activeChapterLoadCancel?()
        activeChapterLoadCancel = nil
        preloadTask?.cancel()
        preloadTask = nil
        typographyTask?.cancel()
        chapterLoadGeneration &+= 1
        let generation = chapterLoadGeneration
        let chapter = chapters[index]
        let chapterID = chapter.id
        let chapterMeta = chapter.meta
        let sourceEpoch = sourceGeneration
        let directoryEpoch = directoryGeneration
        let directoryConfiguration = book.txtChapterConfigurationData
        let isInstantAvailable = !ignoreCache && (
            (book.sourceType == .localTXT || book.sourceType == .localEPUB)
            || (chapter.cachedContent?.isEmpty == false)
        )
        let startUptime = ProcessInfo.processInfo.systemUptime
        isLoading = !isInstantAvailable
        isChapterLoadInFlight = true
        errorMessage = nil
        hasPaginationError = false
        defer {
            if generation == chapterLoadGeneration {
                isChapterLoadInFlight = false
                isLoading = false
                activeChapterLoadCancel = nil
            }
        }
        AppDiagnosticLog.shared.debug(
            .reader,
            "加载章节 idx=\(index)/\(chapters.count) mode=\(settings.effectivePageTurnMode(for: book.id).rawValue) cached=\(isInstantAvailable) forceRefresh=\(ignoreCache)"
        )

        do {
            let structured: ParsedStructuredChapter
            if isInstantAvailable, let chapterResolver {
                structured = try await chapterResolver(chapter)
            } else if isInstantAvailable {
                structured = try await resolveStructuredContent(for: chapter, ignoreCache: ignoreCache)
            } else {
                let resolver = chapterResolver
                structured = try await runWithChapterTimeout(seconds: chapterLoadTimeoutSeconds) {
                    if let resolver {
                        return try await resolver(chapter)
                    }
                    return try await self.resolveStructuredContent(for: chapter, ignoreCache: ignoreCache)
                }
            }
            guard generation == chapterLoadGeneration, directoryConfiguration == book.txtChapterConfigurationData,
                  isCurrentChapterRequest(chapterID: chapterID, meta: chapterMeta, sourceGeneration: sourceEpoch,
                                          directoryGeneration: directoryEpoch) else { throw CancellationError() }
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
                guard !urls.isEmpty else { throw BookProviderError.parseError("本地漫画图片不存在，请重新导入") }
                try Task.checkCancellation()
                commitMediaHandoff(chapter: chapter, index: index, sourceType: .localCBZ)
                detectedMangaImages = urls.enumerated().map {
                    LegadoProvider.ResolvedMangaImage(index: $0.offset, url: $0.element, headers: [:])
                }
                return generation
            }

            let rawTitle = chapter.title
            let rawContent = structured.plainText
            let rawComments = structured.comments
            let rules = activeReplaceRules()
            let bookTitle = book.title
            let scriptMode = settings.chineseScriptMode(for: book.id)
            let config = settings.typographyConfig(forBookID: book.id, bookTitle: book.title)
            let strippedForLocal = TextPaginator.stripDuplicateLeadingTitle(
                chapterTitle: rawTitle, content: rawContent, comments: rawComments
            )
            let strippedComments = strippedForLocal.comments ?? .empty
            let localState = localNotesAndComments(chapterIndex: index, baseComments: strippedComments)
            let showComments = settings.showInlineComments
            let effectiveSize = viewportSize.width > 40 ? viewportSize : CGSize(width: 390, height: 740)
            let mergedComments = localState.comments
            let paginationErrorMsg = Self.paginationErrorMessage
            let rulesSig = Self.replaceRulesSignature(rules)

            // 0ms fast path: reuse pre-paginated neighbor layout already built off-thread while reading the previous chapter.
            let layout: PreparedChapterLayout
            let bilingualMode = ChapterBilingualStore.shared.mode
            if !ignoreCache, searchMatch == nil, bilingualMode == .off,
               let cached = prepaginatedNeighbors[chapterID],
               cached.sourceGeneration == sourceEpoch,
               cached.directoryGeneration == directoryEpoch,
               cached.config == config,
               abs(cached.viewportSize.width - effectiveSize.width) < 0.5,
               abs(cached.viewportSize.height - effectiveSize.height) < 0.5,
               cached.scriptMode == scriptMode,
               cached.showComments == showComments,
               cached.rulesSignature == rulesSig,
               cached.baseComments == strippedComments,
               cached.mergedComments == mergedComments,
               !cached.slices.isEmpty {
                let page = jumpToLastPage
                    ? cached.slices.count - 1
                    : TextPaginator.pageIndex(forCharOffset: max(0, targetCharOffset), in: cached.slices)
                let scrollOffset = jumpToLastPage ? cached.slices[page].range.location : targetCharOffset
                layout = PreparedChapterLayout(
                    cleanedText: cached.cleanedText,
                    displayTitle: cached.displayTitle,
                    displayText: cached.displayText,
                    baseComments: cached.baseComments,
                    mergedComments: cached.mergedComments,
                    attributedText: cached.attributedText,
                    slices: cached.slices,
                    pageIndex: page,
                    scrollCharOffset: scrollOffset
                )
            } else {
                @Sendable func buildLayout() throws -> PreparedChapterLayout {
                    try Task.checkCancellation()
                    let prepared = ChapterBodyText.prepare(
                        strippedForLocal.text, rules: rules, bookTitle: bookTitle,
                        scriptMode: scriptMode, searchMatch: searchMatch
                    )
                    try Task.checkCancellation()
                    let cleaned = prepared.cleanedText
                    let title = scriptMode.convert(rawTitle)
                    let text = prepared.displayText
                    let attributed = TextPaginator.buildAttributedChapter(
                        title: title, content: text, config: config,
                        comments: mergedComments, showComments: showComments
                    )
                    try Task.checkCancellation()
                    let slices = TextPaginator.paginate(attributedText: attributed, pageSize: effectiveSize, config: config)
                    guard !slices.isEmpty else { throw BookProviderError.parseError(paginationErrorMsg) }
                    let searchOffset = prepared.searchPosition.flatMap { ChapterBodyText.renderedOffset(for: $0, in: attributed) }
                    let page = jumpToLastPage ? slices.count - 1 : TextPaginator.pageIndex(forCharOffset: max(0, searchOffset ?? targetCharOffset), in: slices)
                    let scrollOffset = jumpToLastPage ? slices[page].range.location : (searchOffset ?? targetCharOffset)
                    return PreparedChapterLayout(
                        cleanedText: cleaned,
                        displayTitle: title,
                        displayText: text,
                        baseComments: strippedComments,
                        mergedComments: mergedComments,
                        attributedText: attributed,
                        slices: slices,
                        pageIndex: page,
                        scrollCharOffset: scrollOffset
                    )
                }

                // Offload regex replacement, Chinese conversion, CJK kerning, and CoreText pagination
                // off MainActor for all standard chapters (>= 600 chars, including ~2000-char web-novel chapters).
                if strippedForLocal.text.count >= 600 {
                    layout = try await Task.detached(priority: .userInitiated) {
                        try buildLayout()
                    }.value
                } else {
                    layout = try buildLayout()
                }
            }

            guard generation == chapterLoadGeneration, directoryConfiguration == book.txtChapterConfigurationData,
                  isCurrentChapterRequest(chapterID: chapterID, meta: chapterMeta, sourceGeneration: sourceEpoch,
                                          directoryGeneration: directoryEpoch) else { throw CancellationError() }
            try checkPrivacyGeneration(privacyEpoch)
            try Task.checkCancellation()

            // The entire candidate is ready. No suspension occurs while committing its visible state.
            let cleaned = layout.cleanedText
            let title = layout.displayTitle
            let text = layout.displayText
            let attributed = layout.attributedText
            let slices = layout.slices
            let page = layout.pageIndex
            activeTypographyConfig = config
            if settings.effectivePageTurnMode(for: book.id) == .vertical {
                verticalStyling.update(text: text, config: config, accent: settings.readerPalette.accent)
            }
            let startsNewViewport = renderedChapterIndex != index
            if Self.shouldRecordJumpOrigin(
                from: currentChapterIndex,
                to: index,
                hasLoadedContent: renderedChapterIndex != nil && !currentChapterText.isEmpty,
                recordJumpOrigin: recordJumpOrigin
            ) {
                pushJumpBackOrigin(
                    ReaderJumpOrigin(
                        chapterIndex: currentChapterIndex,
                        chapterTitle: currentChapterTitle,
                        charOffset: currentCharOffset
                    )
                )
            }
            currentChapterIndex = index
            rawChapterTitle = rawTitle
            currentChapterTitle = title
            rawChapterText = cleaned
            currentChapterText = text
            baseChapterComments = layout.baseComments
            currentChapterLocalNotes = localState.notes
            paragraphHighlights = localState.highlights
            chapterComments = layout.mergedComments
            activeTypographyConfig = config
            fullAttributedText = attributed
            pageSlices = slices
            currentPageIndex = page
            currentCharOffset = (settings.effectivePageTurnMode(for: book.id) == .vertical)
                ? layout.scrollCharOffset
                : slices[page].range.location
            renderedChapterIndex = index
            fullAttributedTextChapterIndex = index
            lastPaginatedViewportSize = effectiveSize
            visibleAIParagraphs.removeAll()
            visibleAIParagraphsByChapter.removeAll()
            lastVerticalPositionByChapter.removeAll()
            renderToken = UUID()
            verticalAppendTask?.cancel()
            verticalAppendTask = nil
            verticalTailSegments = []
            activeTailAttributedCache = nil
            verticalNextLoadState = .idle
            let headSegment = VerticalScrollChapterSegment(
                chapterIndex: index,
                chapterID: chapterID,
                title: title,
                rawText: cleaned,
                displayText: text,
                paragraphs: verticalStyling.paragraphs,
                baseComments: layout.baseComments,
                comments: layout.mergedComments,
                localNotes: localState.notes,
                highlights: localState.highlights,
                renderToken: renderToken
            )
            verticalHeadSegment = headSegment
            currentVerticalParagraphIndex = renderedParagraphIndex(forUTF16Offset: layout.scrollCharOffset, in: headSegment)
            lastVerticalPositionByChapter[index] = (currentVerticalParagraphIndex, currentCharOffset)
            if startsNewViewport {
                verticalStreamResetToken = UUID()
            }
            publishScrollAnchor(charOffset: layout.scrollCharOffset,
                                startsNewViewport: startsNewViewport)
            isChapterLoadInFlight = false
            isLoading = false
            errorMessage = nil
            lastFailedChapterIndex = nil
            hasPaginationError = false
            // If `viewportSize` or `typographyConfig` updated while chapter parsing/pagination was running
            // on a background task, immediately repaginate for the settled state so the first frame matches 1:1.
            let latestConfig = settings.typographyConfig(forBookID: book.id, bookTitle: book.title)
            let viewportDrifted = viewportSize.width > 40 && viewportSize.height > 80
                && (abs(viewportSize.width - effectiveSize.width) > 0.5 || abs(viewportSize.height - effectiveSize.height) > 0.5)
            if viewportDrifted || latestConfig != config {
                repaginate(preservingOffset: true, refreshNeighbors: false)
            }
            let elapsedMs = Int((ProcessInfo.processInfo.systemUptime - startUptime) * 1000)
            AppDiagnosticLog.shared.debug(
                .reader,
                "章节就绪 idx=\(index) chars=\(text.count) pages=\(slices.count) page=\(page) \(elapsedMs)ms"
            )
            saveProgress()
            schedulePreloadAndAdjacentPages(around: index)
            scheduleRemoteChapterCommentPrefetch(
                forChapterIndex: index,
                commentsBundle: layout.baseComments
            )
            return generation
        } catch {
            guard generation == chapterLoadGeneration else { return nil }
            isChapterLoadInFlight = false
            isLoading = false
            if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                errorMessage = nil
            } else {
                AppDiagnosticLog.shared.error(.reader, "章节加载失败 idx=\(index): \(error.localizedDescription)")
                lastFailedChapterIndex = index
                errorMessage = error.localizedDescription
            }
            return nil
        }
    }

    func loadSearchMatch(_ match: InBookSearchMatch) async {
        await loadChapter(at: match.chapterIndex, searchMatch: match)
    }

    func loadLocalLibraryTarget(_ target: LocalLibraryReadingTarget) async {
        let privacyGeneration = currentPrivacyGeneration()
        guard canContinue(privacyGeneration: privacyGeneration) else { return }
        let index: Int
        if let chapterID = target.chapterID {
            guard let resolved = chapters.firstIndex(where: { $0.id == chapterID }) else { return }
            index = resolved
        } else {
            guard chapters.indices.contains(target.chapterIndex) else { return }
            index = target.chapterIndex
        }
        if let meta = target.chapterMeta {
            let chapter = chapters[index]
            guard chapter.url == meta.url, !meta.url.isEmpty || chapter.meta == meta else { return }
        }
        switch target.position {
        case .searchMatch(let match):
            await loadSearchMatch(InBookSearchMatch(
                chapterIndex: index, chapterTitle: match.chapterTitle,
                bodyParagraphIndex: match.bodyParagraphIndex, paragraphOccurrence: match.paragraphOccurrence,
                paragraphText: match.paragraphText, localHitRange: match.localHitRange,
                needle: match.needle, snippet: match.snippet,
                relevanceScore: match.relevanceScore,
                isPostPipeline: match.isPostPipeline
            ))
        case .paragraph(let paragraph):
            guard let generation = await loadChapter(at: index), generation == chapterLoadGeneration,
                  currentChapterIndex == index, canContinue(privacyGeneration: privacyGeneration) else { return }
            jumpToParagraph(paragraph)
        case .bookmark(let bookmarkID):
            guard let bookmark = book.bookmarks.first(where: { $0.id == bookmarkID }) else { return }
            await jumpToBookmark(bookmark, chapterIndex: index)
        }
    }

    func publishScrollAnchor(charOffset: Int? = nil, startsNewViewport: Bool = false) {
        let anchor = ScrollAnchor(chapterIndex: currentChapterIndex, renderToken: renderToken,
                                  charOffset: charOffset ?? currentCharOffset, startsNewViewport: startsNewViewport)
        scrollAnchor = anchor
        pendingVerticalScrollAnchor = settings.effectivePageTurnMode(for: book.id) == .vertical ? anchor : nil
        applyingVerticalScrollAnchor = nil
    }

    func clearScrollAnchor() {
        scrollAnchor = nil
        pendingVerticalScrollAnchor = nil
        applyingVerticalScrollAnchor = nil
    }

    private func commitMediaHandoff(chapter: Chapter, index: Int, sourceType: BookSourceType) {
        currentChapterIndex = index
        rawChapterTitle = chapter.title
        currentChapterTitle = settings.chineseScriptMode(for: book.id).convert(chapter.title)
        chapter.cachedContent = nil
        book.sourceType = sourceType
        book.currentChapterIndex = index
        book.lastReadAt = .now
        isChapterLoadInFlight = false
        isLoading = false
        try? modelContext.save()
    }
}
