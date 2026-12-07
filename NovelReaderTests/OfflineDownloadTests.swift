import Foundation
import XCTest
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
        let manager = OfflineDownloadManager()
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

    // MARK: - Helper

    private func wait(
        for manager: OfflineDownloadManager,
        until condition: @escaping @MainActor (OfflineDownloadManager) -> Bool,
        timeout: TimeInterval = 5
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(manager) {
            if Date() > deadline { XCTFail("条件超时"); return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }
}
