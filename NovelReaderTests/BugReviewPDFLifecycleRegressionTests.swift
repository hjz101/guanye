import Foundation
import Observation
import PDFKit
import SwiftData
import SwiftUI
import UIKit
import XCTest
@testable import NovelReader

@MainActor final class BugReviewPDFLifecycleRegressionTests: XCTestCase {
    func testClosingPDFReaderRestoresIdleTimer() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let oldIdle = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = false
        defer { UIApplication.shared.isIdleTimerDisabled = oldIdle }
        fixture.settings.keepScreenAwake = true
        let book = Book(title: "PDF lifecycle", sourceType: .localPDF)
        fixture.context.insert(book)
        try fixture.context.save()
        _ = try LocalFileStorage.bookDirectory(for: book.id)
        defer { LocalFileStorage.deleteBookFiles(for: book.id) }
        let bytes = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 400)).pdfData { context in context.beginPage() }
        try bytes.write(to: LocalFileStorage.pdfCopyURL(for: book.id))
        let presentation = Presentation()
        let root = PDFProbeRoot(book: book, presentation: presentation)
            .environment(fixture.manager).environment(fixture.settings).environment(fixture.player).environment(fixture.api)
            .environment(\.scenePhase, .active).modelContainer(fixture.container)
        let controller = UIHostingController(rootView: root)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.effectiveGeometry.coordinateSpace.bounds
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        await wait { self.descendants(of: controller.view).contains { $0 is PDFView } && UIApplication.shared.isIdleTimerDisabled }
        try await Task.sleep(nanoseconds: 6_000_000_000)
        presentation.showing = false
        await settle()
        XCTAssertFalse(descendants(of: controller.view).contains { $0 is PDFView }, "Control: PDF reader has actually been removed")
        XCTAssertEqual(try fixture.context.fetchCount(FetchDescriptor<ReadingSession>()), 1, "Closing after six foreground seconds must persist a reading interval")
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled, "Closing localPDF must execute the reader's global idle-timer cleanup")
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
        var body: some View { if presentation.showing { ReaderView(book: book) } else { Text("closed") } }
    }
    @MainActor private final class Fixture {
        let api: CustomAPIConfigStore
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
            api = CustomAPIConfigStore(defaults: defaults)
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
