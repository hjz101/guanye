import SwiftData
import SwiftUI

struct ReadingStatsView: View {
    var isRootTab: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager
    @Query(sort: \ReadingSession.recordedAt, order: .reverse)
    private var sessions: [ReadingSession]
    @Query private var books: [Book]
    @Query(sort: \LocalReaderNote.createdAt, order: .reverse)
    private var notes: [LocalReaderNote]

    @State private var showMonthlyReport = false
    @State private var showLayoutEditor = false
    @State private var layoutStore = ReadingJournalLayoutStore.shared
    private let goals = ReadingGoalStore.shared

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private enum BentoRow: Identifiable {
        case full(ReadingJournalModule)
        case pair(ReadingJournalModule, ReadingJournalModule)

        var id: String {
            switch self {
            case .full(let m): return "full-\(m.rawValue)"
            case .pair(let a, let b): return "pair-\(a.rawValue)-\(b.rawValue)"
            }
        }
    }

    private var bentoRows: [BentoRow] {
        let configs = layoutStore.enabledConfigs
        var rows: [BentoRow] = []
        var idx = 0
        while idx < configs.count {
            let current = configs[idx]
            if current.resolvedSize == .half,
               idx + 1 < configs.count,
               configs[idx + 1].resolvedSize == .half {
                rows.append(.pair(current.id, configs[idx + 1].id))
                idx += 2
            } else {
                rows.append(.full(current.id))
                idx += 1
            }
        }
        return rows
    }

    var body: some View {
        let snapshots = sessions.map { $0.snapshot }
        let todayMins = ReadingStatsCalculator.todayMinutes(sessions: snapshots)
        let totalMins = ReadingStatsCalculator.totalMinutes(sessions: snapshots)
        let streak = ReadingStatsCalculator.streakDays(sessions: snapshots)
        let weekPoints = ReadingStatsCalculator.last7Days(sessions: snapshots)
        let maxDayMins = max(1, weekPoints.map(\.minutes).max() ?? 1)
        let rankings = ReadingStatsCalculator.topBooks(sessions: snapshots)
        let todayGoalSeconds = goals.goal(on: ReadingStatsCalculator.dayKey(for: .now))?.readingSeconds
        let todayGoalMinutes = max(15, (todayGoalSeconds ?? 1800) / 60)
        let calendarDiaryOn = layoutStore.isEnabled(.calendarDiary)

        ZStack {
            StudyCanvasBackgroundView(palette: palette).ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if isRootTab {
                        HStack(alignment: .center, spacing: 8) {
                            Text("阅读手账")
                                .font(.appTitle(size: 30, weight: .bold, palette: palette))
                                .foregroundStyle(palette.inkPrimary)

                            Spacer()

                            Button {
                                showLayoutEditor = true
                            } label: {
                                Label("布局", systemImage: "square.grid.2x2")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.inkPrimary)
                                    .padding(.horizontal, 12)
                                    .frame(minHeight: 36)
                                    .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                            }
                            .buttonStyle(.plain)

                            Button {
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                    layoutStore.setEnabled(.calendarDiary, enabled: !calendarDiaryOn)
                                }
                            } label: {
                                Image(systemName: calendarDiaryOn ? "calendar.badge.checkmark" : "calendar")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(calendarDiaryOn ? palette.accent : palette.inkSecondary)
                                    .frame(width: 36, height: 36)
                                    .liquidGlassSurface(
                                        palette,
                                        in: Circle(),
                                        interactive: true,
                                        tintOverride: calendarDiaryOn ? palette.accent.opacity(0.14) : nil
                                    )
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(calendarDiaryOn ? "隐藏手账日历" : "显示手账日历")
                        }
                        .padding(.horizontal, 2)
                        .padding(.top, 4)
                    }

                    ForEach(bentoRows) { row in
                        switch row {
                        case .full(let module):
                            moduleView(
                                module,
                                isCompact: false,
                                snapshots: snapshots,
                                todayMins: todayMins,
                                goalMins: todayGoalMinutes,
                                totalMins: totalMins,
                                streak: streak,
                                weekPoints: weekPoints,
                                maxDayMins: maxDayMins,
                                rankings: rankings
                            )
                        case .pair(let left, let right):
                            HStack(alignment: .top, spacing: 12) {
                                moduleView(
                                    left,
                                    isCompact: true,
                                    snapshots: snapshots,
                                    todayMins: todayMins,
                                    goalMins: todayGoalMinutes,
                                    totalMins: totalMins,
                                    streak: streak,
                                    weekPoints: weekPoints,
                                    maxDayMins: maxDayMins,
                                    rankings: rankings
                                )
                                moduleView(
                                    right,
                                    isCompact: true,
                                    snapshots: snapshots,
                                    todayMins: todayMins,
                                    goalMins: todayGoalMinutes,
                                    totalMins: totalMins,
                                    streak: streak,
                                    weekPoints: weekPoints,
                                    maxDayMins: maxDayMins,
                                    rankings: rankings
                                )
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, isRootTab ? 104 : 32)
            }
            .trackDockScrollCollapse()
        }
        .navigationTitle("阅读手账")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(isRootTab ? .hidden : .visible, for: .navigationBar)
        .toolbar {
            if !isRootTab {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                            layoutStore.setEnabled(.calendarDiary, enabled: !calendarDiaryOn)
                        }
                    } label: {
                        Image(systemName: calendarDiaryOn ? "calendar.badge.checkmark" : "calendar")
                            .foregroundStyle(calendarDiaryOn ? palette.accent : palette.inkSecondary)
                    }
                    .accessibilityLabel(calendarDiaryOn ? "隐藏手账日历" : "显示手账日历")

                    Button {
                        showLayoutEditor = true
                    } label: {
                        Label("自定义布局", systemImage: "square.grid.2x2")
                    }
                    .foregroundStyle(palette.accent)
                }
            }
        }
        .hidesMainDock(when: !isRootTab)
        .sheet(isPresented: $showLayoutEditor) {
            ReadingJournalLayoutEditorSheet(layoutStore: layoutStore, palette: palette)
        }
        .sheet(isPresented: $showMonthlyReport) {
            MonthlyReportSheet(report: MonthlyReportCalculator.report(
                monthKey: MonthlyReportCalculator.monthKey(for: .now),
                sessions: snapshots,
                noteContents: notes
                    .filter { MonthlyReportCalculator.monthKey(for: $0.createdAt) == MonthlyReportCalculator.monthKey(for: .now) }
                    .map { $0.paragraphExcerpt.isEmpty ? $0.content : $0.paragraphExcerpt }
            ))
        }
    }

    @ViewBuilder
    private func moduleView(
        _ module: ReadingJournalModule,
        isCompact: Bool,
        snapshots: [ReadingSessionSnapshot],
        todayMins: Int,
        goalMins: Int,
        totalMins: Int,
        streak: Int,
        weekPoints: [DailyReadingPoint],
        maxDayMins: Int,
        rankings: [BookReadingRank]
    ) -> some View {
        switch module {
        case .kpiSummary:
            ReadingJournalHeroRingCard(
                todayMinutes: todayMins,
                goalMinutes: goalMins,
                streakDays: streak,
                totalMinutes: totalMins,
                palette: palette
            ) {
                showMonthlyReport = true
            }
        case .calendarDiary:
            ReadingJournalCalendarDiaryCard(
                sessions: snapshots,
                books: books,
                notes: notes,
                palette: palette
            )
        case .unifiedHeatmap:
            ReadingUnifiedHeatmapCard(
                sessions: snapshots,
                weekPoints: weekPoints,
                palette: palette
            )
        case .mediaBreakdown:
            ReadingMediaCompactTile(
                sessions: snapshots,
                books: books,
                isCompact: isCompact,
                palette: palette
            )
        case .recentBooks:
            ReadingRecentBooksBentoTile(
                books: books,
                isCompact: isCompact,
                palette: palette
            )
        case .quoteHighlight:
            ReadingQuoteHighlightCard(
                notes: notes,
                palette: palette
            )
        case .bookLeaderboard:
            bookLeaderboardCard(rankings: rankings)
        case .monthlyReport:
            Button {
                showMonthlyReport = true
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles.rectangle.stack")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.accent)
                    Text("生成书房月报长图")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkMuted)
                }
                .padding(14)
                .studyCard(palette, cornerRadius: 18)
            }
            .buttonStyle(.plain)
        case .calendarHeatmap:
            ReadingCalendarHeatmapCard(sessions: snapshots, palette: palette)
        case .timeSlotHeatmap:
            ReadingTimeSlotHeatmapCard(sessions: snapshots, palette: palette)
        case .weeklyStreakBands:
            ReadingWeeklyBandsCard(sessions: snapshots, palette: palette)
        case .sevenDayChart:
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("近七日阅读趋势")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Spacer()
                    Text("藏书 \(books.count) 册")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(palette.inkMuted)
                }
                HStack(alignment: .bottom, spacing: 12) {
                    ForEach(weekPoints) { point in
                        VStack(spacing: 6) {
                            Text(point.minutes > 0 ? "\(point.minutes)" : "")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(palette.inkMuted)
                                .frame(height: 14)
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(point.shortLabel == "今" ? palette.accent : palette.primaryButtonBg.opacity(0.65))
                                .frame(height: max(6, CGFloat(point.minutes) / CGFloat(maxDayMins) * 110))
                            Text(point.shortLabel)
                                .font(.caption2.weight(point.shortLabel == "今" ? .bold : .regular))
                                .foregroundStyle(point.shortLabel == "今" ? palette.accent : palette.inkSecondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: 150, alignment: .bottom)
            }
            .padding(16)
            .studyCard(palette, cornerRadius: 22)
        case .goalsJournal:
            ReadingGoalsJournal(sessions: snapshots, store: goals, palette: palette)
        }
    }

    private func bookLeaderboardCard(rankings: [BookReadingRank]) -> some View {
        let booksByTitle = Dictionary(grouping: books, by: \.title).compactMapValues(\.first)
        return VStack(alignment: .leading, spacing: 12) {
            Text("阅读时长榜")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)

            if rankings.isEmpty {
                Text("开始阅读任意一本书后，这里会自动展示你的书籍时长排行。")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .padding(.vertical, 8)
            } else {
                let topMax = max(1, rankings.first?.minutes ?? 1)
                ForEach(Array(rankings.prefix(8).enumerated()), id: \.element.id) { idx, item in
                    HStack(spacing: 10) {
                        if let book = booksByTitle[item.bookTitle] {
                            HardcoverBookView(book: book, showBellyBand: false, cornerRadius: 4)
                                .frame(width: 28, height: 38)
                        } else {
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(palette.cardElevated)
                                .frame(width: 28, height: 38)
                                .overlay(
                                    Text("\(idx + 1)")
                                        .font(.caption2.bold().monospacedDigit())
                                        .foregroundStyle(palette.inkMuted)
                                )
                        }

                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(item.bookTitle)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.inkPrimary)
                                    .lineLimit(1)
                                Spacer()
                                Text(item.minutes >= 60 ? String(format: "%.1f 小时", Double(item.minutes) / 60.0) : "\(item.minutes) 分钟")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(palette.inkSecondary)
                            }
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(palette.inkPrimary.opacity(0.08))
                                    Capsule()
                                        .fill(idx == 0 ? palette.accent : palette.accent.opacity(0.55))
                                        .frame(width: max(8, geo.size.width * CGFloat(item.minutes) / CGFloat(topMax)))
                                }
                            }
                            .frame(height: 5)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(16)
        .studyCard(palette, cornerRadius: 22)
    }
}
