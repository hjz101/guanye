import Foundation
import Observation
import SwiftData
import UIKit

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
    var fullAttributedText: NSAttributedString = NSAttributedString()
    var pageSlices: [PageSlice] = []
    var renderToken: UUID = UUID()

    var isLoading: Bool = false
    var errorMessage: String?
    var viewportSize: CGSize = .zero

    /// Batch offline caching progress for online books.
    var isBatchCaching: Bool = false
    var batchCacheCompleted: Int = 0
    var batchCacheTotal: Int = 0

    /// Set to true when navigating backwards from page 0 of chapter N to last page of chapter N-1.
    private var pendingJumpToLastPage: Bool = false
    private var preloadTask: Task<Void, Never>?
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
        guard !chapters.isEmpty else {
            errorMessage = "当前书籍没有可阅读的章节"
            return
        }
        await loadChapter(at: currentChapterIndex, targetCharOffset: currentCharOffset, jumpToLastPage: false)
    }

    func loadChapter(at index: Int, targetCharOffset: Int = 0, jumpToLastPage: Bool = false) async {
        guard chapters.indices.contains(index) else { return }
        isLoading = true
        errorMessage = nil
        pendingJumpToLastPage = jumpToLastPage

        let chapter = chapters[index]
        currentChapterIndex = index
        rawChapterTitle = chapter.title
        currentChapterTitle = settings.chineseScriptMode.convert(chapter.title)

        do {
            let rawContent = try await resolveContent(for: chapter)
            let cleaned = applyActiveReplaceRules(to: rawContent)
            rawChapterText = cleaned
            currentChapterText = settings.chineseScriptMode.convert(cleaned)
            currentCharOffset = max(0, targetCharOffset)
            repaginate(preservingOffset: !jumpToLastPage)
            if jumpToLastPage, !pageSlices.isEmpty {
                currentPageIndex = pageSlices.count - 1
                currentCharOffset = pageSlices[currentPageIndex].range.location
            }
            saveProgress()
            isLoading = false
            schedulePreloadNextChapters(after: index)
        } catch {
            isLoading = false
            errorMessage = error.localizedDescription
        }
    }

    /// Quietly caches the next 2 online chapters in the background for seamless page turning.
    private func schedulePreloadNextChapters(after index: Int) {
        preloadTask?.cancel()
        guard book.sourceType == .customAPI || book.sourceType == .legadoSource else { return }

        let targets = [index + 1, index + 2].filter { chapters.indices.contains($0) }
        guard !targets.isEmpty else { return }

        preloadTask = Task { [weak self] in
            guard let self else { return }
            for idx in targets {
                if Task.isCancelled { return }
                let chapter = self.chapters[idx]
                if chapter.cachedContent?.isEmpty == false { continue }
                _ = try? await self.resolveContent(for: chapter)
            }
        }
    }

    /// Batch caches upcoming chapters (`limit == nil` caches all remaining chapters).
    func startBatchCache(limit: Int?) {
        batchCacheTask?.cancel()
        guard book.sourceType == .customAPI || book.sourceType == .legadoSource else { return }

        let startIndex = max(0, currentChapterIndex)
        let endIndex = limit.map { min(chapters.count, startIndex + $0) } ?? chapters.count
        let pendingIndices = (startIndex..<endIndex).filter { idx in
            let ch = chapters[idx]
            return ch.cachedContent?.isEmpty != false
        }
        guard !pendingIndices.isEmpty else { return }

        isBatchCaching = true
        batchCacheCompleted = 0
        batchCacheTotal = pendingIndices.count

        batchCacheTask = Task { [weak self] in
            guard let self else { return }
            defer { self.isBatchCaching = false }
            for idx in pendingIndices {
                if Task.isCancelled { break }
                let ch = self.chapters[idx]
                _ = try? await self.resolveContent(for: ch)
                self.batchCacheCompleted += 1
            }
        }
    }

    func cancelBatchCache() {
        batchCacheTask?.cancel()
        isBatchCaching = false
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
        if !rawChapterTitle.isEmpty {
            currentChapterTitle = settings.chineseScriptMode.convert(rawChapterTitle)
        }
        if !rawChapterText.isEmpty {
            currentChapterText = settings.chineseScriptMode.convert(rawChapterText)
        }
        repaginate(preservingOffset: true)
    }

    func repaginate(preservingOffset: Bool) {
        let config = settings.typographyConfig
        let attr = TextPaginator.buildAttributedChapter(
            title: currentChapterTitle,
            content: currentChapterText,
            config: config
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

    private func saveProgress() {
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

    private func resolveContent(for chapter: Chapter) async throws -> String {
        if let cached = chapter.cachedContent, !cached.isEmpty {
            return cached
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
            return try await LocalTXTProvider().fetchContent(for: descriptor, chapter: meta)
        case .localEPUB:
            return try await LocalEPUBProvider().fetchContent(for: descriptor, chapter: meta)
        case .customAPI:
            let content = try await CustomAPIProvider(config: apiConfigSnapshot).fetchContent(for: descriptor, chapter: meta)
            chapter.cachedContent = content
            try? modelContext.save()
            return content
        case .legadoSource:
            let sourceURL = book.sourceIdentifier
            let descriptorQuery = FetchDescriptor<BookSourceRecord>(
                predicate: #Predicate { $0.sourceURL == sourceURL }
            )
            guard let record = try? modelContext.fetch(descriptorQuery).first,
                  let source = record.parsedSource else {
                throw BookProviderError.notConfigured("未找到该书对应的书源 3.0 配置（可能已被删除）")
            }
            let content = try await LegadoProvider(source: source).fetchContent(for: descriptor, chapter: meta)
            chapter.cachedContent = content
            try? modelContext.save()
            return content
        }
    }
}
