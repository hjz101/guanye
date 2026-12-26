import CoreText
import SwiftUI
import UIKit

/// Caches crisp rasterized theme CSS/SVG paragraph comment bubbles for true inline placement
/// inside SwiftUI `Text` paragraphs (eliminating the right-side column gap caused by `HStack`).
final class ReaderCSSCommentBubbleImageCache: @unchecked Sendable {
    static let shared = ReaderCSSCommentBubbleImageCache()

    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.countLimit = 180
        cache.totalCostLimit = 8 * 1024 * 1024
        _ = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.cache.removeAllObjects()
        }
    }

    private static func decodedByteCost(of image: UIImage) -> Int {
        if let cg = image.cgImage {
            return max(1, cg.bytesPerRow * cg.height)
        }
        let scale = max(1, image.scale)
        return max(1, Int(image.size.width * scale * image.size.height * scale * 4))
    }

    struct BubbleRenderResult {
        let image: UIImage
        let size: CGSize
        let baselineOffset: CGFloat
    }

    func bubbleImage(
        count: Int,
        block: CSSStyleBlock,
        baseFont: UIFont,
        accent: UIColor,
        ink: UIColor,
        secondaryInk: UIColor,
        paper: UIColor,
        scale: CGFloat = 3.0
    ) -> BubbleRenderResult {
        let fg = (
            block.color?.resolveUIColor(accent: accent, ink: ink, secondaryInk: secondaryInk, paper: paper) ?? accent
        ).withAlphaComponent(block.opacity ?? 1.0)
        let rawSize = block.resolvedFontSize(
            baseFontSize: baseFont.pointSize,
            fallback: max(10, baseFont.pointSize * 0.68)
        )
        let uiFont: UIFont = block.fontFamilyName != nil
            ? block.resolvedFont(baseFont: baseFont, fallbackSize: rawSize, fallbackWeight: block.fontWeight ?? .semibold)
            : UIFont.monospacedDigitSystemFont(ofSize: rawSize, weight: block.fontWeight ?? .semibold)
        let label = (block.before.text ?? "") + "\(count)" + (block.after.text ?? "")

        var textAttrs: [NSAttributedString.Key: Any] = [
            .font: uiFont,
            .foregroundColor: fg
        ]
        if let kern = block.letterSpacing, abs(kern) > 0.01 {
            textAttrs[.kern] = kern
        }
        let measured = (label as NSString).size(withAttributes: textAttrs)
        let metrics = block.resolvedCommentBubbleMetrics(
            textWidth: ceil(measured.width),
            ascent: uiFont.ascender,
            descent: -uiFont.descender
        )
        let size = CGSize(width: ceil(max(18, metrics.width)), height: ceil(max(16, metrics.height)))
        let bodyCenterOffset = (baseFont.ascender + baseFont.descender) * 0.5
        let baselineOffset = bodyCenterOffset - size.height * 0.5 + (block.baselineOffset ?? 0)

        let cacheKey = "\(count)|\(Int(size.width))x\(Int(size.height))|\(Int(rawSize * 10))|\(accent.hexString)|\(ink.hexString)|\(paper.hexString)|\(block.backgroundSVGXML?.hashValue ?? 0)|\(block.backgroundImageData?.hashValue ?? 0)|\(block.borders.hasAny)|\(label)" as NSString
        if let cached = cache.object(forKey: cacheKey) {
            return BubbleRenderResult(image: cached, size: size, baselineOffset: baselineOffset)
        }

        let boxBlock: CSSStyleBlock = {
            var copy = block
            copy.padding = CSSEdgeInsets()
            return copy
        }()

        let format = UIGraphicsImageRendererFormat()
        format.scale = max(2.0, scale)
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let rendered = renderer.image { uiCtx in
            let ctx = uiCtx.cgContext
            ctx.saveGState()
            ctx.translateBy(x: 0, y: size.height)
            ctx.scaleBy(x: 1, y: -1)
            ReaderCSSBoxRenderer.drawInCoreTextContext(
                ctx,
                block: boxBlock,
                rect: CGRect(origin: .zero, size: size),
                accent: accent,
                ink: ink,
                secondaryInk: secondaryInk,
                paper: paper
            )
            ctx.restoreGState()

            let textOrigin = CGPoint(
                x: (size.width - measured.width) * 0.5 + metrics.textShiftX,
                y: (size.height - measured.height) * 0.5 + metrics.textShiftY
            )
            (label as NSString).draw(at: textOrigin, withAttributes: textAttrs)
        }
        cache.setObject(rendered, forKey: cacheKey, cost: Self.decodedByteCost(of: rendered))
        return BubbleRenderResult(image: rendered, size: size, baselineOffset: baselineOffset)
    }
}

/// Pure CoreText geometry helper that computes the inline trailing bubble's hit-test rectangle
/// inside a full-width SwiftUI paragraph, ensuring at least a 44×44pt comfortable tap target.
enum VerticalInlineBubbleLayoutMath {
    static func bubbleHitRect(
        plainText: String,
        font: UIFont,
        containerSize: CGSize,
        bubbleSize: CGSize,
        separatorWidth: CGFloat = 5
    ) -> CGRect {
        guard containerSize.width > 20, containerSize.height > 10 else {
            return .zero
        }
        let paraStyle = NSMutableParagraphStyle()
        paraStyle.lineBreakMode = .byWordWrapping
        let attr = NSAttributedString(
            string: plainText,
            attributes: [.font: font, .paragraphStyle: paraStyle]
        )
        let framesetter = CTFramesetterCreateWithAttributedString(attr)
        let path = CGPath(rect: CGRect(x: 0, y: 0, width: containerSize.width, height: 100_000), transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)
        let lines = CTFrameGetLines(frame) as? [CTLine] ?? []

        let lastLineWidth: CGFloat = {
            guard let last = lines.last else { return 0 }
            return CGFloat(CTLineGetTypographicBounds(last, nil, nil, nil))
        }()

        let rawX: CGFloat
        if lastLineWidth + separatorWidth + bubbleSize.width <= containerSize.width + 2 {
            rawX = lastLineWidth + separatorWidth
        } else {
            rawX = 0
        }
        let rawY = max(0, containerSize.height - bubbleSize.height)
        let rawRect = CGRect(x: rawX, y: rawY, width: bubbleSize.width, height: bubbleSize.height)

        let minTap: CGFloat = 44
        let expandX = max(10, (minTap - rawRect.width) * 0.5)
        let expandY = max(8, (minTap - rawRect.height) * 0.5)
        return rawRect.insetBy(dx: -expandX, dy: -expandY)
    }
}

/// Full-width paragraph view that embeds the theme's paragraph comment bubble inline after the
/// final character so every line spans 100% of the reading width and aligns with chapter cards.
struct VerticalInlineBubbleParagraphView: View {
    private final class MeasuredSizeBox {
        var size: CGSize = .zero
    }

    let styledText: AttributedString
    let bodyFont: Font
    let baseUIFont: UIFont
    let lineSpacing: CGFloat
    let letterSpacing: CGFloat
    let textColor: Color
    let bubbleRender: ReaderCSSCommentBubbleImageCache.BubbleRenderResult?
    let onTapBubble: (() -> Void)?
    let onTapBody: () -> Void

    @State private var measuredSizeBox = MeasuredSizeBox()

    private var combinedText: Text {
        let base = Text(styledText)
        guard let bubbleRender else { return base }
        let attachment = Text(Image(uiImage: bubbleRender.image))
            .baselineOffset(bubbleRender.baselineOffset)
        return Text("\(base) \(attachment)")
    }

    private var baseTextView: some View {
        combinedText
            .font(bodyFont)
            .tracking(letterSpacing)
            .lineSpacing(lineSpacing)
            .foregroundStyle(textColor)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        Group {
            if bubbleRender != nil, onTapBubble != nil {
                baseTextView
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { newSize in
                        measuredSizeBox.size = newSize
                    }
            } else {
                baseTextView
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(coordinateSpace: .local) { location in
            if let bubbleRender, let onTapBubble {
                let hitRect = VerticalInlineBubbleLayoutMath.bubbleHitRect(
                    plainText: String(styledText.characters),
                    font: baseUIFont,
                    containerSize: measuredSizeBox.size,
                    bubbleSize: bubbleRender.size
                )
                if hitRect.contains(location) {
                    onTapBubble()
                    return
                }
            }
            onTapBody()
        }
    }
}
