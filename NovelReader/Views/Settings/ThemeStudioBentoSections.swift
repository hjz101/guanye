import SwiftUI

// MARK: - Theme Studio Rose-Glaze Porcelain Hero Card

struct ThemeStudioPorcelainHeroCard: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let pack: ThemePack
    let palette: AppSkinPalette
    let isDualDayNightEnabled: Bool
    let hasDedicatedReaderPack: Bool
    let onOpenCanvas: () -> Void
    let onOpenFullscreenPreview: () -> Void

    private var lightPreviewFilename: String? {
        let badge = pack.chrome.themeBadgeImageFilename?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let badge, !badge.isEmpty { return badge }
        return pack.chrome.resolvedBackgroundImageFilename(isDark: false)
    }

    private var darkPreviewFilename: String? {
        pack.chrome.resolvedBackgroundImageFilename(isDark: true)
    }

    private var statusSubtitle: String {
        var parts: [String] = []
        parts.append(isDualDayNightEnabled ? "日/夜双主题" : "单主题模式")
        let hasWallpaper = pack.chrome.backgroundImageFilename != nil
            || pack.chrome.darkBackgroundImageFilename != nil
            || !pack.chrome.tabWallpaperOverrides.isEmpty
        if hasWallpaper {
            parts.append(pack.chrome.canvasGlowIntensity > 0.01 ? "壁纸与光晕已启用" : "已配置壁纸")
        } else if hasDedicatedReaderPack {
            parts.append("独立阅读主题")
        } else {
            parts.append("原生清朗画布")
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 7) {
                        Text(pack.name)
                            .font(.bookSerif(size: 20, weight: .bold))
                            .foregroundStyle(palette.settingsTitleColor)
                            .lineLimit(1)

                        Text("当前生效")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(palette.accent.opacity(0.14), in: Capsule())
                            .fixedSize()
                    }

                    Text(statusSubtitle)
                        .font(.caption)
                        .foregroundStyle(palette.settingsSubtitleColor)
                        .lineLimit(1)
                }

                HStack(spacing: 8) {
                    Button(action: onOpenCanvas) {
                        Label("画布直改", systemImage: "wand.and.stars")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 34)
                            .contentShape(Capsule())
                            .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.96))

                    Button(action: onOpenFullscreenPreview) {
                        Label("全屏预览", systemImage: "eye")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 34)
                            .contentShape(Capsule())
                            .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.96))
                }
            }

            Spacer(minLength: 4)

            dualPhoneSpecimenPreview
                .onTapGesture(perform: onOpenFullscreenPreview)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .porcelainBentoCard(palette, glaze: .roseAccent)
    }

    private var dualPhoneSpecimenPreview: some View {
        let lightPal = AppSkinPalette.palette(for: pack, colorScheme: .light)
        let darkPal = AppSkinPalette.palette(for: pack, colorScheme: .dark)

        return ZStack(alignment: .bottomTrailing) {
            // Peeking Dark-mode miniature phone screen
            ZStack {
                LinearGradient(
                    colors: [darkPal.canvasTop, darkPal.canvasBottom],
                    startPoint: .top,
                    endPoint: .bottom
                )
                if let darkFile = darkPreviewFilename, !darkFile.isEmpty {
                    BentoThemeMiniThumbnail(filename: darkFile, assetStore: themeManager.assetStore)
                        .opacity(0.85)
                }
                VStack(spacing: 3) {
                    Capsule().fill(darkPal.inkPrimary.opacity(0.35)).frame(width: 12, height: 2.5)
                    Spacer()
                    Circle().fill(darkPal.accent).frame(width: 7, height: 7)
                }
                .padding(.vertical, 6)
            }
            .frame(width: 34, height: 64)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(palette.inkPrimary.opacity(colorScheme == .dark ? 0.45 : 0.65), lineWidth: 1.4)
            )
            .offset(x: 4, y: 2)

            // Front Light-mode miniature phone screen
            ZStack {
                LinearGradient(
                    colors: [lightPal.canvasTop, lightPal.canvasBottom],
                    startPoint: .top,
                    endPoint: .bottom
                )
                if let lightFile = lightPreviewFilename, !lightFile.isEmpty {
                    BentoThemeMiniThumbnail(filename: lightFile, assetStore: themeManager.assetStore)
                } else {
                    Image(systemName: "paintpalette.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(lightPal.accent)
                }
                VStack {
                    Capsule().fill(lightPal.inkPrimary.opacity(0.75)).frame(width: 14, height: 3)
                    Spacer()
                }
                .padding(.top, 4)
            }
            .frame(width: 44, height: 78)
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(palette.inkPrimary.opacity(colorScheme == .dark ? 0.55 : 0.78), lineWidth: 1.6)
            )
            .shadow(color: palette.shelfShadow.opacity(0.22), radius: 8, y: 4)
            .offset(x: -18, y: 0)
        }
        .frame(width: 68, height: 80)
    }
}

// MARK: - Theme Studio Complete Porcelain Bento Layout

struct ThemeStudioBentoBodyView: View {
    let pack: ThemePack
    let palette: AppSkinPalette
    let totalPackCount: Int
    let storeSummary: String
    let hasStoreUpdates: Bool
    let isCheckingUpdates: Bool
    let storageText: String
    let isLiveBridgeRunning: Bool
    let onOpenCanvas: (ThemePack) -> Void
    let onOpenFullscreenPreview: () -> Void
    let onCreateFromWallpaper: () -> Void
    let onImportFiles: () -> Void
    let onExportPack: (ThemePack) -> Void
    let onExportPreset: (ThemePack) -> Void
    let onDeletePack: (ThemePack) -> Void
    let onCheckUpdates: () -> Void
    let onPublishCurrentPack: () -> Void

    private let twoColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    private let threeColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    private var iconCount: Int { pack.iconOverrides.count }

    private var autoRuleActive: Bool {
        (ThemeAutoRuleStore.shared.isEnabled && ThemeAutoRuleStore.shared.rules.contains(where: \.isEnabled))
            || SceneAutomationStore.shared.isEnabled
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // 1. Core 2-Column Bento: 主题切换 | 在线主题广场
            AnyView(
                LazyVGrid(columns: twoColumns, spacing: 12) {
                    NavigationLink {
                        ThemeSwitcherGridView(
                            onOpenCanvas: onOpenCanvas,
                            onCreateFromWallpaper: onCreateFromWallpaper,
                            onImportFiles: onImportFiles,
                            onExportPack: onExportPack,
                            onExportPreset: onExportPreset,
                            onDeletePack: onDeletePack
                        )
                    } label: {
                        PorcelainHubTileLabel(
                            palette: palette,
                            glaze: .roseAccent,
                            title: "主题切换",
                            subtitle: "已装 \(totalPackCount) 套 · 长按管理",
                            slot: .themeSwitcher
                        )
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.975))

                    NavigationLink {
                        ThemeOnlineStoreView()
                    } label: {
                        PorcelainHubTileLabel(
                            palette: palette,
                            glaze: .roseAccent,
                            title: "在线主题广场",
                            subtitle: storeSummary,
                            slot: .themeOnlineStore,
                            isActive: hasStoreUpdates ? true : nil
                        )
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.975))
                }
            )

            // 2. 外观精装 (2×2 Rose-Glaze Porcelain Bento Grid)
            sectionHeader("外观精装")
            AnyView(
                LazyVGrid(columns: twoColumns, spacing: 12) {
                    NavigationLink {
                        ThemeStudioSurfacesHubView()
                    } label: {
                        PorcelainHubTileLabel(
                            palette: palette,
                            glaze: .roseAccent,
                            title: "壁纸与卡片",
                            subtitle: "壁纸 · 九宫格 · 字体",
                            slot: .themePageWallpaper
                        )
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.975))

                    NavigationLink {
                        ThemeStudioReaderBookshelfHubView(pack: pack)
                    } label: {
                        PorcelainHubTileLabel(
                            palette: palette,
                            glaze: .roseAccent,
                            title: "阅读与书架",
                            subtitle: "正文 · 书架 · 详情页",
                            slot: .themeReaderStyle
                        )
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.975))

                    NavigationLink {
                        ThemeStudioIconsMotionHubView(pack: pack)
                    } label: {
                        PorcelainHubTileLabel(
                            palette: palette,
                            glaze: .roseAccent,
                            title: "图标与动效",
                            subtitle: iconCount > 0 ? "\(iconCount)/\(ThemeIconSlot.allCases.count) 槽 · 启动 · 白噪音" : "\(ThemeIconSlot.allCases.count) 槽位 · 启动 · 白噪音",
                            slot: .themeTabIcons
                        )
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.975))

                    NavigationLink {
                        ThemeStudioAutoRemixHubView()
                    } label: {
                        PorcelainHubTileLabel(
                            palette: palette,
                            glaze: .roseAccent,
                            title: "换肤与混搭",
                            subtitle: "自动规则 · 自由拼装",
                            slot: .settingsSceneAutomation,
                            isActive: autoRuleActive ? true : nil
                        )
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.975))
                }
            )

            // 3. 创作与素材 (3-Column Porcelain Mini Cards)
            sectionHeader("创作与素材")
            AnyView(
                LazyVGrid(columns: threeColumns, spacing: 10) {
                    NavigationLink {
                        ThemeAssetLibraryView()
                    } label: {
                        PorcelainHubMiniTileLabel(
                            palette: palette,
                            glaze: .roseAccent,
                            title: "素材库",
                            subtitle: storageText,
                            slot: .themeAssetLibrary
                        )
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.97))

                    Button(action: onCreateFromWallpaper) {
                        PorcelainHubMiniTileLabel(
                            palette: palette,
                            glaze: .roseAccent,
                            title: "照片生成",
                            subtitle: "自动取色",
                            slot: .themePhotoWizard
                        )
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.97))

                    Button(action: onImportFiles) {
                        PorcelainHubMiniTileLabel(
                            palette: palette,
                            glaze: .roseAccent,
                            title: "导入包",
                            subtitle: ".qtheme",
                            slot: .themeImportPack
                        )
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.97))
                }
            )

            // 4. Bottom Compact Twin-Split Glass Card (AI 实时联调 · MCP | AI 创作指南 >)
            AnyView(aiStudioFooterBar)
        }
    }

    private var aiStudioFooterBar: some View {
        HStack(spacing: 0) {
            NavigationLink {
                ThemeLiveBridgeView()
            } label: {
                HStack(spacing: 8) {
                    PorcelainHubStatusDot(
                        palette: palette,
                        glaze: isLiveBridgeRunning ? .celadonJade : .roseAccent,
                        isActive: isLiveBridgeRunning
                    )
                    Text("AI 实时联调 · MCP")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.settingsTitleColor)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .padding(.horizontal, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Rectangle()
                .fill(palette.cardBorder.opacity(0.55))
                .frame(width: 0.8, height: 22)

            NavigationLink {
                ThemeAIGuideView()
            } label: {
                HStack(spacing: 4) {
                    Text("AI 创作指南")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.settingsTitleColor)
                        .lineLimit(1)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(palette.settingsSubtitleColor.opacity(0.75))
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .porcelainBentoCard(palette, glaze: .roseAccent, cornerRadius: 20)
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(palette.inkMuted)
            .padding(.horizontal, 4)
    }
}

// MARK: - 4 Clean Rose-Glaze Theme Studio Sub-Hubs (Zero Feature Loss)

struct ThemeStudioSurfacesHubView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    private let twoColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        let pack = themeManager.effectivePack(for: colorScheme)
        let hasWallpaper = pack.chrome.backgroundImageFilename != nil
            || pack.chrome.darkBackgroundImageFilename != nil
            || !pack.chrome.tabWallpaperOverrides.isEmpty
        let wallpaperSummary = hasWallpaper
            ? (pack.chrome.canvasGlowIntensity > 0.01 ? "壁纸 + 光晕" : "已配置壁纸")
            : (pack.chrome.canvasGlowIntensity > 0.01 ? "混色光晕 \(Int(pack.chrome.canvasGlowIntensity * 100))%" : "原生清朗")

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                AnyView(
                    NavigationLink { ThemePageBackgroundView() } label: {
                        PorcelainHubHeroLabel(
                            palette: palette,
                            glaze: .roseAccent,
                            title: "页面壁纸与混色光晕",
                            subtitle: wallpaperSummary,
                            slot: .themePageWallpaper,
                            statusActive: hasWallpaper
                        )
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.985))
                )

                AnyView(
                    LazyVGrid(columns: twoColumns, spacing: 12) {
                        NavigationLink { ThemeCardAppearanceView() } label: {
                            PorcelainHubTileLabel(
                                palette: palette,
                                glaze: .roseAccent,
                                title: "卡片背景与九宫格",
                                subtitle: pack.chrome.settingsCard.visualBackgroundMode.displayName,
                                slot: .themeCardAppearance,
                                trailingSymbol: "chevron.right"
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.975))

                        NavigationLink { ThemeGlobalFontView() } label: {
                            PorcelainHubTileLabel(
                                palette: palette,
                                glaze: .roseAccent,
                                title: "全局字体",
                                subtitle: AppGlobalFontStore.shared.currentDisplayName,
                                slot: .themeGlobalFont,
                                trailingSymbol: "chevron.right"
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.975))
                    }
                )
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 40)
            .adaptiveCenteredContent(maxWidth: AdaptiveLayoutMetrics.centeredFormMaxWidth)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("壁纸与卡片")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct ThemeStudioReaderBookshelfHubView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager
    let pack: ThemePack

    private let twoColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        let coverCount = pack.chrome.defaultCoverLightFilenames.count + pack.chrome.defaultCoverDarkFilenames.count
        let bd = pack.resolvedBookDetail
        let bdSummary = bd.hasHTMLTemplate
            ? "\(bd.layoutStyle.displayName) · HTML+CSS"
            : (bd.hasCustomCSS ? "\(bd.layoutStyle.displayName) · CSS" : bd.layoutStyle.displayName)

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                AnyView(
                    NavigationLink { ThemeReaderStyleHubView() } label: {
                        PorcelainHubHeroLabel(
                            palette: palette,
                            glaze: .roseAccent,
                            title: "阅读界面样式",
                            subtitle: "\(pack.commentStyle.bubbleStyle.displayName) · \(pack.headerFooter.progressBarStyle.displayName)",
                            slot: .themeReaderStyle
                        )
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.985))
                )

                AnyView(
                    LazyVGrid(columns: twoColumns, spacing: 12) {
                        NavigationLink { ThemeBookshelfAndCoverView() } label: {
                            PorcelainHubTileLabel(
                                palette: palette,
                                glaze: .roseAccent,
                                title: "书架与默认封面",
                                subtitle: coverCount > 0 ? "\(coverCount) 张默认封面" : pack.chrome.listDensity.displayName,
                                slot: .themeBookshelfCover,
                                trailingSymbol: "chevron.right"
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.975))

                        NavigationLink {
                            BookDetailCustomizeSheet(
                                initialConfig: bd,
                                palette: palette,
                                embeddedInNavigationStack: false
                            )
                        } label: {
                            PorcelainHubTileLabel(
                                palette: palette,
                                glaze: .roseAccent,
                                title: "书籍详情页布局",
                                subtitle: bdSummary,
                                slot: .themeCardAppearance,
                                isActive: (bd.hasCustomCSS || bd.hasHTMLTemplate) ? true : nil
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.975))
                    }
                )
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 40)
            .adaptiveCenteredContent(maxWidth: AdaptiveLayoutMetrics.centeredFormMaxWidth)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("阅读与书架")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct ThemeStudioIconsMotionHubView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager
    let pack: ThemePack

    private let twoColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        let iconCount = pack.iconOverrides.count
        let dockCountBadge = "\(settings.visiblePrimaryTabs.count)+1"
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                AnyView(
                    LazyVGrid(columns: twoColumns, spacing: 12) {
                        NavigationLink { ThemeTabAndIconsView() } label: {
                            PorcelainHubTileLabel(
                                palette: palette,
                                glaze: .roseAccent,
                                title: "Tab 栏与全站图标",
                                subtitle: iconCount > 0 ? "\(dockCountBadge) · \(iconCount)/\(ThemeIconSlot.allCases.count) 槽" : "\(dockCountBadge) · \(ThemeIconSlot.allCases.count) 槽位",
                                slot: .themeTabIcons,
                                trailingSymbol: "chevron.right"
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.975))

                        NavigationLink { ThemeVibeBundleView() } label: {
                            PorcelainHubTileLabel(
                                palette: palette,
                                glaze: .roseAccent,
                                title: "启动、加载与白噪音",
                                subtitle: LaunchAnimationStore.shared.statusBadgeText(forThemePackID: pack.id),
                                slot: .themeVibeBundle,
                                isActive: LaunchAnimationStore.shared.isEnabled
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.975))
                    }
                )
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 40)
            .adaptiveCenteredContent(maxWidth: AdaptiveLayoutMetrics.centeredFormMaxWidth)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("图标与动效")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct ThemeStudioAutoRemixHubView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    private let twoColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        let store = ThemeAutoRuleStore.shared
        let activeCount = store.rules.filter(\.isEnabled).count
        let autoSummary = (store.isEnabled && activeCount > 0)
            ? "\(activeCount) 条题材/时段规则"
            : (SceneAutomationStore.shared.isEnabled ? "已开启日夜场景" : "按题材/时段自动切换")
        let autoHighlighted = (store.isEnabled && activeCount > 0) || SceneAutomationStore.shared.isEnabled

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                AnyView(
                    LazyVGrid(columns: twoColumns, spacing: 12) {
                        NavigationLink { SceneAutomationSettingsView() } label: {
                            PorcelainHubTileLabel(
                                palette: palette,
                                glaze: .roseAccent,
                                title: "题材与时段换肤",
                                subtitle: autoSummary,
                                slot: .settingsSceneAutomation,
                                isActive: autoHighlighted
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.975))

                        NavigationLink { ThemeVisualRemixComposerView() } label: {
                            PorcelainHubTileLabel(
                                palette: palette,
                                glaze: .roseAccent,
                                title: "跨主题自由混搭",
                                subtitle: "按模块拼装成新主题",
                                slot: .themeCardAppearance,
                                trailingSymbol: "chevron.right"
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.975))
                    }
                )
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 40)
            .adaptiveCenteredContent(maxWidth: AdaptiveLayoutMetrics.centeredFormMaxWidth)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("换肤与混搭")
        .navigationBarTitleDisplayMode(.inline)
    }
}
