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
        if palette.hasCustomWallpaper {
            return palette.accent
        }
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

    /// Respects custom theme card skins (9-slice, texture, custom tint) and scales with
    /// the user's `cardOpacity` so crystal-clear wallpaper themes never get an unwanted wash.
    func effectiveWashOpacity(
        hasCustomCardSkin: Bool,
        isDark: Bool,
        reduceTransparency: Bool,
        cardOpacity: Double
    ) -> Double {
        guard !hasCustomCardSkin else { return 0 }
        let clampedCardOpacity = min(max(cardOpacity, 0.0), 1.0)
        guard clampedCardOpacity > 0.05 else { return 0 }
        return washOpacity(isDark: isDark, reduceTransparency: reduceTransparency) * clampedCardOpacity
    }
}

// MARK: - Porcelain Luminous Glass Bento Card Modifier (Built on Top of studyCard Theme Engine)

private struct PorcelainBentoCardSurface: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    let palette: AppSkinPalette
    let glaze: SettingsBentoGlaze
    var cornerRadius: CGFloat = 24

    func body(content: Content) -> some View {
        let isDark = colorScheme == .dark
        let compiled = palette.compiledCardStyle ?? CompiledCardSurfaceStyle.compile(for: palette)
        let hasNineSlice = (compiled.nineSlice?.isEnabled == true && compiled.nineSlice?.hasAnyImage == true)
        let hasTexture = (compiled.backgroundImageFilename?.isEmpty == false)
        // Yield porcelain glaze completely whenever the active theme brings its own wallpaper,
        // card CSS/ornament skin, nine-slice, texture, or custom card tint so custom themes stay pure.
        let hasCustomCardSkin = hasNineSlice
            || hasTexture
            || compiled.customTintColor != nil
            || compiled.hasVisualCustomization
            || palette.hasCustomWallpaper
        let resolvedRadius = compiled.cssBorderRadius.map { palette.scaledCornerRadius(base: $0) }
            ?? palette.scaledCornerRadius(base: cornerRadius)
        let tint = glaze.tintColor(palette: palette)
        let wash = glaze.effectiveWashOpacity(
            hasCustomCardSkin: hasCustomCardSkin,
            isDark: isDark,
            reduceTransparency: reduceTransparency,
            cardOpacity: compiled.effectiveOpacity
        )

        content
            .background {
                if wash > 0.002 {
                    LinearGradient(
                        colors: [
                            tint.opacity(wash * 1.25),
                            tint.opacity(wash * 0.42),
                            palette.cardElevated.opacity(isDark ? 0.10 * compiled.effectiveOpacity : 0.18 * compiled.effectiveOpacity)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .clipShape(RoundedRectangle(cornerRadius: resolvedRadius, style: .continuous))
                    .allowsHitTesting(false)
                }
            }
            .studyCard(palette, cornerRadius: cornerRadius)
            .overlay {
                if !hasCustomCardSkin && compiled.specularHighlightEnabled && compiled.effectiveOpacity > 0.15 {
                    RoundedRectangle(cornerRadius: resolvedRadius, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    palette.cardElevated.opacity((isDark ? 0.32 : 0.82) * compiled.effectiveOpacity),
                                    palette.cardBorder.opacity((isDark ? 0.35 : 0.45) * compiled.effectiveOpacity)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.85
                        )
                        .allowsHitTesting(false)
                }
            }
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
                    let hasCustomTypographyIcon = themeManager.effectivePack(for: colorScheme).iconOverrides[ThemeIconSlot.settingsTypography.rawValue] != nil
                    bentoTileCard(
                        title: "阅读与排版",
                        subtitle: "\(data.fontDisplayName) \(data.fontSize) · \(data.eyeCareEnabled ? "护眼已开" : "护眼关闭")",
                        glaze: .parchmentAmber,
                        emblemText: hasCustomTypographyIcon ? nil : "Aa",
                        symbolName: nil,
                        slot: hasCustomTypographyIcon ? .settingsTypography : nil,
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
        return Button {
            onOpenRoute(route)
        } label: {
            VStack(alignment: .leading, spacing: 14) {
                PorcelainHubMedallion(
                    palette: palette,
                    glaze: glaze,
                    symbolName: symbolName,
                    slot: slot,
                    emblemText: emblemText
                )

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
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                Button {
                    onOpenRoute(.cloudStorageHub)
                } label: {
                    PorcelainHubMedallion(
                        palette: palette,
                        glaze: .skySlate,
                        symbolName: data.cloudSignedIn ? "checkmark.icloud.fill" : "icloud.and.arrow.up",
                        slot: .settingsCloudSpace,
                        size: 40
                    )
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

struct BentoThemeMiniThumbnail: View {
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

// MARK: - Shared Porcelain Bento Level-2 Building Blocks

struct PorcelainHubMedallion: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager
    let palette: AppSkinPalette
    let glaze: SettingsBentoGlaze
    var symbolName: String? = nil
    var slot: ThemeIconSlot? = nil
    var emblemText: String? = nil
    var size: CGFloat = 44

    var body: some View {
        let isDark = colorScheme == .dark
        let pack = themeManager.effectivePack(for: colorScheme)
        let hasCustomSlotIcon = slot?.resolvedOverride(in: pack) != nil
        let tint = glaze.tintColor(palette: palette)

        if hasCustomSlotIcon, let slot {
            // Custom theme sticker icon: display cleanly without a foreign-colored porcelain disc behind it.
            ThemeSlotIconView(
                slot: slot,
                size: size * 0.45,
                weight: .semibold,
                customImageSize: size * 0.78,
                fallbackSymbol: symbolName
            )
            .frame(width: size, height: size)
        } else {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [
                                tint.opacity(isDark ? 0.38 : 0.26),
                                tint.opacity(isDark ? 0.14 : 0.11)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(palette.cardElevated.opacity(isDark ? 0.36 : 0.85), lineWidth: 0.9)
                    )

                if let emblemText {
                    Text(emblemText)
                        .font(.bookSerif(size: size * 0.43, weight: .bold))
                        .foregroundStyle(isDark ? palette.inkPrimary : tint)
                } else if let slot {
                    ThemeSlotIconView(
                        slot: slot,
                        size: size * 0.43,
                        weight: .semibold,
                        customImageSize: size * 0.62,
                        fallbackSymbol: symbolName
                    )
                    .foregroundStyle(isDark ? palette.inkPrimary : tint)
                } else if let symbolName {
                    Image(systemName: symbolName)
                        .font(.system(size: size * 0.43, weight: .semibold))
                        .foregroundStyle(isDark ? palette.inkPrimary : tint)
                }
            }
            .frame(width: size, height: size)
            .shadow(color: tint.opacity(isDark ? 0.22 : 0.13), radius: 8, y: 3)
        }
    }
}

struct PorcelainHubStatusDot: View {
    let palette: AppSkinPalette
    let glaze: SettingsBentoGlaze
    let isActive: Bool

    var body: some View {
        let tint = glaze.tintColor(palette: palette)
        ZStack {
            Circle()
                .fill((isActive ? tint : palette.inkMuted).opacity(isActive ? 0.22 : 0.12))
                .frame(width: 14, height: 14)
            Circle()
                .fill(isActive ? tint : palette.inkMuted.opacity(0.45))
                .frame(width: 6, height: 6)
        }
    }
}

struct PorcelainHubTileLabel: View {
    let palette: AppSkinPalette
    let glaze: SettingsBentoGlaze
    let title: String
    let subtitle: String
    var symbolName: String? = nil
    var slot: ThemeIconSlot? = nil
    var isActive: Bool? = nil
    var trailingSymbol: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                PorcelainHubMedallion(
                    palette: palette,
                    glaze: glaze,
                    symbolName: symbolName,
                    slot: slot
                )
                Spacer(minLength: 4)
                if let isActive {
                    PorcelainHubStatusDot(palette: palette, glaze: glaze, isActive: isActive)
                        .padding(.top, 4)
                } else if let trailingSymbol {
                    Image(systemName: trailingSymbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.settingsSubtitleColor.opacity(0.7))
                        .padding(.top, 6)
                }
            }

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
}

struct PorcelainHubHeroLabel: View {
    let palette: AppSkinPalette
    let glaze: SettingsBentoGlaze
    let title: String
    let subtitle: String
    var symbolName: String? = nil
    var slot: ThemeIconSlot? = nil
    var statusActive: Bool? = nil
    var trailingBadge: String? = nil

    var body: some View {
        HStack(spacing: 14) {
            PorcelainHubMedallion(
                palette: palette,
                glaze: glaze,
                symbolName: symbolName,
                slot: slot,
                size: 46
            )

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(palette.settingsTitleColor)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    if let statusActive {
                        Circle()
                            .fill(statusActive ? glaze.tintColor(palette: palette) : palette.inkMuted.opacity(0.5))
                            .frame(width: 6, height: 6)
                    }
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(palette.settingsSubtitleColor)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            if let trailingBadge {
                Text(trailingBadge)
                    .font(.caption.monospacedDigit().weight(.bold))
                    .foregroundStyle(glaze.tintColor(palette: palette))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(glaze.tintColor(palette: palette).opacity(0.14), in: Capsule())
            }

            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(palette.settingsSubtitleColor.opacity(0.75))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .porcelainBentoCard(palette, glaze: glaze)
    }
}

struct PorcelainHubMiniTileLabel: View {
    @Environment(\.colorScheme) private var colorScheme
    let palette: AppSkinPalette
    let glaze: SettingsBentoGlaze
    let title: String
    let subtitle: String
    var symbolName: String? = nil
    var slot: ThemeIconSlot? = nil
    var isActive: Bool = false

    var body: some View {
        let tint = glaze.tintColor(palette: palette)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if let slot {
                    ThemeSlotIconView(slot: slot, size: 17, weight: .semibold, customImageSize: 22)
                        .foregroundStyle(colorScheme == .dark ? palette.inkPrimary : tint)
                } else if let symbolName {
                    Image(systemName: symbolName)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(colorScheme == .dark ? palette.inkPrimary : tint)
                }
                Spacer(minLength: 2)
                if isActive {
                    Circle()
                        .fill(tint)
                        .frame(width: 6, height: 6)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(palette.settingsTitleColor)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(palette.settingsSubtitleColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, minHeight: 82, alignment: .topLeading)
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .porcelainBentoCard(palette, glaze: glaze, cornerRadius: 20)
    }
}

// MARK: - Level-2 Porcelain Bento Hub Pages (Cohesive with Level-1 新版卡 1)

struct SettingsReadingAndLayoutHubView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager
    @State private var eyeCare = EyeCareSettingsStore.shared
    @State private var showTypographySheet = false

    private let gridColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // 1. Live Typography Specimen Hero Card (Warm Parchment-Amber Glaze)
                AnyView(typographySpecimenHeroCard)

                // 2. Eye-Care Inline-Toggle Card + Day/Night Automation Card
                AnyView(
                    LazyVGrid(columns: gridColumns, spacing: 12) {
                        eyeCareInteractiveCard

                        NavigationLink { SceneAutomationSettingsView() } label: {
                            PorcelainHubTileLabel(
                                palette: palette,
                                glaze: .parchmentAmber,
                                title: "昼夜自动换肤",
                                subtitle: SceneAutomationStore.shared.statusBadgeText,
                                slot: .settingsSceneAutomation,
                                trailingSymbol: "chevron.right"
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.975))
                    }
                )

                AnyView(
                    NavigationLink { ThemeTabAndIconsView() } label: {
                        PorcelainHubHeroLabel(
                            palette: palette,
                            glaze: .parchmentAmber,
                            title: "底栏栏目与图标",
                            subtitle: "当前显示 \(settings.visiblePrimaryTabs.count)+1 项 · 自定义栏目开关与图标",
                            slot: .themeTabIcons
                        )
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.985))
                )

                if UIDevice.current.userInterfaceIdiom == .pad {
                    AnyView(
                        NavigationLink { IPadLayoutSettingsView() } label: {
                            PorcelainHubHeroLabel(
                                palette: palette,
                                glaze: .parchmentAmber,
                                title: "iPad 大屏布局与交互",
                                subtitle: settings.ipadNavigationStyle.displayName,
                                slot: .settingsIPadLayout
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.985))
                    )
                }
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

    private var typographySpecimenHeroCard: some View {
        Button {
            showTypographySheet = true
        } label: {
            VStack(spacing: 14) {
                HStack {
                    Text("默认正文排版与翻页")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(palette.settingsTitleColor)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.settingsSubtitleColor.opacity(0.75))
                }

                Text("初雪落京城")
                    .font(.bookSerif(size: min(max(22, settings.fontSize + 6), 30), weight: .regular))
                    .foregroundStyle(palette.inkPrimary)
                    .padding(.vertical, 6)

                Text(
                    String(
                        format: "%@ %dpt · 行距 %.1f · 盘古之白",
                        settings.activeFontDisplayName,
                        Int(settings.fontSize),
                        settings.lineSpacing
                    )
                )
                .font(.caption2.monospacedDigit())
                .foregroundStyle(palette.settingsSubtitleColor)
            }
            .padding(18)
            .frame(maxWidth: .infinity)
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .porcelainBentoCard(palette, glaze: .parchmentAmber)
        }
        .buttonStyle(StudyCardPressStyle(pressedScale: 0.985))
    }

    private var eyeCareInteractiveCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                NavigationLink { EyeCareSettingsView() } label: {
                    PorcelainHubMedallion(
                        palette: palette,
                        glaze: .parchmentAmber,
                        slot: .settingsEyeCare
                    )
                }
                .buttonStyle(.plain)

                Spacer(minLength: 4)

                Toggle("", isOn: Binding(
                    get: { eyeCare.isEnabled },
                    set: { eyeCare.isEnabled = $0 }
                ))
                .labelsHidden()
                .tint(SettingsBentoGlaze.parchmentAmber.tintColor(palette: palette))
            }

            NavigationLink { EyeCareSettingsView() } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("护眼与墨水屏")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(palette.settingsTitleColor)
                        .lineLimit(1)
                    Text(eyeCare.isEnabled ? eyeCare.statusBadgeText : "点击进入滤镜调节")
                        .font(.caption2)
                        .foregroundStyle(palette.settingsSubtitleColor)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 126, alignment: .topLeading)
        .porcelainBentoCard(palette, glaze: .parchmentAmber)
    }
}

private struct ModalHiddenTabFallbackSheet<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    @State private var modalDockVisibility = DockVisibilityStore()
    let palette: AppSkinPalette
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button {
                    dismiss()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                        Text("关闭")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(palette.inkPrimary)
                    .padding(.horizontal, 12)
                    .frame(minWidth: 44, minHeight: 34)
                    .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 2)

            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .studyCanvas(palette)
        .environment(modalDockVisibility)
    }
}

struct SettingsSourcesHubView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(CustomAPIConfigStore.self) private var apiConfig
    @Environment(ThemeManager.self) private var themeManager
    @Query private var bookSources: [BookSourceRecord]
    @State private var showDiscoverFallbackSheet = false

    private let gridColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var enabledSourcesCount: Int {
        bookSources.filter(\.enabled).count
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                AnyView(
                    NavigationLink { BookSourceManagerView() } label: {
                        PorcelainHubHeroLabel(
                            palette: palette,
                            glaze: .celadonJade,
                            title: "开源书源 3.0",
                            subtitle: "导入 Legado JSON、远程订阅、体检与调试",
                            slot: .settingsSources,
                            statusActive: enabledSourcesCount > 0,
                            trailingBadge: "\(enabledSourcesCount) 启用"
                        )
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.985))
                )

                AnyView(
                    LazyVGrid(columns: gridColumns, spacing: 12) {
                        NavigationLink { OPDSCatalogListView() } label: {
                            PorcelainHubTileLabel(
                                palette: palette,
                                glaze: .celadonJade,
                                title: "私有书库 OPDS",
                                subtitle: "Calibre / Komga / HTTPS",
                                slot: .settingsOPDS,
                                trailingSymbol: "chevron.right"
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.975))

                        NavigationLink { CustomAPISettingsView() } label: {
                            PorcelainHubTileLabel(
                                palette: palette,
                                glaze: .celadonJade,
                                title: "自有后端 API",
                                subtitle: apiConfig.baseURL.isEmpty ? "未配置" : "已连接私有接口",
                                slot: .settingsAPI,
                                isActive: !apiConfig.baseURL.isEmpty
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.975))
                    }
                )

                if !settings.isTabVisibleInDock(.discover) {
                    AnyView(
                        Button {
                            showDiscoverFallbackSheet = true
                        } label: {
                            PorcelainHubHeroLabel(
                                palette: palette,
                                glaze: .celadonJade,
                                title: "打开在线发现广场",
                                subtitle: "底栏已隐藏「发现」· 点击在此浏览各书源榜单",
                                slot: .tabDiscover
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.985))
                    )
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 40)
            .adaptiveCenteredContent(maxWidth: AdaptiveLayoutMetrics.centeredFormMaxWidth)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("书源与书库")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showDiscoverFallbackSheet) {
            AnyView(
                ModalHiddenTabFallbackSheet(palette: palette) {
                    DiscoverView()
                }
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(28)
        }
    }
}

struct SettingsAudioAndCompanionHubView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager
    @Environment(TTSPlayer.self) private var ttsPlayer
    @State private var aiCompanion = AIReadingCompanionStore.shared
    @State private var showAICompanionFallbackSheet = false

    private let gridColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        let modelBadge = aiCompanion.modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                sectionHeader("听书与智能伴读")
                AnyView(
                    LazyVGrid(columns: gridColumns, spacing: 12) {
                        NavigationLink { TTSEngineConfigView() } label: {
                            PorcelainHubTileLabel(
                                palette: palette,
                                glaze: .twilightIndigo,
                                title: "听书与 AI 语音",
                                subtitle: ttsPlayer.selectedVoiceDisplayName,
                                slot: .settingsTTS,
                                isActive: ttsPlayer.engineConfig.activeEngine != .system
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.975))

                        NavigationLink { AICompanionSettingsView() } label: {
                            PorcelainHubTileLabel(
                                palette: palette,
                                glaze: .twilightIndigo,
                                title: "AI 伴读助手",
                                subtitle: aiCompanion.isConfigured ? (modelBadge.isEmpty ? "已配置" : modelBadge) : "待配置模型",
                                slot: .settingsAI,
                                isActive: aiCompanion.isConfigured
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.975))
                    }
                )

                if !settings.isTabVisibleInDock(.aiCompanion) {
                    AnyView(
                        Button {
                            showAICompanionFallbackSheet = true
                        } label: {
                            PorcelainHubHeroLabel(
                                palette: palette,
                                glaze: .twilightIndigo,
                                title: "打开 AI 伴读档案",
                                subtitle: "底栏已隐藏「伴读」· 点击查看角色图谱与伴读记忆",
                                slot: .tabAICompanion
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.985))
                    )
                }

                sectionHeader("书房手账与摘录")
                AnyView(
                    LazyVGrid(columns: gridColumns, spacing: 12) {
                        NavigationLink { ReadingStatsView() } label: {
                            PorcelainHubTileLabel(
                                palette: palette,
                                glaze: .twilightIndigo,
                                title: "阅读手账统计",
                                subtitle: "月报 · 年报 · 时长",
                                slot: .settingsReadingStats,
                                trailingSymbol: "chevron.right"
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.975))

                        NavigationLink { ReadingNotesLibraryView() } label: {
                            PorcelainHubTileLabel(
                                palette: palette,
                                glaze: .twilightIndigo,
                                title: "书房摘录本",
                                subtitle: "划线 · 声文 · 分镜",
                                slot: .settingsNotes,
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
        .navigationTitle("听书与 AI 伴读")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showAICompanionFallbackSheet) {
            AnyView(
                ModalHiddenTabFallbackSheet(palette: palette) {
                    AICompanionHubView()
                }
            )
            .presentationDetents([.large])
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

struct SettingsRulesAndPurificationHubView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager
    @Query private var replaceRules: [ReplaceRule]
    @State private var highlightRuleStore = HighlightRuleStore.shared
    @State private var contextualStore = ContextualTypesettingStore.shared

    private let gridColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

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
                AnyView(
                    LazyVGrid(columns: gridColumns, spacing: 12) {
                        NavigationLink { ReplaceRulesView() } label: {
                            PorcelainHubTileLabel(
                                palette: palette,
                                glaze: .plumLavender,
                                title: "正文净化规则",
                                subtitle: "\(enabledReplaceCount) 项启用",
                                slot: .settingsReplace,
                                isActive: enabledReplaceCount > 0
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.975))

                        NavigationLink { HighlightRulesView() } label: {
                            PorcelainHubTileLabel(
                                palette: palette,
                                glaze: .plumLavender,
                                title: "正文高亮规则",
                                subtitle: "\(highlightRuleStore.enabledCount) 项启用",
                                slot: .settingsHighlight,
                                isActive: highlightRuleStore.enabledCount > 0
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.975))

                        NavigationLink { ContextualTypesettingView() } label: {
                            PorcelainHubTileLabel(
                                palette: palette,
                                glaze: .plumLavender,
                                title: "语境排版",
                                subtitle: contextualStore.statusBadgeText(themePaper: readerPaper),
                                slot: .settingsContextualTypesetting,
                                isActive: activeContextual > 0
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.975))

                        NavigationLink { WebNovelSmartFormatSettingsView() } label: {
                            PorcelainHubTileLabel(
                                palette: palette,
                                glaze: .plumLavender,
                                title: "网文智能排版",
                                subtitle: WebNovelSmartFormatStore.shared.statusBadgeText,
                                slot: .settingsSmartFormat,
                                isActive: WebNovelSmartFormatStore.shared.isEnabled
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
        .navigationTitle("排版与净化")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct SettingsCloudAndStorageHubView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager
    @State private var backupCoordinator = BackgroundBackupCoordinator.shared
    @State private var cacheBytes: Int64 = 0

    private let twoColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    private let threeColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // 1. Guanye Cloud Space Hero Card (Ice-Sky Porcelain Glaze)
                AnyView(
                    NavigationLink { GuanyeCloudSpaceView() } label: {
                        PorcelainHubHeroLabel(
                            palette: palette,
                            glaze: .skySlate,
                            title: "观页云空间",
                            subtitle: backupCoordinator.cloudSpaceIsBusy
                                ? "后台同步中…"
                                : (ThemeStoreClient.shared.hubUser != nil ? "已登录 · 跨端同步" : "免配置邮箱验证码登录同步"),
                            symbolName: ThemeStoreClient.shared.hubUser != nil ? "checkmark.icloud.fill" : "icloud.and.arrow.up",
                            slot: .settingsCloudSpace,
                            statusActive: backupCoordinator.cloudSpaceIsBusy || ThemeStoreClient.shared.hubUser != nil
                        )
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.985))
                )

                // 2. 3-Column Other Backup Porcelain Mini-Cards
                sectionHeader("其他备份")
                AnyView(
                    LazyVGrid(columns: threeColumns, spacing: 10) {
                        NavigationLink { CloudKitSyncSettingsView() } label: {
                            PorcelainHubMiniTileLabel(
                                palette: palette,
                                glaze: .skySlate,
                                title: "iCloud",
                                subtitle: backupCoordinator.iCloudIsBusy ? "后台同步中…" : (CloudKitSyncService.shared.isEnabled ? "已开启" : "未开启"),
                                slot: .settingsICloud,
                                isActive: backupCoordinator.iCloudIsBusy || CloudKitSyncService.shared.isEnabled
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.97))

                        NavigationLink { WebDAVSettingsView() } label: {
                            PorcelainHubMiniTileLabel(
                                palette: palette,
                                glaze: .skySlate,
                                title: "WebDAV",
                                subtitle: backupCoordinator.webdavIsBusy ? "后台备份中…" : "云备份",
                                slot: .settingsWebDAV,
                                isActive: backupCoordinator.webdavIsBusy
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.97))

                        NavigationLink { LocalBackupTimeMachineView() } label: {
                            PorcelainHubMiniTileLabel(
                                palette: palette,
                                glaze: .skySlate,
                                title: "时光机",
                                subtitle: backupCoordinator.localIsBusy ? "后台备份中…" : "本地备份",
                                slot: .settingsTimeMachine,
                                isActive: backupCoordinator.localIsBusy
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.97))
                    }
                )

                // 3. 2×2 Transfer, Offline & Cache Porcelain Bento Grid
                sectionHeader("传书与缓存")
                AnyView(
                    LazyVGrid(columns: twoColumns, spacing: 12) {
                        NavigationLink { WiFiTransferView() } label: {
                            PorcelainHubTileLabel(
                                palette: palette,
                                glaze: .skySlate,
                                title: "Wi-Fi 传书",
                                subtitle: "局域网极速导书",
                                slot: .settingsWiFi,
                                trailingSymbol: "chevron.right"
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.975))

                        NavigationLink { OfflineDownloadCenterView() } label: {
                            PorcelainHubTileLabel(
                                palette: palette,
                                glaze: .skySlate,
                                title: "离线下载中心",
                                subtitle: "查看批量缓存队列",
                                slot: .settingsDownloads,
                                trailingSymbol: "chevron.right"
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.975))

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
                            PorcelainHubTileLabel(
                                palette: palette,
                                glaze: .skySlate,
                                title: "章节预加载",
                                subtitle: settings.chapterPreloadBadgeText,
                                slot: .settingsChapterCache,
                                trailingSymbol: "chevron.up.chevron.down"
                            )
                        }
                        .buttonStyle(StudyCardPressStyle(pressedScale: 0.975))

                        NavigationLink { CacheStorageView() } label: {
                            PorcelainHubTileLabel(
                                palette: palette,
                                glaze: .skySlate,
                                title: "缓存与存储",
                                subtitle: ByteCountFormatter.string(fromByteCount: cacheBytes, countStyle: .file),
                                slot: .settingsStorage,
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
