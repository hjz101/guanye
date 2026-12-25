import SwiftData
import SwiftUI
import UIKit

// MARK: - Song-Dynasty Porcelain Glaze Tints (Palette-Harmonized, Zero Hardcoded Surfaces)

enum SettingsBentoGlaze: String, CaseIterable, Sendable {
    case roseAccent
    case parchmentAmber
    case celadonJade
    case twilightIndigo
    case plumLavender
    case skySlate

    /// Subtle translucent tint harmonized with `AppSkinPalette` & existing `HighlightInkColor` pigments
    /// so Light, Dark, and custom wallpaper themes stay high-contrast and cohesive.
    func tintColor(palette: AppSkinPalette) -> Color {
        switch self {
        case .roseAccent:
            return palette.accent
        case .parchmentAmber:
            return Color(uiColor: UIColor(hexString: HighlightInkColor.amber.rawValue) ?? UIColor(palette.accent))
        case .celadonJade:
            return Color(uiColor: UIColor(hexString: HighlightInkColor.celadon.rawValue) ?? UIColor(palette.accent))
        case .twilightIndigo:
            return Color(uiColor: UIColor(hexString: HighlightInkColor.indigo.rawValue) ?? UIColor(palette.accent))
        case .plumLavender:
            return palette.accent.opacity(0.85)
        case .skySlate:
            return Color(uiColor: UIColor(hexString: HighlightInkColor.indigo.rawValue) ?? UIColor(palette.accent))
        }
    }

    func washOpacity(isDark: Bool, reduceTransparency: Bool) -> Double {
        if reduceTransparency { return isDark ? 0.16 : 0.10 }
        return isDark ? 0.15 : 0.11
    }
}

// MARK: - Porcelain Luminous Glass Bento Card Modifier

private struct PorcelainBentoCardSurface: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    let palette: AppSkinPalette
    let glaze: SettingsBentoGlaze
    var cornerRadius: CGFloat = 24

    func body(content: Content) -> some View {
        let isDark = colorScheme == .dark
        let tint = glaze.tintColor(palette: palette)
        let wash = glaze.washOpacity(isDark: isDark, reduceTransparency: reduceTransparency)
        let baseOpacity: Double = reduceTransparency ? 0.96 : (isDark ? 0.78 : 0.84)

        content
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(palette.cardSurface.opacity(baseOpacity))

                    LinearGradient(
                        colors: [
                            tint.opacity(wash * 1.25),
                            tint.opacity(wash * 0.45),
                            palette.cardElevated.opacity(isDark ? 0.18 : 0.28)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                palette.cardElevated.opacity(isDark ? 0.36 : 0.90),
                                palette.cardBorder.opacity(isDark ? 0.45 : 0.55)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.9
                    )
            )
            .shadow(
                color: palette.shelfShadow.opacity(isDark ? 0.30 : 0.09),
                radius: 14,
                x: 0,
                y: 6
            )
    }
}

extension View {
    func porcelainBentoCard(_ palette: AppSkinPalette, glaze: SettingsBentoGlaze, cornerRadius: CGFloat = 24) -> some View {
        modifier(PorcelainBentoCardSurface(palette: palette, glaze: glaze, cornerRadius: cornerRadius))
    }
}

// MARK: - New Card 1 · 琉璃微光 Bento Dashboard View

struct SettingsBentoDashboardData: Equatable {
    let activeThemeName: String
    let autoSwitchDayNightPacks: Bool
    let themePreviewFilename: String?
    let fontDisplayName: String
    let fontSize: Int
    let eyeCareEnabled: Bool
    let enabledSourcesCount: Int
    let hasCustomAPI: Bool
    let voiceDisplayName: String
    let aiConfigured: Bool
    let activeRulesCount: Int
    let cloudSignedIn: Bool
    let cacheSizeText: String
    let hasDiagnosticAlert: Bool
    let todayMinutes: Int
}

struct SettingsBentoDashboardView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let palette: AppSkinPalette
    let data: SettingsBentoDashboardData
    @Binding var appLockEnabled: Bool
    let onOpenRoute: (SettingsView.SettingsDetailRoute) -> Void

    private let gridColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        VStack(spacing: 12) {
            // 1. Full-Width Hero Card: 外观与主题 (with layered dual-theme preview)
            AnyView(themeHeroCard)

            // 2. 2×2 Luminous Porcelain Bento Grid
            AnyView(
                LazyVGrid(columns: gridColumns, spacing: 12) {
                    bentoTileCard(
                        title: "阅读与排版",
                        subtitle: "\(data.fontDisplayName) \(data.fontSize) · \(data.eyeCareEnabled ? "护眼已开" : "护眼关闭")",
                        glaze: .parchmentAmber,
                        emblemText: "Aa",
                        symbolName: nil,
                        slot: nil,
                        route: .readingLayoutHub
                    )

                    bentoTileCard(
                        title: "书源与书库",
                        subtitle: "\(data.enabledSourcesCount) 启用 · \(data.hasCustomAPI ? "API" : "OPDS")",
                        glaze: .celadonJade,
                        emblemText: nil,
                        symbolName: "books.vertical.fill",
                        slot: .settingsSources,
                        route: .sourcesHub
                    )

                    bentoTileCard(
                        title: "听书与 AI 伴读",
                        subtitle: "\(data.voiceDisplayName) · \(data.aiConfigured ? "AI 已配" : "播客")",
                        glaze: .twilightIndigo,
                        emblemText: nil,
                        symbolName: "waveform",
                        slot: .settingsTTS,
                        route: .audioCompanionHub
                    )

                    bentoTileCard(
                        title: "排版与净化",
                        subtitle: data.activeRulesCount > 0 ? "\(data.activeRulesCount) 项规则启用" : "语境精排 · 净化",
                        glaze: .plumLavender,
                        emblemText: nil,
                        symbolName: "sparkles",
                        slot: .settingsReplace,
                        route: .rulesHub
                    )
                }
            )

            // 3. Full-Width Bottom Cloud, Storage, Privacy & Diagnostics Card
            AnyView(cloudAndSecurityCard)
        }
    }

    private var themeHeroCard: some View {
        Button {
            onOpenRoute(.themeStudio)
        } label: {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("外观与主题")
                        .font(.bookSerif(size: 19, weight: .bold))
                        .foregroundStyle(palette.settingsTitleColor)

                    Text("当前：\(data.activeThemeName) · \(data.autoSwitchDayNightPacks ? "昼夜双主题" : "昼夜换肤")")
                        .font(.caption)
                        .foregroundStyle(palette.settingsSubtitleColor)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                dualThemeLayeredPreview
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, minHeight: 96, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .porcelainBentoCard(palette, glaze: .roseAccent)
        }
        .buttonStyle(StudyCardPressStyle(pressedScale: 0.985))
    }

    private var dualThemeLayeredPreview: some View {
        ZStack(alignment: .bottomTrailing) {
            // Back peeking dark/accent card
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(palette.inkPrimary.opacity(colorScheme == .dark ? 0.24 : 0.84))
                .frame(width: 40, height: 40)
                .overlay(
                    Image(systemName: "sparkles")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.accent)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(palette.cardElevated.opacity(0.65), lineWidth: 0.8)
                )
                .offset(x: 6, y: 6)

            // Front main theme swatch / wallpaper thumbnail
            ZStack {
                LinearGradient(
                    colors: [
                        palette.canvasTop,
                        palette.accent.opacity(0.22),
                        palette.canvasBottom
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                if let filename = data.themePreviewFilename, !filename.isEmpty {
                    BentoThemeMiniThumbnail(filename: filename, assetStore: themeManager.assetStore)
                } else {
                    Image(systemName: "paintpalette.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(palette.accent)
                }
            }
            .frame(width: 54, height: 54)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(palette.cardElevated.opacity(0.9), lineWidth: 1.0)
            )
            .shadow(color: palette.shelfShadow.opacity(0.18), radius: 8, y: 4)
            .offset(x: -6, y: -4)
        }
        .frame(width: 68, height: 64)
    }

    private func bentoTileCard(
        title: String,
        subtitle: String,
        glaze: SettingsBentoGlaze,
        emblemText: String?,
        symbolName: String?,
        slot: ThemeIconSlot?,
        route: SettingsView.SettingsDetailRoute
    ) -> some View {
        let tint = glaze.tintColor(palette: palette)
        return Button {
            onOpenRoute(route)
        } label: {
            VStack(alignment: .leading, spacing: 14) {
                // Dimensional frosted circular medallion
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [
                                    tint.opacity(colorScheme == .dark ? 0.42 : 0.30),
                                    tint.opacity(colorScheme == .dark ? 0.18 : 0.14)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay(
                            Circle()
                                .strokeBorder(palette.cardElevated.opacity(colorScheme == .dark ? 0.38 : 0.85), lineWidth: 0.9)
                        )

                    if let emblemText {
                        Text(emblemText)
                            .font(.bookSerif(size: 19, weight: .bold))
                            .foregroundStyle(colorScheme == .dark ? palette.inkPrimary : tint)
                    } else if let slot {
                        ThemeSlotIconView(slot: slot, size: 19, weight: .semibold, customImageSize: 26)
                            .foregroundStyle(colorScheme == .dark ? palette.inkPrimary : tint)
                    } else if let symbolName {
                        Image(systemName: symbolName)
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(colorScheme == .dark ? palette.inkPrimary : tint)
                    }
                }
                .frame(width: 44, height: 44)
                .shadow(color: tint.opacity(colorScheme == .dark ? 0.25 : 0.14), radius: 8, y: 3)

                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(palette.settingsTitleColor)
                        .lineLimit(1)

                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(palette.settingsSubtitleColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 126, alignment: .topLeading)
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .porcelainBentoCard(palette, glaze: glaze)
        }
        .buttonStyle(StudyCardPressStyle(pressedScale: 0.975))
    }

    private var cloudAndSecurityCard: some View {
        let tint = SettingsBentoGlaze.skySlate.tintColor(palette: palette)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                Button {
                    onOpenRoute(.cloudStorageHub)
                } label: {
                    ZStack {
                        Circle()
                            .fill(tint.opacity(colorScheme == .dark ? 0.34 : 0.20))
                            .overlay(
                                Circle()
                                    .strokeBorder(palette.cardElevated.opacity(colorScheme == .dark ? 0.35 : 0.85), lineWidth: 0.8)
                            )
                        Image(systemName: data.cloudSignedIn ? "checkmark.icloud.fill" : "icloud.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(colorScheme == .dark ? palette.inkPrimary : tint)
                    }
                    .frame(width: 40, height: 40)
                }
                .buttonStyle(.plain)

                Spacer()

                // Inline Privacy Lock Capsule Toggle (matching 新版卡 1)
                HStack(spacing: 8) {
                    Text("隐私锁")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.settingsTitleColor)
                    Toggle("", isOn: $appLockEnabled)
                        .labelsHidden()
                        .tint(palette.accent)
                }
                .padding(.leading, 12)
                .padding(.trailing, 6)
                .padding(.vertical, 4)
                .liquidGlassSurface(palette, in: Capsule(), interactive: true)
            }

            HStack(alignment: .bottom) {
                Button {
                    onOpenRoute(.cloudStorageHub)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("云同步与传书存储")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(palette.settingsTitleColor)
                        Text("\(data.cloudSignedIn ? "观页云空间已登录" : "云空间 · iCloud · 本地备份") · \(data.cacheSizeText)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(palette.settingsSubtitleColor)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    onOpenRoute(.diagnosticLogs)
                } label: {
                    HStack(spacing: 4) {
                        if data.hasDiagnosticAlert {
                            Circle()
                                .fill(palette.destructiveInk)
                                .frame(width: 6, height: 6)
                        }
                        Text("日志")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(data.hasDiagnosticAlert ? palette.destructiveInk : palette.settingsSubtitleColor)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(palette.settingsSubtitleColor.opacity(0.7))
                    }
                    .padding(.horizontal, 10)
                    .frame(minHeight: 36)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("诊断与运行日志")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .porcelainBentoCard(palette, glaze: .skySlate)
    }
}

private struct BentoThemeMiniThumbnail: View {
    let filename: String
    let assetStore: ThemeAssetStore
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let img = image ?? assetStore.cachedThumbnail(named: filename, maxPixelSize: 160) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
            } else {
                Color.clear
            }
        }
        .task(id: filename) {
            if let cached = assetStore.cachedThumbnail(named: filename, maxPixelSize: 160) {
                image = cached
                return
            }
            let decoded = await ThemeAssetImagePipeline.shared.thumbnail(
                named: filename,
                maxPixelSize: 160,
                from: assetStore
            )
            if !Task.isCancelled {
                image = decoded
            }
        }
    }
}

// MARK: - Level-2 Consolidated Hub Pages (100% Feature Parity, Zero Clutter)

struct SettingsReadingAndLayoutHubView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager
    @State private var eyeCare = EyeCareSettingsStore.shared
    @State private var showTypographySheet = false

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                sectionHeader("正文与视觉")
                VStack(spacing: 0) {
                    Button {
                        showTypographySheet = true
                    } label: {
                        SettingsCompactRow(
                            palette: palette,
                            slot: .settingsTypography,
                            title: "默认正文排版与翻页",
                            badge: "\(settings.activeFontDisplayName) \(Int(settings.fontSize))",
                            accentBadge: true
                        )
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

                    Divider().opacity(0.28).padding(.leading, 44)

                    NavigationLink { EyeCareSettingsView() } label: {
                        SettingsCompactRow(
                            palette: palette,
                            slot: .settingsEyeCare,
                            title: "护眼模式与墨水屏",
                            badge: eyeCare.statusBadgeText,
                            accentBadge: eyeCare.isEnabled
                        )
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

                    Divider().opacity(0.28).padding(.leading, 44)

                    NavigationLink { SceneAutomationSettingsView() } label: {
                        SettingsCompactRow(
                            palette: palette,
                            slot: .settingsSceneAutomation,
                            title: "昼夜自动换肤与布局",
                            badge: SceneAutomationStore.shared.statusBadgeText,
                            accentBadge: SceneAutomationStore.shared.isEnabled
                        )
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

                    if UIDevice.current.userInterfaceIdiom == .pad {
                        Divider().opacity(0.28).padding(.leading, 44)
                        NavigationLink { IPadLayoutSettingsView() } label: {
                            SettingsCompactRow(
                                palette: palette,
                                systemImage: "ipad.landscape",
                                title: "iPad 大屏布局与交互",
                                badge: settings.ipadNavigationStyle.displayName
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))
                    }
                }
                .padding(.horizontal, 14)
                .groupedStudyCard(palette)
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 40)
            .adaptiveCenteredContent(maxWidth: AdaptiveLayoutMetrics.centeredFormMaxWidth)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("阅读与排版")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showTypographySheet) {
            ReaderSettingsSheet(showHeaderPreview: true) {}
                .presentationDetents([.height(580), .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
        }
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(palette.inkMuted)
            .padding(.horizontal, 4)
    }
}

struct SettingsSourcesHubView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(CustomAPIConfigStore.self) private var apiConfig
    @Environment(ThemeManager.self) private var themeManager
    @Query private var bookSources: [BookSourceRecord]

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var enabledSourcesCount: Int {
        bookSources.filter(\.enabled).count
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                sectionHeader("内容来源与接口")
                VStack(spacing: 0) {
                    NavigationLink { BookSourceManagerView() } label: {
                        SettingsCompactRow(
                            palette: palette,
                            slot: .settingsSources,
                            title: "开源书源 3.0",
                            badge: "\(enabledSourcesCount) 启用",
                            accentBadge: enabledSourcesCount > 0
                        )
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

                    Divider().opacity(0.28).padding(.leading, 44)

                    NavigationLink { OPDSCatalogListView() } label: {
                        SettingsCompactRow(
                            palette: palette,
                            slot: .settingsOPDS,
                            title: "私有书库 OPDS",
                            badge: "HTTPS"
                        )
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

                    Divider().opacity(0.28).padding(.leading, 44)

                    NavigationLink { CustomAPISettingsView() } label: {
                        SettingsCompactRow(
                            palette: palette,
                            slot: .settingsAPI,
                            title: "自有后端 API",
                            badge: apiConfig.baseURL.isEmpty ? "未配置" : "已连接",
                            accentBadge: !apiConfig.baseURL.isEmpty
                        )
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))
                }
                .padding(.horizontal, 14)
                .groupedStudyCard(palette)
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 40)
            .adaptiveCenteredContent(maxWidth: AdaptiveLayoutMetrics.centeredFormMaxWidth)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("书源与书库")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(palette.inkMuted)
            .padding(.horizontal, 4)
    }
}

struct SettingsAudioAndCompanionHubView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager
    @Environment(TTSPlayer.self) private var ttsPlayer
    @State private var aiCompanion = AIReadingCompanionStore.shared

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        let modelBadge = aiCompanion.modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                sectionHeader("听书与智能伴读")
                AnyView(
                    VStack(spacing: 0) {
                        NavigationLink { TTSEngineConfigView() } label: {
                            SettingsCompactRow(
                                palette: palette,
                                slot: .settingsTTS,
                                title: "听书引擎与 AI 语音",
                                badge: ttsPlayer.selectedVoiceDisplayName,
                                accentBadge: ttsPlayer.engineConfig.activeEngine != .system
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

                        Divider().opacity(0.28).padding(.leading, 44)

                        NavigationLink { AICompanionSettingsView() } label: {
                            SettingsCompactRow(
                                palette: palette,
                                slot: .settingsAI,
                                title: "AI 伴读助手",
                                badge: aiCompanion.isConfigured ? (modelBadge.isEmpty ? "已配置" : modelBadge) : "未配置",
                                accentBadge: aiCompanion.isConfigured
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))
                    }
                    .padding(.horizontal, 14)
                    .groupedStudyCard(palette)
                )

                sectionHeader("书房手账与摘录")
                AnyView(
                    VStack(spacing: 0) {
                        NavigationLink { ReadingStatsView() } label: {
                            SettingsCompactRow(
                                palette: palette,
                                systemImage: "chart.bar.xaxis",
                                title: "阅读手账与统计"
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

                        Divider().opacity(0.28).padding(.leading, 44)

                        NavigationLink { ReadingNotesLibraryView() } label: {
                            SettingsCompactRow(
                                palette: palette,
                                slot: .settingsNotes,
                                title: "书房摘录与划线本"
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))
                    }
                    .padding(.horizontal, 14)
                    .groupedStudyCard(palette)
                )
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 40)
            .adaptiveCenteredContent(maxWidth: AdaptiveLayoutMetrics.centeredFormMaxWidth)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("听书与 AI 伴读")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(palette.inkMuted)
            .padding(.horizontal, 4)
    }
}

struct SettingsRulesAndPurificationHubView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager
    @Query private var replaceRules: [ReplaceRule]
    @State private var highlightRuleStore = HighlightRuleStore.shared
    @State private var contextualStore = ContextualTypesettingStore.shared

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var enabledReplaceCount: Int {
        replaceRules.filter(\.isEnabled).count
    }

    var body: some View {
        let readerPaper = themeManager.effectiveReaderPack(for: settings.effectiveIsDark ? .dark : .light).readerPaper
        let activeContextual = contextualStore.enabledFeatureCount(themePaper: readerPaper)

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                sectionHeader("文本净化与标注")
                VStack(spacing: 0) {
                    NavigationLink { ReplaceRulesView() } label: {
                        SettingsCompactRow(
                            palette: palette,
                            slot: .settingsReplace,
                            title: "正文净化规则",
                            badge: "\(enabledReplaceCount) 启用",
                            accentBadge: enabledReplaceCount > 0
                        )
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

                    Divider().opacity(0.28).padding(.leading, 44)

                    NavigationLink { HighlightRulesView() } label: {
                        SettingsCompactRow(
                            palette: palette,
                            slot: .settingsHighlight,
                            title: "正文高亮规则",
                            badge: "\(highlightRuleStore.enabledCount) 启用",
                            accentBadge: highlightRuleStore.enabledCount > 0
                        )
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))
                }
                .padding(.horizontal, 14)
                .groupedStudyCard(palette)

                sectionHeader("智能精排")
                VStack(spacing: 0) {
                    NavigationLink { ContextualTypesettingView() } label: {
                        SettingsCompactRow(
                            palette: palette,
                            slot: .settingsContextualTypesetting,
                            title: "语境排版",
                            badge: contextualStore.statusBadgeText(themePaper: readerPaper),
                            accentBadge: activeContextual > 0
                        )
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

                    Divider().opacity(0.28).padding(.leading, 44)

                    NavigationLink { WebNovelSmartFormatSettingsView() } label: {
                        SettingsCompactRow(
                            palette: palette,
                            slot: .settingsSmartFormat,
                            title: "网文智能排版净化",
                            badge: WebNovelSmartFormatStore.shared.statusBadgeText,
                            accentBadge: WebNovelSmartFormatStore.shared.isEnabled
                        )
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))
                }
                .padding(.horizontal, 14)
                .groupedStudyCard(palette)
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 40)
            .adaptiveCenteredContent(maxWidth: AdaptiveLayoutMetrics.centeredFormMaxWidth)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("排版与净化")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(palette.inkMuted)
            .padding(.horizontal, 4)
    }
}

struct SettingsCloudAndStorageHubView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager
    @State private var cacheBytes: Int64 = 0

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                sectionHeader("云同步与备份")
                AnyView(
                    VStack(spacing: 0) {
                        NavigationLink { GuanyeCloudSpaceView() } label: {
                            SettingsCompactRow(
                                palette: palette,
                                slot: .settingsICloud,
                                title: "观页云空间",
                                badge: ThemeStoreClient.shared.hubUser != nil ? "已登录" : "跨端同步",
                                accentBadge: true
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

                        Divider().opacity(0.28).padding(.leading, 44)

                        NavigationLink { CloudKitSyncSettingsView() } label: {
                            SettingsCompactRow(
                                palette: palette,
                                slot: .settingsICloud,
                                title: "iCloud 跨设备同步",
                                badge: CloudKitSyncService.shared.isEnabled ? "已开启" : "未开启",
                                accentBadge: CloudKitSyncService.shared.isEnabled
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

                        Divider().opacity(0.28).padding(.leading, 44)

                        NavigationLink { WebDAVSettingsView() } label: {
                            SettingsCompactRow(
                                palette: palette,
                                slot: .settingsWebDAV,
                                title: "WebDAV 云备份",
                                badge: "配置"
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

                        Divider().opacity(0.28).padding(.leading, 44)

                        NavigationLink { LocalBackupTimeMachineView() } label: {
                            SettingsCompactRow(
                                palette: palette,
                                slot: .settingsTimeMachine,
                                title: "本地备份与时光机",
                                badge: ".guanyebackup"
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))
                    }
                    .padding(.horizontal, 14)
                    .groupedStudyCard(palette)
                )

                sectionHeader("传书、下载与缓存")
                AnyView(
                    VStack(spacing: 0) {
                        NavigationLink { WiFiTransferView() } label: {
                            SettingsCompactRow(
                                palette: palette,
                                slot: .settingsWiFi,
                                title: "局域网 Wi-Fi 传书",
                                badge: "开启",
                                accentBadge: true
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

                        Divider().opacity(0.28).padding(.leading, 44)

                        NavigationLink { OfflineDownloadCenterView() } label: {
                            SettingsCompactRow(
                                palette: palette,
                                slot: .settingsDownloads,
                                title: "离线下载中心",
                                badge: "队列"
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

                        Divider().opacity(0.28).padding(.leading, 44)

                        Menu {
                            ForEach(0...ReaderSettingsStore.maxChapterPreloadCount, id: \.self) { count in
                                Button {
                                    settings.chapterPreloadCount = count
                                } label: {
                                    let label = count == 0 ? "关闭（不自动预缓存）" : "缓存 \(count) 章"
                                    if settings.chapterPreloadCount == count {
                                        Label(label, systemImage: "checkmark")
                                    } else {
                                        Text(label)
                                    }
                                }
                            }
                        } label: {
                            SettingsCompactRow(
                                palette: palette,
                                slot: .settingsChapterCache,
                                title: "章节预加载缓存",
                                badge: settings.chapterPreloadBadgeText,
                                accentBadge: settings.chapterPreloadCount > 0,
                                trailingIcon: "chevron.up.chevron.down",
                                insideMenu: true
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

                        Divider().opacity(0.28).padding(.leading, 44)

                        NavigationLink { CacheStorageView() } label: {
                            SettingsCompactRow(
                                palette: palette,
                                slot: .settingsStorage,
                                title: "缓存与存储空间",
                                badge: ByteCountFormatter.string(fromByteCount: cacheBytes, countStyle: .file)
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))
                    }
                    .padding(.horizontal, 14)
                    .groupedStudyCard(palette)
                )
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 40)
            .adaptiveCenteredContent(maxWidth: AdaptiveLayoutMetrics.centeredFormMaxWidth)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("云同步与传书存储")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            cacheBytes = await Task.detached(priority: .utility) {
                CoverImageCache.shared.diskCacheSizeBytes() + AudioEpisodeCache.shared.diskCacheSizeBytes()
            }.value
        }
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(palette.inkMuted)
            .padding(.horizontal, 4)
    }
}
