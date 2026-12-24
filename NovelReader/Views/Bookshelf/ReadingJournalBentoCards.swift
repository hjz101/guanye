import SwiftUI

// MARK: - 1. Plan A Hero Progress Ring Card

struct ReadingJournalHeroRingCard: View {
    let todayMinutes: Int
    let goalMinutes: Int
    var goalSummary: ReadingGoalSummary? = nil
    let streakDays: Int
    let totalMinutes: Int
    let palette: AppSkinPalette
    let onOpenMonthlyReport: () -> Void

    private var progress: Double {
        if let goalSummary {
            return goalSummary.hasConfiguredGoal ? goalSummary.progressFraction : (todayMinutes > 0 ? 1.0 : 0.0)
        }
        guard goalMinutes > 0 else { return todayMinutes > 0 ? 1.0 : 0.0 }
        return min(1.0, max(0.0, Double(todayMinutes) / Double(goalMinutes)))
    }

    private var totalText: String {
        if totalMinutes >= 60 {
            return String(format: "%.1f 小时", Double(totalMinutes) / 60.0)
        }
        return "\(totalMinutes) 分钟"
    }

    var body: some View {
        let reachedGoal = goalSummary?.isAchieved ?? (goalMinutes > 0 && todayMinutes >= goalMinutes)
        let subtitleText: String = {
            if let goalSummary {
                return goalSummary.statusLine
            }
            return goalMinutes > 0 ? "今日目标 \(todayMinutes) / \(goalMinutes) 分钟" : "未设置今日目标"
        }()
        return HStack(spacing: 18) {
            ZStack {
                Circle()
                    .stroke(palette.inkPrimary.opacity(0.08), lineWidth: 9)
                Circle()
                    .trim(from: 0, to: max(progress, todayMinutes > 0 ? 0.06 : 0))
                    .stroke(
                        AngularGradient(
                            colors: [palette.accent.opacity(0.65), palette.accent],
                            center: .center
                        ),
                        style: StrokeStyle(lineWidth: 9, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .shadow(color: palette.accent.opacity(reachedGoal ? 0.30 : 0.14), radius: 5, y: 2)
                    .animation(.spring(response: 0.45, dampingFraction: 0.85), value: progress)

                VStack(spacing: 1) {
                    Text("\(todayMinutes)")
                        .font(.system(size: 24, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(palette.inkPrimary)
                    Text("今日分钟")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(palette.inkMuted)
                }
            }
            .frame(width: 82, height: 82)

            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("连续打卡 \(streakDays) 天 · 累计 \(totalText)")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)

                    HStack(spacing: 6) {
                        Text(subtitleText)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(palette.inkMuted)
                        if reachedGoal {
                            Label("已达标", systemImage: "checkmark.circle.fill")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(palette.accent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(palette.accent.opacity(0.12), in: Capsule())
                        }
                    }
                }

                Button(action: onOpenMonthlyReport) {
                    HStack(spacing: 4) {
                        Text("生成月报")
                            .font(.caption.weight(.semibold))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .bold))
                    }
                    .foregroundStyle(palette.inkPrimary)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 32)
                    .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 0)
        }
        .padding(16)
        .studyCard(palette, cornerRadius: 22)
    }
}

// MARK: - 2. Plan C Book-Cover Reading Calendar & Daily Timeline (Toggleable in Layout)

struct ReadingJournalCalendarDiaryCard: View {
    let sessions: [ReadingSessionSnapshot]
    let books: [Book]
    let notes: [LocalReaderNote]
    let palette: AppSkinPalette

    @State private var monthOffset = 0
    @State private var selectedDayKey: String = ReadingStatsCalculator.dayKey(for: .now)
    @State private var cachedIndex: CachedDayIndex?

    private struct CachedDayIndex {
        let signature: String
        let buckets: [String: DayBucket]
        let booksByTitle: [String: Book]
    }

    private static let mondayCalendar: Calendar = {
        var cal = Calendar.current
        cal.firstWeekday = 2 // Monday
        return cal
    }()

    private var calendar: Calendar { Self.mondayCalendar }

    private var displayedMonthDate: Date {
        calendar.date(byAdding: .month, value: monthOffset, to: Date()) ?? Date()
    }

    private var monthTitle: String {
        let comps = calendar.dateComponents([.year, .month], from: displayedMonthDate)
        let currentYear = calendar.component(.year, from: Date())
        let m = comps.month ?? 1
        if let y = comps.year, y != currentYear {
            return "\(y)年\(m)月 · 手账日历"
        }
        return "\(m)月 · 手账日历"
    }

    private struct DayBucket {
        let dayKey: String
        let totalMinutes: Int
        let bookDurations: [(title: String, minutes: Int)]
        let topBook: Book?
    }

    private var indexSignature: String {
        "\(sessions.count)|\(sessions.first?.dayKey ?? "")|\(sessions.first?.durationSeconds ?? 0)|\(books.count)"
    }

    private func computeDayIndex(signature: String) -> CachedDayIndex {
        var secondsByDayBook: [String: [String: Int]] = [:]
        for s in sessions {
            secondsByDayBook[s.dayKey, default: [:]][s.bookTitle, default: 0] += max(0, s.durationSeconds)
        }
        let booksByTitle = Dictionary(grouping: books, by: \.title).compactMapValues(\.first)
        var result: [String: DayBucket] = [:]
        for (dayKey, byBook) in secondsByDayBook {
            let sorted = byBook
                .map { (title: $0.key, minutes: max(1, $0.value / 60)) }
                .sorted { $0.minutes > $1.minutes }
            let totalSec = byBook.values.reduce(0, +)
            let topBook = sorted.first.flatMap { booksByTitle[$0.title] }
            result[dayKey] = DayBucket(
                dayKey: dayKey,
                totalMinutes: totalSec / 60,
                bookDurations: sorted,
                topBook: topBook
            )
        }
        return CachedDayIndex(signature: signature, buckets: result, booksByTitle: booksByTitle)
    }

    private var monthDaySlots: [Date?] {
        let comps = calendar.dateComponents([.year, .month], from: displayedMonthDate)
        guard let firstOfMonth = calendar.date(from: DateComponents(year: comps.year, month: comps.month, day: 1)),
              let dayRange = calendar.range(of: .day, in: .month, for: firstOfMonth) else {
            return []
        }
        // Monday-based leading blanks (Monday = 0 ... Sunday = 6)
        let weekday = calendar.component(.weekday, from: firstOfMonth)
        let leadingBlanks = (weekday + 5) % 7
        var slots: [Date?] = Array(repeating: nil, count: leadingBlanks)
        for day in dayRange {
            if let date = calendar.date(byAdding: .day, value: day - 1, to: firstOfMonth) {
                slots.append(date)
            }
        }
        return slots
    }

    private var selectedDayNotes: [LocalReaderNote] {
        notes.filter { ReadingStatsCalculator.dayKey(for: $0.createdAt, calendar: calendar) == selectedDayKey }
    }

    private var selectedDayLabel: String {
        let parts = selectedDayKey.split(separator: "-")
        if parts.count == 3, let m = Int(parts[1]), let d = Int(parts[2]) {
            return "\(m) 月 \(d) 日"
        }
        return selectedDayKey
    }

    var body: some View {
        let sig = indexSignature
        let index = (cachedIndex?.signature == sig ? cachedIndex : nil) ?? computeDayIndex(signature: sig)
        let buckets = index.buckets
        let booksByTitle = index.booksByTitle
        let selectedBucket = buckets[selectedDayKey]
        let weekdayLabels = ["一", "二", "三", "四", "五", "六", "日"]
        let todayKey = ReadingStatsCalculator.dayKey(for: .now, calendar: calendar)

        return VStack(alignment: .leading, spacing: 14) {
            // Month Switch Header
            HStack(spacing: 8) {
                Text(monthTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)

                Spacer()

                if monthOffset != 0 {
                    Button("今天") {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            monthOffset = 0
                            selectedDayKey = todayKey
                        }
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(palette.accent.opacity(0.11), in: Capsule())
                    .buttonStyle(.plain)
                }

                HStack(spacing: 5) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) { monthOffset -= 1 }
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(palette.inkSecondary)
                            .frame(width: 28, height: 28)
                            .liquidGlassSurface(palette, in: Circle(), interactive: true)
                    }
                    .buttonStyle(.plain)

                    Button {
                        if monthOffset < 0 {
                            withAnimation(.easeInOut(duration: 0.18)) { monthOffset += 1 }
                        }
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(monthOffset < 0 ? palette.inkSecondary : palette.inkMuted.opacity(0.35))
                            .frame(width: 28, height: 28)
                            .liquidGlassSurface(palette, in: Circle(), interactive: monthOffset < 0)
                    }
                    .buttonStyle(.plain)
                    .disabled(monthOffset >= 0)
                }
            }

            // Weekday Header Row
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 6) {
                ForEach(weekdayLabels, id: \.self) { label in
                    Text(label)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(palette.inkMuted)
                        .frame(maxWidth: .infinity)
                }

                ForEach(Array(monthDaySlots.enumerated()), id: \.offset) { _, date in
                    if let date {
                        let key = ReadingStatsCalculator.dayKey(for: date, calendar: calendar)
                        let dayNum = calendar.component(.day, from: date)
                        let bucket = buckets[key]
                        let isSelected = (key == selectedDayKey)
                        let isToday = (key == todayKey)

                        Button {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                selectedDayKey = key
                            }
                        } label: {
                            VStack(spacing: 3) {
                                Text("\(dayNum)")
                                    .font(.system(size: 10.5, weight: isSelected || isToday ? .bold : .medium).monospacedDigit())
                                    .foregroundStyle(isSelected ? palette.accent : (isToday ? palette.inkPrimary : palette.inkSecondary))

                                ZStack {
                                    if let book = bucket?.topBook {
                                        HardcoverBookView(book: book, showBellyBand: false, cornerRadius: 3)
                                            .frame(width: 22, height: 28)
                                    } else if let mins = bucket?.totalMinutes, mins > 0 {
                                        Circle()
                                            .stroke(palette.accent, lineWidth: 2.2)
                                            .frame(width: 18, height: 18)
                                            .overlay(
                                                Circle().fill(palette.accent.opacity(0.28)).frame(width: 10, height: 10)
                                            )
                                    } else {
                                        Circle()
                                            .stroke(palette.inkPrimary.opacity(0.10), lineWidth: 1.2)
                                            .frame(width: 16, height: 16)
                                    }
                                }
                                .frame(height: 28)
                            }
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .background(
                                isSelected ? palette.accent.opacity(0.12) : .clear,
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(isSelected ? palette.accent : .clear, lineWidth: 1.2)
                            )
                        }
                        .buttonStyle(.plain)
                    } else {
                        Color.clear.frame(height: 46)
                    }
                }
            }

            Divider().opacity(0.26)

            // Selected Day Timeline
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("\(selectedDayLabel) · 共读 \(selectedBucket?.totalMinutes ?? 0) 分钟")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(palette.inkPrimary)
                    Spacer()
                    if let count = selectedBucket?.bookDurations.count, count > 0 {
                        Text("\(count) 本书")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(palette.inkMuted)
                    }
                }

                if let bucket = selectedBucket, !bucket.bookDurations.isEmpty {
                    ForEach(bucket.bookDurations.prefix(4), id: \.title) { entry in
                        let matchedBook = booksByTitle[entry.title]
                        HStack(spacing: 10) {
                            if let matchedBook {
                                HardcoverBookView(book: matchedBook, showBellyBand: false, cornerRadius: 4)
                                    .frame(width: 28, height: 38)
                            } else {
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(palette.accent.opacity(0.14))
                                    .frame(width: 28, height: 38)
                                    .overlay(
                                        Image(systemName: "book.closed")
                                            .font(.caption2)
                                            .foregroundStyle(palette.accent)
                                    )
                            }

                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.title)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.inkPrimary)
                                    .lineLimit(1)
                                Text("阅读 \(entry.minutes) 分钟")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(palette.inkMuted)
                            }

                            Spacer()

                            Capsule()
                                .fill(palette.accent.opacity(0.75))
                                .frame(width: min(44, max(12, CGFloat(entry.minutes) * 0.9)), height: 4)
                        }
                        .padding(9)
                        .background(palette.cardElevated.opacity(0.55), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                } else {
                    Text("当天暂无阅读足迹，翻开任意一本书即刻点亮手账日历。")
                        .font(.caption)
                        .foregroundStyle(palette.inkMuted)
                        .padding(.vertical, 4)
                }

                if let dayNote = selectedDayNotes.first {
                    let quote = dayNote.paragraphExcerpt.isEmpty ? dayNote.content : dayNote.paragraphExcerpt
                    HStack(alignment: .top, spacing: 8) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(palette.accent)
                            .frame(width: 2.5)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("“\(quote)”")
                                .font(.caption)
                                .foregroundStyle(palette.inkPrimary)
                                .lineLimit(2)
                            if !dayNote.bookTitle.isEmpty {
                                Text("— 记于《\(dayNote.bookTitle)》")
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                            }
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
        }
        .padding(16)
        .studyCard(palette, cornerRadius: 22)
        .task(id: sig) {
            if cachedIndex?.signature != sig {
                cachedIndex = index
            }
        }
    }
}

// MARK: - 3. Plan A Unified Multi-View Heatmap Card (日历 | 24h | 7日 | 趋势)

struct ReadingUnifiedHeatmapCard: View {
    enum Mode: String, CaseIterable, Identifiable {
        case calendar = "日历"
        case timeSlot = "24h"
        case sevenDay = "7日"
        case weekly = "趋势"
        var id: String { rawValue }
    }

    let sessions: [ReadingSessionSnapshot]
    let weekPoints: [DailyReadingPoint]
    let palette: AppSkinPalette

    @State private var mode: Mode = .calendar
    @State private var selectedDay: CalendarHeatmapDay?
    @Namespace private var heatmapModeNamespace

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text("阅读热力")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)

                Spacer()

                HStack(spacing: 2) {
                    ForEach(Mode.allCases) { tab in
                        let selected = (mode == tab)
                        Button {
                            withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) { mode = tab }
                        } label: {
                            Text(tab.rawValue)
                                .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? palette.accent : palette.inkSecondary)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background {
                                    if selected {
                                        Capsule()
                                            .fill(palette.cardSurface)
                                            .overlay(Capsule().strokeBorder(palette.cardBorder.opacity(0.75), lineWidth: 0.6))
                                            .shadow(color: palette.shelfShadow.opacity(0.45), radius: 3, y: 1)
                                            .matchedGeometryEffect(id: "heatmap-mode-pill", in: heatmapModeNamespace)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .liquidGlassSurface(palette, in: Capsule(), interactive: true)
            }

            Group {
                switch mode {
                case .calendar:
                    calendarBody
                case .timeSlot:
                    timeSlotBody
                case .sevenDay:
                    sevenDayBody
                case .weekly:
                    weeklyBody
                }
            }
            .id(mode)
            .transition(.opacity)
        }
        .animation(AppMotion.snappy, value: mode)
        .padding(16)
        .studyCard(palette, cornerRadius: 22)
    }

    private var calendarBody: some View {
        let days = ReadingStatsCalculator.calendarHeatmap(sessions: sessions, weeks: 15)
        let activeCount = days.filter { $0.minutes > 0 }.count
        let columns = stride(from: 0, to: days.count, by: 7).map { Array(days[$0..<min($0 + 7, days.count)]) }

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 4) {
                VStack(spacing: 4) {
                    ForEach(Array(["一", "", "三", "", "五", "", "日"].enumerated()), id: \.offset) { _, label in
                        Text(label)
                            .font(.system(size: 9))
                            .foregroundStyle(palette.inkMuted)
                            .frame(width: 12, height: 14)
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(Array(columns.enumerated()), id: \.offset) { _, week in
                            VStack(spacing: 4) {
                                ForEach(week) { day in
                                    Button {
                                        withAnimation(AppMotion.snappy) {
                                            selectedDay = day
                                        }
                                    } label: {
                                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                            .fill(cellColor(level: day.level))
                                            .frame(width: 14, height: 14)
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                                    .strokeBorder(selectedDay?.id == day.id ? palette.inkPrimary : .clear, lineWidth: 1.2)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
            }

            HStack {
                if let selectedDay {
                    Text("\(selectedDay.dayKey)：\(selectedDay.minutes) 分钟")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(palette.accent)
                } else {
                    Text("近 15 周 · 活跃 \(activeCount) 天")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(palette.inkMuted)
                }
                Spacer()
                HStack(spacing: 3) {
                    Text("少").font(.system(size: 9)).foregroundStyle(palette.inkMuted)
                    ForEach(0...4, id: \.self) { lvl in
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(cellColor(level: lvl))
                            .frame(width: 9, height: 9)
                    }
                    Text("多").font(.system(size: 9)).foregroundStyle(palette.inkMuted)
                }
            }
        }
    }

    private var timeSlotBody: some View {
        let cells = ReadingStatsCalculator.weekdayHourHeatmap(sessions: sessions)
        let bucketLabels = ["00-04", "04-08", "08-12", "12-16", "16-20", "20-24"]
        let weekdayLabels = ["一", "二", "三", "四", "五", "六", "日"]

        return VStack(spacing: 5) {
            HStack(spacing: 4) {
                Color.clear.frame(width: 14, height: 12)
                ForEach(bucketLabels, id: \.self) { label in
                    Text(label)
                        .font(.system(size: 8.5, design: .monospaced))
                        .foregroundStyle(palette.inkMuted)
                        .frame(maxWidth: .infinity)
                }
            }
            ForEach(0..<7, id: \.self) { row in
                HStack(spacing: 4) {
                    Text(weekdayLabels[row])
                        .font(.system(size: 9.5))
                        .foregroundStyle(palette.inkMuted)
                        .frame(width: 14, alignment: .leading)
                    ForEach(0..<6, id: \.self) { col in
                        let cell = cells[row * 6 + col]
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(cellColor(level: cell.level))
                            .frame(height: 16)
                            .overlay {
                                if cell.minutes > 0 {
                                    Text("\(cell.minutes)")
                                        .font(.system(size: 8, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(cell.level >= 3 ? palette.primaryButtonFg : palette.inkPrimary)
                                }
                            }
                    }
                }
            }
        }
    }

    private var sevenDayBody: some View {
        let maxDayMins = max(1, weekPoints.map(\.minutes).max() ?? 1)
        return HStack(alignment: .bottom, spacing: 10) {
            ForEach(weekPoints) { point in
                VStack(spacing: 5) {
                    Text(point.minutes > 0 ? "\(point.minutes)" : "")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(palette.inkMuted)
                        .frame(height: 12)

                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(point.shortLabel == "今" ? palette.accent : palette.accent.opacity(0.45))
                        .frame(height: max(6, CGFloat(point.minutes) / CGFloat(maxDayMins) * 96))

                    Text(point.shortLabel)
                        .font(.caption2.weight(point.shortLabel == "今" ? .bold : .regular))
                        .foregroundStyle(point.shortLabel == "今" ? palette.accent : palette.inkSecondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 132, alignment: .bottom)
    }

    private var weeklyBody: some View {
        let bands = ReadingStatsCalculator.weeklyTrendHeatmap(sessions: sessions, weeks: 6)
        return VStack(spacing: 7) {
            ForEach(bands) { band in
                HStack(spacing: 8) {
                    Text(band.label)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(band.label == "本周" ? palette.accent : palette.inkSecondary)
                        .frame(width: 40, alignment: .leading)

                    HStack(spacing: 3) {
                        ForEach(0..<7, id: \.self) { dayIdx in
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(dayIdx < band.activeDays ? cellColor(level: max(1, band.level)) : cellColor(level: 0))
                                .frame(height: 12)
                        }
                    }

                    Text("\(band.totalMinutes) 分")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(palette.inkMuted)
                        .frame(width: 46, alignment: .trailing)
                }
            }
        }
    }

    private func cellColor(level: Int) -> Color {
        switch level {
        case 0: return palette.inkPrimary.opacity(0.07)
        case 1: return palette.accent.opacity(0.24)
        case 2: return palette.accent.opacity(0.48)
        case 3: return palette.accent.opacity(0.74)
        default: return palette.accent
        }
    }
}

// MARK: - 4. Plan A Bento Tiles: Media Share + Recent Books + Editorial Quote

struct ReadingMediaCompactTile: View {
    let sessions: [ReadingSessionSnapshot]
    let books: [Book]
    let isCompact: Bool
    let palette: AppSkinPalette

    var body: some View {
        let items = ReadingStatsCalculator.mediaBreakdown(sessions: sessions, books: books)
        let displayed = isCompact ? Array(items.prefix(3)) : items

        return VStack(alignment: .leading, spacing: 10) {
            Text("媒体占比")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)

            VStack(spacing: 8) {
                ForEach(displayed) { item in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(item.category.label)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(palette.inkSecondary)
                            Spacer()
                            Text("\(Int((item.share * 100).rounded()))%")
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .foregroundStyle(palette.inkPrimary)
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(palette.inkPrimary.opacity(0.08))
                                Capsule()
                                    .fill(palette.accent.opacity(item.minutes > 0 ? 0.85 : 0.25))
                                    .frame(width: max(item.minutes > 0 ? 8 : 4, geo.size.width * CGFloat(item.share)))
                            }
                        }
                        .frame(height: 5)
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: isCompact ? 148 : nil, alignment: .topLeading)
        .studyCard(palette, cornerRadius: 20)
    }
}

struct ReadingRecentBooksBentoTile: View {
    let books: [Book]
    let isCompact: Bool
    let palette: AppSkinPalette

    private var recentBooks: [Book] {
        books
            .filter { $0.isPreviewOnly != true }
            .sorted { $0.lastReadAt > $1.lastReadAt }
            .prefix(isCompact ? 3 : 5)
            .map { $0 }
    }

    var body: some View {
        let items = recentBooks
        return VStack(alignment: .leading, spacing: 10) {
            Text("最近在读")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)

            if items.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "books.vertical")
                        .font(.title3)
                        .foregroundStyle(palette.inkMuted)
                    Text("书架暂无书籍")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
                .frame(maxWidth: .infinity, minHeight: 74)
            } else {
                HStack(spacing: isCompact ? -12 : 10) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { idx, book in
                        HardcoverBookView(book: book, showBellyBand: false, cornerRadius: 5)
                            .frame(width: isCompact ? 48 : 52, height: isCompact ? 66 : 72)
                            .rotationEffect(.degrees(isCompact ? Double(idx - 1) * 4 : 0))
                            .zIndex(Double(items.count - idx))
                    }
                }
                .frame(maxWidth: .infinity, alignment: isCompact ? .center : .leading)
                .padding(.vertical, 2)
            }

            Spacer(minLength: 0)

            Text(items.isEmpty ? "开始阅读记录足迹" : "近期 \(items.count) 本")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(palette.inkMuted)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: isCompact ? 148 : nil, alignment: .topLeading)
        .studyCard(palette, cornerRadius: 20)
    }
}

struct ReadingQuoteHighlightCard: View {
    let notes: [LocalReaderNote]
    let palette: AppSkinPalette

    private var featuredNote: LocalReaderNote? {
        notes.first { !$0.paragraphExcerpt.isEmpty || !$0.content.isEmpty }
    }

    var body: some View {
        NavigationLink {
            ReadingNotesLibraryView()
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("精选书房金句")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Spacer()
                    HStack(spacing: 3) {
                        Text("全部摘录 \(notes.count)")
                            .font(.caption2.monospacedDigit().weight(.medium))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .foregroundStyle(palette.accent)
                }

                if let note = featuredNote {
                    let quote = note.paragraphExcerpt.isEmpty ? note.content : note.paragraphExcerpt
                    Text("“\(quote)”")
                        .font(.bookSerif(size: 15, weight: .regular))
                        .foregroundStyle(palette.inkPrimary)
                        .lineSpacing(4)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)

                    HStack {
                        let attribution = [
                            note.bookTitle.isEmpty ? nil : "《\(note.bookTitle)》",
                            note.chapterTitle.isEmpty ? nil : note.chapterTitle
                        ].compactMap { $0 }.joined(separator: " · ")
                        Text(attribution.isEmpty ? "书房摘录" : attribution)
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                            .lineLimit(1)
                        Spacer()
                    }
                } else {
                    Text("在阅读正文长按划线或写下段评，精彩片段会自动收藏成你的书房金句卡。")
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                        .lineSpacing(3)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .studyCard(palette, cornerRadius: 20)
        }
        .buttonStyle(.plain)
    }
}
