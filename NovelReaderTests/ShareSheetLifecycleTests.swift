import SwiftUI
import SwiftData
import UIKit
import Vision
import XCTest
@testable import NovelReader

@MainActor
final class ShareSheetLifecycleTests: XCTestCase {
    func testActivityCompletionAndRepeatedTeardownAreIdempotent() throws {
        let file = try BookExportService.exportTXT(title: "完成分享", author: "", chapters: [.init(index: 0, title: "一", content: "正文")])
        defer { BookExportService.cleanupExportedFile(at: file) }
        var completed = 0
        let coordinator = BookExportShareSheet(url: file) { completed += 1 }.makeCoordinator()
        coordinator.finish(updatePresentation: true)
        coordinator.finish(updatePresentation: true)
        let controller = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        BookExportShareSheet.dismantleUIViewController(controller, coordinator: coordinator)
        XCTAssertEqual(completed, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testDismantlingBookShareRemovesOnlyThatSessionsFileWithoutChangingPresentationState() throws {
        let chapters = [BookExportService.ExportChapter(index: 0, title: "一", content: "正文")]
        let first = try BookExportService.exportTXT(title: "同名书", author: "", chapters: chapters)
        let second = try BookExportService.exportTXT(title: "同名书", author: "", chapters: chapters)
        defer {
            BookExportService.cleanupExportedFile(at: first)
            BookExportService.cleanupExportedFile(at: second)
        }
        var completed = 0
        let sheet = BookExportShareSheet(url: first) { completed += 1 }
        let controller = UIActivityViewController(activityItems: [first], applicationActivities: nil)
        let coordinator = sheet.makeCoordinator()
        BookExportShareSheet.dismantleUIViewController(controller, coordinator: coordinator)
        BookExportShareSheet.dismantleUIViewController(controller, coordinator: coordinator)
        coordinator.finish(updatePresentation: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
        XCTAssertEqual(completed, 0, "Native teardown must not mutate SwiftUI presentation state")
    }

    func testDismantlingThemeShareRemovesOnlyThatSessionsArchive() throws {
        let pack = ThemePack(name: "同名主题")
        let first = try ThemeArchiveService.exportArchive(pack: pack)
        let second = try ThemeArchiveService.exportArchive(pack: pack)
        defer {
            ThemeArchiveService.cleanupExportedArchive(at: first)
            ThemeArchiveService.cleanupExportedArchive(at: second)
        }
        var completed = 0
        let sheet = ShareActivitySheet(activityItems: [first]) { completed += 1 }
        let controller = UIActivityViewController(activityItems: [first], applicationActivities: nil)
        let coordinator = sheet.makeCoordinator()
        ShareActivitySheet.dismantleUIViewController(controller, coordinator: coordinator)
        ShareActivitySheet.dismantleUIViewController(controller, coordinator: coordinator)
        coordinator.finish(updatePresentation: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
        XCTAssertEqual(completed, 0)
    }

    func testRealThemeStudioDismissalCleansItsArchive() async throws {
        let url = try ThemeArchiveService.exportArchive(pack: ThemePack(name: "系统分享验收"))
        defer { ThemeArchiveService.cleanupExportedArchive(at: url) }
        try await verifyRealParentDismissal(NavigationStack { ThemeStudioView(initialExportURL: url) }, url: url)
    }

    func testRealBookshelfDismissalCleansItsExport() async throws {
        let url = try BookExportService.exportTXT(title: "系统分享验收", author: "", chapters: [.init(index: 0, title: "一", content: "正文")])
        defer { BookExportService.cleanupExportedFile(at: url) }
        try await verifyRealParentDismissal(BookshelfView(initialExportURL: url), url: url)
    }

    private func verifyRealParentDismissal<V: View>(_ content: V, url: URL) async throws {
        let suite = "test.share.lifecycle." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let manager = ThemeManager(defaults: defaults, storageDirectory: directory,
            assetStore: ThemeAssetStore(directoryURL: directory.appendingPathComponent("Assets")))
        let settings = ReaderSettingsStore(defaults: defaults)
        let api = CustomAPIConfigStore(defaults: defaults)
        let tts = TTSPlayer()
        let schema = Schema([Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self, ReplaceRule.self, ReadingSession.self, LocalReaderNote.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.effectiveGeometry.coordinateSpace.bounds
        let root = content.environment(manager).environment(settings).environment(api).environment(tts).modelContainer(container)
        let host = UIHostingController(rootView: root)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        try await waitUntil {
            guard let presented = host.presentedViewController else { return false }
            return self.containsActivity(presented) && !presented.isBeingPresented && presented.transitionCoordinator == nil
        }
        let presented = try XCTUnwrap(host.presentedViewController, "Use the production parent's real SwiftUI sheet")
        XCTAssertTrue(containsActivity(presented))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "Keep the file while sharing")
        // The outer SwiftUI transition can finish before the system sharing service renders.
        // Keep a screenshot only once its actual exported-file title is visible.
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        var picture = UIImage()
        var visibleText = ""
        repeat {
            picture = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["zh-Hans", "en-US"]
            try VNImageRequestHandler(cgImage: XCTUnwrap(picture.cgImage)).perform([request])
            visibleText = request.results?.compactMap { $0.topCandidates(1).first?.string }
                .joined().replacingOccurrences(of: " ", with: "") ?? ""
            if visibleText.contains("系统分享验收") { break }
            try await Task.sleep(for: .milliseconds(100))
        } while ContinuousClock.now < deadline
        let attachment = XCTAttachment(image: picture)
        attachment.name = "actual-system-share-" + url.pathExtension
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertTrue(visibleText.contains("系统分享验收"), "The system share panel must visibly show its exported file: \(visibleText)")
        // Deliver the native interactive-dismissal event to SwiftUI's presentation coordinator.
        // UIKit programmatic dismiss alone does not update a SwiftUI item binding.
        let presentation = try XCTUnwrap(presented.presentationController)
        let delegate = try XCTUnwrap(presentation.delegate)
        delegate.presentationControllerDidDismiss?(presentation)
        await withCheckedContinuation { continuation in
            presented.dismiss(animated: false) { continuation.resume() }
        }
        try await waitUntil { host.presentedViewController == nil && !FileManager.default.fileExists(atPath: url.path) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        print("Actual share presentation idiom: \(scene.traitCollection.userInterfaceIdiom.rawValue)")
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<100 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTFail("The real SwiftUI presentation did not reach its expected lifecycle state")
    }

    private func containsActivity(_ controller: UIViewController) -> Bool {
        if controller is UIActivityViewController { return true }
        return controller.children.contains(where: containsActivity)
            || controller.presentedViewController.map(containsActivity) == true
    }
}
