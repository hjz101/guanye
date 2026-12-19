import CoreGraphics
import Foundation
import PDFKit
import SwiftUI
import UIKit

enum PDFSmartLayoutMode: String, CaseIterable, Identifiable, Sendable {
    case original
    case autoCropMargins
    case twoColumnGuided
    case reflowText

    var id: String { rawValue }

    var label: String {
        switch self {
        case .original: return "原版页面"
        case .autoCropMargins: return "智能切白边"
        case .twoColumnGuided: return "双栏论文切分"
        case .reflowText: return "流式文本重排"
        }
    }

    var systemImage: String {
        switch self {
        case .original: return "doc.richtext"
        case .autoCropMargins: return "crop"
        case .twoColumnGuided: return "rectangle.split.2x2"
        case .reflowText: return "text.alignleft"
        }
    }
}

/// Native PDFKit margin auto-cropper, 4-quadrant two-column splitter, and hard-wrap text reflower.
final class PDFSmartReflowEngine: @unchecked Sendable {
    enum TwoColumnQuadrant: Int, CaseIterable, Identifiable, Sendable {
        case topLeft = 0
        case bottomLeft = 1
        case topRight = 2
        case bottomRight = 3

        var id: Int { rawValue }

        var label: String {
            switch self {
            case .topLeft: return "左栏 · 上半"
            case .bottomLeft: return "左栏 · 下半"
            case .topRight: return "右栏 · 上半"
            case .bottomRight: return "右栏 · 下半"
            }
        }

        var next: TwoColumnQuadrant? {
            TwoColumnQuadrant(rawValue: rawValue + 1)
        }

        var previous: TwoColumnQuadrant? {
            TwoColumnQuadrant(rawValue: rawValue - 1)
        }
    }

    static let shared = PDFSmartReflowEngine()

    nonisolated static let safetyPaddingRatio: CGFloat = 0.03
    nonisolated static let whiteLuminanceThreshold: UInt8 = 242

    private let cropCache: NSCache<NSString, NSValue> = {
        let cache = NSCache<NSString, NSValue>()
        cache.countLimit = 80
        return cache
    }()

    /// Pure normalized `[0, 1]` bounding box detector over a grayscale luminance grid (y=0 top).
    nonisolated static func computeContentBoundingBox(
        width: Int,
        height: Int,
        luminanceAt: (Int, Int) -> UInt8
    ) -> CGRect {
        guard width > 4, height > 4 else { return CGRect(x: 0, y: 0, width: 1, height: 1) }

        var minX = width
        var maxX = -1
        var minY = height
        var maxY = -1

        for y in 0..<height {
            for x in 0..<width {
                if luminanceAt(x, y) < whiteLuminanceThreshold {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }

        // Blank or nearly-blank page guard: fall back to full page
        guard maxX > minX, maxY > minY else {
            return CGRect(x: 0, y: 0, width: 1, height: 1)
        }

        let normMinX = CGFloat(minX) / CGFloat(width)
        let normMaxX = CGFloat(maxX + 1) / CGFloat(width)
        let normMinY = CGFloat(minY) / CGFloat(height)
        let normMaxY = CGFloat(maxY + 1) / CGFloat(height)

        let rawW = normMaxX - normMinX
        let rawH = normMaxY - normMinY
        if rawW < 0.18 || rawH < 0.12 {
            return CGRect(x: 0, y: 0, width: 1, height: 1)
        }

        let paddedMinX = max(0, normMinX - safetyPaddingRatio)
        let paddedMaxX = min(1, normMaxX + safetyPaddingRatio)
        let paddedMinY = max(0, normMinY - safetyPaddingRatio)
        let paddedMaxY = min(1, normMaxY + safetyPaddingRatio)
        return CGRect(
            x: paddedMinX,
            y: paddedMinY,
            width: max(0.2, paddedMaxX - paddedMinX),
            height: max(0.2, paddedMaxY - paddedMinY)
        )
    }

    /// Finds the brightest vertical gutter inside `[38%, 62%]` of a page to split asymmetric two-column papers cleanly.
    nonisolated static func detectColumnSplitRatio(
        width: Int,
        height: Int,
        luminanceAt: (Int, Int) -> UInt8
    ) -> CGFloat {
        guard width >= 20, height >= 20 else { return 0.5 }
        let minX = Int(CGFloat(width) * 0.38)
        let maxX = Int(CGFloat(width) * 0.62)
        let minY = Int(CGFloat(height) * 0.12)
        let maxY = Int(CGFloat(height) * 0.88)
        guard minX < maxX, minY < maxY else { return 0.5 }

        var bestX = width / 2
        var bestInkCount = Int.max
        for x in minX...maxX {
            var ink = 0
            for y in stride(from: minY, to: maxY, by: 2) {
                if luminanceAt(x, y) < 235 {
                    ink += 1
                }
            }
            if ink < bestInkCount {
                bestInkCount = ink
                bestX = x
            }
        }
        let ratio = CGFloat(bestX) / CGFloat(width)
        return min(max(ratio, 0.38), 0.62)
    }

    /// Computes a zoomed quadrant rect inside `contentBounds` (UIKit top-left origin) with slight overlap.
    nonisolated static func quadrantRect(
        in contentBounds: CGRect,
        quadrant: TwoColumnQuadrant,
        overlapRatio: CGFloat = 0.04,
        splitXRatio: CGFloat = 0.5
    ) -> CGRect {
        let clampedSplit = min(max(splitXRatio, 0.38), 0.62)
        let splitW = contentBounds.width * clampedSplit
        let halfH = contentBounds.height * 0.5
        let overlapX = contentBounds.width * overlapRatio
        let overlapY = contentBounds.height * overlapRatio

        switch quadrant {
        case .topLeft:
            return CGRect(
                x: contentBounds.minX,
                y: contentBounds.minY,
                width: min(contentBounds.width, splitW + overlapX),
                height: min(contentBounds.height, halfH + overlapY)
            )
        case .bottomLeft:
            let y = max(contentBounds.minY, contentBounds.minY + halfH - overlapY)
            return CGRect(
                x: contentBounds.minX,
                y: y,
                width: min(contentBounds.width, splitW + overlapX),
                height: contentBounds.maxY - y
            )
        case .topRight:
            let x = max(contentBounds.minX, contentBounds.minX + splitW - overlapX)
            return CGRect(
                x: x,
                y: contentBounds.minY,
                width: contentBounds.maxX - x,
                height: min(contentBounds.height, halfH + overlapY)
            )
        case .bottomRight:
            let x = max(contentBounds.minX, contentBounds.minX + splitW - overlapX)
            let y = max(contentBounds.minY, contentBounds.minY + halfH - overlapY)
            return CGRect(
                x: x,
                y: y,
                width: contentBounds.maxX - x,
                height: contentBounds.maxY - y
            )
        }
    }

    /// Cleans hard line-wraps from PDFKit `page.string` into readable flowing paragraphs.
    nonisolated static func reflowExtractedText(_ raw: String) -> [String] {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let rawLines = normalized.components(separatedBy: "\n")

        var paragraphs: [String] = []
        var buffer = ""

        func flush() {
            let trimmed = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                paragraphs.append(trimmed)
            }
            buffer = ""
        }

        let sentenceEnders = CharacterSet(charactersIn: "。！？.!?;:：”’」』")

        for line in rawLines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                flush()
                continue
            }

            let isBulletOrHeading = trimmed.hasPrefix("- ")
                || trimmed.hasPrefix("• ")
                || trimmed.hasPrefix("· ")
                || trimmed.hasPrefix("第") && trimmed.count <= 22
                || (trimmed.first?.isNumber == true && (trimmed.contains(". ") || trimmed.contains("、")))
            if isBulletOrHeading && !buffer.isEmpty {
                flush()
            }

            if buffer.isEmpty {
                buffer = trimmed
            } else if buffer.hasSuffix("-") && trimmed.first?.isLetter == true {
                // De-hyphenate wrapped English words
                buffer.removeLast()
                buffer += trimmed
            } else {
                let needsSpace = buffer.last?.isASCII == true && trimmed.first?.isASCII == true
                buffer += (needsSpace ? " " : "") + trimmed
            }

            if isBulletOrHeading && trimmed.count <= 22 {
                flush()
            } else if let lastScalar = trimmed.unicodeScalars.last,
               sentenceEnders.contains(lastScalar),
               trimmed.count < 26 {
                flush()
            }
        }
        flush()
        return paragraphs
    }

    /// Detects and caches the normalized content bounding box for a `PDFPage` (UIKit top-left origin).
    func normalizedContentBounds(for page: PDFPage, cacheKey: String) -> CGRect {
        let nsKey = cacheKey as NSString
        if let cached = cropCache.object(forKey: nsKey) {
            return cached.cgRectValue
        }

        let mediaBox = page.bounds(for: .mediaBox)
        guard mediaBox.width > 10, mediaBox.height > 10 else {
            return CGRect(x: 0, y: 0, width: 1, height: 1)
        }

        let sampleWidth = 240
        let sampleHeight = max(60, min(360, Int((CGFloat(sampleWidth) * (mediaBox.height / mediaBox.width)).rounded())))
        let thumb = page.thumbnail(of: CGSize(width: sampleWidth, height: sampleHeight), for: .mediaBox)

        let rect: CGRect
        if let cgImage = thumb.cgImage {
            let w = cgImage.width
            let h = cgImage.height
            var pixels = [UInt8](repeating: 255, count: w * h)
            let colorSpace = CGColorSpaceCreateDeviceGray()
            if let ctx = CGContext(
                data: &pixels,
                width: w,
                height: h,
                bitsPerComponent: 8,
                bytesPerRow: w,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) {
                ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
                rect = Self.computeContentBoundingBox(width: w, height: h) { x, y in
                    pixels[y * w + x]
                }
            } else {
                rect = CGRect(x: 0, y: 0, width: 1, height: 1)
            }
        } else {
            rect = CGRect(x: 0, y: 0, width: 1, height: 1)
        }

        cropCache.setObject(NSValue(cgRect: rect), forKey: nsKey)
        return rect
    }

    /// Computes a PDF-coordinate `.cropBox` rect (bottom-left origin) from normalized bounds.
    func pdfCropBox(for page: PDFPage, cacheKey: String) -> CGRect {
        let media = page.bounds(for: .mediaBox)
        let norm = normalizedContentBounds(for: page, cacheKey: cacheKey)
        let x = media.minX + norm.minX * media.width
        let width = norm.width * media.width
        let height = norm.height * media.height
        // Flip Y from UIKit top-left to PDF bottom-left
        let y = media.minY + (1.0 - norm.maxY) * media.height
        return CGRect(x: x, y: y, width: width, height: height).intersection(media)
    }

    /// Renders a single cropped quadrant of a two-column PDF page at sharp Retina resolution.
    func renderQuadrantImage(
        for page: PDFPage,
        cacheKey: String,
        quadrant: TwoColumnQuadrant,
        targetWidth: CGFloat = 1100
    ) -> UIImage? {
        let media = page.bounds(for: .mediaBox)
        guard media.width > 10, media.height > 10 else { return nil }
        let fullSize = CGSize(width: targetWidth, height: targetWidth * (media.height / media.width))
        let fullImage = page.thumbnail(of: fullSize, for: .mediaBox)
        guard let cgImage = fullImage.cgImage else { return fullImage }

        let normContent = normalizedContentBounds(for: page, cacheKey: cacheKey)
        let splitRatio: CGFloat = {
            let w = cgImage.width
            let h = cgImage.height
            let sampleW = min(w, 240)
            let sampleH = min(h, 360)
            var pixels = [UInt8](repeating: 255, count: sampleW * sampleH)
            let cs = CGColorSpaceCreateDeviceGray()
            if let ctx = CGContext(
                data: &pixels,
                width: sampleW,
                height: sampleH,
                bitsPerComponent: 8,
                bytesPerRow: sampleW,
                space: cs,
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) {
                ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: sampleW, height: sampleH))
                let absRatio = Self.detectColumnSplitRatio(width: sampleW, height: sampleH) { x, y in
                    pixels[y * sampleW + x]
                }
                if normContent.width > 0.05 {
                    return (absRatio - normContent.minX) / normContent.width
                }
            }
            return 0.5
        }()
        let normQuad = Self.quadrantRect(in: normContent, quadrant: quadrant, splitXRatio: splitRatio)
        let cropPixelRect = CGRect(
            x: normQuad.minX * CGFloat(cgImage.width),
            y: normQuad.minY * CGFloat(cgImage.height),
            width: normQuad.width * CGFloat(cgImage.width),
            height: normQuad.height * CGFloat(cgImage.height)
        ).integral

        guard let cropped = cgImage.cropping(to: cropPixelRect) else { return fullImage }
        return UIImage(cgImage: cropped, scale: fullImage.scale, orientation: .up)
    }
}

private struct SendablePDFPageBox: @unchecked Sendable {
    let page: PDFPage
}

/// Self-contained smart layout stage for Two-Column Guided Split and Reflow Text modes.
struct PDFSmartOverlayCanvasView: View {
    let document: PDFDocument
    let bookID: UUID
    @Binding var pageIndex: Int
    @Binding var quadrant: PDFSmartReflowEngine.TwoColumnQuadrant
    let mode: PDFSmartLayoutMode
    let appearance: PDFContentAppearance
    let palette: AppSkinPalette
    let fontSize: Double
    let onToggleHUD: () -> Void

    @State private var renderedQuadrantImage: UIImage?
    @State private var reflowParagraphs: [String] = []

    var body: some View {
        Group {
            if mode == .twoColumnGuided {
                twoColumnStage
            } else {
                reflowTextStage
            }
        }
        .task(id: "\(pageIndex)-\(quadrant.rawValue)-\(mode.rawValue)") {
            guard let page = document.page(at: pageIndex) else { return }
            let pageBox = SendablePDFPageBox(page: page)
            let cacheKey = "\(bookID.uuidString)-p\(pageIndex)"
            let activeMode = mode
            let activeQuadrant = quadrant
            if activeMode == .twoColumnGuided {
                let img = await Task.detached(priority: .userInitiated) {
                    PDFSmartReflowEngine.shared.renderQuadrantImage(
                        for: pageBox.page,
                        cacheKey: cacheKey,
                        quadrant: activeQuadrant
                    )
                }.value
                if !Task.isCancelled {
                    renderedQuadrantImage = img
                }
            } else if activeMode == .reflowText {
                let paras = await Task.detached(priority: .userInitiated) {
                    PDFSmartReflowEngine.reflowExtractedText(pageBox.page.string ?? "")
                }.value
                if !Task.isCancelled {
                    reflowParagraphs = paras
                }
            }
        }
    }

    private var twoColumnStage: some View {
        ZStack {
            palette.canvasTop.ignoresSafeArea()
            if let img = renderedQuadrantImage {
                ScrollView([.vertical, .horizontal], showsIndicators: false) {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity)
                        .modifier(PDFContentStyle(appearance: appearance, palette: palette))
                        .padding(.top, 54)
                        .padding(.bottom, 96)
                }
                .contentShape(Rectangle())
                .onTapGesture { onToggleHUD() }
            } else {
                ProgressView().tint(palette.accent)
            }

            // Bottom quadrant stepper pill
            VStack {
                Spacer()
                HStack(spacing: 12) {
                    Button {
                        stepQuadrantBackward()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("上一栏")

                    Text("第 \(pageIndex + 1) 页 · \(quadrant.label)")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)

                    Button {
                        stepQuadrantForward()
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("下一栏")
                }
                .padding(.horizontal, 10)
                .liquidGlassSurface(palette, in: Capsule())
                .padding(.bottom, 64)
            }
        }
    }

    private var reflowTextStage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("流式重排 · 第 \(pageIndex + 1) / \(max(1, document.pageCount)) 页")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(palette.accent)
                    Spacer()
                }

                if reflowParagraphs.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "doc.viewfinder")
                            .font(.title2)
                            .foregroundStyle(palette.inkMuted)
                        Text("当前页未检测到可选中文字层（可能为扫描图片页），建议切换「智能切白边」或「双栏论文切分」阅读。")
                            .font(.subheadline)
                            .foregroundStyle(palette.inkSecondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(24)
                    .studyCard(palette, cornerRadius: 16)
                } else {
                    ForEach(Array(reflowParagraphs.enumerated()), id: \.offset) { _, para in
                        Text(para)
                            .font(.bookSerif(size: fontSize))
                            .foregroundStyle(palette.inkPrimary)
                            .lineSpacing(8)
                            .textSelection(.enabled)
                    }
                }

                HStack(spacing: 12) {
                    Button {
                        if pageIndex > 0 { pageIndex -= 1 }
                    } label: {
                        Label("上一页", systemImage: "chevron.left")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .studyCard(palette, cornerRadius: 14)
                    }
                    .buttonStyle(.plain)
                    .disabled(pageIndex <= 0)

                    Button {
                        if pageIndex + 1 < document.pageCount { pageIndex += 1 }
                    } label: {
                        Label("下一页", systemImage: "chevron.right")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.primaryButtonFg)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(palette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(pageIndex + 1 >= document.pageCount)
                }
                .padding(.top, 12)
            }
            .padding(.horizontal, 20)
            .padding(.top, 64)
            .padding(.bottom, 96)
        }
        .studyCanvas(palette)
        .onTapGesture { onToggleHUD() }
    }

    private func stepQuadrantForward() {
        if let next = quadrant.next {
            quadrant = next
        } else if pageIndex + 1 < document.pageCount {
            pageIndex += 1
            quadrant = .topLeft
        }
    }

    private func stepQuadrantBackward() {
        if let prev = quadrant.previous {
            quadrant = prev
        } else if pageIndex > 0 {
            pageIndex -= 1
            quadrant = .bottomRight
        }
    }
}
