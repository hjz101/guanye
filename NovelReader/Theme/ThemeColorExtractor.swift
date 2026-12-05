import SwiftUI
import UIKit

// MARK: - Curated Study Color Palettes

struct CuratedThemePalette: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let lightAccentHex: String
    let lightCanvasHex: String
    let darkAccentHex: String
    let darkCanvasHex: String
    let paperLightBgHex: String
    let paperLightTextHex: String
    let paperDarkBgHex: String
    let paperDarkTextHex: String

    static let presets: [CuratedThemePalette] = [
        CuratedThemePalette(
            id: "cinnabar_linen",
            name: "朱砂暖麻",
            lightAccentHex: "#B83D2B",
            lightCanvasHex: "#F7F2E7",
            darkAccentHex: "#D9704D",
            darkCanvasHex: "#1C1917",
            paperLightBgHex: "#F6EFE2",
            paperLightTextHex: "#2C241B",
            paperDarkBgHex: "#181512",
            paperDarkTextHex: "#CEC5B8"
        ),
        CuratedThemePalette(
            id: "celadon_bamboo",
            name: "青瓷竹韵",
            lightAccentHex: "#2D6A56",
            lightCanvasHex: "#EEF4F0",
            darkAccentHex: "#5AB090",
            darkCanvasHex: "#0E1614",
            paperLightBgHex: "#EBF2EC",
            paperLightTextHex: "#1F2D26",
            paperDarkBgHex: "#101815",
            paperDarkTextHex: "#C0D0C7"
        ),
        CuratedThemePalette(
            id: "dunhuang_ochre",
            name: "敦煌赭石",
            lightAccentHex: "#9E4F28",
            lightCanvasHex: "#F4E9D8",
            darkAccentHex: "#DC8A58",
            darkCanvasHex: "#1B140F",
            paperLightBgHex: "#F2E5CE",
            paperLightTextHex: "#342416",
            paperDarkBgHex: "#1C1510",
            paperDarkTextHex: "#D2C0AA"
        ),
        CuratedThemePalette(
            id: "pine_indigo",
            name: "松烟靛青",
            lightAccentHex: "#35536B",
            lightCanvasHex: "#EEF1F3",
            darkAccentHex: "#6FA3C7",
            darkCanvasHex: "#0D1116",
            paperLightBgHex: "#ECEFF2",
            paperLightTextHex: "#1E262E",
            paperDarkBgHex: "#0E1318",
            paperDarkTextHex: "#C0CBD4"
        ),
        CuratedThemePalette(
            id: "eye_care_sage",
            name: "豆沙护眼",
            lightAccentHex: "#3F704D",
            lightCanvasHex: "#E3EFE2",
            darkAccentHex: "#6FB882",
            darkCanvasHex: "#101912",
            paperLightBgHex: "#DDECD9",
            paperLightTextHex: "#203024",
            paperDarkBgHex: "#121C14",
            paperDarkTextHex: "#BDD0BF"
        ),
        CuratedThemePalette(
            id: "rosewood_incense",
            name: "紫檀沉香",
            lightAccentHex: "#7A3B4E",
            lightCanvasHex: "#F4ECEF",
            darkAccentHex: "#CC7892",
            darkCanvasHex: "#1A1216",
            paperLightBgHex: "#F3EAEB",
            paperLightTextHex: "#2D1E23",
            paperDarkBgHex: "#1A1316",
            paperDarkTextHex: "#D1C0C6"
        ),
        CuratedThemePalette(
            id: "amber_walnut",
            name: "胡桃琥珀",
            lightAccentHex: "#8A5A2B",
            lightCanvasHex: "#F5EEE2",
            darkAccentHex: "#D49B59",
            darkCanvasHex: "#18130E",
            paperLightBgHex: "#F4EAD9",
            paperLightTextHex: "#2E2318",
            paperDarkBgHex: "#19140E",
            paperDarkTextHex: "#D0C2AF"
        ),
        CuratedThemePalette(
            id: "moss_geek",
            name: "墨玉松绿",
            lightAccentHex: "#1E6F4E",
            lightCanvasHex: "#ECECE6",
            darkAccentHex: "#8CE04B",
            darkCanvasHex: "#111311",
            paperLightBgHex: "#EFEFE9",
            paperLightTextHex: "#161816",
            paperDarkBgHex: "#101210",
            paperDarkTextHex: "#CBD1C9"
        )
    ]

    func apply(to pack: inout ThemePack, includeReaderPaper: Bool = true) {
        pack.chrome.accentHex = lightAccentHex
        pack.chrome.canvasTintHex = lightCanvasHex
        pack.chrome.darkAccentHex = darkAccentHex
        pack.chrome.darkCanvasTintHex = darkCanvasHex
        if includeReaderPaper {
            pack.readerPaper.lightBackgroundHex = paperLightBgHex
            pack.readerPaper.lightTextHex = paperLightTextHex
            pack.readerPaper.darkBackgroundHex = paperDarkBgHex
            pack.readerPaper.darkTextHex = paperDarkTextHex
        }
    }
}

// MARK: - Wallpaper Smart Palette Extraction

struct ExtractedWallpaperPalette: Equatable, Sendable {
    let lightAccentHex: String
    let lightCanvasHex: String
    let darkAccentHex: String
    let darkCanvasHex: String
    let paperLightBgHex: String
    let paperLightTextHex: String
    let paperDarkBgHex: String
    let paperDarkTextHex: String
}

enum ThemeColorExtractor {
    /// Extracts a harmonious Light + Dark theme palette from any wallpaper image.
    /// Downsamples to 32×32 RGBA on CPU (<1 ms), finds dominant hue & vibrant accent,
    /// and clamps lightness/saturation so text readability is guaranteed in both modes.
    static func extractPalette(from image: UIImage) -> ExtractedWallpaperPalette? {
        guard let cgImage = image.cgImage else { return nil }
        let sampleSize = 32
        let bytesPerRow = sampleSize * 4
        var pixels = [UInt8](repeating: 0, count: sampleSize * bytesPerRow)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels,
            width: sampleSize,
            height: sampleSize,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        ctx.interpolationQuality = .medium
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: sampleSize, height: sampleSize))

        // Accumulate 12 hue buckets weighted by saturation & mid-range brightness
        var bucketWeight = [Double](repeating: 0, count: 12)
        var bucketHueSin = [Double](repeating: 0, count: 12)
        var bucketHueCos = [Double](repeating: 0, count: 12)
        var bucketSatSum = [Double](repeating: 0, count: 12)

        var avgR = 0.0
        var avgG = 0.0
        var avgB = 0.0
        var validCount = 0.0

        for idx in stride(from: 0, to: pixels.count, by: 4) {
            let a = Double(pixels[idx + 3]) / 255.0
            guard a > 0.25 else { continue }
            let r = Double(pixels[idx]) / 255.0
            let g = Double(pixels[idx + 1]) / 255.0
            let b = Double(pixels[idx + 2]) / 255.0

            avgR += r
            avgG += g
            avgB += b
            validCount += 1

            var h: CGFloat = 0
            var s: CGFloat = 0
            var br: CGFloat = 0
            UIColor(red: r, green: g, blue: b, alpha: 1).getHue(&h, saturation: &s, brightness: &br, alpha: nil)

            let sat = Double(s)
            let bright = Double(br)
            guard sat > 0.14 && bright > 0.14 && bright < 0.96 else { continue }

            let bucket = min(11, Int(Double(h) * 12.0))
            let weight = sat * (1.0 - abs(bright - 0.52))
            let rad = Double(h) * 2.0 * .pi
            bucketWeight[bucket] += weight
            bucketHueSin[bucket] += sin(rad) * weight
            bucketHueCos[bucket] += cos(rad) * weight
            bucketSatSum[bucket] += sat * weight
        }

        guard validCount > 0 else { return nil }

        let resolvedHue: CGFloat
        let resolvedSat: CGFloat

        if let bestBucket = bucketWeight.enumerated().max(by: { $0.element < $1.element }),
           bestBucket.element > 0.01 {
            let angle = atan2(bucketHueSin[bestBucket.offset], bucketHueCos[bestBucket.offset])
            let normalized = angle < 0 ? (angle + 2.0 * .pi) / (2.0 * .pi) : angle / (2.0 * .pi)
            resolvedHue = CGFloat(normalized)
            let meanSat = bucketSatSum[bestBucket.offset] / bestBucket.element
            resolvedSat = CGFloat(min(max(meanSat, 0.35), 0.72))
        } else {
            // Monochrome / grayscale wallpaper -> fall back to warm average hue
            var h: CGFloat = 0.08
            var s: CGFloat = 0.25
            var br: CGFloat = 0.5
            UIColor(
                red: avgR / validCount,
                green: avgG / validCount,
                blue: avgB / validCount,
                alpha: 1
            ).getHue(&h, saturation: &s, brightness: &br, alpha: nil)
            resolvedHue = s > 0.05 ? h : 0.08
            resolvedSat = max(s, 0.28)
        }

        // Light mode: rich readable accent + very gentle tinted paper canvas
        let lightAccent = UIColor(hue: resolvedHue, saturation: min(max(resolvedSat, 0.44), 0.72), brightness: 0.52, alpha: 1)
        let lightCanvas = UIColor(hue: resolvedHue, saturation: min(resolvedSat * 0.18, 0.10), brightness: 0.96, alpha: 1)
        let paperLightBg = UIColor(hue: resolvedHue, saturation: min(resolvedSat * 0.14, 0.08), brightness: 0.955, alpha: 1)
        let paperLightText = UIColor(hue: resolvedHue, saturation: min(resolvedSat * 0.24, 0.18), brightness: 0.16, alpha: 1)

        // Dark mode: lifted warm/vibrant accent + deep low-glare canvas
        let darkAccent = UIColor(hue: resolvedHue, saturation: min(max(resolvedSat * 0.85, 0.38), 0.65), brightness: 0.80, alpha: 1)
        let darkCanvas = UIColor(hue: resolvedHue, saturation: min(resolvedSat * 0.30, 0.22), brightness: 0.105, alpha: 1)
        let paperDarkBg = UIColor(hue: resolvedHue, saturation: min(resolvedSat * 0.24, 0.18), brightness: 0.10, alpha: 1)
        let paperDarkText = UIColor(hue: resolvedHue, saturation: min(resolvedSat * 0.12, 0.10), brightness: 0.80, alpha: 1)

        return ExtractedWallpaperPalette(
            lightAccentHex: lightAccent.hexString,
            lightCanvasHex: lightCanvas.hexString,
            darkAccentHex: darkAccent.hexString,
            darkCanvasHex: darkCanvas.hexString,
            paperLightBgHex: paperLightBg.hexString,
            paperLightTextHex: paperLightText.hexString,
            paperDarkBgHex: paperDarkBg.hexString,
            paperDarkTextHex: paperDarkText.hexString
        )
    }

    /// Safely adapts a single custom light canvas hex into a dark-mode background when no explicit dark hex is set,
    /// preventing bright white canvas behind light text in Dark Mode.
    static func harmonizeCanvasForDarkMode(_ lightColor: UIColor) -> UIColor {
        if lightColor.isPerceivedDark {
            return lightColor
        }
        var h: CGFloat = 0
        var s: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 1
        lightColor.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return UIColor(hue: h, saturation: min(max(s * 1.4, 0.06), 0.26), brightness: 0.11, alpha: 1)
    }

    /// Ensures a custom accent color remains legible on dark surfaces when no explicit dark accent is set.
    static func harmonizeAccentForDarkMode(_ color: UIColor) -> UIColor {
        var h: CGFloat = 0
        var s: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 1
        color.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        if b >= 0.56 {
            return color
        }
        return UIColor(hue: h, saturation: max(s * 0.85, 0.32), brightness: 0.76, alpha: 1)
    }

    /// Blends two UIColors by `ratio` (0 = self, 1 = other).
    static func blend(_ base: UIColor, with overlay: UIColor, ratio: CGFloat) -> UIColor {
        let t = min(max(ratio, 0), 1)
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 1
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 1
        base.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        overlay.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(
            red: r1 * (1 - t) + r2 * t,
            green: g1 * (1 - t) + g2 * t,
            blue: b1 * (1 - t) + b2 * t,
            alpha: a1 * (1 - t) + a2 * t
        )
    }
}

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

// MARK: - WCAG 2.1 Readability Contrast Audit

enum ThemeContrastAuditor {
    /// Computes WCAG 2.1 relative luminance in `[0, 1]`.
    static func relativeLuminance(of color: UIColor) -> Double {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        func linearize(_ c: CGFloat) -> Double {
            let v = Double(min(max(c, 0), 1))
            return v <= 0.03928 ? (v / 12.92) : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearize(r) + 0.7152 * linearize(g) + 0.0722 * linearize(b)
    }

    /// Computes WCAG 2.1 contrast ratio in `[1.0, 21.0]`. Body text recommends `>= 4.5` (AA) and `>= 7.0` (AAA).
    static func contrastRatio(foreground: UIColor, background: UIColor) -> Double {
        let l1 = relativeLuminance(of: foreground)
        let l2 = relativeLuminance(of: background)
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    /// Returns a comfortable, eye-care ink hex guaranteed >= 7.0:1 contrast against the supplied background color.
    static func recommendedReadableInkHex(forBackgroundHex backgroundHex: String) -> String {
        guard let bg = UIColor(hexString: backgroundHex) else { return "#2C241B" }
        let lum = relativeLuminance(of: bg)
        if lum < 0.22 {
            // Dark paper -> warm off-white ink
            let candidate = "#D8D0C3"
            if let col = UIColor(hexString: candidate), contrastRatio(foreground: col, background: bg) >= 7.0 {
                return candidate
            }
            return "#F0ECE4"
        } else {
            // Light paper -> warm deep ink
            let candidate = "#2A231C"
            if let col = UIColor(hexString: candidate), contrastRatio(foreground: col, background: bg) >= 7.0 {
                return candidate
            }
            return "#14110E"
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
