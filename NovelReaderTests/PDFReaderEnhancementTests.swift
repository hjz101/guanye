import PDFKit
import SwiftData
import SwiftUI
import UIKit
import XCTest
@testable import NovelReader

@MainActor
final class PDFReaderEnhancementTests: XCTestCase {
    func testBookmarkTogglePersistsPDFPageAndRemovesItOnSecondTap() throws {
        let schema = Schema([Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self, ReplaceRule.self, ReadingSession.self, LocalReaderNote.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let context = ModelContext(container)
        let book = Book(title: "PDF", sourceType: .localPDF)
        context.insert(book)
        try context.save()

        try PDFPageBookmarks.toggle(book: book, pageIndex: 2, pageCount: 3, excerpt: "page three", context: context)
        let saved = try XCTUnwrap(context.fetch(FetchDescriptor<Bookmark>()).first)
        XCTAssertEqual(saved.chapterIndex, 2)
        XCTAssertEqual(saved.chapterTitle, "第 3 页")
        XCTAssertEqual(saved.charOffset, 0)
        XCTAssertEqual(saved.positionKind, .textUTF16)
        XCTAssertEqual(saved.book?.id, book.id)
        XCTAssertTrue(PDFPageBookmarks.contains(book: book, pageIndex: 2))
        try PDFPageBookmarks.toggle(book: book, pageIndex: 2, pageCount: 3, excerpt: "page three", context: context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Bookmark>()), 0)
        XCTAssertFalse(PDFPageBookmarks.contains(book: book, pageIndex: 2))
        try PDFPageBookmarks.toggle(book: book, pageIndex: 3, pageCount: 3, excerpt: "invalid page", context: context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Bookmark>()), 0)
    }

    func testSearchDeduplicatesPagesCapsResultsAndRetainsSelection() async throws {
        let document = try makeDocument(["Needle needle on first page", "Second needle excerpt", "Third needle"])
        let search = PDFSearchController(document: document, resultLimit: 2)
        search.search("needle")
        try await waitForSearch(search)
        XCTAssertEqual(search.results.map(\.pageIndex), [0, 1])
        XCTAssertTrue(search.reachedLimit)
        XCTAssertTrue(search.results.allSatisfy { !$0.excerpt.isEmpty })
        let result = try XCTUnwrap(search.results.first)
        XCTAssertEqual(result.selection.pages.first.map { document.index(for: $0) }, 0)
        XCTAssertEqual(result.selection.string?.lowercased(), "needle")
    }

    func testSearchReplacementAndCancellationDiscardStaleMatches() async throws {
        let document = try makeDocument(["alpha", "beta"])
        let search = PDFSearchController(document: document)
        search.search("alpha")
        search.search("beta")
        try await waitForSearch(search)
        XCTAssertEqual(search.results.map(\.pageIndex), [1])
        search.search("alpha")
        search.cancel()
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertTrue(search.results.isEmpty)
        XCTAssertFalse(search.isSearching)
        XCTAssertFalse(document.isFinding)
        search.search("   ")
        XCTAssertTrue(search.results.isEmpty)
        XCTAssertFalse(search.isSearching)
    }

    func testSearchWithNoMatchesFinishesWithoutInventingResults() async throws {
        let search = PDFSearchController(document: try makeDocument(["plain text"]))
        search.search("missing")
        try await waitForSearch(search)
        XCTAssertTrue(search.results.isEmpty)
        XCTAssertFalse(search.reachedLimit)
    }

    func testModeChangesPreserveTheDisplayedPageInBothDirections() throws {
        let document = try makeDocument(["one", "two", "three"])
        let view = PDFView(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        view.document = document
        view.go(to: try XCTUnwrap(document.page(at: 2)))
        PDFReadingMode.horizontalSinglePage.apply(to: view, pageIndex: 2)
        XCTAssertEqual(view.displayMode, .singlePage)
        XCTAssertEqual(view.displayDirection, .horizontal)
        XCTAssertEqual(view.currentPage.map { document.index(for: $0) }, 2)
        PDFReadingMode.verticalContinuous.apply(to: view, pageIndex: 2)
        XCTAssertEqual(view.displayMode, .singlePageContinuous)
        XCTAssertEqual(view.displayDirection, .vertical)
        XCTAssertEqual(view.currentPage.map { document.index(for: $0) }, 2)
    }

    func testNightAppearanceInvertsAndReducesContentContrast() throws {
        let palette = AppSkinPalette.palette(colorScheme: .light)
        let paper = try renderedLuminance(.plain, color: palette.cardSurface, palette: palette)
        let nightPaper = try renderedLuminance(.night, color: palette.cardSurface, palette: palette)
        let ink = try renderedLuminance(.plain, color: palette.inkPrimary, palette: palette)
        let nightInk = try renderedLuminance(.night, color: palette.inkPrimary, palette: palette)
        XCTAssertLessThan(nightPaper, 0.3, "White PDF paper must actually become dark")
        XCTAssertGreaterThan(nightInk, 0.6, "Dark PDF text must become light")
        XCTAssertLessThan(nightInk - nightPaper, paper - ink, "Night mode must reduce contrast")
    }

    private func makeDocument(_ pages: [String]) throws -> PDFDocument {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 400)).pdfData { renderer in
            for text in pages {
                renderer.beginPage()
                (text as NSString).draw(at: CGPoint(x: 20, y: 40), withAttributes: [.font: UIFont.systemFont(ofSize: 14)])
            }
        }
        return try XCTUnwrap(PDFDocument(data: data))
    }

    private func waitForSearch(_ search: PDFSearchController) async throws {
        for _ in 0..<200 {
            if !search.isSearching { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("PDF search did not finish")
    }

    private func renderedLuminance(_ appearance: PDFContentAppearance, color: Color, palette: AppSkinPalette) throws -> Double {
        let renderer = ImageRenderer(content: color.frame(width: 4, height: 4).modifier(PDFContentStyle(appearance: appearance, palette: palette)))
        let image = try XCTUnwrap(renderer.uiImage?.cgImage)
        var pixel = [UInt8](repeating: 0, count: 4)
        try pixel.withUnsafeMutableBytes { bytes in
            let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return Double(Int(pixel[0]) + Int(pixel[1]) + Int(pixel[2])) / (3 * 255)
    }
}
