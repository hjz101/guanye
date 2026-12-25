import AVFoundation
import SwiftUI
import UIKit

enum HorizontalScrubPhase {
    case began
    case changed(deltaSeconds: Double)
    case ended(deltaSeconds: Double)
    case cancelled
}

/// True vertical-paging short-drama feed backed by `UIScrollView(isPagingEnabled: true)`
/// and a 3-slot live `AVPlayerLayer` pool (`prev / current / next`), so dragging up
/// reveals the pre-buffered next episode's real first frame with zero flicker on settle.
struct ShortDramaFeedView: UIViewRepresentable {
    let engine: ShortDramaPlayerEngine
    let episodeCount: Int
    let activeIndex: Int
    let poolVersion: UInt64
    let isAspectFill: Bool
    let isInteractionDisabled: Bool
    let scrollTriggerID: UUID

    let onPageSettled: (Int) -> Void
    let onSingleTap: () -> Void
    let onDoubleTap: () -> Void
    let onBoostSpeedChanged: (Bool) -> Void
    let onHorizontalScrub: (HorizontalScrubPhase) -> Void

    func makeUIView(context: Context) -> ShortDramaPagingContainerView {
        let view = ShortDramaPagingContainerView()
        bindCallbacks(to: view)
        view.sync(
            engine: engine,
            episodeCount: episodeCount,
            activeIndex: activeIndex,
            isAspectFill: isAspectFill,
            isInteractionDisabled: isInteractionDisabled,
            scrollTriggerID: scrollTriggerID
        )
        return view
    }

    func updateUIView(_ uiView: ShortDramaPagingContainerView, context: Context) {
        bindCallbacks(to: uiView)
        uiView.sync(
            engine: engine,
            episodeCount: episodeCount,
            activeIndex: activeIndex,
            isAspectFill: isAspectFill,
            isInteractionDisabled: isInteractionDisabled,
            scrollTriggerID: scrollTriggerID
        )
    }

    private func bindCallbacks(to view: ShortDramaPagingContainerView) {
        view.onPageSettled = onPageSettled
        view.onSingleTap = onSingleTap
        view.onDoubleTap = onDoubleTap
        view.onBoostSpeedChanged = onBoostSpeedChanged
        view.onHorizontalScrub = onHorizontalScrub
    }
}

@MainActor
final class ShortDramaPlayerSurfaceView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer {
        // Guaranteed by `layerClass`.
        layer as! AVPlayerLayer
    }

    var player: AVPlayer? {
        get { playerLayer.player }
        set {
            if playerLayer.player !== newValue {
                playerLayer.player = newValue
            }
        }
    }

    var videoGravity: AVLayerVideoGravity {
        get { playerLayer.videoGravity }
        set {
            if playerLayer.videoGravity != newValue {
                playerLayer.videoGravity = newValue
            }
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        playerLayer.videoGravity = .resizeAspect
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

@MainActor
final class ShortDramaPagingContainerView: UIView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    var onPageSettled: ((Int) -> Void)?
    var onSingleTap: (() -> Void)?
    var onDoubleTap: (() -> Void)?
    var onBoostSpeedChanged: ((Bool) -> Void)?
    var onHorizontalScrub: ((HorizontalScrubPhase) -> Void)?

    private let scrollView = UIScrollView()
    private var surfaceViews: [Int: ShortDramaPlayerSurfaceView] = [:]
    private weak var engine: ShortDramaPlayerEngine?

    private var episodeCount: Int = 0
    private var activeIndex: Int = 0
    private var isAspectFill: Bool = false
    private var isInteractionDisabled: Bool = false
    private var lastScrollTriggerID = UUID()
    private var lastLayoutSize: CGSize = .zero
    private var isProgrammaticScroll = false

    private var horizontalPan: UIPanGestureRecognizer!
    private var isScrubbingHorizontally = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        scrollView.isPagingEnabled = true
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.bounces = true
        scrollView.alwaysBounceVertical = false
        scrollView.decelerationRate = .fast
        scrollView.backgroundColor = .clear
        scrollView.delegate = self
        addSubview(scrollView)

        installGestures()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func installGestures() {
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.cancelsTouchesInView = false

        let singleTap = UITapGestureRecognizer(target: self, action: #selector(handleSingleTap))
        singleTap.numberOfTapsRequired = 1
        singleTap.cancelsTouchesInView = false
        singleTap.require(toFail: doubleTap)

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPress.minimumPressDuration = 0.35
        longPress.cancelsTouchesInView = false

        horizontalPan = UIPanGestureRecognizer(target: self, action: #selector(handleHorizontalPan(_:)))
        horizontalPan.delegate = self
        horizontalPan.cancelsTouchesInView = false

        scrollView.addGestureRecognizer(doubleTap)
        scrollView.addGestureRecognizer(singleTap)
        scrollView.addGestureRecognizer(longPress)
        scrollView.addGestureRecognizer(horizontalPan)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        if scrollView.frame != bounds {
            scrollView.frame = bounds
        }
        let sizeChanged = lastLayoutSize != bounds.size
        if sizeChanged {
            lastLayoutSize = bounds.size
            updateContentSizeAndFrames(snapOffsetToActive: true)
        }
    }

    func sync(
        engine: ShortDramaPlayerEngine,
        episodeCount: Int,
        activeIndex: Int,
        isAspectFill: Bool,
        isInteractionDisabled: Bool,
        scrollTriggerID: UUID
    ) {
        let countChanged = self.episodeCount != episodeCount
        let indexChanged = self.activeIndex != activeIndex
        let triggerChanged = self.lastScrollTriggerID != scrollTriggerID

        self.engine = engine
        self.episodeCount = max(0, episodeCount)
        self.activeIndex = self.episodeCount > 0 ? min(max(activeIndex, 0), self.episodeCount - 1) : 0
        self.isAspectFill = isAspectFill
        self.isInteractionDisabled = isInteractionDisabled
        self.lastScrollTriggerID = scrollTriggerID

        scrollView.isScrollEnabled = (self.episodeCount > 1 && !isInteractionDisabled)

        reconcileSurfaces()

        guard bounds.height > 0 else { return }
        if countChanged {
            updateContentSizeAndFrames(snapOffsetToActive: !scrollView.isDragging && !scrollView.isDecelerating)
        } else if (indexChanged || triggerChanged) && !scrollView.isDragging && !scrollView.isDecelerating {
            scrollToActiveIndex(animated: triggerChanged && !countChanged)
        }
    }

    private func reconcileSurfaces() {
        guard let engine else { return }
        let gravity: AVLayerVideoGravity = isAspectFill ? .resizeAspectFill : .resizeAspect

        guard episodeCount > 0 else {
            for (_, surface) in surfaceViews {
                surface.player = nil
                surface.removeFromSuperview()
            }
            surfaceViews.removeAll()
            engine.attachActivePlayerLayer(nil)
            return
        }

        let minIndex = max(0, activeIndex - 1)
        let maxIndex = min(episodeCount - 1, activeIndex + 1)
        let window = minIndex...maxIndex

        // Remove surfaces outside the 3-slot window
        for idx in Array(surfaceViews.keys) where !window.contains(idx) {
            surfaceViews[idx]?.player = nil
            surfaceViews[idx]?.removeFromSuperview()
            surfaceViews.removeValue(forKey: idx)
        }

        // Reuse existing surfaces in place (zero layer detachment = zero flicker)
        for idx in window {
            let surface: ShortDramaPlayerSurfaceView
            if let existing = surfaceViews[idx] {
                surface = existing
            } else {
                let created = ShortDramaPlayerSurfaceView()
                scrollView.addSubview(created)
                surfaceViews[idx] = created
                surface = created
            }
            surface.videoGravity = gravity
            surface.player = engine.isBackgroundAudioDetached ? nil : engine.player(forEpisode: idx)
            if bounds.width > 0 && bounds.height > 0 {
                let expectedFrame = CGRect(
                    x: 0,
                    y: CGFloat(idx) * bounds.height,
                    width: bounds.width,
                    height: bounds.height
                )
                if surface.frame != expectedFrame {
                    surface.frame = expectedFrame
                }
            }
        }

        engine.attachActivePlayerLayer(surfaceViews[activeIndex]?.playerLayer)
    }

    private func updateContentSizeAndFrames(snapOffsetToActive: Bool) {
        let pageWidth = bounds.width
        let pageHeight = bounds.height
        guard pageWidth > 0, pageHeight > 0 else { return }

        let totalHeight = CGFloat(max(1, episodeCount)) * pageHeight
        let targetContentSize = CGSize(width: pageWidth, height: totalHeight)
        if scrollView.contentSize != targetContentSize {
            scrollView.contentSize = targetContentSize
        }

        for (idx, surface) in surfaceViews {
            let frame = CGRect(x: 0, y: CGFloat(idx) * pageHeight, width: pageWidth, height: pageHeight)
            if surface.frame != frame {
                surface.frame = frame
            }
        }

        if snapOffsetToActive {
            let targetOffset = CGPoint(x: 0, y: CGFloat(activeIndex) * pageHeight)
            if abs(scrollView.contentOffset.y - targetOffset.y) > 0.5 {
                isProgrammaticScroll = true
                scrollView.setContentOffset(targetOffset, animated: false)
                isProgrammaticScroll = false
            }
        }
    }

    private func scrollToActiveIndex(animated: Bool) {
        let pageHeight = bounds.height
        guard pageHeight > 0 else { return }
        let currentPage = Int(round(scrollView.contentOffset.y / pageHeight))
        let targetOffset = CGPoint(x: 0, y: CGFloat(activeIndex) * pageHeight)
        guard abs(scrollView.contentOffset.y - targetOffset.y) > 1 else { return }

        // Smooth animation only for adjacent episode transitions (auto-advance / prev / next).
        let shouldAnimate = animated && abs(activeIndex - currentPage) == 1
        isProgrammaticScroll = true
        scrollView.setContentOffset(targetOffset, animated: shouldAnimate)
        if !shouldAnimate {
            isProgrammaticScroll = false
        }
    }

    // MARK: - UIScrollViewDelegate

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        isProgrammaticScroll = false
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        commitSettledPageIfNeeded()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate {
            commitSettledPageIfNeeded()
        }
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        isProgrammaticScroll = false
        commitSettledPageIfNeeded()
    }

    private func commitSettledPageIfNeeded() {
        guard !isProgrammaticScroll, bounds.height > 0, episodeCount > 0 else { return }
        let rawPage = Int(round(scrollView.contentOffset.y / bounds.height))
        let settled = min(max(rawPage, 0), episodeCount - 1)
        if settled != activeIndex {
            activeIndex = settled
            onPageSettled?(settled)
        }
    }

    // MARK: - Gestures

    @objc private func handleSingleTap() {
        guard !isInteractionDisabled else { return }
        onSingleTap?()
    }

    @objc private func handleDoubleTap() {
        guard !isInteractionDisabled else { return }
        onDoubleTap?()
    }

    @objc private func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
        switch recognizer.state {
        case .began:
            guard !isInteractionDisabled else { return }
            onBoostSpeedChanged?(true)
        case .ended, .cancelled, .failed:
            onBoostSpeedChanged?(false)
        default:
            break
        }
    }

    @objc private func handleHorizontalPan(_ recognizer: UIPanGestureRecognizer) {
        guard !isInteractionDisabled, bounds.width > 0 else { return }
        let translationX = recognizer.translation(in: self).x
        // Full-width drag corresponds to ±90s scrubbing, proportional and comfortable on phones.
        let deltaSeconds = Double(translationX / bounds.width) * 90.0
        switch recognizer.state {
        case .began:
            isScrubbingHorizontally = true
            onHorizontalScrub?(.began)
        case .changed:
            guard isScrubbingHorizontally else { return }
            onHorizontalScrub?(.changed(deltaSeconds: deltaSeconds))
        case .ended:
            if isScrubbingHorizontally {
                isScrubbingHorizontally = false
                onHorizontalScrub?(.ended(deltaSeconds: deltaSeconds))
            }
        case .cancelled, .failed:
            if isScrubbingHorizontally {
                isScrubbingHorizontally = false
                onHorizontalScrub?(.cancelled)
            }
        default:
            break
        }
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === horizontalPan {
            guard !isInteractionDisabled else { return false }
            let v = horizontalPan.velocity(in: self)
            return abs(v.x) > abs(v.y) * 1.25 && abs(v.x) > 12
        }
        return true
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        // Horizontal scrub must stay mutually exclusive with vertical paging.
        if gestureRecognizer === horizontalPan && otherGestureRecognizer === scrollView.panGestureRecognizer {
            return false
        }
        return false
    }
}
