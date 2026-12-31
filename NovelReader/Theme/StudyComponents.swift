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
    @State private var loadedKey: String = ""

    private var taskKey: String {
        "\(filename ?? "")_\(maxPixelSize)"
    }

    private var displayImage: UIImage? {
        guard let filename, !filename.isEmpty else { return nil }
        if loadedKey == taskKey, let loadedImage { return loadedImage }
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
        .task(id: taskKey) {
            guard let filename, !filename.isEmpty else {
                loadedKey = taskKey
                loadedImage = nil
                return
            }
            if let hit = assetStore.cachedThumbnail(named: filename, maxPixelSize: maxPixelSize) {
                loadedKey = taskKey
                loadedImage = hit
                return
            }
            let decoded = await ThemeAssetImagePipeline.shared.thumbnail(
                named: filename,
                maxPixelSize: maxPixelSize,
                from: assetStore
            )
            if !Task.isCancelled {
                loadedKey = taskKey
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
    var tiled: Bool = false
    /// When true (during live slider drag preview), renders the cached base image with zero-latency
    /// GPU `.blur(radius:)` instead of queuing a full-res `CIGaussianBlur` on every drag tick.
    var liveGPUBlur: Bool = false
    /// How portrait wallpapers adapt to wide landscape viewports (iPad).
    var landscapeFitMode: LandscapeWallpaperFitMode? = nil

    @AppStorage(ReaderSettingsStore.Keys.landscapeWallpaperFitMode)
    private var storedLandscapeFitModeRaw: String = LandscapeWallpaperFitMode.ambientExtend.rawValue
    @State private var loadedImage: UIImage?
    @State private var loadedKey: String = ""

    private var resolvedLandscapeFitMode: LandscapeWallpaperFitMode {
        if let landscapeFitMode { return landscapeFitMode }
        return LandscapeWallpaperFitMode(rawValue: storedLandscapeFitModeRaw) ?? .ambientExtend
    }

    private var effectiveFetchRadius: Double {
        liveGPUBlur ? 0 : blurRadius
    }

    private var taskKey: String {
        "\(filename ?? "")_b\(Int(effectiveFetchRadius.rounded()))"
    }

    private var displayImage: UIImage? {
        guard let filename, !filename.isEmpty else { return nil }
        if loadedKey == taskKey, let loadedImage { return loadedImage }
        return assetStore.cachedBlurredImage(named: filename, radius: effectiveFetchRadius)
    }

    var body: some View {
        ZStack {
            Color.clear
            if let uiImage = displayImage {
                let fitMode = resolvedLandscapeFitMode
                GeometryReader { geo in
                    let useAmbientExtend = !tiled && AdaptiveLayoutMetrics.shouldUseAmbientLandscapeExtend(
                        imageSize: uiImage.size,
                        viewportSize: geo.size,
                        mode: fitMode
                    )
                    ZStack {
                        if tiled {
                            Image(uiImage: uiImage)
                                .resizable(resizingMode: .tile)
                        } else if useAmbientExtend {
                            let ambientImg = assetStore.cachedBlurredImage(named: filename, radius: 22)
                            Image(uiImage: ambientImg ?? uiImage)
                                .resizable()
                                .scaledToFill()
                                .frame(width: geo.size.width, height: geo.size.height)
                                .blur(radius: ambientImg == nil ? 22 : 0)
                                .opacity(0.76)
                                .clipped()

                            Image(uiImage: uiImage)
                                .resizable()
                                .scaledToFit()
                                .frame(width: geo.size.width, height: geo.size.height)
                        } else {
                            Image(uiImage: uiImage)
                                .resizable()
                                .scaledToFill()
                                .frame(
                                    width: geo.size.width,
                                    height: geo.size.height,
                                    alignment: fitMode == .topAnchored ? .top : .center
                                )
                        }
                    }
                    .blur(radius: liveGPUBlur && blurRadius > 0.2 ? blurRadius * 0.65 : 0)
                    .clipped()
                }
            }
        }
        .task(id: taskKey) {
            guard let filename, !filename.isEmpty else {
                loadedKey = taskKey
                loadedImage = nil
                return
            }
            if let hit = assetStore.cachedBlurredImage(named: filename, radius: effectiveFetchRadius) {
                loadedKey = taskKey
                loadedImage = hit
                return
            }
            let img = await ThemeAssetImagePipeline.shared.blurredBackdrop(
                named: filename,
                radius: effectiveFetchRadius,
                from: assetStore
            )
            if !Task.isCancelled {
                loadedKey = taskKey
                loadedImage = img
            }
        }
    }
}

/// Unified spotless canvas renderer supporting pure solid surfaces as well as optional
/// custom dual-mode background wallpapers (with per-Tab overrides) with blur & adaptive contrast scrim.
struct StudyCanvasBackgroundView: View {
    let palette: AppSkinPalette
    var baseCanvasColor: Color? = nil
    @Environment(\.dockOwnerTab) private var ownerTab
    @Environment(\.colorScheme) private var colorScheme
    @State private var isLandscapeViewport = false

    private func resolvedBackdrop(isLandscape: Bool) -> (filename: String?, blur: Double, overlayOpacity: Double, glowIntensity: Double) {
        let chrome = ThemeManager.shared.effectivePack(for: colorScheme).chrome
        let fallbackFilename = chrome.resolvedBackgroundImageFilename(isDark: palette.isDarkAppearance, isLandscape: isLandscape)
            ?? palette.resolvedBackgroundImageFilename
        if let tabKey = ownerTab?.rawValue,
           let tabOverride = chrome.tabWallpaperOverrides[tabKey] {
            let resolvedFile = tabOverride.resolvedImageFilename(isDark: palette.isDarkAppearance)
                ?? fallbackFilename
            if tabOverride.resolvedImageFilename(isDark: palette.isDarkAppearance) != nil
                || tabOverride.blur != nil
                || tabOverride.overlayOpacity != nil {
                return (
                    filename: resolvedFile,
                    blur: tabOverride.blur ?? Double(palette.backgroundBlur),
                    overlayOpacity: tabOverride.overlayOpacity ?? palette.backgroundOverlayOpacity,
                    glowIntensity: chrome.canvasGlowIntensity
                )
            }
        }
        return (
            filename: fallbackFilename,
            blur: Double(palette.backgroundBlur),
            overlayOpacity: palette.backgroundOverlayOpacity,
            glowIntensity: chrome.canvasGlowIntensity
        )
    }

    var body: some View {
        let backdrop = resolvedBackdrop(isLandscape: isLandscapeViewport)
        ZStack {
            baseCanvasColor ?? palette.canvasTop

            if backdrop.glowIntensity > 0.01 {
                RadialGradient(
                    colors: [
                        palette.accent.opacity(backdrop.glowIntensity * (palette.isDarkAppearance ? 0.28 : 0.22)),
                        palette.accent.opacity(backdrop.glowIntensity * 0.06),
                        Color.clear
                    ],
                    center: .topTrailing,
                    startRadius: 16,
                    endRadius: 420
                )
                .allowsHitTesting(false)
            }

            if let filename = backdrop.filename, !filename.isEmpty {
                ThemeBlurredBackdropView(
                    filename: filename,
                    blurRadius: backdrop.blur,
                    assetStore: ThemeAssetStore.shared
                )
                palette.canvasTop.opacity(backdrop.overlayOpacity)
            }
        }
        .onGeometryChange(for: Bool.self) { proxy in
            proxy.size.width > proxy.size.height && proxy.size.width >= 600
        } action: { isLandscape in
            if isLandscapeViewport != isLandscape {
                isLandscapeViewport = isLandscape
            }
        }
    }
}

private struct StudyCardModifier: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dockOwnerTab) private var ownerTab
    @Environment(\.colorScheme) private var colorScheme
    let palette: AppSkinPalette
    let cornerRadius: CGFloat?
    let elevated: Bool
    let showOrnament: Bool

    private var effectiveHasWallpaper: Bool {
        if palette.hasCustomWallpaper { return true }
        guard let tabKey = ownerTab?.rawValue else { return false }
        let chrome = ThemeManager.shared.effectivePack(for: colorScheme).chrome
        return chrome.tabWallpaperOverrides[tabKey]?.resolvedImageFilename(isDark: palette.isDarkAppearance) != nil
    }

    func body(content: Content) -> some View {
        let baseRadius = cornerRadius.map { palette.scaledCornerRadius(base: $0) } ?? palette.cardCornerRadius
        let compiled = palette.compiledCardStyle ?? CompiledCardSurfaceStyle.compile(for: palette)
        let radius = compiled.cssBorderRadius.map { palette.scaledCornerRadius(base: $0) } ?? baseRadius
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let surfaceBase = compiled.customTintColor ?? (elevated ? palette.cardElevated : palette.cardSurface)
        let hasWallpaper = effectiveHasWallpaper

        let hasOrnament = showOrnament && (compiled.ornamentCSSBlock != nil || compiled.decorationSVG != nil)
        let contentWithOrnament = content.background {
            if hasOrnament {
                ThemedCardOrnamentHostView(compiled: compiled, palette: palette, cornerRadius: radius)
                    .allowsHitTesting(false)
            }
        }

        if reduceTransparency {
            let strokeColor = compiled.resolvedBorderWidth > 0 ? compiled.resolvedBorderColor : palette.cardBorder
            let strokeWidth = max(compiled.resolvedBorderWidth, max(0.5, palette.cardBorderWidth))
            contentWithOrnament
                .background {
                    shape.fill(surfaceBase)
                }
                .overlay {
                    shape.strokeBorder(strokeColor, lineWidth: strokeWidth)
                        .allowsHitTesting(false)
                }
        } else {
            Group {
                if hasWallpaper && palette.glassMaterialStyle != .solid {
                    let clampedOpacity = min(max(compiled.effectiveOpacity, 0.0), 1.0)
                    // In `.clear` mode below 45%, skip Apple's `.glassEffect(.clear)` blur/refraction
                    // pass completely so sliding down to 0% produces a truly crystal-clear, unblurred card.
                    let useCrystalClearNoBlur = (palette.glassMaterialStyle == .clear && clampedOpacity < 0.45)

                    if useCrystalClearNoBlur {
                        let crystalBackingAlpha: Double = clampedOpacity <= 0.06 ? 0.0 : (clampedOpacity - 0.06) * 0.50
                        contentWithOrnament.background {
                            ZStack {
                                if crystalBackingAlpha > 0.004 {
                                    shape.fill(surfaceBase.opacity(crystalBackingAlpha))
                                }
                                if let ns = compiled.nineSlice, ns.isEnabled, ns.hasAnyImage {
                                    CardNineSliceBackgroundView(config: ns, isDark: palette.isDarkAppearance)
                                        .clipShape(shape)
                                        .allowsHitTesting(false)
                                } else if let bgName = compiled.backgroundImageFilename, !bgName.isEmpty {
                                    ThemeAssetThumbnailView(
                                        filename: bgName,
                                        assetStore: ThemeAssetStore.shared,
                                        maxPixelSize: 540,
                                        contentMode: .fill,
                                        placeholderColor: .clear
                                    )
                                    .opacity(compiled.backgroundImageOpacity)
                                    .clipShape(shape)
                                    .allowsHitTesting(false)
                                }
                            }
                        }
                    } else {
                        let normalizedOpacity = min(max((clampedOpacity - 0.45) / 0.55, 0.0), 1.0)
                        let glassBackingAlpha: Double = {
                            switch palette.glassMaterialStyle {
                            case .clear: return normalizedOpacity * 0.56
                            case .regular: return clampedOpacity * 0.72
                            case .frosted: return 0.08 + clampedOpacity * 0.76
                            case .solid: return clampedOpacity
                            }
                        }()
                        let glassTintOverride: Color? = {
                            if let custom = compiled.customTintColor {
                                return custom.opacity(min(max(clampedOpacity * 0.55, 0.08), 0.60))
                            }
                            if palette.glassMaterialStyle == .frosted {
                                return surfaceBase.opacity(glassBackingAlpha)
                            }
                            return nil
                        }()
                        contentWithOrnament
                            .background {
                                ZStack {
                                    if palette.glassMaterialStyle != .frosted && glassBackingAlpha > 0.005 {
                                        shape.fill(surfaceBase.opacity(glassBackingAlpha))
                                    }
                                    if let ns = compiled.nineSlice, ns.isEnabled, ns.hasAnyImage {
                                        CardNineSliceBackgroundView(config: ns, isDark: palette.isDarkAppearance)
                                            .clipShape(shape)
                                            .allowsHitTesting(false)
                                    } else if let bgName = compiled.backgroundImageFilename, !bgName.isEmpty {
                                        ThemeAssetThumbnailView(
                                            filename: bgName,
                                            assetStore: ThemeAssetStore.shared,
                                            maxPixelSize: 540,
                                            contentMode: .fill,
                                            placeholderColor: .clear
                                        )
                                        .opacity(compiled.backgroundImageOpacity)
                                        .clipShape(shape)
                                        .allowsHitTesting(false)
                                    }
                                }
                            }
                            .liquidGlassSurface(
                                palette,
                                in: shape,
                                interactive: false,
                                tintOverride: glassTintOverride
                            )
                    }
                } else {
                    contentWithOrnament.background {
                        ZStack {
                            shape.fill(surfaceBase.opacity(compiled.effectiveOpacity))
                            if let ns = compiled.nineSlice, ns.isEnabled, ns.hasAnyImage {
                                CardNineSliceBackgroundView(config: ns, isDark: palette.isDarkAppearance)
                                    .clipShape(shape)
                                    .allowsHitTesting(false)
                            } else if let bgName = compiled.backgroundImageFilename, !bgName.isEmpty {
                                ThemeAssetThumbnailView(
                                    filename: bgName,
                                    assetStore: ThemeAssetStore.shared,
                                    maxPixelSize: 540,
                                    contentMode: .fill,
                                    placeholderColor: .clear
                                )
                                .opacity(compiled.backgroundImageOpacity)
                                .clipShape(shape)
                                .allowsHitTesting(false)
                            }
                        }
                    }
                }
            }
            .overlay {
                if palette.specularHighlightEnabled && hasWallpaper && palette.glassMaterialStyle != .solid {
                    let topAlpha = palette.isDarkAppearance
                        ? palette.specularRimIntensity * 0.72
                        : min(palette.specularRimIntensity * 1.45, 0.60)
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(topAlpha),
                                Color.white.opacity(topAlpha * 0.15),
                                .clear
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.75
                    )
                    .allowsHitTesting(false)
                }
            }
            .overlay {
                if compiled.resolvedBorderWidth > 0 && (compiled.hasVisualCustomization || !(hasWallpaper && palette.glassMaterialStyle != .solid)) {
                    shape.strokeBorder(compiled.resolvedBorderColor, lineWidth: compiled.resolvedBorderWidth)
                }
            }
        }
    }
}

private struct LightweightStudySurfaceModifier: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dockOwnerTab) private var ownerTab
    @Environment(\.colorScheme) private var colorScheme
    let palette: AppSkinPalette
    let cornerRadius: CGFloat?
    let elevated: Bool

    private var effectiveHasWallpaper: Bool {
        if palette.hasCustomWallpaper { return true }
        guard let tabKey = ownerTab?.rawValue else { return false }
        let chrome = ThemeManager.shared.effectivePack(for: colorScheme).chrome
        return chrome.tabWallpaperOverrides[tabKey]?.resolvedImageFilename(isDark: palette.isDarkAppearance) != nil
    }

    func body(content: Content) -> some View {
        let baseRadius = cornerRadius.map { palette.scaledCornerRadius(base: $0) } ?? palette.cardCornerRadius
        let compiled = palette.compiledCardStyle ?? CompiledCardSurfaceStyle.compile(for: palette)
        let radius = compiled.cssBorderRadius.map { palette.scaledCornerRadius(base: $0) } ?? baseRadius
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let surfaceBase = compiled.customTintColor ?? (elevated ? palette.cardElevated : palette.cardSurface)

        if reduceTransparency {
            let strokeColor = compiled.resolvedBorderWidth > 0 ? compiled.resolvedBorderColor : palette.cardBorder
            let strokeWidth = max(compiled.resolvedBorderWidth, max(0.5, palette.cardBorderWidth))
            content.background {
                ZStack {
                    shape.fill(surfaceBase)
                    shape.strokeBorder(strokeColor, lineWidth: strokeWidth)
                }
                .allowsHitTesting(false)
            }
        } else {
            let clampedOpacity = min(max(compiled.effectiveOpacity, 0.0), 1.0)
            let isWallpaperGlass = effectiveHasWallpaper && palette.glassMaterialStyle != .solid
            let fillAlpha: Double = {
                guard isWallpaperGlass else { return clampedOpacity }
                if palette.glassMaterialStyle == .clear && clampedOpacity < 0.45 {
                    return clampedOpacity <= 0.06 ? 0.0 : (clampedOpacity - 0.06) * 0.50
                }
                return min(max(clampedOpacity * 0.88, 0.18), 0.94)
            }()
            let borderColor: Color = compiled.resolvedBorderWidth > 0 ? compiled.resolvedBorderColor : palette.cardBorder
            let borderWidth: CGFloat = compiled.resolvedBorderWidth > 0 ? compiled.resolvedBorderWidth : (isWallpaperGlass ? max(palette.cardBorderWidth, 0.5) : 0)

            content.background {
                ZStack {
                    if fillAlpha > 0.004 {
                        shape.fill(surfaceBase.opacity(fillAlpha))
                    }
                    if palette.specularHighlightEnabled && isWallpaperGlass {
                        let topAlpha = palette.isDarkAppearance
                            ? palette.specularRimIntensity * 0.72
                            : min(palette.specularRimIntensity * 1.45, 0.60)
                        shape.strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(topAlpha),
                                    Color.white.opacity(topAlpha * 0.15),
                                    .clear
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.75
                        )
                    }
                    if borderWidth > 0 {
                        shape.strokeBorder(borderColor, lineWidth: borderWidth)
                    }
                }
                .allowsHitTesting(false)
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
    func studyCard(
        _ palette: AppSkinPalette,
        cornerRadius: CGFloat? = nil,
        elevated: Bool = false,
        showOrnament: Bool = true
    ) -> some View {
        modifier(StudyCardModifier(
            palette: palette,
            cornerRadius: cornerRadius,
            elevated: elevated,
            showOrnament: showOrnament
        ))
    }

    /// Lightweight non-glass card surface for tall/dynamically growing `LazyVStack` / `LazyVGrid`
    /// containers and dense 200+ item lists: preserves custom theme tint, opacity, corner radius,
    /// border, and specular rim while intentionally omitting native `.glassEffect`, nine-slice/bg
    /// images, and `GeometryReader` ornaments so pagination and scrolling stay 120Hz stall-free.
    func lightweightStudySurface(
        _ palette: AppSkinPalette,
        cornerRadius: CGFloat? = nil,
        elevated: Bool = false
    ) -> some View {
        modifier(LightweightStudySurfaceModifier(
            palette: palette,
            cornerRadius: cornerRadius,
            elevated: elevated
        ))
    }
}

/// Hosts card ornaments strictly BEHIND card text & buttons while supporting 3 display modes:
/// - `.cornerPerch`: gently perches over the card corner without clipping or colliding with trailing text.
/// - `.subtleWatermark`: softly faded inside the card corners behind text.
/// - `.largeCardsOnly`: renders perched ornaments only on cards `>= 96pt` tall.
struct ThemedCardOrnamentHostView: View {
    let compiled: CompiledCardSurfaceStyle
    let palette: AppSkinPalette
    let cornerRadius: CGFloat

    private var mode: SettingsCardOrnamentDisplayMode { compiled.ornamentDisplayMode }
    private var position: SettingsCardDecorationPosition { compiled.decorationPosition }

    private var perchOffset: CGSize {
        guard mode != .subtleWatermark, position != .headerStrip else { return .zero }
        switch position {
        case .topTrailing: return CGSize(width: 9, height: -10)
        case .bottomTrailing: return CGSize(width: 9, height: 10)
        case .topLeading: return CGSize(width: -9, height: -10)
        case .headerStrip: return .zero
        }
    }

    private var ornamentOpacity: Double {
        switch mode {
        case .subtleWatermark:
            return palette.isDarkAppearance ? 0.30 : 0.38
        case .cornerPerch, .largeCardsOnly:
            return 0.88
        }
    }

    private var scaleFactor: CGFloat {
        (mode == .subtleWatermark || position == .headerStrip) ? 1.0 : 0.84
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if mode == .largeCardsOnly {
            GeometryReader { geo in
                if geo.size.height >= 96 {
                    ornamentContent
                        .scaleEffect(scaleFactor, anchor: scaleAnchor)
                        .offset(perchOffset)
                        .opacity(ornamentOpacity)
                }
            }
        } else if mode == .subtleWatermark {
            ornamentContent
                .opacity(ornamentOpacity)
                .clipShape(shape)
        } else {
            ornamentContent
                .scaleEffect(scaleFactor, anchor: scaleAnchor)
                .offset(perchOffset)
                .opacity(ornamentOpacity)
        }
    }

    private var scaleAnchor: UnitPoint {
        switch position {
        case .topTrailing: return .topTrailing
        case .bottomTrailing: return .bottomTrailing
        case .topLeading: return .topLeading
        case .headerStrip: return .top
        }
    }

    @ViewBuilder
    private var ornamentContent: some View {
        if compiled.ornamentCSSBlock != nil {
            ThemedCardCSSOrnamentView(compiled: compiled)
        } else if let svg = compiled.decorationSVG {
            ThemedCardSVGOrnamentView(
                svgXML: svg,
                position: compiled.decorationPosition,
                palette: palette,
                precompiledImage: compiled.precompiledOrnamentImage
            )
        }
    }
}

/// Renders a CSS-styled corner or header ornament inside themed cards using the shared `ReaderCSSBoxModifier`.
/// Stores only the pointer-sized `CompiledCardSurfaceStyle` so `.studyCard` stays tiny on SwiftUI's stack.
struct ThemedCardCSSOrnamentView: View {
    let compiled: CompiledCardSurfaceStyle

    private var position: SettingsCardDecorationPosition { compiled.decorationPosition }

    private var alignment: Alignment {
        switch position {
        case .topTrailing: return .topTrailing
        case .bottomTrailing: return .bottomTrailing
        case .topLeading: return .topLeading
        case .headerStrip: return .top
        }
    }

    private func ornamentGlyph(for block: CSSStyleBlock) -> String? {
        let candidate = block.contentOverride ?? block.before.text ?? block.after.text
        let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed?.isEmpty == false) ? trimmed : nil
    }

    private func glyphColor(for block: CSSStyleBlock) -> Color {
        let token = block.color ?? block.before.color ?? block.after.color ?? .variable("--accent")
        let ui = token.resolveUIColor(
            accent: compiled.resolvedAccentUIColor,
            ink: compiled.resolvedInkUIColor,
            secondaryInk: compiled.resolvedSecondaryInkUIColor,
            paper: compiled.resolvedPaperUIColor
        )
        return Color(uiColor: ui)
    }

    var body: some View {
        if let block = compiled.ornamentCSSBlock {
            let glyphSize = min(max(block.fontSize?.resolve(relativeTo: 14) ?? 13, 8), 24)
            let glyph = ornamentGlyph(for: block)
            let color = glyphColor(for: block)
            ZStack(alignment: alignment) {
                Color.clear
                if position == .headerStrip {
                    let h = min(max(block.height ?? 16, 4), 36)
                    Group {
                        if let glyph {
                            Text(glyph)
                                .font(.system(size: glyphSize, weight: .semibold))
                                .foregroundStyle(color)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, minHeight: h, maxHeight: h)
                        } else {
                            Color.clear
                                .frame(maxWidth: .infinity, minHeight: h, maxHeight: h)
                        }
                    }
                    .readerCSSBox(
                        block,
                        accent: compiled.resolvedAccentUIColor,
                        ink: compiled.resolvedInkUIColor,
                        secondaryInk: compiled.resolvedSecondaryInkUIColor,
                        paper: compiled.resolvedPaperUIColor
                    )
                    .padding(.horizontal, 12)
                    .padding(.top, 2)
                } else {
                    let w = min(max(block.width ?? 36, 8), 88)
                    let h = min(max(block.height ?? 36, 8), 88)
                    Group {
                        if let glyph {
                            Text(glyph)
                                .font(.system(size: glyphSize, weight: .semibold))
                                .foregroundStyle(color)
                                .lineLimit(1)
                                .frame(width: w, height: h)
                        } else {
                            Color.clear
                                .frame(width: w, height: h)
                        }
                    }
                    .readerCSSBox(
                        block,
                        accent: compiled.resolvedAccentUIColor,
                        ink: compiled.resolvedInkUIColor,
                        secondaryInk: compiled.resolvedSecondaryInkUIColor,
                        paper: compiled.resolvedPaperUIColor
                    )
                    .padding(6)
                }
            }
        }
    }
}

/// Renders a sanitized, cached SVG corner/header ornament inside themed Settings & subpage cards.
struct ThemedCardSVGOrnamentView: View {
    let svgXML: String
    let position: SettingsCardDecorationPosition
    let palette: AppSkinPalette
    var precompiledImage: UIImage? = nil

    private var ornamentImage: UIImage? {
        if let precompiledImage {
            return precompiledImage
        }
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
    static let snappy: Animation = .spring(response: 0.26, dampingFraction: 0.88)
    /// Slightly softer spring for layout switches, cards, and modals.
    static let fluid: Animation = .spring(response: 0.34, dampingFraction: 0.88)
    /// Calm crossfade for theme palettes, loading-to-content reveals, and overlays.
    static let gentle: Animation = .easeInOut(duration: 0.20)
}

/// Pre-warmed shared haptic generators eliminating per-frame `UIImpactFeedbackGenerator`
/// allocation & CoreHaptics XPC setup stalls inside 120Hz drag/tap handlers.
@MainActor
enum AppHaptics {
    private static let lightGenerator: UIImpactFeedbackGenerator = {
        let g = UIImpactFeedbackGenerator(style: .light)
        g.prepare()
        return g
    }()

    private static let softGenerator: UIImpactFeedbackGenerator = {
        let g = UIImpactFeedbackGenerator(style: .soft)
        g.prepare()
        return g
    }()

    private static let mediumGenerator: UIImpactFeedbackGenerator = {
        let g = UIImpactFeedbackGenerator(style: .medium)
        g.prepare()
        return g
    }()

    static func light(intensity: CGFloat = 1.0) {
        lightGenerator.impactOccurred(intensity: intensity)
        lightGenerator.prepare()
    }

    static func soft(intensity: CGFloat = 1.0) {
        softGenerator.impactOccurred(intensity: intensity)
        softGenerator.prepare()
    }

    static func medium(intensity: CGFloat = 1.0) {
        mediumGenerator.impactOccurred(intensity: intensity)
        mediumGenerator.prepare()
    }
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
