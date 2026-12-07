import Foundation
import XCTest
@testable import NovelReader

@MainActor
final class LocalComicAndPDFTests: XCTestCase {

    // MARK: - CBZ natural sort

    func testNaturalSortPutsPage2BeforePage10() {
        let names = ["page10.jpg", "page2.jpg", "page1.jpg", "page21.png", "page3.jpg"]
        XCTAssertEqual(
            LocalCBZProvider.naturalSortedImageEntries(names),
            ["page1.jpg", "page2.jpg", "page3.jpg", "page10.jpg", "page21.png"]
        )
    }

    func testNaturalSortHandlesZeroPaddingAndMixedPrefixes() {
        let names = ["ch01-002.webp", "ch01-001.webp", "ch01-010.webp", "cover.jpg"]
        let sorted = LocalCBZProvider.naturalSortedImageEntries(names)
        XCTAssertEqual(sorted, ["ch01-001.webp", "ch01-002.webp", "ch01-010.webp", "cover.jpg"])
    }

    func testNaturalSortIsStableForEqualNumericKeys() {
        let names = ["1a.png", "1b.png", "1a copy.png"]
        let sorted = LocalCBZProvider.naturalSortedImageEntries(names)
        XCTAssertEqual(sorted.count, 3)
        XCTAssertEqual(Set(sorted), Set(names))
    }

    func testNaturalSortOnEmptyAndSingleEntry() {
        XCTAssertTrue(LocalCBZProvider.naturalSortedImageEntries([]).isEmpty)
        XCTAssertEqual(LocalCBZProvider.naturalSortedImageEntries(["only.jpg"]), ["only.jpg"])
    }

    func testSupportedImageExtensions() {
        XCTAssertTrue(LocalCBZProvider.supportedExtensions.contains("jpg"))
        XCTAssertTrue(LocalCBZProvider.supportedExtensions.contains("jpeg"))
        XCTAssertTrue(LocalCBZProvider.supportedExtensions.contains("png"))
        XCTAssertTrue(LocalCBZProvider.supportedExtensions.contains("webp"))
        XCTAssertFalse(LocalCBZProvider.supportedExtensions.contains("txt"))
    }

    // MARK: - PDF page index

    func testPageIndexParsingAndClamping() {
        XCTAssertEqual(LocalPDFProvider.pageIndex(fromChapterURL: "page:5", pageCount: 10), 5)
        XCTAssertEqual(LocalPDFProvider.pageIndex(fromChapterURL: "page:0", pageCount: 10), 0)
        XCTAssertEqual(LocalPDFProvider.pageIndex(fromChapterURL: "page:999", pageCount: 10), 9)
        XCTAssertEqual(LocalPDFProvider.pageIndex(fromChapterURL: "page:-3", pageCount: 10), 0)
        XCTAssertEqual(LocalPDFProvider.pageIndex(fromChapterURL: "garbage", pageCount: 10), 0)
        XCTAssertEqual(LocalPDFProvider.pageIndex(fromChapterURL: "page:3", pageCount: 0), 0)
    }

    func testPDFAndCBZAreClassifiedAsNovelAndManga() {
        XCTAssertEqual(Book(title: "a", sourceType: .localPDF).resolvedMediaCategory, .novel)
        XCTAssertEqual(Book(title: "b", sourceType: .localCBZ).resolvedMediaCategory, .manga)
        XCTAssertTrue(BookSourceType.localCBZ.isManga)
        XCTAssertFalse(BookSourceType.localPDF.isManga)
        XCTAssertEqual(BookSourceType.localPDF.displayName, "本地 PDF")
        XCTAssertEqual(BookSourceType.localCBZ.displayName, "本地漫画包")
    }
}
