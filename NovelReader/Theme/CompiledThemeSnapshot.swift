import SwiftUI
import UIKit

/// Precomputed card-surface visual properties compiled once when an `AppSkinPalette` or `CompiledThemeSnapshot` is built,
/// eliminating per-frame CSS parsing and hex color resolution inside `.studyCard(palette)`.
///
/// Reference type on purpose: `AppSkinPalette` is captured by nearly every screen body in the app,
/// so the compiled style is stored behind a single 8-byte pointer instead of inflating every
/// `Body` type past iOS's 8 KB stack budget.
final class CompiledCardSurfaceStyle: @unchecked Sendable {
    let sourceConfig: SettingsCardThemeConfig
    let cssBorderRadius: CGFloat?
    let customTintColor: Color?
    let resolvedBorderColor: Color
    let resolvedBorderWidth: CGFloat
    let effectiveOpacity: Double
    let hasVisualCustomization: Bool
    let decorationSVG: String?
    let decorationPosition: SettingsCardDecorationPosition
    let ornamentDisplayMode: SettingsCardOrnamentDisplayMode
    let ornamentCSSBlock: CSSStyleBlock?
    let iconBadgeCSSBlock: CSSStyleBlock?
    let resolvedAccentUIColor: UIColor
    let resolvedInkUIColor: UIColor
    let resolvedSecondaryInkUIColor: UIColor
    let resolvedPaperUIColor: UIColor
    let backgroundImageFilename: String?
    let backgroundImageOpacity: Double
    let nineSlice: CardNineSliceConfig?
    /// Schema v5 specular rim tokens; stored here so `AppSkinPalette` stays pointer-sized.
    let specularHighlightEnabled: Bool
    let specularRimIntensity: Double
    /// Pre-rasterized SVG corner/header ornament bitmap compiled once per theme appearance,
    /// eliminating per-card XML sanitization and `UITraitCollection` color resolution during scroll.
    let precompiledOrnamentImage: UIImage?

    init(
        sourceConfig: SettingsCardThemeConfig = SettingsCardThemeConfig(),
        cssBorderRadius: CGFloat?,
        customTintColor: Color?,
        resolvedBorderColor: Color,
        resolvedBorderWidth: CGFloat,
        effectiveOpacity: Double,
        hasVisualCustomization: Bool,
        decorationSVG: String?,
        decorationPosition: SettingsCardDecorationPosition,
        ornamentDisplayMode: SettingsCardOrnamentDisplayMode = .cornerPerch,
        ornamentCSSBlock: CSSStyleBlock? = nil,
        iconBadgeCSSBlock: CSSStyleBlock? = nil,
        resolvedAccentUIColor: UIColor = .tintColor,
        resolvedInkUIColor: UIColor = .label,
        resolvedSecondaryInkUIColor: UIColor = .secondaryLabel,
        resolvedPaperUIColor: UIColor = .systemBackground,
        backgroundImageFilename: String?,
        backgroundImageOpacity: Double,
        nineSlice: CardNineSliceConfig? = nil,
        specularHighlightEnabled: Bool = true,
        specularRimIntensity: Double = 0.28,
        precompiledOrnamentImage: UIImage? = nil
    ) {
        self.sourceConfig = sourceConfig
        self.cssBorderRadius = cssBorderRadius
        self.customTintColor = customTintColor
        self.resolvedBorderColor = resolvedBorderColor
        self.resolvedBorderWidth = resolvedBorderWidth
        self.effectiveOpacity = effectiveOpacity
        self.hasVisualCustomization = hasVisualCustomization
        self.decorationSVG = decorationSVG
        self.decorationPosition = decorationPosition
        self.ornamentDisplayMode = ornamentDisplayMode
        self.ornamentCSSBlock = ornamentCSSBlock
        self.iconBadgeCSSBlock = iconBadgeCSSBlock
        self.resolvedAccentUIColor = resolvedAccentUIColor
        self.resolvedInkUIColor = resolvedInkUIColor
        self.resolvedSecondaryInkUIColor = resolvedSecondaryInkUIColor
        self.resolvedPaperUIColor = resolvedPaperUIColor
        self.backgroundImageFilename = backgroundImageFilename
        self.backgroundImageOpacity = backgroundImageOpacity
        self.nineSlice = nineSlice
        self.specularHighlightEnabled = specularHighlightEnabled
        self.specularRimIntensity = specularRimIntensity
        self.precompiledOrnamentImage = precompiledOrnamentImage
    }

    static func compile(
        settingsCard sc: SettingsCardThemeConfig,
        isDarkAppearance: Bool,
        accent: Color,
        inkPrimary: Color,
        inkSecondary: Color,
        cardSurface: Color,
        cardBorder: Color,
        cardBorderWidth: CGFloat,
        cardOpacity: Double,
        specularHighlightEnabled: Bool = true,
        specularRimIntensity: Double = 0.28
    ) -> CompiledCardSurfaceStyle {
        let cssBlock = ReaderCSSStyleSheet.resolveCardBox(css: sc.customCSS, isDark: isDarkAppearance)
        let ornamentCSSBlock = ReaderCSSStyleSheet.resolveCardOrnament(
            css: sc.ornamentCSS,
            fallbackCardCSS: sc.customCSS,
            isDark: isDarkAppearance
        )
        let iconBadgeCSSBlock = ReaderCSSStyleSheet.resolveIconBadge(
            css: sc.iconBadgeCSS,
            fallbackCardCSS: sc.customCSS,
            isDark: isDarkAppearance
        )
        let cssBorderRadius = cssBlock?.borderRadius.map { CGFloat(min(max($0, 4), 32)) }
        let effectiveOpacity = min(max(cardOpacity * sc.cardOpacity, 0.0), 1.0)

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
        let precompiledOrnamentImage: UIImage? = {
            guard ornamentCSSBlock == nil, let rawSVG = cleanedSVG else { return nil }
            let normalizedXML = rawSVG.replacingOccurrences(of: "{{accent}}", with: "var(--accent)")
            guard let extracted = ReaderSVGRenderer.extractSVGXML(from: normalizedXML) else { return nil }
            let accentHex = resolvedAccentUI.hexString
            let tokens = ReaderSVGRenderer.ColorTokens(
                currentColorHex: accentHex,
                accentHex: accentHex,
                inkHex: resolvedInkUI.hexString,
                secondaryInkHex: resolvedSecondaryInkUI.hexString,
                paperHex: resolvedPaperUI.hexString
            )
            let targetSize: CGSize = (sc.decorationPosition == .headerStrip)
                ? CGSize(width: 240, height: 28)
                : CGSize(width: 48, height: 48)
            return ReaderSVGRenderer.shared.rasterize(
                xml: extracted,
                size: targetSize,
                tokens: tokens,
                scale: 2
            )
        }()

        return CompiledCardSurfaceStyle(
            sourceConfig: sc,
            cssBorderRadius: cssBorderRadius,
            customTintColor: customTintColor,
            resolvedBorderColor: resolvedBorderColor,
            resolvedBorderWidth: resolvedBorderWidth,
            effectiveOpacity: effectiveOpacity,
            hasVisualCustomization: sc.hasVisualCustomization,
            decorationSVG: cleanedSVG,
            decorationPosition: sc.decorationPosition,
            ornamentDisplayMode: sc.ornamentDisplayMode,
            ornamentCSSBlock: ornamentCSSBlock,
            iconBadgeCSSBlock: iconBadgeCSSBlock,
            resolvedAccentUIColor: resolvedAccentUI,
            resolvedInkUIColor: resolvedInkUI,
            resolvedSecondaryInkUIColor: resolvedSecondaryInkUI,
            resolvedPaperUIColor: resolvedPaperUI,
            backgroundImageFilename: sc.backgroundImageFilename,
            backgroundImageOpacity: sc.backgroundImageOpacity,
            nineSlice: sc.nineSlice,
            specularHighlightEnabled: specularHighlightEnabled,
            specularRimIntensity: specularRimIntensity,
            precompiledOrnamentImage: precompiledOrnamentImage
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
