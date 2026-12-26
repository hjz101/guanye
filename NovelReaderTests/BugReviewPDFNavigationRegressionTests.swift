import Foundation
import Observation
import PDFKit
import SwiftData
import SwiftUI
import UIKit
import XCTest
@testable import NovelReader

@MainActor
final class BugReviewPDFNavigationRegressionTests: XCTestCase {
    func testPDFReaderPersistsTheCurrentPageAfterActualPDFViewNavigation() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let book = Book(title: "three-page PDF", sourceType: .localPDF, currentChapterIndex: 0, totalChapters: 1, lastReadAt: Date(timeIntervalSince1970: 0))
        fixture.context.insert(book)
        try fixture.context.save()
        _ = try LocalFileStorage.bookDirectory(for: book.id)
        defer { LocalFileStorage.deleteBookFiles(for: book.id) }
        let pdfData = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 400)).pdfData { context in
            for page in 1...3 {
                context.beginPage()
                NSString(string: "Page \(page)").draw(at: CGPoint(x: 30, y: 30), withAttributes: [.font: UIFont.systemFont(ofSize: 30)])
            }
        }
        try pdfData.write(to: LocalFileStorage.pdfCopyURL(for: book.id))
        let presentation = Presentation()
        let root = PDFProbeRoot(book: book, presentation: presentation).environment(fixture.manager).environment(fixture.settings).environment(fixture.player).modelContainer(fixture.container)
        let controller = UIHostingController(rootView: root)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.effectiveGeometry.coordinateSpace.bounds
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        await wait { self.descendants(of: controller.view).contains { $0 is PDFView } }
        let pdfView = try XCTUnwrap(descendants(of: controller.view).compactMap { $0 as? PDFView }.first)
        let document = try XCTUnwrap(pdfView.document)
        XCTAssertEqual(document.pageCount, 3)
        pdfView.go(to: try XCTUnwrap(document.page(at: 2)))
        await settle()
        XCTAssertEqual(document.index(for: try XCTUnwrap(pdfView.currentPage)), 2, "PDFKit really moved to page 3")
        presentation.showing = false
        await settle()
        XCTAssertGreaterThan(book.lastReadAt.timeIntervalSince1970, 1, "Production onDisappear must have persisted progress")
        XCTAssertEqual(book.currentChapterIndex, 2, "PDFReaderView must persist the page shown by PDFKit after navigation")
    }

    private func descendants(of view: UIView) -> [UIView] { view.subviews.flatMap { [$0] + descendants(of: $0) } }
    private func settle() async { try? await Task.sleep(nanoseconds: 600_000_000) }
    private func wait(_ predicate: () -> Bool) async {
        for _ in 0..<200 { if predicate() { return }; try? await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(predicate(), "Production view did not reach expected state")
    }
    @Observable @MainActor final class Presentation { var showing = true }
    private struct PDFProbeRoot: View {
        let book: Book
        let presentation: Presentation
        var body: some View { if presentation.showing { PDFReaderView(book: book) } else { Text("closed") } }
    }
    @MainActor private final class Fixture {
        let root: URL
        let suite: String
        let manager: ThemeManager
        let settings: ReaderSettingsStore
        let player: TTSPlayer
        let container: ModelContainer
        let context: ModelContext
        init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("nr-review2-fixture-" + UUID().uuidString)
            suite = "nr.review2.fixture." + UUID().uuidString
            let defaults = UserDefaults(suiteName: suite)!
            manager = ThemeManager(defaults: defaults, storageDirectory: root, assetStore: ThemeAssetStore(directoryURL: root.appendingPathComponent("Assets")))
            settings = ReaderSettingsStore(defaults: defaults)
            player = TTSPlayer()
            let schema = Schema([Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self, ReplaceRule.self, ReadingSession.self, LocalReaderNote.self])
            container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
            context = ModelContext(container)
        }
        func cleanup() {
            player.stop()
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
    }
}
