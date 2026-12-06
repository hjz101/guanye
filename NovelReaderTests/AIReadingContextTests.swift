import SwiftData
import UIKit
import XCTest
@testable import NovelReader

@MainActor
final class AIReadingContextTests: XCTestCase {
    func testReaderUsesCurrentPageBoundaryAndOnlyFullyVisibleScrollParagraphs() async throws {
        let schema = Schema([Book.self, Chapter.self, Bookmark.self, LocalReaderNote.self, ReplaceRule.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let context = container.mainContext
        let book = Book(title: "阅读边界", sourceType: .customAPI)
        let first = "开篇😀。"
        let text = first + "\n" + String(repeating: "长篇正文用于分页。", count: 300) + "\n未读结局"
        context.insert(book)
        context.insert(Chapter(index: 0, title: "第一章", cachedContent: text, book: book))
        try context.save()
        let suite = "test.ai.boundary.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = ReaderSettingsStore(defaults: defaults)
        settings.pageTurnMode = .slide
        let vm = ReaderViewModel(book: book, modelContext: context, settings: settings, apiConfigSnapshot: .init(baseURL: "", bearerToken: "", useMockMode: false, isEnabled: false))
        vm.updateViewportSize(CGSize(width: 320, height: 460))
        await vm.loadInitialChapter()
        XCTAssertGreaterThan(vm.pageSlices.count, 2)
        XCTAssertTrue(vm.aiReadContextText.contains(first))
        XCTAssertFalse(vm.aiReadContextText.contains("未读结局"))
        settings.pageTurnMode = .vertical
        XCTAssertTrue(vm.aiReadContextText.isEmpty)
        vm.markAIParagraphVisible(0, text: first)
        XCTAssertEqual(vm.aiReadContextText, first)
        vm.markAIParagraphVisible(9999, text: first)
        XCTAssertEqual(vm.aiReadContextText, first)
        vm.markAIParagraphVisible(2, text: "未读结局")
        XCTAssertEqual(vm.aiReadContextText, first + "\n未读结局")
        await vm.loadChapter(at: 0)
        XCTAssertTrue(vm.aiReadContextText.isEmpty)
        vm.markAIParagraphVisible(0, text: first)
        vm.addQuickReplaceRule(for: first)
        XCTAssertEqual(vm.cleanedParagraphs.count, 2)
        XCTAssertTrue(vm.aiReadContextText.isEmpty, "Purification must not transfer visibility to a different paragraph")
        vm.markAIParagraphVisible(0, text: first)
        XCTAssertTrue(vm.aiReadContextText.isEmpty, "Stale visibility callbacks must not mark changed content as displayed")
    }

    func testPageBoundaryExcludesUnreadTextAndCommentSpoilers() {
        let text = NSMutableAttributedString(string: "标题\n", attributes: [.novelChapterTitleLine: true])
        text.append(NSAttributedString(string: "已读😀。", attributes: [.novelParagraphIndex: 0]))
        text.append(NSAttributedString(string: "评论剧透", attributes: [.novelCommentAnchorID: "comment"]))
        let end = text.length
        text.append(NSAttributedString(string: "尚未读到的结局", attributes: [.novelParagraphIndex: 0]))
        XCTAssertEqual(AIReadingContext.readText(from: text, throughUTF16Offset: end), "已读😀。")
        XCTAssertEqual(AIReadingContext.readText(from: text, throughUTF16Offset: 0), "")
    }

    func testUTF16BoundaryNeverLeaksPartialEmoji() {
        let text = NSAttributedString(string: "甲😀乙", attributes: [.novelParagraphIndex: 0])
        XCTAssertEqual(AIReadingContext.readText(from: text, throughUTF16Offset: 2), "甲")
        XCTAssertEqual(AIReadingContext.readText(from: text, throughUTF16Offset: 3), "甲😀")
    }

    func testContextIncludesRecentPriorChaptersWithoutFutureOrCurrentCachedContent() {
        let chapters = [
            AIReadingContext.ChapterExcerpt(index: 0, title: "第一章", text: "过远章节"),
            AIReadingContext.ChapterExcerpt(index: 1, title: "第二章", text: "前情"),
            AIReadingContext.ChapterExcerpt(index: 2, title: "第三章", text: "当前缓存含剧透"),
            AIReadingContext.ChapterExcerpt(index: 3, title: "第四章", text: "未来结局")
        ]
        let context = AIReadingContext.excerpt(mode: .recap, chapters: chapters, currentChapterIndex: 2, currentChapterTitle: "第三章", currentReadText: "读到这里", chapterCount: 2)
        XCTAssertTrue(context.contains("前情"))
        XCTAssertTrue(context.contains("读到这里"))
        XCTAssertFalse(context.contains("剧透"))
        XCTAssertFalse(context.contains("未来"))
        XCTAssertFalse(context.contains("过远"))
        let summary = AIReadingContext.excerpt(mode: .chapterSummary, chapters: chapters, currentChapterIndex: 2, currentChapterTitle: "第三章", currentReadText: "读到这里", chapterCount: 2)
        XCTAssertFalse(summary.contains("前情"))
        XCTAssertTrue(summary.contains("读到这里"))
    }

    func testEmptyReadBoundaryDoesNotFallBackToFullCurrentChapter() {
        let chapters = [AIReadingContext.ChapterExcerpt(index: 0, title: "第一章", text: "不该发送的全文")]
        XCTAssertTrue(AIReadingContext.excerpt(mode: .recap, chapters: chapters, currentChapterIndex: 0, currentChapterTitle: "第一章", currentReadText: "", chapterCount: 3).isEmpty)
        XCTAssertTrue(AIReadingContext.excerpt(mode: .recap, chapters: [], currentChapterIndex: -1, currentChapterTitle: "", currentReadText: "", chapterCount: 0).isEmpty)
    }

    func testLongContextRetainsCurrentReadingBoundary() {
        let chapters = (0..<7).map { AIReadingContext.ChapterExcerpt(index: $0, title: "章节\($0)", text: String(repeating: "旧", count: 3000)) }
        let context = AIReadingContext.excerpt(mode: .recap, chapters: chapters, currentChapterIndex: 7, currentChapterTitle: "当前章", currentReadText: "当前进展", chapterCount: 8)
        XCTAssertLessThanOrEqual(context.count, 10000)
        XCTAssertTrue(context.contains("当前进展"))
    }
}
