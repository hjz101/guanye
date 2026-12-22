import SwiftUI

struct ReadingGoalSettingsView: View {
    let store: ReadingGoalStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(ThemeManager.self) private var themes
    @State private var readingEnabled: Bool
    @State private var listeningEnabled: Bool
    @State private var readingMinutes: Int
    @State private var listeningMinutes: Int
    @State private var error: String?
    private var palette: AppSkinPalette { themes.resolvedPalette(colorScheme: scheme) }

    init(store: ReadingGoalStore) {
        self.store = store
        let goal = store.goal(on: ReadingStatsCalculator.dayKey(for: .now))
        _readingEnabled = State(initialValue: goal == nil || goal?.readingSeconds != nil)
        _listeningEnabled = State(initialValue: goal == nil || goal?.listeningSeconds != nil)
        _readingMinutes = State(initialValue: goal?.readingSeconds.map { $0 / 60 } ?? 30)
        _listeningMinutes = State(initialValue: goal?.listeningSeconds.map { $0 / 60 } ?? 30)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    StudyPageHeader(subtitle: "保存后从今天生效", title: "每日读听目标", palette: palette)
                }.studyListRow(palette)
                Section {
                    Toggle("看书目标", isOn: $readingEnabled).accessibilityIdentifier("goal-reading-toggle")
                    Stepper(value: $readingMinutes, in: 5...240, step: 5) {
                        LabeledContent("每天看书", value: "\(readingMinutes) 分钟").monospacedDigit()
                    }.disabled(!readingEnabled).accessibilityIdentifier("goal-reading-minutes")
                } header: { Text("看书").font(.bookSerif(size: 17, weight: .semibold)) }
                .studyListRow(palette)
                Section {
                    Toggle("听书目标", isOn: $listeningEnabled).accessibilityIdentifier("goal-listening-toggle")
                    Stepper(value: $listeningMinutes, in: 5...240, step: 5) {
                        LabeledContent("每天听书", value: "\(listeningMinutes) 分钟").monospacedDigit()
                    }.disabled(!listeningEnabled).accessibilityIdentifier("goal-listening-minutes")
                } header: { Text("听书").font(.bookSerif(size: 17, weight: .semibold)) }
                .studyListRow(palette)
                Section {
                    Text("两个目标分别启停；关闭期间不会显示未达标。当天多次保存以最后一次为准，过去日期的目标保持原样。目标历史保存在本机。")
                        .font(.subheadline).foregroundStyle(palette.inkSecondary)
                    if let error { Text(error).foregroundStyle(palette.accent) }
                    Button("保存目标") {
                        do {
                            try store.save(readingMinutes: readingEnabled ? readingMinutes : nil, listeningMinutes: listeningEnabled ? listeningMinutes : nil)
                            dismiss()
                        } catch { self.error = error.localizedDescription }
                    }
                    .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                    .accessibilityIdentifier("goal-save")
                }.studyListRow(palette)
            }
            .scrollContentBackground(.hidden).studyCanvas(palette).foregroundStyle(palette.inkPrimary).tint(palette.accent)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct ReadingGoalsJournal: View {
    let sessions: [ReadingSessionSnapshot]
    let store: ReadingGoalStore
    let palette: AppSkinPalette
    @State private var month: Date
    @State private var selectedDay: ReadingGoalDay?
    @State private var showSettings = false
    @State private var todayKey = ReadingStatsCalculator.dayKey(for: .now)
    @State private var containerWidth: CGFloat = 390
    @Environment(\.scenePhase) private var scenePhase

    init(sessions: [ReadingSessionSnapshot], store: ReadingGoalStore, palette: AppSkinPalette, initialMonth: Date = .now) {
        self.sessions = sessions
        self.store = store
        self.palette = palette
        _month = State(initialValue: initialMonth)
    }

    var body: some View {
        let today = todayKey
        let keys = monthKeys
        let days = keys.map { ReadingGoalCalculator.day($0, sessions: sessions, goal: store.goal(on: $0), today: today) }
        let isWideBoard = AdaptiveLayoutMetrics.journalCardColumns(for: containerWidth) > 1
        let todayCard = VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("今日读听").font(.bookSerif(size: 20, weight: .semibold))
                Spacer()
                Button("每日目标") { showSettings = true }.font(.subheadline)
                    .accessibilityIdentifier("goals-settings")
            }
            let day = ReadingGoalCalculator.day(today, sessions: sessions, goal: store.goal(on: today), today: today)
            progress("看书", seconds: day.readingSeconds, target: store.goal(on: today)?.readingSeconds, status: day.readingStatus)
            progress("听书", seconds: day.listeningSeconds, target: store.goal(on: today)?.listeningSeconds, status: day.listeningStatus)
            if day.unknownSeconds > 0 {
                Text("今日未区分 \(duration(day.unknownSeconds)) · 保留在历史总时长中")
                    .font(.caption.monospacedDigit()).foregroundStyle(palette.inkSecondary)
            }
            if let error = store.loadError { Text(error).font(.caption).foregroundStyle(palette.accent) }
        }.padding(18).studyCard(palette)

        let calendarCard = VStack(alignment: .leading, spacing: 14) {
            HStack {
                Button { moveMonth(-1) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44).contentShape(Rectangle()) }
                    .accessibilityLabel("上个月").accessibilityIdentifier("goals-previous-month")
                Spacer()
                Text(monthLabel).font(.bookSerif(size: 20, weight: .semibold)).monospacedDigit()
                Spacer()
                Button { moveMonth(1) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44).contentShape(Rectangle()) }
                    .disabled(String(keys.first?.prefix(7) ?? "") >= String(today.prefix(7)))
                    .accessibilityLabel("下个月").accessibilityIdentifier("goals-next-month")
            }
            HStack {
                ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) { day in
                    Text(day).font(.caption).frame(maxWidth: .infinity).foregroundStyle(palette.inkMuted)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 8) {
                ForEach(0..<leadingDays, id: \.self) { _ in Color.clear.frame(height: 51).accessibilityHidden(true) }
                ForEach(days) { day in
                    Button { selectedDay = day } label: {
                        VStack(spacing: 5) {
                            Text(String(Int(day.dayKey.suffix(2)) ?? 1)).font(.system(.subheadline, design: .monospaced).weight(day.dayKey == today ? .bold : .regular))
                            HStack(spacing: 4) {
                                statusDot(day.readingStatus)
                                statusDot(day.listeningStatus)
                            }
                        }
                        .frame(maxWidth: .infinity).frame(height: 51)
                        .background(day.dayKey == today ? palette.accent.opacity(0.12) : palette.cardSurface.opacity(0), in: RoundedRectangle(cornerRadius: 12))
                    }
                    .disabled(day.dayKey > today)
                    .foregroundStyle(day.dayKey > today ? palette.inkMuted : palette.inkPrimary)
                    .accessibilityLabel("\(day.dayKey)，看书\(day.readingStatus.label)，听书\(day.listeningStatus.label)")
                    .accessibilityIdentifier("goal-day-\(day.dayKey)")
                }
            }
            Text("左点看书 · 右点听书 · 实心达标 · 空心未达标 · 横线未设置或关闭")
                .font(.caption2).foregroundStyle(palette.inkSecondary).fixedSize(horizontal: false, vertical: true)
            let reading = days.reduce(0) { $0 + $1.readingSeconds }
            let listening = days.reduce(0) { $0 + $1.listeningSeconds }
            let unknown = days.reduce(0) { $0 + $1.unknownSeconds }
            Text("本月看书 \(duration(reading)) · 达标 \(days.filter { $0.readingStatus == .achieved }.count) 天")
                .font(.subheadline.monospacedDigit())
            Text("本月听书 \(duration(listening)) · 达标 \(days.filter { $0.listeningStatus == .achieved }.count) 天")
                .font(.subheadline.monospacedDigit())
            Text("未区分历史 \(duration(unknown))").font(.caption.monospacedDigit()).foregroundStyle(palette.inkSecondary)
            if sessions.isEmpty { Text("还没有阅读足迹，开始看书或听书后会记录在这里。")
                    .font(.subheadline).foregroundStyle(palette.inkSecondary) }
        }.padding(18).studyCard(palette)

        Group {
            if isWideBoard {
                HStack(alignment: .top, spacing: 16) {
                    todayCard.frame(maxWidth: .infinity)
                    calendarCard.frame(maxWidth: .infinity)
                }
            } else {
                VStack(alignment: .leading, spacing: 18) {
                    todayCard
                    calendarCard
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            if newWidth > 0, abs(containerWidth - newWidth) > 2 {
                containerWidth = newWidth
            }
        }
        .tint(palette.accent)
        .sheet(isPresented: $showSettings) { ReadingGoalSettingsView(store: store) }
        .sheet(item: $selectedDay) { day in ReadingGoalDayDetail(day: day, palette: palette) }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            todayKey = ReadingStatsCalculator.dayKey(for: .now)
        }
        .onChange(of: scenePhase) { _, phase in
            selectedDay = nil
            if phase == .active {
                todayKey = ReadingStatsCalculator.dayKey(for: .now)
            }
        }
    }

    private var monthKeys: [String] {
        let components = Calendar.current.dateComponents([.year, .month], from: month)
        return ReadingGoalCalculator.dayKeys(year: components.year ?? 2026, month: components.month ?? 1)
    }
    private var monthLabel: String { let key = monthKeys.first ?? ""; return String(key.prefix(4)) + " 年 " + String(Int(key.dropFirst(5).prefix(2)) ?? 1) + " 月" }
    private var leadingDays: Int {
        let calendar = Calendar.current
        let components = calendar.dateComponents([.year, .month], from: month)
        guard let first = calendar.date(from: components) else { return 0 }
        return (calendar.component(.weekday, from: first) + 5) % 7
    }
    private func moveMonth(_ delta: Int) { if let next = Calendar.current.date(byAdding: .month, value: delta, to: month) { month = next } }
    private func progress(_ title: String, seconds: Int, target: Int?, status: ReadingGoalStatus) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(title).font(.bookSerif(size: 17, weight: .semibold))
                Spacer()
                Text(duration(seconds) + (target.map { " / \($0 / 60) 分钟" } ?? ""))
                    .font(.caption.monospacedDigit())
            }
            if let target, target > 0 {
                ProgressView(value: min(Double(seconds) / Double(target), 1)).tint(palette.accent)
            }
            Text(status.label).font(.caption).foregroundStyle(palette.inkSecondary)
        }
    }
    @ViewBuilder private func statusDot(_ status: ReadingGoalStatus) -> some View {
        if status == .achieved {
            Circle().fill(palette.accent).frame(width: 6, height: 6)
        } else if status == .incomplete {
            Circle().strokeBorder(palette.inkMuted, lineWidth: 1).frame(width: 6, height: 6)
        } else {
            Capsule().fill(palette.inkMuted.opacity(status == .future ? 0.25 : 0.7)).frame(width: 6, height: 2)
        }
    }
}

struct ReadingGoalDayDetail: View {
    let day: ReadingGoalDay
    let palette: AppSkinPalette
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    StudyPageHeader(subtitle: day.dayKey, title: "这一天的书房", palette: palette)
                    VStack(alignment: .leading, spacing: 12) {
                        row("看书", day.readingSeconds, day.readingStatus.label)
                        row("听书", day.listeningSeconds, day.listeningStatus.label)
                        row("未区分", day.unknownSeconds, "旧记录保留，未计入读听达标")
                    }.padding(18).studyCard(palette)
                    VStack(alignment: .leading, spacing: 12) {
                        Text("当天书目").font(.bookSerif(size: 19, weight: .semibold))
                        if day.bookTitles.isEmpty { Text("当天暂无阅读足迹").foregroundStyle(palette.inkSecondary) }
                        ForEach(day.bookTitles, id: \.self) { Text($0).font(.bookSerif(size: 17, weight: .medium)) }
                    }.padding(18).frame(maxWidth: .infinity, alignment: .leading).studyCard(palette)
                }.padding(18)
            }
            .foregroundStyle(palette.inkPrimary).studyCanvas(palette).tint(palette.accent)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }
    private func row(_ label: String, _ seconds: Int, _ status: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack { Text(label).font(.bookSerif(size: 17, weight: .semibold)); Spacer(); Text(duration(seconds)).font(.body.monospacedDigit()) }
            Text(status).font(.caption).foregroundStyle(palette.inkSecondary)
        }
    }
}

private func duration(_ seconds: Int) -> String { "\(seconds / 60) 分 \(seconds % 60) 秒" }
