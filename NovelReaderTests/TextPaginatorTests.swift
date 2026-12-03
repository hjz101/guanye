import CoreGraphics
import Foundation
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
        // Verify contiguous coverage with zero dropped characters
        var expectedStart = 0
        for page in smallPages {
            XCTAssertEqual(page.range.location, expectedStart)
            XCTAssertGreaterThan(page.range.length, 0)
            expectedStart = NSMaxRange(page.range)
        }
        XCTAssertEqual(expectedStart, smallAttr.length)

        // Enlarge font and confirm more pages + valid anchor restoration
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
}
