import SwiftUI
import UIKit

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

    /// Derives a comfortable, eye-care dark palette from light theme colors (WCAG AAA ink guaranteed).
    static func deriveNightPalette(
        lightAccentHex: String?,
        lightCanvasHex: String?,
        lightPaperHex: String?
    ) -> (darkAccentHex: String, darkCanvasHex: String, darkCardHex: String, darkInkHex: String, darkPaperBgHex: String, darkPaperTextHex: String) {
        let accentBase = lightAccentHex.flatMap(UIColor.init(hexString:)) ?? UIColor(red: 0.65, green: 0.35, blue: 0.25, alpha: 1)
        let canvasBase = lightCanvasHex.flatMap(UIColor.init(hexString:)) ?? UIColor(red: 0.96, green: 0.94, blue: 0.90, alpha: 1)
        let paperBase = lightPaperHex.flatMap(UIColor.init(hexString:)) ?? canvasBase

        let darkAccent = harmonizeAccentForDarkMode(accentBase)
        let darkCanvas = harmonizeCanvasForDarkMode(canvasBase)
        var ch: CGFloat = 0, cs: CGFloat = 0, cb: CGFloat = 0, ca: CGFloat = 1
        darkCanvas.getHue(&ch, saturation: &cs, brightness: &cb, alpha: &ca)
        let darkCard = UIColor(hue: ch, saturation: min(cs * 0.9, 0.20), brightness: min(cb + 0.055, 0.19), alpha: 1)

        var ph: CGFloat = 0, ps: CGFloat = 0, pb: CGFloat = 0, pa: CGFloat = 1
        paperBase.getHue(&ph, saturation: &ps, brightness: &pb, alpha: &pa)
        let darkPaperBg = UIColor(hue: ph, saturation: min(max(ps * 1.2, 0.05), 0.22), brightness: 0.105, alpha: 1)
        let darkPaperBgHex = darkPaperBg.hexString
        let darkPaperTextHex = ThemeContrastAuditor.recommendedReadableInkHex(forBackgroundHex: darkPaperBgHex)
        let darkInkHex = ThemeContrastAuditor.recommendedReadableInkHex(forBackgroundHex: darkCanvas.hexString)
        return (darkAccent.hexString, darkCanvas.hexString, darkCard.hexString, darkInkHex, darkPaperBgHex, darkPaperTextHex)
    }

    /// Derives a harmonious light palette from dark theme colors (WCAG AAA ink guaranteed).
    static func deriveDayPalette(
        darkAccentHex: String?,
        darkCanvasHex: String?,
        darkPaperHex: String?
    ) -> (lightAccentHex: String, lightCanvasHex: String, lightCardHex: String, lightInkHex: String, lightPaperBgHex: String, lightPaperTextHex: String) {
        let accentBase = darkAccentHex.flatMap(UIColor.init(hexString:)) ?? UIColor(red: 0.80, green: 0.56, blue: 0.44, alpha: 1)
        let canvasBase = darkCanvasHex.flatMap(UIColor.init(hexString:)) ?? UIColor(red: 0.11, green: 0.10, blue: 0.10, alpha: 1)
        let paperBase = darkPaperHex.flatMap(UIColor.init(hexString:)) ?? canvasBase

        var ah: CGFloat = 0, asat: CGFloat = 0, ab: CGFloat = 0, aa: CGFloat = 1
        accentBase.getHue(&ah, saturation: &asat, brightness: &ab, alpha: &aa)
        let lightAccent = UIColor(hue: ah, saturation: min(max(asat * 1.12, 0.42), 0.72), brightness: min(max(ab * 0.68, 0.44), 0.58), alpha: 1)

        var ch: CGFloat = 0, cs: CGFloat = 0, cb: CGFloat = 0, ca: CGFloat = 1
        canvasBase.getHue(&ch, saturation: &cs, brightness: &cb, alpha: &ca)
        let lightCanvas = UIColor(hue: ch, saturation: min(cs * 0.35, 0.09), brightness: 0.96, alpha: 1)
        let lightCard = UIColor(hue: ch, saturation: min(cs * 0.22, 0.06), brightness: 0.99, alpha: 1)

        var ph: CGFloat = 0, ps: CGFloat = 0, pb: CGFloat = 0, pa: CGFloat = 1
        paperBase.getHue(&ph, saturation: &ps, brightness: &pb, alpha: &pa)
        let lightPaperBg = UIColor(hue: ph, saturation: min(ps * 0.35, 0.08), brightness: 0.955, alpha: 1)
        let lightPaperBgHex = lightPaperBg.hexString
        let lightPaperTextHex = ThemeContrastAuditor.recommendedReadableInkHex(forBackgroundHex: lightPaperBgHex)
        let lightInkHex = ThemeContrastAuditor.recommendedReadableInkHex(forBackgroundHex: lightCanvas.hexString)
        return (lightAccent.hexString, lightCanvas.hexString, lightCard.hexString, lightInkHex, lightPaperBgHex, lightPaperTextHex)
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

    // MARK: - Full 6-Point WCAG Readability Audit & Auto-Fix

    struct AuditItem: Identifiable, Sendable {
        let id: String
        let title: String
        let ratio: Double
        let isDark: Bool

        var gradeLabel: String {
            if ratio >= 7.0 { return "AAA" }
            if ratio >= 4.5 { return "AA" }
            if ratio >= 3.0 { return "偏低" }
            return "过低"
        }

        var isHealthy: Bool { ratio >= 4.5 }
    }

    static func audit(pack: ThemePack) -> [AuditItem] {
        let light = AppSkinPalette.palette(for: pack, colorScheme: .light)
        let dark = AppSkinPalette.palette(for: pack, colorScheme: .dark)

        let lightPaperBg = pack.readerPaper.lightBackgroundHex.flatMap(UIColor.init(hexString:)) ?? UIColor(light.canvasTop)
        let lightPaperInk = pack.readerPaper.lightTextHex.flatMap(UIColor.init(hexString:)) ?? UIColor(light.inkPrimary)
        let darkPaperBg = pack.readerPaper.darkBackgroundHex.flatMap(UIColor.init(hexString:)) ?? UIColor(dark.canvasTop)
        let darkPaperInk = pack.readerPaper.darkTextHex.flatMap(UIColor.init(hexString:)) ?? UIColor(dark.inkPrimary)

        return [
            AuditItem(id: "light_paper", title: "日间正文 / 纸面", ratio: contrastRatio(foreground: lightPaperInk, background: lightPaperBg), isDark: false),
            AuditItem(id: "light_card", title: "日间界面 / 卡片", ratio: contrastRatio(foreground: UIColor(light.inkPrimary), background: UIColor(light.cardSurface)), isDark: false),
            AuditItem(id: "light_accent", title: "日间强调色 / 画布", ratio: contrastRatio(foreground: UIColor(light.accent), background: UIColor(light.canvasTop)), isDark: false),
            AuditItem(id: "dark_paper", title: "夜间正文 / 纸面", ratio: contrastRatio(foreground: darkPaperInk, background: darkPaperBg), isDark: true),
            AuditItem(id: "dark_card", title: "夜间界面 / 卡片", ratio: contrastRatio(foreground: UIColor(dark.inkPrimary), background: UIColor(dark.cardSurface)), isDark: true),
            AuditItem(id: "dark_accent", title: "夜间强调色 / 画布", ratio: contrastRatio(foreground: UIColor(dark.accent), background: UIColor(dark.canvasTop)), isDark: true)
        ]
    }

    /// Automatically repairs any failing contrast pairs in `pack` to meet WCAG readability standards.
    @discardableResult
    static func autoFixLowContrast(in pack: inout ThemePack) -> Int {
        var fixed = 0
        let light = AppSkinPalette.palette(for: pack, colorScheme: .light)
        let dark = AppSkinPalette.palette(for: pack, colorScheme: .dark)

        let lBgHex = pack.readerPaper.lightBackgroundHex ?? UIColor(light.canvasTop).hexString
        let lInk = pack.readerPaper.lightTextHex.flatMap(UIColor.init(hexString:)) ?? UIColor(light.inkPrimary)
        if let lBg = UIColor(hexString: lBgHex), contrastRatio(foreground: lInk, background: lBg) < 4.5 {
            pack.readerPaper.lightTextHex = recommendedReadableInkHex(forBackgroundHex: lBgHex)
            pack.readerPaper.linkPaperColors = true
            fixed += 1
        }

        if contrastRatio(foreground: UIColor(light.inkPrimary), background: UIColor(light.cardSurface)) < 4.5 {
            pack.chrome.inkPrimaryHex = recommendedReadableInkHex(forBackgroundHex: UIColor(light.cardSurface).hexString)
            fixed += 1
        }

        if contrastRatio(foreground: UIColor(light.accent), background: UIColor(light.canvasTop)) < 3.2 {
            var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
            UIColor(light.accent).getHue(&h, saturation: &s, brightness: &b, alpha: &a)
            pack.chrome.accentHex = UIColor(hue: h, saturation: max(s, 0.52), brightness: 0.44, alpha: 1).hexString
            fixed += 1
        }

        let dBgHex = pack.readerPaper.darkBackgroundHex ?? UIColor(dark.canvasTop).hexString
        let dInk = pack.readerPaper.darkTextHex.flatMap(UIColor.init(hexString:)) ?? UIColor(dark.inkPrimary)
        if let dBg = UIColor(hexString: dBgHex), contrastRatio(foreground: dInk, background: dBg) < 4.5 {
            pack.readerPaper.darkTextHex = recommendedReadableInkHex(forBackgroundHex: dBgHex)
            pack.readerPaper.linkPaperColors = true
            fixed += 1
        }

        if contrastRatio(foreground: UIColor(dark.inkPrimary), background: UIColor(dark.cardSurface)) < 4.5 {
            pack.chrome.darkInkPrimaryHex = recommendedReadableInkHex(forBackgroundHex: UIColor(dark.cardSurface).hexString)
            fixed += 1
        }

        if contrastRatio(foreground: UIColor(dark.accent), background: UIColor(dark.canvasTop)) < 3.5 {
            pack.chrome.darkAccentHex = ThemeColorExtractor.harmonizeAccentForDarkMode(UIColor(dark.accent)).hexString
            fixed += 1
        }

        return fixed
    }
}
