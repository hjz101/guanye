import Foundation
import XCTest
@testable import NovelReader

@MainActor
final class SiriAndMonthlyReportTests: XCTestCase {

    // MARK: - AppIntent routes

    func testOpenBookRouteCarriesTheUUID() {
        let id = UUID()
        let url = AppIntentRoute.openBook(id: id)
        XCTAssertEqual(url.scheme, "guanye")
        XCTAssertEqual(url.host, "open")
        XCTAssertEqual(URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "bookId" })?.value, id.uuidString)
    }

    func testAudioAndAppearanceRoutes() {
        let audio = AppIntentRoute.resumeAudio()
        XCTAssertEqual(audio.host, "audio")
        XCTAssertEqual(AppIntentRoute.appearanceIsDark(from: audio), nil)

        let dark = AppIntentRoute.toggleAppearance(isDark: true)
        let light = AppIntentRoute.toggleAppearance(isDark: false)
        XCTAssertEqual(AppIntentRoute.appearanceIsDark(from: dark), true)
        XCTAssertEqual(AppIntentRoute.appearanceIsDark(from: light), false)
        XCTAssertEqual(dark.host, "appearance")
    }

    func testMalformedAppearanceQueryIsRejected() throws {
        let missing = URL(string: "guanye://appearance")!
        let invalid = URL(string: "guanye://appearance?dark=maybe")!
        XCTAssertNil(AppIntentRoute.appearanceIsDark(from: missing))
        XCTAssertNil(AppIntentRoute.appearanceIsDark(from: invalid))
        let wrongHost = try XCTUnwrap(URL(string: "guanye://open?dark=1"))
        XCTAssertNil(AppIntentRoute.appearanceIsDark(from: wrongHost))
    }

    func testRecentBookBridgeStoresOnlyAnOpaqueUUID() {
        RecentBookBridge.clearForTesting()
        defer { RecentBookBridge.clearForTesting() }
        XCTAssertNil(RecentBookBridge.recentBookID)
        let id = UUID()
        RecentBookBridge.remember(id)
        XCTAssertEqual(RecentBookBridge.recentBookID, id)
        let stored = UserDefaults(suiteName: RecentBookBridge.suiteName)?
            .string(forKey: RecentBookBridge.recentBookIDKey)
        XCTAssertEqual(stored, id.uuidString)
    }

    // MARK: - Monthly report

    private func session(_ title: String, day: String, seconds: Int, kind: ReadingActivityKind? = nil) -> ReadingSessionSnapshot {
        ReadingSessionSnapshot(bookTitle: title, dayKey: day, durationSeconds: seconds, activityKind: kind)
    }

    func testMonthKeyUsesLocalCalendarAndIsZeroPadded() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let date = calendar.date(from: DateComponents(year: 2026, month: 1, day: 3))!
        XCTAssertEqual(MonthlyReportCalculator.monthKey(for: date, calendar: calendar), "2026-01")
    }

    func testReportAggregatesReadingListeningAndExcludesOtherMonths() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let sessions = [
            session("甲", day: "2026-01-01", seconds: 600, kind: .reading),
            session("甲", day: "2026-01-02", seconds: 300, kind: .listening),
            session("乙", day: "2026-01-02", seconds: 120, kind: .reading),
            session("丙", day: "2026-02-01", seconds: 9999, kind: .reading)
        ]
        let report = MonthlyReportCalculator.report(
            monthKey: "2026-01", sessions: sessions,
            noteContents: ["短", "这是本月最长的一段摘录，用来验证排序逻辑。", "  "],
            calendar: calendar
        )
        XCTAssertEqual(report.totalSeconds, 1020)
        XCTAssertEqual(report.readingSeconds, 720)
        XCTAssertEqual(report.listeningSeconds, 300)
        XCTAssertEqual(report.activeDays, 2)
        XCTAssertEqual(report.topBookTitles.first, "甲")
        XCTAssertEqual(report.excerptCount, 2)
        XCTAssertEqual(report.topExcerpt, "这是本月最长的一段摘录，用来验证排序逻辑。")
    }

    func testZeroRecordMonthProducesAnEmptyReport() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let report = MonthlyReportCalculator.report(
            monthKey: "2025-12", sessions: [], noteContents: [], calendar: calendar
        )
        XCTAssertTrue(report.isEmpty)
        XCTAssertEqual(report.totalMinutes, 0)
        XCTAssertEqual(report.streakDays, 0)
        XCTAssertTrue(report.topBookTitles.isEmpty)
        XCTAssertNil(report.topExcerpt)
    }

    func testFutureSessionsDoNotExtendTheStreak() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let now = calendar.date(from: DateComponents(year: 2026, month: 1, day: 10, hour: 12))!
        let sessions = [
            session("甲", day: "2026-01-08", seconds: 60),
            session("甲", day: "2026-01-11", seconds: 60) // future row
        ]
        let report = MonthlyReportCalculator.report(
            monthKey: "2026-01", sessions: sessions, noteContents: [], now: now, calendar: calendar
        )
        XCTAssertEqual(report.streakDays, 0, "1/10 与 1/9 都无记录时，1/8 不构成连续打卡")
        XCTAssertEqual(report.totalSeconds, 120, "未来行仍计入当月总量，只是不延长连续天数")

        let contiguous = MonthlyReportCalculator.report(
            monthKey: "2026-01",
            sessions: [
                session("甲", day: "2026-01-09", seconds: 60),
                session("甲", day: "2026-01-10", seconds: 60),
                session("甲", day: "2026-01-11", seconds: 60) // future, must not extend
            ],
            noteContents: [], now: now, calendar: calendar
        )
        XCTAssertEqual(contiguous.streakDays, 2, "今天+昨天连续，未来日期不能把连续天数算成 3")
    }
}
