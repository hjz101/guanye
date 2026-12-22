import Foundation
import SwiftUI

enum SettingsIconBadgeStyle: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case tintedRounded
    case glassCircle
    case outline
    case plain

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .tintedRounded: return "浅色方框"
        case .glassCircle: return "液态圆球"
        case .outline: return "细线描边"
        case .plain: return "纯净无框"
        }
    }
}

enum SettingsCardDecorationPosition: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case topTrailing
    case bottomTrailing
    case topLeading
    case headerStrip

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .topTrailing: return "右上角花"
        case .bottomTrailing: return "右下角花"
        case .topLeading: return "左上角花"
        case .headerStrip: return "顶边装饰"
        }
    }
}

/// Controls how card corner/header ornaments coexist with card text and trailing buttons.
enum SettingsCardOrnamentDisplayMode: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    /// Perches gently outside the card corner and stays strictly behind text & buttons.
    case cornerPerch
    /// Softly faded watermark clipped inside the card behind text & buttons.
    case subtleWatermark
    /// Shows perched ornament only on tall/hero cards (`>= 96pt`), keeping compact single-row cards spotless.
    case largeCardsOnly

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .cornerPerch: return "骑角不挡字"
        case .subtleWatermark: return "柔和底纹"
        case .largeCardsOnly: return "仅饰大卡"
        }
    }
}

/// Themeable card appearance applied across Settings Level-1 rows and secondary subpage cards:
/// supports custom icon frame style, title/subtitle colors, tint & opacity, border, optional
/// decorative background image, nine-slice resizable background, SVG corner/header ornament,
/// and lightweight CSS box overrides.
struct SettingsCardThemeConfig: Codable, Hashable, Sendable {
    var iconBadgeStyle: SettingsIconBadgeStyle
    var titleColorHex: String?
    var subtitleColorHex: String?
    var cardTintHex: String?
    var cardOpacity: Double
    var borderColorHex: String?
    var borderWidth: Double
    var backgroundImageFilename: String?
    var backgroundImageOpacity: Double
    var nineSlice: CardNineSliceConfig?
    var decorationSVG: String?
    var decorationPosition: SettingsCardDecorationPosition
    var ornamentDisplayMode: SettingsCardOrnamentDisplayMode
    var ornamentCSS: String?
    var iconBadgeCSS: String?
    var customCSS: String?

    init(
        iconBadgeStyle: SettingsIconBadgeStyle = .tintedRounded,
        titleColorHex: String? = nil,
        subtitleColorHex: String? = nil,
        cardTintHex: String? = nil,
        cardOpacity: Double = 1.0,
        borderColorHex: String? = nil,
        borderWidth: Double = 0.8,
        backgroundImageFilename: String? = nil,
        backgroundImageOpacity: Double = 0.24,
        nineSlice: CardNineSliceConfig? = nil,
        decorationSVG: String? = nil,
        decorationPosition: SettingsCardDecorationPosition = .topTrailing,
        ornamentDisplayMode: SettingsCardOrnamentDisplayMode = .cornerPerch,
        ornamentCSS: String? = nil,
        iconBadgeCSS: String? = nil,
        customCSS: String? = nil
    ) {
        self.iconBadgeStyle = iconBadgeStyle
        self.titleColorHex = titleColorHex
        self.subtitleColorHex = subtitleColorHex
        self.cardTintHex = cardTintHex
        self.cardOpacity = cardOpacity
        self.borderColorHex = borderColorHex
        self.borderWidth = borderWidth
        self.backgroundImageFilename = backgroundImageFilename
        self.backgroundImageOpacity = backgroundImageOpacity
        self.nineSlice = nineSlice
        self.decorationSVG = decorationSVG
        self.decorationPosition = decorationPosition
        self.ornamentDisplayMode = ornamentDisplayMode
        self.ornamentCSS = ornamentCSS
        self.iconBadgeCSS = iconBadgeCSS
        self.customCSS = customCSS
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        iconBadgeStyle = decodeLenientEnum(SettingsIconBadgeStyle.self, c, key: .iconBadgeStyle, fallback: .tintedRounded)
        titleColorHex = try c.decodeIfPresent(String.self, forKey: .titleColorHex)
        subtitleColorHex = try c.decodeIfPresent(String.self, forKey: .subtitleColorHex)
        cardTintHex = try c.decodeIfPresent(String.self, forKey: .cardTintHex)
        cardOpacity = clampedThemeDouble(c, key: .cardOpacity, fallback: 1.0, min: 0.15, max: 1.0)
        borderColorHex = try c.decodeIfPresent(String.self, forKey: .borderColorHex)
        borderWidth = clampedThemeDouble(c, key: .borderWidth, fallback: 0.8, min: 0.0, max: 3.0)
        backgroundImageFilename = try c.decodeIfPresent(String.self, forKey: .backgroundImageFilename)
        backgroundImageOpacity = clampedThemeDouble(c, key: .backgroundImageOpacity, fallback: 0.24, min: 0.05, max: 0.75)
        nineSlice = try? c.decodeIfPresent(CardNineSliceConfig.self, forKey: .nineSlice)
        decorationSVG = try c.decodeIfPresent(String.self, forKey: .decorationSVG)
        decorationPosition = decodeLenientEnum(SettingsCardDecorationPosition.self, c, key: .decorationPosition, fallback: .topTrailing)
        ornamentDisplayMode = decodeLenientEnum(SettingsCardOrnamentDisplayMode.self, c, key: .ornamentDisplayMode, fallback: .cornerPerch)
        ornamentCSS = try c.decodeIfPresent(String.self, forKey: .ornamentCSS)
        iconBadgeCSS = try c.decodeIfPresent(String.self, forKey: .iconBadgeCSS)
        customCSS = try c.decodeIfPresent(String.self, forKey: .customCSS)
    }

    var hasVisualCustomization: Bool {
        cardTintHex != nil
            || cardOpacity < 0.99
            || borderColorHex != nil
            || abs(borderWidth - 0.8) > 0.05
            || (backgroundImageFilename?.isEmpty == false)
            || (nineSlice?.isEnabled == true && nineSlice?.hasAnyImage == true)
            || (decorationSVG?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            || (ornamentCSS?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            || (iconBadgeCSS?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            || (customCSS?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
    }

    /// Mutually-exclusive high-level background mode so glass, tiled texture, and nine-slice never fight.
    enum VisualBackgroundMode: String, CaseIterable, Identifiable, Sendable {
        case glass
        case texture
        case nineSlice

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .glass: return "纯色玻璃"
            case .texture: return "底纹图片"
            case .nineSlice: return "九宫格 .9"
            }
        }
    }

    var visualBackgroundMode: VisualBackgroundMode {
        if nineSlice?.isEnabled == true {
            return .nineSlice
        }
        if let bg = backgroundImageFilename, !bg.isEmpty {
            return .texture
        }
        return .glass
    }

    mutating func setVisualBackgroundMode(_ mode: VisualBackgroundMode) {
        switch mode {
        case .glass:
            backgroundImageFilename = nil
            if var ns = nineSlice {
                ns.isEnabled = false
                nineSlice = ns
            }
        case .texture:
            if var ns = nineSlice {
                ns.isEnabled = false
                nineSlice = ns
            }
        case .nineSlice:
            backgroundImageFilename = nil
            var ns = nineSlice ?? CardNineSliceConfig(isEnabled: true)
            ns.isEnabled = true
            nineSlice = ns
        }
    }

    static let starterCornerSVGs: [(name: String, xml: String)] = [
        (
            "星芒角花",
            "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 64 64\"><path d=\"M44 10 L47 21 L58 24 L47 27 L44 38 L41 27 L30 24 L41 21 Z\" fill=\"{{accent}}\" opacity=\"0.38\"/><circle cx=\"22\" cy=\"18\" r=\"3.5\" fill=\"{{accent}}\" opacity=\"0.28\"/><circle cx=\"50\" cy=\"46\" r=\"2.5\" fill=\"{{accent}}\" opacity=\"0.24\"/></svg>"
        ),
        (
            "花瓣云纹",
            "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 80 48\"><path d=\"M12 34 C24 14, 48 14, 68 30\" fill=\"none\" stroke=\"{{accent}}\" stroke-width=\"2.2\" stroke-linecap=\"round\" opacity=\"0.42\"/><circle cx=\"58\" cy=\"16\" r=\"6\" fill=\"{{accent}}\" opacity=\"0.20\"/><circle cx=\"46\" cy=\"14\" r=\"3.5\" fill=\"{{accent}}\" opacity=\"0.32\"/></svg>"
        ),
        (
            "书签丝带",
            "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 48 64\"><path d=\"M12 0 H36 V54 L24 44 L12 54 Z\" fill=\"{{accent}}\" opacity=\"0.26\"/></svg>"
        )
    ]

    static let starterOrnamentCSS: [(name: String, css: String)] = [
        (
            "折角边框",
            """
            .card-ornament {
              width: 18px;
              height: 18px;
              border-top: 2px solid var(--accent);
              border-right: 2px solid var(--accent);
              opacity: 0.65;
            }
            """
        ),
        (
            "流光角标",
            """
            .card-ornament {
              width: 44px;
              height: 44px;
              background: linear-gradient(135deg, var(--accent), transparent);
              border-radius: 999px;
              opacity: 0.28;
            }
            """
        ),
        (
            "双线角章",
            """
            .card-ornament {
              width: 22px;
              height: 22px;
              border: 1.5px double var(--accent);
              border-radius: 6px;
              opacity: 0.58;
            }
            """
        )
    ]

    static let starterIconBadgeCSS: [(name: String, css: String)] = [
        (
            "流光渐变",
            """
            .icon-badge {
              background: linear-gradient(135deg, var(--accent), rgba(140, 140, 160, 0.22));
              border-radius: 10px;
              color: #FFFFFF;
            }
            """
        ),
        (
            "双线印章",
            """
            .icon-badge {
              background: rgba(180, 60, 40, 0.10);
              border: 1.5px double var(--accent);
              border-radius: 8px;
              color: var(--accent);
            }
            """
        ),
        (
            "虚线圆徽",
            """
            .icon-badge {
              background: transparent;
              border: 1.2px dashed var(--accent);
              border-radius: 999px;
              color: var(--accent);
            }
            """
        )
    ]
}

/// Per-tab wallpaper override (falls back to global `ChromeThemeConfig` wallpaper when unset).
struct TabWallpaperOverride: Codable, Hashable, Sendable {
    var lightImageFilename: String?
    var darkImageFilename: String?
    var blur: Double?
    var overlayOpacity: Double?

    init(
        lightImageFilename: String? = nil,
        darkImageFilename: String? = nil,
        blur: Double? = nil,
        overlayOpacity: Double? = nil
    ) {
        self.lightImageFilename = lightImageFilename
        self.darkImageFilename = darkImageFilename
        self.blur = blur
        self.overlayOpacity = overlayOpacity
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lightImageFilename = try c.decodeIfPresent(String.self, forKey: .lightImageFilename)
        darkImageFilename = try c.decodeIfPresent(String.self, forKey: .darkImageFilename)
        if let rawBlur = try? c.decodeIfPresent(Double.self, forKey: .blur), rawBlur.isFinite {
            blur = min(max(rawBlur, 0), 100)
        } else {
            blur = nil
        }
        if let rawOpacity = try? c.decodeIfPresent(Double.self, forKey: .overlayOpacity), rawOpacity.isFinite {
            overlayOpacity = min(max(rawOpacity, 0), 1)
        } else {
            overlayOpacity = nil
        }
    }

    func resolvedImageFilename(isDark: Bool) -> String? {
        if isDark, let dark = darkImageFilename, !dark.isEmpty { return dark }
        if let light = lightImageFilename, !light.isEmpty { return light }
        return nil
    }

    var hasAnyImage: Bool {
        (lightImageFilename?.isEmpty == false) || (darkImageFilename?.isEmpty == false)
    }
}

struct ChromeThemeConfig: Codable, Hashable, Sendable {
    var accentHex: String?
    var canvasTintHex: String?
    var darkAccentHex: String?
    var darkCanvasTintHex: String?
    var cardSurfaceHex: String?
    var darkCardSurfaceHex: String?
    var inkPrimaryHex: String?
    var darkInkPrimaryHex: String?
    var cardBorderHex: String?
    var darkCardBorderHex: String?
    var backgroundImageFilename: String?
    var darkBackgroundImageFilename: String?
    /// Optional landscape-specific wallpapers for iPad / wide viewports (falls back to portrait wallpaper).
    var landscapeBackgroundImageFilename: String?
    var darkLandscapeBackgroundImageFilename: String?
    /// Optional 1:1 square artwork displayed in Settings -> "外观与主题" hero tile (falls back to `.settingsTheme` icon + top-cropped wallpaper).
    var themeBadgeImageFilename: String?
    var backgroundBlur: Double
    var backgroundOverlayOpacity: Double
    var cardCornerRadius: Double
    var cardOpacity: Double
    var glassStyle: LiquidGlassMaterialStyle
    var glassTintHex: String?
    var darkGlassTintHex: String?
    var glassTintOpacity: Double
    var titleFontStyle: ThemeTitleFontStyle
    var listDensity: ThemeListDensity
    var settingsCard: SettingsCardThemeConfig
    var defaultCoverLightFilenames: [String]
    var defaultCoverDarkFilenames: [String]
    var forceDefaultCover: Bool
    var tabWallpaperOverrides: [String: TabWallpaperOverride]
    /// Optional ambient top-edge radial accent glow (`0.0...1.0`, default `0.0`) for wallpaper-free color mixing.
    var canvasGlowIntensity: Double

    init(
        accentHex: String? = nil,
        canvasTintHex: String? = nil,
        darkAccentHex: String? = nil,
        darkCanvasTintHex: String? = nil,
        cardSurfaceHex: String? = nil,
        darkCardSurfaceHex: String? = nil,
        inkPrimaryHex: String? = nil,
        darkInkPrimaryHex: String? = nil,
        cardBorderHex: String? = nil,
        darkCardBorderHex: String? = nil,
        backgroundImageFilename: String? = nil,
        darkBackgroundImageFilename: String? = nil,
        landscapeBackgroundImageFilename: String? = nil,
        darkLandscapeBackgroundImageFilename: String? = nil,
        themeBadgeImageFilename: String? = nil,
        backgroundBlur: Double = 0,
        backgroundOverlayOpacity: Double = 0.65,
        cardCornerRadius: Double = 20,
        cardOpacity: Double = 1.0,
        glassStyle: LiquidGlassMaterialStyle = .clear,
        glassTintHex: String? = nil,
        darkGlassTintHex: String? = nil,
        glassTintOpacity: Double = 0.0,
        titleFontStyle: ThemeTitleFontStyle = .systemModern,
        listDensity: ThemeListDensity = .standard,
        settingsCard: SettingsCardThemeConfig = SettingsCardThemeConfig(),
        defaultCoverLightFilenames: [String] = [],
        defaultCoverDarkFilenames: [String] = [],
        forceDefaultCover: Bool = false,
        tabWallpaperOverrides: [String: TabWallpaperOverride] = [:],
        canvasGlowIntensity: Double = 0.0
    ) {
        self.accentHex = accentHex
        self.canvasTintHex = canvasTintHex
        self.darkAccentHex = darkAccentHex
        self.darkCanvasTintHex = darkCanvasTintHex
        self.cardSurfaceHex = cardSurfaceHex
        self.darkCardSurfaceHex = darkCardSurfaceHex
        self.inkPrimaryHex = inkPrimaryHex
        self.darkInkPrimaryHex = darkInkPrimaryHex
        self.cardBorderHex = cardBorderHex
        self.darkCardBorderHex = darkCardBorderHex
        self.backgroundImageFilename = backgroundImageFilename
        self.darkBackgroundImageFilename = darkBackgroundImageFilename
        self.landscapeBackgroundImageFilename = landscapeBackgroundImageFilename
        self.darkLandscapeBackgroundImageFilename = darkLandscapeBackgroundImageFilename
        self.themeBadgeImageFilename = themeBadgeImageFilename
        self.backgroundBlur = backgroundBlur
        self.backgroundOverlayOpacity = backgroundOverlayOpacity
        self.cardCornerRadius = cardCornerRadius
        self.cardOpacity = cardOpacity
        self.glassStyle = glassStyle
        self.glassTintHex = glassTintHex
        self.darkGlassTintHex = darkGlassTintHex
        self.glassTintOpacity = glassTintOpacity
        self.titleFontStyle = titleFontStyle
        self.listDensity = listDensity
        self.settingsCard = settingsCard
        self.defaultCoverLightFilenames = defaultCoverLightFilenames
        self.defaultCoverDarkFilenames = defaultCoverDarkFilenames
        self.forceDefaultCover = forceDefaultCover
        self.tabWallpaperOverrides = tabWallpaperOverrides
        self.canvasGlowIntensity = min(max(canvasGlowIntensity, 0.0), 1.0)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        accentHex = try c.decodeIfPresent(String.self, forKey: .accentHex)
        canvasTintHex = try c.decodeIfPresent(String.self, forKey: .canvasTintHex)
        darkAccentHex = try c.decodeIfPresent(String.self, forKey: .darkAccentHex)
        darkCanvasTintHex = try c.decodeIfPresent(String.self, forKey: .darkCanvasTintHex)
        cardSurfaceHex = try c.decodeIfPresent(String.self, forKey: .cardSurfaceHex)
        darkCardSurfaceHex = try c.decodeIfPresent(String.self, forKey: .darkCardSurfaceHex)
        inkPrimaryHex = try c.decodeIfPresent(String.self, forKey: .inkPrimaryHex)
        darkInkPrimaryHex = try c.decodeIfPresent(String.self, forKey: .darkInkPrimaryHex)
        cardBorderHex = try c.decodeIfPresent(String.self, forKey: .cardBorderHex)
        darkCardBorderHex = try c.decodeIfPresent(String.self, forKey: .darkCardBorderHex)
        backgroundImageFilename = try c.decodeIfPresent(String.self, forKey: .backgroundImageFilename)
        darkBackgroundImageFilename = try c.decodeIfPresent(String.self, forKey: .darkBackgroundImageFilename)
        landscapeBackgroundImageFilename = try c.decodeIfPresent(String.self, forKey: .landscapeBackgroundImageFilename)
        darkLandscapeBackgroundImageFilename = try c.decodeIfPresent(String.self, forKey: .darkLandscapeBackgroundImageFilename)
        themeBadgeImageFilename = try c.decodeIfPresent(String.self, forKey: .themeBadgeImageFilename)
        backgroundBlur = clampedThemeDouble(c, key: .backgroundBlur, fallback: 0, max: 100)
        backgroundOverlayOpacity = clampedThemePercentage(c, key: .backgroundOverlayOpacity, fallback: 0.65)
        cardCornerRadius = clampedThemeDouble(c, key: .cardCornerRadius, fallback: 20, max: 100)
        cardOpacity = clampedThemePercentage(c, key: .cardOpacity, fallback: 1.0)
        glassStyle = decodeLenientEnum(LiquidGlassMaterialStyle.self, c, key: .glassStyle, fallback: .clear)
        glassTintHex = try c.decodeIfPresent(String.self, forKey: .glassTintHex)
        darkGlassTintHex = try c.decodeIfPresent(String.self, forKey: .darkGlassTintHex)
        glassTintOpacity = clampedThemePercentage(c, key: .glassTintOpacity, fallback: 0.0)
        titleFontStyle = decodeLenientEnum(ThemeTitleFontStyle.self, c, key: .titleFontStyle, fallback: .systemModern)
        listDensity = decodeLenientEnum(ThemeListDensity.self, c, key: .listDensity, fallback: .standard)
        settingsCard = try c.decodeIfPresent(SettingsCardThemeConfig.self, forKey: .settingsCard) ?? SettingsCardThemeConfig()
        defaultCoverLightFilenames = (try? c.decodeIfPresent([String].self, forKey: .defaultCoverLightFilenames)) ?? []
        defaultCoverDarkFilenames = (try? c.decodeIfPresent([String].self, forKey: .defaultCoverDarkFilenames)) ?? []
        forceDefaultCover = (try? c.decodeIfPresent(Bool.self, forKey: .forceDefaultCover)) ?? false
        tabWallpaperOverrides = (try? c.decodeIfPresent([String: TabWallpaperOverride].self, forKey: .tabWallpaperOverrides)) ?? [:]
        canvasGlowIntensity = clampedThemePercentage(c, key: .canvasGlowIntensity, fallback: 0.0)
    }

    func resolvedBackgroundImageFilename(isDark: Bool, isLandscape: Bool = false) -> String? {
        if isLandscape {
            if isDark, let darkLand = darkLandscapeBackgroundImageFilename, !darkLand.isEmpty {
                return darkLand
            }
            if let lightLand = landscapeBackgroundImageFilename, !lightLand.isEmpty {
                return lightLand
            }
        }
        if isDark, let darkImg = darkBackgroundImageFilename, !darkImg.isEmpty {
            return darkImg
        }
        if let lightImg = backgroundImageFilename, !lightImg.isEmpty {
            return lightImg
        }
        return nil
    }

    /// Resolves the effective wallpaper (filename, blur, overlayOpacity) for a specific tab,
    /// falling back to the global `ChromeThemeConfig` wallpaper when no override is defined.
    func resolvedBackgroundImage(
        forTabKey tabKey: String?,
        isDark: Bool
    ) -> (filename: String?, blur: Double, overlayOpacity: Double) {
        if let tabKey, let override = tabWallpaperOverrides[tabKey] {
            let resolvedFile = override.resolvedImageFilename(isDark: isDark)
                ?? resolvedBackgroundImageFilename(isDark: isDark)
            if override.resolvedImageFilename(isDark: isDark) != nil
                || override.blur != nil
                || override.overlayOpacity != nil {
                return (
                    filename: resolvedFile,
                    blur: override.blur ?? backgroundBlur,
                    overlayOpacity: override.overlayOpacity ?? backgroundOverlayOpacity
                )
            }
        }
        return (
            filename: resolvedBackgroundImageFilename(isDark: isDark),
            blur: backgroundBlur,
            overlayOpacity: backgroundOverlayOpacity
        )
    }

    /// Deterministically picks a default cover image from the theme's light/dark cover pool
    /// using FNV-1a 64-bit hashing on `bookKey` so each book keeps a stable cover across launches.
    func resolvedDefaultCoverFilename(forBookKey bookKey: String, isDark: Bool) -> String? {
        let darkPool = defaultCoverDarkFilenames.filter { !$0.isEmpty }
        let lightPool = defaultCoverLightFilenames.filter { !$0.isEmpty }
        let pool: [String]
        if isDark && !darkPool.isEmpty {
            pool = darkPool
        } else if !lightPool.isEmpty {
            pool = lightPool
        } else if !darkPool.isEmpty {
            pool = darkPool
        } else {
            return nil
        }
        guard !pool.isEmpty else { return nil }
        if pool.count == 1 { return pool[0] }
        var hash: UInt64 = 14695981039346656037
        for byte in bookKey.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        let index = Int(hash % UInt64(pool.count))
        return pool[index]
    }

    static let `default` = ChromeThemeConfig()
}


struct ThemeIconOverride: Codable, Hashable, Sendable {
    var symbolName: String?
    var imageFilename: String?
    var selectedImageFilename: String?
    var darkImageFilename: String?
    var darkSelectedImageFilename: String?
    var useOriginalColors: Bool

    init(
        symbolName: String? = nil,
        imageFilename: String? = nil,
        selectedImageFilename: String? = nil,
        darkImageFilename: String? = nil,
        darkSelectedImageFilename: String? = nil,
        useOriginalColors: Bool = false
    ) {
        self.symbolName = symbolName
        self.imageFilename = imageFilename
        self.selectedImageFilename = selectedImageFilename
        self.darkImageFilename = darkImageFilename
        self.darkSelectedImageFilename = darkSelectedImageFilename
        self.useOriginalColors = useOriginalColors
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        symbolName = try c.decodeIfPresent(String.self, forKey: .symbolName)
        imageFilename = try c.decodeIfPresent(String.self, forKey: .imageFilename)
        selectedImageFilename = try c.decodeIfPresent(String.self, forKey: .selectedImageFilename)
        darkImageFilename = try c.decodeIfPresent(String.self, forKey: .darkImageFilename)
        darkSelectedImageFilename = try c.decodeIfPresent(String.self, forKey: .darkSelectedImageFilename)
        useOriginalColors = try c.decodeIfPresent(Bool.self, forKey: .useOriginalColors) ?? false
    }

    /// 4-state icon fallback:
    /// - dark + selected: `darkSelected -> dark -> selected -> default`
    /// - dark + normal:   `dark -> default`
    /// - light + selected: `selected -> default`
    /// - light + normal:  `default`
    func resolvedImageFilename(isDark: Bool, isSelected: Bool) -> String? {
        func nonEmpty(_ s: String?) -> String? {
            guard let s, !s.isEmpty else { return nil }
            return s
        }
        if isDark && isSelected {
            return nonEmpty(darkSelectedImageFilename)
                ?? nonEmpty(darkImageFilename)
                ?? nonEmpty(selectedImageFilename)
                ?? nonEmpty(imageFilename)
        } else if isDark {
            return nonEmpty(darkImageFilename) ?? nonEmpty(imageFilename)
        } else if isSelected {
            return nonEmpty(selectedImageFilename) ?? nonEmpty(imageFilename)
        } else {
            return nonEmpty(imageFilename)
        }
    }

    var allImageFilenames: [String] {
        [imageFilename, selectedImageFilename, darkImageFilename, darkSelectedImageFilename]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
    }

    var hasAnyImage: Bool {
        !allImageFilenames.isEmpty
    }
}
