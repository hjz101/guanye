import Foundation
import SwiftData
import XCTest
@testable import NovelReader

@MainActor
final class BugReviewDirectoryIdentityBoundaryTests: XCTestCase {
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
        let schema = Schema([Book.self, Chapter.self, Bookmark.self])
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
