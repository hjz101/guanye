import Foundation
import SwiftData

@Model
final class ReadingSession {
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
        ReadingSessionSnapshot(bookTitle: bookTitle, dayKey: dayKey, durationSeconds: durationSeconds, activityKind: activityKind)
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
    let bookTitle: String
    let dayKey: String
    let durationSeconds: Int
    var activityKind: ReadingActivityKind? = nil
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
}
