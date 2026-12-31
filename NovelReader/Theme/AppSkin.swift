import os
import SwiftUI
import UIKit

/// Pure iOS 27 Liquid Glass native skin registry decoupled from business logic.
enum AppSkinKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case pureGlass
    case mistCeladon
    case midnightPrism

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .pureGlass: return "原生清朗"
        case .mistCeladon: return "青岚琉璃"
        case .midnightPrism: return "静谧深海"
        }
    }

    var tagline: String {
        switch self {
        case .pureGlass: return "极净纯色与清透液态玻璃"
        case .mistCeladon: return "淡青护眼与青瓷液态玻璃"
        case .midnightPrism: return "冷净画布与深海靛蓝玻璃"
        }
    }

    init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
        self = AppSkinKind(rawValue: raw) ?? .pureGlass
    }
}

/// Semantic visual tokens for the app chrome (Bookshelf, Discover, Settings, Stats, HUD).
/// Built exclusively around spotless iOS 27 surfaces + native Liquid Glass optics,
/// while still supporting full user customization and dual-mode wallpapers.
struct AppSkinPalette {
    /// Video controls retain their contrast against arbitrary footage in either app appearance.
    struct MediaColors {
        let canvas = Color.black
        let ink = Color.white
        let scrim = Color.black
        let controlSurface = Color.white
    }
    static let media = MediaColors()

    /// Physical cover materials keep their paired inks independently of the surrounding canvas.
    struct CoverColors {
        let pageNear = Color(red: 0.93, green: 0.90, blue: 0.84)
        let pageMiddle = Color(red: 0.84, green: 0.80, blue: 0.73)
        let pageFar = Color(red: 0.92, green: 0.89, blue: 0.83)
        let thumbnailPageFar = Color(red: 0.83, green: 0.79, blue: 0.72)
        let shade = Color.black
        let highlight = Color.white
        let shadow = Color(red: 0.10, green: 0.12, blue: 0.16)
        let threadTop = Color(red: 0.14, green: 0.22, blue: 0.34)
        let threadBottom = Color(red: 0.09, green: 0.14, blue: 0.23)
        let threadPaper = Color(red: 0.965, green: 0.94, blue: 0.88)
        let threadInk = Color(red: 0.17, green: 0.14, blue: 0.11)
        let modernPaper = Color(red: 0.965, green: 0.97, blue: 0.98)
        let modernInk = Color(red: 0.12, green: 0.13, blue: 0.16)
        let modernMuted = Color(red: 0.42, green: 0.44, blue: 0.48)
        let sealInk = Color(red: 0.99, green: 0.96, blue: 0.92)
        let sealFill = Color(red: 0.72, green: 0.23, blue: 0.17)
        let bandInk = Color(red: 0.18, green: 0.20, blue: 0.24)
        let bandMuted = Color(red: 0.42, green: 0.45, blue: 0.50)
        let bandPaper = Color(red: 0.97, green: 0.975, blue: 0.985)
        let titleInk = Color(red: 0.98, green: 0.985, blue: 0.995)
        let thumbnailTitleInk = Color(red: 0.97, green: 0.975, blue: 0.99)
        let updateBadge = Color(red: 0.95, green: 0.26, blue: 0.28)

        func cloth(for seed: String) -> (top: Color, bottom: Color, accent: Color) {
            let values: [(Color, Color, Color)] = [
                (Color(red: 0.18, green: 0.27, blue: 0.39), Color(red: 0.11, green: 0.17, blue: 0.27), Color(red: 0.22, green: 0.60, blue: 0.96)),
                (Color(red: 0.15, green: 0.31, blue: 0.29), Color(red: 0.09, green: 0.20, blue: 0.19), Color(red: 0.24, green: 0.72, blue: 0.64)),
                (Color(red: 0.44, green: 0.27, blue: 0.22), Color(red: 0.28, green: 0.16, blue: 0.13), Color(red: 0.88, green: 0.52, blue: 0.30)),
                (Color(red: 0.28, green: 0.25, blue: 0.42), Color(red: 0.17, green: 0.14, blue: 0.28), Color(red: 0.58, green: 0.50, blue: 0.88)),
                (Color(red: 0.32, green: 0.33, blue: 0.36), Color(red: 0.18, green: 0.19, blue: 0.22), Color(red: 0.60, green: 0.68, blue: 0.78)),
                (Color(red: 0.20, green: 0.30, blue: 0.26), Color(red: 0.12, green: 0.19, blue: 0.16), Color(red: 0.46, green: 0.72, blue: 0.56))
            ]
            return values[index(for: seed, count: values.count)]
        }

        func thumbnailCloth(for seed: String) -> (top: Color, bottom: Color) {
            let values: [(Color, Color)] = [
                (Color(red: 0.20, green: 0.29, blue: 0.40), Color(red: 0.10, green: 0.16, blue: 0.25)),
                (Color(red: 0.17, green: 0.32, blue: 0.29), Color(red: 0.09, green: 0.19, blue: 0.17)),
                (Color(red: 0.46, green: 0.24, blue: 0.20), Color(red: 0.26, green: 0.12, blue: 0.10)),
                (Color(red: 0.30, green: 0.24, blue: 0.42), Color(red: 0.17, green: 0.13, blue: 0.26)),
                (Color(red: 0.28, green: 0.30, blue: 0.34), Color(red: 0.15, green: 0.16, blue: 0.19))
            ]
            return values[index(for: seed, count: values.count)]
        }

        private func index(for seed: String, count: Int) -> Int {
            var hash = 5381
            for byte in seed.utf8 { hash = ((hash << 5) &+ hash) &+ Int(byte) }
            return Int(hash.magnitude % UInt(count))
        }
    }
    static let covers = CoverColors()

    struct QuotePaperColors {
        let paper: Color
        let ink: Color
        let accent: Color
        static let warmLinen = Self(paper: Color(red: 0.98, green: 0.98, blue: 0.99), ink: Color(red: 0.10, green: 0.11, blue: 0.13), accent: Color(red: 0.0, green: 0.478, blue: 1.0))
        static let parchment = Self(paper: Color(red: 0.965, green: 0.945, blue: 0.90), ink: Color(red: 0.18, green: 0.14, blue: 0.10), accent: Color(red: 0.72, green: 0.28, blue: 0.20))
        static let celadon = Self(paper: Color(red: 0.92, green: 0.96, blue: 0.94), ink: Color(red: 0.10, green: 0.18, blue: 0.15), accent: Color(red: 0.05, green: 0.58, blue: 0.53))
        static let walnutNight = Self(paper: Color(red: 0.07, green: 0.08, blue: 0.10), ink: Color(red: 0.93, green: 0.94, blue: 0.96), accent: Color(red: 0.22, green: 0.74, blue: 0.97))
    }

    let canvasTop: Color
    let canvasBottom: Color
    let cardSurface: Color
    let cardElevated: Color
    let cardBorder: Color
    let cardBorderWidth: CGFloat
    let inkPrimary: Color
    let inkSecondary: Color
    let inkMuted: Color
    let accent: Color
    let primaryButtonBg: Color
    let primaryButtonFg: Color
    let shelfTop: Color
    let shelfBottom: Color
    let shelfShadow: Color
    var cardCornerRadius: CGFloat = 20
    var cardOpacity: Double = 1.0
    var backgroundImageFilename: String? = nil
    var darkBackgroundImageFilename: String? = nil
    var backgroundBlur: CGFloat = 0
    var backgroundOverlayOpacity: Double = 0.65
    var glassMaterialStyle: LiquidGlassMaterialStyle = .clear
    var glassTintColor: Color? = nil
    var glassTintOpacity: Double = 0.0
    var titleFontStyle: ThemeTitleFontStyle = .systemModern
    var listDensity: ThemeListDensity = .standard
    var isDarkAppearance: Bool = false
    var skinKind: AppSkinKind = .pureGlass
    var hasExtraCanvasBackdrop: Bool = false
    var compiledCardStyle: CompiledCardSurfaceStyle? = nil

    /// Card config and specular tokens live behind the pointer-sized `compiledCardStyle`
    /// so `AppSkinPalette` stays small inside SwiftUI `Body` stack frames (< 8 KB).
    var settingsCard: SettingsCardThemeConfig { compiledCardStyle?.sourceConfig ?? SettingsCardThemeConfig() }
    var specularHighlightEnabled: Bool { compiledCardStyle?.specularHighlightEnabled ?? true }
    var specularRimIntensity: Double { compiledCardStyle?.specularRimIntensity ?? 0.28 }

    var settingsTitleColor: Color {
        if let hex = settingsCard.titleColorHex, let ui = UIColor(hexString: hex) {
            return Color(uiColor: ui)
        }
        return inkPrimary
    }

    var settingsSubtitleColor: Color {
        if let hex = settingsCard.subtitleColorHex, let ui = UIColor(hexString: hex) {
            return Color(uiColor: ui)
        }
        return inkSecondary
    }

    var resolvedBackgroundImageFilename: String? {
        if isDarkAppearance, let dark = darkBackgroundImageFilename, !dark.isEmpty {
            return dark
        }
        if let light = backgroundImageFilename, !light.isEmpty {
            return light
        }
        return nil
    }

    var hasCustomWallpaper: Bool {
        resolvedBackgroundImageFilename != nil
    }

    /// True when the active theme configures any custom canvas backdrop layer:
    /// portrait wallpaper, landscape wallpaper, per-tab wallpaper override, or top ambient glow.
    var hasCustomCanvasBackdrop: Bool {
        hasCustomWallpaper || hasExtraCanvasBackdrop
    }

    var groupedCanvas: Color {
        if isDarkAppearance {
            return canvasTop
        }
        return skinKind == .pureGlass
            ? Color(red: 0.949, green: 0.949, blue: 0.969)
            : canvasBottom
    }

    var destructiveInk: Color {
        isDarkAppearance
            ? Color(red: 1.0, green: 0.41, blue: 0.43)
            : Color(red: 0.85, green: 0.17, blue: 0.20)
    }

    var usesLiquidGlassChrome: Bool {
        true
    }

    /// Proportionally scales any card's design `base` corner radius according to the theme's global
    /// `cardCornerRadius` (default 20pt -> 1.0x), so adjusting the global corner radius slider moves EVERY card.
    func scaledCornerRadius(base: CGFloat) -> CGFloat {
        let scale = cardCornerRadius / 20.0
        return min(max(base * scale, 4), 28)
    }

    /// Ultra-lightweight color-only palette for theme thumbnails, reader strip mini-cards,
    /// and 4-column swatch grids. Skips `CompiledCardSurfaceStyle` / CSS / base64 sticker parsing
    /// so rendering 20–100+ imported themes stays O(1) and 120Hz hitch-free.
    struct ThemeSwatchColors: Sendable {
        let canvasTop: Color
        let cardSurface: Color
        let accent: Color
        let inkPrimary: Color
        let inkSecondary: Color
        let inkMuted: Color
        let cardBorder: Color
        let paperBackground: Color
        let paperInk: Color
    }

    static func lightweightSwatchColors(for pack: ThemePack, isDark: Bool) -> ThemeSwatchColors {
        let base = palette(for: pack.baseSkin, colorScheme: isDark ? .dark : .light)
        let accentHex = isDark ? (pack.chrome.darkAccentHex ?? pack.chrome.accentHex) : pack.chrome.accentHex
        let accent = accentHex.flatMap { UIColor(hexString: $0) }.map(Color.init(uiColor:)) ?? base.accent

        let canvasHex = isDark ? pack.chrome.darkCanvasTintHex : pack.chrome.canvasTintHex
        let canvasUI = canvasHex.flatMap { UIColor(hexString: $0) }
        let canvasTop = canvasUI.map(Color.init(uiColor:)) ?? base.canvasTop

        let cardHex = isDark ? pack.chrome.darkCardSurfaceHex : pack.chrome.cardSurfaceHex
        let cardSurface: Color = {
            if let hex = cardHex, let ui = UIColor(hexString: hex) { return Color(uiColor: ui) }
            if let canvasUI {
                return Color(uiColor: ThemeColorExtractor.blend(canvasUI, with: .white, ratio: isDark ? 0.08 : 0.72))
            }
            return base.cardSurface
        }()

        let borderHex = isDark ? pack.chrome.darkCardBorderHex : pack.chrome.cardBorderHex
        let cardBorder = borderHex.flatMap { UIColor(hexString: $0) }.map(Color.init(uiColor:)) ?? base.cardBorder

        let inkHex = isDark ? pack.chrome.darkInkPrimaryHex : pack.chrome.inkPrimaryHex
        let customInkUI = inkHex.flatMap { UIColor(hexString: $0) }
        let inkPrimary = customInkUI.map(Color.init(uiColor:)) ?? base.inkPrimary
        let inkSecondary = customInkUI.map { Color(uiColor: $0).opacity(0.68) } ?? base.inkSecondary
        let inkMuted = customInkUI.map { Color(uiColor: $0).opacity(0.50) } ?? base.inkMuted

        let paperPair = pack.readerPaper.resolvedPaperHexPair(isDark: isDark)
        let paperBackground = paperPair.flatMap { UIColor(hexString: $0.backgroundHex) }.map(Color.init(uiColor:)) ?? cardSurface
        let paperInk = paperPair.flatMap { UIColor(hexString: $0.textHex) }.map(Color.init(uiColor:)) ?? inkPrimary

        return ThemeSwatchColors(
            canvasTop: canvasTop,
            cardSurface: cardSurface,
            accent: accent,
            inkPrimary: inkPrimary,
            inkSecondary: inkSecondary,
            inkMuted: inkMuted,
            cardBorder: cardBorder,
            paperBackground: paperBackground,
            paperInk: paperInk
        )
    }

    static func palette(for pack: ThemePack, colorScheme: ColorScheme, tabKey: String? = nil) -> AppSkinPalette {
        let base = palette(for: pack.baseSkin, colorScheme: colorScheme)
        let isDark = (colorScheme == .dark)

        let resolvedAccentUI: UIColor? = {
            if isDark {
                if let darkHex = pack.chrome.darkAccentHex, let ui = UIColor(hexString: darkHex) {
                    return ui
                }
                if let lightHex = pack.chrome.accentHex, let ui = UIColor(hexString: lightHex) {
                    return ThemeColorExtractor.harmonizeAccentForDarkMode(ui)
                }
                return nil
            } else {
                return pack.chrome.accentHex.flatMap { UIColor(hexString: $0) }
            }
        }()

        let resolvedCanvasUI: UIColor? = {
            if isDark {
                if let darkHex = pack.chrome.darkCanvasTintHex, let ui = UIColor(hexString: darkHex) {
                    return ui
                }
                if let lightHex = pack.chrome.canvasTintHex, let ui = UIColor(hexString: lightHex) {
                    return ThemeColorExtractor.harmonizeCanvasForDarkMode(ui)
                }
                return nil
            } else {
                return pack.chrome.canvasTintHex.flatMap { UIColor(hexString: $0) }
            }
        }()

        let resolvedGlassTintUI: UIColor? = {
            if isDark {
                if let hex = pack.chrome.darkGlassTintHex, let ui = UIColor(hexString: hex) { return ui }
                if let hex = pack.chrome.glassTintHex, let ui = UIColor(hexString: hex) {
                    return ThemeColorExtractor.harmonizeAccentForDarkMode(ui)
                }
                return nil
            } else {
                return pack.chrome.glassTintHex.flatMap { UIColor(hexString: $0) }
            }
        }()

        let resolvedAccent = resolvedAccentUI.map { Color(uiColor: $0) }
        let resolvedCanvasTop = resolvedCanvasUI.map { Color(uiColor: $0) }
        let resolvedCanvasBottom: Color? = resolvedCanvasUI.map { ui in
            let shade = isDark ? UIColor.black : UIColor(red: 0.90, green: 0.91, blue: 0.94, alpha: 1)
            return Color(uiColor: ThemeColorExtractor.blend(ui, with: shade, ratio: isDark ? 0.16 : 0.25))
        }

        let resolvedCustomCardUI: UIColor? = {
            if isDark {
                return pack.chrome.darkCardSurfaceHex.flatMap { UIColor(hexString: $0) }
            }
            return pack.chrome.cardSurfaceHex.flatMap { UIColor(hexString: $0) }
        }()

        let resolvedCardSurface: Color = {
            if let custom = resolvedCustomCardUI { return Color(uiColor: custom) }
            guard let canvasUI = resolvedCanvasUI else { return base.cardSurface }
            let target = UIColor.white
            let blended = ThemeColorExtractor.blend(canvasUI, with: target, ratio: isDark ? 0.08 : 0.72)
            return Color(uiColor: blended)
        }()
        let resolvedCardElevated: Color = {
            if let custom = resolvedCustomCardUI {
                let target = isDark ? UIColor.white : UIColor(red: 0.88, green: 0.89, blue: 0.92, alpha: 1)
                return Color(uiColor: ThemeColorExtractor.blend(custom, with: target, ratio: isDark ? 0.12 : 0.18))
            }
            guard let canvasUI = resolvedCanvasUI else { return base.cardElevated }
            let target = isDark ? UIColor.white : UIColor(red: 0.88, green: 0.89, blue: 0.92, alpha: 1)
            let blended = ThemeColorExtractor.blend(canvasUI, with: target, ratio: isDark ? 0.14 : 0.24)
            return Color(uiColor: blended)
        }()

        let resolvedCardBorder: Color = {
            if isDark, let hex = pack.chrome.darkCardBorderHex, let ui = UIColor(hexString: hex) {
                return Color(uiColor: ui)
            }
            if !isDark, let hex = pack.chrome.cardBorderHex, let ui = UIColor(hexString: hex) {
                return Color(uiColor: ui)
            }
            return base.cardBorder
        }()

        let resolvedButtonFg: Color = {
            guard let accentUI = resolvedAccentUI else { return base.primaryButtonFg }
            return accentUI.isPerceivedDark
                ? Color.white
                : Color(red: 0.07, green: 0.07, blue: 0.08)
        }()

        let resolvedCustomInkUI: UIColor? = {
            if isDark {
                return pack.chrome.darkInkPrimaryHex.flatMap { UIColor(hexString: $0) }
            }
            return pack.chrome.inkPrimaryHex.flatMap { UIColor(hexString: $0) }
        }()

        let resolvedTabBg = pack.chrome.resolvedBackgroundImage(forTabKey: tabKey, isDark: isDark)
        let hasWallpaper = resolvedTabBg.filename != nil
        let hasLandscapeImage = (pack.chrome.landscapeBackgroundImageFilename?.isEmpty == false)
            || (pack.chrome.darkLandscapeBackgroundImageFilename?.isEmpty == false)
        let hasAnyTabImage = pack.chrome.tabWallpaperOverrides.values.contains(where: \.hasAnyImage)
        let hasExtraBackdrop = hasLandscapeImage || pack.chrome.canvasGlowIntensity > 0.01 || hasAnyTabImage

        let resolvedInkPrimary: Color = resolvedCustomInkUI.map { Color(uiColor: $0) } ?? base.inkPrimary
        let resolvedInkSecondary: Color = {
            if let customInk = resolvedCustomInkUI {
                return Color(uiColor: customInk).opacity(hasWallpaper && isDark ? 0.86 : 0.68)
            }
            return hasWallpaper && isDark ? Color.white.opacity(0.86) : base.inkSecondary
        }()
        let resolvedInkMuted: Color = {
            if let customInk = resolvedCustomInkUI {
                return Color(uiColor: customInk).opacity(hasWallpaper && isDark ? 0.70 : 0.50)
            }
            return hasWallpaper && isDark ? Color.white.opacity(0.70) : base.inkMuted
        }()

        let surfaceTokens = pack.resolvedSurfaceTokens
        let finalAccent = resolvedAccent ?? base.accent
        let finalCardOpacity = min(max(pack.chrome.cardOpacity, 0.0), 1.0)
        let compiledCard = CompiledCardSurfaceStyle.compile(
            settingsCard: pack.chrome.settingsCard,
            isDarkAppearance: isDark,
            accent: finalAccent,
            inkPrimary: resolvedInkPrimary,
            inkSecondary: resolvedInkSecondary,
            cardSurface: resolvedCardSurface,
            cardBorder: resolvedCardBorder,
            cardBorderWidth: base.cardBorderWidth,
            cardOpacity: finalCardOpacity,
            specularHighlightEnabled: surfaceTokens.specularHighlightEnabled,
            specularRimIntensity: surfaceTokens.specularRimIntensity
        )
        let lightBgFilename = (tabKey != nil && !isDark) ? resolvedTabBg.filename : pack.chrome.backgroundImageFilename
        let darkBgFilename = (tabKey != nil && isDark) ? resolvedTabBg.filename : pack.chrome.darkBackgroundImageFilename
        return AppSkinPalette(
            canvasTop: resolvedCanvasTop ?? base.canvasTop,
            canvasBottom: resolvedCanvasBottom ?? base.canvasBottom,
            cardSurface: resolvedCardSurface,
            cardElevated: resolvedCardElevated,
            cardBorder: resolvedCardBorder,
            cardBorderWidth: base.cardBorderWidth,
            inkPrimary: resolvedInkPrimary,
            inkSecondary: resolvedInkSecondary,
            inkMuted: resolvedInkMuted,
            accent: finalAccent,
            primaryButtonBg: finalAccent,
            primaryButtonFg: resolvedButtonFg,
            shelfTop: base.shelfTop,
            shelfBottom: base.shelfBottom,
            shelfShadow: base.shelfShadow,
            cardCornerRadius: CGFloat(min(max(pack.chrome.cardCornerRadius, 8), 30)),
            cardOpacity: finalCardOpacity,
            backgroundImageFilename: lightBgFilename,
            darkBackgroundImageFilename: darkBgFilename,
            backgroundBlur: CGFloat(min(max(resolvedTabBg.blur, 0), 32)),
            backgroundOverlayOpacity: min(max(resolvedTabBg.overlayOpacity, 0.0), 0.95),
            glassMaterialStyle: pack.chrome.glassStyle,
            glassTintColor: resolvedGlassTintUI.map { Color(uiColor: $0) },
            glassTintOpacity: min(max(pack.chrome.glassTintOpacity, 0.0), 0.45),
            titleFontStyle: pack.chrome.titleFontStyle,
            listDensity: pack.chrome.listDensity,
            isDarkAppearance: isDark,
            skinKind: pack.baseSkin,
            hasExtraCanvasBackdrop: hasExtraBackdrop,
            compiledCardStyle: compiledCard
        )
    }

    static func palette(for skin: AppSkinKind = .pureGlass, colorScheme: ColorScheme) -> AppSkinPalette {
        let isDark = (colorScheme == .dark)
        switch skin {
        case .pureGlass:
            if isDark {
                return AppSkinPalette(
                    canvasTop: Color.black,
                    canvasBottom: Color.black,
                    cardSurface: Color(red: 0.11, green: 0.11, blue: 0.118),
                    cardElevated: Color(red: 0.173, green: 0.173, blue: 0.18),
                    cardBorder: Color.white.opacity(0.11),
                    cardBorderWidth: 0.5,
                    inkPrimary: Color(red: 0.96, green: 0.96, blue: 0.97),
                    inkSecondary: Color(red: 0.68, green: 0.68, blue: 0.70),
                    inkMuted: Color(red: 0.56, green: 0.56, blue: 0.58),
                    accent: Color(red: 0.04, green: 0.52, blue: 1.0),
                    primaryButtonBg: Color(red: 0.04, green: 0.52, blue: 1.0),
                    primaryButtonFg: Color.white,
                    shelfTop: Color(red: 0.14, green: 0.14, blue: 0.15),
                    shelfBottom: Color(red: 0.10, green: 0.10, blue: 0.11),
                    shelfShadow: Color.black.opacity(0.42),
                    glassMaterialStyle: .clear,
                    titleFontStyle: .systemModern,
                    isDarkAppearance: true,
                    skinKind: .pureGlass
                )
            } else {
                return AppSkinPalette(
                    canvasTop: Color.white,
                    canvasBottom: Color(red: 0.949, green: 0.949, blue: 0.969),
                    cardSurface: Color.white,
                    cardElevated: Color(red: 0.949, green: 0.949, blue: 0.969),
                    cardBorder: Color.black.opacity(0.065),
                    cardBorderWidth: 0.5,
                    inkPrimary: Color(red: 0.07, green: 0.07, blue: 0.08),
                    inkSecondary: Color(red: 0.36, green: 0.36, blue: 0.39),
                    inkMuted: Color(red: 0.55, green: 0.55, blue: 0.58),
                    accent: Color(red: 0.0, green: 0.478, blue: 1.0),
                    primaryButtonBg: Color(red: 0.0, green: 0.478, blue: 1.0),
                    primaryButtonFg: Color.white,
                    shelfTop: Color(red: 0.95, green: 0.95, blue: 0.96),
                    shelfBottom: Color(red: 0.91, green: 0.91, blue: 0.93),
                    shelfShadow: Color.black.opacity(0.09),
                    glassMaterialStyle: .clear,
                    titleFontStyle: .systemModern,
                    isDarkAppearance: false,
                    skinKind: .pureGlass
                )
            }

        case .mistCeladon:
            if isDark {
                return AppSkinPalette(
                    canvasTop: Color(red: 0.035, green: 0.065, blue: 0.058),
                    canvasBottom: Color(red: 0.025, green: 0.050, blue: 0.045),
                    cardSurface: Color(red: 0.085, green: 0.125, blue: 0.115),
                    cardElevated: Color(red: 0.125, green: 0.175, blue: 0.162),
                    cardBorder: Color(red: 0.55, green: 0.92, blue: 0.85).opacity(0.14),
                    cardBorderWidth: 0.5,
                    inkPrimary: Color(red: 0.93, green: 0.97, blue: 0.96),
                    inkSecondary: Color(red: 0.67, green: 0.78, blue: 0.75),
                    inkMuted: Color(red: 0.50, green: 0.62, blue: 0.59),
                    accent: Color(red: 0.18, green: 0.83, blue: 0.75),
                    primaryButtonBg: Color(red: 0.18, green: 0.83, blue: 0.75),
                    primaryButtonFg: Color(red: 0.04, green: 0.12, blue: 0.10),
                    shelfTop: Color(red: 0.11, green: 0.16, blue: 0.15),
                    shelfBottom: Color(red: 0.08, green: 0.12, blue: 0.11),
                    shelfShadow: Color.black.opacity(0.45),
                    glassMaterialStyle: .regular,
                    titleFontStyle: .systemModern,
                    isDarkAppearance: true,
                    skinKind: .mistCeladon
                )
            } else {
                return AppSkinPalette(
                    canvasTop: Color(red: 0.965, green: 0.985, blue: 0.978),
                    canvasBottom: Color(red: 0.925, green: 0.960, blue: 0.948),
                    cardSurface: Color.white,
                    cardElevated: Color(red: 0.915, green: 0.955, blue: 0.942),
                    cardBorder: Color(red: 0.05, green: 0.35, blue: 0.30).opacity(0.08),
                    cardBorderWidth: 0.5,
                    inkPrimary: Color(red: 0.07, green: 0.14, blue: 0.12),
                    inkSecondary: Color(red: 0.28, green: 0.40, blue: 0.37),
                    inkMuted: Color(red: 0.46, green: 0.56, blue: 0.53),
                    accent: Color(red: 0.05, green: 0.58, blue: 0.53),
                    primaryButtonBg: Color(red: 0.05, green: 0.58, blue: 0.53),
                    primaryButtonFg: Color.white,
                    shelfTop: Color(red: 0.90, green: 0.94, blue: 0.92),
                    shelfBottom: Color(red: 0.84, green: 0.90, blue: 0.87),
                    shelfShadow: Color(red: 0.05, green: 0.25, blue: 0.20).opacity(0.10),
                    glassMaterialStyle: .regular,
                    titleFontStyle: .systemModern,
                    isDarkAppearance: false,
                    skinKind: .mistCeladon
                )
            }

        case .midnightPrism:
            if isDark {
                return AppSkinPalette(
                    canvasTop: Color(red: 0.032, green: 0.045, blue: 0.075),
                    canvasBottom: Color(red: 0.022, green: 0.032, blue: 0.056),
                    cardSurface: Color(red: 0.082, green: 0.105, blue: 0.155),
                    cardElevated: Color(red: 0.125, green: 0.155, blue: 0.215),
                    cardBorder: Color(red: 0.55, green: 0.76, blue: 1.0).opacity(0.14),
                    cardBorderWidth: 0.5,
                    inkPrimary: Color(red: 0.94, green: 0.96, blue: 0.99),
                    inkSecondary: Color(red: 0.68, green: 0.74, blue: 0.84),
                    inkMuted: Color(red: 0.52, green: 0.58, blue: 0.68),
                    accent: Color(red: 0.22, green: 0.74, blue: 0.97),
                    primaryButtonBg: Color(red: 0.22, green: 0.74, blue: 0.97),
                    primaryButtonFg: Color(red: 0.03, green: 0.08, blue: 0.14),
                    shelfTop: Color(red: 0.11, green: 0.14, blue: 0.20),
                    shelfBottom: Color(red: 0.08, green: 0.10, blue: 0.15),
                    shelfShadow: Color.black.opacity(0.48),
                    glassMaterialStyle: .regular,
                    titleFontStyle: .systemModern,
                    isDarkAppearance: true,
                    skinKind: .midnightPrism
                )
            } else {
                return AppSkinPalette(
                    canvasTop: Color(red: 0.968, green: 0.976, blue: 0.992),
                    canvasBottom: Color(red: 0.932, green: 0.948, blue: 0.976),
                    cardSurface: Color.white,
                    cardElevated: Color(red: 0.925, green: 0.942, blue: 0.972),
                    cardBorder: Color(red: 0.18, green: 0.25, blue: 0.45).opacity(0.08),
                    cardBorderWidth: 0.5,
                    inkPrimary: Color(red: 0.08, green: 0.10, blue: 0.16),
                    inkSecondary: Color(red: 0.34, green: 0.39, blue: 0.49),
                    inkMuted: Color(red: 0.50, green: 0.55, blue: 0.65),
                    accent: Color(red: 0.31, green: 0.275, blue: 0.898),
                    primaryButtonBg: Color(red: 0.31, green: 0.275, blue: 0.898),
                    primaryButtonFg: Color.white,
                    shelfTop: Color(red: 0.91, green: 0.93, blue: 0.97),
                    shelfBottom: Color(red: 0.86, green: 0.89, blue: 0.95),
                    shelfShadow: Color(red: 0.10, green: 0.16, blue: 0.32).opacity(0.10),
                    glassMaterialStyle: .regular,
                    titleFontStyle: .systemModern,
                    isDarkAppearance: false,
                    skinKind: .midnightPrism
                )
            }
        }
    }

    var canvasGradient: LinearGradient {
        LinearGradient(colors: [canvasTop, canvasTop], startPoint: .top, endPoint: .bottom)
    }

    var shelfGradient: LinearGradient {
        LinearGradient(colors: [shelfTop, shelfBottom], startPoint: .top, endPoint: .bottom)
    }
}

/// Thread-safe bridge keeping `Font.bookSerif(...)` and `Font.appTitle(...)` globally synchronized
/// with both the active theme's `titleFontStyle` and the user's independent `AppGlobalFontStore`.
enum ThemeDisplayFontBridge {
    struct State: Sendable {
        var themeStyle: ThemeTitleFontStyle = .systemModern
        var globalPreset: AppGlobalFontPreset = .followTheme
        var globalCustomPostScriptName: String? = nil
        var globalBoldPostScriptName: String? = nil

        func resolvedPostScriptName(isBold: Bool) -> String? {
            if isBold, let bold = globalBoldPostScriptName, !bold.isEmpty {
                return bold
            }
            if let regular = globalCustomPostScriptName, !regular.isEmpty {
                return regular
            }
            return nil
        }
    }

    private static let lock = OSAllocatedUnfairLock<State>(initialState: State())

    static var current: ThemeTitleFontStyle {
        lock.withLock { $0.themeStyle }
    }

    static var currentState: State {
        lock.withLock { $0 }
    }

    static func set(_ style: ThemeTitleFontStyle) {
        lock.withLock { $0.themeStyle = style }
    }

    static func setGlobalOverride(
        preset: AppGlobalFontPreset,
        customPostScriptName: String?,
        boldPostScriptName: String? = nil
    ) {
        lock.withLock {
            $0.globalPreset = preset
            $0.globalCustomPostScriptName = customPostScriptName
            $0.globalBoldPostScriptName = boldPostScriptName
        }
        AppGlobalFontSignal.shared.bump()
    }
}

extension Font {
    private final class SerifFontProbeCache: @unchecked Sendable {
        static let shared = SerifFontProbeCache()
        struct Entry: Sendable {
            var revision: Int = -1
            var boldPS: String? = nil
            var regularPS: String? = nil
        }
        private let lock = OSAllocatedUnfairLock<Entry>(initialState: Entry())

        func resolvedName(isBold: Bool, revision: Int) -> String? {
            lock.withLock { entry in
                if entry.revision != revision {
                    entry.revision = revision
                    if UIFont(name: "STSongti-SC-Bold", size: 16) != nil {
                        entry.boldPS = "STSongti-SC-Bold"
                    } else if UIFont(name: "HiraMinProN-W6", size: 16) != nil {
                        entry.boldPS = "HiraMinProN-W6"
                    } else {
                        entry.boldPS = nil
                    }
                    if UIFont(name: "STSongti-SC-Regular", size: 16) != nil {
                        entry.regularPS = "STSongti-SC-Regular"
                    } else if UIFont(name: "HiraMinProN-W3", size: 16) != nil {
                        entry.regularPS = "HiraMinProN-W3"
                    } else {
                        entry.regularPS = nil
                    }
                }
                return isBold ? entry.boldPS : entry.regularPS
            }
        }
    }

    /// Explicit literary Songti / Mincho serif font (used where true book serif is required, such as quote postcards).
    static func literalSerif(size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        let isBold = (weight == .bold || weight == .semibold || weight == .heavy || weight == .black)
        let rev = AppGlobalFontSignal.shared.revisionSnapshot
        if let psName = SerifFontProbeCache.shared.resolvedName(isBold: isBold, revision: rev) {
            return .custom(psName, size: size)
        }
        return Font.systemUnoverridden(size: size, weight: weight, design: .serif)
    }

    private static func resolvedGlobalOverrideFont(size: CGFloat, weight: Font.Weight) -> Font? {
        _ = AppGlobalFontSignal.shared.revision
        let state = ThemeDisplayFontBridge.currentState
        if state.globalPreset == .followTheme { return nil }
        let isBold = (weight == .bold || weight == .semibold || weight == .heavy || weight == .black)
        if let customPS = state.resolvedPostScriptName(isBold: isBold) {
            return .custom(customPS, size: size).weight(weight)
        }
        switch state.globalPreset {
        case .followTheme: return nil
        case .systemDefault: return Font.systemUnoverridden(size: size, weight: weight, design: .default)
        case .rounded: return Font.systemUnoverridden(size: size, weight: weight, design: .rounded)
        case .serif, .kai, .fangsong: return .literalSerif(size: size, weight: weight)
        case .monospaced: return Font.systemUnoverridden(size: size, weight: weight, design: .monospaced)
        case .custom: return nil
        }
    }

    /// Global display heading font honoring the user's independent global UI font or active theme's `titleFontStyle`.
    static func bookSerif(size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        if let override = resolvedGlobalOverrideFont(size: size, weight: weight) {
            return override
        }
        switch ThemeDisplayFontBridge.current {
        case .systemModern:
            return Font.systemUnoverridden(size: size, weight: weight, design: .default)
        case .rounded:
            return Font.systemUnoverridden(size: size, weight: weight, design: .rounded)
        case .bookSerif:
            return .literalSerif(size: size, weight: weight)
        }
    }

    /// Theme-aware title font honoring the user's independent global UI font or an explicit `AppSkinPalette`'s `ThemeTitleFontStyle`.
    static func appTitle(size: CGFloat, weight: Font.Weight = .bold, palette: AppSkinPalette) -> Font {
        if let override = resolvedGlobalOverrideFont(size: size, weight: weight) {
            return override
        }
        switch palette.titleFontStyle {
        case .systemModern:
            return Font.systemUnoverridden(size: size, weight: weight, design: .default)
        case .rounded:
            return Font.systemUnoverridden(size: size, weight: weight, design: .rounded)
        case .bookSerif:
            return .literalSerif(size: size, weight: weight)
        }
    }
}
