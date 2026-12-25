import SwiftUI
import UIKit

/// Unified 120Hz interactive UIKit page-turn container supporting all custom paged modes:
/// `.cover`, `.customCurl`, `.depth`, `.wipe`, `.fade`, `.flip3D`, `.verticalCover`,
/// `.verticalSlide`, `.eInkFlash`, and `.none`.
struct InteractiveReaderPageRepresentable: UIViewControllerRepresentable {
    let pageTurnMode: PageTurnMode
    var bookTitle: String = ""
    let chapterTitle: String
    let chapterProgressText: String
    var chapterIndex: Int = 0
    var totalChapters: Int = 1
    let fullAttributedText: NSAttributedString
    let slices: [PageSlice]
    let currentPageIndex: Int
    let config: ReaderTypographyConfig
    let renderToken: UUID

    var hasPreviousChapter: Bool = false
    var hasNextChapter: Bool = false
    var previousChapterLastPage: AdjacentPagePreview? = nil
    var nextChapterFirstPage: AdjacentPagePreview? = nil
    var isLoadingChapter: Bool = false
    var tapPagingLayout: TapPagingLayout = .standard
    var tapZones: TapZoneConfiguration = TapZonePreset.classic.configuration
    var pageTurnTuning: PageTurnTuning = .default
    /// True in classical RTL vertical writing mode when horizontal swipe & transition mirror right-to-left.
    var reverseHorizontalPaging: Bool = false
    var highlightedParagraphIndex: Int? = nil
    var paragraphHighlights: [Int: String] = [:]
    var ttsSpokenParagraphIndex: Int? = nil
    /// When enabled on iPad, dragging Apple Pencil across text triggers instant paragraph highlight/annotation.
    var pencilDirectHighlightEnabled: Bool = true

    let onPageChanged: (Int) -> Void
    let onRequestNextChapter: () -> Void
    let onRequestPreviousChapter: () -> Void
    var onReachBookEnd: (() -> Void)? = nil
    let onToggleHUD: () -> Void
    var onSelectCommentAnchor: ((String) -> Void)? = nil
    var onLongPressParagraph: ((Int) -> Void)? = nil
    var onAvailableViewportSizeChanged: ((CGSize) -> Void)? = nil
    var onRenderedPageOverflow: ((CGSize) -> Void)? = nil
    /// Extra actions a custom grid cell can trigger. Nil means the controller falls back to the
    /// legacy left/right paging so an unconfigured caller keeps its behaviour.
    var onToggleBookmark: (() -> Void)? = nil
    var onToggleTheme: (() -> Void)? = nil
    var onShowAICompanion: (() -> Void)? = nil
    /// Apple Pencil double-tap or Pro squeeze barrel action (toggles Pencil direct-highlight vs paging).
    var onPencilBarrelAction: (() -> Void)? = nil
    var onChangeBrightness: ((Double) -> Void)? = nil
    /// Double-tap word selection: receives the selected text, the page plain text and the UTF-16 range.
    var onSelectText: ((String, String, ReaderTextSelection) -> Void)? = nil
    /// True while a selection is active, so page-turn taps are suppressed until it is dismissed.
    var hasActiveTextSelection: Bool = false
    /// True while the floating reader HUD is open so tapping the page dismisses HUD in 0ms without double-tap delay.
    var isHUDVisible: Bool = false


    func makeUIViewController(context: Context) -> InteractiveReaderPageContainerController {
        let controller = InteractiveReaderPageContainerController()
        controller.apply(state: self, animatedIfSameChapter: false)
        return controller
    }

    func updateUIViewController(_ uiViewController: InteractiveReaderPageContainerController, context: Context) {
        uiViewController.apply(state: self, animatedIfSameChapter: true)
    }

    static func dismantleUIViewController(_ uiViewController: InteractiveReaderPageContainerController, coordinator: ()) {
        uiViewController.teardownActiveTransitions()
    }
}

@MainActor
final class InteractiveReaderPageContainerController: UIViewController, UIGestureRecognizerDelegate, UIPencilInteractionDelegate {
    enum TurnDirection {
        case forward
        case reverse
    }

    struct ActiveTransition {
        let mode: PageTurnMode
        let direction: TurnDirection
        let targetVC: ReaderPageContentViewController
        let intensity: CGFloat
        var progress: CGFloat
        var shadowLayer: CAGradientLayer?
        var dimView: UIView?
        var flipShadeView: UIView?
        var curlBackContainer: UIView?
        var curlHighlightLayer: CAGradientLayer?
        var clipContainer: UIView?
        var clippedView: UIView?
        var inkSpreadView: InkSpreadTransitionView?
        var isAnimatingToEnd: Bool = false
        var animStartProgress: CGFloat = 0
        var animTargetProgress: CGFloat = 1
        var animStartTime: CFTimeInterval = 0
        var animDuration: CFTimeInterval = 0.28
        var shouldCompleteOnEnd: Bool = true
    }

    var state: InteractiveReaderPageRepresentable?
    var currentVC: ReaderPageContentViewController?
    var lastDisplayedPage: Int = 0
    private var lastRenderToken: UUID = UUID()
    var lastObservedSwiftUIPage: Int?
    /// Newest page SwiftUI asked for while a turn was still animating. Replayed when the
    /// animation settles; dropping it would leave the picture one page behind the model.
    var pendingPageIndex: Int?
    var emittedPagesQueue: [Int] = []
    private var lastReportedAvailableSize: CGSize = .zero
    var activeTransition: ActiveTransition?
    var flashOverlayView: UIView?
    /// True when the in-flight boundary turn curled into the "loading next chapter" placeholder.
    /// When a real preview page was used instead, the screen already shows the final picture and
    /// the hand-off must stay instant.
    var lastBoundaryShowedPlaceholder = false
    var lastBoundaryDirection: TurnDirection?
    /// renderToken a chapter hand-off was already requested for; blocks duplicate boundary swipes.
    var requestedBoundaryRenderToken: UUID?
    nonisolated(unsafe) var displayLink: CADisplayLink?
    var transitionEpoch: UInt64 = 0
    var notifyOnCompletion: Bool = true
    var panRecognizer: UIPanGestureRecognizer?
    var pencilPanRecognizer: UIPanGestureRecognizer?
    var doubleTapRecognizer: UITapGestureRecognizer?
    var didTriggerPencilHighlightOnCurrentStroke: Bool = false
    var didTriggerBookEndOnCurrentPan: Bool = false
    var didCommitInstantPanTurn: Bool = false
    var lastInteractionPoint: CGPoint?
    var panActivationDelta: CGFloat = 0

    var isTransitioning: Bool { activeTransition != nil }
    var activeTuning: PageTurnTuning { state?.pageTurnTuning ?? .default }

    deinit {
        displayLink?.invalidate()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.clipsToBounds = true
        view.backgroundColor = .clear

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.delegate = self
        pan.maximumNumberOfTouches = 1
        pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        view.addGestureRecognizer(pan)
        panRecognizer = pan

        let pencilPan = UIPanGestureRecognizer(target: self, action: #selector(handlePencilHighlightPan(_:)))
        pencilPan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        pencilPan.maximumNumberOfTouches = 1
        view.addGestureRecognizer(pencilPan)
        pencilPanRecognizer = pencilPan

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPress.minimumPressDuration = 0.42
        view.addGestureRecognizer(longPress)

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.cancelsTouchesInView = true
        tap.require(toFail: pan)
        tap.require(toFail: longPress)
        view.addGestureRecognizer(tap)

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.delegate = self
        // Single tap waits for double tap only where `gestureRecognizer(_:shouldReceive:)` accepts
        // the touch (non-paging zones), eliminating ~280ms latency on paging taps.
        tap.require(toFail: doubleTap)
        view.addGestureRecognizer(doubleTap)
        doubleTapRecognizer = doubleTap

        let pencilInteraction = UIPencilInteraction()
        pencilInteraction.delegate = self
        view.addInteraction(pencilInteraction)
    }

    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
        state?.onPencilBarrelAction?()
    }

    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        guard squeeze.phase == .ended else { return }
        state?.onPencilBarrelAction?()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        reportAvailableSizeIfNeeded()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if activeTransition == nil {
            currentVC?.view.frame = view.bounds
        }
        flashOverlayView?.frame = view.bounds
        reportAvailableSizeIfNeeded()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        reportAvailableSizeIfNeeded()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // Stop CADisplayLink and settle any active transition so re-appearing never strands `isTransitioning`.
        if let active = activeTransition {
            finalizeTransition(completed: active.shouldCompleteOnEnd, notifyCallback: notifyOnCompletion)
        } else {
            stopDisplayLink()
        }
    }

    private func reportAvailableSizeIfNeeded() {
        guard view.window != nil,
              view.bounds.width > 40,
              view.bounds.height > 80,
              let callback = state?.onAvailableViewportSizeChanged else { return }
        let insets = ReaderPageRenderCache.effectiveSafeAreaInsets(for: view)
        let available: CGSize
        if let config = state?.config {
            available = ReaderPageRenderCache.availableViewportSize(
                boundsSize: view.bounds.size,
                safeAreaInsets: insets,
                config: config
            )
        } else {
            available = CGSize(
                width: view.bounds.width,
                height: max(80, view.bounds.height - insets.top - insets.bottom)
            )
        }
        guard available.width > 40, available.height > 80 else { return }
        if abs(available.width - lastReportedAvailableSize.width) > 0.5
            || abs(available.height - lastReportedAvailableSize.height) > 0.5 {
            lastReportedAvailableSize = available
            Task { @MainActor [weak self] in
                callback(available)
                self?.schedulePrewarmNextPage()
            }
        }
    }

    // MARK: - SwiftUI State Sync

    func apply(state newState: InteractiveReaderPageRepresentable, animatedIfSameChapter: Bool) {
        let previousState = self.state
        self.state = newState
        pencilPanRecognizer?.isEnabled = newState.pencilDirectHighlightEnabled
        if newState.pencilDirectHighlightEnabled {
            panRecognizer?.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        } else {
            panRecognizer?.allowedTouchTypes = [
                NSNumber(value: UITouch.TouchType.direct.rawValue),
                NSNumber(value: UITouch.TouchType.pencil.rawValue)
            ]
        }
        if newState.pageTurnMode == .inkSpread {
            InkSpreadTransitionView.prewarmMetalPipelineIfNeeded()
        }
        if previousState?.config.leftMargin != newState.config.leftMargin
            || previousState?.config.rightMargin != newState.config.rightMargin {
            reportAvailableSizeIfNeeded()
        }

        let hasWallpaper = (newState.config.paperBackgroundImageFilename?.isEmpty == false)
        let containerBg = hasWallpaper ? UIColor.clear : newState.config.resolvedBackgroundUIColor
        view.backgroundColor = containerBg
        view.isOpaque = !hasWallpaper
        view.superview?.backgroundColor = containerBg

        if let currentVC {
            currentVC.setHighlightedParagraphIndex(newState.highlightedParagraphIndex)
            currentVC.setParagraphHighlights(newState.paragraphHighlights)
            currentVC.setTTSSpokenParagraphIndex(newState.ttsSpokenParagraphIndex)
            currentVC.setLoadingPlaceholderHidden(newState.isLoadingChapter)
        }

        let safePage = min(max(0, newState.currentPageIndex), max(0, newState.slices.count - 1))
        let isSameChapter = (previousState != nil && lastRenderToken == newState.renderToken)
        let isSameMode = (previousState?.pageTurnMode == newState.pageTurnMode)

        if currentVC == nil || !isSameChapter || !isSameMode {
            // 目录/章节/模式整体替换，旧导航目标已失效，先丢弃以免在 finalize 里被执行。
            pendingPageIndex = nil
            // A chapter always arrives with a brand-new renderToken. If the boundary curl into the
            // loading placeholder is still on screen, snap it finished first so the hand-off can
            // continue the same gesture instead of being discarded.
            if activeTransition != nil, lastBoundaryShowedPlaceholder, isSameMode {
                finalizeTransition(completed: true, notifyCallback: false)
            }
            let handoffDirection = lastBoundaryDirection
            let shouldAnimateHandoff = animatedIfSameChapter
                && currentVC != nil
                && isSameMode
                && activeTransition == nil
                && lastBoundaryShowedPlaceholder
                && newState.pageTurnMode != .none
                && newState.pageTurnMode != .vertical
            cancelActiveTransitionImmediately()
            emittedPagesQueue.removeAll()
            lastBoundaryShowedPlaceholder = false
            lastBoundaryDirection = nil
            lastRenderToken = newState.renderToken
            requestedBoundaryRenderToken = nil
            lastObservedSwiftUIPage = safePage
            // Continue the curl from the loading placeholder into the real page so the crossing
            // stays animated instead of snapping.
            if shouldAnimateHandoff,
               let handoffDirection,
               beginInteractiveTransition(direction: handoffDirection, mode: newState.pageTurnMode, explicitPageIndex: safePage) {
                animateActiveTransition(
                    to: 1.0,
                    duration: defaultDuration(for: newState.pageTurnMode),
                    completeOnEnd: true,
                    notifyCallback: false
                )
                return
            }
            lastDisplayedPage = safePage
            mountSinglePage(makePageVC(at: safePage, state: newState))
            return
        }

        if let idx = emittedPagesQueue.firstIndex(of: safePage) {
            emittedPagesQueue.removeSubrange(0...idx)
            lastObservedSwiftUIPage = safePage
            return
        }

        if safePage == lastDisplayedPage {
            lastObservedSwiftUIPage = safePage
            return
        }

        // Ignore stale SwiftUI re-renders whose page index hasn't changed externally.
        if safePage == lastObservedSwiftUIPage {
            return
        }

        // 动画进行中不能丢掉外部导航请求（音量键/TTS 等会连续翻页）：先挂起，动画结束后再执行。
        guard activeTransition == nil else {
            // 保留 emittedPagesQueue，迟到的自身回传仍要能被消化。
            pendingPageIndex = safePage
            return
        }
        emittedPagesQueue.removeAll()
        lastObservedSwiftUIPage = safePage
        let direction: TurnDirection = safePage > lastDisplayedPage ? .forward : .reverse
        if animatedIfSameChapter && abs(safePage - lastDisplayedPage) == 1 {
            triggerProgrammaticTurn(direction: direction, targetPageIndex: safePage, notifyPageChanged: false)
        } else {
            lastDisplayedPage = safePage
            mountSinglePage(makePageVC(at: safePage, state: newState))
        }
    }

    // MARK: - Child VC Construction & Mounting

    func makePageVC(at index: Int, state: InteractiveReaderPageRepresentable) -> ReaderPageContentViewController {
        let safeIndex = min(max(0, index), max(0, state.slices.count - 1))
        let sliceText: NSAttributedString
        if state.slices.indices.contains(safeIndex),
           NSMaxRange(state.slices[safeIndex].range) <= state.fullAttributedText.length {
            sliceText = TextPaginator.pageAttributedSubstring(
                from: state.fullAttributedText,
                range: state.slices[safeIndex].range
            )
        } else {
            sliceText = state.fullAttributedText
        }
        let vc = ReaderPageContentViewController(
            pageIndex: safeIndex,
            pageCount: max(1, state.slices.count),
            bookTitle: state.bookTitle,
            chapterTitle: state.chapterTitle,
            chapterProgressText: state.chapterProgressText,
            pageAttributedText: sliceText,
            config: state.config,
            boundaryRole: .current,
            fallbackSafeAreaInsets: ReaderPageRenderCache.effectiveSafeAreaInsets(for: view),
            renderToken: state.renderToken,
            chapterIndex: state.chapterIndex,
            totalChapters: state.totalChapters
        )
        vc.onRenderedPageOverflow = { [weak self] availableSize in
            guard let self else { return }
            self.lastReportedAvailableSize = availableSize
            self.state?.onRenderedPageOverflow?(availableSize)
        }
        vc.setHighlightedParagraphIndex(state.highlightedParagraphIndex)
        vc.setParagraphHighlights(state.paragraphHighlights)
        vc.setTTSSpokenParagraphIndex(state.ttsSpokenParagraphIndex)
        return vc
    }

    private func makeAdjacentBoundaryVC(role: ReaderPageBoundaryRole, state: InteractiveReaderPageRepresentable) -> ReaderPageContentViewController? {
        switch role {
        case .current:
            return nil
        case .nextChapter:
            guard state.hasNextChapter else { return nil }
            if let preview = state.nextChapterFirstPage {
                return ReaderPageContentViewController(
                    pageIndex: preview.pageIndex,
                    pageCount: preview.pageCount,
                    bookTitle: state.bookTitle,
                    chapterTitle: preview.chapterTitle,
                    chapterProgressText: preview.chapterProgressText,
                    pageAttributedText: preview.pageAttributedText,
                    config: state.config,
                    boundaryRole: .nextChapter,
                    fallbackSafeAreaInsets: ReaderPageRenderCache.effectiveSafeAreaInsets(for: view),
                    renderToken: state.renderToken
                )
            }
            let vc = ReaderPageContentViewController(
                pageIndex: 0,
                pageCount: 1,
                chapterTitle: "",
                chapterProgressText: state.chapterProgressText,
                pageAttributedText: NSAttributedString(),
                config: state.config,
                boundaryRole: .nextChapter,
                fallbackSafeAreaInsets: ReaderPageRenderCache.effectiveSafeAreaInsets(for: view),
                loadingPlaceholderText: "正在加载下一章…"
            )
            vc.setLoadingPlaceholderHidden(state.isLoadingChapter)
            return vc
        case .previousChapter:
            guard state.hasPreviousChapter else { return nil }
            if let preview = state.previousChapterLastPage {
                return ReaderPageContentViewController(
                    pageIndex: preview.pageIndex,
                    pageCount: preview.pageCount,
                    bookTitle: state.bookTitle,
                    chapterTitle: preview.chapterTitle,
                    chapterProgressText: preview.chapterProgressText,
                    pageAttributedText: preview.pageAttributedText,
                    config: state.config,
                    boundaryRole: .previousChapter,
                    fallbackSafeAreaInsets: ReaderPageRenderCache.effectiveSafeAreaInsets(for: view),
                    renderToken: state.renderToken
                )
            }
            let vc = ReaderPageContentViewController(
                pageIndex: 0,
                pageCount: 1,
                chapterTitle: "",
                chapterProgressText: state.chapterProgressText,
                pageAttributedText: NSAttributedString(),
                config: state.config,
                boundaryRole: .previousChapter,
                fallbackSafeAreaInsets: ReaderPageRenderCache.effectiveSafeAreaInsets(for: view),
                loadingPlaceholderText: "正在加载上一章…"
            )
            vc.setLoadingPlaceholderHidden(state.isLoadingChapter)
            return vc
        }
    }

    func targetVC(for direction: TurnDirection, explicitPageIndex: Int? = nil) -> ReaderPageContentViewController? {
        guard let state else { return nil }
        if let explicitPageIndex {
            return makePageVC(at: explicitPageIndex, state: state)
        }
        switch direction {
        case .forward:
            if currentVC?.boundaryRole == .previousChapter {
                // Reversing out of the previous-chapter placeholder returns to the page we left.
                requestedBoundaryRenderToken = nil
                lastBoundaryShowedPlaceholder = false
                return makePageVC(at: lastDisplayedPage, state: state)
            }
            if currentVC?.boundaryRole == .nextChapter { return nil }
            let nextIndex = lastDisplayedPage + 1
            if nextIndex < state.slices.count {
                return makePageVC(at: nextIndex, state: state)
            }
            lastBoundaryShowedPlaceholder = (state.nextChapterFirstPage == nil)
            lastBoundaryDirection = .forward
            return makeAdjacentBoundaryVC(role: .nextChapter, state: state)
        case .reverse:
            if currentVC?.boundaryRole == .nextChapter {
                requestedBoundaryRenderToken = nil
                lastBoundaryShowedPlaceholder = false
                return makePageVC(at: lastDisplayedPage, state: state)
            }
            if currentVC?.boundaryRole == .previousChapter { return nil }
            if lastDisplayedPage > 0 {
                return makePageVC(at: lastDisplayedPage - 1, state: state)
            }
            lastBoundaryShowedPlaceholder = (state.previousChapterLastPage == nil)
            lastBoundaryDirection = .reverse
            return makeAdjacentBoundaryVC(role: .previousChapter, state: state)
        }
    }

    func schedulePrewarmNextPage(around explicitPage: Int? = nil) {
        guard let state,
              (explicitPage != nil || activeTransition == nil),
              view.bounds.width > 10,
              view.bounds.height > 10 else { return }
        let targetPage = explicitPage ?? lastDisplayedPage
        let scale = WindowSceneResolver.displayScale(for: view)
        let sa = ReaderPageRenderCache.effectiveSafeAreaInsets(for: view)
        ReaderPageRenderCache.shared.prewarmPages(
            around: targetPage,
            renderToken: state.renderToken,
            fullAttributedText: state.fullAttributedText,
            slices: state.slices,
            config: state.config,
            size: view.bounds.size,
            scale: scale,
            safeTop: sa.top,
            safeBottom: sa.bottom,
            safeLeft: sa.left,
            safeRight: sa.right,
            paragraphHighlights: state.paragraphHighlights
        )
        if targetPage >= max(0, state.slices.count - 2), let nextPreview = state.nextChapterFirstPage {
            ReaderPageRenderCache.shared.prewarmBoundaryPage(
                preview: nextPreview,
                role: .nextChapter,
                renderToken: state.renderToken,
                config: state.config,
                size: view.bounds.size,
                scale: scale,
                safeTop: sa.top,
                safeBottom: sa.bottom,
                safeLeft: sa.left,
                safeRight: sa.right
            )
        }
        if targetPage <= 1, let prevPreview = state.previousChapterLastPage {
            ReaderPageRenderCache.shared.prewarmBoundaryPage(
                preview: prevPreview,
                role: .previousChapter,
                renderToken: state.renderToken,
                config: state.config,
                size: view.bounds.size,
                scale: scale,
                safeTop: sa.top,
                safeBottom: sa.bottom,
                safeLeft: sa.left,
                safeRight: sa.right
            )
        }
    }

    func mountSinglePage(_ newVC: ReaderPageContentViewController) {
        if let old = currentVC {
            resetVisualTransforms(on: old.view)
            old.willMove(toParent: nil)
            old.view.removeFromSuperview()
            old.removeFromParent()
        }
        addChild(newVC)
        newVC.view.frame = view.bounds
        newVC.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(newVC.view)
        newVC.didMove(toParent: self)
        newVC.view.layoutIfNeeded()
        currentVC = newVC
        if view.window != nil {
            schedulePrewarmNextPage()
        }
    }
}
