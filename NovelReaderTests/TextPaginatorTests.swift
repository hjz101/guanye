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

    /// Regression: when no glyph fits the frame at all, pagination used to `break` and silently drop the chapter tail.
    func testPaginationNeverDropsTailWhenNothingFits() {
        let config = ReaderTypographyConfig(
            fontFamily: .system,
            fontSize: 300,
            lineSpacing: 8,
            paragraphSpacing: 12,
            horizontalMargin: 20,
            verticalInsetTop: 50,
            verticalInsetBottom: 40,
            theme: .paper
        )
        let attr = TextPaginator.buildAttributedChapter(title: "第一章 夜雨", content: "夜色如水，灯火阑珊。", config: config)
        let pages = TextPaginator.paginate(attributedText: attr, pageSize: CGSize(width: 390, height: 200), config: config)

        XCTAssertFalse(pages.isEmpty)
        XCTAssertEqual(pages.first?.range.location, 0)
        XCTAssertEqual(NSMaxRange(pages[pages.count - 1].range), attr.length)
    }

    func testPaginationDoesNotTruncateChaptersAfterFiveThousandPages() {
        let config = ReaderTypographyConfig(
            fontFamily: .system,
            fontSize: 24,
            lineSpacing: 0,
            paragraphSpacing: 0,
            horizontalMargin: 0,
            verticalInsetTop: 0,
            verticalInsetBottom: 0,
            theme: .paper
        )
        let text = String(repeating: "字", count: 30_000)
        let attr = NSAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: 24)])
        let pages = TextPaginator.paginate(attributedText: attr, pageSize: CGSize(width: 41, height: 81), config: config)

        XCTAssertGreaterThan(pages.count, 5_000)
        var expectedStart = 0
        for page in pages {
            XCTAssertEqual(page.range.location, expectedStart)
            XCTAssertGreaterThan(page.range.length, 0)
            expectedStart = NSMaxRange(page.range)
        }
        XCTAssertEqual(expectedStart, attr.length)
    }

    func testPaginationKeepsTailWhenCoreTextCannotLayOutNextCharacter() {
        let config = ReaderTypographyConfig(
            fontFamily: .system,
            fontSize: 18,
            lineSpacing: 0,
            paragraphSpacing: 0,
            horizontalMargin: 20,
            verticalInsetTop: 40,
            verticalInsetBottom: 40,
            theme: .paper
        )
        let attr = NSMutableAttributedString(
            string: String(repeating: "正文。", count: 800),
            attributes: [.font: UIFont.systemFont(ofSize: 18)]
        )
        attr.append(NSAttributedString(string: "尾", attributes: [.font: UIFont.systemFont(ofSize: 5_000)]))
        let pages = TextPaginator.paginate(attributedText: attr, pageSize: CGSize(width: 390, height: 200), config: config)

        XCTAssertGreaterThan(pages.count, 1)
        XCTAssertEqual(NSMaxRange(pages[pages.count - 1].range), attr.length)
    }

    /// Regression: a short real first sentence that happened to be a substring of the chapter title was deleted as a duplicate heading.
    func testDuplicateTitleStrippingKeepsRealFirstSentence() {
        let body = "风雪夜归人。\n他推门走进屋，炉火还亮着。"
        let stripped = TextPaginator.stripDuplicateLeadingTitle(chapterTitle: "第一章 风雪夜归人", content: body)
        XCTAssertTrue(stripped.contains("风雪夜归人。"))

        let duplicated = TextPaginator.stripDuplicateLeadingTitle(chapterTitle: "第一章 风雪夜归人", content: "第一章 风雪夜归人\n他推门走进屋。")
        XCTAssertFalse(duplicated.contains("第一章 风雪夜归人"))
        XCTAssertTrue(duplicated.contains("他推门走进屋。"))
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
