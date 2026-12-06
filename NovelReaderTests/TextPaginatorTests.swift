import CoreGraphics
import Foundation
import UIKit
import XCTest
@testable import NovelReader

final class TextPaginatorTests: XCTestCase {
    func testLeadingTitleMatchingPreservesSentencesAndUncertainSubstrings() {
        let cases = [
            ("第一章 风雪夜归人", "风雪夜归人。"),
            ("风雪夜归人", "风雪夜归人。"),
            ("风雪夜归人", "风雪夜归人来了。"),
            ("第一章 风雪夜归人已到", "风雪夜归人"),
            ("第一章 风雪夜归人", "第一章 风雪夜归人。"),
            ("风雪，夜归人", "风雪夜归人"),
            ("风雪+夜归人", "风雪夜归人"),
            ("第1章 风雪夜归人", "第2章 风雪夜归人")
        ]
        let comments = ChapterCommentsBundle(anchors: [
            CommentAnchor(id: "opening", paragraphIndex: 0, kind: .paragraph, count: 2, previewText: "开篇"),
            CommentAnchor(id: "tail", paragraphIndex: 1, kind: .godComment, count: 1, previewText: "尾文"),
            CommentAnchor(id: "chapter", paragraphIndex: -1, kind: .chapter, count: 3, previewText: "")
        ])
        for (title, opening) in cases {
            let content = "\r\n  \(opening)  \r\n\r\n完整尾文 TAIL。\r\n"
            XCTAssertEqual(TextPaginator.stripDuplicateLeadingTitle(chapterTitle: title, content: content), content, opening)
            let result = TextPaginator.stripDuplicateLeadingTitle(chapterTitle: title, content: content, comments: comments)
            XCTAssertEqual(result.text, content, opening)
            XCTAssertEqual(result.comments, comments, opening)
        }
    }

    func testIndependentDuplicateTitlesAllowOnlyHeadingAndWhitespaceDifferences() {
        let cases = [
            ("第一章 风雪夜归人", "第一章风雪夜归人"),
            ("第 1 章 初入长安", "第1章：初入长安"),
            ("第十二回 山雨欲来", "第 十二 回 — 山雨欲来"),
            ("Chapter 12 Homecoming", "chapter 12: Homecoming"),
            ("第一章 风雪，夜归人", "第一章：风雪，夜归人")
        ]
        let comments = ChapterCommentsBundle(anchors: [
            CommentAnchor(id: "opening", paragraphIndex: 1, kind: .paragraph, count: 2, previewText: "首段"),
            CommentAnchor(id: "tail", paragraphIndex: 2, kind: .godComment, count: 1, previewText: "尾文"),
            CommentAnchor(id: "chapter", paragraphIndex: -1, kind: .chapter, count: 3, previewText: "")
        ])
        for (title, heading) in cases {
            let content = "\n  \(heading)  \n\n首段正文。\n完整尾文 TAIL。\n"
            let expected = "\n\n首段正文。\n完整尾文 TAIL。\n"
            XCTAssertEqual(TextPaginator.stripDuplicateLeadingTitle(chapterTitle: title, content: content), expected, heading)
            let result = TextPaginator.stripDuplicateLeadingTitle(chapterTitle: title, content: content, comments: comments)
            XCTAssertEqual(result.text, expected, heading)
            XCTAssertEqual(result.comments?.anchors.map(\.paragraphIndex), [0, 1, -1], heading)
            XCTAssertEqual(result.comments?.anchors.map(\.id), ["opening", "tail", "chapter"], heading)
        }
    }

    func testHTMLBodyKeepsItsOpeningSentenceParagraphsAndTail() {
        let html = "<div><p>风雪<span>夜归人。</span></p><p>第二段<em>正文</em>。</p><p>完整尾文 TAIL。</p></div>"
        let plain = LegadoProvider.sanitizeChapterProse(html)
        let expected = "风雪夜归人。\n第二段正文。\n完整尾文 TAIL。"
        XCTAssertEqual(plain, expected)
        XCTAssertEqual(TextPaginator.stripDuplicateLeadingTitle(chapterTitle: "第一章 风雪夜归人", content: plain), expected)
        let result = TextPaginator.stripDuplicateLeadingTitle(chapterTitle: "第一章 风雪夜归人", content: plain, comments: nil)
        XCTAssertEqual(result.text, expected)
        XCTAssertNil(result.comments)
    }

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

    func testPaginationIgnoresLegacyPageCapAndReachesTheActualTail() {
        UserDefaults.standard.set(3, forKey: TextPaginator.paginationTestCountKey)
        defer { UserDefaults.standard.removeObject(forKey: TextPaginator.paginationTestCountKey) }
        let config = ReaderTypographyConfig(
            fontFamily: .system, fontSize: 18, lineSpacing: 8, paragraphSpacing: 12,
            horizontalMargin: 20, verticalInsetTop: 40, verticalInsetBottom: 40, theme: .paper
        )
        let body = String(repeating: "灯火映着书页，窗外的风声渐渐远去。正文应当在正常几何下完整可读。\n", count: 35) + "尾文 SENTINEL"
        let attr = TextPaginator.buildAttributedChapter(title: "完整章节", content: body, config: config)
        let pages = TextPaginator.paginate(attributedText: attr, pageSize: CGSize(width: 320, height: 480), config: config)
        XCTAssertGreaterThan(pages.count, 3)
        var end = 0
        for (index, page) in pages.enumerated() {
            XCTAssertEqual(page.pageIndex, index)
            XCTAssertEqual(page.range.location, end)
            XCTAssertGreaterThan(page.range.length, 0)
            end = NSMaxRange(page.range)
            XCTAssertLessThanOrEqual(end, attr.length)
        }
        XCTAssertEqual(end, attr.length)
        let tail = (attr.string as NSString).range(of: "SENTINEL").location
        XCTAssertEqual(TextPaginator.pageIndex(forCharOffset: tail, in: pages), pages.count - 1)
        XCTAssertTrue(pages.last.map { attr.attributedSubstring(from: $0.range).string.contains("SENTINEL") } == true)
    }

    func testInvalidViewportCannotMasqueradeAsACompleteSinglePage() {
        let config = ReaderTypographyConfig(
            fontFamily: .system, fontSize: 18, lineSpacing: 8, paragraphSpacing: 12,
            horizontalMargin: 20, verticalInsetTop: 40, verticalInsetBottom: 40, theme: .paper
        )
        let attr = TextPaginator.buildAttributedChapter(title: "章节", content: "应当可读的正文", config: config)
        for viewport in [CGSize.zero, CGSize(width: CGFloat.nan, height: 700), CGSize(width: 390, height: CGFloat.nan)] {
            XCTAssertTrue(TextPaginator.paginate(attributedText: attr, pageSize: viewport, config: config).isEmpty)
        }
    }

    func testInvalidTypographyFailsBeforeNativeFontAndParagraphConstruction() {
        for size in [CGFloat.nan, .infinity, -.infinity, 0, -1, .greatestFiniteMagnitude] {
            let config = ReaderTypographyConfig(
                fontFamily: .system, fontSize: size, lineSpacing: 8, paragraphSpacing: 12,
                horizontalMargin: 20, verticalInsetTop: 40, verticalInsetBottom: 40, theme: .paper
            )
            let attr = TextPaginator.buildAttributedChapter(title: "章节", content: "正文", config: config)
            XCTAssertEqual(attr.length, 0)
            XCTAssertTrue(TextPaginator.paginate(attributedText: NSAttributedString(string: "正文"), pageSize: CGSize(width: 320, height: 480), config: config).isEmpty)
        }
        for spacing in [CGFloat.nan, .infinity, -1] {
            let config = ReaderTypographyConfig(
                fontFamily: .system, fontSize: 18, lineSpacing: spacing, paragraphSpacing: 12,
                horizontalMargin: 20, verticalInsetTop: 40, verticalInsetBottom: 40, theme: .paper
            )
            XCTAssertEqual(TextPaginator.buildAttributedChapter(title: "章节", content: "正文", config: config).length, 0)
        }
    }

    func testCoreTextNoProgressFailsInsteadOfReturningAnUnreadableTail() {
        let config = ReaderTypographyConfig(
            fontFamily: .system, fontSize: 18, lineSpacing: 8, paragraphSpacing: 12,
            horizontalMargin: 20, verticalInsetTop: 40, verticalInsetBottom: 40, theme: .paper
        )
        let oversized = NSAttributedString(string: "大字无法落在本页", attributes: [.font: UIFont.systemFont(ofSize: 800)])
        XCTAssertTrue(TextPaginator.paginate(attributedText: oversized, pageSize: CGSize(width: 320, height: 480), config: config).isEmpty)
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
