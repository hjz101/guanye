import Foundation

/// Aggregated data for the monthly "书房月报" workshop and custom HTML templates.
struct MonthlyReadingReport: Equatable, Sendable {
    struct TopBookEntry: Identifiable, Equatable, Sendable {
        let id: String
        let bookID: UUID?
        let rawTitle: String
        let displayTitle: String
        let seconds: Int
        let isAudiobook: Bool
        let shareOfTop: Double

        var minutes: Int { max(1, seconds / 60) }
    }

    struct DayActivity: Identifiable, Equatable, Sendable {
        var id: String { dayKey }
        let day: Int
        let dayKey: String
        /// 1 = Monday ... 7 = Sunday
        let weekday: Int
        let minutes: Int
        /// 0 = inactive, 1...4 = intensity tier
        let level: Int
        let dominantListening: Bool
    }

    struct WeekdayRhythm: Identifiable, Equatable, Sendable {
        var id: Int { weekday }
        /// 1 = Monday ... 7 = Sunday
        let weekday: Int
        let label: String
        let minutes: Int
        let share: Double
        let isPeak: Bool
    }

    let monthKey: String
    let year: Int
    let month: Int
    let daysInMonth: Int
    /// 0 = Monday ... 6 = Sunday (leading blank cells before day 1 in a Mon-Sun grid)
    let firstWeekdayMondayBased: Int
    let totalSeconds: Int
    let readingSeconds: Int
    let listeningSeconds: Int
    let previousMonthSeconds: Int?
    let activeDays: Int
    let streakDays: Int
    let distinctBooksCount: Int
    let peakHour: Int?
    let topBookTitles: [String]
    let topBooks: [TopBookEntry]
    let calendarDays: [DayActivity]
    let weekdayRhythm: [WeekdayRhythm]
    let tasteTags: [String]
    let excerptCount: Int
    let topExcerpt: String?

    var totalMinutes: Int { totalSeconds / 60 }
    var readingMinutes: Int { readingSeconds / 60 }
    var listeningMinutes: Int { listeningSeconds / 60 }

    var formattedTotalHours: String {
        String(format: "%.1f", Double(totalSeconds) / 3600.0)
    }

    var dailyAverageMinutes: Int {
        guard activeDays > 0 else { return 0 }
        return max(1, totalMinutes / activeDays)
    }

    var readingPercent: Int {
        guard totalSeconds > 0 else { return 50 }
        return Int((Double(readingSeconds) / Double(totalSeconds) * 100.0).rounded())
    }

    var listeningPercent: Int {
        guard totalSeconds > 0 else { return 50 }
        return max(0, 100 - readingPercent)
    }

    var monthOverMonthDeltaPercent: Int? {
        guard let prev = previousMonthSeconds, prev >= 60, totalSeconds > 0 else { return nil }
        let delta = Double(totalSeconds - prev) / Double(prev) * 100.0
        return Int(delta.rounded())
    }

    var monthOverMonthBadgeText: String? {
        guard let delta = monthOverMonthDeltaPercent else { return nil }
        if delta > 0 { return "+\(delta)% 较上月" }
        if delta < 0 { return "\(delta)% 较上月" }
        return "与上月持平"
    }

    var chineseMonthName: String {
        let names = ["", "一月", "二月", "三月", "四月", "五月", "六月", "七月", "八月", "九月", "十月", "十一月", "十二月"]
        guard (1...12).contains(month) else { return monthKey }
        return names[month]
    }

    var displayYearMonthTitle: String {
        "\(year)年\(month)月"
    }

    var peakHourShortText: String {
        guard let hour = peakHour else { return "--:--" }
        return String(format: "%02d:00", hour)
    }

    var peakHourLabel: String {
        guard let hour = peakHour else { return "随心阅读" }
        let slot: String
        switch hour {
        case 5..<9: slot = "晨读"
        case 9..<12: slot = "上午"
        case 12..<14: slot = "午间"
        case 14..<18: slot = "午后"
        case 18..<22: slot = "晚读"
        default: slot = "深夜"
        }
        return String(format: "%02d:00 %@", hour, slot)
    }

    var peakWeekdayCaption: String {
        guard let peak = weekdayRhythm.first(where: { $0.isPeak && $0.minutes > 0 }) else {
            return "节奏平稳"
        }
        return "周\(peak.label)最专注"
    }

    var suggestedSealText: String {
        if let hour = peakHour {
            if hour >= 22 || hour < 5 { return "夜读" }
            if hour >= 5 && hour < 9 { return "晨光" }
        }
        if listeningSeconds > readingSeconds && listeningSeconds > 0 { return "听风" }
        if streakDays >= 7 { return "连读" }
        if totalMinutes >= 600 { return "沉潜" }
        return "观页"
    }

    var isEmpty: Bool { totalSeconds == 0 && excerptCount == 0 }
}

/// Pure monthly aggregation. Reuses `ReadingStatsCalculator` for streak so the
/// month card cannot disagree with the existing stats screen.
enum MonthlyReportCalculator {
    private static let monthFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM"
        return f
    }()

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// `yyyy-MM` key in the given calendar.
    static func monthKey(for date: Date, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM"
        return formatter.string(from: date)
    }

    /// All distinct `yyyy-MM` keys available for browsing (sorted newest first, always containing current month).
    static func availableMonthKeys(
        sessions: [ReadingSessionSnapshot],
        now: Date = .now,
        calendar: Calendar = .current
    ) -> [String] {
        var keys = Set<String>([monthKey(for: now, calendar: calendar)])
        for session in sessions where session.dayKey.count >= 7 {
            let candidate = String(session.dayKey.prefix(7))
            if parseYearMonth(candidate) != nil {
                keys.insert(candidate)
            }
        }
        return keys.sorted(by: >)
    }

    /// Cleans noisy book source suffixes (`|...`, `｜...`, filename parenthetical ranges like `(1_1_7_8全)`).
    static func cleanDisplayTitle(_ rawTitle: String) -> String {
        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "未命名书籍" }

        var candidate = trimmed
        if let pipeIdx = candidate.firstIndex(where: { $0 == "|" || $0 == "｜" }) {
            let prefix = candidate[..<pipeIdx].trimmingCharacters(in: .whitespacesAndNewlines)
            if !prefix.isEmpty { candidate = String(prefix) }
        }
        // Strip noisy multi-segment archive suffixes such as " (1_1_7_8全) + (8_1_28_7续)..."
        if let range = candidate.range(of: #"\s*[\(（][0-9_\-—+全续完结第章回卷\s]{3,}[\)）].*$"#, options: .regularExpression) {
            let prefix = candidate[..<range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            if !prefix.isEmpty { candidate = String(prefix) }
        }
        return candidate
    }

    static func report(
        monthKey: String,
        sessions: [ReadingSessionSnapshot],
        noteContents: [String],
        extraTasteTags: [String] = [],
        now: Date = .now,
        calendar: Calendar = .current
    ) -> MonthlyReadingReport {
        let parsedYM = parseYearMonth(monthKey) ?? (
            calendar.component(.year, from: now),
            calendar.component(.month, from: now)
        )
        let year = parsedYM.year
        let month = parsedYM.month

        let inMonth = sessions.filter { String($0.dayKey.prefix(7)) == monthKey }
        let total = inMonth.reduce(0) { $0 + max(0, $1.durationSeconds) }
        let reading = inMonth.filter { $0.activityKind != .listening }.reduce(0) { $0 + max(0, $1.durationSeconds) }
        let listening = inMonth.filter { $0.activityKind == .listening }.reduce(0) { $0 + max(0, $1.durationSeconds) }

        let prevMonthKey = previousMonthKey(year: year, month: month)
        let prevMonthTotal = sessions
            .filter { String($0.dayKey.prefix(7)) == prevMonthKey }
            .reduce(0) { $0 + max(0, $1.durationSeconds) }
        let previousMonthSeconds: Int? = prevMonthTotal > 0 ? prevMonthTotal : nil

        let days = Set(inMonth.filter { $0.durationSeconds > 0 }.map(\.dayKey))
        // Only sessions on/before `now` count toward a streak; future rows (imported data) don't.
        let upToNow = inMonth.filter { session in
            guard let date = Self.date(fromDayKey: session.dayKey, calendar: calendar) else { return true }
            return date <= now
        }
        let streak = ReadingStatsCalculator.streakDays(sessions: upToNow, now: now, calendar: calendar)

        // Calendar metrics & daily breakdown
        let firstOfMonth = calendar.date(from: DateComponents(year: year, month: month, day: 1)) ?? now
        let daysInMonth = calendar.range(of: .day, in: .month, for: firstOfMonth)?.count ?? 30
        let firstWeekdaySunBased = calendar.component(.weekday, from: firstOfMonth) // 1=Sun, 2=Mon...7=Sat
        let firstWeekdayMondayBased = (firstWeekdaySunBased + 5) % 7 // 0=Mon...6=Sun

        var daySeconds: [String: (read: Int, listen: Int)] = [:]
        var weekdaySeconds: [Int: Int] = [:]
        var hourSeconds: [Int: Int] = [:]

        for s in inMonth {
            let secs = max(0, s.durationSeconds)
            guard secs > 0 else { continue }
            var bucket = daySeconds[s.dayKey] ?? (0, 0)
            if s.activityKind == .listening {
                bucket.listen += secs
            } else {
                bucket.read += secs
            }
            daySeconds[s.dayKey] = bucket

            if let dayDate = Self.date(fromDayKey: s.dayKey, calendar: calendar) {
                let wd = ((calendar.component(.weekday, from: dayDate) + 5) % 7) + 1 // 1=Mon...7=Sun
                weekdaySeconds[wd, default: 0] += secs
            }
            if let startedAt = s.startedAt {
                let hour = calendar.component(.hour, from: startedAt)
                hourSeconds[hour, default: 0] += secs
            }
        }

        let maxDayMinutes = max(1, daySeconds.values.map { ($0.read + $0.listen) / 60 }.max() ?? 1)
        let calendarDays: [MonthlyReadingReport.DayActivity] = (1...daysInMonth).map { day in
            let key = String(format: "%04d-%02d-%02d", year, month, day)
            let bucket = daySeconds[key] ?? (0, 0)
            let secs = bucket.read + bucket.listen
            let mins = secs / 60
            let wd = ((firstWeekdayMondayBased + day - 1) % 7) + 1
            let level: Int
            if secs <= 0 {
                level = 0
            } else {
                let ratio = Double(max(1, mins)) / Double(maxDayMinutes)
                switch ratio {
                case ..<0.25: level = 1
                case ..<0.55: level = 2
                case ..<0.82: level = 3
                default: level = 4
                }
            }
            return MonthlyReadingReport.DayActivity(
                day: day,
                dayKey: key,
                weekday: wd,
                minutes: mins,
                level: level,
                dominantListening: bucket.listen > bucket.read
            )
        }

        let weekdayLabels = ["一", "二", "三", "四", "五", "六", "日"]
        let maxWeekdayMinutes = max(1, (1...7).map { (weekdaySeconds[$0] ?? 0) / 60 }.max() ?? 1)
        let peakWeekday = (1...7)
            .filter { (weekdaySeconds[$0] ?? 0) > 0 }
            .max { (weekdaySeconds[$0] ?? 0) < (weekdaySeconds[$1] ?? 0) }
        let weekdayRhythm: [MonthlyReadingReport.WeekdayRhythm] = (1...7).map { wd in
            let mins = (weekdaySeconds[wd] ?? 0) / 60
            return MonthlyReadingReport.WeekdayRhythm(
                weekday: wd,
                label: weekdayLabels[wd - 1],
                minutes: mins,
                share: mins > 0 ? max(0.14, Double(mins) / Double(maxWeekdayMinutes)) : 0.08,
                isPeak: wd == peakWeekday
            )
        }

        let peakHour = hourSeconds.max { $0.value < $1.value }?.key

        // Book ranking with duration & cleaned display title disambiguation
        struct BookAgg {
            var bookID: UUID?
            var rawTitle: String
            var readSeconds: Int = 0
            var listenSeconds: Int = 0
            var totalSeconds: Int { readSeconds + listenSeconds }
        }
        var bookMap: [String: BookAgg] = [:]
        for s in inMonth {
            let secs = max(0, s.durationSeconds)
            guard secs > 0 else { continue }
            let key = s.bookID?.uuidString ?? s.bookTitle
            var agg = bookMap[key] ?? BookAgg(bookID: s.bookID, rawTitle: s.bookTitle)
            if agg.rawTitle.isEmpty { agg.rawTitle = s.bookTitle }
            if s.activityKind == .listening {
                agg.listenSeconds += secs
            } else {
                agg.readSeconds += secs
            }
            bookMap[key] = agg
        }

        let sortedAggs = bookMap.values.sorted { lhs, rhs in
            if lhs.totalSeconds != rhs.totalSeconds { return lhs.totalSeconds > rhs.totalSeconds }
            return lhs.rawTitle < rhs.rawTitle
        }
        let topAggs = Array(sortedAggs.prefix(3))
        let maxBookSeconds = max(1, topAggs.first?.totalSeconds ?? 1)
        let cleanedCounts = Dictionary(grouping: topAggs, by: { cleanDisplayTitle($0.rawTitle) }).mapValues(\.count)

        let topBooks: [MonthlyReadingReport.TopBookEntry] = topAggs.map { agg in
            let base = cleanDisplayTitle(agg.rawTitle)
            let isAudio = agg.listenSeconds > agg.readSeconds || agg.rawTitle.contains("有声")
            let display: String
            if (cleanedCounts[base] ?? 0) > 1 && isAudio && !base.contains("有声") {
                display = "\(base)（有声）"
            } else {
                display = base
            }
            return MonthlyReadingReport.TopBookEntry(
                id: agg.bookID?.uuidString ?? agg.rawTitle,
                bookID: agg.bookID,
                rawTitle: agg.rawTitle,
                displayTitle: display,
                seconds: agg.totalSeconds,
                isAudiobook: isAudio,
                shareOfTop: max(0.12, Double(agg.totalSeconds) / Double(maxBookSeconds))
            )
        }

        // Preserve backward-compatible `topBookTitles` matching `ReadingStatsCalculator.topBooks`
        let topBookTitles = Array(ReadingStatsCalculator.topBooks(sessions: inMonth).map(\.bookTitle).prefix(3))

        // Build 3 concise taste / persona tags
        var tags: [String] = []
        for tag in extraTasteTags {
            let clean = tag.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty && !tags.contains(clean) && tags.count < 2 {
                tags.append(clean)
            }
        }
        if listening > reading && listening > 0 && !tags.contains("有声剧场") {
            tags.append("有声剧场")
        } else if reading > 0 && !tags.contains("纸墨精读") {
            tags.append("纸墨精读")
        }
        if let hour = peakHour {
            if (hour >= 22 || hour < 5) && !tags.contains("深夜常客") {
                tags.append("深夜常客")
            } else if (5..<9).contains(hour) && !tags.contains("晨光书客") {
                tags.append("晨光书客")
            }
        }
        if streak >= 7 && !tags.contains("连读达人") {
            tags.append("连读达人")
        }
        if tags.isEmpty && total > 0 {
            tags.append("书房常客")
        }

        let excerpts = noteContents.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        return MonthlyReadingReport(
            monthKey: monthKey,
            year: year,
            month: month,
            daysInMonth: daysInMonth,
            firstWeekdayMondayBased: firstWeekdayMondayBased,
            totalSeconds: total,
            readingSeconds: reading,
            listeningSeconds: listening,
            previousMonthSeconds: previousMonthSeconds,
            activeDays: days.count,
            streakDays: streak,
            distinctBooksCount: bookMap.count,
            peakHour: peakHour,
            topBookTitles: topBookTitles,
            topBooks: topBooks,
            calendarDays: calendarDays,
            weekdayRhythm: weekdayRhythm,
            tasteTags: Array(tags.prefix(3)),
            excerptCount: excerpts.count,
            topExcerpt: excerpts.max { $0.count < $1.count }
        )
    }

    private static func parseYearMonth(_ key: String) -> (year: Int, month: Int)? {
        let parts = key.split(separator: "-")
        guard parts.count == 2,
              let y = Int(parts[0]), (2000...2100).contains(y),
              let m = Int(parts[1]), (1...12).contains(m) else {
            return nil
        }
        return (y, m)
    }

    private static func previousMonthKey(year: Int, month: Int) -> String {
        if month == 1 {
            return String(format: "%04d-12", year - 1)
        }
        return String(format: "%04d-%02d", year, month - 1)
    }

    private static func date(fromDayKey key: String, calendar: Calendar) -> Date? {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: key)
    }
}
