import SwiftUI
import UIKit

/// Precomputed card-surface visual properties compiled once when an `AppSkinPalette` or `CompiledThemeSnapshot` is built,
/// eliminating per-frame CSS parsing and hex color resolution inside `.studyCard(palette)`.
struct CompiledCardSurfaceStyle: Sendable {
    let cssBorderRadius: CGFloat?
    let customTintColor: Color?
    let resolvedBorderColor: Color
    let resolvedBorderWidth: CGFloat
    let effectiveOpacity: Double
    let hasVisualCustomization: Bool
    let decorationSVG: String?
    let decorationPosition: SettingsCardDecorationPosition
    let backgroundImageFilename: String?
    let backgroundImageOpacity: Double

    static func compile(
        settingsCard sc: SettingsCardThemeConfig,
        isDarkAppearance: Bool,
        accent: Color,
        inkPrimary: Color,
        inkSecondary: Color,
        cardSurface: Color,
        cardBorder: Color,
        cardBorderWidth: CGFloat,
        cardOpacity: Double
    ) -> CompiledCardSurfaceStyle {
        let cssBlock = ReaderCSSStyleSheet.resolveCardBox(css: sc.customCSS, isDark: isDarkAppearance)
        let cssBorderRadius = cssBlock?.borderRadius.map { CGFloat(min(max($0, 4), 32)) }
        let effectiveOpacity = min(max(cardOpacity * sc.cardOpacity, 0.15), 1.0)

        let trait = UITraitCollection(userInterfaceStyle: isDarkAppearance ? .dark : .light)
        let resolvedAccentUI = UIColor(accent).resolvedColor(with: trait)
        let resolvedInkUI = UIColor(inkPrimary).resolvedColor(with: trait)
        let resolvedSecondaryInkUI = UIColor(inkSecondary).resolvedColor(with: trait)
        let resolvedPaperUI = UIColor(cardSurface).resolvedColor(with: trait)

        let customTintColor: Color? = {
            if let hex = sc.cardTintHex, let ui = UIColor(hexString: hex) {
                return Color(uiColor: ui)
            }
            if let cssBg = cssBlock?.backgroundColor {
                let ui = cssBg.resolveUIColor(
                    accent: resolvedAccentUI,
                    ink: resolvedInkUI,
                    secondaryInk: resolvedSecondaryInkUI,
                    paper: resolvedPaperUI
                )
                return Color(uiColor: ui)
            }
            return nil
        }()

        let resolvedBorderColor: Color = {
            if let hex = sc.borderColorHex, let ui = UIColor(hexString: hex) {
                return Color(uiColor: ui)
            }
            if let topBorder = cssBlock?.borders.top.color {
                let ui = topBorder.resolveUIColor(
                    accent: resolvedAccentUI,
                    ink: resolvedInkUI,
                    secondaryInk: resolvedSecondaryInkUI,
                    paper: resolvedPaperUI
                )
                return Color(uiColor: ui)
            }
            return cardBorder
        }()

        let resolvedBorderWidth: CGFloat = {
            if let cssW = cssBlock?.borders.top.width, cssW > 0 { return min(cssW, 3.0) }
            if sc.borderColorHex != nil || abs(sc.borderWidth - 0.8) > 0.05 { return CGFloat(sc.borderWidth) }
            return cardBorderWidth
        }()

        let trimmedSVG = sc.decorationSVG?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedSVG = (trimmedSVG?.isEmpty == false) ? trimmedSVG : nil

        return CompiledCardSurfaceStyle(
            cssBorderRadius: cssBorderRadius,
            customTintColor: customTintColor,
            resolvedBorderColor: resolvedBorderColor,
            resolvedBorderWidth: resolvedBorderWidth,
            effectiveOpacity: effectiveOpacity,
            hasVisualCustomization: sc.hasVisualCustomization,
            decorationSVG: cleanedSVG,
            decorationPosition: sc.decorationPosition,
            backgroundImageFilename: sc.backgroundImageFilename,
            backgroundImageOpacity: sc.backgroundImageOpacity
        )
    }

    static func compile(for palette: AppSkinPalette) -> CompiledCardSurfaceStyle {
        compile(
            settingsCard: palette.settingsCard,
            isDarkAppearance: palette.isDarkAppearance,
            accent: palette.accent,
            inkPrimary: palette.inkPrimary,
            inkSecondary: palette.inkSecondary,
            cardSurface: palette.cardSurface,
            cardBorder: palette.cardBorder,
            cardBorderWidth: palette.cardBorderWidth,
            cardOpacity: palette.cardOpacity
        )
    }
}

/// Precompiled Light or Dark appearance payload for a `ThemePack`.
struct CompiledThemeAppearance: Sendable {
    let colorScheme: ColorScheme
    let palette: AppSkinPalette
    let readerCSS: ResolvedReaderCSS
    let cardSurface: CompiledCardSurfaceStyle
}

/// Immutable compiled theme snapshot computed once when a theme pack is selected or edited.
/// Keeps scrolling, card rendering, and reader pagination free of repeated CSS parsing and hex conversion.
struct CompiledThemeSnapshot: Sendable {
    let pack: ThemePack
    let light: CompiledThemeAppearance
    let dark: CompiledThemeAppearance

    init(pack: ThemePack) {
        self.pack = pack
        let lightPalette = AppSkinPalette.palette(for: pack, colorScheme: .light)
        let darkPalette = AppSkinPalette.palette(for: pack, colorScheme: .dark)
        self.light = CompiledThemeAppearance(
            colorScheme: .light,
            palette: lightPalette,
            readerCSS: pack.resolvedReaderCSS(isDark: false),
            cardSurface: lightPalette.compiledCardStyle ?? CompiledCardSurfaceStyle.compile(for: lightPalette)
        )
        self.dark = CompiledThemeAppearance(
            colorScheme: .dark,
            palette: darkPalette,
            readerCSS: pack.resolvedReaderCSS(isDark: true),
            cardSurface: darkPalette.compiledCardStyle ?? CompiledCardSurfaceStyle.compile(for: darkPalette)
        )
    }

    func appearance(for colorScheme: ColorScheme) -> CompiledThemeAppearance {
        colorScheme == .dark ? dark : light
    }
}
