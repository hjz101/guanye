import XCTest
import SwiftData
@testable import NovelReader

@MainActor final class ReadingGoalsTests: XCTestCase {
    func testSavedGoalHistoryUsesLastSaveOfDayAndDoesNotRewritePast() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = ReadingGoalStore(url: url)
        XCTAssertNil(store.goal(on: "2026-12-05"))
        try store.save(readingMinutes: 30, listeningMinutes: nil, dayKey: "2026-12-06")
        try store.save(readingMinutes: 45, listeningMinutes: 10, dayKey: "2026-12-06")
        try store.save(readingMinutes: nil, listeningMinutes: 20, dayKey: "2026-12-07")
        let reopened = ReadingGoalStore(url: url)
        XCTAssertNil(reopened.goal(on: "2026-12-05"))
        XCTAssertEqual(reopened.goal(on: "2026-12-06")?.readingSeconds, 2700)
        XCTAssertEqual(reopened.goal(on: "2026-12-06")?.listeningSeconds, 600)
        XCTAssertNil(reopened.goal(on: "2026-12-08")?.readingSeconds)
        XCTAssertEqual(reopened.goal(on: "2026-12-08")?.listeningSeconds, 1200)
        XCTAssertThrowsError(try store.save(readingMinutes: 7, listeningMinutes: 30, dayKey: "2026-12-08"))
        XCTAssertThrowsError(try store.save(readingMinutes: 0, listeningMinutes: 245, dayKey: "2026-12-08"))
    }

    func testSecondsAggregateBeforeRoundingAndUnknownNeverCompletesTypedGoal() throws {
        let sessions = [
            ReadingSessionSnapshot(bookTitle: "同书", dayKey: "2024-02-29", durationSeconds: 149, activityKind: .reading),
            ReadingSessionSnapshot(bookTitle: "同书", dayKey: "2024-02-29", durationSeconds: 151, activityKind: .reading),
            ReadingSessionSnapshot(bookTitle: "同书", dayKey: "2024-02-29", durationSeconds: 299, activityKind: .listening),
            ReadingSessionSnapshot(bookTitle: "旧历史", dayKey: "2024-02-29", durationSeconds: 4000),
        ]
        let day = ReadingGoalCalculator.day("2024-02-29", sessions: sessions, goal: DailyReadingGoal(dayKey: "2024-02-01", readingSeconds: 300, listeningSeconds: 300), today: "2024-02-29")
        XCTAssertEqual(day.readingSeconds, 300)
        XCTAssertEqual(day.listeningSeconds, 299)
        XCTAssertEqual(day.unknownSeconds, 4000)
        XCTAssertEqual(day.readingStatus, .achieved)
        XCTAssertEqual(day.listeningStatus, .incomplete)
        XCTAssertEqual(day.bookTitles, ["同书", "旧历史"])
        let off = ReadingGoalCalculator.day("2024-02-29", sessions: sessions, goal: DailyReadingGoal(dayKey: "2024-02-01", readingSeconds: nil, listeningSeconds: nil), today: "2024-02-29")
        XCTAssertEqual(off.readingStatus, .disabled)
        XCTAssertEqual(ReadingGoalCalculator.day("2024-03-01", sessions: sessions, goal: nil, today: "2024-02-29").readingStatus, .future)
        XCTAssertEqual(ReadingGoalCalculator.day("2024-02-28", sessions: sessions, goal: nil, today: "2024-02-29").readingStatus, .notConfigured)
    }

    func testMonthCalendarIncludesLeapDayAndStoredDayKeyIsNeverRecomputedFromRecordedAt() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let days = ReadingGoalCalculator.dayKeys(year: 2024, month: 2, calendar: calendar)
        XCTAssertEqual(days.count, 29)
        XCTAssertEqual(days.last, "2024-02-29")
        XCTAssertEqual(ReadingGoalCalculator.dayKeys(year: 2025, month: 2, calendar: calendar).count, 28)
        XCTAssertEqual(ReadingGoalCalculator.dayKeys(year: 2026, month: 12, calendar: calendar).count, 31)
        let session = ReadingSession(bookID: UUID(), bookTitle: "保留本地日期", dayKey: "2024-02-29", durationSeconds: 80, recordedAt: Date(timeIntervalSince1970: 0), activityKind: .listening)
        XCTAssertEqual(session.snapshot.dayKey, "2024-02-29")
        XCTAssertEqual(session.snapshot.activityKind, .listening)
    }

    func testGoalStoreWriteFailureKeepsPreviousInMemoryHistory() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ReadingGoalStore(url: directory)
        XCTAssertThrowsError(try store.save(readingMinutes: 30, listeningMinutes: 30, dayKey: "2026-12-06"))
        XCTAssertNil(store.goal(on: "2026-12-06"))
    }
}
