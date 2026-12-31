import SwiftUI
import UIKit

/// Customizable native iOS 27 Liquid Glass chapter-end "本章说" card that previews top hot comments inline
/// and expands into `ChapterCommentsSheet` on tap. Shared by Vertical Scroll reader and Theme Editor live previews.
struct ChapterEndCommentsGlassCard: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    let config: ChapterCommentBarThemeConfig
    let totalCount: Int
    let previews: [ChapterHotCommentPreview]
    let palette: AppSkinPalette
    let paperColor: Color
    let inkColor: Color
    let isDark: Bool
    var compact: Bool = false
    var onTap: (() -> Void)? = nil

    private var resolvedAccent: Color {
        if let hex = config.accentColorHex, let ui = UIColor(hexString: hex) {
            return Color(uiColor: ui)
        }
        return palette.accent
    }

    private var resolvedInk: Color {
        if let hex = config.textColorHex, let ui = UIColor(hexString: hex) {
            return Color(uiColor: ui)
        }
        return inkColor
    }

    private var resolvedCustomFill: Color? {
        guard let hex = config.fillColorHex, let ui = UIColor(hexString: hex) else { return nil }
        return Color(uiColor: ui)
    }

    private var resolvedBorderColor: Color {
        if let hex = config.borderColorHex, let ui = UIColor(hexString: hex) {
            return Color(uiColor: ui)
        }
        if reduceTransparency {
            return palette.cardBorder
        }
        switch config.style {
        case .liquidGlass:
            return palette.cardBorder
        case .frostedCard, .paperCard:
            return resolvedInk.opacity(isDark ? 0.16 : 0.12)
        case .minimalBanner:
            return resolvedAccent.opacity(isDark ? 0.28 : 0.22)
        }
    }

    private var cornerRadius: CGFloat {
        CGFloat(min(max(config.cornerRadius, 6), 28))
    }

    private var displayedPreviews: [ChapterHotCommentPreview] {
        Array(previews.prefix(max(0, config.previewCount)))
    }

    var body: some View {
        Group {
            if let onTap {
                Button(action: onTap) {
                    cardBody
                }
                .buttonStyle(StudyCardPressStyle(pressedScale: 0.985))
            } else {
                cardBody
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(config.resolvedHeaderTitle)，\(totalCount) 条热评，点击展开")
    }

    @ViewBuilder
    private var cardBody: some View {
        if !config.isEnabled {
            HStack(spacing: 6) {
                Text(totalCount > 0 ? "〔 \(config.resolvedHeaderTitle) · \(totalCount) 条热评 › 〕" : "〔 \(config.resolvedHeaderTitle) · 写下本章章评 › 〕")
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(resolvedAccent)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
        } else {
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            VStack(alignment: .leading, spacing: compact ? 6 : 9) {
                // Header bar
                HStack(spacing: 6) {
                    Image(systemName: "bubble.left.and.bubble.right.fill")
                        .font(.system(size: compact ? 11 : 12.5, weight: .semibold))
                        .foregroundStyle(resolvedAccent)

                    Text(config.resolvedHeaderTitle)
                        .font(.system(size: compact ? 12.5 : 14, weight: .semibold))
                        .foregroundStyle(resolvedInk)

                    Text(totalCount > 0 ? "· \(totalCount) 条热评" : "· 读者讨论")
                        .font(.system(size: compact ? 11 : 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(resolvedAccent)
                        .lineLimit(1)

                    Spacer(minLength: 6)

                    HStack(spacing: 2) {
                        Text("展开")
                            .font(.system(size: compact ? 10.5 : 11.5, weight: .medium))
                        Image(systemName: "chevron.right")
                            .font(.system(size: compact ? 9.5 : 10.5, weight: .semibold))
                    }
                    .foregroundStyle(resolvedInk.opacity(0.58))
                }

                if config.style != .minimalBanner {
                    Rectangle()
                        .fill(resolvedInk.opacity(isDark ? 0.14 : 0.10))
                        .frame(height: 0.5)
                }

                // Inline hot comment previews
                if displayedPreviews.isEmpty {
                    Text(totalCount > 0 ? "点击展开查看本章 \(totalCount) 条热评与书友讨论" : "这一章很安静，点击写下你的第一条本章说")
                        .font(.system(size: compact ? 11.5 : 13))
                        .foregroundStyle(resolvedInk.opacity(0.62))
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    VStack(alignment: .leading, spacing: compact ? 5 : 7) {
                        ForEach(displayedPreviews) { item in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(formattedPreviewLine(item))
                                    .font(.system(size: compact ? 11.5 : 13))
                                    .lineSpacing(2.5)
                                    .lineLimit(compact ? 1 : 2)
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)

                                if config.showAuthorAndLikes && item.likes > 0 {
                                    HStack(spacing: 2) {
                                        Image(systemName: "heart.fill")
                                            .font(.system(size: 8.5))
                                        Text("\(item.likes)")
                                            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                    }
                                    .foregroundStyle(resolvedInk.opacity(0.52))
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, config.style == .minimalBanner ? 12 : 14)
            .padding(.vertical, compact ? 10 : (config.style == .minimalBanner ? 10 : 13))
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background {
                backgroundSurface(in: shape)
            }
            .overlay(alignment: .topTrailing) {
                if let svgImage = renderedSVGOrnament() {
                    Image(uiImage: svgImage)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 28, height: 22)
                        .padding(.top, 8)
                        .padding(.trailing, 10)
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                if config.borderWidth > 0.05 {
                    shape.strokeBorder(resolvedBorderColor, lineWidth: CGFloat(config.borderWidth))
                }
            }
            .clipShape(shape)
            .shadow(
                color: (config.style == .minimalBanner || reduceTransparency) ? .clear : palette.shelfShadow,
                radius: 10,
                y: 4
            )
        }
    }

    private func formattedPreviewLine(_ item: ChapterHotCommentPreview) -> AttributedString {
        var combined = AttributedString()
        if config.showAuthorAndLikes {
            let prefixText: String
            let prefixColor: Color
            if item.isGodComment {
                let tag = item.author.isEmpty ? "神评" : item.author
                prefixText = "\(tag) · "
                prefixColor = resolvedAccent
            } else {
                let author = item.author.isEmpty ? "书友" : item.author
                prefixText = "\(author)："
                prefixColor = resolvedInk.opacity(0.62)
            }
            var prefixAttr = AttributedString(prefixText)
            prefixAttr.foregroundColor = prefixColor
            prefixAttr.font = .system(size: compact ? 11 : 12.5, weight: .semibold)
            combined.append(prefixAttr)
        }
        var bodyAttr = AttributedString(item.content)
        bodyAttr.foregroundColor = resolvedInk.opacity(0.90)
        combined.append(bodyAttr)
        return combined
    }

    @ViewBuilder
    private func backgroundSurface(in shape: RoundedRectangle) -> some View {
        let opacity = min(max(config.fillOpacity, 0.08), 1.0)
        switch config.style {
        case .liquidGlass:
            Color.clear
                .liquidGlassSurface(
                    palette,
                    in: shape,
                    interactive: true,
                    tintOverride: resolvedCustomFill?.opacity(opacity * 0.45)
                )
                .overlay {
                    if !reduceTransparency {
                        if let custom = resolvedCustomFill {
                            shape.fill(custom.opacity(opacity * 0.35))
                        } else {
                            shape.fill(
                                LinearGradient(
                                    colors: [
                                        palette.cardElevated.opacity(isDark ? (0.08 + 0.18 * opacity) : (0.35 * opacity)),
                                        resolvedAccent.opacity(isDark ? 0.05 * opacity : 0.025 * opacity)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                        }
                    }
                }
        case .frostedCard:
            if reduceTransparency {
                shape.fill(resolvedCustomFill ?? palette.cardSurface)
            } else {
                shape
                    .fill(.ultraThinMaterial)
                    .overlay {
                        shape.fill((resolvedCustomFill ?? palette.cardSurface).opacity(opacity * 0.38))
                    }
            }
        case .paperCard:
            shape.fill(resolvedCustomFill?.opacity(opacity) ?? resolvedInk.opacity(isDark ? 0.09 * opacity : 0.055 * opacity))
        case .minimalBanner:
            shape.fill(resolvedCustomFill?.opacity(opacity) ?? resolvedAccent.opacity(isDark ? 0.10 * opacity : 0.065 * opacity))
        }
    }

    private func renderedSVGOrnament() -> UIImage? {
        guard let rawSVG = config.decorationSVG?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawSVG.isEmpty,
              let cleaned = ReaderSVGRenderer.extractSVGXML(from: rawSVG) else {
            return nil
        }
        let accentHex = UIColor(resolvedAccent).hexString
        let inkHex = UIColor(resolvedInk).hexString
        let paperHex = UIColor(paperColor).hexString
        let tokens = ReaderSVGRenderer.ColorTokens(
            currentColorHex: accentHex,
            accentHex: accentHex,
            inkHex: inkHex,
            secondaryInkHex: UIColor(resolvedInk.opacity(0.62)).hexString,
            paperHex: paperHex
        )
        return ReaderSVGRenderer.shared.rasterize(
            xml: cleaned,
            size: CGSize(width: 28, height: 22),
            tokens: tokens,
            scale: 2
        )
    }

    static let samplePreviews: [ChapterHotCommentPreview] = [
        ChapterHotCommentPreview(id: "sample-1", author: "江上清风", content: "伏笔埋了三十章终于回收，这一章看得起鸡皮疙瘩！", likes: 1286, isGodComment: false),
        ChapterHotCommentPreview(id: "sample-2", author: "松烟墨客", content: "张宪那句颔首太戳人了，历史厚重感一下拉满。", likes: 842, isGodComment: false),
        ChapterHotCommentPreview(id: "sample-3", author: "长安夜行人", content: "朱雀街的灯笼和前面第十章刚好呼应上了，作者细节控。", likes: 519, isGodComment: false),
        ChapterHotCommentPreview(id: "sample-4", author: "青衫听雨", content: "铜鱼符终于亮出来了，下一章怕是要直接摊牌！", likes: 304, isGodComment: false),
        ChapterHotCommentPreview(id: "sample-5", author: "南山煮茶", content: "节奏张弛有度，这才是真正让人熬夜追更的章尾钩子。", likes: 187, isGodComment: false)
    ]
}
