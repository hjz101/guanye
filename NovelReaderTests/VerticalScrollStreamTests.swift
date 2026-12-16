import SwiftData
import UIKit
import XCTest
@testable import NovelReader

@MainActor
final class VerticalScrollStreamTests: XCTestCase {

    func testInlineBubbleImageCacheRendersCrispImage() {
        var block = CSSStyleBlock()
        block.backgroundColor = .variable("--accent")
        block.borderRadius = 10
        let font = UIFont.systemFont(ofSize: 19)

        let result = ReaderCSSCommentBubbleImageCache.shared.bubbleImage(
            count: 28,
            block: block,
            baseFont: font,
            accent: .systemBlue,
            ink: .label,
            secondaryInk: .secondaryLabel,
            paper: .systemBackground,
            scale: 2.0
        )

        XCTAssertGreaterThan(result.size.width, 16)
        XCTAssertGreaterThan(result.size.height, 14)
        XCTAssertGreaterThan(result.image.size.width, 0)
        XCTAssertGreaterThan(result.image.size.height, 0)
    }

    func testInlineBubbleHitRectMeetsMinimumTapTargetAndWrapsCleanly() {
        let font = UIFont.systemFont(ofSize: 19)
        let shortRect = VerticalInlineBubbleLayoutMath.bubbleHitRect(
            plainText: "　　怎么当得起啊？！",
            font: font,
            containerSize: CGSize(width: 340, height: 28),
            bubbleSize: CGSize(width: 32, height: 22)
        )
        XCTAssertGreaterThanOrEqual(shortRect.width, 44)
        XCTAssertGreaterThanOrEqual(shortRect.height, 44)
        XCTAssertGreaterThan(shortRect.midX, 120)

        let fullLineText = String(repeating: "测", count: 18)
        let wrappedRect = VerticalInlineBubbleLayoutMath.bubbleHitRect(
            plainText: fullLineText,
            font: font,
            containerSize: CGSize(width: 340, height: 56),
            bubbleSize: CGSize(width: 44, height: 22)
        )
        XCTAssertGreaterThanOrEqual(wrappedRect.width, 44)
        XCTAssertGreaterThanOrEqual(wrappedRect.height, 44)
    }

    func testSeamlessVerticalAppendPreservesResetTokenAndSyncsActiveChapter() async throws {
        let schema = Schema([Book.self, Chapter.self, Bookmark.self, LocalReaderNote.self, BookSourceRecord.self])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = ModelContext(container)

        let book = Book(title: "测试书", author: "作者", sourceType: .localTXT, sourceIdentifier: "test-vertical")
        context.insert(book)
        let ch1 = Chapter(index: 0, title: "第一章 初见", url: "ch1", book: book)
        let ch2 = Chapter(index: 1, title: "第二章 再逢", url: "ch2", book: book)
        context.insert(ch1)
        context.insert(ch2)
        book.totalChapters = 2
        try context.save()

        let settings = ReaderSettingsStore()
        settings.pageTurnMode = .vertical

        let vm = ReaderViewModel(
            book: book,
            modelContext: context,
            settings: settings,
            chapterResolver: { chapter in
                if chapter.index == 0 {
                    return ParsedStructuredChapter(plainText: "第一段正文内容。\n第二段正文内容。", comments: .empty)
                }
                return ParsedStructuredChapter(plainText: "第二章第一段。\n第二章第二段。", comments: .empty)
            }
        )

        await vm.loadInitialChapter()
        let initialResetToken = vm.verticalStreamResetToken
        XCTAssertEqual(vm.verticalStreamChapters.count, 1)
        XCTAssertEqual(vm.currentChapterIndex, 0)

        await vm.appendNextVerticalChapterIfNeeded()
        XCTAssertEqual(vm.verticalStreamResetToken, initialResetToken)
        XCTAssertEqual(vm.verticalStreamChapters.count, 2)
        XCTAssertEqual(vm.verticalTailSegments.first?.title, "第二章 再逢")

        vm.activateScrolledVerticalChapter(to: 1)
        XCTAssertEqual(vm.currentChapterIndex, 1)
        XCTAssertEqual(vm.currentChapterTitle, "第二章 再逢")
        XCTAssertEqual(vm.verticalStreamResetToken, initialResetToken)
    }
}
