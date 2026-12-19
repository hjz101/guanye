import UIKit

extension InteractiveReaderPageContainerController {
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
            if direction == .forward, targetPageIndex == nil, !state.hasNextChapter,
               let currentVC, currentVC.boundaryRole == .current, currentVC.pageIndex + 1 >= state.slices.count {
                state.onReachBookEnd?()
            }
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
    func beginInteractiveTransition(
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

        let intensity = CGFloat(activeTuning.clampedIntensity)
        var transition = ActiveTransition(
            mode: mode,
            direction: direction,
            targetVC: incomingVC,
            intensity: intensity,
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
            let shadow = makeEdgeShadowLayer(vertical: mode == .verticalCover, intensity: intensity)
            view.layer.addSublayer(shadow)
            transition.shadowLayer = shadow
            if mode == .depth {
                let dim = UIView(frame: bounds)
                dim.backgroundColor = UIColor.black.withAlphaComponent(min(0.46, 0.24 * intensity))
                dim.isUserInteractionEnabled = false
                if direction == .forward {
                    view.insertSubview(dim, aboveSubview: incomingVC.view)
                } else {
                    view.insertSubview(dim, aboveSubview: currentVC.view)
                }
                transition.dimView = dim
            }

        case .slide, .verticalSlide:
            view.insertSubview(incomingVC.view, aboveSubview: currentVC.view)
            let shadow = makeEdgeShadowLayer(vertical: mode == .verticalSlide, intensity: intensity)
            view.layer.addSublayer(shadow)
            transition.shadowLayer = shadow

        case .inkSpread:
            let origin = InkSpreadGeometry.normalizedOrigin(
                from: lastInteractionPoint,
                in: bounds.size,
                isForward: direction == .forward
            )
            lastInteractionPoint = nil
            let inkTint = InkSpreadGeometry.resolvedInkTint(
                paperColor: state?.config.resolvedBackgroundUIColor ?? .white,
                accentHex: state?.config.themeAccentHex
            )
            view.insertSubview(incomingVC.view, belowSubview: currentVC.view)
            let inkView = InkSpreadTransitionView(
                frame: bounds,
                oldView: currentVC.view,
                newView: incomingVC.view,
                origin: origin,
                inkTint: inkTint,
                intensity: intensity
            )
            view.insertSubview(inkView, aboveSubview: currentVC.view)
            transition.inkSpreadView = inkView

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
            let shadow = makeEdgeShadowLayer(vertical: false, intensity: intensity)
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
            let sheen = isDark
                ? UIColor.white.withAlphaComponent(min(0.24, 0.10 * intensity))
                : UIColor.white.withAlphaComponent(min(0.54, 0.32 * intensity))
            let edgeDark = UIColor.black.withAlphaComponent(min(0.64, (isDark ? 0.42 : 0.20) * intensity))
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

            let shadow = makeEdgeShadowLayer(vertical: false, intensity: intensity)
            view.layer.addSublayer(shadow)
            transition.shadowLayer = shadow

        case .flip3D:
            let turningView: UIView
            if direction == .forward {
                view.insertSubview(incomingVC.view, belowSubview: currentVC.view)
                configureSpineAnchor(for: currentVC.view)
                turningView = currentVC.view
            } else {
                view.insertSubview(incomingVC.view, aboveSubview: currentVC.view)
                configureSpineAnchor(for: incomingVC.view)
                turningView = incomingVC.view
            }
            let dim = UIView(frame: bounds)
            dim.backgroundColor = UIColor.black.withAlphaComponent(min(0.48, 0.28 * intensity))
            dim.isUserInteractionEnabled = false
            view.insertSubview(dim, aboveSubview: direction == .forward ? incomingVC.view : currentVC.view)
            transition.dimView = dim
            let flipShade = UIView(frame: turningView.bounds)
            flipShade.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            flipShade.backgroundColor = UIColor.black.withAlphaComponent(min(0.50, 0.30 * intensity))
            flipShade.alpha = 0
            flipShade.isUserInteractionEnabled = false
            turningView.addSubview(flipShade)
            transition.flipShadeView = flipShade

        case .eInkFlash, .none, .curl, .vertical:
            view.insertSubview(incomingVC.view, belowSubview: currentVC.view)
        }

        incomingVC.didMove(toParent: self)
        activeTransition = transition
        applyVisualProgress(0, for: transition)
        return true
    }

    func applyVisualProgress(_ p: CGFloat, for transition: ActiveTransition) {
        guard let currentVC else { return }
        let bounds = view.bounds
        let w = bounds.width
        let h = bounds.height
        let targetView = transition.targetVC.view!
        let currentView = currentVC.view!
        let amp = transition.intensity
        let shadowWidth = min(38, max(10, 24 * amp))

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let rtl = state?.reverseHorizontalPaging == true
        let hSign: CGFloat = rtl ? -1 : 1

        switch transition.mode {
        case .cover:
            let edgeX: CGFloat
            if transition.direction == .forward {
                currentView.transform = CGAffineTransform(translationX: -w * p * hSign, y: 0)
                targetView.transform = .identity
                edgeX = rtl ? (w * p) : (w * (1 - p))
            } else {
                currentView.transform = .identity
                targetView.transform = CGAffineTransform(translationX: -w * (1 - p) * hSign, y: 0)
                edgeX = rtl ? (w * (1 - p)) : (w * p)
            }
            updateEdgeShadow(transition.shadowLayer, vertical: false, edgePos: edgeX, bounds: bounds, intensity: sin(p * .pi), thickness: shadowWidth)

        case .slide:
            let seamX: CGFloat
            if transition.direction == .forward {
                currentView.transform = CGAffineTransform(translationX: -w * p * hSign, y: 0)
                targetView.transform = CGAffineTransform(translationX: w * (1 - p) * hSign, y: 0)
                seamX = rtl ? (w * p) : (w * (1 - p))
            } else {
                currentView.transform = CGAffineTransform(translationX: w * p * hSign, y: 0)
                targetView.transform = CGAffineTransform(translationX: -w * (1 - p) * hSign, y: 0)
                seamX = rtl ? (w * (1 - p)) : (w * p)
            }
            updateEdgeShadow(transition.shadowLayer, vertical: false, edgePos: seamX, bounds: bounds, intensity: sin(p * .pi) * 0.72, thickness: shadowWidth * 0.85)

        case .depth:
            let edgeX: CGFloat
            let scaleDelta = min(0.14, max(0.025, 0.08 * amp))
            if transition.direction == .forward {
                currentView.transform = CGAffineTransform(translationX: -w * p * hSign, y: 0)
                let scale = (1.0 - scaleDelta) + scaleDelta * p
                targetView.transform = CGAffineTransform(scaleX: scale, y: scale)
                transition.dimView?.alpha = 1 - p
                edgeX = rtl ? (w * p) : (w * (1 - p))
            } else {
                targetView.transform = CGAffineTransform(translationX: -w * (1 - p) * hSign, y: 0)
                let scale = 1.0 - scaleDelta * p
                currentView.transform = CGAffineTransform(scaleX: scale, y: scale)
                transition.dimView?.alpha = p
                edgeX = rtl ? (w * (1 - p)) : (w * p)
            }
            updateEdgeShadow(transition.shadowLayer, vertical: false, edgePos: edgeX, bounds: bounds, intensity: sin(p * .pi), thickness: shadowWidth)

        case .wipe:
            let cutX = transition.direction == .forward ? w * (1 - p) : w * p
            transition.clipContainer?.frame = CGRect(x: 0, y: 0, width: max(0, cutX), height: h)
            updateEdgeShadow(transition.shadowLayer, vertical: false, edgePos: cutX, bounds: bounds, intensity: sin(p * .pi) * 0.85, thickness: shadowWidth)

        case .inkSpread:
            transition.inkSpreadView?.render(progress: p)

        case .fade:
            // Keep the outgoing page fully opaque underneath while fading the incoming page 0 -> 1
            // on top so total composited opacity stays 100% (eliminating mid-fade brightness dip
            // and wallpaper ghosting).
            currentView.alpha = 1.0
            targetView.alpha = p

        case .customCurl:
            let cutX = transition.direction == .forward ? w * (1 - p) : w * p
            transition.clipContainer?.frame = CGRect(x: 0, y: 0, width: max(0, cutX), height: h)

            // Dynamic curled-leaf backside fold width tapers naturally to 0 at both edges (0 white flash!).
            let pulled = w - cutX
            let maxFoldRatio = min(0.42, max(0.18, 0.34 * (0.60 + 0.40 * amp)))
            let pullRatio = min(0.56, max(0.26, 0.44 * (0.65 + 0.35 * amp)))
            let foldW = min(cutX, min(w * maxFoldRatio, pulled * pullRatio))
            if let backContainer = transition.curlBackContainer {
                let foldX = max(0, cutX - foldW)
                backContainer.frame = CGRect(x: foldX, y: 0, width: foldW, height: h)
                backContainer.isHidden = foldW < 0.5
                if let mirrored = backContainer.subviews.first {
                    // Align mirrored content so text near the fold matches the crease continuously.
                    if mirrored.bounds.size != bounds.size {
                        mirrored.bounds = CGRect(origin: .zero, size: bounds.size)
                    }
                    mirrored.center = CGPoint(x: foldW - (w - cutX) + w * 0.5 - foldW * 0.5, y: h * 0.5)
                }
                transition.curlHighlightLayer?.frame = CGRect(x: 0, y: 0, width: foldW, height: h)
            }
            updateEdgeShadow(transition.shadowLayer, vertical: false, edgePos: cutX, bounds: bounds, intensity: sin(p * .pi), thickness: shadowWidth)

        case .flip3D:
            let angle: CGFloat
            var transform = CATransform3DIdentity
            transform.m34 = -amp / 850.0
            if transition.direction == .forward {
                angle = -(.pi * 0.50) * p
                currentView.layer.transform = CATransform3DRotate(transform, angle, 0, 1, 0)
                transition.dimView?.alpha = 1 - p
                transition.flipShadeView?.alpha = p
            } else {
                angle = -(.pi * 0.50) * (1 - p)
                targetView.layer.transform = CATransform3DRotate(transform, angle, 0, 1, 0)
                transition.dimView?.alpha = p
                transition.flipShadeView?.alpha = 1 - p
            }

        case .verticalSlide:
            let seamY: CGFloat
            if transition.direction == .forward {
                currentView.transform = CGAffineTransform(translationX: 0, y: -h * p)
                targetView.transform = CGAffineTransform(translationX: 0, y: h * (1 - p))
                seamY = h * (1 - p)
            } else {
                currentView.transform = CGAffineTransform(translationX: 0, y: h * p)
                targetView.transform = CGAffineTransform(translationX: 0, y: -h * (1 - p))
                seamY = h * p
            }
            updateEdgeShadow(transition.shadowLayer, vertical: true, edgePos: seamY, bounds: bounds, intensity: sin(p * .pi) * 0.72, thickness: shadowWidth * 0.85)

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
            updateEdgeShadow(transition.shadowLayer, vertical: true, edgePos: edgeY, bounds: bounds, intensity: sin(p * .pi), thickness: shadowWidth)

        case .eInkFlash, .none, .curl, .vertical:
            break
        }

        CATransaction.commit()
    }
    func animateActiveTransition(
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
        let proxy = DisplayLinkWeakProxy(target: self)
        let link = CADisplayLink(target: proxy, selector: #selector(DisplayLinkWeakProxy.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        displayLink = link

        // Use the animation flight window (~200–300ms) to prewarm the destination's neighbors
        // off the main thread so rapid consecutive page turns hit memory immediately.
        if completeOnEnd, transition.targetVC.boundaryRole == .current {
            schedulePrewarmNextPage(around: transition.targetVC.pageIndex)
        }
    }

    func teardownActiveTransitions() {
        transitionEpoch &+= 1
        stopDisplayLink()
        pendingPageIndex = nil
        if let transition = activeTransition {
            activeTransition = nil
            transition.shadowLayer?.removeFromSuperlayer()
            transition.dimView?.removeFromSuperview()
            transition.flipShadeView?.removeFromSuperview()
            transition.curlBackContainer?.removeFromSuperview()
            transition.clipContainer?.removeFromSuperview()
            transition.inkSpreadView?.removeFromSuperview()
            transition.targetVC.willMove(toParent: nil)
            transition.targetVC.view.removeFromSuperview()
            transition.targetVC.removeFromParent()
        }
        flashOverlayView?.layer.removeAllAnimations()
        flashOverlayView?.alpha = 0
    }

    @objc func handleDisplayLinkTick(_ link: CADisplayLink) {
        guard var transition = activeTransition, transition.isAnimatingToEnd else {
            stopDisplayLink()
            return
        }
        if transition.animStartTime == 0 {
            // Advance by one vsync interval on the first tick so frame 1 visibly moves immediately
            // instead of spending an entire refresh cycle at progress 0.
            let frameStep = min(max(link.targetTimestamp - link.timestamp, 1.0 / 120.0), 1.0 / 60.0)
            transition.animStartTime = link.timestamp - frameStep
            activeTransition = transition
        }
        let elapsed = max(0, link.timestamp - transition.animStartTime)
        let t = min(max(elapsed / transition.animDuration, 0), 1)
        // Responsive cubic ease-out for both tap turns and drag releases: immediate launch on
        // frame 1 with smooth physical deceleration to rest (no sluggish ease-in start lag).
        let inv = 1.0 - t
        let eased = 1.0 - inv * inv * inv
        let currentP = transition.animStartProgress + (transition.animTargetProgress - transition.animStartProgress) * CGFloat(eased)
        transition.progress = currentP
        activeTransition = transition
        applyVisualProgress(currentP, for: transition)

        if t >= 1.0 {
            stopDisplayLink()
            finalizeTransition(completed: transition.shouldCompleteOnEnd, notifyCallback: notifyOnCompletion)
        }
    }

    func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    func runEInkFlashCommit(transition: ActiveTransition, notifyCallback: Bool) {
        activeTransition?.isAnimatingToEnd = true
        let overlay = flashOverlayView ?? {
            let v = UIView(frame: view.bounds)
            v.isUserInteractionEnabled = false
            view.addSubview(v)
            flashOverlayView = v
            return v
        }()
        let ink = state?.config.resolvedTextUIColor ?? .darkGray
        let tuning = activeTuning
        let flashAlpha = min(0.38, max(0.08, 0.22 * CGFloat(tuning.clampedIntensity)))
        let inDuration = max(0.025, 0.045 / tuning.clampedSpeed)
        let outDuration = max(0.030, 0.050 / tuning.clampedSpeed)
        overlay.frame = view.bounds
        overlay.backgroundColor = ink.withAlphaComponent(flashAlpha)
        overlay.alpha = 0
        view.bringSubviewToFront(overlay)

        let epoch = transitionEpoch
        UIView.animate(withDuration: inDuration, delay: 0, options: [.curveEaseIn]) {
            overlay.alpha = 1.0
        } completion: { [weak self] _ in
            guard let self else { return }
            guard self.transitionEpoch == epoch, self.activeTransition != nil else {
                self.flashOverlayView?.alpha = 0
                return
            }
            self.finalizeTransition(completed: true, notifyCallback: notifyCallback)
            overlay.alpha = 1.0
            self.view.bringSubviewToFront(overlay)
            UIView.animate(withDuration: outDuration, delay: 0.008, options: [.curveEaseOut]) {
                overlay.alpha = 0
            }
        }
    }

    func finalizeTransition(completed: Bool, notifyCallback: Bool) {
        stopDisplayLink()
        transitionEpoch &+= 1
        flashOverlayView?.alpha = 0
        guard let transition = activeTransition else { return }
        activeTransition = nil

        transition.shadowLayer?.removeFromSuperlayer()
        transition.dimView?.removeFromSuperview()
        transition.flipShadeView?.removeFromSuperview()
        transition.curlBackContainer?.removeFromSuperview()
        transition.inkSpreadView?.removeFromSuperview()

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
                    if requestedBoundaryRenderToken != state.renderToken {
                        requestedBoundaryRenderToken = state.renderToken
                        UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.55)
                        state.onRequestNextChapter()
                    }
                case .previousChapter:
                    if requestedBoundaryRenderToken != state.renderToken {
                        requestedBoundaryRenderToken = state.renderToken
                        UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.55)
                        state.onRequestPreviousChapter()
                    }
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

    func cancelActiveTransitionImmediately() {
        // 切章/换模式会整体替换页面，待处理导航属于旧章节，不能在新章节里执行。
        pendingPageIndex = nil
        guard activeTransition != nil else { return }
        finalizeTransition(completed: false, notifyCallback: false)
    }

    // MARK: - Visual Helpers

    func defaultDuration(for mode: PageTurnMode) -> CFTimeInterval {
        activeTuning.effectiveDuration(for: mode)
    }

    private func configureSpineAnchor(for targetView: UIView) {
        let bounds = view.bounds
        targetView.layer.anchorPoint = CGPoint(x: 0.0, y: 0.5)
        targetView.layer.position = CGPoint(x: 0.0, y: bounds.midY)
        targetView.layer.bounds = bounds
    }

    func resetVisualTransforms(on targetView: UIView) {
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

    private func makeEdgeShadowLayer(vertical: Bool, intensity: CGFloat = 1.0) -> CAGradientLayer {
        let layer = CAGradientLayer()
        layer.anchorPoint = .zero
        let peakAlpha = min(0.44, max(0.06, 0.24 * intensity))
        let midAlpha = min(0.18, max(0.02, 0.08 * intensity))
        layer.colors = [
            UIColor.black.withAlphaComponent(peakAlpha).cgColor,
            UIColor.black.withAlphaComponent(midAlpha).cgColor,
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
        intensity: CGFloat,
        thickness: CGFloat = 24
    ) {
        guard let shadow else { return }
        let clampedIntensity = min(max(intensity, 0), 1)
        shadow.opacity = Float(clampedIntensity)
        let targetSize = vertical
            ? CGSize(width: bounds.width, height: thickness)
            : CGSize(width: thickness, height: bounds.height)
        if shadow.bounds.size != targetSize {
            shadow.bounds = CGRect(origin: .zero, size: targetSize)
        }
        shadow.position = vertical ? CGPoint(x: 0, y: edgePos) : CGPoint(x: edgePos, y: 0)
    }
}

/// Breaks the strong retain cycle between `CADisplayLink` and `InteractiveReaderPageContainerController`.
@MainActor
private final class DisplayLinkWeakProxy: NSObject {
    weak var target: InteractiveReaderPageContainerController?

    init(target: InteractiveReaderPageContainerController) {
        self.target = target
    }

    @objc func tick(_ link: CADisplayLink) {
        guard let target else {
            link.invalidate()
            return
        }
        target.handleDisplayLinkTick(link)
    }
}
