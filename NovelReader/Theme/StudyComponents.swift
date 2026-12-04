import SwiftUI

/// Lightweight, zero-bloat UI building blocks enforcing the Tactile Bookcraft visual system
/// across all screens and future features.
struct StudyPageHeader: View {
    let subtitle: String
    let title: String
    let palette: AppSkinPalette

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(palette.inkMuted)
            Text(title)
                .font(.bookSerif(size: 32, weight: .bold))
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

extension View {
    /// Applies the unified warm linen (light) / mahogany study (dark) canvas behind a screen or Form.
    func studyCanvas(_ palette: AppSkinPalette) -> some View {
        background(palette.canvasGradient.ignoresSafeArea())
    }

    /// Wraps content in the unified paper/ink card surface honoring the active skin's border & shadow rules.
    /// Shadow is scoped strictly to the background shape so inner text always stays razor-sharp.
    func studyCard(_ palette: AppSkinPalette, cornerRadius: CGFloat = 20, elevated: Bool = false) -> some View {
        background {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(elevated ? palette.cardElevated : palette.cardSurface)
                .shadow(
                    color: palette.usesHardShadow ? palette.shelfShadow : .clear,
                    radius: 0,
                    x: palette.usesHardShadow ? 2.5 : 0,
                    y: palette.usesHardShadow ? 2.5 : 0
                )
        }
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(palette.cardBorder, lineWidth: palette.cardBorderWidth)
        )
    }
}
