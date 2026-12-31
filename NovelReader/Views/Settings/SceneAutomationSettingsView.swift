import SwiftUI

/// Settings screen for scheduled Day/Night scene automation (theme pack, paper theme,
/// and bookshelf showcase layout + fullscreen mode) — redesigned per Scheme 2A:
/// 24-hour day/night visual timeline + native segmented single-card editor.
struct SceneAutomationSettingsView: View {
    private enum PeriodTab: String, CaseIterable, Identifiable {
        case day = "日间场景"
        case night = "夜间场景"

        var id: String { rawValue }
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager
    @Environment(ReaderSettingsStore.self) private var settings

    @State private var store = SceneAutomationStore.shared
    @State private var recapSettings = ReadingRecapSettingsStore.shared
    @State private var digestStore = DailyDigestFeedStore.shared
    @State private var showTasteProfileSheet = false
    @State private var selectedTab: PeriodTab = .day
    @State private var appliedBanner: String?
    @Namespace private var periodNamespace

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var currentHourFraction: Double {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: Date())
        let h = Double(comps.hour ?? 12)
        let m = Double(comps.minute ?? 0)
        return min(max((h + m / 60.0) / 24.0, 0), 1)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                enableCard

                if store.isEnabled {
                    timelineVisualCard
                    periodSegmentedControl

                    if selectedTab == .day {
                        sceneConfigCard(
                            title: "日间场景配置",
                            icon: "sun.max.fill",
                            tint: palette.accent,
                            startHour: $store.dayStartHour,
                            themePackID: $store.dayThemePackID,
                            readerTheme: $store.dayReaderTheme,
                            shelfLayout: $store.dayShelfLayout,
                            shelfFullscreen: $store.dayShelfFullscreen
                        )
                        .transition(.opacity)
                    } else {
                        sceneConfigCard(
                            title: "夜间场景配置",
                            icon: "moon.stars.fill",
                            tint: palette.inkSecondary,
                            startHour: $store.nightStartHour,
                            themePackID: $store.nightThemePackID,
                            readerTheme: $store.nightReaderTheme,
                            shelfLayout: $store.nightShelfLayout,
                            shelfFullscreen: $store.nightShelfFullscreen,
                            isNightPeriod: true
                        )
                        .transition(.opacity)
                    }

                    if let appliedBanner {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(palette.accent)
                            Text(appliedBanner)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(palette.accent)
                        }
                        .padding(.horizontal, 6)
                    }

                    Button {
                        store.applyIfNeeded(themeManager: themeManager, settings: settings, force: true)
                        let periodLabel = store.currentPeriod() == .day ? "日间场景" : "夜间场景"
                        withAnimation(AppMotion.snappy) {
                            appliedBanner = "已立即应用当前时段：\(periodLabel)"
                        }
                    } label: {
                        Label("立即按当前时段生效", systemImage: "sparkles")
                            .frame(maxWidth: .infinity, minHeight: 46)
                    }
                    .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                    .padding(.top, 2)
                }

                ThemeAutoRulesSettingsSection()

                smartReadingAutomationCard
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("场景化自动换肤与布局")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .sheet(isPresented: $showTasteProfileSheet) {
            TasteProfileSettingsSheet()
        }
        .onAppear {
            selectedTab = (store.currentPeriod() == .day) ? .day : .night
        }
    }

    // MARK: - Enable Toggle Card

    private var smartReadingAutomationCard: some View {
        @Bindable var bindableSettings = settings
        return VStack(alignment: .leading, spacing: 14) {
            Label("阅读与书源智能规则", systemImage: "wand.and.stars")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)

            Toggle(isOn: $bindableSettings.autoSilentSourceFailover) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("断链自动静默借章补全")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                    Text("当前书源断章或乱码时，无感从其他启用源借用本章内容（不修改全书绑定）")
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                }
            }
            .tint(palette.accent)

            Divider().opacity(0.22)

            Toggle(isOn: $recapSettings.isEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("久违续读无剧透回顾")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                    Text("超过设定天数未读的书籍重新打开时，自动浮现前情速览卡片")
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                }
            }
            .tint(palette.accent)

            if recapSettings.isEnabled {
                Stepper(
                    "触发间隔：\(recapSettings.thresholdDays) 天未读",
                    value: $recapSettings.thresholdDays,
                    in: 1...30
                )
                .font(.caption.weight(.medium))
                .foregroundStyle(palette.inkSecondary)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            Divider().opacity(0.22)

            Stepper(
                "追更合刊单书上限：\(digestStore.maxChaptersPerBook) 章",
                value: $digestStore.maxChaptersPerBook,
                in: 1...5
            )
            .font(.caption.weight(.medium))
            .foregroundStyle(palette.inkSecondary)

            Divider().opacity(0.22)

            Button {
                showTasteProfileSheet = true
            } label: {
                HStack {
                    Label("个人口味画像与防雷过滤", systemImage: "line.3.horizontal.decrease.circle")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkMuted)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .studyCard(palette, cornerRadius: 20, showOrnament: false)
    }

    private var enableCard: some View {
        Toggle(isOn: $store.isEnabled.animation(AppMotion.snappy)) {
            VStack(alignment: .leading, spacing: 3) {
                Text("开启昼夜自动场景切换")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Text("按设定时段自动切换明暗主题空间、阅读纸张配色与书架展区布局")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
            }
        }
        .tint(palette.accent)
        .padding(16)
        .studyCard(palette, cornerRadius: 20, showOrnament: false)
    }

    // MARK: - 24h Day/Night Visual Timeline Card (2A Hero)

    private var timelineVisualCard: some View {
        let isCurrentlyDay = (store.currentPeriod() == .day)
        let dayStart = max(0, min(23, store.dayStartHour))
        let nightStart = max(0, min(23, store.nightStartHour))

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("24 小时昼夜时间轴", systemImage: "clock.arrow.2.circlepath")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                Spacer()
                HStack(spacing: 4) {
                    Image(systemName: isCurrentlyDay ? "sun.max.fill" : "moon.stars.fill")
                        .font(.caption2)
                    Text(isCurrentlyDay ? "当前：日间" : "当前：夜间")
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(palette.accent)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(palette.accent.opacity(0.12), in: Capsule())
            }

            // Segmented 24h bar
            GeometryReader { geo in
                let width = geo.size.width
                let dayFrac = CGFloat(dayStart) / 24.0
                let nightFrac = CGFloat(nightStart) / 24.0
                let nowX = max(5, min(width - 5, width * CGFloat(currentHourFraction)))

                ZStack(alignment: .leading) {
                    // Night base track
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [
                                    palette.inkMuted.opacity(palette.isDarkAppearance ? 0.36 : 0.22),
                                    palette.inkMuted.opacity(palette.isDarkAppearance ? 0.24 : 0.14)
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(height: 14)

                    // Day highlight span(s)
                    if dayStart < nightStart {
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [palette.accent.opacity(0.76), palette.accent],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: max(8, width * (nightFrac - dayFrac)), height: 14)
                            .offset(x: width * dayFrac)
                    } else if dayStart > nightStart {
                        // Wraps across midnight
                        Capsule()
                            .fill(palette.accent.opacity(0.88))
                            .frame(width: max(8, width * (1.0 - dayFrac)), height: 14)
                            .offset(x: width * dayFrac)
                        Capsule()
                            .fill(palette.accent.opacity(0.76))
                            .frame(width: max(8, width * nightFrac), height: 14)
                    }

                    // Live "now" indicator needle
                    Capsule()
                        .fill(palette.inkPrimary)
                        .frame(width: 3, height: 22)
                        .overlay(
                            Circle()
                                .fill(palette.accent)
                                .frame(width: 7, height: 7)
                                .offset(y: -11)
                        )
                        .offset(x: nowX - 1.5)
                }
                .frame(height: 24)
            }
            .frame(height: 24)

            // Time markers & summary pills
            HStack {
                Text("00:00")
                Spacer()
                Label(String(format: "日间 %02d:00", dayStart), systemImage: "sun.max.fill")
                    .foregroundStyle(palette.accent)
                Spacer()
                Label(String(format: "夜间 %02d:00", nightStart), systemImage: "moon.stars.fill")
                    .foregroundStyle(palette.inkSecondary)
                Spacer()
                Text("24:00")
            }
            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
            .foregroundStyle(palette.inkMuted)
        }
        .padding(16)
        .studyCard(palette, cornerRadius: 20, showOrnament: false)
    }

    // MARK: - Segmented Switcher

    private var periodSegmentedControl: some View {
        HStack(spacing: 6) {
            ForEach(PeriodTab.allCases) { tab in
                let selected = (selectedTab == tab)
                Button {
                    withAnimation(AppMotion.snappy) {
                        selectedTab = tab
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: tab == .day ? "sun.max.fill" : "moon.stars.fill")
                            .font(.caption.weight(.semibold))
                        Text(tab.rawValue)
                            .font(.subheadline.weight(selected ? .semibold : .medium))
                    }
                    .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkSecondary)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(palette.primaryButtonBg)
                                .matchedGeometryEffect(id: "scene-period-pill", in: periodNamespace)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .studyCard(palette, cornerRadius: 16, showOrnament: false)
    }

    // MARK: - Focused Single-Period Editor Card

    private func sceneConfigCard(
        title: String,
        icon: String,
        tint: Color,
        startHour: Binding<Int>,
        themePackID: Binding<String>,
        readerTheme: Binding<ReaderTheme>,
        shelfLayout: Binding<BookshelfLayoutMode>,
        shelfFullscreen: Binding<Bool>,
        isNightPeriod: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: icon)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(tint)
                        .frame(width: 30, height: 30)
                        .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                }
                Spacer()
                Picker("开始时间", selection: startHour) {
                    ForEach(0..<24, id: \.self) { hour in
                        Text(String(format: "%02d:00 起", hour)).tag(hour)
                    }
                }
                .pickerStyle(.menu)
                .tint(palette.accent)
            }

            Divider().opacity(0.25)

            configRow(icon: "paintpalette", label: "主题空间") {
                Picker("主题空间", selection: themePackID) {
                    Text("保持当前主题").tag("")
                    ForEach(themeManager.allPacks) { pack in
                        Text(pack.name).tag(pack.id)
                    }
                }
                .pickerStyle(.menu)
                .tint(palette.accent)
            }

            Divider().opacity(0.18).padding(.leading, 34)

            configRow(icon: "doc.richtext", label: "阅读纸张") {
                Picker("阅读纸张", selection: readerTheme) {
                    ForEach(ReaderTheme.allCases, id: \.self) { theme in
                        Text(theme.displayName).tag(theme)
                    }
                }
                .pickerStyle(.menu)
                .tint(palette.accent)
            }

            Divider().opacity(0.18).padding(.leading, 34)

            configRow(icon: "books.vertical", label: "书架展区") {
                Picker("书架展区", selection: shelfLayout) {
                    ForEach(BookshelfLayoutMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.menu)
                .tint(palette.accent)
            }

            if shelfLayout.wrappedValue.isInteractiveShowcase {
                Divider().opacity(0.18).padding(.leading, 34)

                HStack(spacing: 10) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkMuted)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("全屏沉浸展区")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                        Text("隐藏下方藏书网格，突出互动展区")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }
                    Spacer()
                    Toggle("", isOn: shelfFullscreen)
                        .labelsHidden()
                        .tint(palette.accent)
                }
            }

            if isNightPeriod {
                Divider().opacity(0.18).padding(.leading, 34)

                HStack(spacing: 10) {
                    Image(systemName: "eye.trianglebadge.exclamationmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkMuted)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("夜间自动开启护眼滤镜")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                        Text("切入夜间自动开启暖光护眼，日间自动恢复")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }
                    Spacer()
                    Toggle("", isOn: $store.nightEnableEyeCare)
                        .labelsHidden()
                        .tint(palette.accent)
                }

                Divider().opacity(0.18).padding(.leading, 34)

                configRow(icon: "moon.zzz", label: "夜间听书定时") {
                    Picker("夜间听书定时", selection: $store.nightSleepTimerMinutes) {
                        Text("不自动定时").tag(0)
                        Text("15 分钟").tag(15)
                        Text("30 分钟").tag(30)
                        Text("45 分钟").tag(45)
                        Text("60 分钟").tag(60)
                    }
                    .pickerStyle(.menu)
                    .tint(palette.accent)
                }

                Divider().opacity(0.18).padding(.leading, 34)

                configRow(icon: "cloud.rain", label: "夜间默认白噪音") {
                    Picker("夜间默认白噪音", selection: $store.nightAmbientSoundID) {
                        Text("保持当前").tag("")
                        ForEach(AmbientSoundItem.builtInItems) { item in
                            Text(item.name).tag(item.id)
                        }
                    }
                    .pickerStyle(.menu)
                    .tint(palette.accent)
                }
            }
        }
        .padding(16)
        .studyCard(palette, cornerRadius: 20, showOrnament: false)
    }

    private func configRow<Control: View>(
        icon: String,
        label: String,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkMuted)
                .frame(width: 24)
            Text(label)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(palette.inkPrimary)
            Spacer()
            control()
        }
    }
}
