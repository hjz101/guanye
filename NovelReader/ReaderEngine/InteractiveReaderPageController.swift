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
    /// Extra actions a custom grid cell can trigger. Nil means the controller falls back to the
    /// legacy left/right paging so an unconfigured caller keeps its behaviour.
    var onToggleBookmark: (() -> Void)? = nil
    var onToggleTheme: (() -> Void)? = nil
    var onShowAICompanion: (() -> Void)? = nil
    var onChangeBrightness: ((Double) -> Void)? = nil
    /// Double-tap word selection: receives the selected text, the page plain text and the UTF-16 range.
    var onSelectText: ((String, String, ReaderTextSelection) -> Void)? = nil
    /// True while a selection is active, so page-turn taps are suppressed until it is dismissed.
    var hasActiveTextSelection: Bool = false


    func makeUIViewController(context: Context) -> InteractiveReaderPageContainerController {
        let controller = InteractiveReaderPageContainerController()
        controller.apply(state: self, animatedIfSameChapter: false)
        return controller
    }

    func updateUIViewController(_ uiViewController: InteractiveReaderPageContainerController, context: Context) {
        uiViewController.apply(state: self, animatedIfSameChapter: true)
    }
}

@MainActor
final class InteractiveReaderPageContainerController: UIViewController, UIGestureRecognizerDelegate {
    enum TurnDirection {
        case forward
        case reverse
    }

    private struct ActiveTransition {
        let mode: PageTurnMode
        let direction: TurnDirection
        let targetVC: ReaderPageContentViewController
        var progress: CGFloat
        var shadowLayer: CAGradientLayer?
        var dimView: UIView?
        var curlBackContainer: UIView?
        var curlHighlightLayer: CAGradientLayer?
        var clipContainer: UIView?
        var clippedView: UIView?
        var isAnimatingToEnd: Bool = false
        var animStartProgress: CGFloat = 0
        var animTargetProgress: CGFloat = 1
        var animStartTime: CFTimeInterval = 0
        var animDuration: CFTimeInterval = 0.28
        var shouldCompleteOnEnd: Bool = true
    }

    private var state: InteractiveReaderPageRepresentable?
    private(set) var currentVC: ReaderPageContentViewController?
    private(set) var lastDisplayedPage: Int = 0
    private var lastRenderToken: UUID = UUID()
    private var lastObservedSwiftUIPage: Int?
    /// Newest page SwiftUI asked for while a turn was still animating. Replayed when the
    /// animation settles; dropping it would leave the picture one page behind the model.
    private var pendingPageIndex: Int?
    private var emittedPagesQueue: [Int] = []
    private var lastReportedAvailableSize: CGSize = .zero
    private var activeTransition: ActiveTransition?
    private var flashOverlayView: UIView?
    /// True when the in-flight boundary turn curled into the "loading next chapter" placeholder.
    /// When a real preview page was used instead, the screen already shows the final picture and
    /// the hand-off must stay instant.
    private var lastBoundaryShowedPlaceholder = false
    private var lastBoundaryDirection: TurnDirection?
    nonisolated(unsafe) private var displayLink: CADisplayLink?
    private var panRecognizer: UIPanGestureRecognizer?

    var isTransitioning: Bool { activeTransition != nil }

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
        view.addGestureRecognizer(pan)
        panRecognizer = pan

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
        // Single tap must wait for the double tap, otherwise the first tap turns the page before
        // the word-selection gesture gets a chance to win.
        tap.require(toFail: doubleTap)
        view.addGestureRecognizer(doubleTap)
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
        stopDisplayLink()
    }

    private func reportAvailableSizeIfNeeded() {
        let insets = view.safeAreaInsets
        let available = CGSize(
            width: view.bounds.width,
            height: max(80, view.bounds.height - insets.top - insets.bottom)
        )
        guard available.width > 40, available.height > 80 else { return }
        if abs(available.width - lastReportedAvailableSize.width) > 0.5
            || abs(available.height - lastReportedAvailableSize.height) > 0.5 {
            lastReportedAvailableSize = available
            let callback = state?.onAvailableViewportSizeChanged
            Task { @MainActor in
                callback?(available)
            }
        }
    }

    // MARK: - SwiftUI State Sync

    func apply(state newState: InteractiveReaderPageRepresentable, animatedIfSameChapter: Bool) {
        let previousState = self.state
        self.state = newState

        let hasWallpaper = (newState.config.paperBackgroundImageFilename?.isEmpty == false)
        let containerBg = hasWallpaper ? UIColor.clear : newState.config.resolvedBackgroundUIColor
        view.backgroundColor = containerBg
        view.isOpaque = !hasWallpaper
        view.superview?.backgroundColor = containerBg

        if let currentVC {
            currentVC.setHighlightedParagraphIndex(newState.highlightedParagraphIndex)
            currentVC.setParagraphHighlights(newState.paragraphHighlights)
            currentVC.setTTSSpokenParagraphIndex(newState.ttsSpokenParagraphIndex)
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
            fallbackSafeAreaInsets: view.safeAreaInsets,
            renderToken: state.renderToken
        )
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
                    fallbackSafeAreaInsets: view.safeAreaInsets
                )
            }
            let loadingAttr = NSAttributedString(
                string: "\n\n正在加载下一章...",
                attributes: [
                    .font: state.config.resolvedUIFont(size: state.config.fontSize, weight: .regular),
                    .foregroundColor: state.config.resolvedSecondaryUIColor
                ]
            )
            return ReaderPageContentViewController(
                pageIndex: 0,
                pageCount: 1,
                chapterTitle: "即将进入下一章",
                chapterProgressText: state.chapterProgressText,
                pageAttributedText: loadingAttr,
                config: state.config,
                boundaryRole: .nextChapter,
                fallbackSafeAreaInsets: view.safeAreaInsets
            )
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
                    fallbackSafeAreaInsets: view.safeAreaInsets
                )
            }
            let loadingAttr = NSAttributedString(
                string: "\n\n正在返回上一章...",
                attributes: [
                    .font: state.config.resolvedUIFont(size: state.config.fontSize, weight: .regular),
                    .foregroundColor: state.config.resolvedSecondaryUIColor
                ]
            )
            return ReaderPageContentViewController(
                pageIndex: 0,
                pageCount: 1,
                chapterTitle: "即将返回上一章",
                chapterProgressText: state.chapterProgressText,
                pageAttributedText: loadingAttr,
                config: state.config,
                boundaryRole: .previousChapter,
                fallbackSafeAreaInsets: view.safeAreaInsets
            )
        }
    }

    private func targetVC(for direction: TurnDirection, explicitPageIndex: Int? = nil) -> ReaderPageContentViewController? {
        guard let state else { return nil }
        if let explicitPageIndex {
            return makePageVC(at: explicitPageIndex, state: state)
        }
        switch direction {
        case .forward:
            let nextIndex = lastDisplayedPage + 1
            if nextIndex < state.slices.count {
                return makePageVC(at: nextIndex, state: state)
            }
            lastBoundaryShowedPlaceholder = (state.nextChapterFirstPage == nil)
            lastBoundaryDirection = .forward
            return makeAdjacentBoundaryVC(role: .nextChapter, state: state)
        case .reverse:
            if lastDisplayedPage > 0 {
                return makePageVC(at: lastDisplayedPage - 1, state: state)
            }
            lastBoundaryShowedPlaceholder = (state.previousChapterLastPage == nil)
            lastBoundaryDirection = .reverse
            return makeAdjacentBoundaryVC(role: .previousChapter, state: state)
        }
    }

    private func schedulePrewarmNextPage() {
        guard let state,
              activeTransition == nil,
              view.bounds.width > 10,
              view.bounds.height > 10 else { return }
        let scale = view.window?.screen.scale
            ?? (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.screen.scale
            ?? 2.0
        let sa = view.safeAreaInsets
        ReaderPageRenderCache.shared.prewarmPages(
            around: lastDisplayedPage,
            renderToken: state.renderToken,
            fullAttributedText: state.fullAttributedText,
            slices: state.slices,
            config: state.config,
            size: view.bounds.size,
            scale: scale,
            safeTop: sa.top,
            safeBottom: sa.bottom,
            paragraphHighlights: state.paragraphHighlights
        )
    }

    private func mountSinglePage(_ newVC: ReaderPageContentViewController) {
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
        schedulePrewarmNextPage()
    }

    // MARK: - Gesture Recognizers

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === panRecognizer,
              let pan = gestureRecognizer as? UIPanGestureRecognizer,
              let state else { return true }
        let velocity = pan.velocity(in: view)
        if state.pageTurnMode.isVerticalPaged {
            return abs(velocity.y) > abs(velocity.x)
        } else {
            return abs(velocity.x) >= abs(velocity.y)
        }
    }

    @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
        guard let state, let tapView = gesture.view, !state.hasActiveTextSelection,
              let currentVC, let onSelectText = state.onSelectText else { return }
        let location = gesture.location(in: tapView)
        let pointInPage = currentVC.view.convert(location, from: tapView)
        guard let index = currentVC.characterIndex(at: pointInPage) else { return }
        let pageText = currentVC.selectionText
        let range = ReaderTextSelectionResolver.wordRange(at: index, in: pageText)
        let selected = ReaderTextSelectionResolver.selectedText(in: pageText, range: range)
        guard !selected.isEmpty else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onSelectText(selected, pageText, range)
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        guard let state, let tapView = gesture.view else { return }
        // While a selection is active, taps outside it are consumed by ReaderView's dismiss layer;
        // don't also turn the page underneath it.
        if state.hasActiveTextSelection { return }
        // Fast-reader ergonomics: always snap-finish any in-flight turn cleanly so rapid taps never vanish or stall.
        if let active = activeTransition {
            // 新手势比排队中的外部导航更新，先丢弃避免 finalize 里又开一个新过渡互相覆盖。
            pendingPageIndex = nil
            finalizeTransition(completed: active.shouldCompleteOnEnd, notifyCallback: true)
        }

        let location = gesture.location(in: tapView)
        let width = tapView.bounds.width
        guard width > 0 else { return }

        if let onSelectCommentAnchor = state.onSelectCommentAnchor, let currentVC {
            let pointInPage = currentVC.view.convert(location, from: tapView)
            if let anchorID = currentVC.commentAnchorID(at: pointInPage) {
                onSelectCommentAnchor(anchorID)
                return
            }
        }

        // The custom grid takes precedence: it maps a point to one of 9 actions.
        if let cell = TapZoneConfiguration.cell(at: location, in: tapView.bounds.size) {
            let action = state.tapZones[cell.row, cell.column]
            let actions = TapZoneActions(
                nextPage: { [weak self] in self?.triggerProgrammaticTurn(direction: .forward) },
                previousPage: { [weak self] in self?.triggerProgrammaticTurn(direction: .reverse) },
                toggleHUD: state.onToggleHUD,
                toggleBookmark: { state.onToggleBookmark?() },
                toggleTheme: { state.onToggleTheme?() },
                showAICompanion: { state.onShowAICompanion?() },
                changeBrightness: { delta in state.onChangeBrightness?(delta) }
            )
            if actions.perform(action) { return }
        }

        if location.x < width * 0.30 {
            switch state.tapPagingLayout {
            case .standard:
                triggerProgrammaticTurn(direction: .reverse)
            case .oneHandForward, .leftHanded:
                triggerProgrammaticTurn(direction: .forward)
            }
        } else if location.x > width * 0.70 {
            switch state.tapPagingLayout {
            case .standard, .oneHandForward:
                triggerProgrammaticTurn(direction: .forward)
            case .leftHanded:
                triggerProgrammaticTurn(direction: .reverse)
            }
        } else {
            state.onToggleHUD()
        }
    }

    @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began,
              activeTransition == nil,
              let state,
              let onLongPressParagraph = state.onLongPressParagraph,
              let currentVC,
              let hostView = gesture.view else {
            return
        }
        let location = gesture.location(in: hostView)
        let pointInPage = currentVC.view.convert(location, from: hostView)
        if let paraIdx = currentVC.paragraphIndex(at: pointInPage) {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            onLongPressParagraph(paraIdx)
        }
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        guard let state else { return }
        let mode = state.pageTurnMode
        let translation = gesture.translation(in: view)
        let velocity = gesture.velocity(in: view)
        let isVertical = mode.isVerticalPaged
        let axisDelta = isVertical ? translation.y : translation.x
        let axisVelocity = isVertical ? velocity.y : velocity.x
        let axisLength = max(1, isVertical ? view.bounds.height : view.bounds.width)

        switch gesture.state {
        case .began:
            if let active = activeTransition {
                // 新手势比排队中的外部导航更新，先丢弃避免 finalize 里又开一个新过渡互相覆盖。
                pendingPageIndex = nil
                finalizeTransition(completed: active.shouldCompleteOnEnd, notifyCallback: true)
            }
            if abs(axisDelta) > 2 || abs(axisVelocity) > 20 {
                let dir: TurnDirection = (axisDelta != 0 ? axisDelta < 0 : axisVelocity < 0) ? .forward : .reverse
                beginInteractiveTransition(direction: dir, mode: mode)
            }

        case .changed:
            if activeTransition == nil {
                guard abs(axisDelta) > 4 else { return }
                let dir: TurnDirection = axisDelta < 0 ? .forward : .reverse
                beginInteractiveTransition(direction: dir, mode: mode)
            }
            guard var transition = activeTransition, !transition.isAnimatingToEnd else { return }
            let rawProgress: CGFloat = transition.direction == .forward
                ? (-axisDelta / axisLength)
                : (axisDelta / axisLength)
            let clamped = min(max(rawProgress, 0), 1)
            transition.progress = clamped
            activeTransition = transition
            applyVisualProgress(clamped, for: transition)

        case .ended, .cancelled, .failed:
            guard let transition = activeTransition, !transition.isAnimatingToEnd else { return }
            let forwardVelocity = transition.direction == .forward ? -axisVelocity : axisVelocity
            let shouldComplete: Bool
            if gesture.state == .cancelled || gesture.state == .failed {
                shouldComplete = false
            } else {
                shouldComplete = transition.progress > 0.24 || forwardVelocity > 360
            }

            if mode == .none {
                finalizeTransition(completed: shouldComplete, notifyCallback: true)
            } else if mode == .eInkFlash {
                if shouldComplete {
                    runEInkFlashCommit(transition: transition, notifyCallback: true)
                } else {
                    finalizeTransition(completed: false, notifyCallback: false)
                }
            } else {
                let remaining = shouldComplete ? (1.0 - transition.progress) : transition.progress
                let baseDuration = defaultDuration(for: mode)
                let duration = max(0.08, min(baseDuration, baseDuration * Double(remaining) + 0.06))
                animateActiveTransition(to: shouldComplete ? 1.0 : 0.0, duration: duration, completeOnEnd: shouldComplete)
            }

        default:
            break
        }
    }

    // MARK: - Programmatic & Interactive Transition Engine

    func triggerProgrammaticTurn(direction: TurnDirection, targetPageIndex: Int? = nil, notifyPageChanged: Bool = true) {
        guard let state else { return }
        // 显式翻页请求比排队中的导航新，丢弃旧的挂起目标，避免动画结束后又被拉回另一页。
        pendingPageIndex = nil
        if let active = activeTransition {
            finalizeTransition(completed: active.shouldCompleteOnEnd, notifyCallback: notifyOnCompletion)
        }
        let mode = state.pageTurnMode
        guard beginInteractiveTransition(direction: direction, mode: mode, explicitPageIndex: targetPageIndex) else {
            return
        }
        guard let transition = activeTransition else { return }

        if mode == .none {
            finalizeTransition(completed: true, notifyCallback: notifyPageChanged)
            return
        }
        if mode == .eInkFlash {
            runEInkFlashCommit(transition: transition, notifyCallback: notifyPageChanged)
            return
        }
        animateActiveTransition(to: 1.0, duration: defaultDuration(for: mode), completeOnEnd: true, notifyCallback: notifyPageChanged)
    }

    @discardableResult
    private func beginInteractiveTransition(
        direction: TurnDirection,
        mode: PageTurnMode,
        explicitPageIndex: Int? = nil
    ) -> Bool {
        // 上一次 finalize 可能已补执行挂起的导航并开了新过渡，覆盖它会留下无主的子控制器。
        guard activeTransition == nil,
              let currentVC,
              let incomingVC = targetVC(for: direction, explicitPageIndex: explicitPageIndex) else {
            return false
        }

        addChild(incomingVC)
        incomingVC.view.frame = view.bounds
        incomingVC.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        incomingVC.view.layoutIfNeeded()

        var transition = ActiveTransition(
            mode: mode,
            direction: direction,
            targetVC: incomingVC,
            progress: 0
        )

        let bounds = view.bounds
        switch mode {
        case .cover, .depth, .verticalCover:
            if direction == .forward {
                view.insertSubview(incomingVC.view, belowSubview: currentVC.view)
            } else {
                view.insertSubview(incomingVC.view, aboveSubview: currentVC.view)
            }
            let shadow = makeEdgeShadowLayer(vertical: mode == .verticalCover)
            view.layer.addSublayer(shadow)
            transition.shadowLayer = shadow
            if mode == .depth {
                let dim = UIView(frame: bounds)
                dim.backgroundColor = UIColor.black.withAlphaComponent(0.18)
                dim.isUserInteractionEnabled = false
                if direction == .forward {
                    view.insertSubview(dim, aboveSubview: incomingVC.view)
                } else {
                    view.insertSubview(dim, aboveSubview: currentVC.view)
                }
                transition.dimView = dim
            }

        case .verticalSlide:
            view.insertSubview(incomingVC.view, aboveSubview: currentVC.view)

        case .fade:
            view.insertSubview(incomingVC.view, aboveSubview: currentVC.view)
            incomingVC.view.alpha = 0

        case .wipe:
            // Pure hardware scissor clip (`clipsToBounds` container) instead of `CAShapeLayer` mask
            // so Core Animation never allocates a full-screen off-screen render pass at 120Hz.
            let clipContainer = UIView(frame: bounds)
            clipContainer.clipsToBounds = true
            clipContainer.isUserInteractionEnabled = false
            if direction == .forward {
                view.insertSubview(incomingVC.view, belowSubview: currentVC.view)
                view.insertSubview(clipContainer, aboveSubview: incomingVC.view)
                currentVC.view.frame = bounds
                clipContainer.addSubview(currentVC.view)
                transition.clippedView = currentVC.view
            } else {
                view.insertSubview(clipContainer, aboveSubview: currentVC.view)
                incomingVC.view.frame = bounds
                clipContainer.addSubview(incomingVC.view)
                transition.clippedView = incomingVC.view
            }
            transition.clipContainer = clipContainer
            let shadow = makeEdgeShadowLayer(vertical: false)
            view.layer.addSublayer(shadow)
            transition.shadowLayer = shadow

        case .customCurl:
            let clipContainer = UIView(frame: bounds)
            clipContainer.clipsToBounds = true
            clipContainer.isUserInteractionEnabled = false
            if direction == .forward {
                view.insertSubview(incomingVC.view, belowSubview: currentVC.view)
                view.insertSubview(clipContainer, aboveSubview: incomingVC.view)
                currentVC.view.frame = bounds
                clipContainer.addSubview(currentVC.view)
                transition.clippedView = currentVC.view
            } else {
                view.insertSubview(clipContainer, aboveSubview: currentVC.view)
                incomingVC.view.frame = bounds
                clipContainer.addSubview(incomingVC.view)
                transition.clippedView = incomingVC.view
            }
            transition.clipContainer = clipContainer

            // Zero-copy mirrored curl backside strip with cylindrical paper specular highlight + drop shadow.
            let sourceVC = direction == .forward ? currentVC : incomingVC
            let backContainer = UIView(frame: .zero)
            backContainer.clipsToBounds = true
            backContainer.isUserInteractionEnabled = false
            if let mirrored = sourceVC.makeMirroredBackView() {
                mirrored.bounds = CGRect(origin: .zero, size: bounds.size)
                mirrored.center = CGPoint(x: bounds.midX, y: bounds.midY)
                backContainer.addSubview(mirrored)
            }
            let highlight = CAGradientLayer()
            highlight.startPoint = CGPoint(x: 0, y: 0.5)
            highlight.endPoint = CGPoint(x: 1, y: 0.5)
            let isDark = state?.config.resolvedIsDark ?? false
            let baseTint = (state?.config.resolvedBackgroundUIColor ?? .white)
            let hasWallpaper = (state?.config.paperBackgroundImageFilename?.isEmpty == false)
            let veilAlpha: CGFloat = hasWallpaper ? (isDark ? 0.35 : 0.25) : (isDark ? 0.72 : 0.62)
            let sheen = isDark ? UIColor.white.withAlphaComponent(0.10) : UIColor.white.withAlphaComponent(0.32)
            let edgeDark = UIColor.black.withAlphaComponent(isDark ? 0.42 : 0.20)
            highlight.colors = [
                edgeDark.cgColor,
                baseTint.withAlphaComponent(veilAlpha).cgColor,
                sheen.cgColor,
                edgeDark.cgColor
            ]
            highlight.locations = [0.0, 0.24, 0.78, 1.0]
            backContainer.layer.addSublayer(highlight)
            view.addSubview(backContainer)
            transition.curlBackContainer = backContainer
            transition.curlHighlightLayer = highlight

            let shadow = makeEdgeShadowLayer(vertical: false)
            view.layer.addSublayer(shadow)
            transition.shadowLayer = shadow

        case .flip3D:
            if direction == .forward {
                view.insertSubview(incomingVC.view, belowSubview: currentVC.view)
                configureSpineAnchor(for: currentVC.view)
            } else {
                view.insertSubview(incomingVC.view, aboveSubview: currentVC.view)
                configureSpineAnchor(for: incomingVC.view)
            }
            let dim = UIView(frame: bounds)
            dim.backgroundColor = UIColor.black.withAlphaComponent(0.22)
            dim.isUserInteractionEnabled = false
            view.insertSubview(dim, aboveSubview: direction == .forward ? incomingVC.view : currentVC.view)
            transition.dimView = dim

        case .eInkFlash, .none, .curl, .slide, .vertical:
            view.insertSubview(incomingVC.view, belowSubview: currentVC.view)
        }

        incomingVC.didMove(toParent: self)
        activeTransition = transition
        applyVisualProgress(0, for: transition)
        return true
    }

    private func applyVisualProgress(_ p: CGFloat, for transition: ActiveTransition) {
        guard let currentVC else { return }
        let bounds = view.bounds
        let w = bounds.width
        let h = bounds.height
        let targetView = transition.targetVC.view!
        let currentView = currentVC.view!

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        switch transition.mode {
        case .cover:
            let edgeX: CGFloat
            if transition.direction == .forward {
                currentView.transform = CGAffineTransform(translationX: -w * p, y: 0)
                targetView.transform = .identity
                edgeX = w * (1 - p)
            } else {
                currentView.transform = .identity
                targetView.transform = CGAffineTransform(translationX: -w * (1 - p), y: 0)
                edgeX = w * p
            }
            updateEdgeShadow(transition.shadowLayer, vertical: false, edgePos: edgeX, bounds: bounds, intensity: sin(p * .pi))

        case .depth:
            let edgeX: CGFloat
            if transition.direction == .forward {
                currentView.transform = CGAffineTransform(translationX: -w * p, y: 0)
                let scale = 0.94 + 0.06 * p
                targetView.transform = CGAffineTransform(scaleX: scale, y: scale)
                transition.dimView?.alpha = 1 - p
                edgeX = w * (1 - p)
            } else {
                targetView.transform = CGAffineTransform(translationX: -w * (1 - p), y: 0)
                let scale = 1.0 - 0.06 * p
                currentView.transform = CGAffineTransform(scaleX: scale, y: scale)
                transition.dimView?.alpha = p
                edgeX = w * p
            }
            updateEdgeShadow(transition.shadowLayer, vertical: false, edgePos: edgeX, bounds: bounds, intensity: sin(p * .pi))

        case .wipe:
            let cutX = transition.direction == .forward ? w * (1 - p) : w * p
            transition.clipContainer?.frame = CGRect(x: 0, y: 0, width: max(0, cutX), height: h)
            updateEdgeShadow(transition.shadowLayer, vertical: false, edgePos: cutX, bounds: bounds, intensity: sin(p * .pi) * 0.85)

        case .fade:
            currentView.alpha = 1 - p
            targetView.alpha = p

        case .customCurl:
            let cutX = transition.direction == .forward ? w * (1 - p) : w * p
            transition.clipContainer?.frame = CGRect(x: 0, y: 0, width: max(0, cutX), height: h)

            // Dynamic curled-leaf backside fold width tapers naturally to 0 at both edges (0 white flash!).
            let pulled = w - cutX
            let foldW = min(cutX, min(w * 0.34, pulled * 0.44))
            if let backContainer = transition.curlBackContainer {
                let foldX = max(0, cutX - foldW)
                backContainer.frame = CGRect(x: foldX, y: 0, width: foldW, height: h)
                backContainer.isHidden = foldW < 0.5
                if let mirrored = backContainer.subviews.first {
                    // Align mirrored content so text near the fold matches the crease continuously.
                    mirrored.bounds = CGRect(origin: .zero, size: bounds.size)
                    mirrored.center = CGPoint(x: foldW - (w - cutX) + w * 0.5 - foldW * 0.5, y: h * 0.5)
                }
                transition.curlHighlightLayer?.frame = CGRect(x: 0, y: 0, width: foldW, height: h)
            }
            updateEdgeShadow(transition.shadowLayer, vertical: false, edgePos: cutX, bounds: bounds, intensity: sin(p * .pi))

        case .flip3D:
            let angle: CGFloat
            var transform = CATransform3DIdentity
            transform.m34 = -1.0 / 1200.0
            if transition.direction == .forward {
                angle = -(.pi * 0.52) * p
                currentView.layer.transform = CATransform3DRotate(transform, angle, 0, 1, 0)
                transition.dimView?.alpha = 1 - p
            } else {
                angle = -(.pi * 0.52) * (1 - p)
                targetView.layer.transform = CATransform3DRotate(transform, angle, 0, 1, 0)
                transition.dimView?.alpha = p
            }

        case .verticalSlide:
            if transition.direction == .forward {
                currentView.transform = CGAffineTransform(translationX: 0, y: -h * p)
                targetView.transform = CGAffineTransform(translationX: 0, y: h * (1 - p))
            } else {
                currentView.transform = CGAffineTransform(translationX: 0, y: h * p)
                targetView.transform = CGAffineTransform(translationX: 0, y: -h * (1 - p))
            }

        case .verticalCover:
            let edgeY: CGFloat
            if transition.direction == .forward {
                currentView.transform = CGAffineTransform(translationX: 0, y: -h * p)
                targetView.transform = .identity
                edgeY = h * (1 - p)
            } else {
                currentView.transform = .identity
                targetView.transform = CGAffineTransform(translationX: 0, y: -h * (1 - p))
                edgeY = h * p
            }
            updateEdgeShadow(transition.shadowLayer, vertical: true, edgePos: edgeY, bounds: bounds, intensity: sin(p * .pi))

        case .eInkFlash, .none, .curl, .slide, .vertical:
            break
        }

        CATransaction.commit()
    }

    private var notifyOnCompletion: Bool = true

    private func animateActiveTransition(
        to targetProgress: CGFloat,
        duration: CFTimeInterval,
        completeOnEnd: Bool,
        notifyCallback: Bool = true
    ) {
        guard var transition = activeTransition else { return }
        transition.isAnimatingToEnd = true
        transition.animStartProgress = transition.progress
        transition.animTargetProgress = targetProgress
        // Defer start timestamp to the first CADisplayLink tick so setup work before frame 1
        // can never consume the entire duration and skip the animation.
        transition.animStartTime = 0
        transition.animDuration = max(0.05, duration)
        transition.shouldCompleteOnEnd = completeOnEnd
        activeTransition = transition
        notifyOnCompletion = notifyCallback

        stopDisplayLink()
        let link = CADisplayLink(target: self, selector: #selector(handleDisplayLinkTick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    @objc private func handleDisplayLinkTick(_ link: CADisplayLink) {
        guard var transition = activeTransition, transition.isAnimatingToEnd else {
            stopDisplayLink()
            return
        }
        if transition.animStartTime == 0 {
            transition.animStartTime = link.timestamp
            activeTransition = transition
        }
        let elapsed = max(0, link.timestamp - transition.animStartTime)
        let t = min(max(elapsed / transition.animDuration, 0), 1)
        // Ease-in-out so the page visibly accelerates away and settles into rest; a pure ease-out
        // front-loads almost all motion into the first frames and reads as an instant switch.
        let eased = t < 0.5
            ? 4 * t * t * t
            : 1 - pow(-2 * t + 2, 3) / 2
        let currentP = transition.animStartProgress + (transition.animTargetProgress - transition.animStartProgress) * CGFloat(eased)
        transition.progress = currentP
        activeTransition = transition
        applyVisualProgress(currentP, for: transition)

        if t >= 1.0 {
            stopDisplayLink()
            finalizeTransition(completed: transition.shouldCompleteOnEnd, notifyCallback: notifyOnCompletion)
        }
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    private func runEInkFlashCommit(transition: ActiveTransition, notifyCallback: Bool) {
        let overlay = flashOverlayView ?? {
            let v = UIView(frame: view.bounds)
            v.isUserInteractionEnabled = false
            view.addSubview(v)
            flashOverlayView = v
            return v
        }()
        let ink = state?.config.resolvedTextUIColor ?? .darkGray
        overlay.frame = view.bounds
        overlay.backgroundColor = ink.withAlphaComponent(0.22)
        overlay.alpha = 0
        view.bringSubviewToFront(overlay)

        UIView.animate(withDuration: 0.055, delay: 0, options: [.curveEaseIn]) {
            overlay.alpha = 1.0
        } completion: { [weak self] _ in
            guard let self else { return }
            self.finalizeTransition(completed: true, notifyCallback: notifyCallback)
            self.view.bringSubviewToFront(overlay)
            UIView.animate(withDuration: 0.065, delay: 0.01, options: [.curveEaseOut]) {
                overlay.alpha = 0
            }
        }
    }

    private func finalizeTransition(completed: Bool, notifyCallback: Bool) {
        stopDisplayLink()
        guard let transition = activeTransition else { return }
        activeTransition = nil

        transition.shadowLayer?.removeFromSuperlayer()
        transition.dimView?.removeFromSuperview()
        transition.curlBackContainer?.removeFromSuperview()

        let oldVC = currentVC
        let targetVC = transition.targetVC

        if let clipContainer = transition.clipContainer {
            if let clippedView = transition.clippedView, clippedView.superview === clipContainer {
                view.insertSubview(clippedView, aboveSubview: clipContainer)
                clippedView.frame = view.bounds
            }
            clipContainer.removeFromSuperview()
        }

        if let oldView = oldVC?.view {
            resetVisualTransforms(on: oldView)
        }
        resetVisualTransforms(on: targetVC.view)

        if completed {
            if let oldVC {
                oldVC.willMove(toParent: nil)
                oldVC.view.removeFromSuperview()
                oldVC.removeFromParent()
            }
            targetVC.view.frame = view.bounds
            currentVC = targetVC

            if notifyCallback, let state {
                switch targetVC.boundaryRole {
                case .current:
                    lastDisplayedPage = targetVC.pageIndex
                    emittedPagesQueue.append(targetVC.pageIndex)
                    if emittedPagesQueue.count > 16 {
                        emittedPagesQueue.removeFirst(emittedPagesQueue.count - 16)
                    }
                    state.onPageChanged(targetVC.pageIndex)
                case .nextChapter:
                    state.onRequestNextChapter()
                case .previousChapter:
                    state.onRequestPreviousChapter()
                }
            } else if targetVC.boundaryRole == .current {
                lastDisplayedPage = targetVC.pageIndex
            }
            schedulePrewarmNextPage()
        } else {
            targetVC.willMove(toParent: nil)
            targetVC.view.removeFromSuperview()
            targetVC.removeFromParent()
            oldVC?.view.frame = view.bounds
        }

        drainPendingNavigation()
    }

    /// Executes the navigation that arrived mid-animation. Boundary hand-offs and already
    /// reached targets are dropped so we never bounce back and forth.
    private func drainPendingNavigation() {
        guard let target = pendingPageIndex else { return }
        pendingPageIndex = nil
        guard let state,
              let liveVC = currentVC,
              liveVC.boundaryRole == .current else { return }
        let safeTarget = min(max(0, target), max(0, state.slices.count - 1))
        // 无论是否真的要翻页都要刷新观察值，否则后续回到该页的合法请求会被当成陈旧重渲染丢弃。
        lastObservedSwiftUIPage = safeTarget
        guard safeTarget != lastDisplayedPage else { return }

        if abs(safeTarget - lastDisplayedPage) == 1 {
            triggerProgrammaticTurn(
                direction: safeTarget > lastDisplayedPage ? .forward : .reverse,
                targetPageIndex: safeTarget,
                notifyPageChanged: false
            )
        } else {
            lastDisplayedPage = safeTarget
            mountSinglePage(makePageVC(at: safeTarget, state: state))
        }
    }

    private func cancelActiveTransitionImmediately() {
        // 切章/换模式会整体替换页面，待处理导航属于旧章节，不能在新章节里执行。
        pendingPageIndex = nil
        guard activeTransition != nil else { return }
        finalizeTransition(completed: false, notifyCallback: false)
    }

    // MARK: - Visual Helpers

    private func defaultDuration(for mode: PageTurnMode) -> CFTimeInterval {
        switch mode {
        case .fade: return 0.30
        case .wipe: return 0.36
        case .customCurl: return 0.42
        case .flip3D: return 0.44
        case .cover, .depth, .verticalCover, .verticalSlide: return 0.34
        case .eInkFlash: return 0.12
        case .none: return 0.0
        case .curl, .slide, .vertical: return 0.34
        }
    }

    private func configureSpineAnchor(for targetView: UIView) {
        let bounds = view.bounds
        targetView.layer.anchorPoint = CGPoint(x: 0.0, y: 0.5)
        targetView.layer.position = CGPoint(x: 0.0, y: bounds.midY)
        targetView.layer.bounds = bounds
    }

    private func resetVisualTransforms(on targetView: UIView) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        targetView.layer.mask = nil
        targetView.layer.transform = CATransform3DIdentity
        targetView.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        targetView.transform = .identity
        targetView.alpha = 1.0
        targetView.frame = view.bounds
        CATransaction.commit()
    }

    private func makeEdgeShadowLayer(vertical: Bool) -> CAGradientLayer {
        let layer = CAGradientLayer()
        layer.colors = [
            UIColor.black.withAlphaComponent(0.24).cgColor,
            UIColor.black.withAlphaComponent(0.08).cgColor,
            UIColor.clear.cgColor
        ]
        layer.locations = [0.0, 0.45, 1.0]
        if vertical {
            layer.startPoint = CGPoint(x: 0.5, y: 0.0)
            layer.endPoint = CGPoint(x: 0.5, y: 1.0)
        } else {
            layer.startPoint = CGPoint(x: 0.0, y: 0.5)
            layer.endPoint = CGPoint(x: 1.0, y: 0.5)
        }
        return layer
    }

    private func updateEdgeShadow(
        _ shadow: CAGradientLayer?,
        vertical: Bool,
        edgePos: CGFloat,
        bounds: CGRect,
        intensity: CGFloat
    ) {
        guard let shadow else { return }
        let clampedIntensity = min(max(intensity, 0), 1)
        shadow.opacity = Float(clampedIntensity)
        let shadowThickness: CGFloat = 24
        if vertical {
            shadow.frame = CGRect(x: 0, y: edgePos, width: bounds.width, height: shadowThickness)
        } else {
            shadow.frame = CGRect(x: edgePos, y: 0, width: shadowThickness, height: bounds.height)
        }
    }
}
