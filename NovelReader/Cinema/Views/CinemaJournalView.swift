import SwiftUI

/// Cinema Workspace Tab 3: 「观影手账」 (mirrors ReadingStatsView).
/// Tracks daily watch time, streak days, 7-day trend, 28-day heatmap, media breakdown, and top watched titles.
struct CinemaJournalView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    @State private var store = CinemaStore.shared
    @State private var showGoalSheet = false

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    headerBar
                    heroRingCard
                    sevenDayTrendCard
                    heatmapCard
                    if !store.mediaTypeBreakdown.isEmpty {
                        mediaBreakdownCard
                    }
                    topWatchedCard
                    recentTimelineCard
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 104)
            }
            .trackDockScrollCollapse()
            .groupedStudyCanvas(palette)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showGoalSheet) {
                goalConfigSheet
                    .presentationDetents([.height(240)])
                    .presentationDragIndicator(.visible)
                    .presentationCornerRadius(26)
            }
        }
    }

    private var headerBar: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("观影手账")
                    .font(.appTitle(size: 30, weight: .bold, palette: palette))
                    .foregroundStyle(palette.inkPrimary)
                Text("独立记录你的影视观看时长与足迹")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            }

            Spacer()

            Button {
                showGoalSheet = true
            } label: {
                Label("目标 \(store.dailyWatchGoalMinutes)m", systemImage: "target")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(palette.inkPrimary)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 36)
                    .liquidGlassSurface(palette, in: Capsule(), interactive: true)
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 4)
    }

    // MARK: - Hero Ring Card

    private var heroRingCard: some View {
        let today = store.todayWatchMinutes
        let goal = max(10, store.dailyWatchGoalMinutes)
        let ratio = min(1.0, Double(today) / Double(goal))
        let total = store.totalWatchMinutes

        return HStack(spacing: 16) {
            ZStack {
                Circle()
                    .stroke(palette.accent.opacity(0.16), lineWidth: 9)
                Circle()
                    .trim(from: 0, to: ratio)
                    .stroke(palette.accent, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 2) {
                    Text("\(today)")
                        .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(palette.inkPrimary)
                    Text("分钟")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(palette.inkMuted)
                }
            }
            .frame(width: 82, height: 82)

            VStack(alignment: .leading, spacing: 8) {
                Text("今日观影")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)

                HStack(spacing: 14) {
                    statColumn(value: "\(store.watchStreakDays) 天", label: "连续观影")
                    statColumn(
                        value: total >= 60 ? String(format: "%.1f 时", Double(total) / 60.0) : "\(total) 分",
                        label: "累计时长"
                    )
                    statColumn(value: "\(store.library.count) 部", label: "影院片单")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func statColumn(value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(palette.inkPrimary)
            Text(label)
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)
        }
    }

    // MARK: - 7-Day Trend Card

    private var sevenDayTrendCard: some View {
        let points = store.last7DaysPoints
        let peak = max(1, points.map(\.minutes).max() ?? 1)

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("近七日观影趋势")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text("单位：分钟")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            }

            HStack(alignment: .bottom, spacing: 12) {
                ForEach(points) { pt in
                    VStack(spacing: 6) {
                        Text(pt.minutes > 0 ? "\(pt.minutes)" : "")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(palette.inkMuted)
                            .frame(height: 14)
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(pt.shortLabel == "今" ? palette.accent : palette.primaryButtonBg.opacity(0.62))
                            .frame(height: max(6, CGFloat(pt.minutes) / CGFloat(peak) * 86))
                        Text(pt.shortLabel)
                            .font(.caption2.weight(pt.shortLabel == "今" ? .bold : .regular))
                            .foregroundStyle(pt.shortLabel == "今" ? palette.accent : palette.inkSecondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 124, alignment: .bottom)
        }
        .padding(16)
        .groupedStudyCard(palette)
    }

    // MARK: - 28-Day Heatmap

    private var heatmapCard: some View {
        let days = store.heatmap28Days

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("近 28 天观影热力图")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                HStack(spacing: 4) {
                    Text("少")
                        .font(.system(size: 10))
                        .foregroundStyle(palette.inkMuted)
                    ForEach(0...4, id: \.self) { level in
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(heatColor(for: level))
                            .frame(width: 10, height: 10)
                    }
                    Text("多")
                        .font(.system(size: 10))
                        .foregroundStyle(palette.inkMuted)
                }
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 6) {
                ForEach(days) { day in
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(heatColor(for: day.level))
                        .frame(height: 24)
                }
            }
        }
        .padding(16)
        .groupedStudyCard(palette)
    }

    private func heatColor(for level: Int) -> Color {
        switch level {
        case 0: return palette.inkPrimary.opacity(0.06)
        case 1: return palette.accent.opacity(0.25)
        case 2: return palette.accent.opacity(0.48)
        case 3: return palette.accent.opacity(0.74)
        default: return palette.accent
        }
    }

    // MARK: - Media Breakdown

    private var mediaBreakdownCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("影视类型偏好")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)

            ForEach(store.mediaTypeBreakdown, id: \.type.id) { entry in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(entry.type.displayName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                        Spacer()
                        Text("\(entry.minutes) 分钟 · \(Int((entry.share * 100).rounded()))%")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(palette.inkSecondary)
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(palette.inkPrimary.opacity(0.08))
                            Capsule()
                                .fill(palette.accent)
                                .frame(width: max(8, geo.size.width * entry.share))
                        }
                    }
                    .frame(height: 5)
                }
            }
        }
        .padding(16)
        .groupedStudyCard(palette)
    }

    // MARK: - Top Watched Titles

    private var topWatchedCard: some View {
        let ranks = store.topWatchedTitles
        let peak = max(1, ranks.first?.minutes ?? 1)

        return VStack(alignment: .leading, spacing: 12) {
            Text("观影时长榜")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)

            if ranks.isEmpty {
                Text("在影院播放任意影片后，这里会自动统计你的观影时长排行。")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .padding(.vertical, 8)
            } else {
                ForEach(Array(ranks.prefix(6).enumerated()), id: \.element.id) { idx, item in
                    HStack(spacing: 10) {
                        CinemaPosterImage(
                            urlString: item.coverURL,
                            title: item.title,
                            palette: palette,
                            cornerRadius: 6
                        )
                        .frame(width: 30, height: 42)

                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(item.title)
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
                                        .frame(width: max(8, geo.size.width * CGFloat(item.minutes) / CGFloat(peak)))
                                }
                            }
                            .frame(height: 5)
                        }
                    }
                }
            }
        }
        .padding(16)
        .groupedStudyCard(palette)
    }

    // MARK: - Recent Timeline

    private var recentTimelineCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("最近观影时间轴")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)

            if store.watchSessions.isEmpty {
                Text("暂无观影记录。")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
            } else {
                ForEach(store.watchSessions.prefix(10)) { session in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(session.title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                                .lineLimit(1)
                            Text([session.episodeTitle, session.dayKey].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                                .lineLimit(1)
                        }
                        Spacer()
                        Text("\(max(1, session.durationSeconds / 60)) 分钟")
                            .font(.caption.monospacedDigit().weight(.medium))
                            .foregroundStyle(palette.accent)
                    }
                    .padding(.vertical, 3)
                }
            }
        }
        .padding(16)
        .groupedStudyCard(palette)
    }

    private var goalConfigSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("每日观影目标")
                .font(.bookSerif(size: 18, weight: .bold))
                .foregroundStyle(palette.inkPrimary)
            HStack {
                Text("目标时长")
                    .font(.subheadline)
                    .foregroundStyle(palette.inkSecondary)
                Spacer()
                Text("\(store.dailyWatchGoalMinutes) 分钟")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(palette.accent)
            }
            Slider(
                value: Binding(
                    get: { Double(store.dailyWatchGoalMinutes) },
                    set: { store.dailyWatchGoalMinutes = Int($0.rounded()) }
                ),
                in: 15...180,
                step: 15
            )
            .tint(palette.accent)
            Text("仅用于观影手账的每日圆环进度展示，与阅读目标互不干扰。")
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)
        }
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .studyCanvas(palette)
    }
}
