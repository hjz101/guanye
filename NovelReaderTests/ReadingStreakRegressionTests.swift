import Foundation
import XCTest
@testable import NovelReader

@MainActor
final class ReadingStreakRegressionTests: XCTestCase {
    func testDailyStreakAccumulatesSeparateReadingWindows() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 12))!
        let day = ReadingStatsCalculator.dayKey(for: now, calendar: calendar)
        let sessions = [20, 20, 20].map { ReadingSessionSnapshot(bookTitle: "分段阅读", dayKey: day, durationSeconds: $0) }
        XCTAssertEqual(ReadingStatsCalculator.todayMinutes(sessions: sessions, now: now, calendar: calendar), 1)
        XCTAssertEqual(ReadingStatsCalculator.streakDays(sessions: sessions, now: now, calendar: calendar), 1, "同日累计一分钟应计入一天连续打卡，不能要求单条记录达到30秒")
    }
}
