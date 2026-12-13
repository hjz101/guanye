import SwiftUI

/// Settings screen for scheduled Day/Night scene automation (theme pack, paper theme,
/// and bookshelf showcase layout + fullscreen mode).
struct SceneAutomationSettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager
    @Environment(ReaderSettingsStore.self) private var settings

    @State private var store = SceneAutomationStore.shared
    @State private var appliedBanner: String?

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                enableCard

                if store.isEnabled {
                    sceneConfigCard(
                        title: "日间场景",
                        icon: "sun.max.fill",
                        startHour: $store.dayStartHour,
                        themePackID: $store.dayThemePackID,
                        readerTheme: $store.dayReaderTheme,
                        shelfLayout: $store.dayShelfLayout,
                        shelfFullscreen: $store.dayShelfFullscreen
                    )

                    sceneConfigCard(
                        title: "夜间场景",
                        icon: "moon.stars.fill",
                        startHour: $store.nightStartHour,
                        themePackID: $store.nightThemePackID,
                        readerTheme: $store.nightReaderTheme,
                        shelfLayout: $store.nightShelfLayout,
                        shelfFullscreen: $store.nightShelfFullscreen
                    )

                    if let appliedBanner {
                        Text(appliedBanner)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 4)
                    }

                    Button {
                        store.applyIfNeeded(themeManager: themeManager, settings: settings, force: true)
                        let periodLabel = store.currentPeriod() == .day ? "日间场景" : "夜间场景"
                        appliedBanner = "已立即应用当前时段：\(periodLabel)"
                    } label: {
                        Label("立即按当前时段生效", systemImage: "sparkles")
                            .frame(maxWidth: .infinity, minHeight: 46)
                    }
                    .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                }
            }
            .padding(18)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("场景化自动换肤与布局")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
    }

    private var enableCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: $store.isEnabled) {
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
        }
        .padding(16)
        .groupedStudyCard(palette)
    }

    private func sceneConfigCard(
        title: String,
        icon: String,
        startHour: Binding<Int>,
        themePackID: Binding<String>,
        readerTheme: Binding<ReaderTheme>,
        shelfLayout: Binding<BookshelfLayoutMode>,
        shelfFullscreen: Binding<Bool>
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(title, systemImage: icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.accent)
                Spacer()
                Picker("开始时间", selection: startHour) {
                    ForEach(0..<24, id: \.self) { hour in
                        Text(String(format: "%02d:00 起", hour)).tag(hour)
                    }
                }
                .pickerStyle(.menu)
                .tint(palette.inkPrimary)
            }

            Divider().opacity(0.3)

            HStack {
                Text("主题空间")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                Spacer()
                Picker("主题空间", selection: themePackID) {
                    Text("保持当前主题").tag("")
                    ForEach(themeManager.allPacks) { pack in
                        Text(pack.name).tag(pack.id)
                    }
                }
                .pickerStyle(.menu)
                .tint(palette.accent)
            }

            HStack {
                Text("阅读纸张")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                Spacer()
                Picker("阅读纸张", selection: readerTheme) {
                    ForEach(ReaderTheme.allCases, id: \.self) { theme in
                        Text(theme.displayName).tag(theme)
                    }
                }
                .pickerStyle(.menu)
                .tint(palette.accent)
            }

            HStack {
                Text("书架展区")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                Spacer()
                Picker("书架展区", selection: shelfLayout) {
                    ForEach(BookshelfLayoutMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.menu)
                .tint(palette.accent)
            }

            if shelfLayout.wrappedValue.isInteractiveShowcase {
                Toggle("全屏沉浸展区（隐藏下方藏书网格）", isOn: shelfFullscreen)
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .tint(palette.accent)
            }
        }
        .padding(16)
        .groupedStudyCard(palette)
    }
}
