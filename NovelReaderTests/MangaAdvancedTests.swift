import Foundation
import SwiftData
import SwiftUI
import UIKit
import XCTest
@testable import NovelReader

@MainActor
final class MangaAdvancedTests: XCTestCase {
    func testPagedPrefetchPreservesChapterEpochAndAllowsNextChapterAppendAndProgress() async throws {
        let suite = "manga-prefetch.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = ReaderSettingsStore(defaults: defaults)
        settings.mangaReadingMode = .leftToRight
        let container = try ModelContainer(for: Book.self, BookSourceRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let book = Book(title: "分页本地漫画", sourceType: .localCBZ, lastReadAt: .distantPast)
        container.mainContext.insert(book)
        let root = LocalFileStorage.cbzExtractDirectory(for: book.id)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { LocalFileStorage.deleteBookFiles(for: book.id) }
        let data = try XCTUnwrap(UIGraphicsImageRenderer(size: CGSize(width: 3, height: 4)).image { _ in }.pngData())
        let urls = [root.appendingPathComponent("first.png"), root.appendingPathComponent("next.png")]
        for url in urls { try data.write(to: url) }
        let first = LegadoProvider.ResolvedMangaImage(index: 0, url: urls[0], headers: [:])
        let next = LegadoProvider.ResolvedMangaImage(index: 0, url: urls[1], headers: [:])
        let manager = ThemeManager(defaults: defaults, storageDirectory: root.appendingPathComponent("themes"))
        let player = TTSPlayer(engineConfig: TTSEngineConfigStore(defaults: defaults))
        defer { player.stop() }
        var session: MediaLoadSession?
        var sectionEpoch: UUID?
        let reader = MangaReaderView(book: book, initialImages: [first], chapterResolver: { _ in
            sectionEpoch = session?.epoch
            return [ChapterMeta(index: 0, title: "第一话", url: "first.png"), ChapterMeta(index: 1, title: "第二话", url: "next.png")]
        })
        session = reader.loads
        let host = UIHostingController(rootView: reader.environment(manager).environment(player).environment(settings).modelContainer(container))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        host.view.layoutIfNeeded()
        for _ in 0..<300 where MangaImageCache.shared.memoryImage(for: next) == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNotNil(sectionEpoch)
        XCTAssertEqual(session?.epoch, sectionEpoch, "Image prefetch must keep loaded sections' chapter epoch current")
        XCTAssertNotNil(MangaImageCache.shared.memoryImage(for: next), "The final tile must still append and prewarm the next chapter")
        XCTAssertGreaterThan(book.lastReadAt, .distantPast)
        XCTAssertEqual(book.totalChapters, 2)
    }

    func testPageJumpClampsToChapterAndRejectsEmptyOrNonfiniteTargets() {
        XCTAssertEqual(MangaReaderInteraction.pageIndex(for: -20, pageCount: 5, canCommit: true), 0)
        XCTAssertEqual(MangaReaderInteraction.pageIndex(for: 99, pageCount: 5, canCommit: true), 4)
        XCTAssertEqual(MangaReaderInteraction.pageIndex(for: 2.6, pageCount: 5, canCommit: true), 3)
        XCTAssertNil(MangaReaderInteraction.pageIndex(for: 0, pageCount: 0, canCommit: true))
        XCTAssertNil(MangaReaderInteraction.pageIndex(for: .nan, pageCount: 5, canCommit: true))
        XCTAssertNil(MangaReaderInteraction.pageIndex(for: .infinity, pageCount: 5, canCommit: true))
    }

    func testPageJumpRejectsLockedOrExpiredSessionBeforeProducingTarget() {
        XCTAssertNil(MangaReaderInteraction.pageIndex(for: 3, pageCount: 8, canCommit: false),
                     "A privacy lock, stale chapter epoch, or stale privacy generation must block seeking")
        XCTAssertEqual(MangaReaderInteraction.pageIndex(for: 3, pageCount: 8, canCommit: true), 3)
    }

    func testSpreadSelectionFindsLogicalPageInEitherReadingDirection() {
        XCTAssertEqual(MangaReaderInteraction.spreadAnchor(pageIndex: 3, doublePage: true), 2)
        XCTAssertEqual(MangaReaderInteraction.spreadAnchor(pageIndex: 4, doublePage: true), 4)
        XCTAssertEqual(MangaReaderInteraction.spreadAnchor(pageIndex: 3, doublePage: false), 3)
        // RTL's visual pair [3, 2] still selects logical spread 2.
        let rtl = MangaPageLayout.rows(pageCount: 5, doublePage: true, rightToLeft: true)
        XCTAssertEqual(rtl.first { $0.contains(3) }?.min(), 2)
    }

    func testZoomClampsAndOnlyCapturesPanBeyondNativePagingThreshold() {
        var zoom = MangaPageZoom()
        XCTAssertFalse(zoom.capturesPan)
        zoom.setScale(0.2)
        XCTAssertEqual(zoom.scale, 1)
        zoom.setScale(1.01)
        XCTAssertFalse(zoom.capturesPan, "Native left/right paging must remain available at the threshold")
        zoom.setScale(1.02)
        XCTAssertTrue(zoom.capturesPan)
        zoom.setScale(8)
        XCTAssertEqual(zoom.scale, 2.8)
        zoom.setScale(.nan)
        XCTAssertEqual(zoom.scale, 1)
    }

    func testDoubleTapAndPageResetClearPanAndRestoreNativePaging() {
        var zoom = MangaPageZoom()
        zoom.toggleDoubleTap()
        XCTAssertEqual(zoom.scale, 2)
        zoom.pan(to: CGSize(width: 900, height: -900), viewport: CGSize(width: 200, height: 400))
        XCTAssertEqual(zoom.offset, CGSize(width: 100, height: -200))
        zoom.toggleDoubleTap()
        XCTAssertEqual(zoom.scale, 1)
        XCTAssertEqual(zoom.offset, .zero)
        zoom.toggleDoubleTap()
        zoom.pan(to: CGSize(width: 40, height: 30), viewport: CGSize(width: 200, height: 400))
        zoom.reset()
        XCTAssertEqual(zoom.scale, 1)
        XCTAssertEqual(zoom.offset, .zero)
        XCTAssertFalse(zoom.capturesPan)
    }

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
