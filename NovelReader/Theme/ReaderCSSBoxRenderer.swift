import CoreGraphics
import ImageIO
import SwiftUI
import UIKit

/// Shared CSS Box Decoration renderer for BOTH 120Hz CoreText (`CGContext`, Y-up) and SwiftUI views.
/// Renders solid fill, `linear-gradient(...)`, `SwiftDraw` SVG backgrounds, four-sided borders
/// (`solid`/`dashed`/`dotted`/`double`), corner radius, and `box-shadow` identically across engines.
enum ReaderCSSBoxRenderer {

    // MARK: - CoreGraphics (CoreText Y-up Coordinate Space)

    nonisolated static func drawInCoreTextContext(
        _ ctx: CGContext,
        block: CSSStyleBlock,
        rect: CGRect,
        accent: UIColor,
        ink: UIColor,
        secondaryInk: UIColor,
        paper: UIColor
    ) {
        guard rect.width > 1, rect.height > 1, block.hasBoxDecoration else { return }

        let radius = block.resolvedCornerRadius(forHeight: rect.height)
        let boxPath = UIBezierPath(roundedRect: rect, cornerRadius: radius).cgPath
        let opacity = block.opacity ?? 1.0

        ctx.saveGState()
        if opacity < 0.999 { ctx.setAlpha(opacity) }

        // 1. Optional shadow (applied beneath fill/border)
        if let sh = block.shadow {
            let shadowColor = sh.color.resolveUIColor(accent: accent, ink: ink, secondaryInk: secondaryInk, paper: paper)
            // In CoreText Y-up, positive CSS offsetY means visually downward -> negative Y in CGContext.
            ctx.setShadow(offset: CGSize(width: sh.offsetX, height: -sh.offsetY), blur: sh.blur, color: shadowColor.cgColor)
        }

        // 2. Background color or gradient
        if let grad = block.backgroundGradient, grad.stops.count >= 2 {
            ctx.saveGState()
            ctx.addPath(boxPath)
            ctx.clip()
            let cgColors = grad.stops.map {
                $0.resolveUIColor(accent: accent, ink: ink, secondaryInk: secondaryInk, paper: paper).cgColor
            } as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: cgColors, locations: nil) {
                let rad = (grad.angleDegrees - 90) * .pi / 180.0
                let dx = cos(rad) * rect.width * 0.5
                let dy = -sin(rad) * rect.height * 0.5
                let center = CGPoint(x: rect.midX, y: rect.midY)
                ctx.drawLinearGradient(
                    gradient,
                    start: CGPoint(x: center.x - dx, y: center.y - dy),
                    end: CGPoint(x: center.x + dx, y: center.y + dy),
                    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
                )
            }
            ctx.restoreGState()
        } else if let bg = block.backgroundColor {
            let fill = bg.resolveUIColor(accent: accent, ink: ink, secondaryInk: secondaryInk, paper: paper)
            if fill != .clear {
                ctx.setFillColor(fill.cgColor)
                ctx.addPath(boxPath)
                ctx.fillPath()
            }
        }

        // Disable shadow before drawing crisp inner SVG & borders so strokes stay razor-sharp.
        if block.shadow != nil {
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
        }

        // 3. Optional SVG or embedded raster image background (`data:image/svg+xml` / `data:image/png;base64,...`)
        if let svgXML = block.backgroundSVGXML {
            let currentUIColor = block.color?.resolveUIColor(accent: accent, ink: ink, secondaryInk: secondaryInk, paper: paper) ?? accent
            let tokens = ReaderSVGRenderer.ColorTokens(
                currentColorHex: currentUIColor.hexString,
                accentHex: accent.hexString,
                inkHex: ink.hexString,
                secondaryInkHex: secondaryInk.hexString,
                paperHex: paper.hexString
            )
            ctx.saveGState()
            if radius > 0.5 {
                ctx.addPath(boxPath)
                ctx.clip()
            }
            ReaderSVGRenderer.shared.drawInCoreTextContext(
                ctx,
                xml: svgXML,
                boxRect: rect,
                tokens: tokens,
                sizeMode: block.backgroundSize,
                position: block.backgroundPosition,
                repeatMode: block.backgroundRepeat,
                capInsets: block.svgCapInsets
            )
            ctx.restoreGState()
        } else if let imageData = block.backgroundImageData,
                  let image = ReaderCSSRasterImageCache.shared.image(for: imageData),
                  let cgImage = image.cgImage {
            let targetRect = ReaderSVGRenderer.shared.computePlacementRect(
                svgSize: image.size,
                in: rect,
                sizeMode: block.backgroundSize,
                position: block.backgroundPosition
            )
            if targetRect.width > 0.5 && targetRect.height > 0.5 {
                ctx.saveGState()
                ctx.addPath(boxPath)
                ctx.clip()
                let localTop = targetRect.minY - rect.minY
                let cgRect = CGRect(
                    x: targetRect.minX,
                    y: rect.maxY - localTop - targetRect.height,
                    width: targetRect.width,
                    height: targetRect.height
                )
                ctx.draw(cgImage, in: cgRect, byTiling: block.backgroundRepeat != .noRepeat)
                ctx.restoreGState()
            }
        }

        // 4. Borders (uniform rounded OR individual four-sided edges)
        if block.borders.hasAny {
            if block.borders.isUniform && block.borders.top.isVisible {
                let edge = block.borders.top
                let strokeColor = (edge.color ?? .variable("--accent"))
                    .resolveUIColor(accent: accent, ink: ink, secondaryInk: secondaryInk, paper: paper)
                drawStrokedPath(ctx, path: boxPath, edge: edge, color: strokeColor)
                if edge.style == .double {
                    let inset = max(2.2, edge.width + 1.4)
                    let innerRect = rect.insetBy(dx: inset, dy: inset)
                    if innerRect.width > 2 && innerRect.height > 2 {
                        let innerPath = UIBezierPath(roundedRect: innerRect, cornerRadius: max(0, radius - inset)).cgPath
                        drawStrokedPath(ctx, path: innerPath, edge: CSSBorderEdge(width: max(0.6, edge.width * 0.7), style: .solid, color: edge.color), color: strokeColor.withAlphaComponent(0.75))
                    }
                }
            } else {
                // Visual top in CoreText Y-up is `rect.maxY`; visual bottom is `rect.minY`.
                if block.borders.top.isVisible {
                    drawEdgeLine(ctx, from: CGPoint(x: rect.minX, y: rect.maxY), to: CGPoint(x: rect.maxX, y: rect.maxY), insetNormal: CGVector(dx: 0, dy: -1), edge: block.borders.top, accent: accent, ink: ink, secondaryInk: secondaryInk, paper: paper)
                }
                if block.borders.bottom.isVisible {
                    drawEdgeLine(ctx, from: CGPoint(x: rect.minX, y: rect.minY), to: CGPoint(x: rect.maxX, y: rect.minY), insetNormal: CGVector(dx: 0, dy: 1), edge: block.borders.bottom, accent: accent, ink: ink, secondaryInk: secondaryInk, paper: paper)
                }
                if block.borders.left.isVisible {
                    drawEdgeLine(ctx, from: CGPoint(x: rect.minX, y: rect.minY), to: CGPoint(x: rect.minX, y: rect.maxY), insetNormal: CGVector(dx: 1, dy: 0), edge: block.borders.left, accent: accent, ink: ink, secondaryInk: secondaryInk, paper: paper)
                }
                if block.borders.right.isVisible {
                    drawEdgeLine(ctx, from: CGPoint(x: rect.maxX, y: rect.minY), to: CGPoint(x: rect.maxX, y: rect.maxY), insetNormal: CGVector(dx: -1, dy: 0), edge: block.borders.right, accent: accent, ink: ink, secondaryInk: secondaryInk, paper: paper)
                }
            }
        }

        ctx.restoreGState()
    }

    private nonisolated static func drawStrokedPath(_ ctx: CGContext, path: CGPath, edge: CSSBorderEdge, color: UIColor) {
        ctx.saveGState()
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(edge.width)
        switch edge.style {
        case .dashed:
            ctx.setLineDash(phase: 0, lengths: [max(3, edge.width * 3.5), max(2.5, edge.width * 2.5)])
        case .dotted:
            ctx.setLineCap(.round)
            ctx.setLineDash(phase: 0, lengths: [0.5, max(2.5, edge.width * 2.2)])
        case .solid, .double, .none:
            break
        }
        ctx.addPath(path)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private nonisolated static func drawEdgeLine(
        _ ctx: CGContext,
        from: CGPoint,
        to: CGPoint,
        insetNormal: CGVector,
        edge: CSSBorderEdge,
        accent: UIColor,
        ink: UIColor,
        secondaryInk: UIColor,
        paper: UIColor
    ) {
        let color = (edge.color ?? .variable("--accent"))
            .resolveUIColor(accent: accent, ink: ink, secondaryInk: secondaryInk, paper: paper)
        let path = CGMutablePath()
        path.move(to: from)
        path.addLine(to: to)
        drawStrokedPath(ctx, path: path, edge: edge, color: color)

        if edge.style == .double {
            let offset = max(2.4, edge.width + 1.5)
            let p2 = CGMutablePath()
            p2.move(to: CGPoint(x: from.x + insetNormal.dx * offset, y: from.y + insetNormal.dy * offset))
            p2.addLine(to: CGPoint(x: to.x + insetNormal.dx * offset, y: to.y + insetNormal.dy * offset))
            drawStrokedPath(ctx, path: p2, edge: CSSBorderEdge(width: max(0.6, edge.width * 0.65), style: .solid, color: edge.color), color: color.withAlphaComponent(0.68))
        }
    }
}

// MARK: - SwiftUI Modifier Matching CoreText Box Renderer 1:1

struct ReaderCSSBoxModifier: ViewModifier {
    let block: CSSStyleBlock
    let accent: UIColor
    let ink: UIColor
    let secondaryInk: UIColor
    let paper: UIColor

    private var currentTokens: ReaderSVGRenderer.ColorTokens {
        let currentUIColor = block.color?.resolveUIColor(accent: accent, ink: ink, secondaryInk: secondaryInk, paper: paper) ?? accent
        return ReaderSVGRenderer.ColorTokens(
            currentColorHex: currentUIColor.hexString,
            accentHex: accent.hexString,
            inkHex: ink.hexString,
            secondaryInkHex: secondaryInk.hexString,
            paperHex: paper.hexString
        )
    }

    private func resolveColor(_ token: CSSColorToken?) -> Color {
        guard let token else { return Color(uiColor: accent) }
        return Color(uiColor: token.resolveUIColor(accent: accent, ink: ink, secondaryInk: secondaryInk, paper: paper))
    }

    func body(content: Content) -> some View {
        let cornerRadius: CGFloat = block.borderRadiusIsCapsule ? 999 : max(0, block.borderRadius ?? 0)
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        content
            .padding(.top, block.padding.top)
            .padding(.trailing, block.padding.right)
            .padding(.bottom, block.padding.bottom)
            .padding(.leading, block.padding.left)
            .background {
                ZStack {
                    if let grad = block.backgroundGradient, grad.stops.count >= 2 {
                        let colors = grad.stops.map { resolveColor($0) }
                        let angle = Angle.degrees(Double(grad.angleDegrees - 90))
                        let dx = cos(angle.radians) * 0.5
                        let dy = sin(angle.radians) * 0.5
                        LinearGradient(
                            colors: colors,
                            startPoint: UnitPoint(x: 0.5 - dx, y: 0.5 - dy),
                            endPoint: UnitPoint(x: 0.5 + dx, y: 0.5 + dy)
                        )
                    } else if let bg = block.backgroundColor {
                        resolveColor(bg)
                    }

                    if let svgXML = block.backgroundSVGXML {
                        ReaderCSSSVGBackgroundView(
                            xml: svgXML,
                            tokens: currentTokens,
                            sizeMode: block.backgroundSize,
                            position: block.backgroundPosition,
                            capInsets: block.svgCapInsets
                        )
                    } else if let imageData = block.backgroundImageData {
                        ReaderCSSRasterBackgroundView(
                            data: imageData,
                            sizeMode: block.backgroundSize,
                            position: block.backgroundPosition
                        )
                    }
                }
                .clipShape(shape)
            }
            .overlay {
                if block.borders.hasAny {
                    if block.borders.isUniform && block.borders.top.isVisible {
                        let edge = block.borders.top
                        let strokeStyle = StrokeStyle(
                            lineWidth: edge.width,
                            lineCap: edge.style == .dotted ? .round : .butt,
                            dash: edge.style == .dashed ? [max(3, edge.width * 3.5), max(2.5, edge.width * 2.5)]
                                : edge.style == .dotted ? [0.5, max(2.5, edge.width * 2.2)]
                                : []
                        )
                        ZStack {
                            shape.strokeBorder(resolveColor(edge.color), style: strokeStyle)
                            if edge.style == .double {
                                shape
                                    .inset(by: max(2.2, edge.width + 1.4))
                                    .strokeBorder(resolveColor(edge.color).opacity(0.72), lineWidth: max(0.6, edge.width * 0.65))
                            }
                        }
                    } else {
                        let borders = block.borders
                        let topColor = resolveColor(borders.top.color)
                        let bottomColor = resolveColor(borders.bottom.color)
                        let leftColor = resolveColor(borders.left.color)
                        let rightColor = resolveColor(borders.right.color)
                        GeometryReader { geo in
                            Canvas { ctx, size in
                                func drawLine(_ p1: CGPoint, _ p2: CGPoint, normal: CGVector, edge: CSSBorderEdge, color: Color) {
                                    guard edge.isVisible else { return }
                                    var path = Path()
                                    path.move(to: p1); path.addLine(to: p2)
                                    let style = StrokeStyle(
                                        lineWidth: edge.width,
                                        lineCap: edge.style == .dotted ? .round : .butt,
                                        dash: edge.style == .dashed ? [max(3, edge.width * 3.5), max(2.5, edge.width * 2.5)]
                                            : edge.style == .dotted ? [0.5, max(2.5, edge.width * 2.2)]
                                            : []
                                    )
                                    ctx.stroke(path, with: .color(color), style: style)
                                    if edge.style == .double {
                                        let off = max(2.4, edge.width + 1.5)
                                        var p2Path = Path()
                                        p2Path.move(to: CGPoint(x: p1.x + normal.dx * off, y: p1.y + normal.dy * off))
                                        p2Path.addLine(to: CGPoint(x: p2.x + normal.dx * off, y: p2.y + normal.dy * off))
                                        ctx.stroke(p2Path, with: .color(color.opacity(0.68)), lineWidth: max(0.6, edge.width * 0.65))
                                    }
                                }
                                drawLine(CGPoint(x: 0, y: 0), CGPoint(x: size.width, y: 0), normal: CGVector(dx: 0, dy: 1), edge: borders.top, color: topColor)
                                drawLine(CGPoint(x: 0, y: size.height), CGPoint(x: size.width, y: size.height), normal: CGVector(dx: 0, dy: -1), edge: borders.bottom, color: bottomColor)
                                drawLine(CGPoint(x: 0, y: 0), CGPoint(x: 0, y: size.height), normal: CGVector(dx: 1, dy: 0), edge: borders.left, color: leftColor)
                                drawLine(CGPoint(x: size.width, y: 0), CGPoint(x: size.width, y: size.height), normal: CGVector(dx: -1, dy: 0), edge: borders.right, color: rightColor)
                            }
                            .frame(width: geo.size.width, height: geo.size.height)
                        }
                        .allowsHitTesting(false)
                    }
                }
            }
            .shadow(
                color: block.shadow.map { resolveColor($0.color) } ?? .clear,
                radius: block.shadow?.blur ?? 0,
                x: block.shadow?.offsetX ?? 0,
                y: block.shadow?.offsetY ?? 0
            )
            .opacity(Double(block.opacity ?? 1.0))
    }
}

extension View {
    func readerCSSBox(
        _ block: CSSStyleBlock,
        accent: UIColor,
        ink: UIColor,
        secondaryInk: UIColor,
        paper: UIColor
    ) -> some View {
        modifier(ReaderCSSBoxModifier(
            block: block,
            accent: accent,
            ink: ink,
            secondaryInk: secondaryInk,
            paper: paper
        ))
    }
}

// MARK: - Shared SwiftUI Views for CSS + SVG Chapter Title, Comment Bubble & God Comment

struct ReaderCSSChapterTitleView: View {
    let rawTitle: String
    let splitChapterNumber: Bool
    let titleBlock: CSSStyleBlock
    let kickerBlock: CSSStyleBlock
    let baseFont: UIFont
    let fallbackTitleSize: CGFloat
    let accent: UIColor
    let ink: UIColor
    let secondaryInk: UIColor
    let paper: UIColor
    var compact: Bool = false

    private var alignment: HorizontalAlignment {
        switch titleBlock.textAlignment ?? .left {
        case .center: return .center
        case .right: return .trailing
        default: return .leading
        }
    }

    private var frameAlignment: Alignment {
        switch titleBlock.textAlignment ?? .left {
        case .center: return .center
        case .right: return .trailing
        default: return .leading
        }
    }

    private var textAlignment: TextAlignment {
        switch titleBlock.textAlignment ?? .left {
        case .center: return .center
        case .right: return .trailing
        default: return .leading
        }
    }

    var body: some View {
        let shouldSplit = splitChapterNumber || titleBlock.prefersSplitHeading
        let split = shouldSplit
            ? ChapterTitleThemeConfig.splitHeading(rawTitle)
            : (kicker: nil as String?, mainTitle: rawTitle)
        let resolvedTitleUI = titleBlock.color?.resolveUIColor(accent: accent, ink: ink, secondaryInk: secondaryInk, paper: paper) ?? ink
        let titleColor = Color(uiColor: resolvedTitleUI.withAlphaComponent(titleBlock.opacity ?? 1.0))
        let kickerColor = Color(uiColor: (
            kickerBlock.color?.resolveUIColor(accent: accent, ink: ink, secondaryInk: secondaryInk, paper: paper) ?? resolvedTitleUI
        ).withAlphaComponent(kickerBlock.opacity ?? (titleBlock.prefersSplitHeading ? 1.0 : 0.66)))
        let kickerFrameAlignment: Alignment = {
            switch kickerBlock.textAlignment ?? titleBlock.textAlignment ?? .left {
            case .center: return .center
            case .right: return .trailing
            default: return .leading
            }
        }()
        let scale: CGFloat = compact ? 0.62 : 1.0
        let titleFont = titleBlock.resolvedFont(
            baseFont: baseFont,
            fallbackSize: fallbackTitleSize,
            fallbackWeight: .semibold
        )
        let scaledTitleFont = titleFont.withSize(max(11, titleFont.pointSize * scale))
        let kickerSize = max(9, kickerBlock.resolvedFontSize(baseFontSize: baseFont.pointSize, fallback: max(11, baseFont.pointSize * 0.76)) * scale)
        let kickerSwiftUIFont: Font = (kickerBlock.fontFamilyName != nil || kickerBlock.fontWeight != nil)
            ? Font(kickerBlock.resolvedFont(baseFont: baseFont, fallbackSize: kickerSize, fallbackWeight: kickerBlock.fontWeight ?? .medium).withSize(kickerSize))
            : .system(size: kickerSize, weight: .medium, design: .monospaced)

        let mainTitleRow = HStack(spacing: 0) {
            if let before = titleBlock.before.text, !before.isEmpty {
                let bc = titleBlock.before.color.map {
                    Color(uiColor: $0.resolveUIColor(accent: accent, ink: ink, secondaryInk: secondaryInk, paper: paper))
                } ?? titleColor
                Text(before)
                    .font(Font(scaledTitleFont))
                    .foregroundStyle(bc)
            }
            Text(split.mainTitle)
                .font(Font(scaledTitleFont))
                .tracking(titleBlock.letterSpacing ?? 0)
                .foregroundStyle(titleColor)
                .multilineTextAlignment(textAlignment)
                .lineLimit(compact ? 1 : nil)
            if let after = titleBlock.after.text, !after.isEmpty {
                let ac = titleBlock.after.color.map {
                    Color(uiColor: $0.resolveUIColor(accent: accent, ink: ink, secondaryInk: secondaryInk, paper: paper))
                } ?? titleColor
                Text(after)
                    .font(Font(scaledTitleFont))
                    .foregroundStyle(ac)
            }
        }
        .frame(maxWidth: .infinity, alignment: frameAlignment)

        if titleBlock.prefersSplitHeading {
            VStack(alignment: alignment, spacing: compact ? 2 : 5) {
                if let kicker = split.kicker {
                    Text((kickerBlock.before.text ?? "") + kicker + (kickerBlock.after.text ?? ""))
                        .font(kickerSwiftUIFont)
                        .tracking(kickerBlock.letterSpacing ?? 0)
                        .foregroundStyle(kickerColor)
                        .frame(maxWidth: .infinity, alignment: kickerFrameAlignment)
                }
                mainTitleRow
            }
            .readerCSSBox(titleBlock, accent: accent, ink: ink, secondaryInk: secondaryInk, paper: paper)
        } else {
            VStack(alignment: alignment, spacing: compact ? 2 : 5) {
                if let kicker = split.kicker {
                    Text((kickerBlock.before.text ?? "") + kicker + (kickerBlock.after.text ?? ""))
                        .font(kickerSwiftUIFont)
                        .tracking(kickerBlock.letterSpacing ?? 0)
                        .foregroundStyle(kickerColor)
                        .frame(maxWidth: .infinity, alignment: kickerFrameAlignment)
                }
                mainTitleRow
                    .readerCSSBox(titleBlock, accent: accent, ink: ink, secondaryInk: secondaryInk, paper: paper)
            }
        }
    }
}

struct ReaderCSSCommentBubbleView: View {
    let count: Int
    let block: CSSStyleBlock
    let baseFont: UIFont
    let accent: UIColor
    let ink: UIColor
    let secondaryInk: UIColor
    let paper: UIColor
    var compact: Bool = false

    var body: some View {
        let fg = Color(uiColor: (
            block.color?.resolveUIColor(accent: accent, ink: ink, secondaryInk: secondaryInk, paper: paper) ?? accent
        ).withAlphaComponent(block.opacity ?? 1.0))
        let rawSize = block.resolvedFontSize(baseFontSize: baseFont.pointSize, fallback: max(10, baseFont.pointSize * 0.68))
        let compactScale: CGFloat = compact ? 0.78 : 1.0
        let fontSize = max(6, rawSize * compactScale)
        let uiFont: UIFont = block.fontFamilyName != nil
            ? block.resolvedFont(baseFont: baseFont, fallbackSize: rawSize, fallbackWeight: block.fontWeight ?? .semibold)
            : UIFont.monospacedDigitSystemFont(ofSize: rawSize, weight: block.fontWeight ?? .semibold)
        let displayFont: Font = block.fontFamilyName != nil
            ? Font(block.resolvedFont(baseFont: baseFont, fallbackSize: fontSize, fallbackWeight: block.fontWeight ?? .semibold))
            : Font.system(size: fontSize, weight: .semibold, design: .monospaced)
        let label = (block.before.text ?? "") + "\(count)" + (block.after.text ?? "")

        let textAttrs: [NSAttributedString.Key: Any] = {
            var a: [NSAttributedString.Key: Any] = [.font: uiFont]
            if let kern = block.letterSpacing, abs(kern) > 0.01 { a[.kern] = kern }
            return a
        }()
        let measuredWidth = ceil((label as NSString).size(withAttributes: textAttrs).width)
        let metrics = block.resolvedCommentBubbleMetrics(
            textWidth: measuredWidth,
            ascent: uiFont.ascender,
            descent: -uiFont.descender
        )
        let boxBlock: CSSStyleBlock = {
            var copy = block
            copy.padding = CSSEdgeInsets()
            return copy
        }()

        Text(label)
            .font(displayFont)
            .tracking((block.letterSpacing ?? 0) * compactScale)
            .foregroundStyle(fg)
            .lineLimit(1)
            .fixedSize()
            .offset(
                x: metrics.textShiftX * compactScale,
                y: metrics.textShiftY * compactScale
            )
            .frame(
                width: metrics.width * compactScale,
                height: metrics.height * compactScale,
                alignment: .center
            )
            .readerCSSBox(boxBlock, accent: accent, ink: ink, secondaryInk: secondaryInk, paper: paper)
            .offset(y: -(block.baselineOffset ?? 0) * compactScale)
    }
}

struct ReaderCSSGodCommentCardView: View {
    let text: String
    let containerBlock: CSSStyleBlock
    let tagBlock: CSSStyleBlock
    let textBlock: CSSStyleBlock
    let baseFont: UIFont
    let accent: UIColor
    let ink: UIColor
    let secondaryInk: UIColor
    let paper: UIColor
    var compact: Bool = false
    var maxLines: Int = 0

    var body: some View {
        let tagColor = Color(uiColor: (
            tagBlock.color?.resolveUIColor(accent: accent, ink: ink, secondaryInk: secondaryInk, paper: paper) ?? accent
        ).withAlphaComponent(tagBlock.opacity ?? 1.0))
        let textColor = Color(uiColor: (
            textBlock.color?.resolveUIColor(accent: accent, ink: ink, secondaryInk: secondaryInk, paper: paper) ?? secondaryInk
        ).withAlphaComponent(textBlock.opacity ?? 1.0))
        let defaultAfter = tagBlock.hasBoxDecoration ? "" : "｜"
        let tagLabel = (tagBlock.before.text ?? "") + (tagBlock.contentOverride ?? "神评") + (tagBlock.after.text ?? defaultAfter)
        let tagSize = max(9.5, tagBlock.resolvedFontSize(baseFontSize: baseFont.pointSize, fallback: compact ? 10 : 12))
        let bodySize = max(10.5, textBlock.resolvedFontSize(baseFontSize: baseFont.pointSize, fallback: compact ? 11 : 13))

        HStack(alignment: .firstTextBaseline, spacing: tagBlock.hasBoxDecoration ? 6 : 2) {
            Text(tagLabel)
                .font(.system(size: tagSize, weight: .semibold))
                .foregroundStyle(tagColor)
                .readerCSSBox(tagBlock, accent: accent, ink: ink, secondaryInk: secondaryInk, paper: paper)

            Text(text)
                .font(Font(textBlock.resolvedFont(baseFont: baseFont, fallbackSize: bodySize, fallbackWeight: textBlock.fontWeight ?? .regular)))
                .tracking(textBlock.letterSpacing ?? 0)
                .foregroundStyle(textColor)
                .lineLimit(maxLines > 0 ? maxLines : nil)
                .multilineTextAlignment(.leading)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .readerCSSBox(containerBlock, accent: accent, ink: ink, secondaryInk: secondaryInk, paper: paper)
    }
}

// MARK: - Embedded Raster Data-URI Background Cache & View

final class ReaderCSSRasterImageCache: @unchecked Sendable {
    static let shared = ReaderCSSRasterImageCache()

    private let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 48
        c.totalCostLimit = 16 * 1024 * 1024
        nonisolated(unsafe) let cacheRef = c
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { _ in
            cacheRef.removeAllObjects()
        }
        return c
    }()

    /// Constant-time O(1) fingerprint sampling head, midpoint, and tail bytes so 50–200 KB embedded
    /// base64 PNG ornaments never scan full buffers on every card render.
    private nonisolated static func fastCacheKey(for data: Data) -> NSString {
        let count = data.count
        guard count > 0 else { return "0" }
        let digest: UInt64 = data.withUnsafeBytes { raw in
            var h: UInt64 = UInt64(count) &* 0x9E3779B97F4A7C15
            let span = min(8, count)
            for i in 0..<span {
                h = (h &<< 7) ^ (h &>> 3) ^ UInt64(raw[i])
            }
            let mid = count / 2
            let midEnd = min(count, mid + 8)
            for i in mid..<midEnd {
                h = (h &<< 7) ^ (h &>> 3) ^ UInt64(raw[i])
            }
            let tailStart = max(0, count - 8)
            for i in tailStart..<count {
                h = (h &<< 7) ^ (h &>> 3) ^ UInt64(raw[i])
            }
            return h
        }
        return "\(count)_\(String(digest, radix: 16))" as NSString
    }

    nonisolated func image(for data: Data) -> UIImage? {
        let key = Self.fastCacheKey(for: data)
        if let cached = cache.object(forKey: key) {
            return cached
        }
        // Downsample via ImageIO so oversized embedded CSS PNGs never decode 64MB bitmaps in RAM.
        let decoded: UIImage? = {
            let srcOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
            if let source = CGImageSourceCreateWithData(data as CFData, srcOpts as CFDictionary) {
                let thumbOpts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1024
                ]
                if let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary) {
                    return UIImage(cgImage: cg)
                }
            }
            return UIImage(data: data)
        }()
        guard let decoded else { return nil }
        let byteCost = decoded.cgImage.map { max(1, $0.bytesPerRow * $0.height) }
            ?? max(1, Int(decoded.size.width * decoded.scale * decoded.size.height * decoded.scale * 4))
        cache.setObject(decoded, forKey: key, cost: byteCost)
        return decoded
    }
}

struct ReaderCSSRasterBackgroundView: View {
    let data: Data
    let sizeMode: CSSBackgroundSize
    let position: CSSBackgroundPosition

    var body: some View {
        GeometryReader { geo in
            if geo.size.width > 1, geo.size.height > 1,
               let image = ReaderCSSRasterImageCache.shared.image(for: data) {
                let placement = ReaderSVGRenderer.shared.computePlacementRect(
                    svgSize: image.size,
                    in: CGRect(origin: .zero, size: geo.size),
                    sizeMode: sizeMode,
                    position: position
                )
                Image(uiImage: image)
                    .resizable()
                    .frame(width: placement.width, height: placement.height)
                    .position(x: placement.midX, y: placement.midY)
            }
        }
        .clipped()
        .allowsHitTesting(false)
    }
}
