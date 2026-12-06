import SwiftData
import SwiftUI
import UIKit
import XCTest
@testable import NovelReader

/// Hosts the production bookshelf and real radar state transitions on the selected simulator.
@MainActor
final class BookshelfRadarRenderingTests: XCTestCase {
    func testBookshelfRadarRendersWarmLinenAndWalnutWithRealBatchResults() async throws {
        let suite = "radar.visual." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let manager = ThemeManager(defaults: defaults, storageDirectory: directory,
            assetStore: ThemeAssetStore(directoryURL: directory.appendingPathComponent("Assets")))
        let settings = ReaderSettingsStore(defaults: defaults)
        let api = CustomAPIConfigStore(defaults: defaults)
        api.isEnabled = false
        settings.shelfIsGrid = false
        settings.shelfSortOrder = .recentUpdate
        let tts = TTSPlayer()
        let schema = Schema([Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self, ReplaceRule.self, ReadingSession.self, LocalReaderNote.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        let books = [Book(title: "长安夜雨 · 灯下故人", author: "山河客", sourceType: .customAPI),
                     Book(title: "山河入梦", author: "纸上长安", sourceType: .customAPI),
                     Book(title: "无封面的本地藏书", sourceType: .localTXT, totalChapters: 12)]
        for book in books { container.mainContext.insert(book) }
        try container.mainContext.save()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first)
        for scheme in [ColorScheme.light, .dark] {
            let radar = BookshelfUpdateRadar()
            let root = BookshelfView(updateRadar: radar).environment(manager).environment(settings).environment(api)
                .environment(tts).modelContainer(container).environment(\.colorScheme, scheme)
            let host = UIHostingController(rootView: root)
            let window = UIWindow(windowScene: scene)
            window.frame = scene.coordinateSpace.bounds
            window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true; window.rootViewController = nil }
            try await capture(window, scheme: scheme, state: "idle")
            radar.start(jobs: [.init(book: books[0], provider: VisualProvider(fails: false)),
                               .init(book: books[1], provider: VisualProvider(fails: true))], context: container.mainContext)
            await radar.waitForCompletion()
            XCTAssertEqual(radar.entries[0].state, .success(scheme == .light ? 5 : 0))
            XCTAssertTrue(radar.summary.contains("成功 1 · 失败 1 · 取消 0"))
            try await capture(window, scheme: scheme, state: "results")
            settings.shelfIsGrid = true
            try await capture(window, scheme: scheme, state: "grid-results")
            settings.shelfIsGrid = false
            radar.start(jobs: [.init(book: books[0], provider: VisualProvider(fails: false))], context: container.mainContext)
            radar.cancel()
            XCTAssertEqual(radar.entries[0].state, .cancelled)
            try await capture(window, scheme: scheme, state: "cancelled")
        }
    }

    private func capture(_ window: UIWindow, scheme: ColorScheme, state: String) async throws {
        // Waiting for UIKit layout/animation is visual settling, not a timeout regression clock.
        try await Task.sleep(for: .milliseconds(500))
        window.layoutIfNeeded()
        XCTAssertGreaterThan(window.bounds.width, 300)
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        let name = "radar-\(device)-\(scheme)-\(state)"
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("BookshelfRadarEvidence", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try XCTUnwrap(image.pngData()).write(to: output.appendingPathComponent(name + ".png"))
        print("Radar visual evidence: \(output.path); device=\(UIDevice.current.model); OS=\(UIDevice.current.systemVersion); bounds=\(window.bounds)")
    }

    private struct VisualProvider: BookContentProvider {
        let fails: Bool
        func fetchChapters(for book: BookDescriptor) async throws -> [ChapterMeta] {
            if fails { throw BookProviderError.networkError("暂时离线，请稍后重试") }
            return (0..<5).map { ChapterMeta(index: $0, title: "第\($0 + 1)章 归舟") }
        }
        func fetchContent(for book: BookDescriptor, chapter: ChapterMeta) async throws -> String {
            XCTFail("目录检查不得下载正文")
            return ""
        }
    }
}
