import SwiftUI
import UIKit

/// Multi-style contextual dialogue renderer used in Vertical Scroll mode,
/// Contextual Typesetting previews, and Theme Editor live previews.
/// Defaults to `.liquidGlassBubbles` for full backward compatibility.
struct ReaderDialogueGlassBubbleView<Content: View>: View {
    let style: DialogueHighlightStyle
    let side: DialogueBubbleSide
    let speaker: String?
    let tintHex: String?
    let accentColor: Color?
    let isDark: Bool
    let compact: Bool
    @ViewBuilder let content: () -> Content

    init(
        style: DialogueHighlightStyle = .liquidGlassBubbles,
        side: DialogueBubbleSide,
        speaker: String? = nil,
        tintHex: String?,
        accentColor: Color? = nil,
        isDark: Bool,
        compact: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.style = style
        self.side = side
        self.speaker = speaker
        self.tintHex = tintHex
        self.accentColor = accentColor
        self.isDark = isDark
        self.compact = compact
        self.content = content
    }

    private var primaryTint: Color {
        if let tintHex, let ui = UIColor(hexString: tintHex) {
            return Color(uiColor: ui)
        }
        if let accentColor {
            return accentColor
        }
        return isDark
            ? Color(red: 0.84, green: 0.48, blue: 0.30)
            : Color(red: 0.66, green: 0.29, blue: 0.12)
    }

    private var wechatRightTint: Color {
        if let tintHex, let ui = UIColor(hexString: tintHex) {
            return Color(uiColor: ui)
        }
        return isDark
            ? Color(red: 0.19, green: 0.82, blue: 0.35)
            : Color(red: 0.32, green: 0.84, blue: 0.38)
    }

    private var secondarySpeakerColor: Color {
        isDark
            ? Color(red: 0.44, green: 0.66, blue: 0.78)
            : Color(red: 0.28, green: 0.48, blue: 0.58)
    }

    private var vermilionSealColor: Color {
        isDark
            ? Color(red: 0.84, green: 0.33, blue: 0.25)
            : Color(red: 0.72, green: 0.22, blue: 0.16)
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
        switch style {
        case .liquidGlassBubbles:
            wechatLiquidGlassView
        case .bookQuoteBar:
            bookQuoteBarView
        case .lightNovelBox:
            lightNovelBoxView
        case .stageScript:
            stageScriptView
        case .magazineInterview:
            magazineInterviewView
        case .cinemaSubtitle:
            cinemaSubtitleView
        case .xuanPaperSeal:
            xuanPaperSealView
        case .mangaWireframe:
            mangaWireframeView
        case .speakerColorRail:
            speakerColorRailView
        case .textColor, .highlighterBand:
            content()
        }
    }

    // MARK: - 00. 微信液态气泡 (WeChat Liquid Glass)

    private var wechatLiquidGlassView: some View {
        let padH: CGFloat = compact ? 10 : 14
        let padV: CGFloat = compact ? 6 : 9
        let sideGap: CGFloat = compact ? 28 : 48
        let rightTintColor = wechatRightTint

        return HStack(alignment: .bottom, spacing: 0) {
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

    // MARK: - 01. 书卷引文条 (Book Quote Bar)

    private var bookQuoteBarView: some View {
        let barColor = side == .right ? primaryTint : primaryTint.opacity(0.62)
        return HStack(alignment: .top, spacing: 0) {
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, compact ? 10 : 14)
        .padding(.trailing, compact ? 8 : 10)
        .padding(.vertical, compact ? 5 : 7)
        .background(
            RoundedRectangle(cornerRadius: compact ? 6 : 8, style: .continuous)
                .fill(primaryTint.opacity(isDark ? 0.09 : 0.055))
        )
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(barColor.opacity(isDark ? 0.82 : 0.76))
                .frame(width: compact ? 2.2 : 2.8)
                .padding(.vertical, compact ? 3 : 4)
        }
        .padding(.vertical, compact ? 1 : 2)
    }

    // MARK: - 03. 轻小说台词框 (Light Novel Glass Dialogue Box)

    private var lightNovelBoxView: some View {
        let pillLabel = speaker?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasSpeaker = !(pillLabel ?? "").isEmpty
        let radius: CGFloat = compact ? 11 : 14
        let tint = side == .right ? primaryTint : secondarySpeakerColor

        return ZStack(alignment: .topLeading) {
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, compact ? 11 : 15)
                .padding(.top, hasSpeaker ? (compact ? 14 : 17) : (compact ? 8 : 11))
                .padding(.bottom, compact ? 8 : 11)
                .background {
                    ZStack {
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .fill(.ultraThinMaterial)
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .fill(
                                isDark
                                    ? tint.opacity(0.11)
                                    : Color.white.opacity(0.56)
                            )
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(isDark ? 0.14 : 0.52),
                                        tint.opacity(isDark ? 0.04 : 0.03),
                                        Color.clear
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(isDark ? 0.28 : 0.85),
                                    tint.opacity(isDark ? 0.36 : 0.28)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.9
                        )
                }
                .shadow(color: Color.black.opacity(isDark ? 0.20 : 0.06), radius: compact ? 4 : 8, y: 2)
                .padding(.top, hasSpeaker ? (compact ? 6 : 8) : 0)

            if let pillLabel, !pillLabel.isEmpty {
                Text(pillLabel)
                    .font(.system(size: compact ? 9.5 : 11, weight: .semibold))
                    .foregroundStyle(isDark ? Color.white.opacity(0.94) : tint)
                    .padding(.horizontal, compact ? 7 : 9)
                    .padding(.vertical, compact ? 2 : 3)
                    .background {
                        Capsule()
                            .fill(.ultraThinMaterial)
                            .overlay(Capsule().fill(tint.opacity(isDark ? 0.34 : 0.14)))
                    }
                    .overlay(
                        Capsule()
                            .strokeBorder(tint.opacity(isDark ? 0.48 : 0.34), lineWidth: 0.75)
                    )
                    .padding(.leading, compact ? 10 : 14)
            }
        }
        .padding(.vertical, compact ? 2 : 3)
    }

    // MARK: - 04. 舞台剧本式 (Stage Script Layout)

    private var stageScriptView: some View {
        let speakerLabel = speaker?.trimmingCharacters(in: .whitespacesAndNewlines)
        let roleColor = side == .right ? primaryTint : secondarySpeakerColor

        return HStack(alignment: .firstTextBaseline, spacing: compact ? 6 : 10) {
            Group {
                if let speakerLabel, !speakerLabel.isEmpty {
                    Text(speakerLabel)
                        .font(.system(size: compact ? 10 : 12, weight: .semibold))
                        .foregroundStyle(roleColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                } else {
                    Text("「")
                        .font(.system(size: compact ? 12 : 14, weight: .semibold))
                        .foregroundStyle(roleColor.opacity(0.78))
                }
            }
            .frame(width: (speakerLabel?.isEmpty == false) ? (compact ? 42 : 54) : (compact ? 14 : 18), alignment: .trailing)

            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, compact ? 6 : 9)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(roleColor.opacity(isDark ? 0.34 : 0.24))
                        .frame(width: 1.0)
                        .padding(.vertical, 2)
                }
        }
        .padding(.vertical, compact ? 2 : 3)
    }

    // MARK: - 杂志访谈式 (Magazine Editorial Hairline)

    private var magazineInterviewView: some View {
        let indentGap: CGFloat = compact ? 14 : 26
        let strokeColor = (side == .right ? primaryTint : Color.primary).opacity(isDark ? 0.30 : 0.20)
        let radius: CGFloat = compact ? 11 : 14

        return HStack(spacing: 0) {
            if side == .right {
                Spacer(minLength: indentGap)
            }

            ZStack(alignment: .topLeading) {
                content()
                    .padding(.leading, compact ? 14 : 18)
                    .padding(.trailing, compact ? 10 : 14)
                    .padding(.vertical, compact ? 6 : 9)

                Text("“")
                    .font(.system(size: compact ? 16 : 22, weight: .bold, design: .serif))
                    .foregroundStyle(primaryTint.opacity(isDark ? 0.42 : 0.32))
                    .padding(.leading, compact ? 4 : 6)
                    .padding(.top, compact ? 1 : 2)
                    .allowsHitTesting(false)
            }
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(isDark ? Color.white.opacity(0.03) : Color.white.opacity(0.32))
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(strokeColor, lineWidth: 0.85)
            )

            if side == .left {
                Spacer(minLength: indentGap)
            }
        }
        .padding(.vertical, compact ? 1.5 : 2.5)
    }

    // MARK: - 05. 电影字幕风 (Cinema Subtitle Glow)

    private var cinemaSubtitleView: some View {
        let glowColor = primaryTint.opacity(isDark ? 0.18 : 0.11)
        return VStack(spacing: compact ? 3 : 5) {
            content()
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.horizontal, compact ? 10 : 18)
                .padding(.vertical, compact ? 6 : 10)
                .background {
                    RoundedRectangle(cornerRadius: compact ? 10 : 14, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.clear, glowColor, glowColor, Color.clear],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                }

            Capsule()
                .fill(
                    LinearGradient(
                        colors: [Color.clear, primaryTint.opacity(isDark ? 0.36 : 0.26), Color.clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(width: compact ? 44 : 64, height: 1.2)
        }
        .padding(.vertical, compact ? 3 : 6)
    }

    // MARK: - 06. 宣纸朱印风 (Xuan Paper Vermilion Seal)

    private var xuanPaperSealView: some View {
        let sealSize: CGFloat = compact ? 13 : 16
        return HStack(alignment: .top, spacing: compact ? 6 : 9) {
            ZStack {
                Circle()
                    .fill(vermilionSealColor.opacity(isDark ? 0.88 : 0.86))
                Text("言")
                    .font(.system(size: compact ? 7.5 : 9, weight: .bold, design: .serif))
                    .foregroundStyle(Color(red: 0.99, green: 0.96, blue: 0.91))
            }
            .frame(width: sealSize, height: sealSize)
            .padding(.top, compact ? 2 : 3.5)

            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, compact ? 8 : 11)
        .padding(.vertical, compact ? 5 : 7)
        .background(
            RoundedRectangle(cornerRadius: compact ? 6 : 8, style: .continuous)
                .fill(
                    isDark
                        ? Color(red: 0.42, green: 0.33, blue: 0.22).opacity(0.14)
                        : Color(red: 0.92, green: 0.86, blue: 0.74).opacity(0.28)
                )
        )
        .padding(.vertical, compact ? 1 : 2)
    }

    // MARK: - 07. 轻漫分镜框 (Editorial Manga Wireframe Bubble)

    private var mangaWireframeView: some View {
        let sideGap: CGFloat = compact ? 20 : 38
        let strokeColor = isDark ? Color.white.opacity(0.46) : Color.primary.opacity(0.56)
        let fillColor = isDark ? Color(white: 0.14, opacity: 0.76) : Color.white.opacity(0.84)
        let shape = MangaBubbleShape(side: side, cornerRadius: compact ? 11 : 14, tailSize: compact ? 5 : 7)

        return HStack(spacing: 0) {
            if side == .right {
                Spacer(minLength: sideGap)
            }

            content()
                .padding(.leading, compact ? (side == .left ? 14 : 10) : (side == .left ? 19 : 14))
                .padding(.trailing, compact ? (side == .right ? 14 : 10) : (side == .right ? 19 : 14))
                .padding(.vertical, compact ? 6 : 9)
                .background(shape.fill(fillColor))
                .overlay(shape.stroke(strokeColor, lineWidth: compact ? 1.0 : 1.15))

            if side == .left {
                Spacer(minLength: sideGap)
            }
        }
        .padding(.vertical, compact ? 1.5 : 2.5)
    }

    // MARK: - 08. 极简色道轨 (Minimal Speaker Color Rail)

    private var speakerColorRailView: some View {
        let railColor = side == .right ? primaryTint : secondarySpeakerColor
        return HStack(alignment: .top, spacing: compact ? 6 : 9) {
            VStack(spacing: compact ? 2.5 : 3.5) {
                Circle()
                    .fill(railColor.opacity(isDark ? 0.90 : 0.86))
                    .frame(width: compact ? 4.5 : 5.5, height: compact ? 4.5 : 5.5)
                Capsule()
                    .fill(railColor.opacity(isDark ? 0.42 : 0.34))
                    .frame(width: compact ? 1.8 : 2.0)
                    .frame(minHeight: compact ? 10 : 14, maxHeight: .infinity)
            }
            .padding(.top, compact ? 4 : 6)

            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, compact ? 0.5 : 1)
    }
}

/// Crisp editorial manga speech bubble shape with a subtle geometric pointer tail on the leading or trailing edge.
struct MangaBubbleShape: Shape {
    let side: DialogueBubbleSide
    let cornerRadius: CGFloat
    let tailSize: CGFloat

    func path(in rect: CGRect) -> Path {
        let insetLeft: CGFloat = (side == .left) ? tailSize : 0
        let insetRight: CGFloat = (side == .right) ? tailSize : 0
        let box = CGRect(
            x: rect.minX + insetLeft,
            y: rect.minY,
            width: max(12, rect.width - insetLeft - insetRight),
            height: max(12, rect.height)
        )
        let r = min(cornerRadius, min(box.width, box.height) * 0.42)
        let tailY = min(box.maxY - r - 4, box.minY + r + 8)
        let tailMidY = max(box.minY + r + 2, tailY)

        var path = Path()
        path.move(to: CGPoint(x: box.minX + r, y: box.minY))
        path.addLine(to: CGPoint(x: box.maxX - r, y: box.minY))
        path.addQuadCurve(to: CGPoint(x: box.maxX, y: box.minY + r), control: CGPoint(x: box.maxX, y: box.minY))

        if side == .right && box.height > r * 2 + 6 {
            path.addLine(to: CGPoint(x: box.maxX, y: tailMidY - 3.5))
            path.addLine(to: CGPoint(x: rect.maxX, y: tailMidY))
            path.addLine(to: CGPoint(x: box.maxX, y: tailMidY + 4.5))
        }

        path.addLine(to: CGPoint(x: box.maxX, y: box.maxY - r))
        path.addQuadCurve(to: CGPoint(x: box.maxX - r, y: box.maxY), control: CGPoint(x: box.maxX, y: box.maxY))
        path.addLine(to: CGPoint(x: box.minX + r, y: box.maxY))
        path.addQuadCurve(to: CGPoint(x: box.minX, y: box.maxY - r), control: CGPoint(x: box.minX, y: box.maxY))

        if side == .left && box.height > r * 2 + 6 {
            path.addLine(to: CGPoint(x: box.minX, y: tailMidY + 4.5))
            path.addLine(to: CGPoint(x: rect.minX, y: tailMidY))
            path.addLine(to: CGPoint(x: box.minX, y: tailMidY - 3.5))
        }

        path.addLine(to: CGPoint(x: box.minX, y: box.minY + r))
        path.addQuadCurve(to: CGPoint(x: box.minX + r, y: box.minY), control: CGPoint(x: box.minX, y: box.minY))
        path.closeSubpath()
        return path
    }
}
