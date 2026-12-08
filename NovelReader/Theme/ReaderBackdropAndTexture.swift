import SwiftUI
import UIKit

// MARK: - Procedural Paper Texture Tile Renderer (Zero Bundled Assets, 120Hz Safe)

final class PaperTextureRenderer: @unchecked Sendable {
    static let shared = PaperTextureRenderer()

    private let tileCache = NSCache<NSString, UIImage>()

    private init() {
        tileCache.countLimit = 16
    }

    /// Returns a cached seamless 256×256 transparent procedural paper texture tile.
    func tileImage(for texture: ReaderPaperTexture, isDark: Bool) -> UIImage? {
        guard texture != .none else { return nil }
        let key = "\(texture.rawValue)_\(isDark ? "d" : "l")" as NSString
        if let cached = tileCache.object(forKey: key) {
            return cached
        }

        let size = CGSize(width: 256, height: 256)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2.0
        format.opaque = false

        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { ctx in
            let cg = ctx.cgContext
            var rng = SeededGenerator(seed: texture.deterministicSeed)

            let darkInk = isDark
                ? UIColor(white: 1.0, alpha: 1.0)
                : UIColor(red: 0.34, green: 0.25, blue: 0.16, alpha: 1.0)
            let warmHighlight = isDark
                ? UIColor(red: 0.95, green: 0.88, blue: 0.76, alpha: 1.0)
                : UIColor(white: 1.0, alpha: 1.0)

            switch texture {
            case .none:
                break

            case .xuanPaper:
                // Fine organic cotton/mulberry fibers + soft paper tooth
                for _ in 0..<420 {
                    let x = rng.nextUnit() * size.width
                    let y = rng.nextUnit() * size.height
                    let len = 3 + rng.nextUnit() * 11
                    let angle = rng.nextUnit() * .pi * 2
                    let alpha = (isDark ? 0.045 : 0.055) + rng.nextUnit() * 0.035
                    cg.setStrokeColor(darkInk.withAlphaComponent(alpha).cgColor)
                    cg.setLineWidth(0.55)
                    cg.move(to: CGPoint(x: x, y: y))
                    cg.addLine(to: CGPoint(x: x + cos(angle) * len, y: y + sin(angle) * len))
                    cg.strokePath()
                }
                for _ in 0..<260 {
                    let x = rng.nextUnit() * size.width
                    let y = rng.nextUnit() * size.height
                    let r = 0.6 + rng.nextUnit() * 1.4
                    let alpha = isDark ? 0.03 : 0.05
                    cg.setFillColor(warmHighlight.withAlphaComponent(alpha).cgColor)
                    cg.fillEllipse(in: CGRect(x: x, y: y, width: r, height: r))
                }

            case .kraft:
                // Heavier raw wood-pulp speckles + short horizontal grain
                for _ in 0..<520 {
                    let x = rng.nextUnit() * size.width
                    let y = rng.nextUnit() * size.height
                    let w = 0.8 + rng.nextUnit() * 2.2
                    let h = 0.6 + rng.nextUnit() * 1.3
                    let alpha = (isDark ? 0.05 : 0.07) + rng.nextUnit() * 0.05
                    cg.setFillColor(darkInk.withAlphaComponent(alpha).cgColor)
                    cg.fill(CGRect(x: x, y: y, width: w, height: h))
                }
                for _ in 0..<140 {
                    let x = rng.nextUnit() * size.width
                    let y = rng.nextUnit() * size.height
                    let len = 8 + rng.nextUnit() * 18
                    let alpha = isDark ? 0.04 : 0.06
                    cg.setStrokeColor(darkInk.withAlphaComponent(alpha).cgColor)
                    cg.setLineWidth(0.7)
                    cg.move(to: CGPoint(x: x, y: y))
                    cg.addLine(to: CGPoint(x: x + len, y: y + (rng.nextUnit() - 0.5) * 2.5))
                    cg.strokePath()
                }

            case .parchment:
                // Soft cloudy antique mottling + delicate mineral flecks
                for _ in 0..<38 {
                    let x = rng.nextUnit() * size.width
                    let y = rng.nextUnit() * size.height
                    let d = 24 + rng.nextUnit() * 54
                    let isLightPatch = rng.nextUnit() > 0.5
                    let baseColor = isLightPatch ? warmHighlight : darkInk
                    let alpha = isDark ? 0.024 : 0.032
                    cg.setFillColor(baseColor.withAlphaComponent(alpha).cgColor)
                    cg.fillEllipse(in: CGRect(x: x - d * 0.5, y: y - d * 0.5, width: d, height: d))
                }
                for _ in 0..<300 {
                    let x = rng.nextUnit() * size.width
                    let y = rng.nextUnit() * size.height
                    let r = 0.7 + rng.nextUnit() * 1.1
                    cg.setFillColor(darkInk.withAlphaComponent(isDark ? 0.04 : 0.055).cgColor)
                    cg.fillEllipse(in: CGRect(x: x, y: y, width: r, height: r))
                }

            case .gridJournal:
                // Crisp stationery 32pt square grid with subtle dot intersections
                let step: CGFloat = 32
                cg.setStrokeColor(darkInk.withAlphaComponent(isDark ? 0.075 : 0.085).cgColor)
                cg.setLineWidth(0.5)
                var pos: CGFloat = 0
                while pos < size.width {
                    cg.move(to: CGPoint(x: pos, y: 0))
                    cg.addLine(to: CGPoint(x: pos, y: size.height))
                    cg.move(to: CGPoint(x: 0, y: pos))
                    cg.addLine(to: CGPoint(x: size.width, y: pos))
                    pos += step
                }
                cg.strokePath()

                cg.setFillColor(darkInk.withAlphaComponent(isDark ? 0.14 : 0.16).cgColor)
                var gx: CGFloat = 0
                while gx < size.width {
                    var gy: CGFloat = 0
                    while gy < size.height {
                        cg.fillEllipse(in: CGRect(x: gx - 0.9, y: gy - 0.9, width: 1.8, height: 1.8))
                        gy += step
                    }
                    gx += step
                }
            }
        }

        tileCache.setObject(image, forKey: key)
        return image
    }

    /// Draws the tiled procedural paper texture onto a CoreGraphics context (used by `CoreTextPageView`).
    func drawTexture(
        _ texture: ReaderPaperTexture,
        intensity: Double,
        isDark: Bool,
        in rect: CGRect,
        context: CGContext
    ) {
        guard texture != .none,
              let tile = tileImage(for: texture, isDark: isDark) else { return }
        let alpha = CGFloat(min(max(intensity, 0.1), 1.0))
        context.saveGState()
        context.clip(to: rect)
        context.setAlpha(alpha)
        tile.drawAsPattern(in: rect)
        context.restoreGState()
    }
}

private struct SeededGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = seed == 0 ? 0x9E3779B97F4A7C15 : seed
    }

    mutating func nextUnit() -> CGFloat {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        let val = Double((state >> 33) & 0x7FFFFFFF) / Double(0x7FFFFFFF)
        return CGFloat(val)
    }
}

/// Reusable SwiftUI tiled procedural paper texture overlay.
struct ProceduralPaperTextureView: View {
    let texture: ReaderPaperTexture
    let intensity: Double
    let isDark: Bool

    var body: some View {
        if texture != .none,
           let tile = PaperTextureRenderer.shared.tileImage(for: texture, isDark: isDark) {
            Image(uiImage: tile)
                .resizable(resizingMode: .tile)
                .opacity(min(max(intensity, 0.1), 1.0))
                .allowsHitTesting(false)
        }
    }
}

// MARK: - Built-in Zero-Asset Vector Reader Backdrops & Classical Page Frames

enum ReaderBackdropArtworkRenderer {
    /// Draws subtle, low-interference study artwork directly into a CoreGraphics context (120Hz safe).
    static func draw(
        _ artwork: ReaderBackdropArtwork,
        accent: UIColor,
        ink: UIColor,
        isDark: Bool,
        in rect: CGRect,
        context ctx: CGContext
    ) {
        guard artwork != .none, rect.width > 40, rect.height > 40 else { return }
        ctx.saveGState()
        ctx.clip(to: rect)
        let alphaScale: CGFloat = isDark ? 0.14 : 0.11

        switch artwork {
        case .none:
            break

        case .inkBamboo:
            // Delicate minimalist bamboo stalk & leaves hugging the bottom-right margin
            let stalkColor = ink.withAlphaComponent(alphaScale * 1.15)
            ctx.setStrokeColor(stalkColor.cgColor)
            ctx.setLineCap(.round)
            let baseX = rect.maxX - rect.width * 0.11
            var y = rect.maxY + 10
            let segH = rect.height * 0.16
            for seg in 0..<5 {
                let nextY = y - segH
                let xShift = CGFloat(seg) * -3.5
                ctx.setLineWidth(max(1.8, 3.6 - CGFloat(seg) * 0.35))
                ctx.move(to: CGPoint(x: baseX + xShift, y: y))
                ctx.addLine(to: CGPoint(x: baseX + xShift - 3, y: nextY + 3))
                ctx.strokePath()
                // Node tick
                ctx.setLineWidth(1.4)
                ctx.move(to: CGPoint(x: baseX + xShift - 6, y: nextY + 2))
                ctx.addLine(to: CGPoint(x: baseX + xShift + 1, y: nextY + 3))
                ctx.strokePath()
                // Slender leaves fanning left
                if seg >= 1 {
                    let leafColor = ink.withAlphaComponent(alphaScale * 0.95)
                    ctx.setFillColor(leafColor.cgColor)
                    for angle: CGFloat in [-0.55, -0.25, 0.12] {
                        ctx.saveGState()
                        ctx.translateBy(x: baseX + xShift - 4, y: nextY + 5)
                        ctx.rotate(by: angle)
                        let leaf = UIBezierPath()
                        leaf.move(to: .zero)
                        leaf.addQuadCurve(to: CGPoint(x: -44, y: 8), controlPoint: CGPoint(x: -22, y: -6))
                        leaf.addQuadCurve(to: .zero, controlPoint: CGPoint(x: -20, y: 6))
                        leaf.close()
                        ctx.addPath(leaf.cgPath)
                        ctx.fillPath()
                        ctx.restoreGState()
                    }
                }
                y = nextY
            }

        case .mistyMountains:
            // Layered misty ink-wash silhouettes along bottom 20% of the page
            let layers: [(heightRatio: CGFloat, alpha: CGFloat, phase: CGFloat, color: UIColor)] = [
                (0.18, alphaScale * 0.55, 0.2, accent),
                (0.13, alphaScale * 0.78, 1.4, ink),
                (0.08, alphaScale * 1.05, 2.7, ink)
            ]
            for layer in layers {
                let path = UIBezierPath()
                let baseY = rect.maxY - rect.height * layer.heightRatio
                path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.minX, y: baseY))
                let steps = 28
                for s in 0...steps {
                    let t = CGFloat(s) / CGFloat(steps)
                    let x = rect.minX + rect.width * t
                    let ridge = sin(t * .pi * 2.4 + layer.phase) * (rect.height * 0.028)
                        + cos(t * .pi * 5.2 + layer.phase * 1.7) * (rect.height * 0.012)
                    path.addLine(to: CGPoint(x: x, y: baseY + ridge))
                }
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                path.close()
                ctx.setFillColor(layer.color.withAlphaComponent(layer.alpha).cgColor)
                ctx.addPath(path.cgPath)
                ctx.fillPath()
            }

        case .plumBlossom:
            // Minimalist ink plum branch entering from top-right corner with soft cinnabar/accent petals
            ctx.setStrokeColor(ink.withAlphaComponent(alphaScale * 1.1).cgColor)
            ctx.setLineCap(.round)
            ctx.setLineWidth(2.2)
            let branch = UIBezierPath()
            branch.move(to: CGPoint(x: rect.maxX + 6, y: rect.minY + rect.height * 0.09))
            branch.addQuadCurve(
                to: CGPoint(x: rect.maxX - rect.width * 0.34, y: rect.minY + rect.height * 0.20),
                controlPoint: CGPoint(x: rect.maxX - rect.width * 0.16, y: rect.minY + rect.height * 0.11)
            )
            ctx.addPath(branch.cgPath)
            ctx.strokePath()

            let twig = UIBezierPath()
            twig.move(to: CGPoint(x: rect.maxX - rect.width * 0.14, y: rect.minY + rect.height * 0.13))
            twig.addQuadCurve(
                to: CGPoint(x: rect.maxX - rect.width * 0.24, y: rect.minY + rect.height * 0.07),
                controlPoint: CGPoint(x: rect.maxX - rect.width * 0.18, y: rect.minY + rect.height * 0.09)
            )
            ctx.setLineWidth(1.3)
            ctx.addPath(twig.cgPath)
            ctx.strokePath()

            let blossoms: [(CGFloat, CGFloat, CGFloat)] = [
                (0.11, 0.115, 5.5),
                (0.21, 0.155, 6.5),
                (0.31, 0.195, 4.8),
                (0.23, 0.075, 4.4)
            ]
            ctx.setFillColor(accent.withAlphaComponent(isDark ? 0.24 : 0.18).cgColor)
            for (rx, ry, radius) in blossoms {
                let cx = rect.maxX - rect.width * rx
                let cy = rect.minY + rect.height * ry
                for p in 0..<5 {
                    let ang = CGFloat(p) * (.pi * 2 / 5)
                    let px = cx + cos(ang) * radius * 0.72
                    let py = cy + sin(ang) * radius * 0.72
                    ctx.fillEllipse(in: CGRect(x: px - radius * 0.48, y: py - radius * 0.48, width: radius * 0.96, height: radius * 0.96))
                }
            }

        case .nightStardust:
            // Deterministic fine starfield + subtle crescent arc in upper-right margin
            var rng = SeededGenerator(seed: 0x57A8D057)
            for _ in 0..<42 {
                let x = rect.minX + rng.nextUnit() * rect.width
                let y = rect.minY + rng.nextUnit() * rect.height
                let r = 0.7 + rng.nextUnit() * 1.4
                let a = (isDark ? 0.22 : 0.14) * (0.4 + rng.nextUnit() * 0.6)
                ctx.setFillColor((rng.nextUnit() > 0.75 ? accent : ink).withAlphaComponent(a).cgColor)
                ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
            }
            // Subtle crescent moon ring
            let moonCenter = CGPoint(x: rect.maxX - 38, y: rect.minY + 62)
            ctx.setStrokeColor(accent.withAlphaComponent(isDark ? 0.22 : 0.16).cgColor)
            ctx.setLineWidth(1.2)
            ctx.addArc(center: moonCenter, radius: 13, startAngle: 0.4, endAngle: .pi * 1.75, clockwise: false)
            ctx.strokePath()

        case .classicDoubleFrame:
            // Traditional Chinese woodblock book double-line border (`四周双边` with fish-tail corner ticks)
            let outerInsetX: CGFloat = 10
            let outerInsetY: CGFloat = 34
            let outer = rect.insetBy(dx: outerInsetX, dy: outerInsetY)
            let inner = outer.insetBy(dx: 3.5, dy: 3.5)
            guard inner.width > 20, inner.height > 20 else { break }

            ctx.setStrokeColor(ink.withAlphaComponent(isDark ? 0.24 : 0.22).cgColor)
            ctx.setLineWidth(1.5)
            ctx.stroke(outer)

            ctx.setStrokeColor(ink.withAlphaComponent(isDark ? 0.14 : 0.13).cgColor)
            ctx.setLineWidth(0.7)
            ctx.stroke(inner)

            // Corner accent brackets
            ctx.setStrokeColor(accent.withAlphaComponent(isDark ? 0.36 : 0.30).cgColor)
            ctx.setLineWidth(1.6)
            let tick: CGFloat = 10
            let corners: [(CGPoint, CGFloat, CGFloat)] = [
                (CGPoint(x: outer.minX, y: outer.minY), 1, 1),
                (CGPoint(x: outer.maxX, y: outer.minY), -1, 1),
                (CGPoint(x: outer.minX, y: outer.maxY), 1, -1),
                (CGPoint(x: outer.maxX, y: outer.maxY), -1, -1)
            ]
            for (pt, dx, dy) in corners {
                ctx.move(to: CGPoint(x: pt.x, y: pt.y + dy * tick))
                ctx.addLine(to: pt)
                ctx.addLine(to: CGPoint(x: pt.x + dx * tick, y: pt.y))
            }
            ctx.strokePath()
        }

        ctx.restoreGState()
    }
}

/// SwiftUI wrapper for `ReaderBackdropArtworkRenderer` (used by vertical scroll reader & ThemeEditor preview).
struct ReaderBackdropArtworkView: View {
    let artwork: ReaderBackdropArtwork
    let accentColor: Color
    let inkColor: Color
    let isDark: Bool

    var body: some View {
        if artwork != .none {
            Canvas { graphicsContext, size in
                let rect = CGRect(origin: .zero, size: size)
                graphicsContext.withCGContext { cg in
                    ReaderBackdropArtworkRenderer.draw(
                        artwork,
                        accent: UIColor(accentColor),
                        ink: UIColor(inkColor),
                        isDark: isDark,
                        in: rect,
                        context: cg
                    )
                }
            }
            .allowsHitTesting(false)
        }
    }
}
