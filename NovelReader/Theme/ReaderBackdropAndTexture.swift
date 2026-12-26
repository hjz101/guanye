import SwiftUI
import UIKit

// MARK: - Procedural Paper Texture Tile Renderer (Zero Bundled Assets, 120Hz Safe)

final class PaperTextureRenderer: @unchecked Sendable {
    static let shared = PaperTextureRenderer()

    private let tileCache = NSCache<NSString, UIImage>()

    private init() {
        tileCache.countLimit = 16
        tileCache.totalCostLimit = 8 * 1024 * 1024
        _ = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.tileCache.removeAllObjects()
        }
    }

    private static func decodedByteCost(of image: UIImage) -> Int {
        if let cg = image.cgImage {
            return max(1, cg.bytesPerRow * cg.height)
        }
        let scale = max(1, image.scale)
        return max(1, Int(image.size.width * scale * image.size.height * scale * 4))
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

        tileCache.setObject(image, forKey: key, cost: Self.decodedByteCost(of: image))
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
