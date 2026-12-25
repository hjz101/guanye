import CoreText
import UIKit

enum ReaderPageBoundaryRole {
    case current
    case previousChapter
    case nextChapter
}

/// Thread-safe immutable wrapper around `NSAttributedString` for off-main-thread CoreText rasterization.
private final class SendableAttributedText: @unchecked Sendable {
    let value: NSAttributedString
    init(_ attributedText: NSAttributedString) {
        self.value = attributedText.copy() as! NSAttributedString
    }
}

struct RenderedPageColumn: @unchecked Sendable {
    let ctFrame: CTFrame
    let drawRect: CGRect
}

/// Pre-composited opaque page bitmap plus its exact `CTFrame` column geometry for hit-testing & tests.
final class RenderedPageEntry: @unchecked Sendable {
    let image: UIImage
    let columns: [RenderedPageColumn]
    let ctFrame: CTFrame
    let drawRect: CGRect
    let safeTop: CGFloat
    let visibleLength: Int

    init(
        image: UIImage,
        columns: [RenderedPageColumn],
        safeTop: CGFloat,
        visibleLength: Int
    ) {
        self.image = image
        self.columns = columns
        self.ctFrame = columns[0].ctFrame
        self.drawRect = columns[0].drawRect
        self.safeTop = safeTop
        self.visibleLength = visibleLength
    }
}

/// Pre-renders complete opaque reader pages (cached backdrop + CoreText + decorations) on a
/// serial background queue so page turns hit memory in <0.2ms with zero Main-Thread glyph rasterization
/// and zero GPU alpha-blending.
@MainActor
final class ReaderPageRenderCache {
    static let shared = ReaderPageRenderCache()

    private let cache = NSCache<NSString, RenderedPageEntry>()
    private var inFlightKeys: Set<String> = []
    private var prewarmWorkItem: DispatchWorkItem?
    private let renderQueue = DispatchQueue(label: "com.novelreader.page-prerender", qos: .userInitiated)
    private var memoryObservers: [NSObjectProtocol] = []

    private init() {
        cache.countLimit = 18
        cache.totalCostLimit = 144 * 1024 * 1024
        let memObs = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in
                ReaderPageRenderCache.shared.trimMemory()
            }
        }
        let bgObs = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in
                ReaderPageRenderCache.shared.trimMemory()
            }
        }
        memoryObservers = [memObs, bgObs]
    }

    func trimMemory() {
        prewarmWorkItem?.cancel()
        prewarmWorkItem = nil
        cache.removeAllObjects()
        ReaderPageBackdropCache.shared.trimMemory()
    }

    private static func bitmapCost(of image: UIImage) -> Int {
        if let cg = image.cgImage { return max(1, cg.bytesPerRow * cg.height) }
        return max(1, Int(image.size.width * image.scale) * Int(image.size.height * image.scale) * 4)
    }

    /// Order-independent signature of the persistent ink map (paragraph index + color), so a
    /// recolored highlight can never reuse a bitmap rendered with the previous color.
    static func paragraphHighlightsSignature(_ map: [Int: String]) -> String {
        map.keys.sorted().map { index in "\(index)=\(map[index] ?? "")" }.joined(separator: ",")
    }

    nonisolated static func effectiveHorizontalMargins(
        config: ReaderTypographyConfig,
        safeLeft: CGFloat,
        safeRight: CGFloat
    ) -> (left: CGFloat, right: CGFloat, extraLeft: CGFloat, extraRight: CGFloat) {
        let clampedLeft = max(0, safeLeft)
        let clampedRight = max(0, safeRight)
        let left = max(config.leftMargin, clampedLeft)
        let right = max(config.rightMargin, clampedRight)
        return (
            left: left,
            right: right,
            extraLeft: max(0, left - config.leftMargin),
            extraRight: max(0, right - config.rightMargin)
        )
    }

    /// Resolves consistent safe-area insets across host containers, prewarm tasks, and child page VCs.
    /// When SwiftUI `.ignoresSafeArea()` or a `.fullScreenCover` zoom transition temporarily reports zero
    /// `view.safeAreaInsets` on a mounted full-screen reader view, falls back to the window's overlapping
    /// safe-area insets so pagination never uses full-screen height while rendering subtracts safe areas.
    static func effectiveSafeAreaInsets(
        for view: UIView,
        fallback: UIEdgeInsets = .zero
    ) -> UIEdgeInsets {
        let sa = view.safeAreaInsets
        guard let window = view.window else {
            return UIEdgeInsets(
                top: sa.top > 0 ? sa.top : fallback.top,
                left: sa.left > 0 ? sa.left : fallback.left,
                bottom: sa.bottom > 0 ? sa.bottom : fallback.bottom,
                right: sa.right > 0 ? sa.right : fallback.right
            )
        }
        let winSafe = window.safeAreaInsets
        let isFullScreenCanvas = abs(view.bounds.width - window.bounds.width) <= 2
            && abs(view.bounds.height - window.bounds.height) <= 2
        let winTop: CGFloat
        let winLeft: CGFloat
        let winBottom: CGFloat
        let winRight: CGFloat
        if isFullScreenCanvas {
            winTop = winSafe.top
            winLeft = winSafe.left
            winBottom = winSafe.bottom
            winRight = winSafe.right
        } else {
            let frameInWindow = view.convert(view.bounds, to: window)
            winTop = max(0, winSafe.top - frameInWindow.minY)
            winLeft = max(0, winSafe.left - frameInWindow.minX)
            winBottom = max(0, winSafe.bottom - (window.bounds.height - frameInWindow.maxY))
            winRight = max(0, winSafe.right - (window.bounds.width - frameInWindow.maxX))
        }
        return UIEdgeInsets(
            top: max(sa.top, winTop),
            left: max(sa.left, winLeft),
            bottom: max(sa.bottom, winBottom),
            right: max(sa.right, winRight)
        )
    }

    nonisolated static func availableViewportSize(
        boundsSize: CGSize,
        safeAreaInsets: UIEdgeInsets,
        config: ReaderTypographyConfig
    ) -> CGSize {
        let margins = effectiveHorizontalMargins(
            config: config,
            safeLeft: safeAreaInsets.left,
            safeRight: safeAreaInsets.right
        )
        let width = max(40, boundsSize.width - margins.extraLeft - margins.extraRight)
        let height = max(80, boundsSize.height - max(0, safeAreaInsets.top) - max(0, safeAreaInsets.bottom))
        return CGSize(width: width, height: height)
    }

    static func cacheKey(
        renderToken: UUID?,
        pageIndex: Int,
        boundaryRole: ReaderPageBoundaryRole,
        size: CGSize,
        scale: CGFloat,
        safeTop: CGFloat,
        safeBottom: CGFloat,
        safeLeft: CGFloat = 0,
        safeRight: CGFloat = 0,
        highlightedParagraphIndex: Int?,
        paragraphHighlightsSignature: String,
        ttsSpokenParagraphIndex: Int?
    ) -> String? {
        guard let renderToken,
              highlightedParagraphIndex == nil else {
            return nil
        }
        let roleTag: Int
        switch boundaryRole {
        case .current: roleTag = 0
        case .previousChapter: roleTag = 1
        case .nextChapter: roleTag = 2
        }
        let ttsTag = ttsSpokenParagraphIndex.map(String.init) ?? ""
        return "\(renderToken.uuidString)|\(roleTag)|\(pageIndex)|\(Int(round(size.width)))x\(Int(round(size.height)))@\(Int(round(scale)))|\(Int(round(safeTop)))_\(Int(round(safeBottom)))_\(Int(round(safeLeft)))_\(Int(round(safeRight)))|h[\(paragraphHighlightsSignature)]|t[\(ttsTag)]"
    }

    func cachedEntry(forKey key: String) -> RenderedPageEntry? {
        cache.object(forKey: key as NSString)
    }

    func renderSynchronously(
        cacheKey: String?,
        attributedText: NSAttributedString,
        config: ReaderTypographyConfig,
        size: CGSize,
        scale: CGFloat,
        safeTop: CGFloat,
        safeBottom: CGFloat,
        safeLeft: CGFloat = 0,
        safeRight: CGFloat = 0,
        highlightedParagraphIndex: Int?,
        paragraphHighlights: [Int: String],
        ttsSpokenParagraphIndex: Int?
    ) -> RenderedPageEntry {
        if let cacheKey, let hit = cache.object(forKey: cacheKey as NSString) {
            return hit
        }
        let backdrop = ReaderPageBackdropCache.shared.backdropImage(
            for: config,
            size: size,
            scale: min(scale, 2.0)
        )
        let entry = Self.renderOpaquePage(
            backdropImage: backdrop,
            attributedText: attributedText,
            config: config,
            size: size,
            scale: scale,
            safeTop: safeTop,
            safeBottom: safeBottom,
            safeLeft: safeLeft,
            safeRight: safeRight,
            highlightedParagraphIndex: highlightedParagraphIndex,
            paragraphHighlights: paragraphHighlights,
            ttsSpokenParagraphIndex: ttsSpokenParagraphIndex
        )
        if let cacheKey {
            cache.setObject(entry, forKey: cacheKey as NSString, cost: Self.bitmapCost(of: entry.image))
        }
        return entry
    }

    /// Asynchronously rasterizes `[current+1, current-1, current+2, current+3]` off the Main Thread
    /// so subsequent taps and swipes never block Frame 1 on CoreText glyph drawing.
    func prewarmPages(
        around currentPage: Int,
        renderToken: UUID,
        fullAttributedText: NSAttributedString,
        slices: [PageSlice],
        config: ReaderTypographyConfig,
        size: CGSize,
        scale: CGFloat,
        safeTop: CGFloat,
        safeBottom: CGFloat,
        safeLeft: CGFloat = 0,
        safeRight: CGFloat = 0,
        paragraphHighlights: [Int: String]
    ) {
        guard size.width > 10, size.height > 10, !slices.isEmpty else { return }
        let candidateIndices = [currentPage + 1, currentPage - 1, currentPage + 2, currentPage + 3]
            .filter { slices.indices.contains($0) }
        guard !candidateIndices.isEmpty else { return }

        let highlightsSnapshot = paragraphHighlights
        let highlightsSignature = Self.paragraphHighlightsSignature(highlightsSnapshot)

        var immediateTargets: [(idx: Int, key: String)] = []
        var deferredTargets: [(idx: Int, key: String)] = []
        immediateTargets.reserveCapacity(2)
        deferredTargets.reserveCapacity(2)
        for idx in candidateIndices {
            guard let key = Self.cacheKey(
                renderToken: renderToken,
                pageIndex: idx,
                boundaryRole: .current,
                size: size,
                scale: scale,
                safeTop: safeTop,
                safeBottom: safeBottom,
                safeLeft: safeLeft,
                safeRight: safeRight,
                highlightedParagraphIndex: nil,
                paragraphHighlightsSignature: highlightsSignature,
                ttsSpokenParagraphIndex: nil
            ) else { continue }
            if cache.object(forKey: key as NSString) != nil || inFlightKeys.contains(key) {
                continue
            }
            guard NSMaxRange(slices[idx].range) <= fullAttributedText.length else { continue }
            if idx == currentPage + 1 || idx == currentPage - 1 {
                immediateTargets.append((idx, key))
            } else {
                deferredTargets.append((idx, key))
            }
        }
        guard !immediateTargets.isEmpty || !deferredTargets.isEmpty else { return }

        let enqueueTargets: ([(idx: Int, key: String)]) -> Void = { [weak self] targets in
            guard let self, !targets.isEmpty else { return }
            let backdrop = ReaderPageBackdropCache.shared.backdropImage(
                for: config,
                size: size,
                scale: min(scale, 2.0)
            )
            for target in targets {
                if self.cache.object(forKey: target.key as NSString) != nil || self.inFlightKeys.contains(target.key) {
                    continue
                }
                guard slices.indices.contains(target.idx),
                      NSMaxRange(slices[target.idx].range) <= fullAttributedText.length else { continue }
                let sliceBox = SendableAttributedText(
                    TextPaginator.pageAttributedSubstring(from: fullAttributedText, range: slices[target.idx].range)
                )
                self.inFlightKeys.insert(target.key)

                self.renderQueue.async {
                    let entry = Self.renderOpaquePage(
                        backdropImage: backdrop,
                        attributedText: sliceBox.value,
                        config: config,
                        size: size,
                        scale: scale,
                        safeTop: safeTop,
                        safeBottom: safeBottom,
                        safeLeft: safeLeft,
                        safeRight: safeRight,
                        highlightedParagraphIndex: nil,
                        paragraphHighlights: highlightsSnapshot,
                        ttsSpokenParagraphIndex: nil
                    )
                    Task { @MainActor in
                        let store = ReaderPageRenderCache.shared
                        store.inFlightKeys.remove(target.key)
                        store.cache.setObject(entry, forKey: target.key as NSString, cost: Self.bitmapCost(of: entry.image))
                    }
                }
            }
        }

        // Dispatch immediate neighbors (+1 / -1) right away on the next runloop turn without
        // the 35ms debounce so consecutive rapid page turns never cancel away their own prewarm.
        if !immediateTargets.isEmpty {
            DispatchQueue.main.async {
                enqueueTargets(immediateTargets)
            }
        }

        // Keep deeper lookahead (+2 / +3) debounced to avoid unnecessary work during rapid scrubbing.
        prewarmWorkItem?.cancel()
        if !deferredTargets.isEmpty {
            let work = DispatchWorkItem {
                enqueueTargets(deferredTargets)
            }
            prewarmWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.035, execute: work)
        } else {
            prewarmWorkItem = nil
        }
    }

    /// Pre-rasterizes an adjacent chapter's boundary page (first page of next chapter or last page of previous chapter)
    /// off the Main Thread so dragging across chapter boundaries starts at 120Hz with zero Frame-1 CoreText hitch.
    func prewarmBoundaryPage(
        preview: AdjacentPagePreview,
        role: ReaderPageBoundaryRole,
        renderToken: UUID,
        config: ReaderTypographyConfig,
        size: CGSize,
        scale: CGFloat,
        safeTop: CGFloat,
        safeBottom: CGFloat,
        safeLeft: CGFloat = 0,
        safeRight: CGFloat = 0
    ) {
        guard size.width > 10, size.height > 10, preview.pageAttributedText.length > 0 else { return }
        guard let key = Self.cacheKey(
            renderToken: renderToken,
            pageIndex: preview.pageIndex,
            boundaryRole: role,
            size: size,
            scale: scale,
            safeTop: safeTop,
            safeBottom: safeBottom,
            safeLeft: safeLeft,
            safeRight: safeRight,
            highlightedParagraphIndex: nil,
            paragraphHighlightsSignature: "",
            ttsSpokenParagraphIndex: nil
        ) else { return }

        if cache.object(forKey: key as NSString) != nil || inFlightKeys.contains(key) {
            return
        }
        let backdrop = ReaderPageBackdropCache.shared.backdropImage(
            for: config,
            size: size,
            scale: min(scale, 2.0)
        )
        let textBox = SendableAttributedText(preview.pageAttributedText)
        inFlightKeys.insert(key)
        renderQueue.async {
            let entry = Self.renderOpaquePage(
                backdropImage: backdrop,
                attributedText: textBox.value,
                config: config,
                size: size,
                scale: scale,
                safeTop: safeTop,
                safeBottom: safeBottom,
                safeLeft: safeLeft,
                safeRight: safeRight,
                highlightedParagraphIndex: nil,
                paragraphHighlights: [:],
                ttsSpokenParagraphIndex: nil
            )
            Task { @MainActor in
                let store = ReaderPageRenderCache.shared
                store.inFlightKeys.remove(key)
                store.cache.setObject(entry, forKey: key as NSString, cost: Self.bitmapCost(of: entry.image))
            }
        }
    }

    nonisolated static func renderOpaquePage(
        backdropImage: UIImage,
        attributedText: NSAttributedString,
        config: ReaderTypographyConfig,
        size: CGSize,
        scale: CGFloat,
        safeTop: CGFloat,
        safeBottom: CGFloat,
        safeLeft: CGFloat = 0,
        safeRight: CGFloat = 0,
        highlightedParagraphIndex: Int?,
        paragraphHighlights: [Int: String],
        ttsSpokenParagraphIndex: Int?
    ) -> RenderedPageEntry {
        let margins = effectiveHorizontalMargins(config: config, safeLeft: safeLeft, safeRight: safeRight)
        let availableSize = availableViewportSize(
            boundsSize: size,
            safeAreaInsets: UIEdgeInsets(top: safeTop, left: safeLeft, bottom: safeBottom, right: safeRight),
            config: config
        )
        let columnRects = TextPaginator.columnRects(in: availableSize, config: config)
            .map { $0.offsetBy(dx: margins.extraLeft, dy: 0) }
        let framesetter = CTFramesetterCreateWithAttributedString(attributedText)
        let totalLength = attributedText.length

        var renderedColumns: [RenderedPageColumn] = []
        var offset = 0
        for (idx, rect) in columnRects.enumerated() {
            if idx > 0 && offset >= totalLength {
                break
            }
            let drawRect = TextPaginator.adjustedColumnRect(
                rect,
                for: attributedText,
                at: offset,
                config: config
            )
            let path = CGPath(rect: CGRect(origin: .zero, size: drawRect.size), transform: nil)
            let frameAttrs: CFDictionary? = config.verticalWritingEnabled ? VerticalTextPaginator.frameAttributes() : nil
            let rawFrame = CTFramesetterCreateFrame(framesetter, CFRange(location: offset, length: 0), path, frameAttrs)
            let rawVisible = CTFrameGetVisibleStringRange(rawFrame)
            let finalFrame: CTFrame
            let nextOffset: Int
            if let resolvedEnd = TextPaginator.resolvedColumnEndOffset(in: attributedText, startOffset: offset, frame: rawFrame) {
                nextOffset = resolvedEnd
                if resolvedEnd < offset + rawVisible.length {
                    finalFrame = CTFramesetterCreateFrame(
                        framesetter,
                        CFRange(location: offset, length: resolvedEnd - offset),
                        path,
                        frameAttrs
                    )
                } else {
                    finalFrame = rawFrame
                }
            } else {
                finalFrame = rawFrame
                nextOffset = min(totalLength, offset + max(0, rawVisible.length))
            }
            renderedColumns.append(RenderedPageColumn(ctFrame: finalFrame, drawRect: drawRect))
            offset = nextOffset
        }
        let visibleLength = offset

        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = max(1.0, scale)
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { ctx in
            let cg = ctx.cgContext
            let fullBounds = CGRect(origin: .zero, size: size)
            backdropImage.draw(in: fullBounds)

            // Draw a delicate book-spine fold crease between left and right columns in landscape spread mode.
            if columnRects.count == 2 {
                let leftRect = columnRects[0]
                let rightRect = columnRects[1]
                let gutterCenterX = (leftRect.maxX + rightRect.minX) * 0.5
                let spineTop = safeTop + leftRect.minY
                let spineHeight = leftRect.height
                let creaseWidth: CGFloat = min(22, (rightRect.minX - leftRect.maxX) * 0.65)
                let spineRect = CGRect(
                    x: gutterCenterX - creaseWidth * 0.5,
                    y: spineTop,
                    width: creaseWidth,
                    height: spineHeight
                )
                let ink = config.resolvedTextUIColor
                let edgeAlpha: CGFloat = 0.0
                let centerAlpha: CGFloat = config.resolvedIsDark ? 0.14 : 0.08
                if let gradient = CGGradient(
                    colorsSpace: CGColorSpaceCreateDeviceRGB(),
                    colors: [
                        ink.withAlphaComponent(edgeAlpha).cgColor,
                        ink.withAlphaComponent(centerAlpha).cgColor,
                        ink.withAlphaComponent(edgeAlpha).cgColor
                    ] as CFArray,
                    locations: [0.0, 0.5, 1.0]
                ) {
                    cg.saveGState()
                    cg.clip(to: spineRect)
                    cg.drawLinearGradient(
                        gradient,
                        start: CGPoint(x: spineRect.minX, y: spineRect.midY),
                        end: CGPoint(x: spineRect.maxX, y: spineRect.midY),
                        options: []
                    )
                    cg.restoreGState()
                }
                cg.saveGState()
                cg.setStrokeColor(ink.withAlphaComponent(config.resolvedIsDark ? 0.12 : 0.08).cgColor)
                cg.setLineWidth(0.5)
                cg.move(to: CGPoint(x: gutterCenterX, y: spineTop + 8))
                cg.addLine(to: CGPoint(x: gutterCenterX, y: spineTop + spineHeight - 8))
                cg.strokePath()
                cg.restoreGState()
            }

            for column in renderedColumns {
                cg.saveGState()
                cg.textMatrix = .identity
                cg.translateBy(x: column.drawRect.minX, y: safeTop + column.drawRect.minY + column.drawRect.height)
                cg.scaleBy(x: 1.0, y: -1.0)

                CoreTextPageRenderer.drawCustomDecorations(
                    for: column.ctFrame,
                    in: cg,
                    drawWidth: column.drawRect.width,
                    config: config,
                    highlightedParagraphIndex: highlightedParagraphIndex,
                    paragraphHighlights: paragraphHighlights,
                    ttsSpokenParagraphIndex: ttsSpokenParagraphIndex
                )
                CTFrameDraw(column.ctFrame, cg)
                cg.restoreGState()
            }
        }

        return RenderedPageEntry(
            image: image,
            columns: renderedColumns,
            safeTop: safeTop,
            visibleLength: visibleLength
        )
    }
}

/// Caches the pre-composited page backdrop (solid color + wallpaper + overlay + procedural paper texture + artwork)
/// so page turns share a single GPU texture instead of re-scaling a 1600px JPEG on the CPU every frame.
@MainActor
private final class ReaderPageBackdropCache {
    static let shared = ReaderPageBackdropCache()
    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.countLimit = 2
        cache.totalCostLimit = 24 * 1024 * 1024
    }

    func trimMemory() {
        cache.removeAllObjects()
    }

    func backdropImage(for config: ReaderTypographyConfig, size: CGSize, scale: CGFloat) -> UIImage {
        let w = Int(round(size.width))
        let h = Int(round(size.height))
        let key = [
            "\(w)x\(h)@\(Int(round(scale)))",
            config.resolvedBackgroundUIColor.hexString,
            config.resolvedTextUIColor.hexString,
            config.resolvedIsDark ? "D" : "L",
            config.paperBackgroundImageFilename ?? "",
            String(format: "%.1f", config.paperBackgroundBlur),
            config.paperBackgroundTileMode ? "T" : "F",
            String(format: "%.2f", config.paperBackgroundOverlayOpacity),
            config.paperTexture.rawValue,
            String(format: "%.2f", config.paperTextureIntensity)
        ].joined(separator: "|") as NSString

        if let cached = cache.object(forKey: key) {
            return cached
        }

        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = scale
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { ctx in
            let cg = ctx.cgContext
            let bounds = CGRect(origin: .zero, size: size)
            config.resolvedBackgroundUIColor.setFill()
            cg.fill(bounds)

            let resolvedWallpaper: UIImage? = {
                guard let name = config.paperBackgroundImageFilename, !name.isEmpty else { return nil }
                if let cached = ThemeAssetStore.shared.cachedBlurredImage(named: name, radius: config.paperBackgroundBlur) {
                    return cached
                }
                if !Thread.isMainThread {
                    return ThemeAssetStore.shared.blurredImage(named: name, radius: config.paperBackgroundBlur)
                }
                // Avoid blocking MainActor with synchronous CoreImage Gaussian blur on cold open.
                let blurRadius = config.paperBackgroundBlur
                Task.detached(priority: .utility) {
                    _ = await ThemeAssetImagePipeline.shared.blurredBackdrop(
                        named: name,
                        radius: blurRadius,
                        from: ThemeAssetStore.shared
                    )
                }
                return ThemeAssetStore.shared.cachedBlurredImage(named: name, radius: 0)
                    ?? ThemeAssetStore.shared.image(named: name)
            }()
            if let wallpaper = resolvedWallpaper {
                cg.saveGState()
                cg.clip(to: bounds)
                let imgSize = wallpaper.size
                if imgSize.width > 0 && imgSize.height > 0 {
                    if config.paperBackgroundTileMode {
                        let tileSide: CGFloat = min(280, max(120, imgSize.width))
                        let tileH = tileSide * (imgSize.height / imgSize.width)
                        var y: CGFloat = 0
                        while y < bounds.height {
                            var x: CGFloat = 0
                            while x < bounds.width {
                                wallpaper.draw(in: CGRect(x: x, y: y, width: tileSide, height: tileH))
                                x += tileSide
                            }
                            y += tileH
                        }
                    } else {
                        let fillScale = max(bounds.width / imgSize.width, bounds.height / imgSize.height)
                        let drawW = imgSize.width * fillScale
                        let drawH = imgSize.height * fillScale
                        let imgRect = CGRect(
                            x: (bounds.width - drawW) * 0.5,
                            y: (bounds.height - drawH) * 0.5,
                            width: drawW,
                            height: drawH
                        )
                        wallpaper.draw(in: imgRect)
                    }
                }
                config.resolvedBackgroundUIColor
                    .withAlphaComponent(CGFloat(min(max(config.paperBackgroundOverlayOpacity, 0.15), 0.92)))
                    .setFill()
                cg.fill(bounds)
                cg.restoreGState()
            }

            if config.paperTexture != .none {
                PaperTextureRenderer.shared.drawTexture(
                    config.paperTexture,
                    intensity: config.paperTextureIntensity,
                    isDark: config.resolvedIsDark,
                    in: bounds,
                    context: cg
                )
            }
        }
        let cost = image.cgImage.map { max(1, $0.bytesPerRow * $0.height) }
            ?? max(1, Int(image.size.width * image.scale) * Int(image.size.height * image.scale) * 4)
        cache.setObject(image, forKey: key, cost: cost)
        return image
    }
}
