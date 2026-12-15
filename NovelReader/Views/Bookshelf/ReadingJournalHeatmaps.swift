import Observation
import SwiftUI

enum ReadingJournalCardSize: String, Codable, Equatable, Sendable {
    case wide
    case half

    var displayName: String {
        switch self {
        case .wide: return "宽卡"
        case .half: return "半宽"
        }
    }
}

enum ReadingJournalModule: String, CaseIterable, Identifiable, Codable, Sendable {
    case kpiSummary
    case calendarDiary
    case unifiedHeatmap
    case mediaBreakdown
    case recentBooks
    case quoteHighlight
    case bookLeaderboard
    case monthlyReport
    // Optional standalone chart cards (collapsed into `unifiedHeatmap` by default; toggleable in layout editor)
    case calendarHeatmap
    case timeSlotHeatmap
    case weeklyStreakBands
    case sevenDayChart
    case goalsJournal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .kpiSummary: return "今日进度环与统计"
        case .calendarDiary: return "手账打卡书封月历"
        case .unifiedHeatmap: return "多合一阅读热力图"
        case .mediaBreakdown: return "媒体类型占比"
        case .recentBooks: return "最近在读书封"
        case .quoteHighlight: return "精选书房金句"
        case .bookLeaderboard: return "书目阅读时长榜"
        case .monthlyReport: return "书房月报长图"
        case .calendarHeatmap: return "独立日历方格热力图"
        case .timeSlotHeatmap: return "独立 24 小时时段热力图"
        case .weeklyStreakBands: return "独立周趋势热力条"
        case .sevenDayChart: return "独立近七日柱状图"
        case .goalsJournal: return "每日读听目标与打卡月历"
        }
    }

    var systemImage: String {
        switch self {
        case .kpiSummary: return "gauge.with.needle"
        case .calendarDiary: return "calendar"
        case .unifiedHeatmap: return "square.grid.3x3.fill"
        case .mediaBreakdown: return "chart.bar.doc.horizontal"
        case .recentBooks: return "books.vertical"
        case .quoteHighlight: return "quote.opening"
        case .bookLeaderboard: return "list.number"
        case .monthlyReport: return "sparkles.rectangle.stack"
        case .calendarHeatmap: return "calendar.day.timeline.left"
        case .timeSlotHeatmap: return "clock.badge.checkmark"
        case .weeklyStreakBands: return "flame.fill"
        case .sevenDayChart: return "chart.bar.fill"
        case .goalsJournal: return "target"
        }
    }

    var supportsHalfWidth: Bool {
        switch self {
        case .mediaBreakdown, .recentBooks: return true
        default: return false
        }
    }

    var defaultEnabled: Bool {
        switch self {
        case .kpiSummary, .calendarDiary, .unifiedHeatmap, .mediaBreakdown,
             .recentBooks, .quoteHighlight, .bookLeaderboard, .monthlyReport:
            return true
        case .calendarHeatmap, .timeSlotHeatmap, .weeklyStreakBands,
             .sevenDayChart, .goalsJournal:
            return false
        }
    }

    var defaultSize: ReadingJournalCardSize {
        switch self {
        case .mediaBreakdown, .recentBooks: return .half
        default: return .wide
        }
    }
}

struct ReadingJournalModuleConfig: Identifiable, Codable, Equatable, Sendable {
    let id: ReadingJournalModule
    var isEnabled: Bool
    var size: ReadingJournalCardSize?

    var resolvedSize: ReadingJournalCardSize {
        guard id.supportsHalfWidth else { return .wide }
        return size ?? id.defaultSize
    }

    init(id: ReadingJournalModule, isEnabled: Bool, size: ReadingJournalCardSize? = nil) {
        self.id = id
        self.isEnabled = isEnabled
        self.size = size
    }
}

@Observable
@MainActor
final class ReadingJournalLayoutStore {
    static let shared = ReadingJournalLayoutStore()

    private let defaults: UserDefaults
    private let key = "journal.modulesLayout.v2"

    var items: [ReadingJournalModuleConfig] {
        didSet { save() }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode([ReadingJournalModuleConfig].self, from: data),
           !decoded.isEmpty {
            let existing = Set(decoded.map(\.id))
            let missing = ReadingJournalModule.allCases.filter { !existing.contains($0) }
                .map { ReadingJournalModuleConfig(id: $0, isEnabled: $0.defaultEnabled, size: $0.defaultSize) }
            self.items = decoded + missing
        } else {
            self.items = Self.defaultItems
        }
    }

    static var defaultItems: [ReadingJournalModuleConfig] {
        ReadingJournalModule.allCases.map {
            ReadingJournalModuleConfig(id: $0, isEnabled: $0.defaultEnabled, size: $0.defaultSize)
        }
    }

    var enabledConfigs: [ReadingJournalModuleConfig] {
        items.filter(\.isEnabled)
    }

    var enabledModules: [ReadingJournalModule] {
        items.filter(\.isEnabled).map(\.id)
    }

    func isEnabled(_ module: ReadingJournalModule) -> Bool {
        items.first(where: { $0.id == module })?.isEnabled ?? module.defaultEnabled
    }

    func setEnabled(_ module: ReadingJournalModule, enabled: Bool) {
        guard let idx = items.firstIndex(where: { $0.id == module }) else { return }
        items[idx].isEnabled = enabled
    }

    func toggleSize(_ module: ReadingJournalModule) {
        guard module.supportsHalfWidth,
              let idx = items.firstIndex(where: { $0.id == module }) else { return }
        items[idx].size = (items[idx].resolvedSize == .half) ? .wide : .half
    }

    func move(from source: IndexSet, to destination: Int) {
        var copy = items
        copy.move(fromOffsets: source, toOffset: destination)
        items = copy
    }

    func moveUp(_ module: ReadingJournalModule) {
        guard let idx = items.firstIndex(where: { $0.id == module }), idx > 0 else { return }
        var copy = items
        copy.swapAt(idx, idx - 1)
        items = copy
    }

    func moveDown(_ module: ReadingJournalModule) {
        guard let idx = items.firstIndex(where: { $0.id == module }), idx + 1 < items.count else { return }
        var copy = items
        copy.swapAt(idx, idx + 1)
        items = copy
    }

    func resetToDefault() {
        items = Self.defaultItems
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            defaults.set(data, forKey: key)
        }
    }
}

// MARK: - Heatmap Color Helper

private func heatmapCellColor(level: Int, palette: AppSkinPalette) -> Color {
    switch level {
    case 1: return palette.accent.opacity(0.24)
    case 2: return palette.accent.opacity(0.48)
    case 3: return palette.accent.opacity(0.74)
    case 4: return palette.accent
    default: return palette.inkPrimary.opacity(palette.isDarkAppearance ? 0.08 : 0.06)
    }
}

// MARK: - 1. 15-Week Reading Calendar Grid Heatmap

struct ReadingCalendarHeatmapCard: View {
    let sessions: [ReadingSessionSnapshot]
    let palette: AppSkinPalette
    @State private var selectedDay: CalendarHeatmapDay?

    var body: some View {
        let days = ReadingStatsCalculator.calendarHeatmap(sessions: sessions, weeks: 15)
        let weeks = stride(from: 0, to: days.count, by: 7).map { idx in
            Array(days[idx..<min(idx + 7, days.count)])
        }
        let activeCount = days.filter { $0.minutes > 0 }.count

        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("阅读日历热力图")
                    .font(.bookSerif(size: 17, weight: .semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text("近 15 周 · 活跃 \(activeCount) 天")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(palette.inkMuted)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 4) {
                    VStack(spacing: 4) {
                        ForEach(Array(["一", "", "三", "", "五", "", "日"].enumerated()), id: \.offset) { _, label in
                            Text(label)
                                .font(.system(size: 9))
                                .foregroundStyle(palette.inkMuted)
                                .frame(width: 12, height: 15)
                        }
                    }

                    ForEach(Array(weeks.enumerated()), id: \.offset) { _, column in
                        VStack(spacing: 4) {
                            ForEach(column) { day in
                                Button {
                                    withAnimation(AppMotion.snappy) {
                                        selectedDay = day
                                    }
                                } label: {
                                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                        .fill(heatmapCellColor(level: day.level, palette: palette))
                                        .frame(width: 15, height: 15)
                                        .overlay {
                                            if selectedDay?.id == day.id {
                                                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                                    .strokeBorder(palette.inkPrimary, lineWidth: 1.2)
                                            }
                                        }
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(day.dayKey) 阅读 \(day.minutes) 分钟")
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
                    Text("点击任意方格查看当天时长")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
                Spacer()
                HStack(spacing: 3) {
                    Text("少")
                        .font(.system(size: 9))
                        .foregroundStyle(palette.inkMuted)
                    ForEach(0..<5, id: \.self) { level in
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(heatmapCellColor(level: level, palette: palette))
                            .frame(width: 10, height: 10)
                    }
                    Text("多")
                        .font(.system(size: 9))
                        .foregroundStyle(palette.inkMuted)
                }
            }
        }
        .padding(18)
        .studyCard(palette, cornerRadius: 22)
    }
}

// MARK: - 2. Weekday × 24h Time-Slot Rhythm Heatmap

struct ReadingTimeSlotHeatmapCard: View {
    let sessions: [ReadingSessionSnapshot]
    let palette: AppSkinPalette

    private let weekdayLabels = ["一", "二", "三", "四", "五", "六", "日"]
    private let slotLabels = ["00-04", "04-08", "08-12", "12-16", "16-20", "20-24"]

    var body: some View {
        let cells = ReadingStatsCalculator.weekdayHourHeatmap(sessions: sessions)
        let peakCell = cells.max { $0.minutes < $1.minutes }

        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("24 小时阅读时段分布")
                    .font(.bookSerif(size: 17, weight: .semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                if let peakCell, peakCell.minutes > 0 {
                    Text("高峰 周\(weekdayLabels[peakCell.weekdayIndex]) \(slotLabels[peakCell.slotIndex])")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(palette.accent)
                }
            }

            VStack(spacing: 5) {
                HStack(spacing: 5) {
                    Spacer().frame(width: 18)
                    ForEach(slotLabels, id: \.self) { label in
                        Text(label)
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(palette.inkMuted)
                            .frame(maxWidth: .infinity)
                    }
                }

                ForEach(0..<7, id: \.self) { weekday in
                    HStack(spacing: 5) {
                        Text(weekdayLabels[weekday])
                            .font(.caption2)
                            .foregroundStyle(palette.inkSecondary)
                            .frame(width: 18, alignment: .leading)

                        ForEach(0..<6, id: \.self) { slot in
                            let cell = cells.first { $0.weekdayIndex == weekday && $0.slotIndex == slot }
                            let level = cell?.level ?? 0
                            let mins = cell?.minutes ?? 0
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(heatmapCellColor(level: level, palette: palette))
                                .frame(height: 22)
                                .overlay {
                                    if mins > 0 {
                                        Text("\(mins)")
                                            .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(level >= 3 ? palette.primaryButtonFg : palette.inkPrimary)
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.6)
                                    }
                                }
                        }
                    }
                }
            }
        }
        .padding(18)
        .studyCard(palette, cornerRadius: 22)
    }
}

// MARK: - 3. Media Category Heat Comparison Card

struct ReadingMediaBreakdownCard: View {
    let sessions: [ReadingSessionSnapshot]
    let books: [Book]
    let palette: AppSkinPalette

    var body: some View {
        let items = ReadingStatsCalculator.mediaBreakdown(sessions: sessions, books: books)
        let totalMinutes = items.reduce(0) { $0 + $1.minutes }

        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("媒体类型热力对比")
                    .font(.bookSerif(size: 17, weight: .semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text("总计 \(totalMinutes) 分钟")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(palette.inkMuted)
            }

            VStack(spacing: 10) {
                ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                    let pct = Int((item.share * 100).rounded())
                    let intensity = max(0.22, 1.0 - Double(idx) * 0.18)
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Image(systemName: item.category.systemImage)
                                .font(.caption)
                                .foregroundStyle(palette.accent)
                            Text(item.category.label)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.inkPrimary)
                            Spacer()
                            Text("\(item.minutes) 分钟 · \(pct)%")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(palette.inkSecondary)
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(palette.inkPrimary.opacity(0.08))
                                if item.minutes > 0 {
                                    Capsule()
                                        .fill(palette.accent.opacity(intensity))
                                        .frame(width: max(8, geo.size.width * item.share))
                                }
                            }
                        }
                        .frame(height: 8)
                    }
                }
            }
        }
        .padding(18)
        .studyCard(palette, cornerRadius: 22)
    }
}

// MARK: - 4. Weekly Streak & Trend Heat Bands Card

struct ReadingWeeklyBandsCard: View {
    let sessions: [ReadingSessionSnapshot]
    let palette: AppSkinPalette

    var body: some View {
        let bands = ReadingStatsCalculator.weeklyTrendHeatmap(sessions: sessions, weeks: 8)
        let currentStreak = ReadingStatsCalculator.streakDays(sessions: sessions)
        let bestStreak = ReadingStatsCalculator.longestStreakDays(sessions: sessions)

        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("连续打卡与周趋势热力条")
                    .font(.bookSerif(size: 17, weight: .semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text("当前 \(currentStreak) 天 · 历史最长 \(bestStreak) 天")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(palette.accent)
            }

            VStack(spacing: 8) {
                ForEach(bands) { band in
                    HStack(spacing: 10) {
                        Text(band.label)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(band.label == "本周" ? palette.accent : palette.inkSecondary)
                            .frame(width: 44, alignment: .leading)

                        HStack(spacing: 3) {
                            ForEach(0..<7, id: \.self) { dayIdx in
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(dayIdx < band.activeDays
                                          ? heatmapCellColor(level: max(1, band.level), palette: palette)
                                          : heatmapCellColor(level: 0, palette: palette))
                                    .frame(height: 14)
                            }
                        }

                        Text("\(band.totalMinutes) 分")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(palette.inkMuted)
                            .frame(width: 52, alignment: .trailing)
                    }
                }
            }
        }
        .padding(18)
        .studyCard(palette, cornerRadius: 22)
    }
}

// MARK: - Customizable Layout Editor Sheet

struct ReadingJournalLayoutEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var layoutStore: ReadingJournalLayoutStore
    let palette: AppSkinPalette

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(layoutStore.items) { item in
                        HStack(spacing: 12) {
                            Image(systemName: item.id.systemImage)
                                .font(.subheadline)
                                .foregroundStyle(item.isEnabled ? palette.accent : palette.inkMuted)
                                .frame(width: 24)

                            Text(item.id.title)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(item.isEnabled ? palette.inkPrimary : palette.inkMuted)

                            Spacer()

                            if item.id.supportsHalfWidth {
                                Button {
                                    layoutStore.toggleSize(item.id)
                                } label: {
                                    Text(item.resolvedSize.displayName)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(palette.accent)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .liquidGlassSurface(
                                            palette,
                                            in: Capsule(),
                                            interactive: true,
                                            tintOverride: palette.accent.opacity(0.14)
                                        )
                                }
                                .buttonStyle(.plain)
                            }

                            Toggle("", isOn: Binding(
                                get: { item.isEnabled },
                                set: { layoutStore.setEnabled(item.id, enabled: $0) }
                            ))
                            .labelsHidden()
                            .tint(palette.accent)
                        }
                        .listRowBackground(palette.cardSurface)
                    }
                    .onMove { source, destination in
                        layoutStore.move(from: source, to: destination)
                    }
                } header: {
                    Text("拖动排序，开关可控制手账日历与各卡片显示，支持切换半宽/宽卡")
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                }

                Section {
                    Button("恢复默认推荐布局") {
                        layoutStore.resetToDefault()
                    }
                    .foregroundStyle(palette.accent)
                    .listRowBackground(palette.cardSurface)
                }
            }
            .environment(\.editMode, .constant(.active))
            .scrollContentBackground(.hidden)
            .studyCanvas(palette)
            .navigationTitle("自定义手账布局")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(palette.accent)
                }
            }
        }
    }
}
