import Foundation
import XCTest
@testable import NovelReader

final class ReadingStatsTests: XCTestCase {
    func testStreakAndSevenDayAggregation() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!

        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 9))!
        let d0 = ReadingStatsCalculator.dayKey(for: now, calendar: calendar)
        let d1 = ReadingStatsCalculator.dayKey(for: calendar.date(byAdding: .day, value: -1, to: now)!, calendar: calendar)
        let d2 = ReadingStatsCalculator.dayKey(for: calendar.date(byAdding: .day, value: -2, to: now)!, calendar: calendar)
        let d4 = ReadingStatsCalculator.dayKey(for: calendar.date(byAdding: .day, value: -4, to: now)!, calendar: calendar)

        let sessions = [
            ReadingSessionSnapshot(bookTitle: "长安夜行录", dayKey: d0, durationSeconds: 900),
            ReadingSessionSnapshot(bookTitle: "长安夜行录", dayKey: d1, durationSeconds: 1800),
            ReadingSessionSnapshot(bookTitle: "星环守望者", dayKey: d2, durationSeconds: 600),
            ReadingSessionSnapshot(bookTitle: "星环守望者", dayKey: d4, durationSeconds: 1200)
        ]

        XCTAssertEqual(ReadingStatsCalculator.todayMinutes(sessions: sessions, now: now, calendar: calendar), 15)
        XCTAssertEqual(ReadingStatsCalculator.totalMinutes(sessions: sessions), 75)
        XCTAssertEqual(ReadingStatsCalculator.streakDays(sessions: sessions, now: now, calendar: calendar), 3)

        let week = ReadingStatsCalculator.last7Days(sessions: sessions, now: now, calendar: calendar)
        XCTAssertEqual(week.count, 7)
        XCTAssertEqual(week.last?.shortLabel, "今")
        XCTAssertEqual(week.last?.minutes, 15)

        let top = ReadingStatsCalculator.topBooks(sessions: sessions)
        XCTAssertEqual(top.first?.bookTitle, "长安夜行录")
        XCTAssertEqual(top.first?.minutes, 45)
    }
    func testReadingSessionDayKeyFollowsStartAcrossMidnight() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let start = calendar.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 23, minute: 40))!
        let end = start.addingTimeInterval(40 * 60)
        let session = ReadingSession(
            bookID: UUID(), bookTitle: "夜读", durationSeconds: 40 * 60,
            recordedAt: end, startedAt: start
        )
        XCTAssertEqual(session.dayKey, ReadingStatsCalculator.dayKey(for: start, calendar: calendar))
        XCTAssertEqual(session.startedAt, start)
    }
}
