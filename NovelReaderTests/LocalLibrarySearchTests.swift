import Foundation
import SwiftData
import XCTest
@testable import NovelReader

@MainActor
final class LocalLibrarySearchTests: XCTestCase {

    // MARK: - Matching

    func testFindsAllOccurrencesCaseInsensitively() {
        let text = "The rain fell. THE RAIN stopped. the rain returned."
        let ranges = LocalLibraryMatcher.ranges(of: "the rain", in: text, limit: 10)
        XCTAssertEqual(ranges.count, 3)
        XCTAssertTrue(zip(ranges, ranges.dropFirst()).allSatisfy { $0.upperBound <= $1.lowerBound })
    }

    func testChineseKeywordMatching() {
        let text = "江湖夜雨十年灯，江湖路远。"
        let ranges = LocalLibraryMatcher.ranges(of: "江湖", in: text, limit: 10)
        XCTAssertEqual(ranges.count, 2)
    }

    func testLimitIsHonoredSoOneProlificBookCannotFlood() {
        let text = String(repeating: "重复关键词。", count: 100)
        let ranges = LocalLibraryMatcher.ranges(of: "关键词", in: text, limit: LocalLibraryMatcher.maximumHitsPerChapter)
        XCTAssertEqual(ranges.count, LocalLibraryMatcher.maximumHitsPerChapter)
    }

    func testEmptyOrWhitespaceKeywordReturnsNothing() {
        XCTAssertTrue(LocalLibraryMatcher.ranges(of: "", in: "任意正文", limit: 5).isEmpty)
        XCTAssertTrue(LocalLibraryMatcher.ranges(of: "   ", in: "任意正文", limit: 5).isEmpty)
    }

    // MARK: - Snippets

    func testSnippetAddsEllipsisOnlyOnTruncatedSides() {
        let short = "江湖夜雨"
        let range = LocalLibraryMatcher.ranges(of: "夜雨", in: short, limit: 1)[0]
        let snippet = LocalLibraryMatcher.snippet(in: short, around: range)
        XCTAssertEqual(snippet.text, "江湖夜雨", "整段都装得下时不应加省略号")

        let long = String(repeating: "前", count: 200) + "关键词" + String(repeating: "后", count: 200)
        let longRange = LocalLibraryMatcher.ranges(of: "关键词", in: long, limit: 1)[0]
        let longSnippet = LocalLibraryMatcher.snippet(in: long, around: longRange)
        XCTAssertTrue(longSnippet.text.hasPrefix("…"))
        XCTAssertTrue(longSnippet.text.hasSuffix("…"))
    }

    func testSnippetHighlightRangePointsAtTheKeyword() {
        let text = String(repeating: "甲", count: 100) + "目标" + String(repeating: "乙", count: 100)
        let match = LocalLibraryMatcher.ranges(of: "目标", in: text, limit: 1)[0]
        let snippet = LocalLibraryMatcher.snippet(in: text, around: match)
        let utf16 = Array(snippet.text.utf16)
        let highlighted = String(decoding: utf16[snippet.highlight.lowerBound..<snippet.highlight.upperBound], as: UTF16.self)
        XCTAssertEqual(highlighted, "目标")
    }

    func testSnippetNeverCutsASurrogatePair() {
        let text = String(repeating: "😀", count: 60) + "关键词" + String(repeating: "😀", count: 60)
        let match = LocalLibraryMatcher.ranges(of: "关键词", in: text, limit: 1)[0]
        let snippet = LocalLibraryMatcher.snippet(in: text, around: match)
        XCTAssertFalse(snippet.text.unicodeScalars.contains { $0.value == 0xD83D || $0.value == 0xDE00 })
        XCTAssertTrue(snippet.text.contains("关键词"))
    }

    func testUTF16RangeConversionRejectsOutOfBounds() {
        let text = "短句"
        XCTAssertNil(LocalLibraryMatcher.stringRange(for: 0..<100, in: text))
        XCTAssertNil(LocalLibraryMatcher.stringRange(for: -1..<2, in: text))
        XCTAssertNotNil(LocalLibraryMatcher.stringRange(for: 0..<2, in: text))
    }

    // MARK: - Coordinator

    func testCoordinatorFindsBodyNotesAndBookmarks() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        let book = Book(title: "江湖录", author: "无名", sourceType: .localTXT)
        context.insert(book)
        for index in 0..<3 {
            let chapter = Chapter(index: index, title: "第\(index + 1)章", cachedContent: "江湖夜雨十年灯 \(index)")
            chapter.book = book
            context.insert(chapter)
        }
        context.insert(LocalReaderNote(bookID: book.id, chapterIndex: 1, paragraphIndex: 0, content: "江湖读后感"))
        context.insert(Bookmark(chapterIndex: 2, chapterTitle: "第3章", charOffset: 0, excerpt: "江湖摘录", book: book))
        try context.save()

        let service = LocalLibrarySearchService()
        var hits: [LocalLibraryHit] = []
        let finished = expectation(description: "finished")
        service.search(keyword: "江湖", in: context, onBatch: { hits.append(contentsOf: $0) }, onFinish: {
            finished.fulfill()
        })
        await fulfillment(of: [finished], timeout: 5)

        XCTAssertEqual(hits.filter { $0.kind == .content }.count, 3)
        XCTAssertEqual(hits.filter { $0.kind == .note }.count, 1)
        XCTAssertEqual(hits.filter { $0.kind == .bookmark }.count, 1)
        XCTAssertTrue(hits.allSatisfy { $0.bookID == book.id })
        XCTAssertEqual(hits.first(where: { $0.kind == .note })?.chapterIndex, 1)
        XCTAssertEqual(hits.first(where: { $0.kind == .bookmark })?.chapterIndex, 2)
    }

    func testPerBookLimitIsEnforced() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        let book = Book(title: "重复", author: "", sourceType: .localTXT)
        context.insert(book)
        for index in 0..<50 {
            let chapter = Chapter(index: index, title: "章\(index)", cachedContent: String(repeating: "关键词", count: 20))
            chapter.book = book
            context.insert(chapter)
        }
        try context.save()

        let service = LocalLibrarySearchService()
        var hits: [LocalLibraryHit] = []
        let finished = expectation(description: "finished")
        service.search(keyword: "关键词", in: context, onBatch: { hits.append(contentsOf: $0) }, onFinish: {
            finished.fulfill()
        })
        await fulfillment(of: [finished], timeout: 5)

        XCTAssertLessThanOrEqual(hits.count, LocalLibraryMatcher.maximumHitsPerBook, "一本书的命中数必须有上限")
    }

    func testEmptyKeywordFinishesImmediatelyWithoutHits() async throws {
        let container = try makeContainer()
        let service = LocalLibrarySearchService()
        var hits: [LocalLibraryHit] = []
        let finished = expectation(description: "finished")
        service.search(keyword: "  ", in: container.mainContext, onBatch: { hits.append(contentsOf: $0) }, onFinish: {
            finished.fulfill()
        })
        await fulfillment(of: [finished], timeout: 2)
        XCTAssertTrue(hits.isEmpty)
    }

    func testNewSearchCancelsPreviousOne() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        let book = Book(title: "书", author: "", sourceType: .localTXT)
        context.insert(book)
        for index in 0..<30 {
            let chapter = Chapter(index: index, title: "章\(index)", cachedContent: String(repeating: "甲", count: 2000))
            chapter.book = book
            context.insert(chapter)
        }
        try context.save()

        let service = LocalLibrarySearchService()
        var firstHits: [LocalLibraryHit] = []
        service.search(keyword: "甲", in: context, onBatch: { firstHits.append(contentsOf: $0) }, onFinish: {})
        var secondHits: [LocalLibraryHit] = []
        let finished = expectation(description: "second finished")
        service.search(keyword: "乙", in: context, onBatch: { secondHits.append(contentsOf: $0) }, onFinish: {
            finished.fulfill()
        })
        await fulfillment(of: [finished], timeout: 5)
        XCTAssertTrue(firstHits.isEmpty, "被取消的旧搜索不能继续投递结果")
    }

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([
            Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self,
            ReplaceRule.self, ReadingSession.self, LocalReaderNote.self,
            PendingTXTRecovery.self, BookCharacterEntry.self
        ])
        return try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
    }
}
