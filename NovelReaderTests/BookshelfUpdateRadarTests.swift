import SwiftData
import XCTest
@testable import NovelReader

@MainActor
final class BookshelfUpdateRadarTests: XCTestCase {
    func testOnlyAvailableOnlineNovelsBecomeJobs() throws {
        let fixture = try Fixture(count: 1)
        let local = Book(title: "本地", sourceType: .localTXT)
        let audio = Book(title: "听书", sourceType: .legadoAudio)
        let disabled = Book(title: "停用书源", sourceType: .legadoSource, sourceIdentifier: "disabled")
        let missing = Book(title: "丢失书源", sourceType: .legadoSource, sourceIdentifier: "missing")
        let online = Book(title: "在线", sourceType: .legadoSource, sourceIdentifier: "enabled")
        let sources = [BookSourceRecord(sourceURL: "disabled", name: "停用", enabled: false,
                                       rawJSON: #"{"bookSourceUrl":"disabled","bookSourceName":"停用"}"#),
                       BookSourceRecord(sourceURL: "enabled", name: "启用",
                                       rawJSON: #"{"bookSourceUrl":"enabled","bookSourceName":"启用"}"#)]
        let jobs = BookshelfUpdateRadar.jobs(books: fixture.books + [local, audio, disabled, missing, online], sources: sources, api: Self.api)
        XCTAssertEqual(Set(jobs.map { $0.book.id }), Set([fixture.books[0].id, online.id]))
        let noAPI = CustomAPISettingsSnapshot(baseURL: "", bearerToken: "", isEnabled: false)
        XCTAssertTrue(BookshelfUpdateRadar.jobs(books: fixture.books, sources: [], api: noAPI).isEmpty)
    }

    func testBatchUsesThreePhysicalSlotsAndNeverDownloadsBody() async throws {
        let f = try Fixture(count: 8)
        f.start()
        await f.gate.waitForRequests(3)
        let initialRequests = await f.gate.requestCount
        XCTAssertEqual(initialRequests, 3)
        for index in 0..<8 {
            if index >= 3 { await f.gate.waitForRequests(index + 1) }
            await f.gate.finish(index, chapters: Self.directory(4))
        }
        await f.radar.waitForCompletion()
        XCTAssertEqual(f.radar.entries.filter { $0.state == .success(1) }.count, 8)
        let bodyRequests = await f.gate.bodyCount
        XCTAssertEqual(bodyRequests, 0)
        XCTAssertTrue(f.books.allSatisfy { $0.chapters.allSatisfy { $0.cachedContent == nil } })
        XCTAssertEqual(f.books.map(\.unreadUpdateCount), Array(repeating: 4, count: 8))
    }

    func testTimeoutFinishesWithoutAwaitingUncooperativeRequestsAndBoundsNextBatch() async throws {
        let f = try Fixture(count: 7)
        f.start()
        await f.gate.waitForRequests(3)
        f.clock.fireAll()
        XCTAssertFalse(f.radar.isRunning)
        XCTAssertEqual(f.radar.entries.filter { if case .failed = $0.state { return true }; return false }.count, 7)
        f.start()
        await Task.yield()
        let stillActive = await f.gate.requestCount
        XCTAssertEqual(stillActive, 3, "超时请求仍占物理预算，不能在下一批超发")
        for index in 0..<3 { await f.gate.finish(index, chapters: Self.directory(20)) }
        await f.gate.waitForRequests(6)
        XCTAssertTrue(f.books.allSatisfy { $0.chapters.count == 3 }, "上一批的迟到结果不能写回")
        // The second batch fills slots only as the first batch's real requests settle.
        for index in 3..<10 {
            await f.gate.waitForRequests(index + 1)
            await f.gate.finish(index, chapters: Self.directory(4))
        }
        await f.radar.waitForCompletion()
        XCTAssertTrue(f.books.allSatisfy { $0.chapters.count == 4 })
    }

    func testCancelPreventsQueuedStartsAndOldCallbacksCannotPolluteRestart() async throws {
        let f = try Fixture(count: 8)
        f.start()
        await f.gate.waitForRequests(3)
        f.radar.cancel()
        XCTAssertFalse(f.radar.isRunning)
        XCTAssertTrue(f.radar.entries.allSatisfy { $0.state == .cancelled })
        f.start()
        for index in 0..<3 { await f.gate.finish(index, chapters: Self.directory(99)) }
        for index in 3..<11 {
            await f.gate.waitForRequests(index + 1)
            await f.gate.finish(index, chapters: Self.directory(4))
        }
        await f.radar.waitForCompletion()
        let allRequests = await f.gate.requestCount
        XCTAssertEqual(allRequests, 11)
        XCTAssertTrue(f.books.allSatisfy { $0.totalChapters == 4 && $0.unreadUpdateCount == 4 })
        XCTAssertTrue(f.radar.entries.allSatisfy { $0.state == .success(1) })
    }

    func testPrivacyLockStopsQueueAndUnlockDoesNotAutoRestart() async throws {
        let f = try Fixture(count: 8)
        f.start()
        await f.gate.waitForRequests(3)
        f.radar.setPrivacyLocked(true)
        f.start()
        for index in 0..<3 { await f.gate.finish(index, chapters: Self.directory(99)) }
        await eventually { await f.gate.finishedCount == 3 }
        let lockedRequests = await f.gate.requestCount
        XCTAssertEqual(lockedRequests, 3)
        XCTAssertTrue(f.books.allSatisfy { $0.chapters.count == 3 })
        f.radar.setPrivacyLocked(false)
        await Task.yield()
        XCTAssertFalse(f.radar.isRunning)
        let unlockedRequests = await f.gate.requestCount
        XCTAssertEqual(unlockedRequests, 3)
    }

    func testLivePrivacyGenerationRejectsResultEvenWhenLockAndUnlockHappenBeforeViewUpdate() async throws {
        let f = try Fixture(count: 6)
        let privacy = Privacy()
        f.radar.start(jobs: f.jobs, context: f.context, privacyState: { (privacy.locked, privacy.generation) })
        await f.gate.waitForRequests(3)
        privacy.locked = true
        privacy.generation += 1
        privacy.locked = false
        privacy.generation += 1
        await f.gate.finish(0, chapters: Self.directory(9))
        await f.radar.waitForCompletion()
        XCTAssertTrue(f.radar.entries.allSatisfy { $0.state == .cancelled })
        for index in 1..<3 { await f.gate.finish(index, chapters: Self.directory(9)) }
        XCTAssertTrue(f.books.allSatisfy { $0.chapters.count == 3 })
        let requestCount = await f.gate.requestCount
        XCTAssertEqual(requestCount, 3)
    }

    func testCancelledBeforeProviderTaskRunsStartsNoNetwork() async throws {
        let f = try Fixture(count: 8)
        f.start()
        f.radar.cancel()
        for _ in 0..<30 { await Task.yield() }
        let requestCount = await f.gate.requestCount
        XCTAssertEqual(requestCount, 0)
        XCTAssertTrue(f.radar.entries.allSatisfy { $0.state == .cancelled })
    }

    func testCancelledRefreshWaiterDoesNotCancelOwnedBatchOrOtherWaiter() async throws {
        let f = try Fixture(count: 1)
        f.start()
        await f.gate.waitForRequests(1)
        let refreshWaiter = Task { await f.radar.waitForCompletion() }
        await Task.yield()
        let otherWaiter = Task { await f.radar.waitForCompletion() }
        refreshWaiter.cancel()
        await refreshWaiter.value
        XCTAssertTrue(f.radar.isRunning, "视图刷新任务更替不能取消协调器持有的追更批次")
        XCTAssertEqual(f.radar.entries.first?.state, .checking)
        await f.gate.finish(0, chapters: Self.directory(4))
        await otherWaiter.value
        XCTAssertEqual(f.radar.entries.first?.state, .success(1))
        XCTAssertEqual(f.books[0].chapters.count, 4)
    }

    func testLateDeadlineAndCancelledWaiterCannotCancelRestartedBatch() async throws {
        let f = try Fixture(count: 1)
        f.start()
        await f.gate.waitForRequests(1)
        let oldDeadline = try XCTUnwrap(f.clock.actions.first?.0)
        let waiter = Task { await f.radar.waitForCompletion() }
        await Task.yield()
        f.radar.cancel()
        f.start()
        await f.gate.waitForRequests(2)
        oldDeadline()
        waiter.cancel()
        await waiter.value
        await f.gate.finish(0, chapters: Self.directory(99))
        await f.gate.finish(1, chapters: Self.directory(4))
        await f.radar.waitForCompletion()
        XCTAssertEqual(f.books[0].chapters.count, 4)
        XCTAssertEqual(f.radar.entries[0].state, .success(1))
    }

    func testFailureAndEmptyDirectoryAreNotReportedAsAlreadyLatest() async throws {
        let f = try Fixture(count: 3)
        f.start()
        await f.gate.waitForRequests(3)
        await f.gate.fail(0)
        await f.gate.finish(1, chapters: [])
        await f.gate.finish(2, chapters: Self.directory(3))
        await f.radar.waitForCompletion()
        XCTAssertEqual(f.radar.entries.filter { if case .failed = $0.state { return true }; return false }.count, 2)
        XCTAssertEqual(f.radar.entries.filter { $0.state == .success(0) }.count, 1)
        XCTAssertTrue(f.radar.summary.contains("成功 1 · 失败 2 · 取消 0"))
        XCTAssertTrue(f.books.allSatisfy { $0.lastChapterDiscoveredAt == nil })
        XCTAssertEqual(f.books.filter { $0.lastUpdateCheckAt == f.date }.count, 1)
        let reloaded = try ModelContext(f.container).fetch(FetchDescriptor<Book>())
        XCTAssertEqual(reloaded.filter { $0.lastUpdateCheckAt == f.date }.count, 1)
    }

    func testAllUnreadUsesReadingHighWaterMarkNotNewChapterDelta() async throws {
        let f = try Fixture(count: 1)
        let book = f.books[0]
        book.currentChapterIndex = 1
        book.unreadUpdateCount = 0
        f.start()
        await f.gate.waitForRequests(1)
        await f.gate.finish(0, chapters: Self.directory(6))
        await f.radar.waitForCompletion()
        XCTAssertEqual(book.unreadUpdateCount, 5, "当前章还没读完，旧目录中未读章也要算")
        XCTAssertEqual(book.lastChapterDiscoveredAt, f.date)
    }

    func testRealReaderPageProgressClearsLatestAndSkippedChaptersAndPersists() async throws {
        let f = try Fixture(count: 1)
        let suite = "radar.reader." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = ReaderSettingsStore(defaults: defaults)
        let book = f.books[0]
        let body = String(repeating: "长安夜雨，灯下读书。\n", count: 150)
        for chapter in book.chapters { chapter.cachedContent = body }
        book.recalculateUnreadChapters()
        XCTAssertEqual(book.unreadUpdateCount, 3)
        let vm = ReaderViewModel(book: book, modelContext: f.context, settings: settings)
        await vm.loadChapter(at: 0)
        XCTAssertGreaterThan(vm.pageSlices.count, 1)
        vm.handlePageChanged(to: vm.pageSlices.count - 1)
        XCTAssertEqual(book.unreadUpdateCount, 2)
        await vm.loadChapter(at: 2)
        XCTAssertEqual(book.unreadUpdateCount, 1, "跳读到最新章但未读完，最新章仍未读")
        vm.jumpToPage(vm.pageSlices.count - 1)
        XCTAssertEqual(book.unreadUpdateCount, 0)
        XCTAssertEqual(book.lastFinishedChapterIndex, 2, "水位线存源章序号而非位置")
        let reloadedContext = ModelContext(f.container)
        let reloaded = try XCTUnwrap(reloadedContext.fetch(FetchDescriptor<Book>()).first)
        XCTAssertEqual(reloaded.unreadUpdateCount, 0)
        XCTAssertEqual(reloaded.lastFinishedChapterIndex, 2)
        await vm.loadChapter(at: 0)
        XCTAssertEqual(book.unreadUpdateCount, 0, "重读不倒退连续水位")
    }

    func testRenumberedDirectoryPrunesOrphansAndKeepsWatermarkOnItsChapter() async throws {
        let f = try Fixture(count: 1)
        let book = f.books[0]
        // Read through position 1 (source index 1) of the original 3-chapter directory.
        book.updateUnreadProgress(position: 1, finishedChapter: true)
        XCTAssertEqual(book.unreadUpdateCount, 1)
        defer { f.radar.cancel() }

        // The source inserts a 公告 chapter at index 0, pushing everything down by one.
        let renumbered = [
            ChapterMeta(index: 0, title: "公告", byteOffset: 0, byteLength: 10),
            ChapterMeta(index: 1, title: "第1章", byteOffset: 10, byteLength: 10),
            ChapterMeta(index: 2, title: "第2章", byteOffset: 20, byteLength: 10),
            ChapterMeta(index: 3, title: "第3章", byteOffset: 30, byteLength: 10),
            ChapterMeta(index: 4, title: "第4章", byteOffset: 40, byteLength: 10)
        ]
        f.start()
        await f.gate.waitForRequests(1)
        await f.gate.finish(0, chapters: renumbered)
        await f.radar.waitForCompletion()

        XCTAssertEqual(book.chapters.count, 5, "目录以源站为准，不得遗留孤儿行")
        XCTAssertEqual(book.totalChapters, 5)
        // The mark is the source index that was finished (index 1). A chapter inserted above it is
        // therefore counted as unread — the source added content the user has not seen, which is
        // the honest direction to be wrong in.
        XCTAssertEqual(book.lastFinishedChapterIndex, 1, "水位线存源章序号而非位置")
        XCTAssertEqual(book.unreadUpdateCount, 3, "公告(0)、第3章(3)、第4章(4) 之外再计入第2章(2)")

        // A shrink to a shorter directory must also leave no stale rows.
        let shrunk = Array(renumbered.prefix(2))
        f.start()
        await f.gate.waitForRequests(2)
        await f.gate.finish(1, chapters: shrunk)
        await f.radar.waitForCompletion()
        XCTAssertEqual(book.chapters.count, 2)
        XCTAssertEqual(book.totalChapters, 2)
        XCTAssertEqual(book.unreadUpdateCount, 0)
    }

    func testDuplicateSourceIndicesMergeOnceInsteadOfInflatingTheUnreadCount() async throws {
        let f = try Fixture(count: 1)
        let book = f.books[0]
        let duplicated = [
            ChapterMeta(index: 0, title: "第1章", byteOffset: 0, byteLength: 10),
            ChapterMeta(index: 0, title: "第1章", byteOffset: 0, byteLength: 10),
            ChapterMeta(index: 1, title: "第2章", byteOffset: 10, byteLength: 10)
        ]
        f.start()
        await f.gate.waitForRequests(1)
        await f.gate.finish(0, chapters: duplicated)
        await f.radar.waitForCompletion()

        // A duplicate index is a source bug, not a per-book failure: both entry points must
        // persist the same result, and the count must not double.
        XCTAssertEqual(book.chapters.count, 2)
        XCTAssertEqual(book.totalChapters, 2)
        XCTAssertEqual(book.unreadUpdateCount, 2)
        XCTAssertEqual(f.radar.entries[0].state, .success(0))
    }

    func testDiscoverySortingUsesPerBookCompletionTimeAndPreservesNoGrowthFailureAndReload() async throws {
        let f = try Fixture(count: 3)
        f.books[0].lastChapterDiscoveredAt = Date(timeIntervalSince1970: 10)
        f.books[1].lastChapterDiscoveredAt = Date(timeIntervalSince1970: 20)
        f.start()
        await f.gate.waitForRequests(3)
        try await f.gate.finish(bookID: f.books[2].id, chapters: Self.directory(4))
        await eventually { f.books[2].chapters.count == 4 }
        f.clock.date = Date(timeIntervalSince1970: 110)
        try await f.gate.finish(bookID: f.books[0].id, chapters: Self.directory(4))
        try await f.gate.finish(bookID: f.books[1].id, chapters: Self.directory(3))
        await f.radar.waitForCompletion()
        XCTAssertEqual(f.books[2].lastChapterDiscoveredAt, Date(timeIntervalSince1970: 100))
        XCTAssertEqual(f.books[0].lastChapterDiscoveredAt, Date(timeIntervalSince1970: 110))
        let firstOrder = f.books.sorted(by: Book.recentlyUpdatedBefore).map(\.id)
        XCTAssertEqual(firstOrder.last, f.books[1].id, "无新增不升位")
        f.clock.date = Date(timeIntervalSince1970: 200)
        f.start()
        await f.gate.waitForRequests(6)
        try await f.gate.finish(bookID: f.books[0].id, chapters: Self.directory(4))
        try await f.gate.fail(bookID: f.books[1].id)
        try await f.gate.finish(bookID: f.books[2].id, chapters: Self.directory(4))
        await f.radar.waitForCompletion()
        XCTAssertEqual(f.books[0].lastChapterDiscoveredAt, Date(timeIntervalSince1970: 110))
        XCTAssertEqual(f.books[2].lastChapterDiscoveredAt, Date(timeIntervalSince1970: 100))
        XCTAssertEqual(f.books.sorted(by: Book.recentlyUpdatedBefore).map(\.id), firstOrder)
        XCTAssertEqual(f.books[1].lastChapterDiscoveredAt, Date(timeIntervalSince1970: 20))
        f.books[1].lastReadAt = .distantFuture
        try f.context.save()
        let reloaded = try ModelContext(f.container).fetch(FetchDescriptor<Book>())
        XCTAssertEqual(reloaded.sorted(by: Book.recentlyUpdatedBefore).map(\.id), firstOrder)
    }

    func testReaderTOCRefreshUsesSameDiscoveryAndUnreadPersistencePath() async throws {
        let f = try Fixture(count: 1)
        let suite = "radar.toc." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let vm = ReaderViewModel(book: f.books[0], modelContext: f.context, settings: ReaderSettingsStore(defaults: defaults),
            chapterListResolver: { Self.directory(5) })
        await vm.refreshTOC()
        XCTAssertEqual(f.books[0].unreadUpdateCount, 5)
        let timestamp = try XCTUnwrap(f.books[0].lastChapterDiscoveredAt)
        await vm.refreshTOC()
        XCTAssertEqual(f.books[0].lastChapterDiscoveredAt, timestamp)
        XCTAssertEqual(f.books[0].chapters.count, 5)
    }

    func testReaderRefreshDiscoveryInterleavesWithBatchCompletionsWithoutPromotionOnNoGrowthOrFailure() async throws {
        let f = try Fixture(count: 3)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        final class FailBox: @unchecked Sendable { var fails = false }
        let failBox = FailBox()
        let vm = ReaderViewModel(book: f.books[1], modelContext: f.context, settings: ReaderSettingsStore(defaults: defaults),
            chapterListResolver: {
                if failBox.fails { throw BookProviderError.networkError("离线") }
                return Self.directory(4)
            }, now: { f.clock.date })
        f.start()
        await f.gate.waitForRequests(3)
        try await f.gate.finish(bookID: f.books[2].id, chapters: Self.directory(4))
        await eventually { f.books[2].chapters.count == 4 }
        f.clock.date = Date(timeIntervalSince1970: 105)
        await vm.refreshTOC()
        f.clock.date = Date(timeIntervalSince1970: 110)
        try await f.gate.finish(bookID: f.books[0].id, chapters: Self.directory(4))
        try await f.gate.fail(bookID: f.books[1].id)
        await f.radar.waitForCompletion()
        XCTAssertEqual(f.books.map(\.lastChapterDiscoveredAt), [110, 105, 100].map { Date(timeIntervalSince1970: $0) })
        let order = f.books.sorted(by: Book.recentlyUpdatedBefore).map(\.id)
        XCTAssertEqual(order, [f.books[0].id, f.books[1].id, f.books[2].id])
        f.clock.date = Date(timeIntervalSince1970: 120)
        await vm.refreshTOC()
        failBox.fails = true
        await vm.refreshTOC()
        XCTAssertEqual(f.books[1].lastChapterDiscoveredAt, Date(timeIntervalSince1970: 105))
        XCTAssertEqual(f.books.sorted(by: Book.recentlyUpdatedBefore).map(\.id), order)
    }

    func testUnreadProgressAndRecalculateConsistencyWithAndWithoutOrderedChapters() throws {
        let f = try Fixture(count: 2)
        let bookA = f.books[0]
        let bookB = f.books[1]
        for index in 3..<8 {
            f.context.insert(Chapter(index: index, title: "第\(index + 1)章", book: bookA))
            f.context.insert(Chapter(index: index, title: "第\(index + 1)章", book: bookB))
        }
        bookA.totalChapters = 8
        bookB.totalChapters = 8
        try f.context.save()

        let orderedA = bookA.sortedChapters

        // 1. Without lastFinishedChapterIndex: fallback uses currentChapterIndex.
        bookA.currentChapterIndex = 2
        bookB.currentChapterIndex = 2
        bookA.lastFinishedChapterIndex = nil
        bookB.lastFinishedChapterIndex = nil
        bookA.recalculateUnreadChapters(orderedChapters: orderedA)
        bookB.recalculateUnreadChapters()
        XCTAssertEqual(bookA.unreadUpdateCount, 6)
        XCTAssertEqual(bookA.unreadUpdateCount, bookB.unreadUpdateCount)

        // 2. Partial read via updateUnreadProgress with and without orderedChapters.
        bookA.updateUnreadProgress(position: 3, finishedChapter: false, orderedChapters: orderedA)
        bookB.updateUnreadProgress(position: 3, finishedChapter: false)
        XCTAssertEqual(bookA.lastFinishedChapterIndex, 2)
        XCTAssertEqual(bookA.lastFinishedChapterIndex, bookB.lastFinishedChapterIndex)
        XCTAssertEqual(bookA.unreadUpdateCount, 5)
        XCTAssertEqual(bookA.unreadUpdateCount, bookB.unreadUpdateCount)

        // 3. Finishing a chapter advances watermark and O(N) non-sorting recalculate matches sorted path.
        bookA.updateUnreadProgress(position: 5, finishedChapter: true, orderedChapters: orderedA)
        bookB.updateUnreadProgress(position: 5, finishedChapter: true)
        XCTAssertEqual(bookA.lastFinishedChapterIndex, 5)
        XCTAssertEqual(bookA.unreadUpdateCount, 2)
        XCTAssertEqual(bookA.unreadUpdateCount, bookB.unreadUpdateCount)

        // 4. Re-reading an earlier chapter never regresses watermark or unread count.
        bookA.updateUnreadProgress(position: 1, finishedChapter: true, orderedChapters: orderedA)
        bookB.updateUnreadProgress(position: 1, finishedChapter: true)
        XCTAssertEqual(bookA.lastFinishedChapterIndex, 5)
        XCTAssertEqual(bookA.unreadUpdateCount, 2)
        XCTAssertEqual(bookA.unreadUpdateCount, bookB.unreadUpdateCount)

        // 5. Recalculating with lastFinishedChapterIndex != nil produces identical result with or without orderedChapters.
        bookA.recalculateUnreadChapters(orderedChapters: orderedA)
        bookB.recalculateUnreadChapters()
        XCTAssertEqual(bookA.unreadUpdateCount, 2)
        XCTAssertEqual(bookA.unreadUpdateCount, bookB.unreadUpdateCount)
    }

    private static let api = CustomAPISettingsSnapshot(baseURL: "https://example.invalid", bearerToken: "", isEnabled: true)
    private static func directory(_ count: Int) -> [ChapterMeta] {
        (0..<count).map { ChapterMeta(index: $0, title: "第\($0 + 1)章", url: "https://example.invalid/\($0)") }
    }
    private func eventually(_ condition: () async -> Bool) async {
        for _ in 0..<2000 {
            if await condition() { return }
            await Task.yield()
        }
        XCTFail("Expected asynchronous state was not reached")
    }
    @MainActor
    private final class Privacy { var locked = false; var generation: UInt64 = 0 }
    @MainActor
    private final class ManualClock {
        var date = Date(timeIntervalSince1970: 100)
        var actions: [(@MainActor () -> Void, Task<Void, Never>)] = []
        func schedule(_ action: @escaping @MainActor () -> Void) -> Task<Void, Never> {
            let token = Task<Void, Never> {}
            actions.append((action, token))
            return token
        }
        func fireAll() {
            let due = actions
            actions.removeAll()
            for (action, token) in due where !token.isCancelled { action() }
        }
    }
    @MainActor
    private final class Fixture {
        var date: Date { clock.date }
        let clock = ManualClock()
        let gate = Gate()
        let radar: BookshelfUpdateRadar
        let container: ModelContainer
        let books: [Book]
        var context: ModelContext { container.mainContext }
        var jobs: [BookshelfUpdateRadar.Job] { books.map { .init(book: $0, provider: Provider(gate: gate)) } }
        init(count: Int) throws {
            let schema = Schema([Book.self, Chapter.self, Bookmark.self, ReplaceRule.self, LocalReaderNote.self])
            container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
            let clock = self.clock
            radar = BookshelfUpdateRadar(now: { clock.date }, scheduleTimeout: { clock.schedule($0) })
            books = (0..<count).map { Book(title: "长安夜雨 \($0)", sourceType: .customAPI, totalChapters: 3,
                addedAt: Date(timeIntervalSince1970: Double($0))) }
            for book in books {
                container.mainContext.insert(book)
                for index in 0..<3 { container.mainContext.insert(Chapter(index: index, title: "第\(index + 1)章", book: book)) }
            }
            try container.mainContext.save()
        }
        func start() { radar.start(jobs: jobs, context: context) }
    }
    private struct Provider: BookContentProvider {
        let gate: Gate
        func fetchChapters(for book: BookDescriptor) async throws -> [ChapterMeta] { try await gate.fetch(bookID: book.id) }
        func fetchContent(for book: BookDescriptor, chapter: ChapterMeta) async throws -> String {
            await gate.body()
            return "不该下载的正文"
        }
    }
    private actor Gate {
        var requests: [CheckedContinuation<[ChapterMeta], Error>?] = []
        var waiters: [(Int, CheckedContinuation<Void, Never>)] = []
        var bookIDs: [UUID] = []
        var requestCount: Int { requests.count }
        var bodyCount = 0
        var finishedCount = 0
        func fetch(bookID: UUID) async throws -> [ChapterMeta] {
            try await withCheckedThrowingContinuation { continuation in
                requests.append(continuation)
                let ready = waiters.filter { requests.count >= $0.0 }
                bookIDs.append(bookID)
                waiters.removeAll { requests.count >= $0.0 }
                for (_, waiter) in ready { waiter.resume() }
            }
        }
        func waitForRequests(_ count: Int) async {
            if requests.count >= count { return }
            await withCheckedContinuation { waiters.append((count, $0)) }
        }
        func finish(_ index: Int, chapters: [ChapterMeta]) {
            requests[index]?.resume(returning: chapters)
            requests[index] = nil
            finishedCount += 1
        }
        func fail(_ index: Int) {
            requests[index]?.resume(throwing: BookProviderError.networkError("测试离线"))
            requests[index] = nil
            finishedCount += 1
        }
        func body() { bodyCount += 1 }
        func finish(bookID: UUID, chapters: [ChapterMeta]) throws {
            let index = try XCTUnwrap(bookIDs.indices.first { bookIDs[$0] == bookID && requests[$0] != nil })
            finish(index, chapters: chapters)
        }
        func fail(bookID: UUID) throws {
            let index = try XCTUnwrap(bookIDs.indices.first { bookIDs[$0] == bookID && requests[$0] != nil })
            fail(index)
        }
    }
}
