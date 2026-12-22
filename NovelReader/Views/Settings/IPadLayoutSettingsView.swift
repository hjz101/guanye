import SwiftUI

/// Dedicated iPad & wide-screen layout settings: navigation style, reading line measure,
/// automatic landscape manga spreads, companion sidebar behavior, wallpaper landscape framing,
/// Apple Pencil direct highlight, and external keyboard shortcut reference.
struct IPadLayoutSettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        ZStack {
            StudyCanvasBackgroundView(palette: palette).ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    navigationCard
                    readingCard
                    wallpaperAndPencilCard
                    shortcutsReferenceCard
                }
                .adaptiveCenteredContent(maxWidth: 740)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .padding(.bottom, 60)
            }
        }
        .navigationTitle("iPad 大屏布局与交互")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var navigationCard: some View {
        @Bindable var bindableSettings = settings
        return VStack(alignment: .leading, spacing: 12) {
            sectionTitle("宽屏导航样式", subtitle: "窗口宽度 ≥ 820pt 时生效，分屏变窄自动回退紧凑底部栏")

            Picker("导航样式", selection: $bindableSettings.ipadNavigationStyle) {
                ForEach(IPadNavigationStyle.allCases) { style in
                    Label(style.displayName, systemImage: style.systemImage).tag(style)
                }
            }
            .pickerStyle(.segmented)
        }
        .padding(16)
        .groupedStudyCard(palette)
    }

    private var readingCard: some View {
        @Bindable var bindableSettings = settings
        return VStack(alignment: .leading, spacing: 14) {
            sectionTitle("阅读与漫画大屏排版", subtitle: "兼顾竖屏专注阅读与横屏双页浏览")

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("单栏阅读行宽上限")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                    Spacer()
                    Text(settings.readerSingleColumnWidthMode.displayName)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(palette.inkMuted)
                }
                Picker("单栏行宽", selection: $bindableSettings.readerSingleColumnWidthMode) {
                    ForEach(ReaderSingleColumnWidthMode.allCases) { mode in
                        Text(mode.shortName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            }

            Divider().opacity(0.3)

            Toggle(isOn: $bindableSettings.landscapeDualColumnEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("小说横屏双栏摊开")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                    Text("宽屏横放自动呈左右书页双栏，竖放自动回归单栏")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
            }
            .tint(palette.accent)

            Divider().opacity(0.3)

            Toggle(isOn: $bindableSettings.mangaAutoDoublePageInLandscape) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("漫画横屏自动双页")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                    Text("横屏宽幅自动双页跨页并避开宽幅跨页图，转竖屏自动回单页")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
            }
            .tint(palette.accent)

            Divider().opacity(0.3)

            Toggle(isOn: $bindableSettings.readerCompanionSidebarRememberOpen) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("记住右侧伴读侧栏展开状态")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                    Text("下次打开书籍时自动保持侧栏（可拖左缘调节宽度 300–480pt）")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
            }
            .tint(palette.accent)

            HStack(spacing: 12) {
                Text("伴读侧栏宽度")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.inkSecondary)
                Slider(
                    value: $bindableSettings.readerCompanionSidebarWidth,
                    in: Double(AdaptiveLayoutMetrics.companionSidebarMinWidth)...Double(AdaptiveLayoutMetrics.companionSidebarMaxWidth),
                    step: 10
                )
                .tint(palette.accent)
                Text("\(Int(settings.readerCompanionSidebarWidth))pt")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(palette.inkMuted)
                    .frame(width: 44, alignment: .trailing)
            }
        }
        .padding(16)
        .groupedStudyCard(palette)
    }

    private var wallpaperAndPencilCard: some View {
        @Bindable var bindableSettings = settings
        return VStack(alignment: .leading, spacing: 14) {
            sectionTitle("壁纸横屏防裁切与 Apple Pencil", subtitle: "适配 9:19.5 竖版主题壁纸与手写笔批注")

            VStack(alignment: .leading, spacing: 8) {
                ForEach(LandscapeWallpaperFitMode.allCases) { mode in
                    let isSelected = settings.landscapeWallpaperFitMode == mode
                    Button {
                        withAnimation(AppMotion.snappy) {
                            settings.landscapeWallpaperFitMode = mode
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(isSelected ? palette.accent : palette.inkMuted)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(mode.displayName)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(palette.inkPrimary)
                                Text(mode.subtitle)
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                            }
                            Spacer()
                        }
                        .padding(.vertical, 6)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .ipadHoverHighlight()
                }
            }

            Divider().opacity(0.3)

            Toggle(isOn: $bindableSettings.pencilDirectHighlightEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Apple Pencil 直接划线批注")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                    Text("阅读时用 Pencil 划过正文直接弹出高亮与笔记，手指仍正常翻页")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
            }
            .tint(palette.accent)
        }
        .padding(16)
        .groupedStudyCard(palette)
    }

    private var shortcutsReferenceCard: some View {
        let items: [(String, String)] = [
            ("⌘ 1 ~ 4", "快速切换书架 / 发现 / 手账 / 设置"),
            ("⌘ F", "全局搜索 / 阅读器内全文搜索"),
            ("⌘ L", "阅读器左侧目录侧栏展开或收起"),
            ("⌘ B", "阅读器右侧伴读侧栏展开或收起"),
            ("⌘ ,", "弹出阅读排版设置浮卡"),
            ("⌘ + / ⌘ -", "快速增大或减小阅读字号"),
            ("Space / ← / →", "翻页 / 3D 书脊左右切书"),
            ("Esc", "收起面板或退出当前阅读")
        ]
        return VStack(alignment: .leading, spacing: 10) {
            sectionTitle("外接键盘快捷键与多窗口", subtitle: "书架长按书籍封面可选「在新窗口打开」并排阅读两本书")
            ForEach(items, id: \.0) { keys, desc in
                HStack(spacing: 12) {
                    Text(keys)
                        .font(.caption.monospaced().weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .frame(minWidth: 96, alignment: .center)
                    Text(desc)
                        .font(.caption)
                        .foregroundStyle(palette.inkPrimary)
                    Spacer()
                }
            }
        }
        .padding(16)
        .groupedStudyCard(palette)
    }

    private func sectionTitle(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)
        }
    }
}
