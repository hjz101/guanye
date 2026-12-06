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
    /// Session start is the authoritative duration window; `dayKey` follows it so reading
    /// across midnight is credited to the day the session began.
    var startedAt: Date?

    init(
        id: UUID = UUID(),
        bookID: UUID,
        bookTitle: String,
        dayKey: String? = nil,
        durationSeconds: Int,
        recordedAt: Date = .now,
        startedAt: Date? = nil
    ) {
        self.id = id
        self.bookID = bookID
        self.bookTitle = bookTitle
        let anchor = startedAt ?? recordedAt
        self.dayKey = dayKey ?? ReadingStatsCalculator.dayKey(for: anchor)
        self.durationSeconds = durationSeconds
        self.recordedAt = recordedAt
        self.startedAt = anchor
    }
}

struct ReadingSessionSnapshot: Sendable {
    let bookTitle: String
    let dayKey: String
    let durationSeconds: Int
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
        let activeDays = Set(sessions.filter { $0.durationSeconds >= 30 }.map(\.dayKey))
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
