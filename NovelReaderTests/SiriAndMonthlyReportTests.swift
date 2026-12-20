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

    func testMonthlyReportRichMetricsTitleCleaningAndPreviousMonthDelta() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let lateNight = calendar.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 22, minute: 30))!
        let bookA = UUID()
        let bookB = UUID()
        let sessions = [
            ReadingSessionSnapshot(bookID: bookA, bookTitle: "绍宋|起点穿越历史霸榜作品|VIP免费多人有声", dayKey: "2026-12-15", durationSeconds: 1800, startedAt: lateNight, activityKind: .listening),
            ReadingSessionSnapshot(bookID: bookB, bookTitle: "绍宋", dayKey: "2026-12-16", durationSeconds: 2400, startedAt: lateNight, activityKind: .reading),
            ReadingSessionSnapshot(bookID: nil, bookTitle: "母上攻略 (1_1_7_8全) + (8_1_28_7续)", dayKey: "2026-12-16", durationSeconds: 600, startedAt: lateNight, activityKind: .reading),
            ReadingSessionSnapshot(bookID: bookB, bookTitle: "绍宋", dayKey: "2026-11-20", durationSeconds: 2400, startedAt: nil, activityKind: .reading)
        ]

        let report = MonthlyReportCalculator.report(
            monthKey: "2026-12",
            sessions: sessions,
            noteContents: [],
            now: lateNight,
            calendar: calendar
        )

        XCTAssertEqual(report.daysInMonth, 31)
        XCTAssertEqual(report.calendarDays.count, 31)
        XCTAssertEqual(report.weekdayRhythm.count, 7)
        XCTAssertEqual(report.peakHour, 22)
        XCTAssertEqual(report.suggestedSealText, "夜读")
        XCTAssertEqual(report.previousMonthSeconds, 2400)
        XCTAssertEqual(report.monthOverMonthDeltaPercent, 100)
        XCTAssertEqual(report.topBooks.count, 3)
        XCTAssertEqual(report.topBooks[0].displayTitle, "绍宋")
        XCTAssertEqual(report.topBooks[1].displayTitle, "绍宋（有声）")
        XCTAssertEqual(report.topBooks[2].displayTitle, "母上攻略")

        let months = MonthlyReportCalculator.availableMonthKeys(sessions: sessions, now: lateNight, calendar: calendar)
        XCTAssertEqual(months, ["2026-12", "2026-11"])
    }

    func testMonthlyReportTemplateStoreImportExportAndHTMLPrivacySanitization() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("MonthlyReportTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let suiteName = "guanye.test.monthlyReport.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = MonthlyReportTemplateStore(storageDirectory: tempDir, userDefaults: defaults)
        XCTAssertEqual(store.builtInStarterHTMLTemplates.count, 2)
        XCTAssertTrue(MonthlyReportTemplateStore.aiPromptGuideMarkdown.contains("guanye.monthlyReportTemplate.v1"))
        XCTAssertTrue(MonthlyReportTemplateStore.aiPromptGuideMarkdown.contains("{{calendarSVG}}"))

        let sampleJSON = """
        {
          "format": "guanye.monthlyReportTemplate.v1",
          "name": "测试报刊模板",
          "tagline": "单元测试",
          "htmlTemplate": "<div onclick=\\"alert(1)\\"><script>evil()</script><h1>{{displayYearMonth}}</h1><span>{{totalMinutes}}</span>{{topBooksHTML}}<img src=\\"{{topBook1Cover}}\\"></div>",
          "cssTemplate": "@import url('https://evil.example/a.css'); body { background: url('https://evil.example/bg.png'); color: var(--ink); }"
        }
        """
        let rawData = Data(sampleJSON.utf8)
        let parsedAny = try JSONSerialization.jsonObject(with: rawData)
        XCTAssertTrue(MonthlyReportTemplateImportParser.looksLikeMonthlyReportTemplateJSON(parsedAny))

        let bookDetailAny = try JSONSerialization.jsonObject(with: Data(#"{"format":"guanye.bookDetailTemplate.v1","layoutStyle":"bento","htmlTemplate":"<div>{{title}}</div>"}"#.utf8))
        XCTAssertFalse(MonthlyReportTemplateImportParser.looksLikeMonthlyReportTemplateJSON(bookDetailAny))

        let imported = try store.importTemplates(from: rawData, selectFirst: true)
        XCTAssertEqual(imported.count, 1)
        XCTAssertEqual(store.activeCustomTemplate()?.name, "测试报刊模板")

        let exportedData = try store.exportJSONData(for: imported[0])
        let reimported = try MonthlyReportTemplateImportParser.parse(from: exportedData)
        XCTAssertEqual(reimported.first?.name, "测试报刊模板")

        let report = MonthlyReportCalculator.report(
            monthKey: "2026-12",
            sessions: [session("机密书名", day: "2026-12-10", seconds: 600, kind: .reading)],
            noteContents: []
        )
        var prefs = MonthlyReportPreferences()
        prefs.hideBookList = true
        let tokens = MonthlyReportHTMLBuilder.ThemeTokens(
            isDark: false, bgHex: "#F6F1E6", surfaceHex: "#FFFFFF", elevatedHex: "#EFECE4",
            inkHex: "#222222", inkSecondaryHex: "#555555", inkMutedHex: "#888888",
            accentHex: "#B84733", accentSecondaryHex: "#0D9488", borderHex: "#DDDDDD"
        )
        let doc = MonthlyReportHTMLBuilder.buildDocument(
            template: imported[0],
            report: report,
            preferences: prefs,
            tokens: tokens,
            coverDataByBookKey: [report.topBooks[0].id: "data:image/jpeg;base64,AAAA"]
        )
        XCTAssertFalse(doc.contains("<script>"))
        XCTAssertFalse(doc.contains("onclick="))
        XCTAssertFalse(doc.contains("https://evil.example"))
        XCTAssertTrue(doc.contains("2026年12月"))
        XCTAssertTrue(doc.contains("10"))
        XCTAssertFalse(doc.contains("机密书名"), "开启隐私模式时自定义模板也不能泄露书名")
        XCTAssertFalse(doc.contains("data:image/jpeg;base64,AAAA"), "开启隐私模式时自定义模板也不能泄露封面")
    }
}
