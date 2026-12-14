import SwiftUI
import UIKit

/// WeChat-inspired alternating Liquid Glass dialogue bubble used in Vertical Scroll mode
/// and Theme Editor live previews.
struct ReaderDialogueGlassBubbleView<Content: View>: View {
    let side: DialogueBubbleSide
    let tintHex: String?
    let isDark: Bool
    let compact: Bool
    @ViewBuilder let content: () -> Content

    init(
        side: DialogueBubbleSide,
        tintHex: String?,
        isDark: Bool,
        compact: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.side = side
        self.tintHex = tintHex
        self.isDark = isDark
        self.compact = compact
        self.content = content
    }

    private var rightTintColor: Color {
        if let tintHex, let ui = UIColor(hexString: tintHex) {
            return Color(uiColor: ui)
        }
        return isDark
            ? Color(red: 0.19, green: 0.82, blue: 0.35)
            : Color(red: 0.32, green: 0.84, blue: 0.38)
    }

    private var bubbleShape: UnevenRoundedRectangle {
        let large: CGFloat = compact ? 12 : 15
        let tail: CGFloat = compact ? 4 : 5
        return UnevenRoundedRectangle(
            topLeadingRadius: side == .left ? tail : large,
            bottomLeadingRadius: large,
            bottomTrailingRadius: large,
            topTrailingRadius: side == .right ? tail : large,
            style: .continuous
        )
    }

    var body: some View {
        let padH: CGFloat = compact ? 10 : 14
        let padV: CGFloat = compact ? 6 : 9
        let sideGap: CGFloat = compact ? 28 : 48

        HStack(alignment: .bottom, spacing: 0) {
            if side == .right {
                Spacer(minLength: sideGap)
            }

            content()
                .padding(.horizontal, padH)
                .padding(.vertical, padV)
                .background {
                    ZStack {
                        bubbleShape
                            .fill(.ultraThinMaterial)

                        if side == .right {
                            bubbleShape
                                .fill(rightTintColor.opacity(isDark ? 0.30 : 0.36))
                        } else {
                            bubbleShape
                                .fill(
                                    isDark
                                        ? Color.white.opacity(0.08)
                                        : Color.white.opacity(0.62)
                                )
                        }

                        // Specular Liquid Glass top-to-bottom sheen
                        bubbleShape
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(isDark ? (side == .right ? 0.18 : 0.14) : (side == .right ? 0.46 : 0.58)),
                                        (side == .right ? rightTintColor.opacity(isDark ? 0.06 : 0.04) : Color.white.opacity(isDark ? 0.02 : 0.10)),
                                        Color.clear
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                    }
                }
                .overlay {
                    bubbleShape
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(isDark ? 0.34 : 0.86),
                                    side == .right
                                        ? rightTintColor.opacity(isDark ? 0.48 : 0.44)
                                        : Color.primary.opacity(isDark ? 0.16 : 0.10)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.9
                        )
                }
                .shadow(
                    color: (side == .right ? rightTintColor : Color.black).opacity(isDark ? 0.22 : 0.10),
                    radius: compact ? 5 : 9,
                    x: 0,
                    y: compact ? 2 : 3
                )

            if side == .left {
                Spacer(minLength: sideGap)
            }
        }
        .padding(.vertical, compact ? 1 : 2)
    }
}
