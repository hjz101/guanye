import CoreText
import SwiftUI
import UIKit

/// Single rendered page drawn directly via CoreText for 120Hz crisp typography.
final class ReaderPageContentViewController: UIViewController {
    let pageIndex: Int
    private let chapterTitle: String
    private let pageAttributedText: NSAttributedString
    private let pageCount: Int
    private let chapterProgressText: String
    private let config: ReaderTypographyConfig
    private var renderView: CoreTextPageView?

    init(
        pageIndex: Int,
        pageCount: Int,
        chapterTitle: String,
        chapterProgressText: String,
        pageAttributedText: NSAttributedString,
        config: ReaderTypographyConfig
    ) {
        self.pageIndex = pageIndex
        self.pageCount = pageCount
        self.chapterTitle = chapterTitle
        self.chapterProgressText = chapterProgressText
        self.pageAttributedText = pageAttributedText
        self.config = config
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = config.resolvedBackgroundUIColor
        view.isOpaque = true

        let renderView = CoreTextPageView(
            attributedText: pageAttributedText,
            config: config
        )
        renderView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(renderView)
        self.renderView = renderView

        let headerLabel = UILabel()
        headerLabel.text = chapterTitle
        headerLabel.font = .systemFont(ofSize: 12, weight: .regular)
        headerLabel.textColor = config.resolvedSecondaryUIColor
        headerLabel.lineBreakMode = .byTruncatingTail
        headerLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(headerLabel)

        let footerLeft = UILabel()
        footerLeft.text = chapterProgressText
        footerLeft.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        footerLeft.textColor = config.resolvedSecondaryUIColor
        footerLeft.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(footerLeft)

        let footerRight = UILabel()
        footerRight.text = "\(pageIndex + 1) / \(max(1, pageCount))"
        footerRight.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        footerRight.textColor = config.resolvedSecondaryUIColor
        footerRight.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(footerRight)

        NSLayoutConstraint.activate([
            renderView.topAnchor.constraint(equalTo: view.topAnchor),
            renderView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            renderView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            renderView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            headerLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 6),
            headerLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: config.horizontalMargin),
            headerLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -config.horizontalMargin),

            footerLeft.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -6),
            footerLeft.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: config.horizontalMargin),

            footerRight.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -6),
            footerRight.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -config.horizontalMargin)
        ])
    }

    /// Hit-tests whether a tap in this view controller's coordinate space landed on an inline comment anchor.
    func commentAnchorID(at pointInView: CGPoint) -> String? {
        guard let renderView else { return nil }
        let pointInRender = renderView.convert(pointInView, from: view)
        return renderView.commentAnchorID(at: pointInRender)
    }

    /// Captures a mirrored, softly tinted image of this page for realistic double-sided curl backface.
    func makeMirroredBackSnapshot() -> UIImage? {
        let size = view.bounds.size
        guard size.width > 10, size.height > 10 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = view.window?.screen.scale ?? 2.0
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            config.resolvedBackgroundUIColor.setFill()
            cg.fill(CGRect(origin: .zero, size: size))

            cg.saveGState()
            cg.translateBy(x: size.width, y: 0)
            cg.scaleBy(x: -1.0, y: 1.0)
            view.layer.render(in: cg)
            cg.restoreGState()

            // Soft paper-back veil so text shows subtly like thin real paper (and dark themes stay dark)
            config.resolvedBackgroundUIColor.withAlphaComponent(config.resolvedIsDark ? 0.88 : 0.82).setFill()
            cg.fill(CGRect(origin: .zero, size: size))
        }
    }
}

/// Reverse side of a curling page used when `UIPageViewController.isDoubleSided == true`.
final class ReaderPageBackViewController: UIViewController {
    let frontPageIndex: Int
    private let backgroundColor: UIColor
    private let snapshot: UIImage?

    init(frontPageIndex: Int, backgroundColor: UIColor, snapshot: UIImage?) {
        self.frontPageIndex = frontPageIndex
        self.backgroundColor = backgroundColor
        self.snapshot = snapshot
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = backgroundColor
        view.isOpaque = true

        if let snapshot {
            let imageView = UIImageView(image: snapshot)
            imageView.contentMode = .scaleToFill
            imageView.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(imageView)
            NSLayoutConstraint.activate([
                imageView.topAnchor.constraint(equalTo: view.topAnchor),
                imageView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                imageView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                imageView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
            ])
        }
    }
}

private final class CoreTextPageView: UIView {
    private let attributedText: NSAttributedString
    private let config: ReaderTypographyConfig
    private var lastCTFrame: CTFrame?
    private var lastDrawRect: CGRect = .zero
    private var lastSafeTop: CGFloat = 0

    init(attributedText: NSAttributedString, config: ReaderTypographyConfig) {
        self.attributedText = attributedText
        self.config = config
        super.init(frame: .zero)
        isOpaque = true
        backgroundColor = config.resolvedBackgroundUIColor
        contentMode = .redraw
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        config.resolvedBackgroundUIColor.setFill()
        ctx.fill(rect)

        let safeTop = safeAreaInsets.top
        let safeBottom = safeAreaInsets.bottom
        let availableSize = CGSize(width: bounds.width, height: max(80, bounds.height - safeTop - safeBottom))
        let drawRect = TextPaginator.textRenderRect(in: availableSize, config: config)

        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.translateBy(x: drawRect.minX, y: safeTop + drawRect.minY + drawRect.height)
        ctx.scaleBy(x: 1.0, y: -1.0)

        let path = CGPath(rect: CGRect(origin: .zero, size: drawRect.size), transform: nil)
        let framesetter = CTFramesetterCreateWithAttributedString(attributedText)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: attributedText.length), path, nil)
        lastCTFrame = frame
        lastDrawRect = drawRect
        lastSafeTop = safeTop
        CTFrameDraw(frame, ctx)
        ctx.restoreGState()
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
}

/// UIKit UIPageViewController bridge supporting full-screen pageCurl (仿真) and scroll (平移) modes
/// with single-authority tap handling, double-sided paper curl backface, and transition locking.
struct ReaderPageViewControllerRepresentable: UIViewControllerRepresentable {
    let transitionStyle: UIPageViewController.TransitionStyle
    let chapterTitle: String
    let chapterProgressText: String
    let fullAttributedText: NSAttributedString
    let slices: [PageSlice]
    let currentPageIndex: Int
    let config: ReaderTypographyConfig
    let renderToken: UUID

    let onPageChanged: (Int) -> Void
    let onRequestNextChapter: () -> Void
    let onRequestPreviousChapter: () -> Void
    let onToggleHUD: () -> Void
    var onSelectCommentAnchor: ((String) -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIViewController(context: Context) -> UIPageViewController {
        let options: [UIPageViewController.OptionsKey: Any]? = transitionStyle == .scroll
            ? [.interPageSpacing: 12]
            : [.spineLocation: NSNumber(value: UIPageViewController.SpineLocation.min.rawValue)]

        let pvc = UIPageViewController(
            transitionStyle: transitionStyle,
            navigationOrientation: .horizontal,
            options: options
        )
        pvc.dataSource = context.coordinator
        pvc.delegate = context.coordinator
        pvc.isDoubleSided = (transitionStyle == .pageCurl)
        pvc.view.backgroundColor = config.resolvedBackgroundUIColor

        // Disable UIKit's built-in pageCurl tap gestures so they never collide with our 3-zone tap handler
        // while keeping UIKit's interactive pan gesture intact for smooth finger-drag page curling.
        var panGestures: [UIGestureRecognizer] = []
        for recognizer in pvc.gestureRecognizers {
            if recognizer is UITapGestureRecognizer {
                recognizer.isEnabled = false
            } else if recognizer is UIPanGestureRecognizer {
                panGestures.append(recognizer)
            }
        }

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.cancelsTouchesInView = true
        for pan in panGestures {
            tap.require(toFail: pan)
        }
        pvc.view.addGestureRecognizer(tap)

        context.coordinator.pageViewController = pvc
        let initialVC = context.coordinator.makePageVC(at: currentPageIndex)
        pvc.setViewControllers([initialVC], direction: .forward, animated: false)
        context.coordinator.lastRenderToken = renderToken
        context.coordinator.lastDisplayedPage = currentPageIndex
        return pvc
    }

    func updateUIViewController(_ uiViewController: UIPageViewController, context: Context) {
        let coord = context.coordinator
        coord.parent = self
        uiViewController.view.backgroundColor = config.resolvedBackgroundUIColor

        let safePage = min(max(0, currentPageIndex), max(0, slices.count - 1))
        if coord.lastRenderToken != renderToken || coord.lastDisplayedPage != safePage {
            guard !coord.isTransitioning else { return }
            let isSameChapter = (coord.lastRenderToken == renderToken)
            let direction: UIPageViewController.NavigationDirection = safePage >= coord.lastDisplayedPage ? .forward : .reverse
            let animated = isSameChapter && abs(safePage - coord.lastDisplayedPage) == 1
            coord.lastRenderToken = renderToken
            coord.navigate(to: safePage, direction: direction, animated: animated)
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        var parent: ReaderPageViewControllerRepresentable
        weak var pageViewController: UIPageViewController?
        var lastRenderToken = UUID()
        var lastDisplayedPage = 0
        var isTransitioning = false

        init(parent: ReaderPageViewControllerRepresentable) {
            self.parent = parent
        }

        func makePageVC(at index: Int) -> ReaderPageContentViewController {
            let safeIndex = min(max(0, index), max(0, parent.slices.count - 1))
            let sliceText: NSAttributedString
            if parent.slices.indices.contains(safeIndex),
               NSMaxRange(parent.slices[safeIndex].range) <= parent.fullAttributedText.length {
                sliceText = parent.fullAttributedText.attributedSubstring(from: parent.slices[safeIndex].range)
            } else {
                sliceText = parent.fullAttributedText
            }
            return ReaderPageContentViewController(
                pageIndex: safeIndex,
                pageCount: max(1, parent.slices.count),
                chapterTitle: parent.chapterTitle,
                chapterProgressText: parent.chapterProgressText,
                pageAttributedText: sliceText,
                config: parent.config
            )
        }

        private func makeBackVC(for frontVC: ReaderPageContentViewController) -> ReaderPageBackViewController {
            let snapshot = frontVC.makeMirroredBackSnapshot()
            return ReaderPageBackViewController(
                frontPageIndex: frontVC.pageIndex,
                backgroundColor: parent.config.resolvedBackgroundUIColor,
                snapshot: snapshot
            )
        }

        func pageViewController(
            _ pageViewController: UIPageViewController,
            viewControllerBefore viewController: UIViewController
        ) -> UIViewController? {
            if parent.transitionStyle == .pageCurl {
                if let backVC = viewController as? ReaderPageBackViewController {
                    return makePageVC(at: backVC.frontPageIndex)
                }
                if let frontVC = viewController as? ReaderPageContentViewController {
                    guard frontVC.pageIndex > 0 else { return nil }
                    let prevFront = makePageVC(at: frontVC.pageIndex - 1)
                    // Layout offscreen briefly so the back snapshot matches exact screen dimensions
                    prevFront.view.frame = pageViewController.view.bounds
                    prevFront.view.layoutIfNeeded()
                    return makeBackVC(for: prevFront)
                }
                return nil
            }

            guard let pageVC = viewController as? ReaderPageContentViewController else { return nil }
            if pageVC.pageIndex > 0 {
                return makePageVC(at: pageVC.pageIndex - 1)
            }
            return nil
        }

        func pageViewController(
            _ pageViewController: UIPageViewController,
            viewControllerAfter viewController: UIViewController
        ) -> UIViewController? {
            if parent.transitionStyle == .pageCurl {
                if let frontVC = viewController as? ReaderPageContentViewController {
                    guard frontVC.pageIndex + 1 < parent.slices.count else { return nil }
                    return makeBackVC(for: frontVC)
                }
                if let backVC = viewController as? ReaderPageBackViewController {
                    guard backVC.frontPageIndex + 1 < parent.slices.count else { return nil }
                    return makePageVC(at: backVC.frontPageIndex + 1)
                }
                return nil
            }

            guard let pageVC = viewController as? ReaderPageContentViewController else { return nil }
            if pageVC.pageIndex + 1 < parent.slices.count {
                return makePageVC(at: pageVC.pageIndex + 1)
            }
            return nil
        }

        func pageViewController(
            _ pageViewController: UIPageViewController,
            willTransitionTo pendingViewControllers: [UIViewController]
        ) {
            isTransitioning = true
        }

        func pageViewController(
            _ pageViewController: UIPageViewController,
            didFinishAnimating finished: Bool,
            previousViewControllers: [UIViewController],
            transitionCompleted completed: Bool
        ) {
            isTransitioning = false
            guard completed,
                  let currentVC = pageViewController.viewControllers?.first as? ReaderPageContentViewController else {
                return
            }
            lastDisplayedPage = currentVC.pageIndex
            parent.onPageChanged(currentVC.pageIndex)
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard !isTransitioning, let view = gesture.view else { return }
            let location = gesture.location(in: view)
            let width = view.bounds.width
            guard width > 0 else { return }

            if let onSelectCommentAnchor = parent.onSelectCommentAnchor,
               let currentVC = pageViewController?.viewControllers?.first as? ReaderPageContentViewController {
                let pointInPage = currentVC.view.convert(location, from: view)
                if let anchorID = currentVC.commentAnchorID(at: pointInPage) {
                    onSelectCommentAnchor(anchorID)
                    return
                }
            }

            if location.x < width * 0.30 {
                goToPreviousPage()
            } else if location.x > width * 0.70 {
                goToNextPage()
            } else {
                parent.onToggleHUD()
            }
        }

        func navigate(to targetIndex: Int, direction: UIPageViewController.NavigationDirection, animated: Bool) {
            guard let pvc = pageViewController else { return }
            let targetVC = makePageVC(at: targetIndex)
            let previousFront = pvc.viewControllers?.first as? ReaderPageContentViewController
            lastDisplayedPage = targetIndex

            let controllers: [UIViewController]
            if animated && parent.transitionStyle == .pageCurl && pvc.isDoubleSided {
                let backSource: ReaderPageContentViewController
                if direction == .forward, let previousFront {
                    backSource = previousFront
                } else {
                    targetVC.view.frame = pvc.view.bounds
                    targetVC.view.layoutIfNeeded()
                    backSource = targetVC
                }
                let backVC = makeBackVC(for: backSource)
                controllers = [targetVC, backVC]
            } else {
                controllers = [targetVC]
            }

            if animated {
                isTransitioning = true
                pvc.setViewControllers(controllers, direction: direction, animated: true) { [weak self] _ in
                    self?.isTransitioning = false
                }
            } else {
                pvc.setViewControllers(controllers, direction: direction, animated: false)
            }
        }

        private func goToPreviousPage() {
            if lastDisplayedPage > 0 {
                let target = lastDisplayedPage - 1
                navigate(to: target, direction: .reverse, animated: true)
                parent.onPageChanged(target)
            } else {
                parent.onRequestPreviousChapter()
            }
        }

        private func goToNextPage() {
            if lastDisplayedPage + 1 < parent.slices.count {
                let target = lastDisplayedPage + 1
                navigate(to: target, direction: .forward, animated: true)
                parent.onPageChanged(target)
            } else {
                parent.onRequestNextChapter()
            }
        }
    }
}
