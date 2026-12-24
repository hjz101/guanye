import CoreGraphics
import Foundation
import SwiftDraw
import SwiftUI
import UIKit

/// Safe, thread-safe, 120Hz-cached vector renderer powered by `SwiftDraw` (pure CoreGraphics, zero WebView).
/// Resolves CSS theme variables (`currentColor`, `var(--accent)`, `var(--ink)`, `var(--ink-secondary)`, `var(--paper)`)
/// before compiling the SVG, and caches both compiled `SVG` command trees and rasterized Retina `UIImage` bitmaps.
final class ReaderSVGRenderer: @unchecked Sendable {
    static let shared = ReaderSVGRenderer()

    static let maxSVGByteLength = 32_768

    private final class SVGBox: NSObject {
        let svg: SVG
        init(_ svg: SVG) { self.svg = svg }
    }

    private let svgCache = NSCache<NSString, SVGBox>()
    private let imageCache = NSCache<NSString, UIImage>()
    private var memoryWarningToken: NSObjectProtocol?

    private init() {
        svgCache.countLimit = 96
        imageCache.countLimit = 96
        imageCache.totalCostLimit = 24 * 1024 * 1024
        memoryWarningToken = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.imageCache.removeAllObjects()
            self?.svgCache.removeAllObjects()
        }
    }

    struct ColorTokens: Equatable, Hashable, Sendable {
        let currentColorHex: String
        let accentHex: String
        let inkHex: String
        let secondaryInkHex: String
        let paperHex: String
    }

    /// Extracts raw `<svg ...>...</svg>` XML from a CSS `url(...)` payload (supports `data:image/svg+xml;utf8,...`,
    /// percent-encoded `data:image/svg+xml,...`, `data:image/svg+xml;base64,...`, or raw `<svg...>` strings).
    static func extractSVGXML(from rawValue: String) -> String? {
        var trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.lowercased().hasPrefix("url("), trimmed.hasSuffix(")") {
            trimmed = String(trimmed.dropFirst(4).dropLast(1))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if (trimmed.hasPrefix("\"") && trimmed.hasSuffix("\"")) ||
           (trimmed.hasPrefix("'") && trimmed.hasSuffix("'")) {
            trimmed = String(trimmed.dropFirst().dropLast())
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let xml: String
        let lower = trimmed.lowercased()
        if lower.hasPrefix("data:image/svg+xml") {
            guard let commaIdx = trimmed.firstIndex(of: ",") else { return nil }
            let meta = trimmed[..<commaIdx].lowercased()
            let payload = String(trimmed[trimmed.index(after: commaIdx)...])
            if meta.contains(";base64") {
                guard let decoded = Data(base64Encoded: payload, options: .ignoreUnknownCharacters),
                      let str = String(data: decoded, encoding: .utf8) else {
                    return nil
                }
                xml = str
            } else {
                xml = payload.removingPercentEncoding ?? payload
            }
        } else if lower.contains("<svg") {
            xml = trimmed
        } else {
            return nil
        }

        let cleaned = xml.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.utf8.count <= maxSVGByteLength,
              cleaned.lowercased().contains("<svg") else {
            return nil
        }

        // Security boundary: reject scripts, foreignObject, javascript: URLs, and external network hrefs
        // (while allowing standard W3C SVG/XLink XML namespace declarations).
        let lowered = cleaned.lowercased()
        let withoutStdNamespaces = lowered
            .replacingOccurrences(of: "http://www.w3.org/2000/svg", with: "")
            .replacingOccurrences(of: "http://www.w3.org/1999/xlink", with: "")
        if lowered.contains("<script") ||
           lowered.contains("<foreignobject") ||
           lowered.contains("javascript:") ||
           withoutStdNamespaces.contains("http://") ||
           withoutStdNamespaces.contains("https://") {
            return nil
        }
        return cleaned
    }

    /// Compiles an SVG string with CSS color tokens substituted. Thread-safe and cached.
    func compiledSVG(xml: String, tokens: ColorTokens) -> SVG? {
        guard xml.utf8.count <= Self.maxSVGByteLength else { return nil }
        let cacheKey = "\(xml.hashValue)|\(xml.utf8.count)|\(tokens.currentColorHex)|\(tokens.accentHex)|\(tokens.inkHex)|\(tokens.secondaryInkHex)|\(tokens.paperHex)" as NSString
        if let cached = svgCache.object(forKey: cacheKey) {
            return cached.svg
        }

        let resolvedXML = substituteTokens(in: xml, tokens: tokens)
        guard let data = resolvedXML.data(using: .utf8),
              let svg = SVG(data: data),
              svg.size.width > 0, svg.size.height > 0 else {
            return nil
        }
        svgCache.setObject(SVGBox(svg), forKey: cacheKey)
        return svg
    }

    /// Renders a cached Retina `UIImage` for SwiftUI views & previews.
    func rasterize(
        xml: String,
        size: CGSize,
        tokens: ColorTokens,
        capInsets: CSSEdgeInsets? = nil,
        scale: CGFloat = 3.0
    ) -> UIImage? {
        guard size.width.isFinite, size.height.isFinite else { return nil }
        let safeScale = min(max(scale, 1.0), 3.0)
        // Bound dimensions in physical pixels (<= 1024px) so @3x renders never spike 100+ MB per bitmap.
        let maxPoints = max(1, Int(floor(1024.0 / safeScale)))
        let w = min(max(1, Int(ceil(size.width))), maxPoints)
        let h = min(max(1, Int(ceil(size.height))), maxPoints)
        let capKey = capInsets.map { "\($0.top),\($0.left),\($0.bottom),\($0.right)" } ?? "none"
        let key = "img|\(xml.hashValue)|\(w)x\(h)@\(Int(safeScale))|\(capKey)|\(tokens.currentColorHex)|\(tokens.accentHex)|\(tokens.inkHex)|\(tokens.paperHex)|\(tokens.secondaryInkHex)" as NSString
        if let cached = imageCache.object(forKey: key) {
            return cached
        }
        guard let svg = compiledSVG(xml: xml, tokens: tokens) else { return nil }
        let targetSize = CGSize(width: CGFloat(w), height: CGFloat(h))
        let format = UIGraphicsImageRendererFormat()
        format.scale = safeScale
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        let img = renderer.image { ctx in
            let rect = CGRect(origin: .zero, size: targetSize)
            if let capInsets, capInsets.hasAnyPositive {
                ctx.draw(
                    svg,
                    in: rect,
                    capInsets: (
                        top: min(capInsets.top, svg.size.height * 0.45),
                        left: min(capInsets.left, svg.size.width * 0.45),
                        bottom: min(capInsets.bottom, svg.size.height * 0.45),
                        right: min(capInsets.right, svg.size.width * 0.45)
                    ),
                    byTiling: false
                )
            } else {
                ctx.draw(svg, in: rect)
            }
        }
        let byteCost = img.cgImage.map { max(1, $0.bytesPerRow * $0.height) }
            ?? max(1, Int(img.size.width * img.scale * img.size.height * img.scale * 4))
        imageCache.setObject(img, forKey: key, cost: byteCost)
        return img
    }

    /// Draws an SVG directly into a CoreText (Y-up flipped) `CGContext`, honoring CSS `background-size`,
    /// `background-position`, `background-repeat`, and optional 9-slice `capInsets`.
    func drawInCoreTextContext(
        _ ctx: CGContext,
        xml: String,
        boxRect: CGRect,
        tokens: ColorTokens,
        sizeMode: CSSBackgroundSize,
        position: CSSBackgroundPosition,
        repeatMode: CSSBackgroundRepeat,
        capInsets: CSSEdgeInsets?
    ) {
        guard boxRect.width > 1, boxRect.height > 1,
              let svg = compiledSVG(xml: xml, tokens: tokens) else { return }

        let targetRect = computePlacementRect(
            svgSize: svg.size,
            in: boxRect,
            sizeMode: sizeMode,
            position: position
        )
        guard targetRect.width > 0.5, targetRect.height > 0.5 else { return }

        ctx.saveGState()
        // Clip to the container box when tiling or covering.
        ctx.clip(to: boxRect)

        // CoreText uses Y-up coordinates, while SwiftDraw/SVG uses Y-down.
        // Flip around the boxRect vertical span so `top` stays visual top and `bottom` stays visual bottom.
        ctx.translateBy(x: boxRect.minX, y: boxRect.maxY)
        ctx.scaleBy(x: 1, y: -1)

        let localRect = CGRect(
            x: targetRect.minX - boxRect.minX,
            y: targetRect.minY - boxRect.minY,
            width: targetRect.width,
            height: targetRect.height
        )

        if let capInsets, capInsets.hasAnyPositive {
            ctx.draw(
                svg,
                in: localRect,
                capInsets: (
                    top: min(capInsets.top, svg.size.height * 0.45),
                    left: min(capInsets.left, svg.size.width * 0.45),
                    bottom: min(capInsets.bottom, svg.size.height * 0.45),
                    right: min(capInsets.right, svg.size.width * 0.45)
                ),
                byTiling: repeatMode != .noRepeat
            )
        } else if repeatMode != .noRepeat {
            ctx.draw(svg, in: localRect, byTiling: true)
        } else {
            ctx.draw(svg, in: localRect)
        }
        ctx.restoreGState()
    }

    /// Computes Y-down visual placement rect (relative to `boxRect.origin`) for SVG placement.
    func computePlacementRect(
        svgSize: CGSize,
        in boxRect: CGRect,
        sizeMode: CSSBackgroundSize,
        position: CSSBackgroundPosition
    ) -> CGRect {
        let aspect = svgSize.width / max(0.001, svgSize.height)
        let drawSize: CGSize
        switch sizeMode {
        case .stretch:
            drawSize = boxRect.size
        case .contain:
            let scale = min(boxRect.width / svgSize.width, boxRect.height / svgSize.height)
            drawSize = CGSize(width: svgSize.width * scale, height: svgSize.height * scale)
        case .cover:
            let scale = max(boxRect.width / svgSize.width, boxRect.height / svgSize.height)
            drawSize = CGSize(width: svgSize.width * scale, height: svgSize.height * scale)
        case .auto:
            drawSize = svgSize
        case .explicit(let w, let h):
            let resolvedW: CGFloat
            let resolvedH: CGFloat
            switch (w, h) {
            case (.some(let widthVal), .some(let heightVal)):
                resolvedW = widthVal.resolve(relativeTo: boxRect.width)
                resolvedH = heightVal.resolve(relativeTo: boxRect.height)
            case (.some(let widthVal), .none):
                resolvedW = widthVal.resolve(relativeTo: boxRect.width)
                resolvedH = resolvedW / aspect
            case (.none, .some(let heightVal)):
                resolvedH = heightVal.resolve(relativeTo: boxRect.height)
                resolvedW = resolvedH * aspect
            case (.none, .none):
                resolvedW = svgSize.width
                resolvedH = svgSize.height
            }
            drawSize = CGSize(width: max(1, resolvedW), height: max(1, resolvedH))
        }

        let x = boxRect.minX + (position.offsetX ?? ((boxRect.width - drawSize.width) * position.horizontalFraction))
        let y = boxRect.minY + (position.offsetY ?? ((boxRect.height - drawSize.height) * position.verticalFraction))
        return CGRect(origin: CGPoint(x: x, y: y), size: drawSize)
    }

    private func substituteTokens(in xml: String, tokens: ColorTokens) -> String {
        var out = xml
        out = out.replacingOccurrences(of: "currentColor", with: tokens.currentColorHex, options: .caseInsensitive)
        out = out.replacingOccurrences(of: "var(--accent)", with: tokens.accentHex, options: .caseInsensitive)
        out = out.replacingOccurrences(of: "var(--ink-secondary)", with: tokens.secondaryInkHex, options: .caseInsensitive)
        out = out.replacingOccurrences(of: "var(--ink)", with: tokens.inkHex, options: .caseInsensitive)
        out = out.replacingOccurrences(of: "var(--paper)", with: tokens.paperHex, options: .caseInsensitive)
        return out
    }
}

/// SwiftUI view rendering a CSS `background-image: url("data:image/svg+xml,...")` layer cleanly in SwiftUI containers.
struct ReaderCSSSVGBackgroundView: View {
    let xml: String
    let tokens: ReaderSVGRenderer.ColorTokens
    let sizeMode: CSSBackgroundSize
    let position: CSSBackgroundPosition
    let capInsets: CSSEdgeInsets?

    var body: some View {
        GeometryReader { geo in
            if geo.size.width > 1, geo.size.height > 1,
               let svg = ReaderSVGRenderer.shared.compiledSVG(xml: xml, tokens: tokens) {
                let placement = ReaderSVGRenderer.shared.computePlacementRect(
                    svgSize: svg.size,
                    in: CGRect(origin: .zero, size: geo.size),
                    sizeMode: sizeMode,
                    position: position
                )
                if let img = ReaderSVGRenderer.shared.rasterize(
                    xml: xml,
                    size: placement.size,
                    tokens: tokens,
                    capInsets: capInsets
                ) {
                    Image(uiImage: img)
                        .resizable()
                        .frame(width: placement.width, height: placement.height)
                        .position(x: placement.midX, y: placement.midY)
                }
            }
        }
        .clipped()
        .allowsHitTesting(false)
    }
}
