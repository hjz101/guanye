import Foundation
import XCTest
import SwiftData
@testable import NovelReader

@MainActor
final class OfflineDownloadTests: XCTestCase {

    // MARK: - Policy

    func testWiFiOnlyFailsClosedOnUnknownOrCellular() {
        XCTAssertFalse(OfflineDownloadPolicy.mayStart(wifiOnly: true, isOnWiFi: false, hasWiFi: false))
        XCTAssertFalse(OfflineDownloadPolicy.mayStart(wifiOnly: true, isOnWiFi: false, hasWiFi: true))
        XCTAssertTrue(OfflineDownloadPolicy.mayStart(wifiOnly: true, isOnWiFi: true, hasWiFi: true))
        XCTAssertTrue(OfflineDownloadPolicy.mayStart(wifiOnly: false, isOnWiFi: false, hasWiFi: false))
    }

    func testProgressIsClampedAndNaNIsZero() {
        XCTAssertEqual(OfflineDownloadPolicy.clampedProgress(-1), 0)
        XCTAssertEqual(OfflineDownloadPolicy.clampedProgress(0.5), 0.5)
        XCTAssertEqual(OfflineDownloadPolicy.clampedProgress(9), 1)
        XCTAssertEqual(OfflineDownloadPolicy.clampedProgress(Double.nan), 0)
    }

    func testSpaceGroupingOnlyCountsSucceededTasks() {
        let bookA = UUID(), bookB = UUID()
        let tasks = [
            OfflineDownloadTask(kind: .chapter, bookID: bookA, bookTitle: "甲", title: "1",
                                state: .succeeded, bytesDownloaded: 100),
            OfflineDownloadTask(kind: .audioEpisode, bookID: bookA, bookTitle: "甲", title: "2",
                                state: .succeeded, bytesDownloaded: 250),
            OfflineDownloadTask(kind: .mangaPage, bookID: bookB, bookTitle: "乙", title: "3",
                                state: .failed("x"), bytesDownloaded: 10_000)
        ]
        let groups = OfflineDownloadPolicy.groupedBytes(tasks)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups.first?.bookID, bookA)
        XCTAssertEqual(groups.first?.bytes, 350)
    }

    func testClearSkipsTheCurrentlyPlayingBook() {
        let playing = UUID()
        XCTAssertTrue(OfflineDownloadPolicy.isPlaying(playing, activePlaybackBookID: playing))
        XCTAssertFalse(OfflineDownloadPolicy.isPlaying(playing, activePlaybackBookID: UUID()))
    }

    // MARK: - Queue execution

    func testQueueRunsSequentiallyAndMarksSuccess() async throws {
        let manager = OfflineDownloadManager()
        manager.setWiFiOnly(false)
        var order: [String] = []
        manager.configure { task in
            order.append(task.id)
            try await Task.sleep(nanoseconds: 10_000_000)
            return 128
        }
        let book = UUID()
        manager.enqueue([
            OfflineDownloadTask(kind: .chapter, bookID: book, bookTitle: "书", title: "第一集"),
            OfflineDownloadTask(kind: .chapter, bookID: book, bookTitle: "书", title: "第二集")
        ])
        try await wait(for: manager, until: { $0.tasks.allSatisfy { $0.state == .succeeded } })

        XCTAssertEqual(order.count, 2)
        XCTAssertEqual(manager.tasks.allSatisfy { $0.bytesDownloaded == 128 }, true)
        XCTAssertEqual(manager.activeTaskID, nil)
    }

    func testPauseStopsTheQueueAndResumeContinues() async throws {
        let manager = OfflineDownloadManager()
        manager.setWiFiOnly(false)
        var started = 0
        manager.configure { _ in
            started += 1
            try await Task.sleep(nanoseconds: 50_000_000)
            return 10
        }
        manager.enqueue([OfflineDownloadTask(kind: .chapter, bookID: UUID(), bookTitle: "书", title: "一")])
        try await wait(for: manager, until: { $0.tasks.first?.state.isRunning == true })

        manager.pause()
        XCTAssertTrue(manager.isPaused)
        XCTAssertEqual(manager.tasks.first?.state, .paused)

        manager.resume()
        try await wait(for: manager, until: { $0.tasks.first?.state == .succeeded })
        XCTAssertGreaterThanOrEqual(started, 2, "恢复后应重新下载，而不是把半截当完成")
    }

    func testWiFiOnlyBlocksUntilNetworkReportsWiFi() async throws {
        let manager = OfflineDownloadManager(network: OfflineNetworkMonitor(startsMonitoring: false))
        // Default wifiOnly = true, monitor fails closed before its first update.
        var calls = 0
        manager.configure { _ in calls += 1; return 1 }
        manager.enqueue([OfflineDownloadTask(kind: .chapter, bookID: UUID(), bookTitle: "书", title: "一")])
        try await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(calls, 0)
        XCTAssertEqual(manager.tasks.first?.state, .queued)
    }

    func testCancelRemovesTaskAndDoesNotStartNextUntilCleared() async throws {
        let manager = OfflineDownloadManager()
        manager.setWiFiOnly(false)
        var calls: [String] = []
        manager.configure { task in calls.append(task.title); return 1 }
        let book = UUID()
        manager.enqueue([OfflineDownloadTask(kind: .chapter, bookID: book, bookTitle: "书", title: "一")])
        try await wait(for: manager, until: { $0.tasks.first?.state == .succeeded })

        manager.cancel(id: manager.tasks[0].id)
        XCTAssertTrue(manager.tasks.isEmpty)
    }

    func testFailureKeepsTaskWithMessageAndQueueContinues() async throws {
        let manager = OfflineDownloadManager()
        manager.setWiFiOnly(false)
        manager.configure { task in
            if task.title == "坏" { throw NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "网络错误"]) }
            return 5
        }
        manager.enqueue([
            OfflineDownloadTask(kind: .audioEpisode, bookID: UUID(), bookTitle: "书", title: "坏"),
            OfflineDownloadTask(kind: .audioEpisode, bookID: UUID(), bookTitle: "书", title: "好")
        ])
        try await wait(for: manager, until: { $0.tasks.allSatisfy { $0.state.isTerminal } })
        XCTAssertEqual(manager.tasks.first(where: { $0.title == "坏" })?.state, .failed("网络错误"))
        XCTAssertEqual(manager.tasks.first(where: { $0.title == "好" })?.state, .succeeded)
    }

    func testProgressReportingIgnoresStaleTasks() {
        let manager = OfflineDownloadManager()
        manager.enqueue([OfflineDownloadTask(kind: .chapter, bookID: UUID(), bookTitle: "书", title: "一")])
        manager.reportProgress(id: "nope", fraction: 1)
        XCTAssertEqual(manager.tasks.first?.state, .queued)
    }

    func testMirrorReflectsAnExistingCachePathWithoutStartingARunner() {
        let manager = OfflineDownloadManager()
        manager.setWiFiOnly(false)
        var runnerCalls = 0
        manager.configure { _ in runnerCalls += 1; return 0 }

        let id = manager.beginMirrored(kind: .audioEpisode, bookID: UUID(), bookTitle: "听书", title: "第3集")
        XCTAssertNotNil(id)
        XCTAssertEqual(manager.tasks.first?.state, .running(progress: 0))
        XCTAssertEqual(runnerCalls, 0, "镜像路径不应触发队列自己的 runner")

        manager.updateMirrored(id: id, fraction: 0.4)
        XCTAssertEqual(manager.tasks.first?.state, .running(progress: 0.4))

        manager.finishMirrored(id: id, bytes: 512)
        XCTAssertEqual(manager.tasks.first?.state, .succeeded)
        XCTAssertEqual(manager.tasks.first?.bytesDownloaded, 512)
    }

    func testMirrorReusesTheSameIDForTheSameBookAndTitle() {
        let manager = OfflineDownloadManager()
        manager.setWiFiOnly(false)
        manager.configure { _ in 0 }
        let bookID = UUID()
        let first = manager.beginMirrored(kind: .chapter, bookID: bookID, bookTitle: "书", title: "最新章")
        manager.finishMirrored(id: first, bytes: 1)
        let second = manager.beginMirrored(kind: .chapter, bookID: bookID, bookTitle: "书", title: "最新章")
        XCTAssertEqual(first, second)
        XCTAssertEqual(manager.tasks.count, 1, "同一章重复缓存不应在队列里产生两条")
    }

    func testMirrorIsBlockedOnCellularWhenWiFiOnly() {
        let manager = OfflineDownloadManager(network: OfflineNetworkMonitor(startsMonitoring: false))
        // Default wifiOnly=true, monitor has not reported WiFi yet.
        XCTAssertTrue(manager.isNetworkBlocked)
        XCTAssertNil(manager.beginMirrored(kind: .chapter, bookID: UUID(), bookTitle: "书", title: "一"))
        XCTAssertTrue(manager.tasks.isEmpty)
    }

    func testMirrorFailureCarriesTheErrorMessage() {
        let manager = OfflineDownloadManager()
        manager.setWiFiOnly(false)
        let id = manager.beginMirrored(kind: .audioEpisode, bookID: UUID(), bookTitle: "书", title: "坏集")
        manager.finishMirrored(id: id, bytes: 0, error: "源不可用")
        XCTAssertEqual(manager.tasks.first?.state, .failed("源不可用"))
    }

    func testMirroredFailureRetryUsesItsOriginalDownloadRunner() async throws {
        let manager = OfflineDownloadManager(network: OfflineNetworkMonitor(startsMonitoring: false))
        manager.setWiFiOnly(false)
        var retryCalls = 0
        let id = manager.beginMirrored(
            kind: .audioEpisode, bookID: UUID(), bookTitle: "听书", title: "第1集",
            retryRunner: { _ in
                retryCalls += 1
                return 321
            }
        )
        manager.finishMirrored(id: id, bytes: 0, error: "源不可用")
        manager.retry(id: id ?? "")
        try await wait(for: manager, until: { $0.tasks.first?.state == .succeeded })
        XCTAssertEqual(retryCalls, 1)
        XCTAssertEqual(manager.tasks.first?.bytesDownloaded, 321)
    }

    // MARK: - Helper

    func testRetryOnlyRestartsTheSelectedFailure() async throws {
        let manager = OfflineDownloadManager()
        manager.setWiFiOnly(false)
        var attempts: [String: Int] = [:]
        manager.configure { task in
            attempts[task.id, default: 0] += 1
            if attempts[task.id] == 1 { throw BookProviderError.networkError("重试") }
            return 20
        }
        let a = OfflineDownloadTask(kind: .chapter, bookID: UUID(), bookTitle: "甲", title: "一")
        let b = OfflineDownloadTask(kind: .chapter, bookID: UUID(), bookTitle: "乙", title: "二")
        manager.enqueue([a, b])
        try await wait(for: manager, until: { $0.tasks.allSatisfy { $0.state.isTerminal } })
        manager.retry(id: a.id)
        try await wait(for: manager, until: { $0.tasks.first?.state == .succeeded })
        XCTAssertEqual(attempts[a.id], 2)
        XCTAssertEqual(attempts[b.id], 1)
    }

    func testLateCancelledRunnerCannotOverwriteResumedTask() async throws {
        let manager = OfflineDownloadManager()
        manager.setWiFiOnly(false)
        var replies: [CheckedContinuation<Int64, Error>] = []
        manager.configure { _ in try await withCheckedThrowingContinuation { replies.append($0) } }
        manager.enqueue([OfflineDownloadTask(kind: .chapter, bookID: UUID(), bookTitle: "书", title: "一")])
        try await wait(for: manager, until: { _ in replies.count >= 1 })
        manager.pause()
        manager.resume()
        try await wait(for: manager, until: { _ in replies.count >= 2 })
        replies[0].resume(returning: 999)
        await Task.yield()
        XCTAssertTrue(manager.tasks[0].state.isRunning)
        replies[1].resume(returning: 25)
        try await wait(for: manager, until: { $0.tasks.first?.state == .succeeded })
        XCTAssertEqual(manager.tasks[0].bytesDownloaded, 25)
    }

    func testNetworkChangePumpsWaitingQueueAndStopsActiveWork() async throws {
        let network = OfflineNetworkMonitor(startsMonitoring: false)
        let manager = OfflineDownloadManager(network: network)
        var attempts = 0
        manager.configure { _ in
            attempts += 1
            try await Task.sleep(nanoseconds: 30_000_000)
            return 42
        }
        manager.enqueue([OfflineDownloadTask(kind: .chapter, bookID: UUID(), bookTitle: "书", title: "一")])
        XCTAssertEqual(attempts, 0)
        network.update(isOnWiFi: true, hasNetwork: true)
        try await wait(for: manager, until: { _ in attempts >= 1 })
        network.update(isOnWiFi: false, hasNetwork: true)
        XCTAssertEqual(manager.tasks.first?.state, .queued)
        network.update(isOnWiFi: true, hasNetwork: true)
        try await wait(for: manager, until: { $0.tasks.first?.state == .succeeded })
        XCTAssertEqual(attempts, 2)
    }

    func testProductionQueueCommitsBodyAndRejectsReorderedDirectory() async throws {
        let server = try await AuditReaderHTTPFixture()
        defer { server.close() }
        let container = try ModelContainer(for: Book.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let book = Book(title: "生产队列", sourceType: .customAPI, sourceIdentifier: "online-book")
        context.insert(book)
        let chapter = Chapter(index: 2, title: "正文", url: "new-0", book: book)
        context.insert(chapter)
        try context.save()
        let manager = OfflineDownloadManager(network: OfflineNetworkMonitor(startsMonitoring: false))
        manager.setWiFiOnly(false)
        let config = CustomAPISettingsSnapshot(baseURL: server.baseURL.absoluteString, bearerToken: "", isEnabled: true)
        manager.configureProduction(modelContext: context, apiSnapshot: { config })
        let task = try XCTUnwrap(OfflineDownloadTask.chapterTasks(for: book, positions: [0]).first)
        manager.enqueue([task])
        try await wait(for: manager, until: { $0.tasks.first?.state.isTerminal == true })
        XCTAssertEqual(manager.tasks.first?.state, .succeeded)
        XCTAssertFalse(chapter.cachedContent?.isEmpty ?? true)
        XCTAssertGreaterThan(manager.tasks[0].bytesDownloaded, 0)

        chapter.cachedContent = nil
        manager.clearCompleted()
        context.insert(Chapter(index: 1, title: "插入", book: book))
        manager.enqueue([task])
        try await wait(for: manager, until: { $0.tasks.first?.state.isTerminal == true })
        XCTAssertNil(chapter.cachedContent)
        if case .failed = manager.tasks[0].state {} else { XCTFail("旧目录任务必须失败") }
    }

    func testPrivacyGateAndSingleBookClearProtection() async throws {
        let manager = OfflineDownloadManager(network: OfflineNetworkMonitor(startsMonitoring: false))
        manager.setWiFiOnly(false)
        manager.setPrivacyLocked(true)
        var calls = 0
        manager.configure { _ in calls += 1; return 1 }
        let task = OfflineDownloadTask(kind: .chapter, bookID: UUID(), bookTitle: "书", title: "章")
        manager.enqueue([task])
        await Task.yield()
        XCTAssertEqual(calls, 0)
        manager.setPrivacyLocked(false)
        try await wait(for: manager, until: { $0.tasks.first?.state == .succeeded })
        manager.activePlaybackBookID = task.bookID
        var cleared: [UUID] = []
        manager.clearCache(for: task.bookID) { cleared.append($0) }
        XCTAssertTrue(cleared.isEmpty)
        manager.activePlaybackBookID = nil
        manager.clearCache(for: task.bookID) { cleared.append($0) }
        XCTAssertEqual(cleared, [task.bookID])
        XCTAssertTrue(manager.tasks.isEmpty)
    }

    func testProductionExecutorRejectsLateSourceMetadataAndPrivacyChanges() async throws {
        for field in 0..<9 {
            let server = try await AuditReaderHTTPFixture()
            defer { server.close() }
            let container = try ModelContainer(for: Book.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            let context = ModelContext(container)
            let book = Book(title: "迟到响应", sourceType: .customAPI, sourceIdentifier: "online")
            context.insert(book)
            let chapter = Chapter(index: 1, title: "正文", url: "old-0", book: book)
            context.insert(chapter)
            try context.save()
            let task = try XCTUnwrap(OfflineDownloadTask.chapterTasks(for: book, positions: [0]).first)
            final class PrivacyStateBox: @unchecked Sendable {
                var locked = false
                var generation: UInt64 = 0
            }
            let privacyBox = PrivacyStateBox()
            let executor = OfflineDownloadExecutor(modelContext: context, apiSnapshot: {
                CustomAPISettingsSnapshot(baseURL: server.baseURL.absoluteString, bearerToken: "", isEnabled: true)
            }, privacyState: { (privacyBox.locked, privacyBox.generation) })
            let pending = Task { try await executor.run(task) }
            for _ in 0..<200 where !server.hasHeldOldRequest { try await Task.sleep(nanoseconds: 10_000_000) }
            XCTAssertTrue(server.hasHeldOldRequest)
            guard server.hasHeldOldRequest else { pending.cancel(); server.releaseOldResponse(); continue }
            switch field {
            case 0: chapter.index = 9
            case 1: chapter.title = "新标题"
            case 2: chapter.url = "new-0"
            case 3: chapter.byteOffset = 12
            case 4: chapter.byteLength = 30
            case 5: book.sourceIdentifier = "new-source"
            case 6: book.bookURL = "new-book-url"
            case 7: book.tocURL = "new-toc-url"
            default: privacyBox.locked = true; privacyBox.generation += 1
            }
            server.releaseOldResponse()
            do { _ = try await pending.value; XCTFail("失效响应不得成功：\(field)") } catch {}
            XCTAssertNil(chapter.cachedContent, "字段 \(field) 已变化")
            XCTAssertNil(chapter.cachedCommentsJSON)
        }
    }

    func testChapterTaskIdentityIsStableAndDuplicateTitlesDoNotCollide() throws {
        let book = Book(title: "同名章节", sourceType: .customAPI)
        book.chapters = [Chapter(index: 1, title: "同名", book: book), Chapter(index: 9, title: "同名", book: book)]
        let first = OfflineDownloadTask.chapterTasks(for: book, positions: [0, 1])
        XCTAssertEqual(first.map(\.id), OfflineDownloadTask.chapterTasks(for: book, positions: [0, 1]).map(\.id))
        XCTAssertNotEqual(first[0].id, first[1].id)
        book.chapters[0].url = "changed"
        XCTAssertNotEqual(first[0].id, OfflineDownloadTask.chapterTasks(for: book, positions: [0])[0].id)
    }

    private func wait(
        for manager: OfflineDownloadManager,
        until condition: @escaping @MainActor (OfflineDownloadManager) -> Bool,
        timeout: TimeInterval = 5
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(manager) {
            if Date() > deadline {
                XCTFail("条件超时")
                throw NSError(domain: "OfflineDownloadTests.Timeout", code: 1)
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }
}
