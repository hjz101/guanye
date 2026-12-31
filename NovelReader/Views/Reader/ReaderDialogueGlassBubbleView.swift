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
    let inkColor: Color?
    let paperColor: Color?
    @ViewBuilder let content: () -> Content

    init(
        style: DialogueHighlightStyle = .liquidGlassBubbles,
        side: DialogueBubbleSide,
        speaker: String? = nil,
        tintHex: String?,
        accentColor: Color? = nil,
        isDark: Bool,
        compact: Bool = false,
        inkColor: Color? = nil,
        paperColor: Color? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.style = style
        self.side = side
        self.speaker = speaker
        self.tintHex = tintHex
        self.accentColor = accentColor
        self.isDark = isDark
        self.compact = compact
        self.inkColor = inkColor
        self.paperColor = paperColor
        self.content = content
    }

    private var fallbackPalette: AppSkinPalette {
        AppSkinPalette.palette(for: .pureGlass, colorScheme: isDark ? .dark : .light)
    }

    private var resolvedInk: Color {
        inkColor ?? fallbackPalette.inkPrimary
    }

    private var resolvedPaper: Color {
        paperColor ?? fallbackPalette.cardSurface
    }

    private var primaryTint: Color {
        if let tintHex, let ui = UIColor(hexString: tintHex) {
            return Color(uiColor: ui)
        }
        if let accentColor {
            return accentColor
        }
        return fallbackPalette.accent
    }

    private var wechatRightTint: Color {
        if let tintHex, let ui = UIColor(hexString: tintHex) {
            return Color(uiColor: ui)
        }
        return accentColor ?? fallbackPalette.accent
    }

    private var secondarySpeakerColor: Color {
        resolvedInk.opacity(isDark ? 0.72 : 0.68)
    }

    private var vermilionSealColor: Color {
        primaryTint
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

    // MARK: - 00. 微信液态气泡 (Low-Noise Paper/Ink Translucent Bubble)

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
                    if side == .right {
                        bubbleShape
                            .fill(rightTintColor.opacity(isDark ? 0.20 : 0.13))
                    } else {
                        bubbleShape
                            .fill(resolvedInk.opacity(isDark ? 0.08 : 0.045))
                    }
                }
                .overlay {
                    bubbleShape
                        .strokeBorder(
                            side == .right
                                ? rightTintColor.opacity(isDark ? 0.38 : 0.28)
                                : resolvedInk.opacity(isDark ? 0.18 : 0.12),
                            lineWidth: 0.85
                        )
                }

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

    // MARK: - 03. 轻小说台词框 (Light Novel Dialogue Box)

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
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(resolvedInk.opacity(isDark ? 0.05 : 0.03))
                        .overlay(
                            RoundedRectangle(cornerRadius: radius, style: .continuous)
                                .fill(tint.opacity(isDark ? 0.09 : 0.05))
                        )
                }
                .overlay {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(tint.opacity(isDark ? 0.32 : 0.24), lineWidth: 0.85)
                }
                .padding(.top, hasSpeaker ? (compact ? 6 : 8) : 0)

            if let pillLabel, !pillLabel.isEmpty {
                Text(pillLabel)
                    .font(.system(size: compact ? 9.5 : 11, weight: .semibold))
                    .foregroundStyle(isDark ? resolvedInk.opacity(0.94) : tint)
                    .padding(.horizontal, compact ? 7 : 9)
                    .padding(.vertical, compact ? 2 : 3)
                    .background {
                        Capsule()
                            .fill(resolvedPaper)
                            .overlay(Capsule().fill(tint.opacity(isDark ? 0.26 : 0.13)))
                    }
                    .overlay(
                        Capsule()
                            .strokeBorder(tint.opacity(isDark ? 0.44 : 0.32), lineWidth: 0.75)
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
        let strokeColor = (side == .right ? primaryTint : resolvedInk).opacity(isDark ? 0.28 : 0.18)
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
                    .fill(resolvedInk.opacity(isDark ? 0.045 : 0.028))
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
        let glowColor = primaryTint.opacity(isDark ? 0.15 : 0.09)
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
                    .foregroundStyle(fallbackPalette.primaryButtonFg)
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
                .fill(primaryTint.opacity(isDark ? 0.08 : 0.05))
        )
        .padding(.vertical, compact ? 1 : 2)
    }

    // MARK: - 07. 轻漫分镜框 (Editorial Manga Wireframe Bubble)

    private var mangaWireframeView: some View {
        let sideGap: CGFloat = compact ? 20 : 38
        let strokeColor = resolvedInk.opacity(isDark ? 0.44 : 0.50)
        let fillColor = resolvedPaper.opacity(isDark ? 0.82 : 0.90)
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
