import Foundation
import SwiftData

@Model
final class ReadingSession {
    #Index<ReadingSession>([\.recordedAt], [\.dayKey], [\.bookID])

    @Attribute(.unique) var id: UUID
    var bookID: UUID
    var bookTitle: String
    /// Local calendar day string `yyyy-MM-dd` for fast daily aggregation & streak computation.
    var dayKey: String
    var durationSeconds: Int
    var recordedAt: Date
    /// Start of this day's portion of an interval. Cross-midnight windows are split
    /// by ReadingIntervalRecorder before insertion.
    var startedAt: Date?
    /// Nil retains legacy unclassified history; never infer this from book media.
    var activityKindRaw: String?
    var activityKind: ReadingActivityKind? {
        get { activityKindRaw.flatMap(ReadingActivityKind.init(rawValue:)) }
        set { activityKindRaw = newValue?.rawValue }
    }
    var snapshot: ReadingSessionSnapshot {
        ReadingSessionSnapshot(
            bookID: bookID,
            bookTitle: bookTitle,
            dayKey: dayKey,
            durationSeconds: durationSeconds,
            startedAt: startedAt ?? recordedAt,
            activityKind: activityKind
        )
    }

    init(
        id: UUID = UUID(),
        bookID: UUID,
        bookTitle: String,
        dayKey: String? = nil,
        durationSeconds: Int,
        recordedAt: Date = .now,
        startedAt: Date? = nil,
        activityKind: ReadingActivityKind? = nil
    ) {
        self.id = id
        self.bookID = bookID
        self.bookTitle = bookTitle
        let anchor = startedAt ?? recordedAt
        self.dayKey = dayKey ?? ReadingStatsCalculator.dayKey(for: anchor)
        self.durationSeconds = durationSeconds
        self.recordedAt = recordedAt
        self.startedAt = anchor
        self.activityKindRaw = activityKind?.rawValue
    }
}

struct RecordedReadingInterval: Sendable {
    let bookID: UUID
    let bookTitle: String
    let startedAt: Date
    let dayKey: String
    let durationSeconds: Int
}

/// Captures book ownership when output begins. Suspending excludes synthesis/network
/// gaps while preserving the threshold across successive short spoken paragraphs.
struct ReadingIntervalRecorder {
    private struct Window {
        let bookID: UUID
        let bookTitle: String
        let start: Date
        let end: Date
    }
    private var active: (bookID: UUID, bookTitle: String, start: Date)?
    private var completed: [Window] = []

    mutating func begin(bookID: UUID, bookTitle: String, at date: Date) {
        guard active == nil, completed.first.map({ $0.bookID == bookID }) ?? true else { return }
        active = (bookID, bookTitle, date)
    }

    mutating func suspend(at date: Date) {
        guard let window = active else { return }
        active = nil
        if date > window.start {
            completed.append(Window(bookID: window.bookID, bookTitle: window.bookTitle, start: window.start, end: date))
        }
    }

    mutating func finish(at date: Date, minimumSeconds: Int, calendar: Calendar = .current) -> [RecordedReadingInterval] {
        suspend(at: date)
        let windows = completed
        completed = []
        let total = windows.reduce(0.0) { $0 + $1.end.timeIntervalSince($1.start) }
        guard total >= Double(minimumSeconds) else { return [] }
        var remaining = min(total, 6 * 3600)
        var elapsed = 0.0
        var allocated = 0
        var result: [RecordedReadingInterval] = []
        for window in windows where remaining > 0 {
            let seconds = min(remaining, window.end.timeIntervalSince(window.start))
            let end = window.start.addingTimeInterval(seconds)
            var cursor = window.start
            while cursor < end {
                let midnight = calendar.dateInterval(of: .day, for: cursor)?.end ?? end
                let segmentEnd = min(end, midnight)
                guard segmentEnd > cursor else { break }
                elapsed += segmentEnd.timeIntervalSince(cursor)
                let cumulative = Int(min(elapsed, 6 * 3600))
                let duration = cumulative - allocated
                if duration > 0 {
                    result.append(RecordedReadingInterval(bookID: window.bookID, bookTitle: window.bookTitle,
                        startedAt: cursor, dayKey: ReadingStatsCalculator.dayKey(for: cursor, calendar: calendar),
                        durationSeconds: duration))
                }
                allocated = cumulative
                cursor = segmentEnd
            }
            remaining -= seconds
        }
        return result
    }
}

struct ReadingSessionSnapshot: Sendable {
    var bookID: UUID? = nil
    let bookTitle: String
    let dayKey: String
    let durationSeconds: Int
    var startedAt: Date? = nil
    var activityKind: ReadingActivityKind? = nil
}

struct CalendarHeatmapDay: Identifiable, Sendable, Equatable {
    var id: String { dayKey }
    let dayKey: String
    let date: Date
    let minutes: Int
    /// Intensity level 0 (none) through 4 (deepest).
    let level: Int
}

struct TimeSlotHeatmapCell: Identifiable, Sendable, Equatable {
    var id: String { "\(weekdayIndex)-\(slotIndex)" }
    let weekdayIndex: Int // 0 = Mon ... 6 = Sun
    let slotIndex: Int    // 0 = 00-04 ... 5 = 20-24
    let minutes: Int
    let level: Int
}

struct MediaReadingShare: Identifiable, Sendable, Equatable {
    var id: BookMediaCategory { category }
    let category: BookMediaCategory
    let minutes: Int
    let share: Double
}

struct WeeklyStreakBand: Identifiable, Sendable, Equatable {
    var id: String { weekStartKey }
    let weekStartKey: String
    let label: String
    let totalMinutes: Int
    let activeDays: Int
    let level: Int
}

struct DailyReadingPoint: Identifiable, Sendable {
    var id: String { dayKey }
    let dayKey: String
    let shortLabel: String
    let minutes: Int
}

struct BookReadingRank: Identifiable, Sendable {
    var id: String { bookTitle }
    let bookTitle: String
    let minutes: Int
}

enum ReadingStatsCalculator {
    static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 2026, comps.month ?? 1, comps.day ?? 1)
    }

    static func todayMinutes(sessions: [ReadingSessionSnapshot], now: Date = .now, calendar: Calendar = .current) -> Int {
        let today = dayKey(for: now, calendar: calendar)
        let seconds = sessions.filter { $0.dayKey == today }.reduce(0) { $0 + $1.durationSeconds }
        return seconds / 60
    }

    static func totalMinutes(sessions: [ReadingSessionSnapshot]) -> Int {
        sessions.reduce(0) { $0 + $1.durationSeconds } / 60
    }

    static func streakDays(sessions: [ReadingSessionSnapshot], now: Date = .now, calendar: Calendar = .current) -> Int {
        // 打卡按「当天累计」判定：一天里分几次读，合计满 30 秒就算这一天读过，
        // 与「今日阅读」的统计口径一致。按单条记录筛选会让 20+20+20 秒既显示读了 1 分钟又不算打卡。
        var secondsByDay: [String: Int] = [:]
        for session in sessions {
            secondsByDay[session.dayKey, default: 0] += session.durationSeconds
        }
        let activeDays = Set(secondsByDay.filter { $0.value >= 30 }.keys)
        guard !activeDays.isEmpty else { return 0 }

        var cursorDate = calendar.startOfDay(for: now)
        // If nothing read yet today, allow streak anchored at yesterday
        if !activeDays.contains(dayKey(for: cursorDate, calendar: calendar)) {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: cursorDate),
                  activeDays.contains(dayKey(for: yesterday, calendar: calendar)) else {
                return 0
            }
            cursorDate = yesterday
        }

        var streak = 0
        while activeDays.contains(dayKey(for: cursorDate, calendar: calendar)) {
            streak += 1
            guard let prev = calendar.date(byAdding: .day, value: -1, to: cursorDate) else { break }
            cursorDate = prev
        }
        return streak
    }

    static func last7Days(sessions: [ReadingSessionSnapshot], now: Date = .now, calendar: Calendar = .current) -> [DailyReadingPoint] {
        var secondsByDay: [String: Int] = [:]
        for s in sessions {
            secondsByDay[s.dayKey, default: 0] += s.durationSeconds
        }

        let startOfToday = calendar.startOfDay(for: now)
        let weekdaySymbols = ["日", "一", "二", "三", "四", "五", "六"]

        return (0..<7).reversed().compactMap { offset -> DailyReadingPoint? in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: startOfToday) else { return nil }
            let key = dayKey(for: date, calendar: calendar)
            let weekday = calendar.component(.weekday, from: date) - 1
            let label = offset == 0 ? "今" : weekdaySymbols[max(0, min(6, weekday))]
            let mins = (secondsByDay[key] ?? 0) / 60
            return DailyReadingPoint(dayKey: key, shortLabel: label, minutes: mins)
        }
    }

    static func topBooks(sessions: [ReadingSessionSnapshot]) -> [BookReadingRank] {
        var byTitle: [String: Int] = [:]
        for s in sessions {
            byTitle[s.bookTitle, default: 0] += s.durationSeconds
        }
        return byTitle
            .map { BookReadingRank(bookTitle: $0.key, minutes: max(1, $0.value / 60)) }
            .sorted { $0.minutes > $1.minutes }
    }

    static func longestStreakDays(sessions: [ReadingSessionSnapshot], calendar: Calendar = .current) -> Int {
        var secondsByDay: [String: Int] = [:]
        for s in sessions {
            secondsByDay[s.dayKey, default: 0] += s.durationSeconds
        }
        let sortedDays = secondsByDay
            .filter { $0.value >= 30 }
            .keys
            .sorted()
        guard !sortedDays.isEmpty else { return 0 }

        var best = 1
        var run = 1
        var prevDate = parseDayKey(sortedDays[0], calendar: calendar)

        for key in sortedDays.dropFirst() {
            guard let date = parseDayKey(key, calendar: calendar), let prev = prevDate else {
                prevDate = parseDayKey(key, calendar: calendar)
                run = 1
                continue
            }
            let diff = calendar.dateComponents([.day], from: prev, to: date).day ?? 0
            if diff == 1 {
                run += 1
                best = max(best, run)
            } else if diff > 1 {
                run = 1
            }
            prevDate = date
        }
        return best
    }

    /// Builds a Monday-first calendar grid spanning `weeks` weeks ending on the week containing `now`.
    static func calendarHeatmap(
        sessions: [ReadingSessionSnapshot],
        weeks: Int = 15,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> [CalendarHeatmapDay] {
        var secondsByDay: [String: Int] = [:]
        for s in sessions {
            secondsByDay[s.dayKey, default: 0] += s.durationSeconds
        }
        let todayStart = calendar.startOfDay(for: now)
        let weekdayFromMon = (calendar.component(.weekday, from: todayStart) + 5) % 7 // 0=Mon..6=Sun
        guard let currentMonday = calendar.date(byAdding: .day, value: -weekdayFromMon, to: todayStart),
              let gridStart = calendar.date(byAdding: .day, value: -(max(1, weeks) - 1) * 7, to: currentMonday) else {
            return []
        }

        let totalDays = max(1, weeks) * 7
        return (0..<totalDays).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: gridStart) else { return nil }
            let key = dayKey(for: date, calendar: calendar)
            let mins = (secondsByDay[key] ?? 0) / 60
            let level: Int
            if mins <= 0 { level = 0 }
            else if mins < 15 { level = 1 }
            else if mins < 30 { level = 2 }
            else if mins < 60 { level = 3 }
            else { level = 4 }
            return CalendarHeatmapDay(dayKey: key, date: date, minutes: mins, level: level)
        }
    }

    /// Computes a 7 (Mon-Sun) × 6 (4-hour blocks) heatmap of reading time-of-day density.
    static func weekdayHourHeatmap(
        sessions: [ReadingSessionSnapshot],
        calendar: Calendar = .current
    ) -> [TimeSlotHeatmapCell] {
        var gridSeconds = Array(repeating: Array(repeating: 0, count: 6), count: 7)

        for s in sessions {
            let anchorDate: Date? = s.startedAt ?? parseDayKey(s.dayKey, calendar: calendar)
            guard let anchorDate else { continue }
            let weekdayIdx = (calendar.component(.weekday, from: anchorDate) + 5) % 7
            let hour = s.startedAt != nil ? calendar.component(.hour, from: anchorDate) : 20
            let slotIdx = min(max(hour / 4, 0), 5)
            gridSeconds[weekdayIdx][slotIdx] += s.durationSeconds
        }

        let maxMins = max(1, gridSeconds.flatMap { $0 }.map { $0 / 60 }.max() ?? 1)
        var cells: [TimeSlotHeatmapCell] = []
        cells.reserveCapacity(42)
        for wd in 0..<7 {
            for slot in 0..<6 {
                let mins = gridSeconds[wd][slot] / 60
                let level: Int
                if mins <= 0 {
                    level = 0
                } else {
                    let ratio = Double(mins) / Double(maxMins)
                    if ratio < 0.25 { level = 1 }
                    else if ratio < 0.5 { level = 2 }
                    else if ratio < 0.75 { level = 3 }
                    else { level = 4 }
                }
                cells.append(TimeSlotHeatmapCell(weekdayIndex: wd, slotIndex: slot, minutes: mins, level: level))
            }
        }
        return cells
    }

    /// Breaks reading & listening time down across Novel / Manga / Video / Audio.
    @MainActor
    static func mediaBreakdown(sessions: [ReadingSessionSnapshot], books: [Book]) -> [MediaReadingShare] {
        var categoryByBookID: [UUID: BookMediaCategory] = [:]
        var categoryByTitle: [String: BookMediaCategory] = [:]
        for book in books {
            let cat = book.resolvedMediaCategory
            categoryByBookID[book.id] = cat
            categoryByTitle[book.title] = cat
        }

        var secondsByCategory: [BookMediaCategory: Int] = [:]
        for s in sessions {
            let cat: BookMediaCategory
            if s.activityKind == .listening {
                cat = .audio
            } else if let bid = s.bookID, let mapped = categoryByBookID[bid] {
                cat = mapped
            } else if let mapped = categoryByTitle[s.bookTitle] {
                cat = mapped
            } else {
                cat = .novel
            }
            secondsByCategory[cat, default: 0] += s.durationSeconds
        }

        let totalSeconds = max(1, secondsByCategory.values.reduce(0, +))
        let order: [BookMediaCategory] = [.novel, .manga, .audio, .video]
        return order.map { cat in
            let secs = secondsByCategory[cat] ?? 0
            return MediaReadingShare(
                category: cat,
                minutes: secs / 60,
                share: Double(secs) / Double(totalSeconds)
            )
        }
    }

    /// Computes weekly streak & duration bands for the most recent `weeks` weeks.
    static func weeklyTrendHeatmap(
        sessions: [ReadingSessionSnapshot],
        weeks: Int = 8,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> [WeeklyStreakBand] {
        var secondsByDay: [String: Int] = [:]
        for s in sessions {
            secondsByDay[s.dayKey, default: 0] += s.durationSeconds
        }
        let todayStart = calendar.startOfDay(for: now)
        let weekdayFromMon = (calendar.component(.weekday, from: todayStart) + 5) % 7
        guard let currentMonday = calendar.date(byAdding: .day, value: -weekdayFromMon, to: todayStart) else {
            return []
        }

        let count = max(1, weeks)
        var bands: [WeeklyStreakBand] = []
        var rawTotals: [(String, String, Int, Int)] = []
        var maxWeekMins = 1

        for idx in (0..<count).reversed() {
            guard let weekMon = calendar.date(byAdding: .day, value: -idx * 7, to: currentMonday) else { continue }
            var totalSec = 0
            var active = 0
            for d in 0..<7 {
                guard let day = calendar.date(byAdding: .day, value: d, to: weekMon) else { continue }
                let sec = secondsByDay[dayKey(for: day, calendar: calendar)] ?? 0
                totalSec += sec
                if sec >= 30 { active += 1 }
            }
            let mins = totalSec / 60
            maxWeekMins = max(maxWeekMins, mins)
            let comps = calendar.dateComponents([.month, .day], from: weekMon)
            let label = idx == 0 ? "本周" : "\(comps.month ?? 1)/\(comps.day ?? 1)"
            rawTotals.append((dayKey(for: weekMon, calendar: calendar), label, mins, active))
        }

        for (key, label, mins, active) in rawTotals {
            let level: Int
            if mins <= 0 {
                level = 0
            } else {
                let ratio = Double(mins) / Double(maxWeekMins)
                if ratio < 0.25 { level = 1 }
                else if ratio < 0.5 { level = 2 }
                else if ratio < 0.75 { level = 3 }
                else { level = 4 }
            }
            bands.append(WeeklyStreakBand(weekStartKey: key, label: label, totalMinutes: mins, activeDays: active, level: level))
        }
        return bands
    }

    /// Zero-allocation parser for `"yyyy-MM-dd"` day keys, avoiding repeated `DateFormatter` instantiation.
    private static func parseDayKey(_ key: String, calendar: Calendar) -> Date? {
        let parts = key.split(separator: "-")
        guard parts.count == 3,
              let y = Int(parts[0]),
              let m = Int(parts[1]),
              let d = Int(parts[2]) else { return nil }
        return calendar.date(from: DateComponents(year: y, month: m, day: d))
    }
}
