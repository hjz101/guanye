import Foundation
import Observation
import SwiftData
import UIKit

struct AdjacentPagePreview {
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
    var pageSlices: [PageSlice] = []
    var renderToken: UUID = UUID()
    var previousChapterLastPage: AdjacentPagePreview? = nil
    var nextChapterFirstPage: AdjacentPagePreview? = nil

    var hasPreviousChapter: Bool { currentChapterIndex > 0 }
    var hasNextChapter: Bool { currentChapterIndex + 1 < chapters.count }

    var isLoading: Bool = false
    var errorMessage: String?
    private var isChapterLoadInFlight = false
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

    /// Set to true when navigating backwards from page 0 of chapter N to last page of chapter N-1.
    private var pendingJumpToLastPage: Bool = false
    private var chapterLoadGeneration: UInt64 = 0
    private var preloadTask: Task<Void, Never>?
    private var typographyTask: Task<Void, Never>?
    private var batchCacheTask: Task<Void, Never>?

    init(
        book: Book,
        modelContext: ModelContext,
        settings: ReaderSettingsStore,
        apiConfigSnapshot: CustomAPISettingsSnapshot = CustomAPISettingsSnapshot(baseURL: "", bearerToken: "", useMockMode: true, isEnabled: true)
    ) {
        self.book = book
        self.modelContext = modelContext
        self.settings = settings
        self.apiConfigSnapshot = apiConfigSnapshot
        self.chapters = book.sortedChapters
        self.currentChapterIndex = min(max(0, book.currentChapterIndex), max(0, chapters.count - 1))
        self.currentCharOffset = max(0, book.currentCharOffset)
    }

    var chapterProgressText: String {
        guard !chapters.isEmpty else { return "0%" }
        let percent = Double(currentChapterIndex + 1) / Double(chapters.count) * 100
        return String(format: "%.1f%%", percent)
    }

    var isCurrentPositionBookmarked: Bool {
        book.bookmarks.contains {
            $0.chapterIndex == currentChapterIndex && abs($0.charOffset - currentCharOffset) < 120
        }
    }

    func loadInitialChapter() async {
        if chapters.isEmpty {
            chapters = book.sortedChapters
        }
        if chapters.isEmpty && (book.sourceType == .legadoSource || book.sourceType == .customAPI) {
            await fetchMissingOnlineChapters()
        }
        guard !chapters.isEmpty else {
            if errorMessage == nil {
                errorMessage = "当前书籍没有可阅读的章节"
            }
            return
        }
        currentChapterIndex = min(max(0, currentChapterIndex), chapters.count - 1)
        await loadChapter(at: currentChapterIndex, targetCharOffset: currentCharOffset, jumpToLastPage: false)
    }

    private func fetchMissingOnlineChapters() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        let descriptor = BookDescriptor(book: book)
        do {
            let fetched: [ChapterMeta]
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
            case .localTXT, .localEPUB, .localAudio:
                fetched = []
            }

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
            errorMessage = "目录拉取失败：\(error.localizedDescription)"
        }
    }

    func loadChapter(at index: Int, targetCharOffset: Int = 0, jumpToLastPage: Bool = false) async {
        guard chapters.indices.contains(index) else { return }
        typographyTask?.cancel()
        chapterLoadGeneration &+= 1
        let generation = chapterLoadGeneration
        let chapter = chapters[index]
        let isInstantAvailable = (book.sourceType == .localTXT || book.sourceType == .localEPUB)
            || (chapter.cachedContent?.isEmpty == false)
        if !isInstantAvailable {
            isLoading = true
        }
        isChapterLoadInFlight = true
        errorMessage = nil
        pendingJumpToLastPage = jumpToLastPage

        // Snapshot the last fully rendered state. A failed load must not leave the chapter
        // label pointing at a chapter whose text was never loaded.
        let previousChapterIndex = currentChapterIndex
        let previousRawTitle = rawChapterTitle
        let previousTitle = currentChapterTitle

        currentChapterIndex = index
        rawChapterTitle = chapter.title
        currentChapterTitle = settings.chineseScriptMode.convert(chapter.title)

        do {
            let structured = try await resolveStructuredContent(for: chapter)
            guard generation == chapterLoadGeneration else { return }

            // Aggregate sources (`bookSourceType == 0`) can return manga images, video streams, or audio streams:
            // detect and hand off directly to the matching native media viewer instead of showing raw HTML/URLs.
            if book.sourceType.isLegadoBacked {
                let mangaImages = LegadoProvider.detectMangaImageURLs(
                    structured.plainText,
                    baseUrl: book.sourceIdentifier,
                    forceManga: book.isMangaBook || LegadoProvider.isSourceInMangaMode(sourceURL: book.sourceIdentifier)
                )
                if !mangaImages.isEmpty {
                    chapter.cachedContent = nil
                    book.sourceType = .legadoManga
                    book.currentChapterIndex = index
                    book.lastReadAt = .now
                    try? modelContext.save()
                    detectedMangaImages = mangaImages
                    isLoading = false
                    return
                }

                if let videoStream = LegadoProvider.detectVideoStreamContent(
                    structured.plainText,
                    baseUrl: book.sourceIdentifier,
                    forceVideo: book.isVideoBook || LegadoProvider.isSourceInVideoMode(sourceURL: book.sourceIdentifier)
                ) {
                    chapter.cachedContent = nil
                    book.sourceType = .legadoVideo
                    book.currentChapterIndex = index
                    book.lastReadAt = .now
                    try? modelContext.save()
                    detectedVideoStream = videoStream
                    isLoading = false
                    return
                }

                if let audioStream = LegadoProvider.detectAudioStreamContent(
                    structured.plainText,
                    baseUrl: book.sourceIdentifier
                ) {
                    chapter.cachedContent = nil
                    book.sourceType = .legadoAudio
                    book.currentChapterIndex = index
                    book.lastReadAt = .now
                    try? modelContext.save()
                    detectedAudioStream = audioStream
                    isLoading = false
                    return
                }
            }

            let stripped = TextPaginator.stripDuplicateLeadingTitle(
                chapterTitle: chapter.title, content: structured.plainText, comments: structured.comments
            )
            let cleaned = applyActiveReplaceRules(to: stripped.text)
            rawChapterText = cleaned
            currentChapterText = settings.chineseScriptMode.convert(cleaned)
            baseChapterComments = stripped.comments ?? .empty
            reloadLocalNotesAndMergeComments()
            currentCharOffset = max(0, targetCharOffset)
            repaginate(preservingOffset: !jumpToLastPage)
            if jumpToLastPage, !pageSlices.isEmpty {
                currentPageIndex = pageSlices.count - 1
                currentCharOffset = pageSlices[currentPageIndex].range.location
            }
            isChapterLoadInFlight = false
            saveProgress()
            isLoading = false
            schedulePreloadAndAdjacentPages(around: index)
        } catch {
            guard generation == chapterLoadGeneration else { return }
            currentChapterIndex = previousChapterIndex
            rawChapterTitle = previousRawTitle
            currentChapterTitle = previousTitle
            pendingJumpToLastPage = false
            isChapterLoadInFlight = false
            isLoading = false
            errorMessage = error.localizedDescription
        }
    }

    /// Quietly caches the next 2 online chapters and pre-paginates adjacent boundary pages
    /// so horizontal swipe/curl smoothly turns across chapters without getting stuck.
    private func schedulePreloadAndAdjacentPages(around index: Int) {
        preloadTask?.cancel()
        previousChapterLastPage = nil
        nextChapterFirstPage = nil

        preloadTask = Task { [weak self] in
            guard let self else { return }
            // 1. Build previews immediately for any already-cached / local neighbors
            await self.refreshAdjacentPagePreview(forChapterIndex: index + 1, isNext: true)
            await self.refreshAdjacentPagePreview(forChapterIndex: index - 1, isNext: false)

            // 2. For online books, quietly cache the next 2 chapters and refresh next-chapter preview once ready
            guard self.book.sourceType == .customAPI || self.book.sourceType == .legadoSource else { return }
            let targets = [index + 1, index + 2].filter { self.chapters.indices.contains($0) }
            for idx in targets {
                if Task.isCancelled { return }
                let ch = self.chapters[idx]
                if ch.cachedContent?.isEmpty != false {
                    _ = try? await self.resolveStructuredContent(for: ch)
                }
                if idx == index + 1 && !Task.isCancelled {
                    await self.refreshAdjacentPagePreview(forChapterIndex: idx, isNext: true)
                }
            }
        }
    }

    private func refreshAdjacentPagePreview(forChapterIndex targetIndex: Int, isNext: Bool) async {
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
        if Task.isCancelled { return }

        let stripped = TextPaginator.stripDuplicateLeadingTitle(
            chapterTitle: chapter.title, content: structured.plainText, comments: structured.comments
        )
        let cleaned = applyActiveReplaceRules(to: stripped.text)
        let displayTitle = settings.chineseScriptMode.convert(chapter.title)
        let displayText = settings.chineseScriptMode.convert(cleaned)
        let config = settings.typographyConfig(forBookTitle: book.title)
        let attr = TextPaginator.buildAttributedChapter(
            title: displayTitle,
            content: displayText,
            config: config,
            comments: stripped.comments,
            showComments: settings.showInlineComments
        )
        let effectiveSize = viewportSize.width > 40 ? viewportSize : CGSize(width: 390, height: 740)
        let slices = TextPaginator.paginate(attributedText: attr, pageSize: effectiveSize, config: config)
        guard !slices.isEmpty else { return }

        let pageIdx = isNext ? 0 : (slices.count - 1)
        let slice = slices[pageIdx]
        guard NSMaxRange(slice.range) <= attr.length else { return }
        let pageAttr = attr.attributedSubstring(from: slice.range)
        let pct = Double(targetIndex + 1) / Double(max(1, chapters.count)) * 100
        let preview = AdjacentPagePreview(
            chapterIndex: targetIndex,
            chapterTitle: displayTitle,
            chapterProgressText: String(format: "%.1f%%", pct),
            pageIndex: pageIdx,
            pageCount: slices.count,
            pageAttributedText: pageAttr
        )
        if isNext {
            nextChapterFirstPage = preview
        } else {
            previousChapterLastPage = preview
        }
    }

    /// Batch caches upcoming chapters (`limit == nil` caches all remaining chapters)
    /// using bounded 4-way concurrency and batched SwiftData saves.
    func startBatchCache(limit: Int?) {
        batchCacheTask?.cancel()
        guard book.sourceType == .customAPI || book.sourceType == .legadoSource else { return }

        let startIndex = max(0, currentChapterIndex)
        let endIndex = limit.map { min(chapters.count, startIndex + $0) } ?? chapters.count
        let pendingItems: [(index: Int, meta: ChapterMeta)] = (startIndex..<endIndex).compactMap { idx in
            let ch = chapters[idx]
            guard ch.cachedContent?.isEmpty != false else { return nil }
            let meta = ChapterMeta(
                index: ch.index,
                title: ch.title,
                url: ch.url,
                byteOffset: ch.byteOffset,
                byteLength: ch.byteLength
            )
            return (idx, meta)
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

        isBatchCaching = true
        batchCacheCompleted = 0
        batchCacheTotal = pendingItems.count

        batchCacheTask = Task { [weak self] in
            guard let self else { return }
            defer { self.isBatchCaching = false }

            let maxConcurrency = 4
            var nextCursor = 0
            var unsavedWrites = 0

            await withTaskGroup(of: (Int, ParsedStructuredChapter?).self) { group in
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
                        return (work.index, parsed)
                    }
                }

                for _ in 0..<min(maxConcurrency, pendingItems.count) {
                    enqueueNext()
                }

                for await (idx, parsed) in group {
                    if Task.isCancelled { break }
                    if let parsed, !parsed.plainText.isEmpty, self.chapters.indices.contains(idx) {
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
                    self.batchCacheCompleted += 1
                    enqueueNext()
                }
            }

            if unsavedWrites > 0 {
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
            let comments = await provider.fetchComments(for: descriptor, chapter: meta)
            return ParsedStructuredChapter(plainText: content, comments: comments)
        case .legadoSource, .legadoAudio, .legadoManga, .legadoVideo:
            guard let legadoSource else {
                throw BookProviderError.notConfigured("未找到书源配置")
            }
            return try await LegadoProvider(source: legadoSource).fetchStructuredContent(for: descriptor, chapter: meta)
        case .localTXT, .localEPUB, .localAudio:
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
        guard !isRefreshingTOC else { return }
        isRefreshingTOC = true
        tocRefreshMessage = nil
        defer { isRefreshingTOC = false }

        if book.sourceType == .localTXT || book.sourceType == .localEPUB {
            chapters = book.sortedChapters
            tocRefreshMessage = "目录已同步（共 \(chapters.count) 章）"
            return
        }

        let descriptor = BookDescriptor(book: book)
        do {
            let fetched: [ChapterMeta]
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
            case .localTXT, .localEPUB, .localAudio:
                fetched = []
            }

            guard !fetched.isEmpty else {
                tocRefreshMessage = "未获取到章节，请稍后重试"
                return
            }

            let existingByIndex = Dictionary(uniqueKeysWithValues: book.chapters.map { ($0.index, $0) })
            var addedCount = 0
            for meta in fetched {
                if let existing = existingByIndex[meta.index] {
                    if existing.title != meta.title { existing.title = meta.title }
                    if existing.url != meta.url { existing.url = meta.url }
                } else {
                    let ch = Chapter(
                        index: meta.index,
                        title: meta.title,
                        url: meta.url,
                        byteOffset: meta.byteOffset,
                        byteLength: meta.byteLength,
                        book: book
                    )
                    modelContext.insert(ch)
                    addedCount += 1
                }
            }
            book.totalChapters = max(book.chapters.count, fetched.count)
            try? modelContext.save()
            chapters = book.sortedChapters

            if addedCount > 0 {
                tocRefreshMessage = "已刷新，新增 \(addedCount) 章"
            } else {
                tocRefreshMessage = "已是最新目录（共 \(chapters.count) 章）"
            }
        } catch {
            tocRefreshMessage = "刷新失败：\(error.localizedDescription)"
        }
    }

    func reloadAfterSourceSwitch() async {
        chapters = book.sortedChapters
        currentChapterIndex = min(max(0, book.currentChapterIndex), max(0, chapters.count - 1))
        currentCharOffset = 0
        await loadChapter(at: currentChapterIndex, targetCharOffset: 0, jumpToLastPage: false)
    }

    func updateViewportSize(_ size: CGSize) {
        guard size.width > 40, size.height > 80 else { return }
        if abs(size.width - viewportSize.width) > 1 || abs(size.height - viewportSize.height) > 1 {
            viewportSize = size
            repaginate(preservingOffset: true)
        }
    }

    func applyTypographyChange() {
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
        let config = settings.typographyConfig(forBookTitle: book.title)
        let attr = TextPaginator.buildAttributedChapter(
            title: currentChapterTitle,
            content: currentChapterText,
            config: config,
            comments: chapterComments,
            showComments: settings.showInlineComments
        )
        fullAttributedText = attr

        let effectiveSize = viewportSize.width > 40 ? viewportSize : CGSize(width: 390, height: 740)
        pageSlices = TextPaginator.paginate(attributedText: attr, pageSize: effectiveSize, config: config)

        if pendingJumpToLastPage {
            currentPageIndex = max(0, pageSlices.count - 1)
            pendingJumpToLastPage = false
        } else if preservingOffset {
            currentPageIndex = TextPaginator.pageIndex(forCharOffset: currentCharOffset, in: pageSlices)
        } else {
            currentPageIndex = 0
        }

        if pageSlices.indices.contains(currentPageIndex) {
            currentCharOffset = pageSlices[currentPageIndex].range.location
        }
        renderToken = UUID()
    }

    /// Maps a raw-text search hit (needle + ordinal) into the rendered attributed string,
    /// which includes title lines, paragraph badges and script/replacement transformations.
    func jumpToSearchMatch(needle: String, ordinal: Int) {
        let rendered = fullAttributedText.string as NSString
        let converted = settings.chineseScriptMode.convert(needle)
        guard !converted.isEmpty, rendered.length > 0 else { return }
        var range = NSRange(location: 0, length: rendered.length)
        var hit = NSRange(location: NSNotFound, length: 0)
        for _ in 0...max(0, ordinal) {
            hit = rendered.range(of: converted, options: [.caseInsensitive], range: range)
            guard hit.location != NSNotFound else { return }
            let next = NSMaxRange(hit)
            if next >= rendered.length { break }
            range = NSRange(location: next, length: rendered.length - next)
        }
        guard hit.location != NSNotFound else { return }
        currentCharOffset = hit.location
        repaginate(preservingOffset: true)
        saveProgress()
    }

    func handlePageChanged(to pageIndex: Int) {
        guard pageSlices.indices.contains(pageIndex) else { return }
        currentPageIndex = pageIndex
        currentCharOffset = pageSlices[pageIndex].range.location
        saveProgress()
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
            $0.chapterIndex == currentChapterIndex && abs($0.charOffset - currentCharOffset) < 120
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
                book: book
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
        await loadChapter(at: bookmark.chapterIndex, targetCharOffset: bookmark.charOffset, jumpToLastPage: false)
    }

    // MARK: - Paragraph / God / Chapter Comments & Local Notes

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
        guard pageSlices.indices.contains(targetPageIndex) else { return }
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
        let targetBookID = book.id
        let targetChapterIndex = currentChapterIndex
        let descriptor = FetchDescriptor<LocalReaderNote>(
            predicate: #Predicate { $0.bookID == targetBookID && $0.chapterIndex == targetChapterIndex },
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        let notes = (try? modelContext.fetch(descriptor)) ?? []
        currentChapterLocalNotes = notes
        var hiMap: [Int: String] = [:]
        for n in notes where n.paragraphIndex >= 0 && !n.highlightColorHex.isEmpty {
            if hiMap[n.paragraphIndex] == nil {
                hiMap[n.paragraphIndex] = n.highlightColorHex
            }
        }
        paragraphHighlights = hiMap

        var mergedAnchors = baseChapterComments.anchors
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

        chapterComments = ChapterCommentsBundle(anchors: mergedAnchors)
    }

    private func saveProgress() {
        guard !isChapterLoadInFlight, errorMessage == nil else { return }
        book.currentChapterIndex = currentChapterIndex
        book.currentCharOffset = currentCharOffset
        book.lastReadAt = .now
        try? modelContext.save()
    }

    private func applyActiveReplaceRules(to raw: String) -> String {
        let descriptor = FetchDescriptor<ReplaceRule>(predicate: #Predicate { $0.isEnabled })
        guard let activeRules = try? modelContext.fetch(descriptor), !activeRules.isEmpty else {
            return raw
        }
        return ReplaceRuleEngine.apply(rules: activeRules.map(\.snapshot), to: raw, bookTitle: book.title)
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
            return ParsedStructuredChapter(plainText: text, comments: .empty)
        case .localEPUB:
            let text = try await LocalEPUBProvider().fetchContent(for: descriptor, chapter: meta)
            return ParsedStructuredChapter(plainText: text, comments: .empty)
        case .localAudio:
            throw BookProviderError.parseError("本地音频文件请直接通过有声播放器收听")
        case .customAPI:
            let provider = CustomAPIProvider(config: apiConfigSnapshot)
            let content = try await provider.fetchContent(for: descriptor, chapter: meta)
            let comments = await provider.fetchComments(for: descriptor, chapter: meta)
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
            chapter.cachedContent = parsed.plainText
            chapter.cachedCommentsJSON = encodeCommentsJSON(parsed.comments)
            try? modelContext.save()
            return parsed
        }
    }
}
