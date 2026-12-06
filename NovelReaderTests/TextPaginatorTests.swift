import CoreGraphics
import Foundation
import UIKit
import XCTest
@testable import NovelReader

final class TextPaginatorTests: XCTestCase {
    func testPaginationCoversEntireTextAndPreservesAnchorAcrossFontResize() {
        let paragraphs = (1...35).map { "第\($0)段：夜色如水，灯火阑珊处传来一阵清脆的铃声，仿佛在诉说一段尘封已久的往事。" }
        let body = paragraphs.joined(separator: "\n")
        let viewport = CGSize(width: 390, height: 700)

        let smallConfig = ReaderTypographyConfig(
            fontFamily: .system,
            fontSize: 16,
            lineSpacing: 8,
            paragraphSpacing: 12,
            horizontalMargin: 20,
            verticalInsetTop: 50,
            verticalInsetBottom: 40,
            theme: .paper
        )
        let smallAttr = TextPaginator.buildAttributedChapter(title: "第一章 夜雨", content: body, config: smallConfig)
        let smallPages = TextPaginator.paginate(attributedText: smallAttr, pageSize: viewport, config: smallConfig)

        XCTAssertGreaterThan(smallPages.count, 1)
        var expectedStart = 0
        for page in smallPages {
            XCTAssertEqual(page.range.location, expectedStart)
            XCTAssertGreaterThan(page.range.length, 0)
            expectedStart = NSMaxRange(page.range)
        }
        XCTAssertEqual(expectedStart, smallAttr.length)

        let anchorOffset = smallPages[1].range.location
        let largeConfig = ReaderTypographyConfig(
            fontFamily: .system,
            fontSize: 24,
            lineSpacing: 12,
            paragraphSpacing: 16,
            horizontalMargin: 20,
            verticalInsetTop: 50,
            verticalInsetBottom: 40,
            theme: .dark
        )
        let largeAttr = TextPaginator.buildAttributedChapter(title: "第一章 夜雨", content: body, config: largeConfig)
        let largePages = TextPaginator.paginate(attributedText: largeAttr, pageSize: viewport, config: largeConfig)

        XCTAssertGreaterThan(largePages.count, smallPages.count)
        let mappedIndex = TextPaginator.pageIndex(forCharOffset: anchorOffset, in: largePages)
        XCTAssertTrue(largePages.indices.contains(mappedIndex))
        let mappedRange = largePages[mappedIndex].range
        XCTAssertTrue(anchorOffset >= mappedRange.location && anchorOffset < NSMaxRange(mappedRange))
    }

    func testPaginationGuardMarksTruncationWithoutDroppingEarlierPages() {
        // Production cap is 5000; the test hook keeps this test under a second.
        let testCap = 40
        UserDefaults.standard.set(testCap, forKey: TextPaginator.paginationTestCountKey)
        defer { UserDefaults.standard.removeObject(forKey: TextPaginator.paginationTestCountKey) }
        let config = ReaderTypographyConfig(
            fontFamily: .system,
            fontSize: 16,
            lineSpacing: 8,
            paragraphSpacing: 12,
            horizontalMargin: 20,
            verticalInsetTop: 50,
            verticalInsetBottom: 40,
            theme: .paper
        )
        let attr = TextPaginator.buildAttributedChapter(
            title: "超长章",
            content: String(repeating: "这是一个非常非常非常长的正文段落，用于测试分页保护上限是否可以正确标记截断。\n", count: 60_000),
            config: config
        )
        let pages = TextPaginator.paginate(
            attributedText: attr,
            pageSize: CGSize(width: 390, height: 700),
            config: config
        )
        XCTAssertEqual(pages.count, testCap)
        XCTAssertTrue(pages.last?.isTruncated == true)
        XCTAssertTrue(pages.dropLast().allSatisfy { !$0.isTruncated })
    }

    func testDuplicateTitleStripRemapsParagraphCommentAnchors() {
        let content = "第一章 夜雨\n第一段正文。\n第二段正文。\n第三段正文。\n"
        let comments = ChapterCommentsBundle(anchors: [
            CommentAnchor(id: "dup", paragraphIndex: 0, kind: .paragraph, count: 1, previewText: "第一章 夜雨"),
            CommentAnchor(id: "first", paragraphIndex: 1, kind: .paragraph, count: 2, previewText: "第一段正文"),
            CommentAnchor(id: "second", paragraphIndex: 2, kind: .godComment, count: 3, previewText: "第二段正文"),
            CommentAnchor(id: "chapter", paragraphIndex: -1, kind: .chapter, count: 4, previewText: "")
        ])
        let result = TextPaginator.stripDuplicateLeadingTitle(chapterTitle: "第一章 夜雨", content: content, comments: comments)
        XCTAssertFalse(result.text.contains("第一章 夜雨"))
        let anchors = result.comments?.anchors ?? []
        XCTAssertTrue(anchors.contains { $0.id == "dup" && $0.paragraphIndex == 0 })
        XCTAssertTrue(anchors.contains { $0.id == "first" && $0.paragraphIndex == 0 })
        XCTAssertTrue(anchors.contains { $0.id == "second" && $0.paragraphIndex == 1 })
        XCTAssertTrue(anchors.contains { $0.id == "chapter" && $0.paragraphIndex == -1 })
    }

    func testCustomThemeColorsIndentAndAlignment() throws {
        let darkHex = UIColor(hexString: "#121316")
        let lightHex = UIColor(hexString: "#F5ECD7")
        XCTAssertNotNil(darkHex)
        XCTAssertNotNil(lightHex)
        XCTAssertEqual(darkHex?.hexString, "#121316")
        XCTAssertTrue(darkHex?.isPerceivedDark == true)
        XCTAssertTrue(lightHex?.isPerceivedDark == false)

        let customConfig = ReaderTypographyConfig(
            fontFamily: .songti,
            fontSize: 20,
            lineSpacing: 10,
            paragraphSpacing: 18,
            horizontalMargin: 24,
            verticalInsetTop: 50,
            verticalInsetBottom: 40,
            firstLineIndentEnabled: false,
            textAlignment: .left,
            theme: .custom,
            customBackgroundHex: "#121316",
            customTextHex: "#E8E2D6"
        )
        XCTAssertTrue(customConfig.resolvedIsDark)
        XCTAssertEqual(customConfig.resolvedBackgroundUIColor.hexString, "#121316")
        XCTAssertEqual(customConfig.resolvedTextUIColor.hexString, "#E8E2D6")

        let attr = TextPaginator.buildAttributedChapter(title: "序", content: "正文测试段落", config: customConfig)
        let bodyLoc = (attr.string as NSString).range(of: "正文测试段落").location
        let style = attr.attribute(.paragraphStyle, at: bodyLoc, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertEqual(style?.firstLineHeadIndent, 0)
        XCTAssertEqual(style?.alignment, .left)
        XCTAssertEqual(style?.paragraphSpacing, 18)

        // Verify unsupported extension is rejected cleanly by CustomFontManager
        let fakeURL = FileManager.default.temporaryDirectory.appendingPathComponent("not_a_font.txt")
        try "hello".write(to: fakeURL, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: fakeURL) }
        XCTAssertThrowsError(try CustomFontManager.importFont(from: fakeURL))
    }

    func testChineseScriptConversion() {
        let traditional = "繁體中文小說閱讀器"
        let simplified = ChineseScriptMode.simplified.convert(traditional)
        XCTAssertEqual(simplified, "繁体中文小说阅读器")

        let backToTrad = ChineseScriptMode.traditional.convert("简体中文小说")
        XCTAssertEqual(backToTrad, "簡體中文小說")
        XCTAssertEqual(ChineseScriptMode.original.convert(traditional), traditional)
    }
}
