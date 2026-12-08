import SwiftUI

/// Multi-skin theme registry decoupled from business logic.
enum AppSkinKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case liquidGlass
    case tactileBookcraft
    case songInk
    case eInkGeek

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .liquidGlass: return "原生清朗"
        case .tactileBookcraft: return "实体书房"
        case .songInk: return "宋韵宣纸"
        case .eInkGeek: return "墨水极客"
        }
    }

    var tagline: String {
        switch self {
        case .liquidGlass: return "极净画布与 iOS 27 液态玻璃"
        case .tactileBookcraft: return "暖亚麻与木质书架"
        case .songInk: return "宣纸留白与朱砂印"
        case .eInkGeek: return "电子纸高对比硬卡"
        }
    }
}

/// Semantic visual tokens for the app chrome (Bookshelf, Discover, Settings, Stats, HUD).
/// Automatically adapts for Light and Dark appearance across every registered skin.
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
        let shadow = Color(red: 0.16, green: 0.11, blue: 0.06)
        let threadTop = Color(red: 0.14, green: 0.22, blue: 0.34)
        let threadBottom = Color(red: 0.09, green: 0.14, blue: 0.23)
        let threadPaper = Color(red: 0.965, green: 0.94, blue: 0.88)
        let threadInk = Color(red: 0.17, green: 0.14, blue: 0.11)
        let modernPaper = Color(red: 0.965, green: 0.945, blue: 0.905)
        let modernInk = Color(red: 0.16, green: 0.13, blue: 0.10)
        let modernMuted = Color(red: 0.45, green: 0.39, blue: 0.32)
        let sealInk = Color(red: 0.99, green: 0.96, blue: 0.92)
        let sealFill = Color(red: 0.72, green: 0.23, blue: 0.17)
        let bandInk = Color(red: 0.24, green: 0.19, blue: 0.14)
        let bandMuted = Color(red: 0.45, green: 0.38, blue: 0.31)
        let bandPaper = Color(red: 0.97, green: 0.945, blue: 0.90)
        let titleInk = Color(red: 0.98, green: 0.955, blue: 0.91)
        let thumbnailTitleInk = Color(red: 0.97, green: 0.94, blue: 0.89)
        let updateBadge = Color(red: 0.78, green: 0.22, blue: 0.16)

        func cloth(for seed: String) -> (top: Color, bottom: Color, accent: Color) {
            let values: [(Color, Color, Color)] = [
                (Color(red: 0.18, green: 0.27, blue: 0.39), Color(red: 0.11, green: 0.17, blue: 0.27), Color(red: 0.77, green: 0.36, blue: 0.24)),
                (Color(red: 0.15, green: 0.31, blue: 0.29), Color(red: 0.09, green: 0.20, blue: 0.19), Color(red: 0.27, green: 0.62, blue: 0.56)),
                (Color(red: 0.48, green: 0.27, blue: 0.20), Color(red: 0.31, green: 0.16, blue: 0.12), Color(red: 0.83, green: 0.49, blue: 0.27)),
                (Color(red: 0.31, green: 0.25, blue: 0.41), Color(red: 0.19, green: 0.14, blue: 0.27), Color(red: 0.62, green: 0.49, blue: 0.79)),
                (Color(red: 0.36, green: 0.32, blue: 0.23), Color(red: 0.23, green: 0.20, blue: 0.14), Color(red: 0.78, green: 0.56, blue: 0.28)),
                (Color(red: 0.22, green: 0.28, blue: 0.24), Color(red: 0.14, green: 0.18, blue: 0.15), Color(red: 0.52, green: 0.65, blue: 0.49))
            ]
            return values[index(for: seed, count: values.count)]
        }

        func thumbnailCloth(for seed: String) -> (top: Color, bottom: Color) {
            let values: [(Color, Color)] = [
                (Color(red: 0.20, green: 0.29, blue: 0.40), Color(red: 0.10, green: 0.16, blue: 0.25)),
                (Color(red: 0.17, green: 0.32, blue: 0.29), Color(red: 0.09, green: 0.19, blue: 0.17)),
                (Color(red: 0.48, green: 0.24, blue: 0.19), Color(red: 0.27, green: 0.12, blue: 0.09)),
                (Color(red: 0.30, green: 0.24, blue: 0.40), Color(red: 0.17, green: 0.13, blue: 0.25)),
                (Color(red: 0.36, green: 0.30, blue: 0.21), Color(red: 0.20, green: 0.16, blue: 0.11))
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
        static let warmLinen = Self(paper: Color(red: 0.965, green: 0.945, blue: 0.90), ink: Color(red: 0.17, green: 0.135, blue: 0.10), accent: Color(red: 0.72, green: 0.24, blue: 0.17))
        static let parchment = Self(paper: Color(red: 0.945, green: 0.895, blue: 0.805), ink: Color(red: 0.21, green: 0.145, blue: 0.095), accent: Color(red: 0.72, green: 0.24, blue: 0.17))
        static let celadon = Self(paper: Color(red: 0.92, green: 0.95, blue: 0.925), ink: Color(red: 0.12, green: 0.18, blue: 0.15), accent: Color(red: 0.18, green: 0.42, blue: 0.34))
        static let walnutNight = Self(paper: Color(red: 0.115, green: 0.10, blue: 0.09), ink: Color(red: 0.93, green: 0.90, blue: 0.85), accent: Color(red: 0.85, green: 0.46, blue: 0.32))
    }

    let canvasTop: Color
    let canvasBottom: Color
    let cardSurface: Color
    let cardElevated: Color
    let cardBorder: Color
    let cardBorderWidth: CGFloat
    let usesHardShadow: Bool
    let inkPrimary: Color
    let inkSecondary: Color
    let inkMuted: Color
    let accent: Color
    let primaryButtonBg: Color
    let primaryButtonFg: Color
    let shelfTop: Color
    let shelfBottom: Color
    let shelfShadow: Color
    var cardCornerRadius: CGFloat = 18
    var cardOpacity: Double = 1.0
    var backgroundImageFilename: String? = nil
    var darkBackgroundImageFilename: String? = nil
    var backgroundBlur: CGFloat = 0
    var backgroundOverlayOpacity: Double = 0.65
    var shelfPlankStyle: ShelfPlankStyle = .warmWood
    var dockStyle: DockChromeStyle = .liquidGlass
    var coverlessBookStyle: CoverlessBookStyle = .clothHardcover
    var audiobookStageStyle: AudiobookStageStyle = .ambientGlow
    var glassMaterialStyle: LiquidGlassMaterialStyle = .regular
    var glassTintColor: Color? = nil
    var glassTintOpacity: Double = 0.0
    var titleFontStyle: ThemeTitleFontStyle = .bookSerif
    var listDensity: ThemeListDensity = .standard
    var isDarkAppearance: Bool = false
    var skinKind: AppSkinKind = .tactileBookcraft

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

    var groupedCanvas: Color {
        if skinKind == .liquidGlass {
            return isDarkAppearance
                ? Color.black
                : Color(red: 0.949, green: 0.949, blue: 0.969)
        }
        return canvasTop
    }

    var destructiveInk: Color {
        isDarkAppearance
            ? Color(red: 1.0, green: 0.41, blue: 0.43)
            : Color(red: 0.85, green: 0.17, blue: 0.20)
    }

    var usesLiquidGlassChrome: Bool {
        skinKind == .liquidGlass || dockStyle == .liquidGlass
    }

    static func palette(for pack: ThemePack, colorScheme: ColorScheme) -> AppSkinPalette {
        let base = palette(for: pack.baseSkin, colorScheme: colorScheme)
        let isDark = (colorScheme == .dark)

        // Resolve accent with dual-mode override + automatic dark-mode luminance protection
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

        // Resolve canvas with dual-mode override + automatic dark-mode contrast protection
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
            let shade = isDark ? UIColor.black : UIColor(red: 0.78, green: 0.72, blue: 0.62, alpha: 1)
            return Color(uiColor: ThemeColorExtractor.blend(ui, with: shade, ratio: isDark ? 0.22 : 0.08))
        }

        // Harmonize card surfaces subtly toward custom canvas so cards never clash
        let resolvedCardSurface: Color = {
            guard let canvasUI = resolvedCanvasUI else { return base.cardSurface }
            let target = UIColor.white
            let blended = ThemeColorExtractor.blend(canvasUI, with: target, ratio: isDark ? 0.06 : 0.58)
            return Color(uiColor: blended)
        }()
        let resolvedCardElevated: Color = {
            guard let canvasUI = resolvedCanvasUI else { return base.cardElevated }
            let target = isDark ? UIColor.white : UIColor(red: 0.88, green: 0.85, blue: 0.80, alpha: 1)
            let blended = ThemeColorExtractor.blend(canvasUI, with: target, ratio: isDark ? 0.11 : 0.18)
            return Color(uiColor: blended)
        }()

        // Dynamically choose high-contrast foreground for primary buttons on custom accents
        let resolvedButtonFg: Color = {
            guard let accentUI = resolvedAccentUI else { return base.primaryButtonFg }
            return accentUI.isPerceivedDark
                ? Color(red: 0.98, green: 0.97, blue: 0.96)
                : Color(red: 0.09, green: 0.09, blue: 0.10)
        }()

        // Guard secondary/muted ink readability when a wallpaper is active so dark logs never wash out
        let hasWallpaper = pack.chrome.resolvedBackgroundImageFilename(isDark: isDark) != nil
        let resolvedInkSecondary = hasWallpaper && isDark
            ? Color.white.opacity(0.84)
            : base.inkSecondary
        let resolvedInkMuted = hasWallpaper && isDark
            ? Color.white.opacity(0.68)
            : base.inkMuted

        return AppSkinPalette(
            canvasTop: resolvedCanvasTop ?? base.canvasTop,
            canvasBottom: resolvedCanvasBottom ?? base.canvasBottom,
            cardSurface: resolvedCardSurface,
            cardElevated: resolvedCardElevated,
            cardBorder: base.cardBorder,
            cardBorderWidth: base.cardBorderWidth,
            usesHardShadow: base.usesHardShadow,
            inkPrimary: base.inkPrimary,
            inkSecondary: resolvedInkSecondary,
            inkMuted: resolvedInkMuted,
            accent: resolvedAccent ?? base.accent,
            primaryButtonBg: resolvedAccent ?? base.primaryButtonBg,
            primaryButtonFg: resolvedButtonFg,
            shelfTop: base.shelfTop,
            shelfBottom: base.shelfBottom,
            shelfShadow: base.shelfShadow,
            cardCornerRadius: CGFloat(min(max(pack.chrome.cardCornerRadius, 8), 28)),
            cardOpacity: min(max(pack.chrome.cardOpacity, 0.55), 1.0),
            backgroundImageFilename: pack.chrome.backgroundImageFilename,
            darkBackgroundImageFilename: pack.chrome.darkBackgroundImageFilename,
            backgroundBlur: CGFloat(min(max(pack.chrome.backgroundBlur, 0), 28)),
            backgroundOverlayOpacity: min(max(pack.chrome.backgroundOverlayOpacity, 0.10), 0.92),
            shelfPlankStyle: pack.chrome.shelfPlankStyle,
            dockStyle: pack.chrome.dockStyle,
            coverlessBookStyle: pack.chrome.coverlessBookStyle,
            audiobookStageStyle: pack.chrome.audiobookStageStyle,
            glassMaterialStyle: pack.chrome.glassStyle,
            glassTintColor: resolvedGlassTintUI.map { Color(uiColor: $0) },
            glassTintOpacity: min(max(pack.chrome.glassTintOpacity, 0.0), 0.45),
            titleFontStyle: pack.chrome.titleFontStyle,
            listDensity: pack.chrome.listDensity,
            isDarkAppearance: isDark,
            skinKind: pack.baseSkin
        )
    }

    static func palette(for skin: AppSkinKind = .liquidGlass, colorScheme: ColorScheme) -> AppSkinPalette {
        let isDark = (colorScheme == .dark)
        switch skin {
        case .liquidGlass:
            if isDark {
                return AppSkinPalette(
                    canvasTop: Color.black,
                    canvasBottom: Color.black,
                    cardSurface: Color(red: 0.11, green: 0.11, blue: 0.118),
                    cardElevated: Color(red: 0.173, green: 0.173, blue: 0.18),
                    cardBorder: Color.white.opacity(0.11),
                    cardBorderWidth: 0.5,
                    usesHardShadow: false,
                    inkPrimary: Color(red: 0.96, green: 0.96, blue: 0.97),
                    inkSecondary: Color(red: 0.68, green: 0.68, blue: 0.70),
                    inkMuted: Color(red: 0.56, green: 0.56, blue: 0.58),
                    accent: Color(red: 0.04, green: 0.52, blue: 1.0),
                    primaryButtonBg: Color(red: 0.04, green: 0.52, blue: 1.0),
                    primaryButtonFg: Color.white,
                    shelfTop: Color(red: 0.14, green: 0.14, blue: 0.15),
                    shelfBottom: Color(red: 0.10, green: 0.10, blue: 0.11),
                    shelfShadow: Color.black.opacity(0.45),
                    cardCornerRadius: 20,
                    cardOpacity: 1.0,
                    shelfPlankStyle: .none,
                    dockStyle: .liquidGlass,
                    coverlessBookStyle: .modernMinimal,
                    glassMaterialStyle: .clear,
                    titleFontStyle: .systemModern,
                    listDensity: .standard,
                    isDarkAppearance: true,
                    skinKind: .liquidGlass
                )
            } else {
                return AppSkinPalette(
                    canvasTop: Color.white,
                    canvasBottom: Color.white,
                    cardSurface: Color.white,
                    cardElevated: Color(red: 0.949, green: 0.949, blue: 0.969),
                    cardBorder: Color.black.opacity(0.07),
                    cardBorderWidth: 0.5,
                    usesHardShadow: false,
                    inkPrimary: Color(red: 0.07, green: 0.07, blue: 0.08),
                    inkSecondary: Color(red: 0.36, green: 0.36, blue: 0.39),
                    inkMuted: Color(red: 0.55, green: 0.55, blue: 0.58),
                    accent: Color(red: 0.0, green: 0.478, blue: 1.0),
                    primaryButtonBg: Color(red: 0.0, green: 0.478, blue: 1.0),
                    primaryButtonFg: Color.white,
                    shelfTop: Color(red: 0.95, green: 0.95, blue: 0.96),
                    shelfBottom: Color(red: 0.91, green: 0.91, blue: 0.93),
                    shelfShadow: Color.black.opacity(0.10),
                    cardCornerRadius: 20,
                    cardOpacity: 1.0,
                    shelfPlankStyle: .none,
                    dockStyle: .liquidGlass,
                    coverlessBookStyle: .modernMinimal,
                    glassMaterialStyle: .clear,
                    titleFontStyle: .systemModern,
                    listDensity: .standard,
                    isDarkAppearance: false,
                    skinKind: .liquidGlass
                )
            }

        case .tactileBookcraft:
            if colorScheme == .dark {
                return AppSkinPalette(
                    canvasTop: Color(red: 0.11, green: 0.10, blue: 0.09),
                    canvasBottom: Color(red: 0.08, green: 0.07, blue: 0.065),
                    cardSurface: Color(red: 0.15, green: 0.135, blue: 0.12),
                    cardElevated: Color(red: 0.18, green: 0.16, blue: 0.14),
                    cardBorder: Color(red: 0.85, green: 0.76, blue: 0.64).opacity(0.14),
                    cardBorderWidth: 0.85,
                    usesHardShadow: false,
                    inkPrimary: Color(red: 0.94, green: 0.91, blue: 0.86),
                    inkSecondary: Color(red: 0.72, green: 0.67, blue: 0.60),
                    inkMuted: Color(red: 0.52, green: 0.48, blue: 0.43),
                    accent: Color(red: 0.85, green: 0.44, blue: 0.30),
                    primaryButtonBg: Color(red: 0.88, green: 0.82, blue: 0.72),
                    primaryButtonFg: Color(red: 0.12, green: 0.10, blue: 0.08),
                    shelfTop: Color(red: 0.24, green: 0.19, blue: 0.15),
                    shelfBottom: Color(red: 0.16, green: 0.125, blue: 0.10),
                    shelfShadow: Color.black.opacity(0.45)
                )
            } else {
                return AppSkinPalette(
                    canvasTop: Color(red: 0.97, green: 0.95, blue: 0.905),
                    canvasBottom: Color(red: 0.94, green: 0.91, blue: 0.85),
                    cardSurface: Color(red: 0.995, green: 0.988, blue: 0.968),
                    cardElevated: Color(red: 0.965, green: 0.935, blue: 0.88),
                    cardBorder: Color(red: 0.47, green: 0.38, blue: 0.27).opacity(0.16),
                    cardBorderWidth: 0.85,
                    usesHardShadow: false,
                    inkPrimary: Color(red: 0.18, green: 0.14, blue: 0.10),
                    inkSecondary: Color(red: 0.48, green: 0.41, blue: 0.33),
                    inkMuted: Color(red: 0.62, green: 0.54, blue: 0.45),
                    accent: Color(red: 0.72, green: 0.24, blue: 0.17),
                    primaryButtonBg: Color(red: 0.23, green: 0.175, blue: 0.125),
                    primaryButtonFg: Color(red: 0.98, green: 0.96, blue: 0.92),
                    shelfTop: Color(red: 0.87, green: 0.805, blue: 0.71),
                    shelfBottom: Color(red: 0.77, green: 0.69, blue: 0.575),
                    shelfShadow: Color(red: 0.28, green: 0.20, blue: 0.11).opacity(0.20)
                )
            }

        case .songInk:
            if colorScheme == .dark {
                return AppSkinPalette(
                    canvasTop: Color(red: 0.085, green: 0.09, blue: 0.095),
                    canvasBottom: Color(red: 0.065, green: 0.07, blue: 0.075),
                    cardSurface: Color(red: 0.12, green: 0.125, blue: 0.13),
                    cardElevated: Color(red: 0.145, green: 0.15, blue: 0.16),
                    cardBorder: Color(red: 0.82, green: 0.82, blue: 0.79).opacity(0.14),
                    cardBorderWidth: 0.6,
                    usesHardShadow: false,
                    inkPrimary: Color(red: 0.92, green: 0.91, blue: 0.88),
                    inkSecondary: Color(red: 0.66, green: 0.66, blue: 0.63),
                    inkMuted: Color(red: 0.48, green: 0.48, blue: 0.46),
                    accent: Color(red: 0.82, green: 0.32, blue: 0.26),
                    primaryButtonBg: Color(red: 0.86, green: 0.85, blue: 0.81),
                    primaryButtonFg: Color(red: 0.10, green: 0.10, blue: 0.11),
                    shelfTop: Color(red: 0.18, green: 0.20, blue: 0.21),
                    shelfBottom: Color(red: 0.13, green: 0.145, blue: 0.155),
                    shelfShadow: Color.black.opacity(0.40)
                )
            } else {
                return AppSkinPalette(
                    canvasTop: Color(red: 0.955, green: 0.945, blue: 0.92),
                    canvasBottom: Color(red: 0.925, green: 0.915, blue: 0.885),
                    cardSurface: Color(red: 0.985, green: 0.98, blue: 0.96),
                    cardElevated: Color(red: 0.945, green: 0.935, blue: 0.905),
                    cardBorder: Color(red: 0.18, green: 0.17, blue: 0.15).opacity(0.14),
                    cardBorderWidth: 0.6,
                    usesHardShadow: false,
                    inkPrimary: Color(red: 0.145, green: 0.135, blue: 0.12),
                    inkSecondary: Color(red: 0.42, green: 0.40, blue: 0.37),
                    inkMuted: Color(red: 0.56, green: 0.53, blue: 0.49),
                    accent: Color(red: 0.71, green: 0.23, blue: 0.17),
                    primaryButtonBg: Color(red: 0.15, green: 0.14, blue: 0.125),
                    primaryButtonFg: Color(red: 0.97, green: 0.96, blue: 0.93),
                    shelfTop: Color(red: 0.83, green: 0.84, blue: 0.81),
                    shelfBottom: Color(red: 0.74, green: 0.76, blue: 0.73),
                    shelfShadow: Color(red: 0.14, green: 0.14, blue: 0.13).opacity(0.14)
                )
            }

        case .eInkGeek:
            if colorScheme == .dark {
                return AppSkinPalette(
                    canvasTop: Color(red: 0.08, green: 0.082, blue: 0.08),
                    canvasBottom: Color(red: 0.08, green: 0.082, blue: 0.08),
                    cardSurface: Color(red: 0.125, green: 0.13, blue: 0.125),
                    cardElevated: Color(red: 0.16, green: 0.165, blue: 0.16),
                    cardBorder: Color(red: 0.85, green: 0.98, blue: 0.30).opacity(0.65),
                    cardBorderWidth: 1.25,
                    usesHardShadow: true,
                    inkPrimary: Color(red: 0.97, green: 0.97, blue: 0.94),
                    inkSecondary: Color(red: 0.78, green: 0.78, blue: 0.74),
                    inkMuted: Color(red: 0.58, green: 0.58, blue: 0.54),
                    accent: Color(red: 0.80, green: 0.96, blue: 0.28),
                    primaryButtonBg: Color(red: 0.84, green: 0.98, blue: 0.30),
                    primaryButtonFg: Color(red: 0.07, green: 0.07, blue: 0.07),
                    shelfTop: Color(red: 0.20, green: 0.205, blue: 0.195),
                    shelfBottom: Color(red: 0.14, green: 0.145, blue: 0.14),
                    shelfShadow: Color(red: 0.85, green: 0.98, blue: 0.30).opacity(0.24)
                )
            } else {
                return AppSkinPalette(
                    canvasTop: Color(red: 0.925, green: 0.92, blue: 0.895),
                    canvasBottom: Color(red: 0.925, green: 0.92, blue: 0.895),
                    cardSurface: Color(red: 0.975, green: 0.97, blue: 0.95),
                    cardElevated: Color(red: 0.94, green: 0.935, blue: 0.91),
                    cardBorder: Color(red: 0.08, green: 0.08, blue: 0.08),
                    cardBorderWidth: 1.25,
                    usesHardShadow: true,
                    inkPrimary: Color(red: 0.06, green: 0.06, blue: 0.06),
                    inkSecondary: Color(red: 0.26, green: 0.26, blue: 0.24),
                    inkMuted: Color(red: 0.40, green: 0.40, blue: 0.38),
                    accent: Color(red: 0.12, green: 0.44, blue: 0.30),
                    primaryButtonBg: Color(red: 0.08, green: 0.08, blue: 0.08),
                    primaryButtonFg: Color(red: 0.85, green: 0.99, blue: 0.32),
                    shelfTop: Color(red: 0.15, green: 0.15, blue: 0.145),
                    shelfBottom: Color(red: 0.09, green: 0.09, blue: 0.09),
                    shelfShadow: Color(red: 0.08, green: 0.08, blue: 0.08)
                )
            }
        }
    }

    var canvasGradient: LinearGradient {
        LinearGradient(colors: [canvasTop, canvasBottom], startPoint: .top, endPoint: .bottom)
    }

    var shelfGradient: LinearGradient {
        LinearGradient(colors: [shelfTop, shelfBottom], startPoint: .top, endPoint: .bottom)
    }
}

extension Font {
    /// Chinese-friendly Songti serif display font for Bookcraft headings.
    static func bookSerif(size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        let uiName = (weight == .bold || weight == .semibold || weight == .heavy)
            ? "STSongti-SC-Bold"
            : "STSongti-SC-Regular"
        if UIFont(name: uiName, size: size) != nil {
            return .custom(uiName, size: size)
        }
        return .system(size: size, weight: weight, design: .serif)
    }

    /// Theme-aware title font honoring the active pack's `ThemeTitleFontStyle`.
    static func appTitle(size: CGFloat, weight: Font.Weight = .bold, palette: AppSkinPalette) -> Font {
        switch palette.titleFontStyle {
        case .systemModern:
            return .system(size: size, weight: weight, design: .default)
        case .rounded:
            return .system(size: size, weight: weight, design: .rounded)
        case .bookSerif:
            return .bookSerif(size: size, weight: weight)
        }
    }
}
