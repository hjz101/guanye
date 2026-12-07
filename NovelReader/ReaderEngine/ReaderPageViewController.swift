import CoreText
import SwiftUI
import UIKit

enum ReaderPageBoundaryRole {
    case current
    case previousChapter
    case nextChapter
}

/// Minimal crisp vector battery gauge drawn natively for the immersive reader footer.
private final class ReaderBatteryIconView: UIView {
    var level: Float = 1.0 { didSet { setNeedsDisplay() } }
    var isCharging: Bool = false { didSet { setNeedsDisplay() } }
    var inkColor: UIColor = .secondaryLabel { didSet { setNeedsDisplay() } }
    var lowBatteryColor: UIColor = UIColor(red: 0.78, green: 0.24, blue: 0.17, alpha: 1) { didSet { setNeedsDisplay() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: CGSize { CGSize(width: 21, height: 10) }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let bodyRect = CGRect(x: 0.75, y: 1.0, width: rect.width - 3.5, height: rect.height - 2.0)
        let strokeColor = (level >= 0 && level <= 0.20 && !isCharging) ? lowBatteryColor : inkColor

        ctx.setStrokeColor(strokeColor.cgColor)
        ctx.setLineWidth(1.0)
        let outline = UIBezierPath(roundedRect: bodyRect, cornerRadius: 2.2)
        ctx.addPath(outline.cgPath)
        ctx.strokePath()

        // Positive battery nub
        let nubRect = CGRect(x: bodyRect.maxX + 1.0, y: bodyRect.midY - 2.0, width: 1.6, height: 4.0)
        ctx.setFillColor(strokeColor.cgColor)
        ctx.addPath(UIBezierPath(roundedRect: nubRect, cornerRadius: 0.8).cgPath)
        ctx.fillPath()

        // Inner fill bar
        let normalized = level < 0 ? 1.0 : CGFloat(min(max(level, 0.05), 1.0))
        let maxFillW = max(1, bodyRect.width - 3.4)
        let fillRect = CGRect(
            x: bodyRect.minX + 1.7,
            y: bodyRect.minY + 1.7,
            width: maxFillW * normalized,
            height: max(1, bodyRect.height - 3.4)
        )
        let fillColor: UIColor = isCharging
            ? UIColor(red: 0.22, green: 0.62, blue: 0.44, alpha: 0.9)
            : strokeColor.withAlphaComponent(0.85)
        ctx.setFillColor(fillColor.cgColor)
        ctx.addPath(UIBezierPath(roundedRect: fillRect, cornerRadius: 1.0).cgPath)
        ctx.fillPath()
    }
}

/// Shared clock & battery status source so creating a page VC never performs `UIDevice` IPC
/// or allocates a per-page `Timer`.
@MainActor
private final class ReaderStatusTicker {
    static let shared = ReaderStatusTicker()

    struct Snapshot {
        var timeText: String
        var batteryLevel: Float
        var isCharging: Bool
    }

    private(set) var snapshot: Snapshot
    private var listeners: [ObjectIdentifier: () -> Void] = [:]
    nonisolated(unsafe) private var timer: Timer?

    private static let clockFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private init() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        self.snapshot = Self.sampleCurrent()
        self.timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
    }

    private static func sampleCurrent() -> Snapshot {
        let rawLevel = UIDevice.current.batteryLevel
        let bState = UIDevice.current.batteryState
        return Snapshot(
            timeText: clockFormatter.string(from: Date()),
            batteryLevel: rawLevel >= 0 ? rawLevel : 1.0,
            isCharging: bState == .charging || bState == .full
        )
    }

    func register(owner: AnyObject, handler: @escaping () -> Void) {
        listeners[ObjectIdentifier(owner)] = handler
    }

    func unregister(owner: AnyObject) {
        listeners.removeValue(forKey: ObjectIdentifier(owner))
    }

    func unregisterByID(_ id: ObjectIdentifier) {
        listeners.removeValue(forKey: id)
    }

    private func refresh() {
        snapshot = Self.sampleCurrent()
        for handler in listeners.values {
            handler()
        }
    }
}

/// Thread-safe immutable wrapper around `NSAttributedString` for off-main-thread CoreText rasterization.
private final class SendableAttributedText: @unchecked Sendable {
    let value: NSAttributedString
    init(_ attributedText: NSAttributedString) {
        self.value = attributedText.copy() as! NSAttributedString
    }
}

/// Pre-composited opaque page bitmap plus its exact `CTFrame` geometry for hit-testing & tests.
final class RenderedPageEntry: @unchecked Sendable {
    let image: UIImage
    let ctFrame: CTFrame
    let drawRect: CGRect
    let safeTop: CGFloat
    let visibleLength: Int

    init(image: UIImage, ctFrame: CTFrame, drawRect: CGRect, safeTop: CGFloat, visibleLength: Int) {
        self.image = image
        self.ctFrame = ctFrame
        self.drawRect = drawRect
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
    private let renderQueue = DispatchQueue(label: "com.novelreader.page-prerender", qos: .userInitiated)

    private init() {
        cache.countLimit = 8
    }

    /// Order-independent signature of the persistent ink map (paragraph index + color), so a
    /// recolored highlight can never reuse a bitmap rendered with the previous color.
    static func paragraphHighlightsSignature(_ map: [Int: String]) -> String {
        map.keys.sorted().map { index in "\(index)=\(map[index] ?? "")" }.joined(separator: ",")
    }

    static func cacheKey(
        renderToken: UUID?,
        pageIndex: Int,
        boundaryRole: ReaderPageBoundaryRole,
        size: CGSize,
        scale: CGFloat,
        safeTop: CGFloat,
        safeBottom: CGFloat,
        highlightedParagraphIndex: Int?,
        paragraphHighlightsSignature: String,
        ttsSpokenParagraphIndex: Int?
    ) -> String? {
        guard let renderToken,
              highlightedParagraphIndex == nil,
              ttsSpokenParagraphIndex == nil else {
            return nil
        }
        let roleTag: Int
        switch boundaryRole {
        case .current: roleTag = 0
        case .previousChapter: roleTag = 1
        case .nextChapter: roleTag = 2
        }
        return "\(renderToken.uuidString)|\(roleTag)|\(pageIndex)|\(Int(round(size.width)))x\(Int(round(size.height)))@\(Int(round(scale)))|\(Int(round(safeTop)))_\(Int(round(safeBottom)))|h[\(paragraphHighlightsSignature)]"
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
            highlightedParagraphIndex: highlightedParagraphIndex,
            paragraphHighlights: paragraphHighlights,
            ttsSpokenParagraphIndex: ttsSpokenParagraphIndex
        )
        if let cacheKey {
            cache.setObject(entry, forKey: cacheKey as NSString)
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
        paragraphHighlights: [Int: String]
    ) {
        guard size.width > 10, size.height > 10, !slices.isEmpty else { return }
        let candidateIndices = [currentPage + 1, currentPage - 1, currentPage + 2, currentPage + 3]
            .filter { slices.indices.contains($0) }
        guard !candidateIndices.isEmpty else { return }

        let backdrop = ReaderPageBackdropCache.shared.backdropImage(
            for: config,
            size: size,
            scale: min(scale, 2.0)
        )
        let highlightsSnapshot = paragraphHighlights
        let highlightsSignature = Self.paragraphHighlightsSignature(highlightsSnapshot)

        for idx in candidateIndices {
            guard let key = Self.cacheKey(
                renderToken: renderToken,
                pageIndex: idx,
                boundaryRole: .current,
                size: size,
                scale: scale,
                safeTop: safeTop,
                safeBottom: safeBottom,
                highlightedParagraphIndex: nil,
                paragraphHighlightsSignature: highlightsSignature,
                ttsSpokenParagraphIndex: nil
            ) else { continue }

            if cache.object(forKey: key as NSString) != nil || inFlightKeys.contains(key) {
                continue
            }
            guard NSMaxRange(slices[idx].range) <= fullAttributedText.length else { continue }
            let sliceBox = SendableAttributedText(
                TextPaginator.pageAttributedSubstring(from: fullAttributedText, range: slices[idx].range)
            )
            inFlightKeys.insert(key)

            renderQueue.async {
                let entry = Self.renderOpaquePage(
                    backdropImage: backdrop,
                    attributedText: sliceBox.value,
                    config: config,
                    size: size,
                    scale: scale,
                    safeTop: safeTop,
                    safeBottom: safeBottom,
                    highlightedParagraphIndex: nil,
                    paragraphHighlights: highlightsSnapshot,
                    ttsSpokenParagraphIndex: nil
                )
                Task { @MainActor in
                    let store = ReaderPageRenderCache.shared
                    store.inFlightKeys.remove(key)
                    store.cache.setObject(entry, forKey: key as NSString)
                }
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
        highlightedParagraphIndex: Int?,
        paragraphHighlights: [Int: String],
        ttsSpokenParagraphIndex: Int?
    ) -> RenderedPageEntry {
        let availableSize = CGSize(width: size.width, height: max(80, size.height - safeTop - safeBottom))
        let drawRect = TextPaginator.textRenderRect(in: availableSize, config: config)
        let framesetter = CTFramesetterCreateWithAttributedString(attributedText)
        let path = CGPath(rect: CGRect(origin: .zero, size: drawRect.size), transform: nil)
        let ctFrame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: attributedText.length), path, nil)
        let visibleLength = CTFrameGetVisibleStringRange(ctFrame).length

        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = max(1.0, scale)
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { ctx in
            let cg = ctx.cgContext
            let fullBounds = CGRect(origin: .zero, size: size)
            backdropImage.draw(in: fullBounds)

            cg.saveGState()
            cg.textMatrix = .identity
            cg.translateBy(x: drawRect.minX, y: safeTop + drawRect.minY + drawRect.height)
            cg.scaleBy(x: 1.0, y: -1.0)

            CoreTextPageRenderer.drawCustomDecorations(
                for: ctFrame,
                in: cg,
                drawWidth: drawRect.width,
                config: config,
                highlightedParagraphIndex: highlightedParagraphIndex,
                paragraphHighlights: paragraphHighlights,
                ttsSpokenParagraphIndex: ttsSpokenParagraphIndex
            )
            CTFrameDraw(ctFrame, cg)
            cg.restoreGState()
        }

        return RenderedPageEntry(
            image: image,
            ctFrame: ctFrame,
            drawRect: drawRect,
            safeTop: safeTop,
            visibleLength: visibleLength
        )
    }
}

/// Single rendered page backed by a pre-composited opaque bitmap and lightweight frame-based margin bars
/// for locked 120Hz page turns.
final class ReaderPageContentViewController: UIViewController {
    let pageIndex: Int
    let boundaryRole: ReaderPageBoundaryRole
    private let bookTitle: String
    private let chapterTitle: String
    private let pageAttributedText: NSAttributedString
    private let pageCount: Int
    private let chapterProgressText: String
    private let config: ReaderTypographyConfig
    private let renderToken: UUID?
    private let fallbackSafeAreaInsets: UIEdgeInsets

    private var pageImageView: UIImageView?
    private var renderedEntry: RenderedPageEntry?
    private var lastRenderKeySignature: String = ""

    private var pendingHighlightedParagraphIndex: Int?
    private var pendingParagraphHighlights: [Int: String] = [:]
    private var pendingTTSSpokenParagraphIndex: Int?

    // Frame-laid-out margin bar views (zero AutoLayout overhead per page)
    private var headerLeftView: UIView?
    private var headerCenterView: UIView?
    private var headerRightView: UIView?
    private var headerDividerView: UIView?
    private var footerLeftView: UIView?
    private var footerCenterView: UIView?
    private var footerRightView: UIView?
    private var timeLabels: [UILabel] = []
    private var batteryIcons: [ReaderBatteryIconView] = []
    private var registeredWithTicker = false

    init(
        pageIndex: Int,
        pageCount: Int,
        bookTitle: String = "",
        chapterTitle: String,
        chapterProgressText: String,
        pageAttributedText: NSAttributedString,
        config: ReaderTypographyConfig,
        boundaryRole: ReaderPageBoundaryRole = .current,
        fallbackSafeAreaInsets: UIEdgeInsets = .zero,
        renderToken: UUID? = nil
    ) {
        self.pageIndex = pageIndex
        self.pageCount = pageCount
        self.bookTitle = bookTitle
        self.chapterTitle = chapterTitle
        self.chapterProgressText = chapterProgressText
        self.pageAttributedText = pageAttributedText
        self.config = config
        self.boundaryRole = boundaryRole
        self.fallbackSafeAreaInsets = fallbackSafeAreaInsets
        self.renderToken = renderToken
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if registeredWithTicker {
            let id = ObjectIdentifier(self)
            Task { @MainActor in
                ReaderStatusTicker.shared.unregisterByID(id)
            }
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = config.resolvedBackgroundUIColor
        view.isOpaque = true
        view.clipsToBounds = true

        let imageView = UIImageView(frame: view.bounds)
        imageView.contentMode = .scaleToFill
        imageView.isOpaque = true
        imageView.backgroundColor = config.resolvedBackgroundUIColor
        imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(imageView)
        self.pageImageView = imageView

        let hf = config.headerFooterStyle
        let marginColor = config.resolvedTextUIColor.withAlphaComponent(CGFloat(min(max(hf.opacity, 0.2), 0.95)))
        let marginFontSize = CGFloat(min(max(hf.fontSize, 9), 15))

        headerLeftView = makeMarginSlotView(hf.headerLeft, alignment: .left, fontSize: marginFontSize, color: marginColor)
        headerCenterView = makeMarginSlotView(hf.headerCenter, alignment: .center, fontSize: marginFontSize, color: marginColor)
        headerRightView = makeMarginSlotView(hf.headerRight, alignment: .right, fontSize: marginFontSize, color: marginColor)
        footerLeftView = makeMarginSlotView(hf.footerLeft, alignment: .left, fontSize: marginFontSize, color: marginColor)
        footerCenterView = makeMarginSlotView(hf.footerCenter, alignment: .center, fontSize: marginFontSize, color: marginColor)
        footerRightView = makeMarginSlotView(hf.footerRight, alignment: .right, fontSize: marginFontSize, color: marginColor)

        for v in [headerLeftView, headerCenterView, headerRightView, footerLeftView, footerCenterView, footerRightView].compactMap({ $0 }) {
            v.isUserInteractionEnabled = false
            view.addSubview(v)
        }

        if hf.showHeaderDivider {
            let divider = UIView()
            divider.backgroundColor = marginColor.withAlphaComponent(0.28)
            divider.isUserInteractionEnabled = false
            view.addSubview(divider)
            self.headerDividerView = divider
        }

        if !timeLabels.isEmpty || !batteryIcons.isEmpty {
            applyTickerSnapshot(ReaderStatusTicker.shared.snapshot)
            registeredWithTicker = true
            ReaderStatusTicker.shared.register(owner: self) { [weak self] in
                guard let self else { return }
                self.applyTickerSnapshot(ReaderStatusTicker.shared.snapshot)
            }
        }

        refreshRenderedPageIfNeeded()
        layoutMarginBars()
    }

    private func makeMarginSlotView(
        _ slot: ReaderMarginSlot,
        alignment: NSTextAlignment,
        fontSize: CGFloat,
        color: UIColor
    ) -> UIView? {
        func makeLabel(_ text: String, monospaced: Bool = false) -> UILabel {
            let label = UILabel()
            label.text = text
            label.font = monospaced
                ? .monospacedDigitSystemFont(ofSize: fontSize, weight: .regular)
                : .systemFont(ofSize: fontSize, weight: .regular)
            label.textColor = color
            label.textAlignment = alignment
            label.lineBreakMode = .byTruncatingTail
            label.sizeToFit()
            return label
        }

        switch slot {
        case .none:
            return nil
        case .bookTitle:
            let text = bookTitle.isEmpty ? chapterTitle : bookTitle
            return text.isEmpty ? nil : makeLabel(text)
        case .chapterTitle:
            return chapterTitle.isEmpty ? nil : makeLabel(chapterTitle)
        case .progressPercent:
            return makeLabel(chapterProgressText, monospaced: true)
        case .pageNumber:
            return makeLabel("\(pageIndex + 1) / \(max(1, pageCount))", monospaced: true)
        case .time:
            guard config.showFooterTimeAndBattery else { return nil }
            let clock = makeLabel("00:00", monospaced: true)
            timeLabels.append(clock)
            return clock
        case .battery:
            guard config.showFooterTimeAndBattery else { return nil }
            let battery = ReaderBatteryIconView(frame: CGRect(x: 0, y: 0, width: 21, height: 10))
            battery.inkColor = color
            batteryIcons.append(battery)
            return battery
        case .timeAndBattery:
            guard config.showFooterTimeAndBattery else { return nil }
            let container = UIView()
            let clock = makeLabel("00:00", monospaced: true)
            let battery = ReaderBatteryIconView(frame: CGRect(x: 0, y: 0, width: 21, height: 10))
            battery.inkColor = color
            timeLabels.append(clock)
            batteryIcons.append(battery)
            container.addSubview(clock)
            container.addSubview(battery)
            let h = max(clock.bounds.height, 10)
            clock.frame = CGRect(x: 0, y: (h - clock.bounds.height) * 0.5, width: clock.bounds.width, height: clock.bounds.height)
            battery.frame = CGRect(x: clock.frame.maxX + 6, y: (h - 10) * 0.5, width: 21, height: 10)
            container.frame = CGRect(x: 0, y: 0, width: battery.frame.maxX, height: h)
            return container
        }
    }

    private func applyTickerSnapshot(_ snap: ReaderStatusTicker.Snapshot) {
        for label in timeLabels {
            if label.text != snap.timeText {
                label.text = snap.timeText
                label.sizeToFit()
            }
        }
        for icon in batteryIcons {
            if abs(icon.level - snap.batteryLevel) > 0.005 || icon.isCharging != snap.isCharging {
                icon.level = snap.batteryLevel
                icon.isCharging = snap.isCharging
            }
        }
    }

    private func resolvedSafeInsets() -> (top: CGFloat, bottom: CGFloat) {
        if viewIfLoaded?.window != nil && (view.safeAreaInsets.top > 0 || view.safeAreaInsets.bottom > 0) {
            return (view.safeAreaInsets.top, view.safeAreaInsets.bottom)
        }
        let sa = viewIfLoaded?.safeAreaInsets ?? .zero
        return (
            sa.top > 0 ? sa.top : fallbackSafeAreaInsets.top,
            sa.bottom > 0 ? sa.bottom : fallbackSafeAreaInsets.bottom
        )
    }

    private func layoutMarginBars() {
        let bounds = view.bounds
        guard bounds.width > 20, bounds.height > 40 else { return }
        let (safeTop, safeBottom) = resolvedSafeInsets()
        let margin = config.horizontalMargin
        let contentW = max(20, bounds.width - margin * 2)
        let headerY = safeTop + 6
        let footerBottom = bounds.height - safeBottom - 6

        if let v = headerLeftView {
            let s = v.bounds.size
            let w = min(s.width, contentW * (headerRightView != nil ? 0.62 : 1.0))
            v.frame = CGRect(x: margin, y: headerY, width: w, height: s.height)
        }
        if let v = headerCenterView {
            let s = v.bounds.size
            let w = min(s.width, bounds.width * 0.52)
            v.frame = CGRect(x: (bounds.width - w) * 0.5, y: headerY, width: w, height: s.height)
        }
        if let v = headerRightView {
            let s = v.bounds.size
            let w = min(s.width, contentW * (headerLeftView != nil ? 0.36 : 1.0))
            v.frame = CGRect(x: bounds.width - margin - w, y: headerY, width: w, height: s.height)
        }
        if let divider = headerDividerView {
            let marginFontSize = CGFloat(min(max(config.headerFooterStyle.fontSize, 9), 15))
            divider.frame = CGRect(x: margin, y: safeTop + marginFontSize + 15, width: contentW, height: 0.6)
        }

        if let v = footerLeftView {
            let s = v.bounds.size
            v.frame = CGRect(x: margin, y: footerBottom - s.height, width: min(s.width, contentW * 0.45), height: s.height)
        }
        if let v = footerCenterView {
            let s = v.bounds.size
            let w = min(s.width, contentW * 0.45)
            v.frame = CGRect(x: (bounds.width - w) * 0.5, y: footerBottom - s.height, width: w, height: s.height)
        }
        if let v = footerRightView {
            let s = v.bounds.size
            let w = min(s.width, contentW * 0.45)
            v.frame = CGRect(x: bounds.width - margin - w, y: footerBottom - s.height, width: w, height: s.height)
        }
    }

    func setHighlightedParagraphIndex(_ index: Int?) {
        guard pendingHighlightedParagraphIndex != index else { return }
        pendingHighlightedParagraphIndex = index
        invalidateAndRefreshRenderedPage()
    }

    func setParagraphHighlights(_ map: [Int: String]) {
        guard pendingParagraphHighlights != map else { return }
        pendingParagraphHighlights = map
        invalidateAndRefreshRenderedPage()
    }

    func setTTSSpokenParagraphIndex(_ index: Int?) {
        guard pendingTTSSpokenParagraphIndex != index else { return }
        pendingTTSSpokenParagraphIndex = index
        invalidateAndRefreshRenderedPage()
    }

    /// Number of UTF-16 code units actually drawn by CoreText in the latest layout pass (for verification tests).
    var renderedVisibleStringLength: Int {
        if renderedEntry == nil {
            refreshRenderedPageIfNeeded()
        }
        return renderedEntry?.visibleLength ?? 0
    }

    /// Hit-tests whether a tap in this view controller's coordinate space landed on an inline comment anchor.
    func commentAnchorID(at pointInView: CGPoint) -> String? {
        guard let entry = renderedEntry else { return nil }
        return CoreTextPageRenderer.commentAnchorID(
            at: pointInView,
            frame: entry.ctFrame,
            attributedText: pageAttributedText,
            drawRect: entry.drawRect,
            safeTop: entry.safeTop
        )
    }

    /// Hit-tests which 0-based body paragraph lies under a long-press point.
    func paragraphIndex(at pointInView: CGPoint) -> Int? {
        guard let entry = renderedEntry else { return nil }
        return CoreTextPageRenderer.paragraphIndex(
            at: pointInView,
            frame: entry.ctFrame,
            attributedText: pageAttributedText,
            drawRect: entry.drawRect,
            safeTop: entry.safeTop
        )
    }

    /// Hit-tests the UTF-16 character index under a point, for word selection.
    func characterIndex(at pointInView: CGPoint) -> Int? {
        guard let entry = renderedEntry else { return nil }
        return CoreTextPageRenderer.characterIndex(
            at: pointInView,
            frame: entry.ctFrame,
            attributedText: pageAttributedText,
            drawRect: entry.drawRect,
            safeTop: entry.safeTop
        )
    }

    /// Plain-text copy of the rendered page, matching the UTF-16 indices `characterIndex` returns.
    var selectionText: String { pageAttributedText.string }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        pageImageView?.frame = view.bounds
        refreshRenderedPageIfNeeded()
        layoutMarginBars()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        refreshRenderedPageIfNeeded()
        layoutMarginBars()
    }

    private func invalidateAndRefreshRenderedPage() {
        lastRenderKeySignature = ""
        guard viewIfLoaded != nil else { return }
        refreshRenderedPageIfNeeded()
    }

    private func refreshRenderedPageIfNeeded() {
        guard let pageImageView else { return }
        let size = view.bounds.size
        guard size.width > 10, size.height > 10 else { return }
        let (safeTop, safeBottom) = resolvedSafeInsets()
        let scale = view.window?.screen.scale
            ?? (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.screen.scale
            ?? 2.0

        let highlightsSignature = ReaderPageRenderCache.paragraphHighlightsSignature(pendingParagraphHighlights)
        let signature = "\(Int(round(size.width)))x\(Int(round(size.height)))@\(Int(round(scale)))|\(Int(round(safeTop)))_\(Int(round(safeBottom)))|\(pendingHighlightedParagraphIndex ?? -1)|\(highlightsSignature)|\(pendingTTSSpokenParagraphIndex ?? -1)"
        if signature == lastRenderKeySignature, renderedEntry != nil {
            return
        }
        lastRenderKeySignature = signature

        let cacheKey = ReaderPageRenderCache.cacheKey(
            renderToken: renderToken,
            pageIndex: pageIndex,
            boundaryRole: boundaryRole,
            size: size,
            scale: scale,
            safeTop: safeTop,
            safeBottom: safeBottom,
            highlightedParagraphIndex: pendingHighlightedParagraphIndex,
            paragraphHighlightsSignature: highlightsSignature,
            ttsSpokenParagraphIndex: pendingTTSSpokenParagraphIndex
        )
        let entry = ReaderPageRenderCache.shared.renderSynchronously(
            cacheKey: cacheKey,
            attributedText: pageAttributedText,
            config: config,
            size: size,
            scale: scale,
            safeTop: safeTop,
            safeBottom: safeBottom,
            highlightedParagraphIndex: pendingHighlightedParagraphIndex,
            paragraphHighlights: pendingParagraphHighlights,
            ttsSpokenParagraphIndex: pendingTTSSpokenParagraphIndex
        )
        renderedEntry = entry
        pageImageView.image = entry.image
    }

    /// Returns a zero-copy mirrored `UIImage` backed directly by the pre-composited page `CGImage`.
    /// Uses real bitmap pixels (never `_UIReplicantView`) so Apple's `UIPageViewController(.pageCurl)`
    /// renders the curled backface cleanly with zero white flash and ~0.002ms CPU cost.
    func makeMirroredBackImage() -> UIImage? {
        view.layoutIfNeeded()
        refreshRenderedPageIfNeeded()
        guard let img = pageImageView?.image, let cg = img.cgImage else { return nil }
        return UIImage(cgImage: cg, scale: img.scale, orientation: .upMirrored)
    }

    func makeMirroredBackView() -> UIView? {
        guard let image = makeMirroredBackImage() else { return nil }
        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleToFill
        imageView.isOpaque = true
        imageView.backgroundColor = config.resolvedBackgroundUIColor
        return imageView
    }
}

/// Reverse side of a curling page used when `UIPageViewController.isDoubleSided == true`.
final class ReaderPageBackViewController: UIViewController {
    let frontPageIndex: Int
    let boundaryRole: ReaderPageBoundaryRole
    private let config: ReaderTypographyConfig
    private let mirroredImage: UIImage?
    private var imageView: UIImageView?
    private var veilView: UIView?

    init(
        frontPageIndex: Int,
        config: ReaderTypographyConfig,
        mirroredImage: UIImage?,
        boundaryRole: ReaderPageBoundaryRole = .current
    ) {
        self.frontPageIndex = frontPageIndex
        self.config = config
        self.mirroredImage = mirroredImage
        self.boundaryRole = boundaryRole
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let bgColor = config.resolvedBackgroundUIColor
        view.backgroundColor = bgColor
        view.isOpaque = true
        view.clipsToBounds = true

        if let mirroredImage {
            let iv = UIImageView(image: mirroredImage)
            iv.contentMode = .scaleToFill
            iv.isOpaque = true
            iv.backgroundColor = bgColor
            iv.frame = view.bounds
            view.addSubview(iv)
            self.imageView = iv
        }

        // Keep a softer veil when a wallpaper is active so the curled backface blends with the
        // tinted wallpaper instead of flashing a bright-white strip near the spine.
        let hasWallpaper = (config.paperBackgroundImageFilename?.isEmpty == false)
        let veilAlpha: CGFloat = hasWallpaper
            ? (config.resolvedIsDark ? 0.36 : 0.22)
            : (config.resolvedIsDark ? 0.80 : 0.68)
        let veil = UIView(frame: view.bounds)
        veil.backgroundColor = bgColor.withAlphaComponent(veilAlpha)
        veil.isUserInteractionEnabled = false
        view.addSubview(veil)
        self.veilView = veil
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        imageView?.frame = view.bounds
        veilView?.frame = view.bounds
    }
}

/// Caches the pre-composited page backdrop (solid color + wallpaper + overlay + procedural paper texture + artwork)
/// so page turns share a single GPU texture instead of re-scaling a 1600px JPEG on the CPU every frame.
@MainActor
private final class ReaderPageBackdropCache {
    static let shared = ReaderPageBackdropCache()
    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.countLimit = 8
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
            String(format: "%.2f", config.paperTextureIntensity),
            config.paperBackdropArtwork.rawValue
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

            if let wallpaper = ThemeAssetStore.shared.blurredImage(
                named: config.paperBackgroundImageFilename,
                radius: config.paperBackgroundBlur
            ) {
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

            if config.paperBackdropArtwork != .none {
                let artAccent = config.resolvedIsDark
                    ? UIColor(red: 0.88, green: 0.44, blue: 0.36, alpha: 1)
                    : UIColor(red: 0.72, green: 0.24, blue: 0.17, alpha: 1)
                ReaderBackdropArtworkRenderer.draw(
                    config.paperBackdropArtwork,
                    accent: artAccent,
                    ink: config.resolvedTextUIColor,
                    isDark: config.resolvedIsDark,
                    in: bounds,
                    context: cg
                )
            }
        }
        cache.setObject(image, forKey: key)
        return image
    }
}

/// Stateless, thread-safe CoreText decoration renderer and hit-tester shared between
/// background pre-rendering (`ReaderPageRenderCache`) and live page interaction.
private enum CoreTextPageRenderer {
    nonisolated static func drawCustomDecorations(
        for frame: CTFrame,
        in ctx: CGContext,
        drawWidth: CGFloat,
        config: ReaderTypographyConfig,
        highlightedParagraphIndex: Int?,
        paragraphHighlights: [Int: String],
        ttsSpokenParagraphIndex: Int?
    ) {
        let lines = CTFrameGetLines(frame) as NSArray
        let lineCount = lines.count
        guard lineCount > 0 else { return }

        var origins = [CGPoint](repeating: .zero, count: lineCount)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)

        let defaultAccent = config.resolvedIsDark
            ? UIColor(red: 0.88, green: 0.44, blue: 0.36, alpha: 1)
            : UIColor(red: 0.72, green: 0.24, blue: 0.17, alpha: 1)
        let cStyle = config.commentStyle
        let bubbleAlpha = CGFloat(min(max(cStyle.bubbleOpacity, 0.35), 1.0))
        let accentText = (cStyle.bubbleTextHex.flatMap { UIColor(hexString: $0) } ?? defaultAccent)
            .withAlphaComponent(bubbleAlpha)
        let bubbleFill = (cStyle.bubbleFillHex.flatMap { UIColor(hexString: $0) } ?? accentText.withAlphaComponent(0.14))
            .withAlphaComponent(cStyle.bubbleFillHex != nil ? bubbleAlpha : 0.14 * bubbleAlpha)
        let bubbleBorder = (cStyle.bubbleBorderHex.flatMap { UIColor(hexString: $0) } ?? accentText.withAlphaComponent(0.55))
            .withAlphaComponent(0.55 * bubbleAlpha)
        let ttsAccent = config.ttsHighlightHex.flatMap { UIColor(hexString: $0) } ?? defaultAccent

        func lineHasAttribute(_ line: CTLine, key: NSAttributedString.Key, equals expected: String? = nil) -> Bool {
            let runs = CTLineGetGlyphRuns(line) as NSArray
            for r in 0..<runs.count {
                let run = runs[r] as! CTRun
                let attrs = CTRunGetAttributes(run) as NSDictionary
                if let val = attrs[key] {
                    if let expected {
                        if let str = val as? String, str == expected { return true }
                    } else {
                        return true
                    }
                }
            }
            return false
        }

        func lineParagraphIndex(_ line: CTLine) -> Int? {
            let runs = CTLineGetGlyphRuns(line) as NSArray
            for r in 0..<runs.count {
                let run = runs[r] as! CTRun
                let attrs = CTRunGetAttributes(run) as NSDictionary
                if let idx = attrs[NSAttributedString.Key.novelParagraphIndex] as? Int {
                    return idx
                }
            }
            return nil
        }

        for i in 0..<lineCount {
            let line = lines[i] as! CTLine
            let origin = origins[i]
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            let lineWidth = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)

            let pIdx = lineParagraphIndex(line)

            // 0a. Permanent user multi-color highlights (soft ink tint + classic underline)
            if let pIdx, let hex = paragraphHighlights[pIdx], let hiColor = UIColor(hexString: hex) {
                let hiRect = CGRect(
                    x: origin.x - 2,
                    y: origin.y - descent - 1.5,
                    width: min(drawWidth - origin.x + 4, lineWidth + 4),
                    height: ascent + descent + 3
                )
                ctx.setFillColor(hiColor.withAlphaComponent(config.resolvedIsDark ? 0.22 : 0.14).cgColor)
                ctx.addPath(UIBezierPath(roundedRect: hiRect, cornerRadius: 4).cgPath)
                ctx.fillPath()

                ctx.setStrokeColor(hiColor.withAlphaComponent(config.resolvedIsDark ? 0.78 : 0.65).cgColor)
                ctx.setLineWidth(1.4)
                let ulY = origin.y - descent - 1.0
                ctx.move(to: CGPoint(x: origin.x, y: ulY))
                ctx.addLine(to: CGPoint(x: min(drawWidth, origin.x + lineWidth), y: ulY))
                ctx.strokePath()
            }

            // 0b. Live TTS spoken paragraph highlight (auto-follow reading cursor with configurable style & color)
            if let ttsIdx = ttsSpokenParagraphIndex, pIdx == ttsIdx {
                switch config.ttsHighlightStyle {
                case .tintPill:
                    let ttsRect = CGRect(
                        x: origin.x - 4,
                        y: origin.y - descent - 2,
                        width: min(drawWidth - origin.x + 8, lineWidth + 8),
                        height: ascent + descent + 4
                    )
                    ctx.setFillColor(ttsAccent.withAlphaComponent(config.resolvedIsDark ? 0.28 : 0.18).cgColor)
                    ctx.addPath(UIBezierPath(roundedRect: ttsRect, cornerRadius: 5).cgPath)
                    ctx.fillPath()
                case .underline:
                    let ulY = origin.y - descent - 1.5
                    ctx.setStrokeColor(ttsAccent.withAlphaComponent(config.resolvedIsDark ? 0.85 : 0.72).cgColor)
                    ctx.setLineWidth(1.8)
                    ctx.move(to: CGPoint(x: origin.x, y: ulY))
                    ctx.addLine(to: CGPoint(x: min(drawWidth, origin.x + lineWidth), y: ulY))
                    ctx.strokePath()
                case .leftBar:
                    let barRect = CGRect(x: -7, y: origin.y - descent - 1, width: 3.0, height: ascent + descent + 2)
                    ctx.setFillColor(ttsAccent.withAlphaComponent(0.88).cgColor)
                    ctx.addPath(UIBezierPath(roundedRect: barRect, cornerRadius: 1.5).cgPath)
                    ctx.fillPath()
                }
            }

            // 0c. Active long-pressed paragraph warm highlight
            if let targetPara = highlightedParagraphIndex, pIdx == targetPara {
                let hiRect = CGRect(
                    x: origin.x - 4,
                    y: origin.y - descent - 2,
                    width: min(drawWidth - origin.x + 8, lineWidth + 8),
                    height: ascent + descent + 4
                )
                let hiPath = UIBezierPath(roundedRect: hiRect, cornerRadius: 5)
                ctx.setFillColor(defaultAccent.withAlphaComponent(config.resolvedIsDark ? 0.24 : 0.14).cgColor)
                ctx.addPath(hiPath.cgPath)
                ctx.fillPath()
            }

            // 1. Chapter title decorative rules & banners
            let isTitleLine = lineHasAttribute(line, key: .novelChapterTitleLine)
            let nextIsTitleLine = (i + 1 < lineCount) && lineHasAttribute(lines[i + 1] as! CTLine, key: .novelChapterTitleLine)
            if isTitleLine && config.chapterTitleStyle.decoration == .bannerTint {
                let band = CGRect(
                    x: -6,
                    y: origin.y - descent - 4,
                    width: drawWidth + 12,
                    height: ascent + descent + 8
                )
                ctx.setFillColor(defaultAccent.withAlphaComponent(config.resolvedIsDark ? 0.16 : 0.09).cgColor)
                ctx.addPath(UIBezierPath(roundedRect: band, cornerRadius: 8).cgPath)
                ctx.fillPath()
            }
            if isTitleLine && !nextIsTitleLine {
                let ruleY = origin.y - descent - 7
                switch config.chapterTitleStyle.decoration {
                case .thinLine:
                    let w = min(drawWidth * 0.42, 128)
                    let x = config.chapterTitleStyle.alignment == .center ? (drawWidth - w) * 0.5 : 0
                    ctx.setFillColor(defaultAccent.withAlphaComponent(0.55).cgColor)
                    ctx.fill(CGRect(x: x, y: ruleY, width: w, height: 1.2))
                case .doubleBookLine:
                    ctx.setFillColor(defaultAccent.withAlphaComponent(0.52).cgColor)
                    ctx.fill(CGRect(x: 0, y: ruleY, width: drawWidth, height: 1.2))
                    ctx.setFillColor(defaultAccent.withAlphaComponent(0.28).cgColor)
                    ctx.fill(CGRect(x: 0, y: ruleY - 3.2, width: drawWidth, height: 0.7))
                case .diamondOrnament:
                    let cx = config.chapterTitleStyle.alignment == .center ? drawWidth * 0.5 : min(drawWidth * 0.28, 64)
                    let arm: CGFloat = min(drawWidth * 0.22, 54)
                    ctx.setFillColor(defaultAccent.withAlphaComponent(0.42).cgColor)
                    ctx.fill(CGRect(x: max(0, cx - arm - 8), y: ruleY, width: arm, height: 0.9))
                    ctx.fill(CGRect(x: cx + 8, y: ruleY, width: min(arm, drawWidth - cx - 8), height: 0.9))
                    let d = UIBezierPath()
                    d.move(to: CGPoint(x: cx, y: ruleY + 3.6))
                    d.addLine(to: CGPoint(x: cx + 3.6, y: ruleY + 0.4))
                    d.addLine(to: CGPoint(x: cx, y: ruleY - 2.8))
                    d.addLine(to: CGPoint(x: cx - 3.6, y: ruleY + 0.4))
                    d.close()
                    ctx.setFillColor(defaultAccent.withAlphaComponent(0.75).cgColor)
                    ctx.addPath(d.cgPath)
                    ctx.fillPath()
                case .none, .cinnabarStamp, .bannerTint:
                    break
                }
            }

            // 2. God comment line visual framing
            if lineHasAttribute(line, key: .novelCommentBubbleKind, equals: "god") {
                let box = CGRect(x: 0, y: origin.y - descent - 2.5, width: drawWidth, height: ascent + descent + 5)
                switch cStyle.godCommentStyle {
                case .accentBar:
                    let barPath = UIBezierPath(roundedRect: CGRect(x: 2, y: box.minY + 1, width: 2.6, height: max(8, box.height - 2)), cornerRadius: 1.3)
                    ctx.setFillColor(accentText.withAlphaComponent(0.85).cgColor)
                    ctx.addPath(barPath.cgPath)
                    ctx.fillPath()
                case .tintedCard:
                    let bgPath = UIBezierPath(roundedRect: box, cornerRadius: 6)
                    ctx.setFillColor(accentText.withAlphaComponent(0.08).cgColor)
                    ctx.addPath(bgPath.cgPath)
                    ctx.fillPath()
                case .classicBox:
                    let bgPath = UIBezierPath(roundedRect: box, cornerRadius: 4)
                    ctx.setFillColor(accentText.withAlphaComponent(0.04).cgColor)
                    ctx.addPath(bgPath.cgPath)
                    ctx.fillPath()
                    ctx.setStrokeColor(accentText.withAlphaComponent(0.32).cgColor)
                    ctx.setLineWidth(0.75)
                    ctx.addPath(bgPath.cgPath)
                    ctx.strokePath()
                }
            }

            // 2b. Custom HighlightRule soft rounded background tint runs
            if !config.highlightRules.isEmpty {
                let runs = CTLineGetGlyphRuns(line) as NSArray
                for r in 0..<runs.count {
                    let run = runs[r] as! CTRun
                    let attrs = CTRunGetAttributes(run) as NSDictionary
                    guard let hiColor = attrs[NSAttributedString.Key.novelRuleHighlightBackgroundColor] as? UIColor else {
                        continue
                    }
                    let runRange = CTRunGetStringRange(run)
                    guard runRange.length > 0 else { continue }
                    let startX = origin.x + CTLineGetOffsetForStringIndex(line, runRange.location, nil)
                    let endX = origin.x + CTLineGetOffsetForStringIndex(line, runRange.location + runRange.length, nil)
                    var rAscent: CGFloat = 0
                    var rDescent: CGFloat = 0
                    var rLeading: CGFloat = 0
                    _ = CTRunGetTypographicBounds(run, CFRange(location: 0, length: 0), &rAscent, &rDescent, &rLeading)
                    let pill = CGRect(
                        x: startX - 1.5,
                        y: origin.y - rDescent - 1.0,
                        width: max(4, (endX - startX) + 3.0),
                        height: rAscent + rDescent + 2.5
                    )
                    ctx.setFillColor(hiColor.withAlphaComponent(config.resolvedIsDark ? 0.28 : 0.20).cgColor)
                    ctx.addPath(UIBezierPath(roundedRect: pill, cornerRadius: 4).cgPath)
                    ctx.fillPath()
                }
            }

            // 3. Paragraph comment bubble framing (capsule / stamp)
            if cStyle.bubbleStyle == .capsule || cStyle.bubbleStyle == .stamp {
                let runs = CTLineGetGlyphRuns(line) as NSArray
                for r in 0..<runs.count {
                    let run = runs[r] as! CTRun
                    let attrs = CTRunGetAttributes(run) as NSDictionary
                    guard (attrs[NSAttributedString.Key.novelCommentBubbleKind] as? String) == "paragraph" else {
                        continue
                    }
                    let runRange = CTRunGetStringRange(run)
                    guard runRange.length > 0 else { continue }
                    let startX = origin.x + CTLineGetOffsetForStringIndex(line, runRange.location, nil)
                    let endX = origin.x + CTLineGetOffsetForStringIndex(line, runRange.location + runRange.length, nil)
                    var rAscent: CGFloat = 0
                    var rDescent: CGFloat = 0
                    var rLeading: CGFloat = 0
                    _ = CTRunGetTypographicBounds(run, CFRange(location: 0, length: 0), &rAscent, &rDescent, &rLeading)

                    let insetX: CGFloat = cStyle.bubbleStyle == .capsule ? 2.5 : 1.5
                    let bRect = CGRect(
                        x: startX + insetX,
                        y: origin.y - rDescent - 1.5,
                        width: max(16, (endX - startX) - insetX * 2),
                        height: rAscent + rDescent + 3.5
                    )
                    let cornerRadius: CGFloat = cStyle.bubbleStyle == .stamp
                        ? CGFloat(min(cStyle.bubbleCornerRadius, 4))
                        : CGFloat(min(max(cStyle.bubbleCornerRadius, 4), bRect.height * 0.5))
                    let path = UIBezierPath(roundedRect: bRect, cornerRadius: cornerRadius)

                    if cStyle.bubbleStyle == .capsule {
                        ctx.setFillColor(bubbleFill.cgColor)
                        ctx.addPath(path.cgPath)
                        ctx.fillPath()
                    } else {
                        ctx.setFillColor(bubbleFill.withAlphaComponent(0.08).cgColor)
                        ctx.addPath(path.cgPath)
                        ctx.fillPath()
                    }
                    ctx.setStrokeColor(bubbleBorder.cgColor)
                    ctx.setLineWidth(cStyle.bubbleStyle == .stamp ? 1.1 : 0.75)
                    ctx.addPath(path.cgPath)
                    ctx.strokePath()
                }
            }
        }
    }

    static func commentAnchorID(
        at point: CGPoint,
        frame: CTFrame,
        attributedText: NSAttributedString,
        drawRect: CGRect,
        safeTop: CGFloat
    ) -> String? {
        guard attributedText.length > 0 else { return nil }
        let localX = point.x - drawRect.minX
        let localY = (safeTop + drawRect.minY + drawRect.height) - point.y
        guard localX >= -12, localX <= drawRect.width + 24,
              localY >= -12, localY <= drawRect.height + 12 else {
            return nil
        }

        let lines = CTFrameGetLines(frame) as NSArray
        let lineCount = lines.count
        guard lineCount > 0 else { return nil }

        var origins = [CGPoint](repeating: .zero, count: lineCount)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)

        for i in 0..<lineCount {
            let line = lines[i] as! CTLine
            let origin = origins[i]
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            let lineWidth = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)

            let minY = origin.y - descent - 8
            let maxY = origin.y + ascent + 8
            guard localY >= minY && localY <= maxY else { continue }
            guard localX >= origin.x - 10 && localX <= origin.x + lineWidth + 24 else { continue }

            let lineRange = CTLineGetStringRange(line)
            guard lineRange.length > 0 else { continue }
            let rawIdx = CTLineGetStringIndexForPosition(line, CGPoint(x: max(0, localX - origin.x), y: 0))
            let minIdx = max(0, lineRange.location)
            let maxIdx = min(attributedText.length - 1, lineRange.location + lineRange.length - 1)
            guard minIdx <= maxIdx else { continue }

            let baseIdx = min(max(rawIdx, minIdx), maxIdx)
            for delta in [0, -1, 1, -2, 2, -3, 3, -4, 4] {
                let candidate = baseIdx + delta
                guard candidate >= minIdx && candidate <= maxIdx else { continue }
                if let anchorID = attributedText.attribute(.novelCommentAnchorID, at: candidate, effectiveRange: nil) as? String {
                    return anchorID
                }
            }
        }
        return nil
    }

    /// Maps a point to a UTF-16 character index in the page's attributed string.
    ///
    /// Uses the same coordinate convention as `paragraphIndex` (CoreText's Y is flipped via
    /// `safeTop + drawRect.minY + height`) and `CTLineGetStringIndexForPosition` for sub-line
    /// precision. Returns nil outside the drawn text so a tap in the margin never selects text.
    static func characterIndex(
        at point: CGPoint,
        frame: CTFrame,
        attributedText: NSAttributedString,
        drawRect: CGRect,
        safeTop: CGFloat
    ) -> Int? {
        guard attributedText.length > 0 else { return nil }
        let localX = point.x - drawRect.minX
        let localY = (safeTop + drawRect.minY + drawRect.height) - point.y
        guard localX >= -12, localX <= drawRect.width + 12,
              localY >= -12, localY <= drawRect.height + 12 else { return nil }

        let lines = CTFrameGetLines(frame) as NSArray
        let lineCount = lines.count
        guard lineCount > 0 else { return nil }
        var origins = [CGPoint](repeating: .zero, count: lineCount)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)

        for i in 0..<lineCount {
            let line = lines[i] as! CTLine
            let origin = origins[i]
            var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
            _ = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
            let minY = origin.y - descent - 10
            let maxY = origin.y + ascent + 10
            guard localY >= minY, localY <= maxY else { continue }

            // CTLineGetStringIndexForPosition expects a point in line-local coordinates (relative
            // to the line origin), not global page coordinates.
            let linePoint = CGPoint(x: localX - origin.x, y: localY - origin.y)
            let index = CTLineGetStringIndexForPosition(line, linePoint)
            guard index != kCFNotFound else { return nil }
            return min(max(0, index), attributedText.length)
        }
        return nil
    }

    static func paragraphIndex(
        at point: CGPoint,
        frame: CTFrame,
        attributedText: NSAttributedString,
        drawRect: CGRect,
        safeTop: CGFloat
    ) -> Int? {
        guard attributedText.length > 0 else { return nil }
        let localX = point.x - drawRect.minX
        let localY = (safeTop + drawRect.minY + drawRect.height) - point.y
        guard localX >= -12, localX <= drawRect.width + 12,
              localY >= -12, localY <= drawRect.height + 12 else {
            return nil
        }

        let lines = CTFrameGetLines(frame) as NSArray
        let lineCount = lines.count
        guard lineCount > 0 else { return nil }

        var origins = [CGPoint](repeating: .zero, count: lineCount)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)

        for i in 0..<lineCount {
            let line = lines[i] as! CTLine
            let origin = origins[i]
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            _ = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)

            let minY = origin.y - descent - 10
            let maxY = origin.y + ascent + 10
            guard localY >= minY && localY <= maxY else { continue }

            let runs = CTLineGetGlyphRuns(line) as NSArray
            for r in 0..<runs.count {
                let run = runs[r] as! CTRun
                let attrs = CTRunGetAttributes(run) as NSDictionary
                if let paraIdx = attrs[NSAttributedString.Key.novelParagraphIndex] as? Int {
                    return paraIdx
                }
            }
        }
        return nil
    }
}

/// UIKit UIPageViewController bridge supporting full-screen pageCurl (仿真) and scroll (平移) modes
/// with seamless cross-chapter swipe turning, custom tap-zone layouts, double-sided paper curl backface,
/// and CoreText long-press paragraph selection.
struct ReaderPageViewControllerRepresentable: UIViewControllerRepresentable {
    let transitionStyle: UIPageViewController.TransitionStyle
    var bookTitle: String = ""
    let chapterTitle: String
    let chapterProgressText: String
    let fullAttributedText: NSAttributedString
    let slices: [PageSlice]
    let currentPageIndex: Int
    let config: ReaderTypographyConfig
    let renderToken: UUID

    var hasPreviousChapter: Bool = false
    var hasNextChapter: Bool = false
    var previousChapterLastPage: AdjacentPagePreview? = nil
    var nextChapterFirstPage: AdjacentPagePreview? = nil
    var tapPagingLayout: TapPagingLayout = .standard
    var tapZones: TapZoneConfiguration = TapZonePreset.classic.configuration
    var highlightedParagraphIndex: Int? = nil
    var paragraphHighlights: [Int: String] = [:]
    var ttsSpokenParagraphIndex: Int? = nil

    let onPageChanged: (Int) -> Void
    let onRequestNextChapter: () -> Void
    let onRequestPreviousChapter: () -> Void
    let onToggleHUD: () -> Void
    var onSelectCommentAnchor: ((String) -> Void)? = nil
    var onLongPressParagraph: ((Int) -> Void)? = nil
    var onAvailableViewportSizeChanged: ((CGSize) -> Void)? = nil
    var onToggleBookmark: (() -> Void)? = nil
    var onToggleTheme: (() -> Void)? = nil
    var onShowAICompanion: (() -> Void)? = nil
    var onChangeBrightness: ((Double) -> Void)? = nil
    /// Double-tap word selection: receives the selected text, the page plain text and the UTF-16 range.
    var onSelectText: ((String, String, ReaderTextSelection) -> Void)? = nil
    /// True while a selection is active, so page-turn taps are suppressed until it is dismissed.
    var hasActiveTextSelection: Bool = false

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIViewController(context: Context) -> UIPageViewController {
        let options: [UIPageViewController.OptionsKey: Any]? = transitionStyle == .scroll
            ? [.interPageSpacing: 12]
            : [.spineLocation: NSNumber(value: UIPageViewController.SpineLocation.min.rawValue)]

        let pvc = ReaderHostPageViewController(
            transitionStyle: transitionStyle,
            navigationOrientation: .horizontal,
            options: options
        )
        pvc.onAvailableSizeChanged = { [weak coord = context.coordinator] size in
            Task { @MainActor in
                coord?.parent.onAvailableViewportSizeChanged?(size)
                if let coord {
                    coord.prewarmAdjacentPages(around: coord.lastDisplayedPage)
                }
            }
        }
        pvc.dataSource = context.coordinator
        pvc.delegate = context.coordinator
        pvc.isDoubleSided = (transitionStyle == .pageCurl)
        let hasWallpaper = (config.paperBackgroundImageFilename?.isEmpty == false)
        let containerBg = hasWallpaper ? UIColor.clear : config.resolvedBackgroundUIColor
        pvc.view.backgroundColor = containerBg
        pvc.view.isOpaque = !hasWallpaper
        pvc.view.clipsToBounds = true

        var panGestures: [UIGestureRecognizer] = []
        for recognizer in pvc.gestureRecognizers {
            if recognizer is UITapGestureRecognizer {
                recognizer.isEnabled = false
            } else if recognizer is UIPanGestureRecognizer {
                panGestures.append(recognizer)
            }
        }

        let longPress = UILongPressGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleLongPress(_:))
        )
        longPress.minimumPressDuration = 0.42
        pvc.view.addGestureRecognizer(longPress)

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.cancelsTouchesInView = true
        for pan in panGestures {
            tap.require(toFail: pan)
        }
        tap.require(toFail: longPress)
        pvc.view.addGestureRecognizer(tap)

        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        // Let the double-tap win before a single tap turns the page.
        tap.require(toFail: doubleTap)
        pvc.view.addGestureRecognizer(doubleTap)

        context.coordinator.pageViewController = pvc
        let initialVC = context.coordinator.makePageVC(at: currentPageIndex)
        initialVC.setHighlightedParagraphIndex(highlightedParagraphIndex)
        initialVC.setParagraphHighlights(paragraphHighlights)
        initialVC.setTTSSpokenParagraphIndex(ttsSpokenParagraphIndex)
        pvc.setViewControllers([initialVC], direction: .forward, animated: false)
        context.coordinator.lastRenderToken = renderToken
        context.coordinator.lastDisplayedPage = currentPageIndex
        context.coordinator.lastObservedSwiftUIPage = currentPageIndex
        context.coordinator.prewarmAdjacentPages(around: currentPageIndex)
        return pvc
    }

    func updateUIViewController(_ uiViewController: UIPageViewController, context: Context) {
        let coord = context.coordinator
        coord.parent = self
        let hasWallpaper = (config.paperBackgroundImageFilename?.isEmpty == false)
        let containerBg = hasWallpaper ? UIColor.clear : config.resolvedBackgroundUIColor
        uiViewController.view.backgroundColor = containerBg
        uiViewController.view.isOpaque = !hasWallpaper
        uiViewController.view.clipsToBounds = true
        uiViewController.view.superview?.backgroundColor = containerBg
        uiViewController.view.superview?.clipsToBounds = true

        if let currentVC = uiViewController.viewControllers?.first as? ReaderPageContentViewController {
            currentVC.setHighlightedParagraphIndex(highlightedParagraphIndex)
            currentVC.setParagraphHighlights(paragraphHighlights)
            currentVC.setTTSSpokenParagraphIndex(ttsSpokenParagraphIndex)
        }

        let safePage = min(max(0, currentPageIndex), max(0, slices.count - 1))
        coord.syncFromSwiftUI(page: safePage, token: renderToken)
    }

    @MainActor
    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        var parent: ReaderPageViewControllerRepresentable
        weak var pageViewController: UIPageViewController?
        var lastRenderToken = UUID()
        var lastDisplayedPage = 0
        var lastObservedSwiftUIPage: Int?
        var isTransitioning = false
        private var transitionGeneration: UInt64 = 0
        private var pendingNavigation: (page: Int, token: UUID)?
        private var emittedPagesQueue: [Int] = []
        private var queuedTapDirection: UIPageViewController.NavigationDirection?

        func recordDesiredNavigation(page: Int, token: UUID) {
            pendingNavigation = (page, token)
        }

        /// Distinguishes genuine external SwiftUI jumps (TOC, scrubber, chapter load) from
        /// delayed echoes of our own rapid `onPageChanged` callbacks or unrelated HUD re-renders.
        func syncFromSwiftUI(page: Int, token: UUID) {
            if token != lastRenderToken {
                emittedPagesQueue.removeAll()
                queuedTapDirection = nil
                lastObservedSwiftUIPage = page
                recordDesiredNavigation(page: page, token: token)
                applyPendingNavigationIfNeeded()
                return
            }

            if let idx = emittedPagesQueue.firstIndex(of: page) {
                emittedPagesQueue.removeSubrange(0...idx)
                lastObservedSwiftUIPage = page
                return
            }

            if page == lastDisplayedPage {
                lastObservedSwiftUIPage = page
                return
            }

            // Same SwiftUI page as before (e.g. HUD/clock re-render while a turn is in flight): ignore.
            if page == lastObservedSwiftUIPage {
                return
            }

            emittedPagesQueue.removeAll()
            queuedTapDirection = nil
            lastObservedSwiftUIPage = page
            recordDesiredNavigation(page: page, token: token)
            applyPendingNavigationIfNeeded()
        }

        private func emitPageChanged(_ page: Int) {
            emittedPagesQueue.append(page)
            if emittedPagesQueue.count > 16 {
                emittedPagesQueue.removeFirst(emittedPagesQueue.count - 16)
            }
            parent.onPageChanged(page)
        }

        func applyPendingNavigationIfNeeded() {
            guard !isTransitioning else { return }
            if let pending = pendingNavigation {
                pendingNavigation = nil
                let isSameChapter = (lastRenderToken == pending.token)
                if lastDisplayedPage == pending.page && isSameChapter {
                    drainQueuedTapIfNeeded()
                    return
                }
                lastRenderToken = pending.token
                let direction: UIPageViewController.NavigationDirection = pending.page >= lastDisplayedPage ? .forward : .reverse
                // `animated` is false for a chapter hand-off because the curl into the preview page
                // already ran; this just swaps in the real page, which looks identical on screen.
                let animated = isSameChapter && abs(pending.page - lastDisplayedPage) == 1
                navigate(to: pending.page, direction: direction, animated: animated)
                return
            }
            drainQueuedTapIfNeeded()
        }

        private func drainQueuedTapIfNeeded() {
            guard !isTransitioning, let dir = queuedTapDirection else { return }
            queuedTapDirection = nil
            switch dir {
            case .forward:
                goToNextPage()
            case .reverse:
                goToPreviousPage()
            @unknown default:
                break
            }
        }

        init(parent: ReaderPageViewControllerRepresentable) {
            self.parent = parent
        }

        func makePageVC(at index: Int) -> ReaderPageContentViewController {
            let safeIndex = min(max(0, index), max(0, parent.slices.count - 1))
            let sliceText: NSAttributedString
            if parent.slices.indices.contains(safeIndex),
               NSMaxRange(parent.slices[safeIndex].range) <= parent.fullAttributedText.length {
                sliceText = TextPaginator.pageAttributedSubstring(
                    from: parent.fullAttributedText,
                    range: parent.slices[safeIndex].range
                )
            } else {
                sliceText = parent.fullAttributedText
            }
            let vc = ReaderPageContentViewController(
                pageIndex: safeIndex,
                pageCount: max(1, parent.slices.count),
                bookTitle: parent.bookTitle,
                chapterTitle: parent.chapterTitle,
                chapterProgressText: parent.chapterProgressText,
                pageAttributedText: sliceText,
                config: parent.config,
                boundaryRole: .current,
                fallbackSafeAreaInsets: pageViewController?.view.safeAreaInsets ?? .zero,
                renderToken: parent.renderToken
            )
            vc.setHighlightedParagraphIndex(parent.highlightedParagraphIndex)
            vc.setParagraphHighlights(parent.paragraphHighlights)
            vc.setTTSSpokenParagraphIndex(parent.ttsSpokenParagraphIndex)
            preLayoutIfPossible(vc)
            return vc
        }

        func prewarmAdjacentPages(around pageIndex: Int) {
            guard let pvc = pageViewController,
                  pvc.view.bounds.width > 10,
                  pvc.view.bounds.height > 10 else { return }
            let scale = pvc.view.window?.screen.scale
                ?? (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.screen.scale
                ?? 2.0
            let sa = pvc.view.safeAreaInsets
            ReaderPageRenderCache.shared.prewarmPages(
                around: pageIndex,
                renderToken: parent.renderToken,
                fullAttributedText: parent.fullAttributedText,
                slices: parent.slices,
                config: parent.config,
                size: pvc.view.bounds.size,
                scale: scale,
                safeTop: sa.top,
                safeBottom: sa.bottom,
                paragraphHighlights: parent.paragraphHighlights
            )
        }

        private func preLayoutIfPossible(_ vc: UIViewController) {
            guard let bounds = pageViewController?.view.bounds, bounds.width > 10, bounds.height > 10 else { return }
            vc.view.frame = CGRect(origin: .zero, size: bounds.size)
            vc.view.layoutIfNeeded()
        }

        private func makeAdjacentBoundaryVC(role: ReaderPageBoundaryRole) -> ReaderPageContentViewController? {
            let vc: ReaderPageContentViewController
            switch role {
            case .current:
                return nil
            case .nextChapter:
                guard parent.hasNextChapter else { return nil }
                if let preview = parent.nextChapterFirstPage {
                    vc = ReaderPageContentViewController(
                        pageIndex: preview.pageIndex,
                        pageCount: preview.pageCount,
                        bookTitle: parent.bookTitle,
                        chapterTitle: preview.chapterTitle,
                        chapterProgressText: preview.chapterProgressText,
                        pageAttributedText: preview.pageAttributedText,
                        config: parent.config,
                        boundaryRole: .nextChapter,
                        fallbackSafeAreaInsets: pageViewController?.view.safeAreaInsets ?? .zero
                    )
                } else {
                    let loadingAttr = NSAttributedString(
                        string: "\n\n正在加载下一章...",
                        attributes: [
                            .font: parent.config.resolvedUIFont(size: parent.config.fontSize, weight: .regular),
                            .foregroundColor: parent.config.resolvedSecondaryUIColor
                        ]
                    )
                    vc = ReaderPageContentViewController(
                        pageIndex: 0,
                        pageCount: 1,
                        chapterTitle: "即将进入下一章",
                        chapterProgressText: parent.chapterProgressText,
                        pageAttributedText: loadingAttr,
                        config: parent.config,
                        boundaryRole: .nextChapter
                    )
                }

            case .previousChapter:
                guard parent.hasPreviousChapter else { return nil }
                if let preview = parent.previousChapterLastPage {
                    vc = ReaderPageContentViewController(
                        pageIndex: preview.pageIndex,
                        pageCount: preview.pageCount,
                        bookTitle: parent.bookTitle,
                        chapterTitle: preview.chapterTitle,
                        chapterProgressText: preview.chapterProgressText,
                        pageAttributedText: preview.pageAttributedText,
                        config: parent.config,
                        boundaryRole: .previousChapter,
                        fallbackSafeAreaInsets: pageViewController?.view.safeAreaInsets ?? .zero
                    )
                } else {
                    let loadingAttr = NSAttributedString(
                        string: "\n\n正在返回上一章...",
                        attributes: [
                            .font: parent.config.resolvedUIFont(size: parent.config.fontSize, weight: .regular),
                            .foregroundColor: parent.config.resolvedSecondaryUIColor
                        ]
                    )
                    vc = ReaderPageContentViewController(
                        pageIndex: 0,
                        pageCount: 1,
                        chapterTitle: "即将返回上一章",
                        chapterProgressText: parent.chapterProgressText,
                        pageAttributedText: loadingAttr,
                        config: parent.config,
                        boundaryRole: .previousChapter
                    )
                }
            }
            preLayoutIfPossible(vc)
            return vc
        }

        private func makeBackVC(
            for frontVC: ReaderPageContentViewController,
            boundaryRole: ReaderPageBoundaryRole = .current
        ) -> ReaderPageBackViewController {
            let mirrored = frontVC.makeMirroredBackImage()
            let back = ReaderPageBackViewController(
                frontPageIndex: frontVC.pageIndex,
                config: parent.config,
                mirroredImage: mirrored,
                boundaryRole: boundaryRole
            )
            preLayoutIfPossible(back)
            return back
        }

        func pageViewController(
            _ pageViewController: UIPageViewController,
            viewControllerBefore viewController: UIViewController
        ) -> UIViewController? {
            if parent.transitionStyle == .pageCurl {
                if let backVC = viewController as? ReaderPageBackViewController {
                    if backVC.boundaryRole == .previousChapter {
                        return makeAdjacentBoundaryVC(role: .previousChapter)
                    }
                    return makePageVC(at: backVC.frontPageIndex)
                }
                if let frontVC = viewController as? ReaderPageContentViewController {
                    guard frontVC.boundaryRole == .current else { return nil }
                    if frontVC.pageIndex > 0 {
                        let prevFront = makePageVC(at: frontVC.pageIndex - 1)
                        prevFront.view.frame = pageViewController.view.bounds
                        prevFront.view.layoutIfNeeded()
                        return makeBackVC(for: prevFront, boundaryRole: .current)
                    } else if let prevChapterVC = makeAdjacentBoundaryVC(role: .previousChapter) {
                        prevChapterVC.view.frame = pageViewController.view.bounds
                        prevChapterVC.view.layoutIfNeeded()
                        return makeBackVC(for: prevChapterVC, boundaryRole: .previousChapter)
                    }
                }
                return nil
            }

            guard let pageVC = viewController as? ReaderPageContentViewController,
                  pageVC.boundaryRole == .current else { return nil }
            if pageVC.pageIndex > 0 {
                return makePageVC(at: pageVC.pageIndex - 1)
            }
            return makeAdjacentBoundaryVC(role: .previousChapter)
        }

        func pageViewController(
            _ pageViewController: UIPageViewController,
            viewControllerAfter viewController: UIViewController
        ) -> UIViewController? {
            if parent.transitionStyle == .pageCurl {
                if let frontVC = viewController as? ReaderPageContentViewController {
                    guard frontVC.boundaryRole == .current else { return nil }
                    if frontVC.pageIndex + 1 < parent.slices.count {
                        return makeBackVC(for: frontVC, boundaryRole: .current)
                    } else if parent.hasNextChapter {
                        return makeBackVC(for: frontVC, boundaryRole: .nextChapter)
                    }
                    return nil
                }
                if let backVC = viewController as? ReaderPageBackViewController {
                    if backVC.boundaryRole == .nextChapter {
                        return makeAdjacentBoundaryVC(role: .nextChapter)
                    }
                    guard backVC.frontPageIndex + 1 < parent.slices.count else { return nil }
                    return makePageVC(at: backVC.frontPageIndex + 1)
                }
                return nil
            }

            guard let pageVC = viewController as? ReaderPageContentViewController,
                  pageVC.boundaryRole == .current else { return nil }
            if pageVC.pageIndex + 1 < parent.slices.count {
                return makePageVC(at: pageVC.pageIndex + 1)
            }
            return makeAdjacentBoundaryVC(role: .nextChapter)
        }

        func pageViewController(
            _ pageViewController: UIPageViewController,
            willTransitionTo pendingViewControllers: [UIViewController]
        ) {
            isTransitioning = true
            transitionGeneration &+= 1
        }

        func pageViewController(
            _ pageViewController: UIPageViewController,
            didFinishAnimating finished: Bool,
            previousViewControllers: [UIViewController],
            transitionCompleted completed: Bool
        ) {
            isTransitioning = false
            if completed,
               let currentVC = pageViewController.viewControllers?.first as? ReaderPageContentViewController {
                switch currentVC.boundaryRole {
                case .current:
                    lastDisplayedPage = currentVC.pageIndex
                    if pendingNavigation?.token == lastRenderToken {
                        pendingNavigation = nil
                    }
                    emitPageChanged(currentVC.pageIndex)
                    prewarmAdjacentPages(around: currentVC.pageIndex)
                case .nextChapter:
                    pendingNavigation = nil
                    queuedTapDirection = nil
                    parent.onRequestNextChapter()
                case .previousChapter:
                    pendingNavigation = nil
                    queuedTapDirection = nil
                    parent.onRequestPreviousChapter()
                }
            }
            applyPendingNavigationIfNeeded()
        }

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view, !parent.hasActiveTextSelection,
                  let onSelectText = parent.onSelectText,
                  let currentVC = pageViewController?.viewControllers?.first as? ReaderPageContentViewController else { return }
            let location = gesture.location(in: view)
            let pointInPage = currentVC.view.convert(location, from: view)
            guard let index = currentVC.characterIndex(at: pointInPage) else { return }
            let pageText = currentVC.selectionText
            let range = ReaderTextSelectionResolver.wordRange(at: index, in: pageText)
            let selected = ReaderTextSelectionResolver.selectedText(in: pageText, range: range)
            guard !selected.isEmpty else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            onSelectText(selected, pageText, range)
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view else { return }
            if parent.hasActiveTextSelection { return }
            let location = gesture.location(in: view)
            let width = view.bounds.width
            guard width > 0 else { return }

            if isTransitioning {
                // Queue at most one tap during an in-flight curl. Custom-grid actions are
                // resolved from the same point so the queued direction matches the configured cell.
                if location.x < width * 0.30 {
                    queuedTapDirection = (parent.tapPagingLayout == .standard) ? .reverse : .forward
                } else if location.x > width * 0.70 {
                    queuedTapDirection = (parent.tapPagingLayout == .leftHanded) ? .reverse : .forward
                }
                return
            }

            if let onSelectCommentAnchor = parent.onSelectCommentAnchor,
               let currentVC = pageViewController?.viewControllers?.first as? ReaderPageContentViewController {
                let pointInPage = currentVC.view.convert(location, from: view)
                if let anchorID = currentVC.commentAnchorID(at: pointInPage) {
                    onSelectCommentAnchor(anchorID)
                    return
                }
            }

            // Custom 3×3 grid takes precedence over the legacy 30/70 split.
            if let cell = TapZoneConfiguration.cell(at: location, in: view.bounds.size) {
                let action = parent.tapZones[cell.row, cell.column]
                let actions = TapZoneActions(
                    nextPage: { [weak self] in self?.goToNextPage() },
                    previousPage: { [weak self] in self?.goToPreviousPage() },
                    toggleHUD: parent.onToggleHUD,
                    toggleBookmark: { [weak self] in self?.parent.onToggleBookmark?() },
                    toggleTheme: { [weak self] in self?.parent.onToggleTheme?() },
                    showAICompanion: { [weak self] in self?.parent.onShowAICompanion?() },
                    changeBrightness: { [weak self] delta in self?.parent.onChangeBrightness?(delta) }
                )
                if actions.perform(action) { return }
            }

            if location.x < width * 0.30 {
                switch parent.tapPagingLayout {
                case .standard:
                    goToPreviousPage()
                case .oneHandForward, .leftHanded:
                    goToNextPage()
                }
            } else if location.x > width * 0.70 {
                switch parent.tapPagingLayout {
                case .standard, .oneHandForward:
                    goToNextPage()
                case .leftHanded:
                    goToPreviousPage()
                }
            } else {
                parent.onToggleHUD()
            }
        }

        @objc func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
            guard gesture.state == .began,
                  !isTransitioning,
                  let view = gesture.view,
                  let onLongPressParagraph = parent.onLongPressParagraph,
                  let currentVC = pageViewController?.viewControllers?.first as? ReaderPageContentViewController else {
                return
            }
            let location = gesture.location(in: view)
            let pointInPage = currentVC.view.convert(location, from: view)
            if let paraIdx = currentVC.paragraphIndex(at: pointInPage) {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                onLongPressParagraph(paraIdx)
            }
        }

        func navigate(
            to targetIndex: Int,
            direction: UIPageViewController.NavigationDirection,
            animated: Bool,
            completion: (() -> Void)? = nil
        ) {
            lastDisplayedPage = targetIndex
            transition(
                to: makePageVC(at: targetIndex),
                direction: direction,
                animated: animated,
                completion: completion
            )
        }

        /// Curls to an explicit page controller. Chapter hand-offs land on a preview page rather
        /// than an index inside `parent.slices`, so the destination must be passed in directly.
        private func transition(
            to targetVC: UIViewController,
            direction: UIPageViewController.NavigationDirection,
            animated: Bool,
            completion: (() -> Void)? = nil
        ) {
            guard let pvc = pageViewController else { return }
            let hasWallpaper = (parent.config.paperBackgroundImageFilename?.isEmpty == false)
            let containerBg = hasWallpaper ? UIColor.clear : parent.config.resolvedBackgroundUIColor
            pvc.view.backgroundColor = containerBg
            pvc.view.superview?.backgroundColor = containerBg

            let previousFront = pvc.viewControllers?.first as? ReaderPageContentViewController
            let backSource: ReaderPageContentViewController? = direction == .forward
                ? previousFront
                : (targetVC as? ReaderPageContentViewController)

            let controllers: [UIViewController]
            if animated && parent.transitionStyle == .pageCurl && pvc.isDoubleSided, let backSource {
                controllers = [targetVC, makeBackVC(for: backSource)]
            } else {
                controllers = [targetVC]
            }

            if animated {
                isTransitioning = true
                transitionGeneration &+= 1
                let gen = transitionGeneration
                pvc.setViewControllers(controllers, direction: direction, animated: true) { [weak self] _ in
                    guard let self, self.transitionGeneration == gen else { return }
                    self.isTransitioning = false
                    completion?()
                    self.prewarmAdjacentPages(around: self.lastDisplayedPage)
                    self.applyPendingNavigationIfNeeded()
                }
                // Safety watchdog: UIPageViewController(.pageCurl) can drop completion callbacks under rapid input.
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(550))
                    guard let self, self.isTransitioning, self.transitionGeneration == gen else { return }
                    self.isTransitioning = false
                    completion?()
                    self.prewarmAdjacentPages(around: self.lastDisplayedPage)
                    self.applyPendingNavigationIfNeeded()
                }
            } else {
                pvc.setViewControllers(controllers, direction: direction, animated: false)
                completion?()
                prewarmAdjacentPages(around: lastDisplayedPage)
            }
        }

        func goToPreviousPage() {
            if lastDisplayedPage > 0 {
                let target = lastDisplayedPage - 1
                navigate(to: target, direction: .reverse, animated: true) { [weak self] in
                    self?.emitPageChanged(target)
                }
                return
            }
            // First page of the chapter: curl into the previous chapter's last page so crossing a
            // chapter boundary reads as a page turn instead of an instant switch.
            if let currentPage = pageViewController?.viewControllers?.first as? ReaderPageContentViewController,
               currentPage.boundaryRole == .previousChapter {
                // Already sitting on the boundary page: request once, never curl a second time.
                parent.onRequestPreviousChapter()
                return
            }
            guard let previousChapterPage = makeAdjacentBoundaryVC(role: .previousChapter) else {
                parent.onRequestPreviousChapter()
                return
            }
            transition(to: previousChapterPage, direction: .reverse, animated: true) { [weak self] in
                self?.parent.onRequestPreviousChapter()
            }
        }

        func goToNextPage() {
            if lastDisplayedPage + 1 < parent.slices.count {
                let target = lastDisplayedPage + 1
                navigate(to: target, direction: .forward, animated: true) { [weak self] in
                    self?.emitPageChanged(target)
                }
                return
            }
            // Last page of the chapter: curl into the next chapter's first page (the real preview
            // when it is cached, a loading page otherwise) before asking for the chapter.
            if let currentPage = pageViewController?.viewControllers?.first as? ReaderPageContentViewController,
               currentPage.boundaryRole == .nextChapter {
                // Already sitting on the boundary page: request once, never curl a second time.
                parent.onRequestNextChapter()
                return
            }
            guard let nextChapterPage = makeAdjacentBoundaryVC(role: .nextChapter) else {
                parent.onRequestNextChapter()
                return
            }
            transition(to: nextChapterPage, direction: .forward, animated: true) { [weak self] in
                self?.parent.onRequestNextChapter()
            }
        }
    }
}

/// Reports the exact UIKit safe-area-adjusted page bounds (`bounds.height - safeAreaInsets.top - safeAreaInsets.bottom`)
/// so `TextPaginator.paginate` always matches `CoreTextPageView.draw(_:)` pixel-for-pixel.
private final class ReaderHostPageViewController: UIPageViewController {
    var onAvailableSizeChanged: ((CGSize) -> Void)?
    private var lastReportedSize: CGSize = .zero

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        reportAvailableSizeIfNeeded()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        reportAvailableSizeIfNeeded()
    }

    private func reportAvailableSizeIfNeeded() {
        let insets = view.safeAreaInsets
        let available = CGSize(
            width: view.bounds.width,
            height: max(80, view.bounds.height - insets.top - insets.bottom)
        )
        guard available.width > 40, available.height > 80 else { return }
        if abs(available.width - lastReportedSize.width) > 0.5 || abs(available.height - lastReportedSize.height) > 0.5 {
            lastReportedSize = available
            onAvailableSizeChanged?(available)
        }
    }
}
