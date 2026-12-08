import Foundation
import SwiftData
import XCTest
@testable import NovelReader

@MainActor
final class BugReviewDirectoryIdentityBoundaryTests: XCTestCase {
    func testInsertedChapterMigratesProgressBookmarksNotesAndSearchTargetsByIdentity() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        let book = makeBook(in: context)
        book.chapters[0].cachedContent = "甲章正文"
        let original = Chapter(index: 1, title: "乙章", url: "https://old.test/c1",
                               cachedContent: String(repeating: "稳定锚点留在原章节。\n", count: 250), book: book)
        context.insert(original)
        book.currentChapterIndex = 1
        let mark = Bookmark(chapterIndex: 1, chapterTitle: original.title, charOffset: 20, excerpt: "稳定锚点书签", book: book, positionKind: .textUTF16)
        let note = LocalReaderNote(bookID: book.id, chapterIndex: 1, paragraphIndex: 0, content: "稳定锚点笔记")
        context.insert(mark)
        context.insert(note)
        try context.save()
        let suite = "directory-migration.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = ReaderSettingsStore(defaults: defaults)
        settings.pageTurnMode = .vertical
        let vm = ReaderViewModel(book: book, modelContext: context, settings: settings,
            chapterResolver: { ParsedStructuredChapter(plainText: $0.cachedContent ?? "公告", comments: .empty) },
            chapterListResolver: { [
                ChapterMeta(index: 0, title: "公告", url: "https://old.test/notice"),
                ChapterMeta(index: 1, title: "原第一章", url: "https://old.test/c0"),
                ChapterMeta(index: 2, title: "乙章", url: "https://old.test/c1")
            ] })
        await vm.loadInitialChapter()
        vm.jumpToPage(1)
        let offset = vm.currentCharOffset
        let search = LocalLibrarySearchService()
        var oldHits: [LocalLibraryHit] = []
        await search.search(keyword: "稳定锚点", in: context, onBatch: { oldHits += $0 }, onFinish: {}).value
        let oldTarget = try XCTUnwrap(oldHits.first { $0.kind == .content }?.readingTarget)

        await vm.refreshTOC()

        XCTAssertEqual(book.currentChapterIndex, 2)
        XCTAssertEqual(book.currentCharOffset, offset)
        XCTAssertEqual(vm.currentChapterIndex, 2)
        XCTAssertEqual(vm.renderedChapterIndex, 2)
        XCTAssertEqual(vm.currentCharOffset, offset)
        XCTAssertEqual(vm.scrollAnchor?.chapterIndex, 2)
        XCTAssertEqual(vm.pendingVerticalScrollAnchor?.chapterIndex, 2)
        XCTAssertEqual(mark.chapterIndex, 2)
        XCTAssertEqual(note.chapterIndex, 2)
        XCTAssertEqual(book.sortedChapters[2].id, original.id)
        var newHits: [LocalLibraryHit] = []
        await search.search(keyword: "稳定锚点", in: context, onBatch: { newHits += $0 }, onFinish: {}).value
        XCTAssertEqual(Set(newHits.map(\.kind)), [.content, .bookmark, .note])
        for hit in newHits {
            XCTAssertEqual(hit.chapterIndex, 2)
            XCTAssertEqual(hit.readingTarget.chapterIndex, 2)
            XCTAssertEqual(hit.readingTarget.chapterID, original.id)
        }
        await vm.loadLocalLibraryTarget(oldTarget)
        XCTAssertEqual(vm.currentChapterIndex, 2, "A result captured before refresh must follow its chapter UUID")
        vm.preloadTask?.cancel()
    }

    func testRemovedOrReplacedChapterDetachesAnnotationsAndResetsResumeOffset() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let book = makeBook(in: context)
        book.currentCharOffset = 123
        let mark = Bookmark(chapterIndex: 0, chapterTitle: "原第一章", charOffset: 123, excerpt: "保留内容", book: book)
        let note = LocalReaderNote(bookID: book.id, chapterIndex: 0, paragraphIndex: 3, content: "保留笔记")
        context.insert(mark)
        context.insert(note)
        book.mergeOnlineDirectory([ChapterMeta(index: 0, title: "另一章", url: "https://old.test/replacement")], in: context, discoveredAt: .now)
        XCTAssertEqual(book.currentChapterIndex, 0)
        XCTAssertEqual(book.currentCharOffset, 0)
        XCTAssertEqual(mark.chapterIndex, -1)
        XCTAssertEqual(note.chapterIndex, -1)
        XCTAssertEqual(mark.excerpt, "保留内容")
        XCTAssertEqual(note.content, "保留笔记")
    }

    func testSearchTargetsRejectReusedChapterIDAfterItsOriginalURLIsRemoved() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        let book = makeBook(in: context)
        let chapter = try XCTUnwrap(book.chapters.first)
        chapter.cachedContent = "原章搜索锚点"
        let mark = Bookmark(chapterIndex: 0, chapterTitle: chapter.title, charOffset: 0, excerpt: "书签搜索锚点", book: book, positionKind: .textUTF16)
        context.insert(mark)
        context.insert(LocalReaderNote(bookID: book.id, chapterIndex: 0, paragraphIndex: 0, content: "笔记搜索锚点"))
        try context.save()
        let search = LocalLibrarySearchService()
        var hits: [LocalLibraryHit] = []
        await search.search(keyword: "搜索锚点", in: context, onBatch: { hits += $0 }, onFinish: {}).value
        XCTAssertEqual(hits.count, 3)
        let id = chapter.id
        book.mergeOnlineDirectory([ChapterMeta(index: 0, title: "替换章节", url: "https://old.test/replacement")], in: context, discoveredAt: .now)
        XCTAssertEqual(book.sortedChapters[0].id, id)
        let suite = "removed-search-target.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var requests = 0
        let vm = ReaderViewModel(book: book, modelContext: context, settings: ReaderSettingsStore(defaults: defaults),
                                 chapterResolver: { _ in requests += 1; return ParsedStructuredChapter(plainText: "不应加载", comments: .empty) })
        for hit in hits { await vm.loadLocalLibraryTarget(hit.readingTarget) }
        XCTAssertEqual(requests, 0, "Old search hits cannot follow a reused model ID into a different chapter")
        XCTAssertTrue(vm.currentChapterText.isEmpty)
    }

    func testSearchHitUsesSortedPositionForSparseSourceIndices() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        let book = makeBook(in: context)
        book.chapters[0].index = 10
        book.chapters[0].cachedContent = "稀疏索引搜索锚点"
        try context.save()
        let search = LocalLibrarySearchService()
        var hits: [LocalLibraryHit] = []
        await search.search(keyword: "搜索锚点", in: context, onBatch: { hits += $0 }, onFinish: {}).value
        let hit = try XCTUnwrap(hits.first)
        XCTAssertEqual(hit.chapterIndex, 10)
        XCTAssertEqual(hit.readingTarget.chapterIndex, 0)
    }

    func testRenumberingMovesCachedBodyAndCommentsWithStableURL() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let book = makeBook(in: context)
        let first = try XCTUnwrap(book.chapters.first)
        first.cachedContent = "甲章缓存"
        first.cachedCommentsJSON = "甲章评论"
        first.byteOffset = 11
        first.byteLength = 12
        let second = Chapter(index: 1, title: "乙章", url: "https://old.test/c1", cachedContent: "乙章缓存", book: book)
        second.cachedCommentsJSON = "乙章评论"
        context.insert(second)
        try context.save()

        book.mergeOnlineDirectory([
            ChapterMeta(index: 0, title: "公告", url: "https://old.test/notice", byteOffset: 0, byteLength: 10),
            ChapterMeta(index: 1, title: "甲章改名", url: "https://old.test/c0", byteOffset: 10, byteLength: 20),
            ChapterMeta(index: 2, title: "乙章", url: "https://old.test/c1", byteOffset: 30, byteLength: 40)
        ], in: context, discoveredAt: .now)
        try context.save()

        let ordered = book.sortedChapters
        XCTAssertEqual(ordered.count, 3)
        XCTAssertNil(ordered[0].cachedContent)
        XCTAssertNil(ordered[0].cachedCommentsJSON)
        XCTAssertEqual(ordered[1].id, first.id)
        XCTAssertEqual(ordered[1].cachedContent, "甲章缓存")
        XCTAssertEqual(ordered[1].cachedCommentsJSON, "甲章评论")
        XCTAssertEqual(ordered[1].byteOffset, 10)
        XCTAssertEqual(ordered[1].byteLength, 20)
        XCTAssertEqual(ordered[2].id, second.id)
        XCTAssertEqual(ordered[2].cachedContent, "乙章缓存")
        XCTAssertEqual(ordered[2].cachedCommentsJSON, "乙章评论")
    }

    func testChangedChapterURLDoesNotReuseBodyOrCommentsAtTheSameIndex() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let book = makeBook(in: context)
        let previous = try XCTUnwrap(book.chapters.first)
        previous.cachedContent = "旧正文"
        previous.cachedCommentsJSON = "旧评论"
        previous.byteOffset = 7
        previous.byteLength = 8
        try context.save()

        book.mergeOnlineDirectory([
            ChapterMeta(index: 0, title: previous.title, url: "https://old.test/replacement", byteOffset: 90, byteLength: 100)
        ], in: context, discoveredAt: .now)
        try context.save()

        let current = try XCTUnwrap(book.chapters.first)
        XCTAssertNil(current.cachedContent)
        XCTAssertNil(current.cachedCommentsJSON)
        XCTAssertEqual(current.byteOffset, 90)
        XCTAssertEqual(current.byteLength, 100)
    }

    func testDirectoryCommitRejectsEachChangedSourceIdentityField() async throws {
        for field in SourceField.allCases {
            let container = try makeContainer()
            let context = container.mainContext
            let book = makeBook(in: context)
            try context.save()
            let gate = IdentityGate()
            let radar = BookshelfUpdateRadar()
            radar.start(jobs: [.init(book: book, provider: IdentityProvider(gate: gate))], context: context)
            try await waitUntil { await gate.directoryStarted }
            change(field, of: book)
            await gate.finishDirectory([ChapterMeta(index: 0, title: "迟到旧目录", url: "https://old.test/stale")])
            await radar.waitForCompletion()
            XCTAssertEqual(book.sortedChapters.map(\.title), ["原第一章"], "身份字段 \(field) 变化后不能接受旧目录")
            XCTAssertNil(book.lastUpdateCheckAt)
        }
    }

    func testBodyCommitRejectsEachChangedSourceIdentityField() async throws {
        for field in SourceField.allCases {
            let container = try makeContainer()
            let context = container.mainContext
            let book = makeBook(in: context)
            try context.save()
            let gate = IdentityGate()
            let radar = BookshelfUpdateRadar()
            radar.start(jobs: [.init(book: book, provider: IdentityProvider(gate: gate))], context: context, precacheLatestChapter: true)
            try await startBody(gate)
            change(field, of: book)
            await gate.finishBody()
            await radar.waitForCompletion()
            XCTAssertNil(book.sortedChapters.last?.cachedContent, "身份字段 \(field) 变化后不能接受旧正文")
        }
    }

    func testBodyCommitRejectsAReplacementChapterWithTheSameIndexAndURL() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        let book = makeBook(in: context)
        try context.save()
        let gate = IdentityGate()
        let radar = BookshelfUpdateRadar()
        radar.start(jobs: [.init(book: book, provider: IdentityProvider(gate: gate))], context: context, precacheLatestChapter: true)
        try await startBody(gate)
        let original = try XCTUnwrap(book.chapters.first { $0.index == 1 })
        let replacement = Chapter(index: original.index, title: original.title, url: original.url, book: book)
        context.delete(original)
        book.chapters.removeAll { $0.id == original.id }
        context.insert(replacement)
        try context.save()
        await gate.finishBody()
        await radar.waitForCompletion()
        XCTAssertNil(replacement.cachedContent, "重建 Chapter 后旧任务不再拥有该实体")
    }

    func testBodyCommitRejectsChangedURLOnTheOriginalChapter() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        let book = makeBook(in: context)
        try context.save()
        let gate = IdentityGate()
        let radar = BookshelfUpdateRadar()
        radar.start(jobs: [.init(book: book, provider: IdentityProvider(gate: gate))], context: context, precacheLatestChapter: true)
        try await startBody(gate)
        let chapter = try XCTUnwrap(book.chapters.first { $0.index == 1 })
        chapter.url = "https://old.test/replacement"
        await gate.finishBody()
        await radar.waitForCompletion()
        XCTAssertNil(chapter.cachedContent)
    }

    func testQueuedJobRetainsTheDescriptorThatBelongsToItsProvider() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        let first = makeBook(in: context)
        let second = makeBook(in: context)
        try context.save()
        let firstGate = IdentityGate(), secondGate = IdentityGate()
        let radar = BookshelfUpdateRadar(maxConcurrent: 1)
        radar.start(jobs: [
            .init(book: first, provider: IdentityProvider(gate: firstGate)),
            .init(book: second, provider: IdentityProvider(gate: secondGate))
        ], context: context)
        try await waitUntil { await firstGate.directoryStarted }
        second.sourceIdentifier = "https://new.test"
        await firstGate.finishDirectory([ChapterMeta(index: 0, title: "原第一章", url: "https://old.test/c0")])
        try await waitUntil { await secondGate.directoryStarted }
        await secondGate.finishDirectory([ChapterMeta(index: 0, title: "排队旧源目录", url: "https://old.test/stale")])
        await radar.waitForCompletion()
        XCTAssertEqual(second.sortedChapters.map(\.title), ["原第一章"])
        XCTAssertNil(second.lastUpdateCheckAt)
    }

    private enum SourceField: CaseIterable { case sourceType, sourceIdentifier, bookURL, tocURL }

    private func change(_ field: SourceField, of book: Book) {
        switch field {
        case .sourceType: book.sourceType = .customAPI
        case .sourceIdentifier: book.sourceIdentifier = "https://new.test"
        case .bookURL: book.bookURL = "https://old.test/other-book"
        case .tocURL: book.tocURL = "https://old.test/other-toc"
        }
    }

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([Book.self, Chapter.self, Bookmark.self, LocalReaderNote.self, ReplaceRule.self, BookSourceRecord.self])
        return try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
    }

    private func makeBook(in context: ModelContext) -> Book {
        let book = Book(title: "稳定目录身份", sourceType: .legadoSource, sourceIdentifier: "https://old.test",
            bookURL: "https://old.test/book", tocURL: "https://old.test/toc", totalChapters: 1)
        context.insert(book)
        context.insert(Chapter(index: 0, title: "原第一章", url: "https://old.test/c0", book: book))
        return book
    }

    private func startBody(_ gate: IdentityGate) async throws {
        try await waitUntil { await gate.directoryStarted }
        await gate.finishDirectory([
            ChapterMeta(index: 0, title: "原第一章", url: "https://old.test/c0"),
            ChapterMeta(index: 1, title: "新增第二章", url: "https://old.test/c1")
        ])
        try await waitUntil { await gate.bodyStarted }
    }

    private func waitUntil(_ condition: () async -> Bool) async throws {
        for _ in 0..<400 {
            if await condition() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("异步请求未到达预期边界")
        throw URLError(.timedOut)
    }
}

private struct IdentityProvider: BookContentProvider {
    let gate: IdentityGate
    func fetchChapters(for book: BookDescriptor) async throws -> [ChapterMeta] { await gate.directory() }
    func fetchContent(for book: BookDescriptor, chapter: ChapterMeta) async throws -> String { await gate.body() }
}

private actor IdentityGate {
    private var directoryContinuation: CheckedContinuation<[ChapterMeta], Never>?
    private var bodyContinuation: CheckedContinuation<String, Never>?
    var directoryStarted: Bool { directoryContinuation != nil }
    var bodyStarted: Bool { bodyContinuation != nil }
    func directory() async -> [ChapterMeta] { await withCheckedContinuation { directoryContinuation = $0 } }
    func body() async -> String { await withCheckedContinuation { bodyContinuation = $0 } }
    func finishDirectory(_ chapters: [ChapterMeta]) { directoryContinuation?.resume(returning: chapters); directoryContinuation = nil }
    func finishBody() { bodyContinuation?.resume(returning: "迟到旧正文"); bodyContinuation = nil }
}
