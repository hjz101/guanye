import SwiftUI
import UIKit

/// UIKit UIPageViewController bridge supporting full-screen pageCurl (仿真) and scroll (平移) modes
/// with seamless cross-chapter swipe turning, custom tap-zone layouts, double-sided paper curl backface,
/// and CoreText long-press paragraph selection.
struct ReaderPageViewControllerRepresentable: UIViewControllerRepresentable {
    let transitionStyle: UIPageViewController.TransitionStyle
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
    var highlightedParagraphIndex: Int? = nil
    var paragraphHighlights: [Int: String] = [:]
    var ttsSpokenParagraphIndex: Int? = nil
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
    var onToggleBookmark: (() -> Void)? = nil
    var onToggleTheme: (() -> Void)? = nil
    var onShowAICompanion: (() -> Void)? = nil
    var onPencilBarrelAction: (() -> Void)? = nil
    var onChangeBrightness: ((Double) -> Void)? = nil
    /// Double-tap word selection: receives the selected text, the page plain text and the UTF-16 range.
    var onSelectText: ((String, String, ReaderTextSelection) -> Void)? = nil
    /// True while a selection is active, so page-turn taps are suppressed until it is dismissed.
    var hasActiveTextSelection: Bool = false
    /// True while the floating reader HUD is open so tapping the page dismisses HUD in 0ms without double-tap delay.
    var isHUDVisible: Bool = false

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIViewController(context: Context) -> UIPageViewController {
        let hasWallpaper = (config.paperBackgroundImageFilename?.isEmpty == false)
        let options: [UIPageViewController.OptionsKey: Any]? = transitionStyle == .scroll
            ? [.interPageSpacing: hasWallpaper ? 0 : 12]
            : [.spineLocation: NSNumber(value: UIPageViewController.SpineLocation.min.rawValue)]

        let pvc = ReaderHostPageViewController(
            transitionStyle: transitionStyle,
            navigationOrientation: .horizontal,
            options: options
        )
        pvc.typographyConfig = config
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
        let containerBg = hasWallpaper ? UIColor.clear : config.resolvedBackgroundUIColor
        pvc.view.backgroundColor = containerBg
        pvc.view.isOpaque = !hasWallpaper
        pvc.view.clipsToBounds = true

        if transitionStyle == .scroll {
            for subview in pvc.view.subviews {
                if let scrollView = subview as? UIScrollView {
                    scrollView.decelerationRate = .fast
                    scrollView.panGestureRecognizer.addTarget(
                        context.coordinator,
                        action: #selector(Coordinator.handleScrollModePan(_:))
                    )
                }
            }
        }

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

        let pencilPan = UIPanGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handlePencilHighlightPan(_:))
        )
        pencilPan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        pencilPan.maximumNumberOfTouches = 1
        pencilPan.isEnabled = pencilDirectHighlightEnabled
        pvc.view.addGestureRecognizer(pencilPan)
        context.coordinator.pencilPanRecognizer = pencilPan
        if pencilDirectHighlightEnabled {
            for pan in panGestures {
                pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            }
        }

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.cancelsTouchesInView = true
        for pan in panGestures {
            tap.require(toFail: pan)
        }
        tap.require(toFail: longPress)
        pvc.view.addGestureRecognizer(tap)

        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.delegate = context.coordinator
        // Single tap waits for double tap only outside dedicated page-turn zones.
        tap.require(toFail: doubleTap)
        pvc.view.addGestureRecognizer(doubleTap)
        context.coordinator.doubleTapRecognizer = doubleTap

        let pencilInteraction = UIPencilInteraction()
        pencilInteraction.delegate = context.coordinator
        pvc.view.addInteraction(pencilInteraction)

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
        if let host = uiViewController as? ReaderHostPageViewController {
            host.updateTypographyConfig(config)
        }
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
            currentVC.setLoadingPlaceholderHidden(isLoadingChapter)
        }

        let safePage = min(max(0, currentPageIndex), max(0, slices.count - 1))
        coord.syncFromSwiftUI(page: safePage, token: renderToken)
    }

    @MainActor
    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate, UIGestureRecognizerDelegate, UIPencilInteractionDelegate {
        var parent: ReaderPageViewControllerRepresentable
        weak var pageViewController: UIPageViewController?
        weak var doubleTapRecognizer: UITapGestureRecognizer?
        weak var pencilPanRecognizer: UIPanGestureRecognizer?
        var didTriggerPencilHighlightOnCurrentStroke = false
        var lastRenderToken = UUID()
        var lastDisplayedPage = 0
        var lastObservedSwiftUIPage: Int?
        var isTransitioning = false
        private var transitionGeneration: UInt64 = 0
        private var pendingNavigation: (page: Int, token: UUID)?
        private var emittedPagesQueue: [Int] = []
        private var queuedTapDirection: UIPageViewController.NavigationDirection?
        private var requestedBoundaryRenderToken: UUID?
        private var lastSwipeBookEndTime: CFTimeInterval = 0

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard gestureRecognizer === doubleTapRecognizer,
                  let hostView = pageViewController?.view else { return true }
            if parent.hasActiveTextSelection || parent.isHUDVisible || parent.onSelectText == nil { return false }
            let location = touch.location(in: hostView)
            let mode: PageTurnMode = parent.transitionStyle == .pageCurl ? .curl : .slide
            guard ReaderTapZoneHelper.shouldAllowDoubleTapSelection(
                at: location,
                in: hostView.bounds.size,
                mode: mode,
                tapZones: parent.tapZones,
                tapPagingLayout: parent.tapPagingLayout,
                isHUDVisible: parent.isHUDVisible
            ) else {
                return false
            }
            if let currentVC = pageViewController?.viewControllers?.first as? ReaderPageContentViewController {
                let pointInPage = currentVC.view.convert(location, from: hostView)
                return currentVC.characterIndex(at: pointInPage) != nil
            }
            return true
        }

        private func notifySwipeBookEndIfNeeded() {
            let now = CACurrentMediaTime()
            guard now - lastSwipeBookEndTime > 0.85 else { return }
            lastSwipeBookEndTime = now
            AppHaptics.light()
            parent.onReachBookEnd?()
        }

        @objc func handleScrollModePan(_ gesture: UIPanGestureRecognizer) {
            guard parent.transitionStyle == .scroll,
                  !parent.hasActiveTextSelection,
                  !parent.hasNextChapter,
                  let currentVC = pageViewController?.viewControllers?.first as? ReaderPageContentViewController,
                  currentVC.boundaryRole == .current,
                  currentVC.pageIndex + 1 >= parent.slices.count,
                  let hostView = pageViewController?.view else { return }
            let translationX = gesture.translation(in: hostView).x
            let velocityX = gesture.velocity(in: hostView).x
            switch gesture.state {
            case .changed:
                if -translationX >= 48 {
                    notifySwipeBookEndIfNeeded()
                }
            case .ended:
                if -translationX > 28 || -velocityX > 300 {
                    notifySwipeBookEndIfNeeded()
                }
            default:
                break
            }
        }

        func recordDesiredNavigation(page: Int, token: UUID) {
            pendingNavigation = (page, token)
        }

        /// Distinguishes genuine external SwiftUI jumps (TOC, scrubber, chapter load) from
        /// delayed echoes of our own rapid `onPageChanged` callbacks or unrelated HUD re-renders.
        func syncFromSwiftUI(page: Int, token: UUID) {
            if token != lastRenderToken {
                emittedPagesQueue.removeAll()
                queuedTapDirection = nil
                requestedBoundaryRenderToken = nil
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
            let fallbackSafe = pageViewController.map { ReaderPageRenderCache.effectiveSafeAreaInsets(for: $0.view) } ?? .zero
            let vc = ReaderPageContentViewController(
                pageIndex: safeIndex,
                pageCount: max(1, parent.slices.count),
                bookTitle: parent.bookTitle,
                chapterTitle: parent.chapterTitle,
                chapterProgressText: parent.chapterProgressText,
                pageAttributedText: sliceText,
                config: parent.config,
                boundaryRole: .current,
                fallbackSafeAreaInsets: fallbackSafe,
                renderToken: parent.renderToken,
                chapterIndex: parent.chapterIndex,
                totalChapters: parent.totalChapters
            )
            vc.onRenderedPageOverflow = { [weak self] availableSize in
                guard let self else { return }
                if let host = self.pageViewController as? ReaderHostPageViewController {
                    host.syncLastReportedSize(availableSize)
                }
                self.parent.onRenderedPageOverflow?(availableSize)
            }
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
            let scale = WindowSceneResolver.displayScale(for: pvc.view)
            let sa = ReaderPageRenderCache.effectiveSafeAreaInsets(for: pvc.view)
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
                safeLeft: sa.left,
                safeRight: sa.right,
                paragraphHighlights: parent.paragraphHighlights
            )
            if pageIndex >= max(0, parent.slices.count - 2), let nextPreview = parent.nextChapterFirstPage {
                ReaderPageRenderCache.shared.prewarmBoundaryPage(
                    preview: nextPreview,
                    role: .nextChapter,
                    renderToken: parent.renderToken,
                    config: parent.config,
                    size: pvc.view.bounds.size,
                    scale: scale,
                    safeTop: sa.top,
                    safeBottom: sa.bottom,
                    safeLeft: sa.left,
                    safeRight: sa.right
                )
            }
            if pageIndex <= 1, let prevPreview = parent.previousChapterLastPage {
                ReaderPageRenderCache.shared.prewarmBoundaryPage(
                    preview: prevPreview,
                    role: .previousChapter,
                    renderToken: parent.renderToken,
                    config: parent.config,
                    size: pvc.view.bounds.size,
                    scale: scale,
                    safeTop: sa.top,
                    safeBottom: sa.bottom,
                    safeLeft: sa.left,
                    safeRight: sa.right
                )
            }
        }

        private func preLayoutIfPossible(_ vc: UIViewController) {
            guard let bounds = pageViewController?.view.bounds, bounds.width > 10, bounds.height > 10 else { return }
            vc.view.frame = CGRect(origin: .zero, size: bounds.size)
            vc.view.layoutIfNeeded()
        }

        private func makeAdjacentBoundaryVC(role: ReaderPageBoundaryRole) -> ReaderPageContentViewController? {
            let fallbackSafe = pageViewController.map { ReaderPageRenderCache.effectiveSafeAreaInsets(for: $0.view) } ?? .zero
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
                        fallbackSafeAreaInsets: fallbackSafe,
                        renderToken: parent.renderToken
                    )
                } else {
                    vc = ReaderPageContentViewController(
                        pageIndex: 0,
                        pageCount: 1,
                        chapterTitle: "",
                        chapterProgressText: parent.chapterProgressText,
                        pageAttributedText: NSAttributedString(),
                        config: parent.config,
                        boundaryRole: .nextChapter,
                        fallbackSafeAreaInsets: fallbackSafe,
                        loadingPlaceholderText: "正在加载下一章…"
                    )
                    vc.setLoadingPlaceholderHidden(parent.isLoadingChapter)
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
                        fallbackSafeAreaInsets: fallbackSafe,
                        renderToken: parent.renderToken
                    )
                } else {
                    vc = ReaderPageContentViewController(
                        pageIndex: 0,
                        pageCount: 1,
                        chapterTitle: "",
                        chapterProgressText: parent.chapterProgressText,
                        pageAttributedText: NSAttributedString(),
                        config: parent.config,
                        boundaryRole: .previousChapter,
                        fallbackSafeAreaInsets: fallbackSafe,
                        loadingPlaceholderText: "正在加载上一章…"
                    )
                    vc.setLoadingPlaceholderHidden(parent.isLoadingChapter)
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
                    if backVC.boundaryRole == .nextChapter {
                        return makePageVC(at: max(0, parent.slices.count - 1))
                    }
                    return makePageVC(at: backVC.frontPageIndex)
                }
                if let frontVC = viewController as? ReaderPageContentViewController {
                    if frontVC.boundaryRole == .nextChapter {
                        guard !parent.slices.isEmpty else { return nil }
                        let lastFront = makePageVC(at: max(0, parent.slices.count - 1))
                        return makeBackVC(for: lastFront, boundaryRole: .nextChapter)
                    }
                    guard frontVC.boundaryRole == .current else { return nil }
                    if frontVC.pageIndex > 0 {
                        let prevFront = makePageVC(at: frontVC.pageIndex - 1)
                        return makeBackVC(for: prevFront, boundaryRole: .current)
                    } else if let prevChapterVC = makeAdjacentBoundaryVC(role: .previousChapter) {
                        return makeBackVC(for: prevChapterVC, boundaryRole: .previousChapter)
                    }
                }
                return nil
            }

            guard let pageVC = viewController as? ReaderPageContentViewController else { return nil }
            if pageVC.boundaryRole == .nextChapter {
                guard !parent.slices.isEmpty else { return nil }
                return makePageVC(at: max(0, parent.slices.count - 1))
            }
            guard pageVC.boundaryRole == .current else { return nil }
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
                    if frontVC.boundaryRole == .previousChapter {
                        guard !parent.slices.isEmpty else { return nil }
                        return makeBackVC(for: frontVC, boundaryRole: .previousChapter)
                    }
                    guard frontVC.boundaryRole == .current else { return nil }
                    if frontVC.pageIndex + 1 < parent.slices.count {
                        return makeBackVC(for: frontVC, boundaryRole: .current)
                    } else if parent.hasNextChapter {
                        return makeBackVC(for: frontVC, boundaryRole: .nextChapter)
                    } else {
                        notifySwipeBookEndIfNeeded()
                        return nil
                    }
                }
                if let backVC = viewController as? ReaderPageBackViewController {
                    if backVC.boundaryRole == .previousChapter {
                        guard !parent.slices.isEmpty else { return nil }
                        return makePageVC(at: 0)
                    }
                    if backVC.boundaryRole == .nextChapter {
                        return makeAdjacentBoundaryVC(role: .nextChapter)
                    }
                    guard backVC.frontPageIndex + 1 < parent.slices.count else { return nil }
                    return makePageVC(at: backVC.frontPageIndex + 1)
                }
                return nil
            }

            guard let pageVC = viewController as? ReaderPageContentViewController else { return nil }
            if pageVC.boundaryRole == .previousChapter {
                guard !parent.slices.isEmpty else { return nil }
                return makePageVC(at: 0)
            }
            guard pageVC.boundaryRole == .current else { return nil }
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
            let gen = transitionGeneration
            scheduleGestureWatchdog(generation: gen)
        }

        private func hasActiveDragGesture() -> Bool {
            guard let recognizers = pageViewController?.gestureRecognizers else { return false }
            return recognizers.contains { recognizer in
                guard recognizer is UIPanGestureRecognizer else { return false }
                return recognizer.state == .began || recognizer.state == .changed
            }
        }

        private func scheduleGestureWatchdog(generation: UInt64) {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(900))
                guard let self, self.isTransitioning, self.transitionGeneration == generation else { return }
                // Never abort while the user is still holding a curl/pan drag gesture.
                if self.hasActiveDragGesture() {
                    self.scheduleGestureWatchdog(generation: generation)
                    return
                }
                AppDiagnosticLog.shared.warn(.reader, "UIPageViewController 手势过渡超时未回调，已自动恢复交互状态")
                self.isTransitioning = false
                if let currentVC = self.pageViewController?.viewControllers?.first as? ReaderPageContentViewController,
                   currentVC.boundaryRole == .current,
                   currentVC.pageIndex != self.lastDisplayedPage {
                    self.lastDisplayedPage = currentVC.pageIndex
                    self.emitPageChanged(currentVC.pageIndex)
                }
                self.applyPendingNavigationIfNeeded()
            }
        }

        func pageViewController(
            _ pageViewController: UIPageViewController,
            didFinishAnimating finished: Bool,
            previousViewControllers: [UIViewController],
            transitionCompleted completed: Bool
        ) {
            isTransitioning = false
            transitionGeneration &+= 1
            if completed,
               let currentVC = pageViewController.viewControllers?.first as? ReaderPageContentViewController {
                switch currentVC.boundaryRole {
                case .current:
                    lastDisplayedPage = currentVC.pageIndex
                    if pendingNavigation?.token == lastRenderToken {
                        pendingNavigation = nil
                    }
                    emitPageChanged(currentVC.pageIndex)
                    requestedBoundaryRenderToken = nil
                    prewarmAdjacentPages(around: currentVC.pageIndex)
                case .nextChapter:
                    pendingNavigation = nil
                    queuedTapDirection = nil
                    requestChapterBoundaryOnce(forward: true)
                case .previousChapter:
                    pendingNavigation = nil
                    queuedTapDirection = nil
                    requestChapterBoundaryOnce(forward: false)
                }
            }
            applyPendingNavigationIfNeeded()
        }

        private func requestChapterBoundaryOnce(forward: Bool) {
            guard (forward ? parent.hasNextChapter : parent.hasPreviousChapter) else { return }
            guard requestedBoundaryRenderToken != parent.renderToken else { return }
            requestedBoundaryRenderToken = parent.renderToken
            AppDiagnosticLog.shared.debug(.reader, "触发边界切章 direction=\(forward ? "next" : "prev") page=\(lastDisplayedPage)")
            if forward {
                parent.onRequestNextChapter()
            } else {
                parent.onRequestPreviousChapter()
            }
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

            if !isTransitioning, let onSelectCommentAnchor = parent.onSelectCommentAnchor,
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
                    nextPage: { [weak self] in self?.requestTapPageTurn(.forward) },
                    previousPage: { [weak self] in self?.requestTapPageTurn(.reverse) },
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
                    requestTapPageTurn(.reverse)
                case .oneHandForward, .leftHanded:
                    requestTapPageTurn(.forward)
                }
            } else if location.x > width * 0.70 {
                switch parent.tapPagingLayout {
                case .standard, .oneHandForward:
                    requestTapPageTurn(.forward)
                case .leftHanded:
                    requestTapPageTurn(.reverse)
                }
            } else {
                parent.onToggleHUD()
            }
        }

        private func requestTapPageTurn(_ direction: UIPageViewController.NavigationDirection) {
            if isTransitioning {
                // Resolve the grid action first; only actual page turns occupy the one-tap queue.
                queuedTapDirection = direction
                return
            }
            switch direction {
            case .forward: goToNextPage()
            case .reverse: goToPreviousPage()
            @unknown default: break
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

        func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
            parent.onPencilBarrelAction?()
        }

        @available(iOS 17.5, *)
        func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
            guard squeeze.phase == .ended else { return }
            parent.onPencilBarrelAction?()
        }

        @objc func handlePencilHighlightPan(_ gesture: UIPanGestureRecognizer) {
            guard parent.pencilDirectHighlightEnabled,
                  !isTransitioning,
                  let view = gesture.view,
                  let onLongPressParagraph = parent.onLongPressParagraph,
                  let currentVC = pageViewController?.viewControllers?.first as? ReaderPageContentViewController else {
                return
            }
            switch gesture.state {
            case .began:
                didTriggerPencilHighlightOnCurrentStroke = false
            case .changed:
                guard !didTriggerPencilHighlightOnCurrentStroke else { return }
                let translation = gesture.translation(in: view)
                guard hypot(translation.x, translation.y) >= 14 else { return }
                let location = gesture.location(in: view)
                let pointInPage = currentVC.view.convert(location, from: view)
                if let paraIdx = currentVC.paragraphIndex(at: pointInPage) {
                    didTriggerPencilHighlightOnCurrentStroke = true
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onLongPressParagraph(paraIdx)
                }
            case .ended, .cancelled, .failed:
                didTriggerPencilHighlightOnCurrentStroke = false
            default:
                break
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
                ? (previousFront ?? (targetVC as? ReaderPageContentViewController))
                : (targetVC as? ReaderPageContentViewController)

            let controllers: [UIViewController]
            if animated && parent.transitionStyle == .pageCurl && pvc.isDoubleSided, let backSource {
                controllers = [targetVC, makeBackVC(for: backSource)]
            } else {
                controllers = [targetVC]
            }

            // Double-sided curl raises NSInvalidArgumentException when animated with a single VC.
            let animated = animated && !(parent.transitionStyle == .pageCurl && pvc.isDoubleSided && controllers.count < 2)

            if animated {
                isTransitioning = true
                transitionGeneration &+= 1
                let gen = transitionGeneration
                // Prewarm the destination's neighbors during the animation flight window.
                prewarmAdjacentPages(around: lastDisplayedPage)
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
                    AppDiagnosticLog.shared.warn(.reader, "UIPageViewController 编程翻页动画回调丢失，已强制解锁")
                    self.transitionGeneration &+= 1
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
            if let currentPage = pageViewController?.viewControllers?.first as? ReaderPageContentViewController,
               currentPage.boundaryRole == .nextChapter,
               !parent.slices.isEmpty {
                requestedBoundaryRenderToken = nil
                let target = min(max(0, lastDisplayedPage), parent.slices.count - 1)
                navigate(to: target, direction: .reverse, animated: true) { [weak self] in
                    self?.emitPageChanged(target)
                }
                return
            }
            if lastDisplayedPage > 0 {
                let target = lastDisplayedPage - 1
                navigate(to: target, direction: .reverse, animated: true) { [weak self] in
                    self?.emitPageChanged(target)
                }
                return
            }
            guard parent.hasPreviousChapter else { return }
            // First page of the chapter: curl into the previous chapter's last page so crossing a
            // chapter boundary reads as a page turn instead of an instant switch.
            if let currentPage = pageViewController?.viewControllers?.first as? ReaderPageContentViewController,
               currentPage.boundaryRole == .previousChapter {
                // Already sitting on the boundary page: request once, never curl a second time.
                requestChapterBoundaryOnce(forward: false)
                return
            }
            guard let previousChapterPage = makeAdjacentBoundaryVC(role: .previousChapter) else {
                requestChapterBoundaryOnce(forward: false)
                return
            }
            transition(to: previousChapterPage, direction: .reverse, animated: true) { [weak self] in
                self?.requestChapterBoundaryOnce(forward: false)
            }
        }

        func goToNextPage() {
            if let currentPage = pageViewController?.viewControllers?.first as? ReaderPageContentViewController,
               currentPage.boundaryRole == .previousChapter,
               !parent.slices.isEmpty {
                requestedBoundaryRenderToken = nil
                navigate(to: 0, direction: .forward, animated: true) { [weak self] in
                    self?.emitPageChanged(0)
                }
                return
            }
            if lastDisplayedPage + 1 < parent.slices.count {
                let target = lastDisplayedPage + 1
                navigate(to: target, direction: .forward, animated: true) { [weak self] in
                    self?.emitPageChanged(target)
                }
                return
            }
            guard parent.hasNextChapter else {
                parent.onReachBookEnd?()
                return
            }
            // Last page of the chapter: curl into the next chapter's first page (the real preview
            // when it is cached, a loading page otherwise) before asking for the chapter.
            if let currentPage = pageViewController?.viewControllers?.first as? ReaderPageContentViewController,
               currentPage.boundaryRole == .nextChapter {
                // Already sitting on the boundary page: request once, never curl a second time.
                requestChapterBoundaryOnce(forward: true)
                return
            }
            guard let nextChapterPage = makeAdjacentBoundaryVC(role: .nextChapter) else {
                requestChapterBoundaryOnce(forward: true)
                return
            }
            transition(to: nextChapterPage, direction: .forward, animated: true) { [weak self] in
                self?.requestChapterBoundaryOnce(forward: true)
            }
        }
    }
}

/// Reports the exact UIKit safe-area-adjusted page bounds (`bounds.height - safeAreaInsets.top - safeAreaInsets.bottom`)
/// so `TextPaginator.paginate` always matches `CoreTextPageView.draw(_:)` pixel-for-pixel.
private final class ReaderHostPageViewController: UIPageViewController {
    var typographyConfig: ReaderTypographyConfig?
    var onAvailableSizeChanged: ((CGSize) -> Void)?
    private var lastReportedSize: CGSize = .zero

    func updateTypographyConfig(_ newConfig: ReaderTypographyConfig) {
        let marginsChanged = typographyConfig?.leftMargin != newConfig.leftMargin
            || typographyConfig?.rightMargin != newConfig.rightMargin
        typographyConfig = newConfig
        if marginsChanged {
            reportAvailableSizeIfNeeded()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        reportAvailableSizeIfNeeded()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        reportAvailableSizeIfNeeded()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        reportAvailableSizeIfNeeded()
    }

    func syncLastReportedSize(_ size: CGSize) {
        lastReportedSize = size
    }

    private func reportAvailableSizeIfNeeded() {
        guard view.window != nil,
              view.bounds.width > 40,
              view.bounds.height > 80,
              let callback = onAvailableSizeChanged else { return }
        let insets = ReaderPageRenderCache.effectiveSafeAreaInsets(for: view)
        let available: CGSize
        if let config = typographyConfig {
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
        if abs(available.width - lastReportedSize.width) > 0.5 || abs(available.height - lastReportedSize.height) > 0.5 {
            lastReportedSize = available
            Task { @MainActor in
                callback(available)
            }
        }
    }
}
