import SwiftData
import SwiftUI

struct ReadingStatsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager
    @Query(sort: \ReadingSession.recordedAt, order: .reverse)
    private var sessions: [ReadingSession]
    @Query private var books: [Book]
    @Query private var notes: [LocalReaderNote]
    @State private var showMonthlyReport = false
    private let goals = ReadingGoalStore.shared

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var snapshots: [ReadingSessionSnapshot] {
        sessions.map { $0.snapshot }
    }

    var body: some View {
        let todayMins = ReadingStatsCalculator.todayMinutes(sessions: snapshots)
        let totalMins = ReadingStatsCalculator.totalMinutes(sessions: snapshots)
        let streak = ReadingStatsCalculator.streakDays(sessions: snapshots)
        let weekPoints = ReadingStatsCalculator.last7Days(sessions: snapshots)
        let maxDayMins = max(1, weekPoints.map(\.minutes).max() ?? 1)
        let rankings = ReadingStatsCalculator.topBooks(sessions: snapshots)

        ZStack {
            StudyCanvasBackgroundView(palette: palette).ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Button {
                        showMonthlyReport = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "calendar.badge.clock")
                                .foregroundStyle(palette.accent)
                            Text("生成书房月报长图")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(palette.inkMuted)
                        }
                        .padding(14)
                        .studyCard(palette, cornerRadius: 16)
                    }
                    .buttonStyle(.plain)

                    ReadingGoalsJournal(sessions: snapshots, store: goals, palette: palette)
                    // KPI Summary Strip
                    HStack(spacing: 12) {
                        kpiCard(label: "今日阅读", value: "\(todayMins)", unit: "分钟")
                        kpiCard(label: "连续打卡", value: "\(streak)", unit: "天")
                        kpiCard(label: "累计阅读", value: totalMins >= 60 ? String(format: "%.1f", Double(totalMins) / 60.0) : "\(totalMins)", unit: totalMins >= 60 ? "小时" : "分钟")
                    }

                    // 7-Day Bar Chart Card
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text("近七日阅读手账")
                                .font(.bookSerif(size: 17, weight: .semibold))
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
                    .padding(18)
                    .studyCard(palette, cornerRadius: 22)

                    // Per-book reading leaderboard
                    VStack(alignment: .leading, spacing: 12) {
                        Text("书目阅读时长")
                            .font(.bookSerif(size: 17, weight: .semibold))
                            .foregroundStyle(palette.inkPrimary)

                        if rankings.isEmpty {
                            Text("开始阅读任意一本书后，这里会自动记录你的书房阅读足迹。")
                                .font(.subheadline)
                                .foregroundStyle(palette.inkSecondary)
                                .padding(.vertical, 12)
                        } else {
                            let topMax = max(1, rankings.first?.minutes ?? 1)
                            ForEach(Array(rankings.prefix(10).enumerated()), id: \.element.id) { idx, item in
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack {
                                        Text(String(format: "%02d", idx + 1))
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(idx == 0 ? palette.accent : palette.inkMuted)
                                        Text(item.bookTitle)
                                            .font(.bookSerif(size: 15, weight: .semibold))
                                            .foregroundStyle(palette.inkPrimary)
                                            .lineLimit(1)
                                        Spacer()
                                        Text("\(item.minutes) 分钟")
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(palette.inkSecondary)
                                    }
                                    GeometryReader { geo in
                                        ZStack(alignment: .leading) {
                                            Capsule().fill(palette.inkPrimary.opacity(0.08))
                                            Capsule()
                                                .fill(idx == 0 ? palette.accent : palette.primaryButtonBg.opacity(0.55))
                                                .frame(width: max(8, geo.size.width * CGFloat(item.minutes) / CGFloat(topMax)))
                                        }
                                    }
                                    .frame(height: 5)
                                }
                                .padding(.vertical, 4)
                            }
                        }
                    }
                    .padding(18)
                    .studyCard(palette, cornerRadius: 22)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
            }
        }
        .navigationTitle("阅读手账")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .sheet(isPresented: $showMonthlyReport) {
            MonthlyReportSheet(report: MonthlyReportCalculator.report(
                monthKey: MonthlyReportCalculator.monthKey(for: .now),
                sessions: snapshots,
                noteContents: notes.map(\.content)
            ))
        }
    }

    private func kpiCard(label: String, value: String, unit: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: 24, weight: .bold, design: .monospaced))
                    .foregroundStyle(palette.inkPrimary)
                Text(unit)
                    .font(.caption2)
                    .foregroundStyle(palette.inkSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .studyCard(palette, cornerRadius: 18)
    }
}
