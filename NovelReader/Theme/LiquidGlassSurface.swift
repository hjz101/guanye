import SwiftUI

/// Native iOS 26/27 Liquid Glass surface modifier honoring the active `AppSkinPalette`'s
/// glass material style, optional custom tint, and system Reduce Transparency accessibility.
struct LiquidGlassSurfaceModifier<S: InsettableShape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let palette: AppSkinPalette
    let shape: S
    let interactive: Bool
    let tintOverride: Color?

    private var resolvedTint: Color? {
        if let tintOverride { return tintOverride }
        guard palette.glassTintOpacity > 0.01 else { return nil }
        let base = palette.glassTintColor ?? palette.accent
        return base.opacity(palette.glassTintOpacity)
    }

    func body(content: Content) -> some View {
        if reduceTransparency || palette.glassMaterialStyle == .solid {
            content
                .background {
                    shape
                        .fill(palette.cardSurface)
                        .shadow(
                            color: palette.shelfShadow.opacity(0.45),
                            radius: 10,
                            x: 0,
                            y: 4
                        )
                }
                .overlay(
                    shape.strokeBorder(palette.cardBorder, lineWidth: max(0.5, palette.cardBorderWidth))
                )
        } else if palette.glassMaterialStyle == .frosted {
            content
                .background {
                    shape
                        .fill(.ultraThinMaterial)
                        .overlay {
                            if let tint = resolvedTint {
                                shape.fill(tint)
                            } else {
                                shape.fill(palette.cardSurface.opacity(0.42))
                            }
                        }
                        .shadow(color: palette.shelfShadow.opacity(0.55), radius: 12, y: 5)
                }
                .overlay(
                    shape.strokeBorder(
                        palette.isDarkAppearance ? Color.white.opacity(0.18) : Color.white.opacity(0.75),
                        lineWidth: 0.75
                    )
                )
        } else {
            let baseGlass: Glass = (palette.glassMaterialStyle == .clear) ? .clear : .regular
            let tintedGlass: Glass = {
                if let tint = resolvedTint {
                    return baseGlass.tint(tint)
                }
                return baseGlass
            }()
            content.glassEffect(tintedGlass.interactive(interactive), in: shape)
        }
    }
}

/// Tactile circular Liquid Glass button with guaranteed ≥ 44×44pt hit area.
struct LiquidGlassIconOrb<Label: View>: View {
    let palette: AppSkinPalette
    var size: CGFloat = 44
    var tint: Color? = nil
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        Button(action: action) {
            label()
                .frame(width: size, height: size)
                .contentShape(Circle())
                .liquidGlassSurface(palette, in: Circle(), interactive: true, tintOverride: tint)
        }
        .buttonStyle(.plain)
    }
}

/// High-contrast primary action pill styled for native iOS 27 clarity.
struct LiquidGlassProminentButtonStyle: ButtonStyle {
    let palette: AppSkinPalette

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(palette.primaryButtonFg)
            .padding(.horizontal, 18)
            .frame(minHeight: 44)
            .background(palette.primaryButtonBg, in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .opacity(configuration.isPressed ? 0.88 : 1.0)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

/// Secondary interactive Liquid Glass pill button.
struct LiquidGlassCapsuleButtonStyle: ButtonStyle {
    let palette: AppSkinPalette
    var tint: Color? = nil

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(palette.inkPrimary)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .liquidGlassSurface(palette, in: Capsule(), interactive: true, tintOverride: tint)
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

extension View {
    /// Applies native iOS 26/27 Liquid Glass (`.clear` or `.regular`) or theme fallback surface.
    func liquidGlassSurface<S: InsettableShape>(
        _ palette: AppSkinPalette,
        in shape: S = Capsule(),
        interactive: Bool = false,
        tintOverride: Color? = nil
    ) -> some View {
        modifier(LiquidGlassSurfaceModifier(
            palette: palette,
            shape: shape,
            interactive: interactive,
            tintOverride: tintOverride
        ))
    }

    /// Clean grouped page canvas (`#F2F2F7` light / `#000000` dark, or custom wallpaper).
    @ViewBuilder
    func groupedStudyCanvas(_ palette: AppSkinPalette) -> some View {
        if palette.hasCustomWallpaper {
            self.studyCanvas(palette)
        } else {
            self.background(palette.groupedCanvas.ignoresSafeArea())
        }
    }

    /// Clean InsetGrouped-style container card that stays crisp and borderless on solid canvas
    /// while applying contrast-protected glass on wallpaper themes.
    @ViewBuilder
    func groupedStudyCard(_ palette: AppSkinPalette, cornerRadius: CGFloat = 20) -> some View {
        let resolvedRadius = palette.scaledCornerRadius(base: cornerRadius)
        if !palette.hasCustomWallpaper {
            self.background(
                RoundedRectangle(cornerRadius: resolvedRadius, style: .continuous)
                    .fill(palette.cardSurface.opacity(palette.cardOpacity))
            )
            .overlay(
                RoundedRectangle(cornerRadius: resolvedRadius, style: .continuous)
                    .strokeBorder(palette.cardBorder, lineWidth: palette.cardBorderWidth)
            )
            .clipShape(RoundedRectangle(cornerRadius: resolvedRadius, style: .continuous))
        } else {
            self.studyCard(palette, cornerRadius: cornerRadius)
        }
    }
}
