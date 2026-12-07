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

/// Single rendered page drawn directly via CoreText for 120Hz crisp typography.
final class ReaderPageContentViewController: UIViewController {
    let pageIndex: Int
    let boundaryRole: ReaderPageBoundaryRole
    private let bookTitle: String
    private let chapterTitle: String
    private let pageAttributedText: NSAttributedString
    private let pageCount: Int
    private let chapterProgressText: String
    private let config: ReaderTypographyConfig
    private let fallbackSafeAreaInsets: UIEdgeInsets
    private var backdropImageView: UIImageView?
    private var lastBackdropSize: CGSize = .zero
    private var renderView: CoreTextPageView?
    private var pendingHighlightedParagraphIndex: Int?
    private var pendingParagraphHighlights: [Int: String] = [:]
    private var pendingTTSSpokenParagraphIndex: Int?
    private var timeLabels: [UILabel] = []
    private var batteryIcons: [ReaderBatteryIconView] = []
    nonisolated(unsafe) private var statusTimer: Timer?

    init(
        pageIndex: Int,
        pageCount: Int,
        bookTitle: String = "",
        chapterTitle: String,
        chapterProgressText: String,
        pageAttributedText: NSAttributedString,
        config: ReaderTypographyConfig,
        boundaryRole: ReaderPageBoundaryRole = .current,
        fallbackSafeAreaInsets: UIEdgeInsets = .zero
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
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        statusTimer?.invalidate()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = config.resolvedBackgroundUIColor
        view.isOpaque = true
        view.clipsToBounds = true

        let backdropView = UIImageView(frame: view.bounds)
        backdropView.contentMode = .scaleToFill
        backdropView.isOpaque = true
        backdropView.backgroundColor = config.resolvedBackgroundUIColor
        backdropView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(backdropView)
        self.backdropImageView = backdropView

        let renderView = CoreTextPageView(
            attributedText: pageAttributedText,
            config: config,
            fallbackSafeAreaInsets: fallbackSafeAreaInsets
        )
        renderView.frame = view.bounds
        renderView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(renderView)
        self.renderView = renderView
        renderView.highlightedParagraphIndex = pendingHighlightedParagraphIndex
        renderView.paragraphHighlights = pendingParagraphHighlights
        renderView.ttsSpokenParagraphIndex = pendingTTSSpokenParagraphIndex
        refreshBackdropIfNeeded()

        let hf = config.headerFooterStyle
        let marginColor = config.resolvedTextUIColor.withAlphaComponent(CGFloat(min(max(hf.opacity, 0.2), 0.95)))
        let marginFontSize = CGFloat(min(max(hf.fontSize, 9), 15))

        // 3-slot Header Bar (left / center / right)
        let headerLeft = makeMarginSlotView(hf.headerLeft, alignment: .left, fontSize: marginFontSize, color: marginColor)
        let headerCenter = makeMarginSlotView(hf.headerCenter, alignment: .center, fontSize: marginFontSize, color: marginColor)
        let headerRight = makeMarginSlotView(hf.headerRight, alignment: .right, fontSize: marginFontSize, color: marginColor)

        for v in [headerLeft, headerCenter, headerRight].compactMap({ $0 }) {
            v.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(v)
        }

        if let v = headerLeft {
            NSLayoutConstraint.activate([
                v.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 6),
                v.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: config.horizontalMargin),
                v.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -config.horizontalMargin)
            ])
        }
        if let v = headerCenter {
            NSLayoutConstraint.activate([
                v.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 6),
                v.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                v.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, multiplier: 0.52)
            ])
        }
        if let v = headerRight {
            NSLayoutConstraint.activate([
                v.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 6),
                v.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -config.horizontalMargin),
                v.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: config.horizontalMargin)
            ])
        }

        if hf.showHeaderDivider {
            let divider = UIView()
            divider.backgroundColor = marginColor.withAlphaComponent(0.28)
            divider.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(divider)
            NSLayoutConstraint.activate([
                divider.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: marginFontSize + 15),
                divider.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: config.horizontalMargin),
                divider.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -config.horizontalMargin),
                divider.heightAnchor.constraint(equalToConstant: 0.6)
            ])
        }

        // 3-slot Footer Bar (left / center / right)
        let footerLeft = makeMarginSlotView(hf.footerLeft, alignment: .left, fontSize: marginFontSize, color: marginColor)
        let footerCenter = makeMarginSlotView(hf.footerCenter, alignment: .center, fontSize: marginFontSize, color: marginColor)
        let footerRight = makeMarginSlotView(hf.footerRight, alignment: .right, fontSize: marginFontSize, color: marginColor)

        for v in [footerLeft, footerCenter, footerRight].compactMap({ $0 }) {
            v.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(v)
        }

        if let v = footerLeft {
            NSLayoutConstraint.activate([
                v.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -6),
                v.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: config.horizontalMargin)
            ])
        }
        if let v = footerCenter {
            NSLayoutConstraint.activate([
                v.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -6),
                v.centerXAnchor.constraint(equalTo: view.centerXAnchor)
            ])
        }
        if let v = footerRight {
            NSLayoutConstraint.activate([
                v.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -6),
                v.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -config.horizontalMargin)
            ])
        }

        if !timeLabels.isEmpty || !batteryIcons.isEmpty {
            UIDevice.current.isBatteryMonitoringEnabled = true
            refreshFooterClockAndBattery()
            statusTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.refreshFooterClockAndBattery()
                }
            }
        }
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
            let clock = makeLabel("", monospaced: true)
            timeLabels.append(clock)
            return clock
        case .battery:
            guard config.showFooterTimeAndBattery else { return nil }
            let battery = ReaderBatteryIconView()
            battery.inkColor = color
            battery.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                battery.widthAnchor.constraint(equalToConstant: 21),
                battery.heightAnchor.constraint(equalToConstant: 10)
            ])
            batteryIcons.append(battery)
            return battery
        case .timeAndBattery:
            guard config.showFooterTimeAndBattery else { return nil }
            let stack = UIStackView()
            stack.axis = .horizontal
            stack.alignment = .center
            stack.spacing = 6
            let clock = makeLabel("", monospaced: true)
            timeLabels.append(clock)
            let battery = ReaderBatteryIconView()
            battery.inkColor = color
            battery.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                battery.widthAnchor.constraint(equalToConstant: 21),
                battery.heightAnchor.constraint(equalToConstant: 10)
            ])
            batteryIcons.append(battery)
            stack.addArrangedSubview(clock)
            stack.addArrangedSubview(battery)
            return stack
        }
    }

    private static let clockFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private func refreshFooterClockAndBattery() {
        let nowStr = Self.clockFormatter.string(from: Date())
        for label in timeLabels {
            label.text = nowStr
        }
        let level = UIDevice.current.batteryLevel
        let resolvedLevel = level >= 0 ? level : 1.0
        let bState = UIDevice.current.batteryState
        let charging = (bState == .charging || bState == .full)
        for icon in batteryIcons {
            icon.level = resolvedLevel
            icon.isCharging = charging
        }
    }

    func setHighlightedParagraphIndex(_ index: Int?) {
        pendingHighlightedParagraphIndex = index
        renderView?.highlightedParagraphIndex = index
    }

    func setParagraphHighlights(_ map: [Int: String]) {
        pendingParagraphHighlights = map
        renderView?.paragraphHighlights = map
    }

    func setTTSSpokenParagraphIndex(_ index: Int?) {
        pendingTTSSpokenParagraphIndex = index
        renderView?.ttsSpokenParagraphIndex = index
    }

    /// Number of UTF-16 code units actually drawn by CoreText in the latest layout pass (for verification tests).
    var renderedVisibleStringLength: Int {
        renderView?.renderedVisibleStringLength ?? 0
    }

    /// Hit-tests whether a tap in this view controller's coordinate space landed on an inline comment anchor.
    func commentAnchorID(at pointInView: CGPoint) -> String? {
        guard let renderView else { return nil }
        let pointInRender = renderView.convert(pointInView, from: view)
        return renderView.commentAnchorID(at: pointInRender)
    }

    /// Hit-tests which 0-based body paragraph lies under a long-press point.
    func paragraphIndex(at pointInView: CGPoint) -> Int? {
        guard let renderView else { return nil }
        let pointInRender = renderView.convert(pointInView, from: view)
        return renderView.paragraphIndex(at: pointInRender)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        backdropImageView?.frame = view.bounds
        renderView?.frame = view.bounds
        refreshBackdropIfNeeded()
    }

    private func refreshBackdropIfNeeded() {
        let size = view.bounds.size
        guard size.width > 10, size.height > 10 else { return }
        if abs(size.width - lastBackdropSize.width) < 0.5 && abs(size.height - lastBackdropSize.height) < 0.5,
           backdropImageView?.image != nil {
            return
        }
        lastBackdropSize = size
        let scale = view.window?.screen.scale
            ?? (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.screen.scale
            ?? 2.0
        backdropImageView?.image = ReaderPageBackdropCache.shared.backdropImage(
            for: config,
            size: size,
            scale: min(scale, 2.0)
        )
    }

    /// Renders a lightweight 1× real `UIImage` of the mirrored page backside.
    /// Uses real bitmap pixels (not `_UIReplicantView` / `snapshotView`) because Apple's
    /// `UIPageViewController(.pageCurl)` texture capture renders `_UIReplicantView` blank white.
    func makeMirroredBackImage() -> UIImage? {
        view.layoutIfNeeded()
        refreshBackdropIfNeeded()
        let size = view.bounds.size
        guard size.width > 10, size.height > 10 else { return nil }

        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        // 1× scale = 1/9th the pixels of 3× (~2ms on main thread) while crisp enough behind a translucent curl veil.
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            let fullRect = CGRect(origin: .zero, size: size)
            config.resolvedBackgroundUIColor.setFill()
            cg.fill(fullRect)

            cg.saveGState()
            cg.translateBy(x: size.width, y: 0)
            cg.scaleBy(x: -1.0, y: 1.0)
            view.layer.render(in: cg)
            cg.restoreGState()
        }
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

private final class CoreTextPageView: UIView {
    private let attributedText: NSAttributedString
    private let config: ReaderTypographyConfig
    private let fallbackSafeAreaInsets: UIEdgeInsets
    private lazy var framesetter: CTFramesetter = CTFramesetterCreateWithAttributedString(attributedText)
    private var lastCTFrame: CTFrame?
    private var lastFrameBoundsSize: CGSize = .zero
    private var lastFrameSafeTop: CGFloat = -1
    private var lastFrameSafeBottom: CGFloat = -1
    private var lastDrawRect: CGRect = .zero
    private var lastSafeTop: CGFloat = 0

    var renderedVisibleStringLength: Int {
        guard let frame = lastCTFrame else { return 0 }
        return CTFrameGetVisibleStringRange(frame).length
    }

    var highlightedParagraphIndex: Int? = nil {
        didSet {
            if oldValue != highlightedParagraphIndex {
                setNeedsDisplay()
            }
        }
    }
    var paragraphHighlights: [Int: String] = [:] {
        didSet {
            if oldValue != paragraphHighlights {
                setNeedsDisplay()
            }
        }
    }
    var ttsSpokenParagraphIndex: Int? = nil {
        didSet {
            if oldValue != ttsSpokenParagraphIndex {
                setNeedsDisplay()
            }
        }
    }

    init(
        attributedText: NSAttributedString,
        config: ReaderTypographyConfig,
        fallbackSafeAreaInsets: UIEdgeInsets = .zero
    ) {
        self.attributedText = attributedText
        self.config = config
        self.fallbackSafeAreaInsets = fallbackSafeAreaInsets
        super.init(frame: .zero)
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func resolvedSafeInsets() -> (top: CGFloat, bottom: CGFloat) {
        if window != nil && (safeAreaInsets.top > 0 || safeAreaInsets.bottom > 0) {
            return (safeAreaInsets.top, safeAreaInsets.bottom)
        }
        return (
            safeAreaInsets.top > 0 ? safeAreaInsets.top : fallbackSafeAreaInsets.top,
            safeAreaInsets.bottom > 0 ? safeAreaInsets.bottom : fallbackSafeAreaInsets.bottom
        )
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        let resolved = resolvedSafeInsets()
        if abs(resolved.top - lastFrameSafeTop) > 0.5 || abs(resolved.bottom - lastFrameSafeBottom) > 0.5 {
            setNeedsDisplay()
        }
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        ctx.clear(rect)

        let (safeTop, safeBottom) = resolvedSafeInsets()
        let availableSize = CGSize(width: bounds.width, height: max(80, bounds.height - safeTop - safeBottom))
        let drawRect = TextPaginator.textRenderRect(in: availableSize, config: config)

        let frame: CTFrame
        if let cached = lastCTFrame,
           abs(bounds.size.width - lastFrameBoundsSize.width) < 0.5,
           abs(bounds.size.height - lastFrameBoundsSize.height) < 0.5,
           abs(safeTop - lastFrameSafeTop) < 0.5,
           abs(safeBottom - lastFrameSafeBottom) < 0.5 {
            frame = cached
        } else {
            let path = CGPath(rect: CGRect(origin: .zero, size: drawRect.size), transform: nil)
            frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: attributedText.length), path, nil)
            lastCTFrame = frame
            lastFrameBoundsSize = bounds.size
            lastFrameSafeTop = safeTop
            lastFrameSafeBottom = safeBottom
        }
        lastDrawRect = drawRect
        lastSafeTop = safeTop

        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.translateBy(x: drawRect.minX, y: safeTop + drawRect.minY + drawRect.height)
        ctx.scaleBy(x: 1.0, y: -1.0)

        drawCustomDecorations(for: frame, in: ctx, drawWidth: drawRect.width)
        CTFrameDraw(frame, ctx)
        ctx.restoreGState()
    }

    private func drawCustomDecorations(for frame: CTFrame, in ctx: CGContext, drawWidth: CGFloat) {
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

    func commentAnchorID(at point: CGPoint) -> String? {
        guard let frame = lastCTFrame, attributedText.length > 0 else { return nil }
        let localX = point.x - lastDrawRect.minX
        let localY = (lastSafeTop + lastDrawRect.minY + lastDrawRect.height) - point.y
        guard localX >= -12, localX <= lastDrawRect.width + 24,
              localY >= -12, localY <= lastDrawRect.height + 12 else {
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

    func paragraphIndex(at point: CGPoint) -> Int? {
        guard let frame = lastCTFrame, attributedText.length > 0 else { return nil }
        let localX = point.x - lastDrawRect.minX
        let localY = (lastSafeTop + lastDrawRect.minY + lastDrawRect.height) - point.y
        guard localX >= -12, localX <= lastDrawRect.width + 12,
              localY >= -12, localY <= lastDrawRect.height + 12 else {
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

        context.coordinator.pageViewController = pvc
        let initialVC = context.coordinator.makePageVC(at: currentPageIndex)
        initialVC.setHighlightedParagraphIndex(highlightedParagraphIndex)
        initialVC.setParagraphHighlights(paragraphHighlights)
        initialVC.setTTSSpokenParagraphIndex(ttsSpokenParagraphIndex)
        pvc.setViewControllers([initialVC], direction: .forward, animated: false)
        context.coordinator.lastRenderToken = renderToken
        context.coordinator.lastDisplayedPage = currentPageIndex
        context.coordinator.lastObservedSwiftUIPage = currentPageIndex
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
                fallbackSafeAreaInsets: pageViewController?.view.safeAreaInsets ?? .zero
            )
            vc.setHighlightedParagraphIndex(parent.highlightedParagraphIndex)
            vc.setParagraphHighlights(parent.paragraphHighlights)
            vc.setTTSSpokenParagraphIndex(parent.ttsSpokenParagraphIndex)
            preLayoutIfPossible(vc)
            return vc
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

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view else { return }
            let location = gesture.location(in: view)
            let width = view.bounds.width
            guard width > 0 else { return }

            if isTransitioning {
                // Queue at most one tap during an in-flight curl so rapid tapping flows smoothly
                // instead of dropping input or triggering UIPageViewController re-entrancy glitches.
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
            guard let pvc = pageViewController else { return }
            let hasWallpaper = (parent.config.paperBackgroundImageFilename?.isEmpty == false)
            let containerBg = hasWallpaper ? UIColor.clear : parent.config.resolvedBackgroundUIColor
            pvc.view.backgroundColor = containerBg
            pvc.view.superview?.backgroundColor = containerBg

            let targetVC = makePageVC(at: targetIndex)
            let previousFront = pvc.viewControllers?.first as? ReaderPageContentViewController
            lastDisplayedPage = targetIndex

            let controllers: [UIViewController]
            if animated && parent.transitionStyle == .pageCurl && pvc.isDoubleSided {
                let backSource: ReaderPageContentViewController
                if direction == .forward, let previousFront {
                    backSource = previousFront
                } else {
                    backSource = targetVC
                }
                let backVC = makeBackVC(for: backSource)
                controllers = [targetVC, backVC]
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
                    self.applyPendingNavigationIfNeeded()
                }
                // Safety watchdog: UIPageViewController(.pageCurl) can drop completion callbacks under rapid input.
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(550))
                    guard let self, self.isTransitioning, self.transitionGeneration == gen else { return }
                    self.isTransitioning = false
                    completion?()
                    self.applyPendingNavigationIfNeeded()
                }
            } else {
                pvc.setViewControllers(controllers, direction: direction, animated: false)
                completion?()
            }
        }

        private func goToPreviousPage() {
            if lastDisplayedPage > 0 {
                let target = lastDisplayedPage - 1
                navigate(to: target, direction: .reverse, animated: true) { [weak self] in
                    self?.emitPageChanged(target)
                }
            } else {
                parent.onRequestPreviousChapter()
            }
        }

        private func goToNextPage() {
            if lastDisplayedPage + 1 < parent.slices.count {
                let target = lastDisplayedPage + 1
                navigate(to: target, direction: .forward, animated: true) { [weak self] in
                    self?.emitPageChanged(target)
                }
            } else {
                parent.onRequestNextChapter()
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
