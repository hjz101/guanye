import SwiftUI
import UIKit

/// Global iOS 27 clean surface building blocks shared across all screens.
/// Every legacy `.studyCanvas` / `.studyCard` / `.studyListRow` caller automatically
/// inherits the spotless native iOS 27 Liquid Glass visual language.
struct StudyPageHeader: View {
    let subtitle: String
    let title: String
    let palette: AppSkinPalette

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(palette.inkMuted)
            }
            Text(title)
                .font(.appTitle(size: 32, weight: .bold, palette: palette))
                .foregroundStyle(palette.inkPrimary)
        }
    }
}

struct StudyBadge: View {
    let text: String
    let palette: AppSkinPalette

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(palette.accent)
            .padding(.horizontal, 9)
            .padding(.vertical, 3.5)
            .background(palette.accent.opacity(0.12), in: Capsule())
    }
}

struct StudyPrimaryPillButtonStyle: ButtonStyle {
    let palette: AppSkinPalette

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(palette.primaryButtonFg)
            .padding(.horizontal, 20)
            .padding(.vertical, 11)
            .frame(minHeight: 44)
            .background(palette.primaryButtonBg, in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .opacity(configuration.isPressed ? 0.88 : 1.0)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

/// Zero-hitch async thumbnail renderer backed by `ThemeAssetStore.thumbnailCache`.
/// Hits memory cache synchronously (zero flicker) and decodes via ImageIO off the main thread on miss.
struct ThemeAssetThumbnailView: View {
    let filename: String?
    let assetStore: ThemeAssetStore
    var maxPixelSize: Int = 320
    var contentMode: ContentMode = .fill
    var placeholderColor: Color = Color.gray.opacity(0.12)

    @State private var loadedImage: UIImage?

    private var displayImage: UIImage? {
        if let loadedImage { return loadedImage }
        return assetStore.cachedThumbnail(named: filename, maxPixelSize: maxPixelSize)
    }

    var body: some View {
        Group {
            if let img = displayImage {
                if contentMode == .fill {
                    Color.clear
                        .overlay {
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFill()
                        }
                        .clipped()
                } else {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFit()
                }
            } else {
                placeholderColor
            }
        }
        .task(id: "\(filename ?? "")_\(maxPixelSize)") {
            guard let filename, !filename.isEmpty else {
                loadedImage = nil
                return
            }
            if let hit = assetStore.cachedThumbnail(named: filename, maxPixelSize: maxPixelSize) {
                loadedImage = hit
                return
            }
            let decoded = await assetStore.loadThumbnail(named: filename, maxPixelSize: maxPixelSize)
            if !Task.isCancelled {
                loadedImage = decoded
            }
        }
    }
}

/// Zero-hitch async blurred wallpaper backdrop backed by `ThemeAssetStore`.
/// Serves cached blurred images synchronously and runs `CIGaussianBlur` off the main thread on miss.
struct ThemeBlurredBackdropView: View {
    let filename: String?
    let blurRadius: Double
    let assetStore: ThemeAssetStore

    @State private var loadedImage: UIImage?

    private var displayImage: UIImage? {
        if let loadedImage { return loadedImage }
        return assetStore.cachedBlurredImage(named: filename, radius: blurRadius)
    }

    var body: some View {
        Group {
            if let uiImage = displayImage {
                Color.clear
                    .overlay {
                        Image(uiImage: uiImage)
                            .resizable()
                            .scaledToFill()
                    }
                    .clipped()
            }
        }
        .task(id: "\(filename ?? "")_b\(Int(blurRadius.rounded()))") {
            guard let filename, !filename.isEmpty else {
                loadedImage = nil
                return
            }
            if let hit = assetStore.cachedBlurredImage(named: filename, radius: blurRadius) {
                loadedImage = hit
                return
            }
            let img = await assetStore.loadBlurredImage(named: filename, radius: blurRadius)
            if !Task.isCancelled {
                loadedImage = img
            }
        }
    }
}

/// Unified spotless canvas renderer supporting pure solid surfaces as well as optional
/// custom dual-mode background wallpapers with blur & adaptive contrast scrim.
struct StudyCanvasBackgroundView: View {
    let palette: AppSkinPalette

    var body: some View {
        ZStack {
            palette.canvasTop

            if let filename = palette.resolvedBackgroundImageFilename, !filename.isEmpty {
                ThemeBlurredBackdropView(
                    filename: filename,
                    blurRadius: Double(palette.backgroundBlur),
                    assetStore: ThemeAssetStore.shared
                )
                palette.canvasTop.opacity(palette.backgroundOverlayOpacity)
            }
        }
    }
}

extension View {
    /// Clean native grouped list card inside a List; row selection, toggles, and swipe actions stay native.
    @ViewBuilder
    func studyListRow(
        _ palette: AppSkinPalette,
        highlighted: Bool = false,
        lightweight: Bool = false
    ) -> some View {
        if lightweight {
            let shape = RoundedRectangle(cornerRadius: palette.cardCornerRadius, style: .continuous)
            self
                .padding(.horizontal, 14)
                .padding(.vertical, palette.listDensity.rowVerticalPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    shape.fill(highlighted ? palette.accent.opacity(0.08) : palette.cardSurface)
                }
                .overlay {
                    if palette.cardBorderWidth > 0 {
                        shape.strokeBorder(palette.cardBorder, lineWidth: palette.cardBorderWidth)
                    }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 18, bottom: 4, trailing: 18))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        } else {
            self
                .padding(.horizontal, 14)
                .padding(.vertical, palette.listDensity.rowVerticalPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    if highlighted {
                        RoundedRectangle(cornerRadius: palette.cardCornerRadius, style: .continuous)
                            .fill(palette.accent.opacity(0.08))
                    }
                }
                .studyCard(palette)
                .listRowInsets(EdgeInsets(top: 4, leading: 18, bottom: 4, trailing: 18))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        }
    }

    /// Applies the unified spotless canvas (or custom theme wallpaper).
    func studyCanvas(_ palette: AppSkinPalette) -> some View {
        background(StudyCanvasBackgroundView(palette: palette).ignoresSafeArea())
    }

    /// Unified iOS 27 card surface: clean borderless grouped fill on solid canvas, or authentic
    /// native `.glassEffect` Liquid Glass surface whenever a custom wallpaper is active,
    /// plus optional `SettingsCardThemeConfig` tint, image, CSS, and SVG ornament overrides.
    @ViewBuilder
    func studyCard(_ palette: AppSkinPalette, cornerRadius: CGFloat? = nil, elevated: Bool = false) -> some View {
        let baseRadius = cornerRadius.map { palette.scaledCornerRadius(base: $0) } ?? palette.cardCornerRadius
        let sc = palette.settingsCard
        let cssBlock = ReaderCSSStyleSheet.resolveCardBox(css: sc.customCSS, isDark: palette.isDarkAppearance)
        let radius = cssBlock?.borderRadius.map { CGFloat(min(max($0, 4), 32)) } ?? baseRadius
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let effectiveOpacity = min(max(palette.cardOpacity * sc.cardOpacity, 0.15), 1.0)
        let customTintColor: Color? = {
            if let hex = sc.cardTintHex, let ui = UIColor(hexString: hex) {
                return Color(uiColor: ui)
            }
            if let cssBg = cssBlock?.backgroundColor {
                let trait = UITraitCollection(userInterfaceStyle: palette.isDarkAppearance ? .dark : .light)
                let ui = cssBg.resolveUIColor(
                    accent: UIColor(palette.accent).resolvedColor(with: trait),
                    ink: UIColor(palette.inkPrimary).resolvedColor(with: trait),
                    secondaryInk: UIColor(palette.inkSecondary).resolvedColor(with: trait),
                    paper: UIColor(palette.cardSurface).resolvedColor(with: trait)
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
                let trait = UITraitCollection(userInterfaceStyle: palette.isDarkAppearance ? .dark : .light)
                let ui = topBorder.resolveUIColor(
                    accent: UIColor(palette.accent).resolvedColor(with: trait),
                    ink: UIColor(palette.inkPrimary).resolvedColor(with: trait),
                    secondaryInk: UIColor(palette.inkSecondary).resolvedColor(with: trait),
                    paper: UIColor(palette.cardSurface).resolvedColor(with: trait)
                )
                return Color(uiColor: ui)
            }
            return palette.cardBorder
        }()
        let resolvedBorderWidth: CGFloat = {
            if let cssW = cssBlock?.borders.top.width, cssW > 0 { return min(cssW, 3.0) }
            if sc.borderColorHex != nil || abs(sc.borderWidth - 0.8) > 0.05 { return CGFloat(sc.borderWidth) }
            return palette.cardBorderWidth
        }()

        Group {
            if palette.hasCustomWallpaper && palette.glassMaterialStyle != .solid {
                self
                    .background {
                        if let bgName = sc.backgroundImageFilename,
                           let uiImg = ThemeAssetStore.shared.image(named: bgName) {
                            GeometryReader { geo in
                                Image(uiImage: uiImg)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: geo.size.width, height: geo.size.height)
                                    .opacity(sc.backgroundImageOpacity)
                                    .clipped()
                            }
                            .clipShape(shape)
                            .allowsHitTesting(false)
                        }
                    }
                    .liquidGlassSurface(
                        palette,
                        in: shape,
                        interactive: false,
                        tintOverride: customTintColor?.opacity(min(effectiveOpacity, 0.55))
                    )
            } else {
                self.background {
                    ZStack {
                        shape.fill((customTintColor ?? (elevated ? palette.cardElevated : palette.cardSurface)).opacity(effectiveOpacity))
                        if let bgName = sc.backgroundImageFilename,
                           let uiImg = ThemeAssetStore.shared.image(named: bgName) {
                            GeometryReader { geo in
                                Image(uiImage: uiImg)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: geo.size.width, height: geo.size.height)
                                    .opacity(sc.backgroundImageOpacity)
                                    .clipped()
                            }
                            .clipShape(shape)
                            .allowsHitTesting(false)
                        }
                    }
                }
            }
        }
        .overlay {
            if let svg = sc.decorationSVG, !svg.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ThemedCardSVGOrnamentView(
                    svgXML: svg,
                    position: sc.decorationPosition,
                    palette: palette
                )
                .clipShape(shape)
                .allowsHitTesting(false)
            }
        }
        .overlay {
            if resolvedBorderWidth > 0 && (sc.hasVisualCustomization || !(palette.hasCustomWallpaper && palette.glassMaterialStyle != .solid)) {
                shape.strokeBorder(resolvedBorderColor, lineWidth: resolvedBorderWidth)
            }
        }
        .clipShape(shape)
    }
}

/// Renders a sanitized, cached SVG corner/header ornament inside themed Settings & subpage cards.
struct ThemedCardSVGOrnamentView: View {
    let svgXML: String
    let position: SettingsCardDecorationPosition
    let palette: AppSkinPalette

    private var ornamentImage: UIImage? {
        let normalizedXML = svgXML.replacingOccurrences(of: "{{accent}}", with: "var(--accent)")
        guard let cleaned = ReaderSVGRenderer.extractSVGXML(from: normalizedXML) else { return nil }
        let trait = UITraitCollection(userInterfaceStyle: palette.isDarkAppearance ? .dark : .light)
        let accentHex = UIColor(palette.accent).resolvedColor(with: trait).hexString
        let tokens = ReaderSVGRenderer.ColorTokens(
            currentColorHex: accentHex,
            accentHex: accentHex,
            inkHex: UIColor(palette.inkPrimary).resolvedColor(with: trait).hexString,
            secondaryInkHex: UIColor(palette.inkSecondary).resolvedColor(with: trait).hexString,
            paperHex: UIColor(palette.cardSurface).resolvedColor(with: trait).hexString
        )
        let targetSize: CGSize = (position == .headerStrip)
            ? CGSize(width: 240, height: 28)
            : CGSize(width: 48, height: 48)
        return ReaderSVGRenderer.shared.rasterize(
            xml: cleaned,
            size: targetSize,
            tokens: tokens,
            scale: 2
        )
    }

    var body: some View {
        if let img = ornamentImage {
            let alignment: Alignment = {
                switch position {
                case .topTrailing: return .topTrailing
                case .bottomTrailing: return .bottomTrailing
                case .topLeading: return .topLeading
                case .headerStrip: return .top
                }
            }()
            ZStack(alignment: alignment) {
                Color.clear
                if position == .headerStrip {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: 24)
                        .padding(.horizontal, 12)
                        .padding(.top, 2)
                } else {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 44, height: 44)
                        .padding(4)
                }
            }
        }
    }
}

// MARK: - Unified iOS 27 Fluid Motion Tokens & Tactile Press Style

enum AppMotion {
    /// Crisp, responsive spring for HUD islands, pills, tabs, and filter transitions.
    static let snappy: Animation = .spring(response: 0.30, dampingFraction: 0.86)
    /// Slightly softer spring for layout switches, cards, and modals.
    static let fluid: Animation = .spring(response: 0.38, dampingFraction: 0.86)
    /// Calm crossfade for theme palettes, loading-to-content reveals, and overlays.
    static let gentle: Animation = .easeInOut(duration: 0.24)
}

/// Subtle tactile spring press feedback for cards and interactive rows without altering layout.
struct StudyCardPressStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.975

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? pressedScale : 1.0)
            .opacity(configuration.isPressed ? 0.92 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.82), value: configuration.isPressed)
    }
}
