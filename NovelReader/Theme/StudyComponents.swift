import SwiftUI

/// Lightweight, zero-bloat UI building blocks enforcing the Tactile Bookcraft visual system
/// across all screens and future features.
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
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(palette.accent)
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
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
            .background(palette.primaryButtonBg, in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .opacity(configuration.isPressed ? 0.9 : 1.0)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

/// Unified study canvas renderer supporting solid/gradient skin surfaces as well as
/// custom downsampled background wallpapers with blur & adaptive contrast scrim.
struct StudyCanvasBackgroundView: View {
    let palette: AppSkinPalette

    var body: some View {
        ZStack {
            palette.canvasGradient

            if let uiImage = ThemeAssetStore.shared.blurredImage(named: palette.resolvedBackgroundImageFilename, radius: Double(palette.backgroundBlur)) {
                GeometryReader { geo in
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                }
                palette.canvasTop.opacity(palette.backgroundOverlayOpacity)
            }
        }
    }
}

extension View {
    /// A paper card inside a native List; native row selection, toggles and swipe actions remain available.
    func studyListRow(_ palette: AppSkinPalette, highlighted: Bool = false) -> some View {
        padding(.horizontal, 14)
            .padding(.vertical, 12)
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

    /// Applies the unified warm linen (light) / mahogany study (dark) canvas or custom theme wallpaper.
    func studyCanvas(_ palette: AppSkinPalette) -> some View {
        background(StudyCanvasBackgroundView(palette: palette).ignoresSafeArea())
    }

    /// Wraps content in the unified paper/ink card surface honoring the active skin's border, opacity & shadow rules.
    /// Shadow is scoped strictly to the background shape so inner text always stays razor-sharp.
    func studyCard(_ palette: AppSkinPalette, cornerRadius: CGFloat? = nil, elevated: Bool = false) -> some View {
        let radius = cornerRadius ?? palette.cardCornerRadius
        return background {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill((elevated ? palette.cardElevated : palette.cardSurface).opacity(palette.cardOpacity))
                .shadow(
                    color: palette.usesHardShadow ? palette.shelfShadow : .clear,
                    radius: 0,
                    x: palette.usesHardShadow ? 2.5 : 0,
                    y: palette.usesHardShadow ? 2.5 : 0
                )
        }
        .overlay(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(palette.cardBorder, lineWidth: palette.cardBorderWidth)
        )
    }
}
