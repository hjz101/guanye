import CoreGraphics
import UIKit

/// Pure-CoreGraphics manga panel detector for Guided View (智能分镜阅读).
/// Downscales a manga page into a lightweight luminance buffer, detects horizontal and vertical
/// uniform gutters, and returns normalized `[0, 1]` panel bounding rects ordered by reading direction.
enum MangaGuidedViewDetector {
    /// Detects panels in normalized coordinates (`origin` top-left, range `0...1`).
    /// Falls back cleanly to reading-order quadrants for full-bleed / borderless pages.
    nonisolated static func detectPanels(in image: UIImage, rightToLeft: Bool) -> [CGRect] {
        guard let cgImage = image.cgImage else {
            return fallbackQuadrants(rightToLeft: rightToLeft)
        }
        let targetWidth = 180
        let aspect = max(0.3, min(4.0, CGFloat(cgImage.height) / CGFloat(max(1, cgImage.width))))
        let targetHeight = max(80, min(480, Int((CGFloat(targetWidth) * aspect).rounded())))

        var pixels = [UInt8](repeating: 255, count: targetWidth * targetHeight)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: &pixels,
            width: targetWidth,
            height: targetHeight,
            bitsPerComponent: 8,
            bytesPerRow: targetWidth,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return fallbackQuadrants(rightToLeft: rightToLeft)
        }
        ctx.interpolationQuality = .low
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))

        // Sample border luminance to identify whether page gutters are light (classic manga) or dark.
        let bgLuma = estimateBorderLuminance(pixels: pixels, width: targetWidth, height: targetHeight)
        let tolerance: Int = 26

        // 1. Horizontal projection -> detect row bands separated by uniform gutters
        var rowIsGutter = [Bool](repeating: false, count: targetHeight)
        for y in 0..<targetHeight {
            var bgCount = 0
            let rowStart = y * targetWidth
            for x in 0..<targetWidth {
                if abs(Int(pixels[rowStart + x]) - bgLuma) <= tolerance {
                    bgCount += 1
                }
            }
            if Double(bgCount) / Double(targetWidth) >= 0.93 {
                rowIsGutter[y] = true
            }
        }

        let rowBands = extractContentSpans(isGutter: rowIsGutter, minSpan: max(12, targetHeight / 14))
        guard !rowBands.isEmpty else {
            return fallbackQuadrants(rightToLeft: rightToLeft)
        }

        // 2. Within each row band, vertical projection -> split columns
        var panels: [CGRect] = []
        let minColSpan = max(16, targetWidth / 7)
        for band in rowBands {
            var colIsGutter = [Bool](repeating: false, count: targetWidth)
            let bandHeight = max(1, band.upperBound - band.lowerBound)
            for x in 0..<targetWidth {
                var bgCount = 0
                for y in band {
                    if abs(Int(pixels[y * targetWidth + x]) - bgLuma) <= tolerance {
                        bgCount += 1
                    }
                }
                if Double(bgCount) / Double(bandHeight) >= 0.92 {
                    colIsGutter[x] = true
                }
            }

            var colBands = extractContentSpans(isGutter: colIsGutter, minSpan: minColSpan)
            if colBands.isEmpty {
                colBands = [0..<targetWidth]
            }
            if rightToLeft {
                colBands.reverse()
            }

            for col in colBands {
                let normRect = CGRect(
                    x: CGFloat(col.lowerBound) / CGFloat(targetWidth),
                    y: CGFloat(band.lowerBound) / CGFloat(targetHeight),
                    width: CGFloat(col.upperBound - col.lowerBound) / CGFloat(targetWidth),
                    height: CGFloat(band.upperBound - band.lowerBound) / CGFloat(targetHeight)
                )
                if normRect.width >= 0.14 && normRect.height >= 0.08 {
                    panels.append(normRect)
                }
            }
        }

        if panels.count < 2 {
            return fallbackQuadrants(rightToLeft: rightToLeft)
        }
        return Array(panels.prefix(12))
    }

    private nonisolated static func estimateBorderLuminance(pixels: [UInt8], width: Int, height: Int) -> Int {
        var sum = 0
        var count = 0
        for x in 0..<width {
            sum += Int(pixels[x])
            sum += Int(pixels[(height - 1) * width + x])
            count += 2
        }
        for y in 0..<height {
            sum += Int(pixels[y * width])
            sum += Int(pixels[y * width + (width - 1)])
            count += 2
        }
        return count > 0 ? sum / count : 250
    }

    private nonisolated static func extractContentSpans(isGutter: [Bool], minSpan: Int) -> [Range<Int>] {
        var spans: [Range<Int>] = []
        var start: Int? = nil
        for i in 0..<isGutter.count {
            if !isGutter[i] {
                if start == nil { start = i }
            } else if let s = start {
                if i - s >= minSpan {
                    spans.append(s..<i)
                }
                start = nil
            }
        }
        if let s = start, isGutter.count - s >= minSpan {
            spans.append(s..<isGutter.count)
        }
        return spans
    }

    private nonisolated static func fallbackQuadrants(rightToLeft: Bool) -> [CGRect] {
        let topLeft = CGRect(x: 0.0, y: 0.0, width: 0.54, height: 0.52)
        let topRight = CGRect(x: 0.46, y: 0.0, width: 0.54, height: 0.52)
        let bottomLeft = CGRect(x: 0.0, y: 0.48, width: 0.54, height: 0.52)
        let bottomRight = CGRect(x: 0.46, y: 0.48, width: 0.54, height: 0.52)
        return rightToLeft
            ? [topRight, topLeft, bottomRight, bottomLeft]
            : [topLeft, topRight, bottomLeft, bottomRight]
    }
}
