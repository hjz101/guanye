import SwiftUI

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

/// Unified spotless canvas renderer supporting pure solid surfaces as well as optional
/// custom dual-mode background wallpapers with blur & adaptive contrast scrim.
struct StudyCanvasBackgroundView: View {
    let palette: AppSkinPalette

    var body: some View {
        ZStack {
            palette.canvasTop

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
    /// Clean native grouped list card inside a List; row selection, toggles, and swipe actions stay native.
    func studyListRow(_ palette: AppSkinPalette, highlighted: Bool = false) -> some View {
        padding(.horizontal, 14)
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

    /// Applies the unified spotless canvas (or custom theme wallpaper).
    func studyCanvas(_ palette: AppSkinPalette) -> some View {
        background(StudyCanvasBackgroundView(palette: palette).ignoresSafeArea())
    }

    /// Unified iOS 27 card surface: clean borderless grouped fill on solid canvas, or crisp
    /// contrast-protected translucent glass surface when a custom wallpaper is active.
    func studyCard(_ palette: AppSkinPalette, cornerRadius: CGFloat? = nil, elevated: Bool = false) -> some View {
        let radius = cornerRadius.map { palette.scaledCornerRadius(base: $0) } ?? palette.cardCornerRadius
        return background {
            if palette.hasCustomWallpaper {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .fill((elevated ? palette.cardElevated : palette.cardSurface).opacity(max(0.62, palette.cardOpacity * 0.78)))
                    )
            } else {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill((elevated ? palette.cardElevated : palette.cardSurface).opacity(palette.cardOpacity))
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(palette.cardBorder, lineWidth: palette.cardBorderWidth)
        )
    }
}
