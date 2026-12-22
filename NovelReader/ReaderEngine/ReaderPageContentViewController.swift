import UIKit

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
final class ReaderStatusTicker {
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
        self.snapshot = Snapshot(timeText: Self.clockFormatter.string(from: Date()), batteryLevel: 1.0, isCharging: false)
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

    private func startIfNeeded() {
        guard timer == nil else { return }
        UIDevice.current.isBatteryMonitoringEnabled = true
        snapshot = Self.sampleCurrent()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
    }

    private func stopIfIdle() {
        guard listeners.isEmpty else { return }
        timer?.invalidate()
        timer = nil
        UIDevice.current.isBatteryMonitoringEnabled = false
    }

    func register(owner: AnyObject, handler: @escaping () -> Void) {
        let wasEmpty = listeners.isEmpty
        listeners[ObjectIdentifier(owner)] = handler
        if wasEmpty {
            startIfNeeded()
        }
    }

    func unregister(owner: AnyObject) {
        listeners.removeValue(forKey: ObjectIdentifier(owner))
        stopIfIdle()
    }

    func unregisterByID(_ id: ObjectIdentifier) {
        listeners.removeValue(forKey: id)
        stopIfIdle()
    }

    private func refresh() {
        snapshot = Self.sampleCurrent()
        for handler in listeners.values {
            handler()
        }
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
    private var marginChromeContainer: UIView?
    private var headerLeftView: UIView?
    private var headerCenterView: UIView?
    private var headerRightView: UIView?
    private var headerDividerView: UIView?
    private var footerLeftView: UIView?
    private var footerCenterView: UIView?
    private var footerRightView: UIView?
    private var footerProgressTrackView: UIView?
    private var footerProgressFillView: UIView?
    private struct FreeWidgetViewEntry {
        let widget: ReaderFreeMarginWidget
        let view: UIView
        let progressFill: UIView?
    }
    private var freeWidgetEntries: [FreeWidgetViewEntry] = []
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
        NotificationCenter.default.removeObserver(self)
        let id = ObjectIdentifier(self)
        Task { @MainActor in
            ReaderStatusTicker.shared.unregisterByID(id)
        }
    }

    @objc private func handleMarginEditorVisibilityDidChange() {
        marginChromeContainer?.isHidden = ReaderMarginEditorSession.isActive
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

        let chromeContainer = UIView(frame: view.bounds)
        chromeContainer.backgroundColor = .clear
        chromeContainer.isUserInteractionEnabled = false
        chromeContainer.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        chromeContainer.isHidden = ReaderMarginEditorSession.isActive
        view.addSubview(chromeContainer)
        self.marginChromeContainer = chromeContainer

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleMarginEditorVisibilityDidChange),
            name: ReaderMarginEditorSession.visibilityDidChangeNotification,
            object: nil
        )

        let hf = config.headerFooterStyle
        if hf.layoutMode == .freeCanvas {
            for widget in hf.freeWidgets {
                let widgetOpacity = CGFloat(min(max(widget.opacity ?? hf.opacity, 0.15), 1.0))
                let widgetColor = config.resolvedTextUIColor.withAlphaComponent(widgetOpacity)
                let widgetFontSize = CGFloat(min(max(widget.fontSize ?? hf.fontSize, 8), 22))
                if widget.kind == .progressBar {
                    let track = UIView()
                    track.backgroundColor = config.resolvedTextUIColor.withAlphaComponent(0.12 * widgetOpacity / 0.55)
                    track.layer.cornerRadius = 1.5
                    track.isUserInteractionEnabled = false
                    let fill = UIView()
                    fill.backgroundColor = config.resolvedTextUIColor.withAlphaComponent(
                        min(1.0, (hf.progressBarStyle == .chapterTicks ? 0.52 : 0.40) * widgetOpacity / 0.55)
                    )
                    fill.layer.cornerRadius = 1.5
                    fill.isUserInteractionEnabled = false
                    track.addSubview(fill)
                    chromeContainer.addSubview(track)
                    freeWidgetEntries.append(FreeWidgetViewEntry(widget: widget, view: track, progressFill: fill))
                } else if let slot = widget.kind.marginSlot {
                    let align: NSTextAlignment = switch widget.anchor {
                    case .leading: .left
                    case .center: .center
                    case .trailing: .right
                    }
                    if let slotView = makeMarginSlotView(slot, alignment: align, fontSize: widgetFontSize, color: widgetColor) {
                        slotView.isUserInteractionEnabled = false
                        chromeContainer.addSubview(slotView)
                        freeWidgetEntries.append(FreeWidgetViewEntry(widget: widget, view: slotView, progressFill: nil))
                    }
                }
            }
        } else {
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
                chromeContainer.addSubview(v)
            }

            if hf.showHeaderDivider {
                let divider = UIView()
                divider.backgroundColor = marginColor.withAlphaComponent(0.28)
                divider.isUserInteractionEnabled = false
                chromeContainer.addSubview(divider)
                self.headerDividerView = divider
            }

            if hf.progressBarStyle != .hidden {
                let track = UIView()
                track.backgroundColor = config.resolvedTextUIColor.withAlphaComponent(0.10)
                track.layer.cornerRadius = 1
                track.isUserInteractionEnabled = false
                let fill = UIView()
                fill.backgroundColor = config.resolvedTextUIColor.withAlphaComponent(hf.progressBarStyle == .chapterTicks ? 0.50 : 0.36)
                fill.layer.cornerRadius = 1
                fill.isUserInteractionEnabled = false
                track.addSubview(fill)
                chromeContainer.addSubview(track)
                self.footerProgressTrackView = track
                self.footerProgressFillView = fill
            }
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

        func wrapCapsuleIfNeeded(_ child: UIView) -> UIView {
            guard config.headerFooterStyle.chromeStyle == .glassCapsule else {
                return child
            }
            let padX: CGFloat = 8
            let padY: CGFloat = 2.5
            let pill = UIView(frame: CGRect(
                x: 0,
                y: 0,
                width: child.bounds.width + padX * 2,
                height: child.bounds.height + padY * 2
            ))
            pill.backgroundColor = config.resolvedTextUIColor.withAlphaComponent(0.065)
            pill.layer.cornerRadius = pill.bounds.height * 0.5
            pill.clipsToBounds = true
            child.frame = CGRect(x: padX, y: padY, width: child.bounds.width, height: child.bounds.height)
            pill.addSubview(child)
            return pill
        }

        switch slot {
        case .none:
            return nil
        case .bookTitle:
            let text = bookTitle.isEmpty ? chapterTitle : bookTitle
            return text.isEmpty ? nil : wrapCapsuleIfNeeded(makeLabel(text))
        case .chapterTitle:
            return chapterTitle.isEmpty ? nil : wrapCapsuleIfNeeded(makeLabel(chapterTitle))
        case .progressPercent:
            return wrapCapsuleIfNeeded(makeLabel(chapterProgressText, monospaced: true))
        case .pageNumber:
            return wrapCapsuleIfNeeded(makeLabel("\(pageIndex + 1) / \(max(1, pageCount))", monospaced: true))
        case .time:
            guard config.showFooterTimeAndBattery else { return nil }
            let clock = makeLabel("00:00", monospaced: true)
            timeLabels.append(clock)
            return wrapCapsuleIfNeeded(clock)
        case .battery:
            guard config.showFooterTimeAndBattery else { return nil }
            let battery = ReaderBatteryIconView(frame: CGRect(x: 0, y: 0, width: 21, height: 10))
            battery.inkColor = color
            batteryIcons.append(battery)
            return wrapCapsuleIfNeeded(battery)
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
            return wrapCapsuleIfNeeded(container)
        }
    }

    private func applyTickerSnapshot(_ snap: ReaderStatusTicker.Snapshot) {
        var needsRelayout = false
        for label in timeLabels {
            if label.text != snap.timeText {
                label.text = snap.timeText
                label.sizeToFit()
                needsRelayout = true
            }
        }
        for icon in batteryIcons {
            if abs(icon.level - snap.batteryLevel) > 0.005 || icon.isCharging != snap.isCharging {
                icon.level = snap.batteryLevel
                icon.isCharging = snap.isCharging
            }
        }
        if needsRelayout && config.headerFooterStyle.layoutMode == .freeCanvas {
            layoutMarginBars()
        }
    }

    private func resolvedSafeInsets() -> UIEdgeInsets {
        let sa = viewIfLoaded?.safeAreaInsets ?? .zero
        if viewIfLoaded?.window != nil && (sa.top > 0 || sa.bottom > 0 || sa.left > 0 || sa.right > 0) {
            return sa
        }
        return UIEdgeInsets(
            top: sa.top > 0 ? sa.top : fallbackSafeAreaInsets.top,
            left: sa.left > 0 ? sa.left : fallbackSafeAreaInsets.left,
            bottom: sa.bottom > 0 ? sa.bottom : fallbackSafeAreaInsets.bottom,
            right: sa.right > 0 ? sa.right : fallbackSafeAreaInsets.right
        )
    }

    private func layoutMarginBars() {
        let bounds = view.bounds
        guard bounds.width > 20, bounds.height > 40 else { return }
        let safeInsets = resolvedSafeInsets()
        let safeTop = safeInsets.top
        let safeBottom = safeInsets.bottom
        let margins = ReaderPageRenderCache.effectiveHorizontalMargins(
            config: config,
            safeLeft: safeInsets.left,
            safeRight: safeInsets.right
        )
        let leftMargin = margins.left
        let rightMargin = margins.right
        if config.headerFooterStyle.layoutMode == .freeCanvas {
            let canvasMetrics = ReaderMarginLayoutEngine.CanvasMetrics.make(
                boundsSize: bounds.size,
                safeInsets: safeInsets,
                leftMargin: leftMargin,
                rightMargin: rightMargin
            )
            let progressFraction = CGFloat(pageIndex + 1) / CGFloat(max(1, pageCount))
            for entry in freeWidgetEntries {
                let targetView = entry.view
                targetView.transform = .identity
                let naturalSize: CGSize
                if entry.widget.kind == .progressBar {
                    let h: CGFloat = config.headerFooterStyle.progressBarStyle == .chapterTicks ? 3.0 : 2.0
                    naturalSize = CGSize(width: canvasMetrics.usableWidth, height: h)
                } else {
                    let fitted = targetView.sizeThatFits(CGSize(width: canvasMetrics.usableWidth, height: 60))
                    naturalSize = CGSize(
                        width: max(fitted.width, targetView.bounds.width),
                        height: max(fitted.height, targetView.bounds.height)
                    )
                }
                let placed = ReaderMarginLayoutEngine.placement(
                    for: entry.widget,
                    naturalSize: naturalSize,
                    in: canvasMetrics
                )
                targetView.bounds = CGRect(origin: .zero, size: placed.unrotatedSize)
                targetView.center = placed.center
                if abs(entry.widget.rotationDegrees) > 0.1 {
                    targetView.transform = CGAffineTransform(
                        rotationAngle: CGFloat(entry.widget.rotationDegrees * .pi / 180.0)
                    )
                }
                if let fill = entry.progressFill {
                    fill.frame = CGRect(
                        x: 0,
                        y: 0,
                        width: max(4, placed.unrotatedSize.width * min(1, max(0, progressFraction))),
                        height: placed.unrotatedSize.height
                    )
                }
            }
            return
        }

        let contentW = max(20, bounds.width - leftMargin - rightMargin)
        let headerY = safeTop + 6
        let footerBottom = bounds.height - safeBottom - 6

        if let v = headerLeftView {
            let s = v.bounds.size
            let w = min(s.width, contentW * (headerCenterView != nil ? 0.32 : (headerRightView != nil ? 0.62 : 1.0)))
            v.frame = CGRect(x: leftMargin, y: headerY, width: w, height: s.height)
        }
        if let v = headerCenterView {
            let s = v.bounds.size
            let w = min(s.width, contentW * 0.52)
            v.frame = CGRect(x: leftMargin + (contentW - w) * 0.5, y: headerY, width: w, height: s.height)
        }
        if let v = headerRightView {
            let s = v.bounds.size
            let w = min(s.width, contentW * (headerCenterView != nil ? 0.32 : (headerLeftView != nil ? 0.36 : 1.0)))
            v.frame = CGRect(x: bounds.width - rightMargin - w, y: headerY, width: w, height: s.height)
        }
        if let divider = headerDividerView {
            let marginFontSize = CGFloat(min(max(config.headerFooterStyle.fontSize, 9), 15))
            divider.frame = CGRect(x: leftMargin, y: safeTop + marginFontSize + 15, width: contentW, height: 0.6)
        }

        if let v = footerLeftView {
            let s = v.bounds.size
            v.frame = CGRect(x: leftMargin, y: footerBottom - s.height, width: min(s.width, contentW * (footerCenterView != nil ? 0.32 : 0.45)), height: s.height)
        }
        if let v = footerCenterView {
            let s = v.bounds.size
            let w = min(s.width, contentW * 0.45)
            v.frame = CGRect(x: leftMargin + (contentW - w) * 0.5, y: footerBottom - s.height, width: w, height: s.height)
        }
        if let v = footerRightView {
            let s = v.bounds.size
            let w = min(s.width, contentW * (footerCenterView != nil ? 0.32 : 0.45))
            v.frame = CGRect(x: bounds.width - rightMargin - w, y: footerBottom - s.height, width: w, height: s.height)
        }
        if let track = footerProgressTrackView, let fill = footerProgressFillView {
            let trackH: CGFloat = config.headerFooterStyle.progressBarStyle == .chapterTicks ? 2.0 : 1.5
            let trackY = min(bounds.height - max(4, safeBottom * 0.45), footerBottom + 4)
            track.frame = CGRect(x: leftMargin, y: trackY, width: contentW, height: trackH)
            let progressFraction = CGFloat(pageIndex + 1) / CGFloat(max(1, pageCount))
            fill.frame = CGRect(x: 0, y: 0, width: max(4, contentW * min(1, max(0, progressFraction))), height: trackH)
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
        for column in entry.columns {
            if let anchorID = CoreTextPageRenderer.commentAnchorID(
                at: pointInView,
                frame: column.ctFrame,
                attributedText: pageAttributedText,
                drawRect: column.drawRect,
                safeTop: entry.safeTop
            ) {
                return anchorID
            }
        }
        return nil
    }

    /// Hit-tests which 0-based body paragraph lies under a long-press point.
    func paragraphIndex(at pointInView: CGPoint) -> Int? {
        guard let entry = renderedEntry else { return nil }
        for column in entry.columns {
            if let paraIndex = CoreTextPageRenderer.paragraphIndex(
                at: pointInView,
                frame: column.ctFrame,
                attributedText: pageAttributedText,
                drawRect: column.drawRect,
                safeTop: entry.safeTop
            ) {
                return paraIndex
            }
        }
        return nil
    }

    /// Hit-tests the UTF-16 character index under a point, for word selection.
    func characterIndex(at pointInView: CGPoint) -> Int? {
        guard let entry = renderedEntry else { return nil }
        for column in entry.columns {
            if let charIdx = CoreTextPageRenderer.characterIndex(
                at: pointInView,
                frame: column.ctFrame,
                attributedText: pageAttributedText,
                drawRect: column.drawRect,
                safeTop: entry.safeTop
            ) {
                return charIdx
            }
        }
        return nil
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
        let safeInsets = resolvedSafeInsets()
        let safeTop = safeInsets.top
        let safeBottom = safeInsets.bottom
        let safeLeft = safeInsets.left
        let safeRight = safeInsets.right
        let scale = WindowSceneResolver.displayScale(for: view)

        let highlightsSignature = ReaderPageRenderCache.paragraphHighlightsSignature(pendingParagraphHighlights)
        let signature = "\(Int(round(size.width)))x\(Int(round(size.height)))@\(Int(round(scale)))|\(Int(round(safeTop)))_\(Int(round(safeBottom)))_\(Int(round(safeLeft)))_\(Int(round(safeRight)))|\(pendingHighlightedParagraphIndex ?? -1)|\(highlightsSignature)|\(pendingTTSSpokenParagraphIndex ?? -1)"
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
            safeLeft: safeLeft,
            safeRight: safeRight,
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
            safeLeft: safeLeft,
            safeRight: safeRight,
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
