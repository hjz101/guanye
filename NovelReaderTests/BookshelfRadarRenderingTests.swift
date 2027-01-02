import SwiftData
import SwiftUI
import UIKit
import XCTest
@testable import NovelReader

/// Hosts the production bookshelf and real radar state transitions on the selected simulator.
@MainActor
final class BookshelfRadarRenderingTests: XCTestCase {
    /// Retain in-memory SwiftData containers hosted by SwiftUI `@Query` views for the test
    /// process lifetime so iOS 26 `_SwiftData_SwiftUI` `NotificationCenter` observers tearing down
    /// asynchronously never dereference a deallocated container during a subsequent `context.save()`.
    private static var retainedContainers: [ModelContainer] = []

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
        Self.retainedContainers.append(container)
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
            window.frame = scene.effectiveGeometry.coordinateSpace.bounds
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

    func testProductionRefreshControlAndPrecacheToggleInBothSkins() async throws {
        XCTAssertTrue(URLProtocol.registerClass(RadarShelfProtocol.self))
        defer { URLProtocol.unregisterClass(RadarShelfProtocol.self) }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        for scheme in [ColorScheme.light, .dark] {
            RadarShelfProtocol.chapterCount = 1
            let suite = "radar.controls." + UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
            let tts = TTSPlayer()
            defer {
                tts.stop()
                defaults.removePersistentDomain(forName: suite)
                try? FileManager.default.removeItem(at: directory)
            }
            let settings = ReaderSettingsStore(defaults: defaults)
            settings.shelfIsGrid = false
            settings.shelfSortOrder = .recentUpdate
            let api = CustomAPIConfigStore(defaults: defaults)
            api.baseURL = "https://radar-ui.test"
            api.isEnabled = true
            let manager = ThemeManager(defaults: defaults, storageDirectory: directory,
                assetStore: ThemeAssetStore(directoryURL: directory.appendingPathComponent("Assets")))
            let schema = Schema([Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self, ReplaceRule.self, ReadingSession.self, LocalReaderNote.self])
            let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
            Self.retainedContainers.append(container)
            let online = Book(title: "长安夜雨", author: "山河客", sourceType: .customAPI, sourceIdentifier: "shelf")
            let local = Book(title: "本地精装藏书", sourceType: .localTXT)
            container.mainContext.insert(online)
            container.mainContext.insert(local)
            try container.mainContext.save()
            let radar = BookshelfUpdateCoordinator()
            let root = BookshelfView(updateRadar: radar).environment(manager).environment(settings).environment(api)
                .environment(tts).modelContainer(container).environment(\.colorScheme, scheme)
            let host = UIHostingController(rootView: root)
            let window = UIWindow(windowScene: scene)
            window.frame = scene.effectiveGeometry.coordinateSpace.bounds
            window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true; window.rootViewController = nil }
            try await capture(window, scheme: scheme, state: "production-idle")
            let scroll = try XCTUnwrap(descendants(host.view).compactMap { $0 as? UIScrollView }.first { $0.refreshControl != nil })
            let refresh = try XCTUnwrap(scroll.refreshControl, "使用生产 ScrollView 的 refreshable 控件")
            scroll.setContentOffset(CGPoint(x: 0, y: -scroll.adjustedContentInset.top - 150), animated: false)
            refresh.beginRefreshing()
            refresh.sendActions(for: .valueChanged)
            try await waitUntil { radar.isRunning }
            try await capture(window, scheme: scheme, state: "production-progress")
            await radar.waitForCompletion()
            XCTAssertEqual(radar.entries.count, 1, "本地书不参与")
            XCTAssertEqual(radar.entries.first?.state, .success(1))
            XCTAssertEqual(online.unreadNewChapterCount, 1)
            XCTAssertNil(online.chapters.first?.cachedContent, "开关默认关闭")
            try await capture(window, scheme: scheme, state: "production-refresh-default-off")
            let toggle = try XCTUnwrap(descendants(host.view).compactMap { $0 as? UISwitch }.first)
            toggle.setOn(true, animated: false)
            toggle.sendActions(for: .valueChanged)
            try await waitUntil { settings.shelfPrecacheLatestChapter }
            XCTAssertTrue(ReaderSettingsStore(defaults: defaults).shelfPrecacheLatestChapter)
            RadarShelfProtocol.chapterCount = 2
            refresh.beginRefreshing()
            refresh.sendActions(for: .valueChanged)
            try await waitUntil { radar.isRunning }
            await radar.waitForCompletion()
            XCTAssertEqual(radar.entries.first?.state, .success(1))
            XCTAssertEqual(online.sortedChapters.last?.cachedContent, "最新章正文")
            XCTAssertEqual(online.unreadNewChapterCount, 2)
            XCTAssertEqual(radar.entries.first?.cacheMessage, "最新章已缓存")
            try await capture(window, scheme: scheme, state: "production-refresh-cached")
            settings.shelfIsGrid = true
            try await capture(window, scheme: scheme, state: "production-cached-grid")
            window.isHidden = true
            window.rootViewController = nil
            try await Task.sleep(for: .milliseconds(50))
            print("Production shelf controls: refreshControl valueChanged and UISwitch valueChanged, opt-in persisted, latest body saved; no button tap or pull gesture synthesized; scheme=\(scheme)")
        }
    }

    private func waitUntil(_ predicate: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(5)
        while !predicate(), Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(predicate())
    }

    private func descendants(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(descendants) }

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
        // The PNG below is the durable evidence. Keeping the uncompressed bitmap as a
        // `.keepAlways` attachment too pinned ~14 MB per capture (440x956 @3x) for the whole
        // session and eventually got the test host SIGKILLed when the suites ran together.
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .deleteOnSuccess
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

private final class RadarShelfProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var count = 1
    static var chapterCount: Int {
        get { lock.withLock { count } }
        set { lock.withLock { count = newValue } }
    }
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "radar-ui.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let chapters = Self.chapterCount
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.2) { [self] in
            let body: Data
            if request.url!.path.hasSuffix("/chapters") {
                body = try! JSONSerialization.data(withJSONObject: (0..<chapters).map {
                    ["id": String($0), "index": $0, "title": "第\($0 + 1)章 归舟"] as [String: Any]
                })
            } else {
                body = Data(#"{"content":"最新章正文"}"#.utf8)
            }
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        }
    }
    override func stopLoading() {}
}
