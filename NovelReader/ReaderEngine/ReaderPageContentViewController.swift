import SwiftUI
import UIKit

private struct ReaderBoundaryLoadingView: View {
    let text: String
    let isDark: Bool

    var body: some View {
        AppLoadingIndicator(text: text, useReaderTheme: true)
            .environment(ThemeManager.shared)
            .environment(\.colorScheme, isDark ? .dark : .light)
    }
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
final class ReaderStatusTicker {
    static let shared = ReaderStatusTicker()

    struct Snapshot {
        var timeText: String
        var timeWithSecondsText: String
        var dateText: String
        var weekdayText: String
        var batteryLevel: Float
        var isCharging: Bool
        var batteryPercentText: String
        var sessionReadingMinutes: Int
    }

    private struct ListenerEntry {
        let needsSeconds: Bool
        let handler: () -> Void
    }

    private(set) var snapshot: Snapshot
    private var listeners: [ObjectIdentifier: ListenerEntry] = [:]
    private var currentInterval: TimeInterval = 0
    private var sessionStartDate: Date = Date()
    nonisolated(unsafe) private var timer: Timer?

    private static let clockFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let clockSecondsFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM/dd"
        return f
    }()

    private static let weekdaySymbols = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
    private static var customFormatters: [String: DateFormatter] = [:]

    static func formattedCustomDate(pattern: String, date: Date = Date()) -> String {
        let key = pattern.isEmpty ? "MM/dd" : pattern
        if let cached = customFormatters[key] {
            return cached.string(from: date)
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = key
        if customFormatters.count > 16 { customFormatters.removeAll() }
        customFormatters[key] = f
        return f.string(from: date)
    }

    private init() {
        let now = Date()
        self.snapshot = Self.makeSnapshot(now: now, startDate: now)
    }

    private static func makeSnapshot(now: Date, startDate: Date) -> Snapshot {
        let rawLevel = UIDevice.current.batteryLevel
        let bState = UIDevice.current.batteryState
        let level: Float = rawLevel >= 0 ? rawLevel : 1.0
        let pct = Int((level * 100).rounded())
        let weekdayIdx = max(1, min(7, Calendar.current.component(.weekday, from: now))) - 1
        let elapsedMins = max(1, Int(now.timeIntervalSince(startDate) / 60.0))
        return Snapshot(
            timeText: clockFormatter.string(from: now),
            timeWithSecondsText: clockSecondsFormatter.string(from: now),
            dateText: dateFormatter.string(from: now),
            weekdayText: weekdaySymbols[weekdayIdx],
            batteryLevel: level,
            isCharging: bState == .charging || bState == .full,
            batteryPercentText: "\(pct)%",
            sessionReadingMinutes: elapsedMins
        )
    }

    private func rescheduleTimerIfNeeded() {
        guard !listeners.isEmpty else {
            timer?.invalidate()
            timer = nil
            currentInterval = 0
            UIDevice.current.isBatteryMonitoringEnabled = false
            return
        }
        let desired: TimeInterval = listeners.values.contains(where: \.needsSeconds) ? 1.0 : 30.0
        if timer != nil && abs(currentInterval - desired) < 0.01 {
            return
        }
        timer?.invalidate()
        UIDevice.current.isBatteryMonitoringEnabled = true
        snapshot = Self.makeSnapshot(now: Date(), startDate: sessionStartDate)
        currentInterval = desired
        timer = Timer.scheduledTimer(withTimeInterval: desired, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
    }

    func register(owner: AnyObject, needsSeconds: Bool = false, handler: @escaping () -> Void) {
        if listeners.isEmpty {
            sessionStartDate = Date()
        }
        listeners[ObjectIdentifier(owner)] = ListenerEntry(needsSeconds: needsSeconds, handler: handler)
        rescheduleTimerIfNeeded()
    }

    func unregister(owner: AnyObject) {
        listeners.removeValue(forKey: ObjectIdentifier(owner))
        rescheduleTimerIfNeeded()
    }

    func unregisterByID(_ id: ObjectIdentifier) {
        listeners.removeValue(forKey: id)
        rescheduleTimerIfNeeded()
    }

    private func refresh() {
        snapshot = Self.makeSnapshot(now: Date(), startDate: sessionStartDate)
        for entry in listeners.values {
            entry.handler()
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
    private let chapterIndex: Int
    private let totalChapters: Int
    private let pageAttributedText: NSAttributedString
    private let pageCount: Int
    private let chapterProgressText: String
    private let config: ReaderTypographyConfig
    private let renderToken: UUID?
    private let fallbackSafeAreaInsets: UIEdgeInsets
    private let loadingPlaceholderText: String?

    private var pageImageView: UIImageView?
    private var loadingHostingController: UIHostingController<ReaderBoundaryLoadingView>?
    private var pendingLoadingPlaceholderHidden = false
    private var renderedEntry: RenderedPageEntry?
    private var lastRenderKeySignature: String = ""
    private var didReportOverflow = false
    /// Invoked once if CoreText could not fit 100% of `pageAttributedText` into the live safe viewport,
    /// allowing the host container to re-sync `viewportSize` and repaginate immediately.
    var onRenderedPageOverflow: ((CGSize) -> Void)?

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
        let dynamicLabel: UILabel?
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
        renderToken: UUID? = nil,
        chapterIndex: Int = 0,
        totalChapters: Int = 1,
        loadingPlaceholderText: String? = nil
    ) {
        self.pageIndex = pageIndex
        self.pageCount = pageCount
        self.bookTitle = bookTitle
        self.chapterTitle = chapterTitle
        self.chapterIndex = chapterIndex
        self.totalChapters = max(1, totalChapters)
        self.chapterProgressText = chapterProgressText
        self.pageAttributedText = pageAttributedText
        self.config = config
        self.boundaryRole = boundaryRole
        self.fallbackSafeAreaInsets = fallbackSafeAreaInsets
        self.renderToken = renderToken
        self.loadingPlaceholderText = loadingPlaceholderText
        super.init(nibName: nil, bundle: nil)
    }

    var isLoadingPlaceholder: Bool { loadingPlaceholderText != nil }

    var isLoadingPlaceholderHidden: Bool {
        loadingHostingController?.view.isHidden ?? pendingLoadingPlaceholderHidden
    }

    func setLoadingPlaceholderHidden(_ hidden: Bool) {
        pendingLoadingPlaceholderHidden = hidden
        loadingHostingController?.view.isHidden = hidden
    }

    private func makeDisplayContext(snapshot: ReaderStatusTicker.Snapshot) -> ReaderMarginDisplayContext {
        let remainingPages = max(1, pageCount - pageIndex)
        let remainingMins = max(1, Int(ceil(Double(remainingPages) * 0.5)))
        return ReaderMarginDisplayContext(
            bookTitle: bookTitle,
            chapterTitle: chapterTitle,
            pageIndex: pageIndex,
            pageCount: pageCount,
            chapterIndex: chapterIndex,
            totalChapters: totalChapters,
            chapterProgressText: chapterProgressText,
            sessionReadingMinutes: snapshot.sessionReadingMinutes,
            remainingChapterMinutes: remainingMins
        )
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

        if let loadingPlaceholderText {
            let hosting = UIHostingController(
                rootView: ReaderBoundaryLoadingView(
                    text: loadingPlaceholderText,
                    isDark: config.resolvedIsDark
                )
            )
            hosting.view.backgroundColor = .clear
            hosting.view.isOpaque = false
            hosting.view.isUserInteractionEnabled = false
            hosting.view.translatesAutoresizingMaskIntoConstraints = false
            hosting.view.isHidden = pendingLoadingPlaceholderHidden
            hosting.overrideUserInterfaceStyle = config.resolvedIsDark ? .dark : .light
            addChild(hosting)
            view.addSubview(hosting.view)
            NSLayoutConstraint.activate([
                hosting.view.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                hosting.view.centerYAnchor.constraint(equalTo: view.centerYAnchor),
                hosting.view.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -48)
            ])
            hosting.didMove(toParent: self)
            self.loadingHostingController = hosting
            return
        }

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
        var needsSecondTicker = false
        var needsAnyTicker = false
        if hf.layoutMode == .freeCanvas {
            let activeWidgets = hf.activeFreeWidgets(isChapterFirstPage: pageIndex == 0)
            let snap = ReaderStatusTicker.shared.snapshot
            let ctx = makeDisplayContext(snapshot: snap)
            for widget in activeWidgets {
                if widget.kind.needsClockTicker { needsAnyTicker = true }
                if widget.kind.needsSecondTicker { needsSecondTicker = true }
                let widgetOpacity = CGFloat(min(max(widget.opacity ?? hf.opacity, 0.15), 1.0))
                let widgetColor = config.resolvedTextUIColor.withAlphaComponent(widgetOpacity)
                let widgetFontSize = CGFloat(min(max(widget.fontSize ?? hf.fontSize, 8), 22))
                if widget.kind.isBarKind {
                    let isProgress = (widget.kind == .progressBar)
                    let radius: CGFloat = isProgress ? hf.resolvedProgressBarCornerRadius : 2.0
                    let trackColor: UIColor = {
                        if isProgress, let hex = hf.progressBarTrackColorHex, let ui = UIColor(hexString: hex) {
                            return ui
                        }
                        return config.resolvedTextUIColor.withAlphaComponent(0.12 * widgetOpacity / 0.55)
                    }()
                    let fillColor: UIColor = {
                        if isProgress, let hex = hf.progressBarFillColorHex, let ui = UIColor(hexString: hex) {
                            return ui
                        }
                        if isProgress {
                            return config.resolvedAccentUIColor.withAlphaComponent(hf.progressBarStyle == .glowCapsule ? 0.90 : 0.82)
                        }
                        return config.resolvedTextUIColor.withAlphaComponent(
                            min(1.0, (hf.progressBarStyle == .chapterTicks ? 0.52 : 0.40) * widgetOpacity / 0.55)
                        )
                    }()
                    let track = UIView()
                    track.backgroundColor = trackColor
                    track.layer.cornerRadius = radius
                    track.isUserInteractionEnabled = false
                    let fill = UIView()
                    fill.backgroundColor = fillColor
                    fill.layer.cornerRadius = radius
                    if isProgress && hf.progressBarStyle == .glowCapsule {
                        fill.layer.shadowColor = fillColor.cgColor
                        fill.layer.shadowOpacity = 0.55
                        fill.layer.shadowRadius = 4
                        fill.layer.shadowOffset = .zero
                    }
                    fill.isUserInteractionEnabled = false
                    track.addSubview(fill)
                    chromeContainer.addSubview(track)
                    freeWidgetEntries.append(FreeWidgetViewEntry(widget: widget, view: track, dynamicLabel: nil, progressFill: fill))
                } else if widget.kind == .battery || widget.kind == .timeAndBattery {
                    let align: NSTextAlignment = switch widget.anchor {
                    case .leading: .left
                    case .center: .center
                    case .trailing: .right
                    }
                    if let slot = widget.kind.marginSlot,
                       let slotView = makeMarginSlotView(slot, alignment: align, fontSize: widgetFontSize, color: widgetColor) {
                        slotView.isUserInteractionEnabled = false
                        chromeContainer.addSubview(slotView)
                        freeWidgetEntries.append(FreeWidgetViewEntry(widget: widget, view: slotView, dynamicLabel: nil, progressFill: nil))
                    }
                } else if widget.kind == .batteryIconWithNumber {
                    let container = UIView()
                    let battery = ReaderBatteryIconView(frame: CGRect(x: 0, y: 0, width: 21, height: 10))
                    battery.inkColor = widgetColor
                    batteryIcons.append(battery)
                    let numLabel = UILabel()
                    numLabel.font = .monospacedDigitSystemFont(ofSize: widgetFontSize, weight: .regular)
                    numLabel.textColor = widgetColor
                    numLabel.text = snap.batteryPercentText
                    numLabel.sizeToFit()
                    let h = max(numLabel.bounds.height, 10)
                    battery.frame = CGRect(x: 0, y: (h - 10) * 0.5, width: 21, height: 10)
                    numLabel.frame = CGRect(x: 25, y: (h - numLabel.bounds.height) * 0.5, width: numLabel.bounds.width, height: numLabel.bounds.height)
                    container.frame = CGRect(x: 0, y: 0, width: numLabel.frame.maxX, height: h)
                    container.addSubview(battery)
                    container.addSubview(numLabel)
                    let wrapped = wrapMarginCapsuleIfNeeded(container)
                    wrapped.isUserInteractionEnabled = false
                    chromeContainer.addSubview(wrapped)
                    freeWidgetEntries.append(FreeWidgetViewEntry(widget: widget, view: wrapped, dynamicLabel: numLabel, progressFill: nil))
                } else {
                    let align: NSTextAlignment = switch widget.anchor {
                    case .leading: .left
                    case .center: .center
                    case .trailing: .right
                    }
                    let text = ctx.formattedText(
                        for: widget,
                        timeText: snap.timeText,
                        timeWithSecondsText: snap.timeWithSecondsText,
                        dateText: snap.dateText,
                        weekdayText: snap.weekdayText,
                        batteryPercentText: snap.batteryPercentText,
                        customDateString: { ReaderStatusTicker.formattedCustomDate(pattern: $0) }
                    )
                    guard !text.isEmpty else { continue }
                    let label = UILabel()
                    label.text = text
                    let mono: Bool = switch widget.kind {
                    case .chapterPageRatio, .chapterPageText, .totalProgress, .chapterCount,
                         .chapterCountShort, .time, .timeWithSeconds, .currentDate,
                         .customDateFormat, .batteryPercent, .readingDuration, .remainingTime:
                        true
                    default:
                        false
                    }
                    label.font = mono
                        ? .monospacedDigitSystemFont(ofSize: widgetFontSize, weight: .regular)
                        : .systemFont(ofSize: widgetFontSize, weight: .regular)
                    label.textColor = widgetColor
                    label.textAlignment = align
                    label.lineBreakMode = .byTruncatingTail
                    label.sizeToFit()
                    let wrapped = wrapMarginCapsuleIfNeeded(label)
                    wrapped.isUserInteractionEnabled = false
                    chromeContainer.addSubview(wrapped)
                    freeWidgetEntries.append(
                        FreeWidgetViewEntry(
                            widget: widget,
                            view: wrapped,
                            dynamicLabel: widget.kind.needsClockTicker ? label : nil,
                            progressFill: nil
                        )
                    )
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
                let radius = hf.resolvedProgressBarCornerRadius
                let trackColor = hf.progressBarTrackColorHex.flatMap { UIColor(hexString: $0) }
                    ?? config.resolvedTextUIColor.withAlphaComponent(0.10)
                let fillColor: UIColor = {
                    if let hex = hf.progressBarFillColorHex, let ui = UIColor(hexString: hex) {
                        return ui
                    }
                    return config.resolvedAccentUIColor.withAlphaComponent(hf.progressBarStyle == .glowCapsule ? 0.90 : 0.82)
                }()
                let track = UIView()
                track.backgroundColor = trackColor
                track.layer.cornerRadius = radius
                track.isUserInteractionEnabled = false
                let fill = UIView()
                fill.backgroundColor = fillColor
                fill.layer.cornerRadius = radius
                if hf.progressBarStyle == .glowCapsule {
                    fill.layer.shadowColor = fillColor.cgColor
                    fill.layer.shadowOpacity = 0.55
                    fill.layer.shadowRadius = 4
                    fill.layer.shadowOffset = .zero
                }
                fill.isUserInteractionEnabled = false
                track.addSubview(fill)
                chromeContainer.addSubview(track)
                self.footerProgressTrackView = track
                self.footerProgressFillView = fill
            }
        }

        if needsAnyTicker || !timeLabels.isEmpty || !batteryIcons.isEmpty {
            applyTickerSnapshot(ReaderStatusTicker.shared.snapshot)
            registeredWithTicker = true
            ReaderStatusTicker.shared.register(owner: self, needsSeconds: needsSecondTicker) { [weak self] in
                guard let self else { return }
                self.applyTickerSnapshot(ReaderStatusTicker.shared.snapshot)
            }
        }

        refreshRenderedPageIfNeeded()
        layoutMarginBars()
    }

    private func wrapMarginCapsuleIfNeeded(_ child: UIView) -> UIView {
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
        if config.headerFooterStyle.layoutMode == .freeCanvas {
            let ctx = makeDisplayContext(snapshot: snap)
            for entry in freeWidgetEntries {
                if let label = entry.dynamicLabel {
                    let next = entry.widget.kind == .batteryIconWithNumber
                        ? snap.batteryPercentText
                        : ctx.formattedText(
                            for: entry.widget,
                            timeText: snap.timeText,
                            timeWithSecondsText: snap.timeWithSecondsText,
                            dateText: snap.dateText,
                            weekdayText: snap.weekdayText,
                            batteryPercentText: snap.batteryPercentText,
                            customDateString: { ReaderStatusTicker.formattedCustomDate(pattern: $0) }
                        )
                    if label.text != next {
                        label.text = next
                        label.sizeToFit()
                        needsRelayout = true
                    }
                } else if entry.widget.kind == .batteryBar {
                    needsRelayout = true
                }
            }
        }
        if needsRelayout && config.headerFooterStyle.layoutMode == .freeCanvas {
            layoutMarginBars()
        }
    }

    private func resolvedSafeInsets() -> UIEdgeInsets {
        guard let view = viewIfLoaded else { return fallbackSafeAreaInsets }
        return ReaderPageRenderCache.effectiveSafeAreaInsets(for: view, fallback: fallbackSafeAreaInsets)
    }

    private func layoutMarginBars() {
        guard marginChromeContainer != nil else { return }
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
        let hf = config.headerFooterStyle
        if hf.layoutMode == .freeCanvas {
            let canvasMetrics = ReaderMarginLayoutEngine.CanvasMetrics.make(
                boundsSize: bounds.size,
                safeInsets: safeInsets,
                leftMargin: leftMargin,
                rightMargin: rightMargin,
                headerHeight: CGFloat(hf.headerHeight),
                footerHeight: CGFloat(hf.footerHeight)
            )
            let progressFraction = CGFloat(pageIndex + 1) / CGFloat(max(1, pageCount))
            let batteryFraction = CGFloat(min(max(ReaderStatusTicker.shared.snapshot.batteryLevel, 0.04), 1.0))
            for entry in freeWidgetEntries {
                let targetView = entry.view
                targetView.transform = .identity
                let naturalSize: CGSize
                if entry.widget.kind.isBarKind {
                    let h: CGFloat = entry.widget.kind == .batteryBar ? 4.0 : max(1.0, hf.resolvedProgressBarHeight)
                    naturalSize = CGSize(width: canvasMetrics.usableWidth, height: h)
                } else {
                    let fitted = targetView.sizeThatFits(CGSize(width: canvasMetrics.usableWidth, height: 60))
                    naturalSize = CGSize(
                        width: max(fitted.width, targetView.bounds.width),
                        height: max(fitted.height, targetView.bounds.height)
                    )
                }
                var effectiveWidget = entry.widget
                if entry.widget.kind == .progressBar {
                    let customRatio = min(max(hf.progressBarWidthRatio, 0.2), 1.0)
                    if abs(customRatio - 1.0) > 0.01 {
                        effectiveWidget.widthRatio = customRatio
                    }
                }
                let placed = ReaderMarginLayoutEngine.placement(
                    for: effectiveWidget,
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
                    let ratio = entry.widget.kind == .batteryBar ? batteryFraction : min(1, max(0, progressFraction))
                    fill.frame = CGRect(
                        x: 0,
                        y: 0,
                        width: max(4, placed.unrotatedSize.width * ratio),
                        height: placed.unrotatedSize.height
                    )
                }
            }
            return
        }

        let contentW = max(20, bounds.width - leftMargin - rightMargin)
        let headerH = CGFloat(min(max(hf.headerHeight, 14), 72))
        let footerH = CGFloat(min(max(hf.footerHeight, 14), 72))
        let headerFont = CGFloat(min(max(hf.fontSize, 9), 15))
        let headerY = safeTop + max(4, (headerH - headerFont) * 0.42)
        let footerBottom = bounds.height - safeBottom - max(4, (footerH - headerFont) * 0.42)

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
            let trackH = max(1.0, hf.resolvedProgressBarHeight)
            let widthRatio = CGFloat(min(max(hf.progressBarWidthRatio, 0.2), 1.0))
            let trackW = max(24, contentW * widthRatio)
            let trackX = leftMargin + (contentW - trackW) * 0.5
            let trackY = min(bounds.height - max(4, safeBottom * 0.45) - trackH * 0.5, footerBottom + 4)
            track.frame = CGRect(x: trackX, y: trackY, width: trackW, height: trackH)
            let progressFraction = CGFloat(pageIndex + 1) / CGFloat(max(1, pageCount))
            fill.frame = CGRect(x: 0, y: 0, width: max(4, trackW * min(1, max(0, progressFraction))), height: trackH)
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

    /// Hit-tests a selectable body-text UTF-16 index under `pointInView`, ignoring inline comment badges,
    /// god/hot comments, and chapter comment bars.
    func selectableCharacterIndex(at pointInView: CGPoint) -> Int? {
        guard let rawIndex = characterIndex(at: pointInView),
              rawIndex >= 0,
              rawIndex < pageAttributedText.length else {
            return nil
        }
        let attrs = pageAttributedText.attributes(at: rawIndex, effectiveRange: nil)
        guard !ReaderTextSelectionResolver.isCommentAttributes(attrs) else {
            return nil
        }
        return rawIndex
    }

    /// Resolves a double-tap word selection against the comment-stripped page text so inline comment counts
    /// (`" ✦15"`) and spoiler reader comments are never selected or leaked into AI prompts.
    func cleanSelectionPayload(at pointInView: CGPoint) -> (selected: String, pageText: String, range: ReaderTextSelection)? {
        guard let rawIndex = selectableCharacterIndex(at: pointInView) else { return nil }
        let stripped = ReaderTextSelectionResolver.stripCommentRuns(
            from: pageAttributedText,
            mappingUTF16Offset: rawIndex
        )
        guard let cleanIndex = stripped.mappedIndex, !stripped.text.isEmpty else { return nil }
        let range = ReaderTextSelectionResolver.wordRange(at: cleanIndex, in: stripped.text)
        let selected = ReaderTextSelectionResolver.selectedText(in: stripped.text, range: range)
        guard !selected.isEmpty else { return nil }
        return (selected, stripped.text, range)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refreshRenderedPageIfNeeded()
        layoutMarginBars()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        refreshRenderedPageIfNeeded()
        layoutMarginBars()
    }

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

    private func reportOverflowIfNeeded(
        entry: RenderedPageEntry,
        size: CGSize,
        safeInsets: UIEdgeInsets
    ) {
        guard boundaryRole == .current,
              !didReportOverflow,
              view.window != nil,
              let callback = onRenderedPageOverflow,
              pageAttributedText.length > 0,
              entry.visibleLength > 0,
              entry.visibleLength < pageAttributedText.length else {
            return
        }
        didReportOverflow = true
        let availableSize = ReaderPageRenderCache.availableViewportSize(
            boundsSize: size,
            safeAreaInsets: safeInsets,
            config: config
        )
        let dropped = pageAttributedText.length - entry.visibleLength
        AppDiagnosticLog.shared.warn(
            .reader,
            "检测到页内排版溢出 page=\(pageIndex) dropped=\(dropped) bounds=\(Int(size.width))x\(Int(size.height)) safe=\(Int(safeInsets.top))/\(Int(safeInsets.bottom)) available=\(Int(availableSize.width))x\(Int(availableSize.height))，已触发即时重排"
        )
        Task { @MainActor in
            callback(availableSize)
        }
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
        if signature == lastRenderKeySignature, let existing = renderedEntry {
            reportOverflowIfNeeded(entry: existing, size: size, safeInsets: safeInsets)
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
        reportOverflowIfNeeded(entry: entry, size: size, safeInsets: safeInsets)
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
