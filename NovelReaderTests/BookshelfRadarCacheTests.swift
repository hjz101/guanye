import SwiftData
import XCTest
@testable import NovelReader

@MainActor
final class BookshelfRadarCacheTests: XCTestCase {
    func testCoordinatorDefaultsAndPersistentPrecacheOptIn() throws {
        XCTAssertEqual(BookshelfUpdateCoordinator().maxConcurrent, 3)
        XCTAssertEqual(BookshelfUpdateCoordinator(maxConcurrent: 99).maxConcurrent, 4)
        XCTAssertEqual(BookshelfUpdateCoordinator(maxConcurrent: 0).maxConcurrent, 1)
        let suite = "radar.cache." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertFalse(ReaderSettingsStore(defaults: defaults).shelfPrecacheLatestChapter)
        ReaderSettingsStore(defaults: defaults).shelfPrecacheLatestChapter = true
        XCTAssertTrue(ReaderSettingsStore(defaults: defaults).shelfPrecacheLatestChapter)
    }

    func testRealAPILatestChapterCacheOptInAndDiskReload() async throws {
        for enabled in [false, true] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let configuration = ModelConfiguration(url: directory.appendingPathComponent("books.store"))
            let schema = Schema([Book.self, Chapter.self, Bookmark.self])
            var container: ModelContainer? = try ModelContainer(for: schema, configurations: configuration)
            let sessionConfiguration = URLSessionConfiguration.ephemeral
            sessionConfiguration.protocolClasses = [RadarCacheProtocol.self]
            let session = URLSession(configuration: sessionConfiguration)
            defer { session.invalidateAndCancel() }
            let id = try await populate(container: XCTUnwrap(container), session: session, enabled: enabled)
            container = nil
            let reopened = try ModelContainer(for: schema, configurations: configuration)
            let book = try XCTUnwrap(reopened.mainContext.fetch(FetchDescriptor<Book>()).first { $0.id == id })
            XCTAssertEqual(book.unreadNewChapterCount, 3)
            XCTAssertNotNil(book.lastUpdateCheckAt)
            XCTAssertNotNil(book.lastChapterDiscoveredAt)
            XCTAssertEqual(book.sortedChapters.last?.cachedContent, enabled ? "最新章真实 API 正文" : nil)
            XCTAssertTrue(book.sortedChapters.dropLast().allSatisfy { $0.cachedContent == nil })
            XCTAssertEqual(RadarCacheProtocol.bodyRequests, enabled ? 1 : 0)
        }
    }

    private func populate(container: ModelContainer, session: URLSession, enabled: Bool) async throws -> UUID {
        RadarCacheProtocol.reset()
        let book = Book(title: "最新章预缓存", sourceType: .customAPI, sourceIdentifier: "cache")
        container.mainContext.insert(book)
        let provider = CustomAPIProvider(config: .init(baseURL: "https://cache.test", bearerToken: "", isEnabled: true), session: session)
        let coordinator = BookshelfUpdateCoordinator()
        let jobs = [BookshelfUpdateCoordinator.Job(book: book, provider: provider)]
        coordinator.start(jobs: jobs, context: container.mainContext, precacheLatestChapter: enabled)
        await coordinator.waitForCompletion()
        XCTAssertEqual(coordinator.entries.first?.state, .success(3))
        XCTAssertEqual(coordinator.entries.first?.cacheMessage, enabled ? "最新章已缓存" : nil)
        coordinator.start(jobs: jobs, context: container.mainContext, precacheLatestChapter: enabled)
        await coordinator.waitForCompletion()
        XCTAssertEqual(coordinator.entries.first?.state, .success(0), "无新增不抓取正文")
        if enabled {
            container.mainContext.delete(try XCTUnwrap(book.chapters.first { $0.index == 10 }))
            try container.mainContext.save()
            coordinator.start(jobs: jobs, context: container.mainContext, precacheLatestChapter: true)
            await coordinator.waitForCompletion()
            XCTAssertEqual(coordinator.entries.first?.state, .success(1))
            XCTAssertNil(coordinator.entries.first?.cacheMessage, "最新章已有缓存时不因补齐旧章而重抓")
        }
        return book.id
    }

    func testRealLegadoPrecachePersistsStructuredBodyAndComments() async throws {
        let schema = Schema([Book.self, Chapter.self, Bookmark.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let url = "https://cache.test"
        let book = Book(title: "结构化最新章", sourceType: .legadoSource, sourceIdentifier: url, bookURL: url, tocURL: url + "/toc")
        container.mainContext.insert(book)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RadarCacheProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let source = LegadoBookSource(bookSourceUrl: url, bookSourceName: "结构化书源",
            ruleToc: LegadoRuleToc(chapterList: "a", chapterName: "text", chapterUrl: "href"),
            ruleContent: LegadoRuleContent(content: "body@html"))
        let coordinator = BookshelfUpdateCoordinator()
        coordinator.start(jobs: [.init(book: book, provider: LegadoProvider(source: source, session: session))],
                          context: container.mainContext, precacheLatestChapter: true)
        await coordinator.waitForCompletion()
        XCTAssertEqual(coordinator.entries.first?.state, .success(1))
        XCTAssertEqual(coordinator.entries.first?.cacheMessage, "最新章已缓存")
        let chapter = try XCTUnwrap(ModelContext(container).fetch(FetchDescriptor<Chapter>()).first)
        XCTAssertEqual(chapter.cachedContent, "最新章正文")
        let comments = try JSONDecoder().decode(ChapterCommentsBundle.self, from: Data(XCTUnwrap(chapter.cachedCommentsJSON).utf8))
        XCTAssertEqual(comments.paragraphAnchorsByIndex[0]?.count, 3)
    }

    func testCacheLateResultsCannotWriteAfterCancelTimeoutOrPrivacyGenerationChange() async throws {
        for mode in ["cancel", "timeout", "privacy"] {
            let schema = Schema([Book.self, Chapter.self, Bookmark.self])
            let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            let book = Book(title: mode, sourceType: .customAPI)
            container.mainContext.insert(book)
            let gate = BodyGate()
            var deadline: (@MainActor () -> Void)?
            let coordinator = BookshelfUpdateCoordinator(scheduleTimeout: { action in deadline = action; return Task {} })
            let privacy = Privacy()
            coordinator.start(jobs: [.init(book: book, provider: CacheProvider(gate: gate))], context: container.mainContext,
                              precacheLatestChapter: true, privacyState: { (privacy.locked, privacy.generation) })
            await gate.waitUntilStarted()
            XCTAssertEqual(coordinator.entries.first?.state, .caching(1))
            let checkedAt = book.lastUpdateCheckAt
            if mode == "timeout" { try XCTUnwrap(deadline)() }
            else if mode == "privacy" { privacy.generation += 1; privacy.locked = true }
            else { coordinator.cancel() }
            await gate.finish()
            await coordinator.waitForCompletion()
            // Let the deliberately cancellation-ignoring provider deliver its late result.
            try await Task.sleep(for: .milliseconds(30))
            XCTAssertNil(book.chapters.first?.cachedContent)
            XCTAssertEqual(book.lastUpdateCheckAt, checkedAt, "已合法保存的目录保持，迟到正文不写回")
            XCTAssertFalse(coordinator.isRunning)
            let reloaded = try XCTUnwrap(ModelContext(container).fetch(FetchDescriptor<Book>()).first)
            XCTAssertNil(reloaded.chapters.first?.cachedContent)
        }
    }

    func testCacheFailurePreservesDirectorySuccessAndOtherBooks() async throws {
        let schema = Schema([Book.self, Chapter.self, Bookmark.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let books = (0..<4).map { Book(title: "缓存失败 \($0)", sourceType: .customAPI) }
        books.forEach { container.mainContext.insert($0) }
        let coordinator = BookshelfUpdateCoordinator()
        coordinator.start(jobs: books.map { .init(book: $0, provider: FailingCacheProvider()) }, context: container.mainContext, precacheLatestChapter: true)
        await coordinator.waitForCompletion()
        XCTAssertEqual(coordinator.entries.filter { $0.state == .success(1) }.count, 4)
        XCTAssertTrue(coordinator.entries.allSatisfy { $0.cacheMessage?.hasPrefix("预缓存失败") == true })
        XCTAssertTrue(books.allSatisfy { $0.lastUpdateCheckAt != nil && $0.chapters.count == 1 })
    }

    func testRadarSharesExistingFourLegadoWorkersWithOtherConsumers() async throws {
        let schema = Schema([Book.self, Chapter.self, Bookmark.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let counter = WorkerCounter()
        let others = (0..<16).map { _ in Task { try await LegadoExecutor.run(timeout: 15) { counter.run() } } }
        let books = (0..<9).map { Book(title: "共享工作器 \($0)", sourceType: .legadoSource) }
        books.forEach { container.mainContext.insert($0) }
        let coordinator = BookshelfUpdateCoordinator()
        coordinator.start(jobs: books.map { .init(book: $0, provider: WorkerProvider(counter: counter)) }, context: container.mainContext)
        await coordinator.waitForCompletion()
        for task in others { try await task.value }
        XCTAssertLessThanOrEqual(counter.peak, 4)
        XCTAssertGreaterThan(counter.peak, 1)
        XCTAssertEqual(counter.completed, 25)
        XCTAssertTrue(coordinator.entries.allSatisfy { $0.state == .success(1) })
        print("Shared Legado budget: peak=\(counter.peak), completed=\(counter.completed), radar limit=\(coordinator.maxConcurrent)")
    }

    func testAutoUpdateDisabledSkipsBatchRadarJobsButAllowsManualInclude() throws {
        let schema = Schema([Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let activeBook = Book(title: "正常追更", sourceType: .customAPI)
        let mutedBook = Book(title: "关闭更新", sourceType: .customAPI)
        mutedBook.autoUpdateDisabled = true
        container.mainContext.insert(activeBook)
        container.mainContext.insert(mutedBook)
        try container.mainContext.save()

        let api = CustomAPISettingsSnapshot(baseURL: "https://example.com", bearerToken: "t", isEnabled: true)
        let batchJobs = BookshelfUpdateCoordinator.jobs(books: [activeBook, mutedBook], sources: [], api: api)
        XCTAssertEqual(batchJobs.map(\.book.id), [activeBook.id])

        let manualJobs = BookshelfUpdateCoordinator.jobs(books: [activeBook, mutedBook], sources: [], api: api, includeDisabled: true)
        XCTAssertEqual(manualJobs.count, 2)
        XCTAssertNotNil(BookshelfUpdateCoordinator.provider(for: mutedBook, sources: [], api: api))
    }

    private final class Privacy { var locked = false; var generation: UInt64 = 0 }
    private actor BodyGate {
        var continuation: CheckedContinuation<String, Never>?
        var startWaiter: CheckedContinuation<Void, Never>?
        func content() async -> String {
            await withCheckedContinuation { continuation in
                self.continuation = continuation
                startWaiter?.resume(); startWaiter = nil
            }
        }
        func waitUntilStarted() async {
            if continuation != nil { return }
            await withCheckedContinuation { startWaiter = $0 }
        }
        func finish() { continuation?.resume(returning: "迟到正文"); continuation = nil }
    }
    private struct CacheProvider: BookContentProvider {
        let gate: BodyGate
        func fetchChapters(for book: BookDescriptor) async throws -> [ChapterMeta] { [ChapterMeta(index: 10, title: "最新章")] }
        func fetchContent(for book: BookDescriptor, chapter: ChapterMeta) async throws -> String { await gate.content() }
    }
    private struct FailingCacheProvider: BookContentProvider {
        func fetchChapters(for book: BookDescriptor) async throws -> [ChapterMeta] { [ChapterMeta(index: 0, title: "最新章")] }
        func fetchContent(for book: BookDescriptor, chapter: ChapterMeta) async throws -> String { throw URLError(.notConnectedToInternet) }
    }
    private final class WorkerCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var active = 0
        private var maximum = 0
        private var count = 0
        var peak: Int { lock.withLock { maximum } }
        var completed: Int { lock.withLock { count } }
        func run() {
            lock.withLock { active += 1; maximum = max(maximum, active) }
            Thread.sleep(forTimeInterval: 0.02)
            lock.withLock { active -= 1; count += 1 }
        }
    }
    private struct WorkerProvider: BookContentProvider {
        let counter: WorkerCounter
        func fetchChapters(for book: BookDescriptor) async throws -> [ChapterMeta] {
            try await LegadoExecutor.run(timeout: 15) { counter.run() }
            return [ChapterMeta(index: 0, title: "最新章")]
        }
        func fetchContent(for book: BookDescriptor, chapter: ChapterMeta) async throws -> String { "" }
    }
}

private final class RadarCacheProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var bodies = 0
    static var bodyRequests: Int { lock.withLock { bodies } }
    static func reset() { lock.withLock { bodies = 0 } }
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "cache.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let directory = request.url!.path.hasSuffix("/chapters")
        if !directory { Self.lock.withLock { Self.bodies += 1 } }
        let body: String
        if request.url!.path == "/toc" {
            body = "<a href='/body'>最新章</a>"
        } else if request.url!.path == "/body" {
            body = #"<html><body><div rs-native>最新章正文<comment count="3" onClick="java.startBrowser('https://cache.test/comments','段评')"/></div></body></html>"#
        } else {
            body = directory
                ? #"[{"id":"latest","index":90,"title":"最新章"},{"id":"first","index":1,"title":"首章"},{"id":"middle","index":10,"title":"旧章"}]"#
                : (request.url!.path.contains("/latest/") ? #"{"content":"最新章真实 API 正文"}"# : #"{"content":"不应抓取旧章"}"#)
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
