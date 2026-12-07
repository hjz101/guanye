import SwiftData
import SwiftUI
import UIKit
import XCTest
@testable import NovelReader

/// Real provider/URLSession and production ReaderView regressions, not provider gates.
@MainActor
final class BookshelfRadarRealPathTests: XCTestCase {
    func testLegadoPhysicalBudgetAcrossTimeoutCancelPrivacyAndImmediateRestart() async throws {
        for mode in ["timeout", "cancel", "privacy", "executorDeadline"] {
            RadarLifecycleProtocol.reset()
            let container = try makeContainer()
            var sessions: [URLSession] = []
            defer { sessions.forEach { $0.invalidateAndCancel() } }
            func job(_ number: Int, old: Bool) -> BookshelfUpdateRadar.Job {
                let configuration = URLSessionConfiguration.ephemeral
                configuration.protocolClasses = [RadarLifecycleProtocol.self]
                let session = URLSession(configuration: configuration)
                sessions.append(session)
                let url = "https://radar-lifecycle.test/\(old ? "old" : "new")/\(number)"
                let book = Book(title: "\(mode)-\(number)", sourceType: .legadoSource,
                                sourceIdentifier: url, bookURL: url, tocURL: url)
                container.mainContext.insert(book)
                // Two genuine JS native ajax waiters plus one direct asynchronous HTTP request.
                let header = old && number < 2 ? "<js>java.ajax('\(url)/ajax'); '{}';</js>" : nil
                if old && number < 2 && mode == "executorDeadline" {
                    return .init(book: book, provider: NativeDeadlineProvider(url: url, session: session))
                }
                let source = LegadoBookSource(bookSourceUrl: url, bookSourceName: "受控真实源", header: header,
                    ruleToc: LegadoRuleToc(chapterList: "a", chapterName: "text", chapterUrl: "href"))
                return .init(book: book, provider: LegadoProvider(source: source, session: session))
            }
            var deadlines: [@MainActor () -> Void] = []
            let radar = BookshelfUpdateRadar(scheduleTimeout: { action in
                deadlines.append(action)
                return Task {}
            })
            // Executor deadlines naturally free work before an explicit batch cancellation;
            // use exactly three there, so no unrelated queued job can legitimately start.
            let old = (0..<(mode == "executorDeadline" ? 3 : 7)).map { job($0, old: true) }
            radar.start(jobs: old, context: container.mainContext)
            await waitUntil { RadarLifecycleProtocol.started >= 3 }
            XCTAssertEqual(RadarLifecycleProtocol.active, 3)
            if mode == "executorDeadline" {
                await waitUntil { radar.entries.prefix(2).allSatisfy { $0.state != .checking } }
            }
            let began = Date()
            if mode == "timeout" { deadlines.forEach { $0() } }
            else if mode == "privacy" { radar.setPrivacyLocked(true) }
            else { radar.cancel() }
            XCTAssertFalse(radar.isRunning)
            XCTAssertLessThan(Date().timeIntervalSince(began), 0.1, "逻辑完成不等底层 teardown")
            XCTAssertTrue(old.allSatisfy { $0.book.chapters.isEmpty && $0.book.lastUpdateCheckAt == nil })
            if mode == "privacy" {
                radar.start(jobs: old, context: container.mainContext)
                XCTAssertFalse(radar.isRunning)
                radar.setPrivacyLocked(false)
            }
            let new = (0..<7).map { job($0, old: false) }
            radar.start(jobs: new, context: container.mainContext)
            await waitUntil { !radar.isRunning && RadarLifecycleProtocol.active == 0 }
            XCTAssertLessThanOrEqual(RadarLifecycleProtocol.peak, BookshelfUpdateRadar.concurrencyLimit,
                                     "\(mode): \(RadarLifecycleProtocol.trace)")
            XCTAssertEqual(RadarLifecycleProtocol.oldStarted, 3, "取消后不能启动旧排队书")
            XCTAssertEqual(RadarLifecycleProtocol.oldStopped, 3)
            XCTAssertTrue(old.allSatisfy { $0.book.chapters.isEmpty && $0.book.lastChapterDiscoveredAt == nil && $0.book.lastUpdateCheckAt == nil }, "迟到不得写回")
            XCTAssertTrue(new.allSatisfy { $0.book.chapters.count == 1 })
            print("R1 \(mode) physical timeline: \(RadarLifecycleProtocol.trace)")
        }
    }

    func testCustomAPIExplicitIndicesThroughRealDirectoryReaderAndReload() async throws {
        for indices in [[1], [10, 11, 12], [1, 10, 90]] {
            let container = try makeContainer()
            let book = Book(title: "显式目录", sourceType: .customAPI, sourceIdentifier: indices.map(String.init).joined(separator: ","))
            container.mainContext.insert(book)
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [RadarDirectoryProtocol.self]
            let session = URLSession(configuration: configuration)
            defer { session.invalidateAndCancel() }
            let provider = CustomAPIProvider(config: .init(baseURL: "https://directory.test", bearerToken: "", useMockMode: false, isEnabled: true), session: session)
            let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
            let settings = ReaderSettingsStore(defaults: defaults)
            let descriptor = BookDescriptor(book: book)
            let vm = ReaderViewModel(book: book, modelContext: container.mainContext, settings: settings,
                                     chapterListResolver: { try await provider.fetchChapters(for: descriptor) })
            await vm.refreshTOC()
            XCTAssertEqual(vm.chapters.map(\.index), indices, "不改写合法显式序号")
            for chapter in book.chapters { chapter.cachedContent = Self.body }
            await vm.loadChapter(at: 0)
            XCTAssertGreaterThan(vm.pageSlices.count, 1)
            XCTAssertEqual(book.unreadUpdateCount, indices.count)
            vm.handlePageChanged(to: vm.pageSlices.count - 1)
            XCTAssertEqual(book.unreadUpdateCount, indices.count - 1)
            await vm.loadChapter(at: indices.count - 1)
            if indices.count > 1 { XCTAssertEqual(book.unreadUpdateCount, 1, "跳读最新章未读完仍未读") }
            vm.handlePageChanged(to: vm.pageSlices.count - 1)
            XCTAssertEqual(book.unreadUpdateCount, 0, "\(indices) 最新章完章清零")
            let reloaded = try XCTUnwrap(ModelContext(container).fetch(FetchDescriptor<Book>()).first)
            XCTAssertEqual(reloaded.unreadUpdateCount, 0)
            reloaded.recalculateUnreadChapters()
            XCTAssertEqual(reloaded.unreadUpdateCount, 0, "持久化水位与目录坐标一致")
        }
    }

    func testProductionVerticalScrollEndVisibilityClearsLatestAndJumpReadInBothSkins() async throws {
        for scheme in [ColorScheme.light, .dark] {
            let container = try makeContainer()
            let book = Book(title: "长安夜雨", sourceType: .customAPI, totalChapters: 3)
            container.mainContext.insert(book)
            for index in [1, 10, 90] {
                let chapter = Chapter(index: index, title: "第\(index)章 灯下故人", book: book)
                chapter.cachedContent = Self.body
                container.mainContext.insert(chapter)
            }
            let suite = "radar.vertical." + UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let settings = ReaderSettingsStore(defaults: defaults)
            settings.pageTurnMode = .vertical
            settings.theme = scheme == .dark ? .dark : .paper
            let manager = ThemeManager(defaults: defaults)
            let api = CustomAPIConfigStore(defaults: defaults)
            let vm = ReaderViewModel(book: book, modelContext: container.mainContext, settings: settings)
            let root = ReaderView(book: book, viewModel: vm).environment(settings).environment(manager)
                .environment(api).environment(TTSPlayer()).modelContainer(container).environment(\.colorScheme, scheme)
            let host = UIHostingController(rootView: root)
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            window.frame = scene.coordinateSpace.bounds
            window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true; window.rootViewController = nil }
            await waitUntil { !vm.currentChapterText.isEmpty }
            await settle()
            XCTAssertGreaterThan(vm.pageSlices.count, 1)
            XCTAssertEqual(book.unreadUpdateCount, 3, "加载/首段可见不能完章")
            let scroll = try XCTUnwrap(descendants(host.view).compactMap { $0 as? UIScrollView }.max { $0.contentSize.height < $1.contentSize.height })
            scroll.setContentOffset(CGPoint(x: 0, y: scroll.contentSize.height / 3), animated: false)
            await settle()
            XCTAssertEqual(book.unreadUpdateCount, 3, "未到章末不推进")
            try capture(window, name: "vertical-\(scheme)-middle")
            scroll.setContentOffset(CGPoint(x: 0, y: scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom), animated: false)
            await settle()
            XCTAssertEqual(book.unreadUpdateCount, 2, "实际滚至章末推进")
            try capture(window, name: "vertical-\(scheme)-end")
            await vm.loadChapter(at: 2)
            await settle()
            XCTAssertEqual(book.unreadUpdateCount, 1, "跳到最新章尚未读完")
            let latestScroll = try XCTUnwrap(descendants(host.view).compactMap { $0 as? UIScrollView }.max { $0.contentSize.height < $1.contentSize.height })
            latestScroll.setContentOffset(CGPoint(x: 0, y: latestScroll.contentSize.height - latestScroll.bounds.height + latestScroll.adjustedContentInset.bottom), animated: false)
            await settle()
            XCTAssertEqual(book.unreadUpdateCount, 0, "跳读最新章实际纵向读完清零")
            try capture(window, name: "vertical-\(scheme)-latest-end")
            let reloaded = try XCTUnwrap(ModelContext(container).fetch(FetchDescriptor<Book>()).first)
            XCTAssertEqual(reloaded.unreadUpdateCount, 0)
        }
    }

    private struct NativeDeadlineProvider: BookContentProvider {
        let url: String
        let session: URLSession
        func fetchChapters(for book: BookDescriptor) async throws -> [ChapterMeta] {
            _ = try await LegadoJSSandbox.evaluateAsync(script: "java.ajax('\(url)/ajax');", result: "",
                config: LegadoJSContextConfig(baseUrl: url, session: session, executionTimeout: 1))
            return [ChapterMeta(index: 0, title: "不应成功")]
        }
        func fetchContent(for book: BookDescriptor, chapter: ChapterMeta) async throws -> String {
            XCTFail("目录雷达不得取正文")
            return ""
        }
    }

    private static let body = (0..<100).map { "第\($0)段 长安夜雨，灯下读书，故人踏雪而来。" }.joined(separator: "\n")
    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([Book.self, Chapter.self, Bookmark.self, ReplaceRule.self, LocalReaderNote.self, ReadingSession.self, BookSourceRecord.self])
        return try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
    }
    private func waitUntil(_ predicate: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(5)
        while !predicate(), Date() < deadline { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(predicate(), file: file, line: line)
    }
    private func settle() async { try? await Task.sleep(for: .milliseconds(400)) }
    private func descendants(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(descendants) }
    private func capture(_ window: UIWindow, name: String) throws {
        window.layoutIfNeeded()
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        let attachment = XCTAttachment(image: image)
        attachment.name = "\(device)-\(name)"
        // Durable evidence is the PNG written below; pinning the bitmap would retain ~14 MB per
        // capture for the whole session and can get the test host killed.
        attachment.lifetime = .deleteOnSuccess
        add(attachment)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("RadarRevisionEvidence", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try XCTUnwrap(image.pngData()).write(to: directory.appendingPathComponent("\(device)-\(name).png"))
        print("R2 visible path evidence: \(directory.path)/\(device)-\(name).png; bounds=\(window.bounds)")
    }
}

private final class RadarDirectoryProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let indices = request.url!.pathComponents[4].split(separator: ",").compactMap { Int($0) }
        let body = indices.map { ["id": String($0), "index": $0, "title": "第\($0)章"] as [String: Any] }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: body))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private final class RadarLifecycleProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var count = 0
    nonisolated(unsafe) private static var maximum = 0
    nonisolated(unsafe) private static var starts = 0
    nonisolated(unsafe) private static var oldStarts = 0
    nonisolated(unsafe) private static var oldStops = 0
    nonisolated(unsafe) private static var events: [String] = []
    private var ended = false
    static var active: Int { lock.withLock { count } }
    static var peak: Int { lock.withLock { maximum } }
    static var started: Int { lock.withLock { starts } }
    static var oldStarted: Int { lock.withLock { oldStarts } }
    static var oldStopped: Int { lock.withLock { oldStops } }
    static var trace: String { lock.withLock { events.joined(separator: " | ") } }
    static func reset() { lock.withLock { count = 0; maximum = 0; starts = 0; oldStarts = 0; oldStops = 0; events = [] } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lock.withLock {
            Self.count += 1; Self.starts += 1; Self.maximum = max(Self.maximum, Self.count)
            if request.url!.path.hasPrefix("/old") { Self.oldStarts += 1 }
            Self.events.append("\(ProcessInfo.processInfo.systemUptime) start \(request.url!.path) active=\(Self.count)")
        }
        if request.url!.path.hasPrefix("/new") {
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.8) { [self] in
                client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Data("<a href='/chapter'>第1章</a>".utf8))
                finish()
                client?.urlProtocolDidFinishLoading(self)
            }
        }
    }
    override func stopLoading() {
        guard Self.lock.withLock({ !ended }) else { return }
        // Hold the physical transport through actual teardown, not merely cancel() issuance.
        Thread.sleep(forTimeInterval: 0.15)
        finish()
    }
    private func finish() {
        Self.lock.withLock {
            guard !ended else { return }
            ended = true; Self.count -= 1
            if request.url!.path.hasPrefix("/old") { Self.oldStops += 1 }
            Self.events.append("\(ProcessInfo.processInfo.systemUptime) stop \(request.url!.path) active=\(Self.count)")
        }
    }
}
