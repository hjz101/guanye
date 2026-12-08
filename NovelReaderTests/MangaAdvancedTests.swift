import Foundation
import XCTest
@testable import NovelReader

@MainActor
final class MangaAdvancedTests: XCTestCase {

    // MARK: - Reading mode

    func testVerticalIsNotPagedAndOthersAre() {
        XCTAssertFalse(MangaReadingMode.vertical.isPaged)
        XCTAssertTrue(MangaReadingMode.rightToLeft.isPaged)
        XCTAssertTrue(MangaReadingMode.leftToRight.isPaged)
        XCTAssertEqual(MangaReadingMode.allCases.count, 3)
        XCTAssertEqual(MangaReadingMode.rightToLeft.label, "日漫右翻")
    }

    func testModePersistsAcrossStoreRecreation() {
        let suite = "test.manga.mode." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let first = ReaderSettingsStore(defaults: defaults)
        first.mangaReadingMode = .rightToLeft
        first.mangaDoublePageEnabled = true

        let reopened = ReaderSettingsStore(defaults: defaults)
        XCTAssertEqual(reopened.mangaReadingMode, .rightToLeft)
        XCTAssertTrue(reopened.mangaDoublePageEnabled)
    }

    // MARK: - Page pairing

    func testSinglePageModeKeepsEveryPageInOrder() {
        XCTAssertEqual(MangaPageLayout.rows(pageCount: 4, doublePage: false, rightToLeft: false),
                       [[0], [1], [2], [3]])
    }

    func testDoublePagePairsLeftToRightInOrder() {
        XCTAssertEqual(MangaPageLayout.rows(pageCount: 5, doublePage: true, rightToLeft: false),
                       [[0, 1], [2, 3], [4]])
    }

    func testDoublePageReversesPairsForRightToLeft() {
        XCTAssertEqual(MangaPageLayout.rows(pageCount: 4, doublePage: true, rightToLeft: true),
                       [[1, 0], [3, 2]])
    }

    func testEmptyAndSinglePageCases() {
        XCTAssertTrue(MangaPageLayout.rows(pageCount: 0, doublePage: true, rightToLeft: true).isEmpty)
        XCTAssertEqual(MangaPageLayout.rows(pageCount: 1, doublePage: true, rightToLeft: true), [[0]])
    }

    func testPairsNeverDropOrDuplicateEdges() {
        for count in 0..<20 {
            for rtl in [false, true] {
                let rows = MangaPageLayout.rows(pageCount: count, doublePage: true, rightToLeft: rtl)
                let flat = rows.flatMap { $0 }
                XCTAssertEqual(Set(flat).count, count, "页面不能重复")
                XCTAssertEqual(flat.count, count, "页面不能丢失")
            }
        }
    }

    // MARK: - Prefetch

    func testPrefetchWindowStartsAtCurrentAndIsBounded() {
        XCTAssertEqual(MangaPageLayout.prefetchWindow(current: 0, pageCount: 20), [0, 1, 2, 3, 4])
        XCTAssertEqual(MangaPageLayout.prefetchWindow(current: 18, pageCount: 20), [18, 19])
        XCTAssertTrue(MangaPageLayout.prefetchWindow(current: 3, pageCount: 0).isEmpty)
        // Out-of-range current is clamped rather than trapping.
        XCTAssertEqual(MangaPageLayout.prefetchWindow(current: 999, pageCount: 3), [2])
        XCTAssertEqual(MangaPageLayout.prefetchWindow(current: -4, pageCount: 3), [0, 1, 2])
    }
}
