import Foundation
import SwiftData
import XCTest
@testable import NovelReader

@MainActor
final class LocalLibrarySearchTests: XCTestCase {

    func testRepeatedBodyMatchesHaveDistinctHitIDs() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        let book = Book(title: "同章搜索", sourceType: .customAPI)
        context.insert(book)
        let text = String(repeating: "甲", count: 70) + "目标"
            + String(repeating: "乙", count: 70) + "目标"
            + String(repeating: "丙", count: 70) + "目标" + String(repeating: "丁", count: 70)
        context.insert(Chapter(index: 0, title: "第一章", cachedContent: text, book: book))
        try context.save()
        let service = LocalLibrarySearchService()
        var hits: [LocalLibraryHit] = []
        let task = service.search(keyword: "目标", in: context, onBatch: { hits += $0 }, onFinish: {})
        await task.value
        XCTAssertEqual(hits.count, 3, "前置：同章三处匹配均已返回")
        XCTAssertEqual(Set(hits.map(\.snippet)).count, 3, "前置：确实是三段不同位置")
        XCTAssertEqual(Set(hits.map(\.id)).count, hits.count, "ForEach 使用的 ID 不得因 snippet 相对位置相同而重复")
    }

    func testDiacriticInsensitiveSearchReturnsOriginalStringOffsets() throws {
        let text = "Cafe\u{301} 后面目标。"
        let matches = LocalLibraryMatcher.ranges(of: "目标", in: text, limit: 1)
        let match = try XCTUnwrap(matches.first)
        let actual = (text as NSString).substring(with: NSRange(location: match.lowerBound, length: match.count))
        XCTAssertEqual(actual, "目标", "前文存在组合音标时，命中范围也必须映射回原文")
        let snippet = LocalLibraryMatcher.snippet(in: text, around: match)
        XCTAssertEqual((snippet.text as NSString).substring(with: NSRange(location: snippet.highlight.lowerBound, length: snippet.highlight.count)), "目标")
    }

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

    func testBodySearchRetainsTheMatchedBodyParagraph() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        let book = Book(title: "定位书", sourceType: .localTXT)
        let chapter = Chapter(index: 7, title: "第八章", cachedContent: "第八章\n第一段正文。\n第二段包含定位关键词。")
        context.insert(book)
        context.insert(chapter)
        chapter.book = book
        try context.save()
        let service = LocalLibrarySearchService()
        var hits: [LocalLibraryHit] = []
        await service.search(keyword: "定位关键词", in: context, onBatch: { hits += $0 }, onFinish: {}).value
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits.first?.chapterIndex, 7)
        XCTAssertEqual(hits.first?.paragraphIndex, 1, "正文定位必须使用去除重复章标题后的段落坐标")
    }

    func testSnippetHighlightStaysAlignedWhenTheLeftBoundarySplitsASurrogatePair() {
        let text = "😀" + String(repeating: "甲", count: 35) + "目标" + String(repeating: "乙", count: 50)
        let match = LocalLibraryMatcher.ranges(of: "目标", in: text, limit: 1)[0]
        let snippet = LocalLibraryMatcher.snippet(in: text, around: match)
        let selected = (snippet.text as NSString).substring(with: NSRange(snippet.highlight))
        XCTAssertEqual(selected, "目标")
    }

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

    func testNoteAndBookmarkHitsKeepTheirOriginalPositionKinds() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        let suite = "LocalLibrarySearchTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let book = Book(title: "位置坐标", sourceType: .localTXT)
        context.insert(book)
        book.chapters = [
            Chapter(index: 7, title: "开篇", cachedContent: "开篇正文。", book: book),
            Chapter(index: 42, title: "长章", cachedContent: String(repeating: "很长的前文铺满书页。\n", count: 80) + "目标正文。", book: book)
        ]
        let vm = ReaderViewModel(book: book, modelContext: context, settings: ReaderSettingsStore(defaults: defaults))
        defer { vm.setPrivacyLocked(true) }
        vm.viewportSize = CGSize(width: 320, height: 480)
        await vm.loadChapter(at: 1)
        let bodyOffset = (vm.fullAttributedText.string as NSString).range(of: "目标正文").location
        let expectedPage = TextPaginator.pageIndex(forCharOffset: bodyOffset, in: vm.pageSlices)
        XCTAssertGreaterThan(expectedPage, 0)
        context.insert(LocalReaderNote(bookID: book.id, chapterIndex: 1, paragraphIndex: 80, content: "坐标笔记"))
        let textMark = Bookmark(chapterIndex: 1, chapterTitle: "长章", charOffset: bodyOffset,
            excerpt: "坐标文字书签", book: book, positionKind: .textUTF16)
        let speechMark = Bookmark(chapterIndex: 1, chapterTitle: "长章", charOffset: 81,
            excerpt: "坐标朗读书签", book: book, positionKind: .ttsParagraph)
        context.insert(textMark)
        context.insert(speechMark)
        let legacyMark = Bookmark(chapterIndex: 1, chapterTitle: "长章", charOffset: 81,
            excerpt: "坐标旧书签", book: book)
        context.insert(legacyMark)
        try context.save()
        let service = LocalLibrarySearchService()
        var hits: [LocalLibraryHit] = []
        await service.search(keyword: "坐标", in: context, onBatch: { hits += $0 }, onFinish: {}).value
        let note = try XCTUnwrap(hits.first(where: { $0.kind == .note }))
        let text = try XCTUnwrap(hits.first(where: { $0.id == "bookmark-\(textMark.id.uuidString)" }))
        let speech = try XCTUnwrap(hits.first(where: { $0.id == "bookmark-\(speechMark.id.uuidString)" }))
        for hit in [note, text, speech] {
            await vm.loadChapter(at: 0)
            await vm.loadLocalLibraryTarget(hit.readingTarget)
            XCTAssertEqual(vm.currentChapterIndex, 1)
            XCTAssertEqual(vm.currentPageIndex, expectedPage, hit.id)
            XCTAssertNil(vm.errorMessage)
        }
        let legacy = try XCTUnwrap(hits.first(where: { $0.id == "bookmark-\(legacyMark.id.uuidString)" }))
        await vm.loadChapter(at: 0)
        await vm.loadLocalLibraryTarget(legacy.readingTarget)
        XCTAssertEqual(vm.currentChapterIndex, 0, "未确认坐标种类的旧 TXT 书签仍需修复确认")
        XCTAssertNotNil(vm.errorMessage)
    }

    func testBodyTargetResolvesStableChapterIdentityAfterReorderingAndRejectsRemoval() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        let suite = "LocalLibrarySearchTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let book = Book(title: "章节身份", sourceType: .localTXT)
        context.insert(book)
        let first = Chapter(index: 7, title: "开篇", cachedContent: "开篇正文", book: book)
        let target = Chapter(index: 42, title: "尾章", cachedContent: "只有此章有定位目标", book: book)
        book.chapters = [first, target]
        try context.save()
        let service = LocalLibrarySearchService()
        var hits: [LocalLibraryHit] = []
        await service.search(keyword: "定位目标", in: context, onBatch: { hits += $0 }, onFinish: {}).value
        let hit = try XCTUnwrap(hits.first)
        let added = Chapter(index: 0, title: "新增前言", cachedContent: "前言", book: book)
        context.insert(added)
        try context.save()
        let vm = ReaderViewModel(book: book, modelContext: context, settings: ReaderSettingsStore(defaults: defaults))
        defer { vm.setPrivacyLocked(true) }
        await vm.loadLocalLibraryTarget(hit.readingTarget)
        XCTAssertEqual(vm.currentChapterIndex, 2, "稳定章节身份优先于搜索时的数组下标")
        XCTAssertTrue(vm.currentChapterText.contains("定位目标"))
        vm.chapters = [first]
        await vm.loadChapter(at: 0)
        let rendered = vm.renderToken
        await vm.loadLocalLibraryTarget(hit.readingTarget)
        XCTAssertEqual(vm.renderToken, rendered, "目标章节已删除时不可回退到同下标的其他章节")
        XCTAssertEqual(vm.currentChapterText, "开篇正文")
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
