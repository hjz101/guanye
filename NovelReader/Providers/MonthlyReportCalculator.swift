import Foundation

/// Aggregated data for the monthly "书房月报" card.
struct MonthlyReadingReport: Equatable, Sendable {
    let monthKey: String
    let totalSeconds: Int
    let readingSeconds: Int
    let listeningSeconds: Int
    let activeDays: Int
    let streakDays: Int
    let topBookTitles: [String]
    let excerptCount: Int
    let topExcerpt: String?

    var totalMinutes: Int { totalSeconds / 60 }

    var isEmpty: Bool { totalSeconds == 0 && excerptCount == 0 }
}

/// Pure monthly aggregation. Reuses `ReadingStatsCalculator` for streak and top books so the
/// month card cannot disagree with the existing stats screen.
enum MonthlyReportCalculator {
    /// `yyyy-MM` key in the given calendar.
    static func monthKey(for date: Date, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM"
        return formatter.string(from: date)
    }

    static func report(
        monthKey: String,
        sessions: [ReadingSessionSnapshot],
        noteContents: [String],
        now: Date = .now,
        calendar: Calendar = .current
    ) -> MonthlyReadingReport {
        let inMonth = sessions.filter { String($0.dayKey.prefix(7)) == monthKey }
        let total = inMonth.reduce(0) { $0 + $1.durationSeconds }
        let reading = inMonth.filter { $0.activityKind != .listening }.reduce(0) { $0 + $1.durationSeconds }
        let listening = inMonth.filter { $0.activityKind == .listening }.reduce(0) { $0 + $1.durationSeconds }
        let days = Set(inMonth.map(\.dayKey))
        // Only sessions on/before `now` count toward a streak; future rows (imported data) don't.
        let upToNow = inMonth.filter { session in
            guard let date = Self.date(fromDayKey: session.dayKey, calendar: calendar) else { return true }
            return date <= now
        }
        let streak = ReadingStatsCalculator.streakDays(sessions: upToNow, now: now, calendar: calendar)
        let topBooks = ReadingStatsCalculator.topBooks(sessions: inMonth).map(\.bookTitle)

        let excerpts = noteContents.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return MonthlyReadingReport(
            monthKey: monthKey,
            totalSeconds: total,
            readingSeconds: reading,
            listeningSeconds: listening,
            activeDays: days.count,
            streakDays: streak,
            topBookTitles: Array(topBooks.prefix(3)),
            excerptCount: excerpts.count,
            topExcerpt: excerpts.max { $0.count < $1.count }
        )
    }

    private static func date(fromDayKey key: String, calendar: Calendar) -> Date? {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: key)
    }
}
