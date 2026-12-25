import UIKit

/// Shared tap-zone classification helper used by both custom and UIPageViewController containers
/// to avoid ~280ms double-tap delay on dedicated page-turn tap zones and zero-latency modes.
enum ReaderTapZoneHelper {
    static func isPageTurnTap(
        at location: CGPoint,
        in size: CGSize,
        tapZones: TapZoneConfiguration,
        tapPagingLayout: TapPagingLayout
    ) -> Bool {
        guard size.width > 0, size.height > 0 else { return false }
        if let cell = TapZoneConfiguration.cell(at: location, in: size) {
            let action = tapZones[cell.row, cell.column]
            switch action {
            case .nextPage, .previousPage:
                return true
            default:
                return false
            }
        }
        return location.x < size.width * 0.30 || location.x > size.width * 0.70
    }

    static func shouldAllowDoubleTapSelection(
        at location: CGPoint,
        in size: CGSize,
        mode: PageTurnMode,
        tapZones: TapZoneConfiguration,
        tapPagingLayout: TapPagingLayout,
        isHUDVisible: Bool = false
    ) -> Bool {
        if isHUDVisible || mode == .none || mode == .eInkFlash {
            return false
        }
        return !isPageTurnTap(
            at: location,
            in: size,
            tapZones: tapZones,
            tapPagingLayout: tapPagingLayout
        )
    }
}

/// Pure physics helpers for interactive drag commit and velocity-aware settle timing (unit-testable).
enum ReaderPageTurnPhysics {
    /// Determines whether releasing a drag should complete the page turn or spring back.
    /// Allows a deliberate reverse flick to cancel even after crossing the distance threshold.
    static func shouldCompleteDrag(
        progress: CGFloat,
        forwardVelocity: CGFloat,
        wasCancelled: Bool,
        tuning: PageTurnTuning = .default
    ) -> Bool {
        if wasCancelled { return false }
        if forwardVelocity < -tuning.reverseCancelVelocityThreshold { return false }
        return progress > tuning.commitDistanceThreshold || forwardVelocity > tuning.commitVelocityThreshold
    }

    /// Computes a velocity-responsive settle duration so quick flicks finish crisply while
    /// gentle releases coast smoothly to rest.
    static func settleDuration(
        remainingProgress: CGFloat,
        axisLength: CGFloat,
        directedVelocity: CGFloat,
        baseDuration: CFTimeInterval,
        tuning: PageTurnTuning = .default
    ) -> CFTimeInterval {
        let clampedRemaining = min(max(Double(remainingProgress), 0), 1)
        let baseline = max(0.06, min(baseDuration, baseDuration * (0.28 + 0.72 * clampedRemaining)))
        let effectiveSpeed = Double(directedVelocity)
        guard effectiveSpeed > 120, axisLength > 1 else {
            return baseline
        }
        // Map release velocity directly onto a snappy ease-out settle window scaled by user responsiveness.
        let remainingPoints = clampedRemaining * Double(axisLength)
        let physicsDuration = (remainingPoints / effectiveSpeed) * tuning.velocitySettleFactor + 0.025
        return max(0.06, min(baseline, physicsDuration))
    }
}

extension InteractiveReaderPageContainerController {
    // MARK: - Gesture Recognizers

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard gestureRecognizer === doubleTapRecognizer, let state else { return true }
        if state.hasActiveTextSelection || state.isHUDVisible || state.onSelectText == nil { return false }
        let location = touch.location(in: view)
        guard ReaderTapZoneHelper.shouldAllowDoubleTapSelection(
            at: location,
            in: view.bounds.size,
            mode: state.pageTurnMode,
            tapZones: state.tapZones,
            tapPagingLayout: state.tapPagingLayout,
            isHUDVisible: state.isHUDVisible
        ) else {
            return false
        }
        // Fast O(lines) CoreText hit-test (<0.02ms): center taps on blank margins or paragraph
        // spacing summon the HUD in 0ms instead of waiting ~280ms for double-tap timeout.
        if let currentVC {
            let pointInPage = currentVC.view.convert(location, from: view)
            return currentVC.characterIndex(at: pointInPage) != nil
        }
        return true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === panRecognizer,
              let pan = gestureRecognizer as? UIPanGestureRecognizer,
              let state else { return true }
        if state.hasActiveTextSelection { return false }
        let velocity = pan.velocity(in: view)
        let translation = pan.translation(in: view)
        let vx = abs(velocity.x)
        let vy = abs(velocity.y)
        let dx = abs(translation.x)
        let dy = abs(translation.y)
        // Never swallow very slow thumb starts; let `.changed` resolve direction cleanly.
        if vx < 8 && vy < 8 && dx < 2 && dy < 2 {
            return true
        }
        // Tolerate natural single-hand thumb arc (~15% cross-axis bias).
        if state.pageTurnMode.isVerticalPaged {
            return (vy * 1.15 >= vx) || (dy > 2 && dy * 1.15 >= dx)
        } else {
            return (vx * 1.15 >= vy) || (dx > 2 && dx * 1.15 >= dy)
        }
    }

    @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
        guard let state, let tapView = gesture.view, !state.hasActiveTextSelection,
              let currentVC, let onSelectText = state.onSelectText else { return }
        let location = gesture.location(in: tapView)
        let pointInPage = currentVC.view.convert(location, from: tapView)
        guard let index = currentVC.characterIndex(at: pointInPage) else { return }
        let pageText = currentVC.selectionText
        let range = ReaderTextSelectionResolver.wordRange(at: index, in: pageText)
        let selected = ReaderTextSelectionResolver.selectedText(in: pageText, range: range)
        guard !selected.isEmpty else { return }
        AppHaptics.light()
        onSelectText(selected, pageText, range)
    }

    @objc func handleTap(_ gesture: UITapGestureRecognizer) {
        guard let state, let tapView = gesture.view else { return }
        // While a selection is active, taps outside it are consumed by ReaderView's dismiss layer;
        // don't also turn the page underneath it.
        if state.hasActiveTextSelection { return }
        let location = gesture.location(in: tapView)
        let width = tapView.bounds.width
        guard width > 0 else { return }
        lastInteractionPoint = location

        if activeTransition == nil, let onSelectCommentAnchor = state.onSelectCommentAnchor, let currentVC {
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

    @objc func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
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
            AppHaptics.medium()
            onLongPressParagraph(paraIdx)
        }
    }

    @objc func handlePencilHighlightPan(_ gesture: UIPanGestureRecognizer) {
        guard let state,
              state.pencilDirectHighlightEnabled,
              activeTransition == nil,
              let onLongPressParagraph = state.onLongPressParagraph,
              let currentVC,
              let hostView = gesture.view else {
            return
        }
        switch gesture.state {
        case .began:
            didTriggerPencilHighlightOnCurrentStroke = false
        case .changed:
            guard !didTriggerPencilHighlightOnCurrentStroke else { return }
            let translation = gesture.translation(in: hostView)
            guard hypot(translation.x, translation.y) >= 14 else { return }
            let location = gesture.location(in: hostView)
            let pointInPage = currentVC.view.convert(location, from: hostView)
            if let paraIdx = currentVC.paragraphIndex(at: pointInPage) {
                didTriggerPencilHighlightOnCurrentStroke = true
                AppHaptics.light()
                onLongPressParagraph(paraIdx)
            }
        case .ended, .cancelled, .failed:
            didTriggerPencilHighlightOnCurrentStroke = false
        default:
            break
        }
    }

    private func isAtTrueBookEnd(state: InteractiveReaderPageRepresentable) -> Bool {
        guard !state.hasNextChapter,
              let currentVC,
              currentVC.boundaryRole == .current else {
            return false
        }
        return currentVC.pageIndex + 1 >= state.slices.count
    }

    private func notifyBookEndFromPanIfNeeded(state: InteractiveReaderPageRepresentable) {
        guard !didTriggerBookEndOnCurrentPan, isAtTrueBookEnd(state: state) else { return }
        didTriggerBookEndOnCurrentPan = true
        AppHaptics.light()
        state.onReachBookEnd?()
    }

    @objc func handlePan(_ gesture: UIPanGestureRecognizer) {
        guard let state else { return }
        let mode = state.pageTurnMode
        let tuning = state.pageTurnTuning
        let activationThreshold = tuning.dragActivationThreshold
        let translation = gesture.translation(in: view)
        let velocity = gesture.velocity(in: view)
        let isVertical = mode.isVerticalPaged
        let horizontalSign: CGFloat = (!isVertical && state.reverseHorizontalPaging) ? -1 : 1
        let axisDelta = isVertical ? translation.y : (translation.x * horizontalSign)
        let axisVelocity = isVertical ? velocity.y : (velocity.x * horizontalSign)
        let axisLength = max(1, isVertical ? view.bounds.height : view.bounds.width)

        switch gesture.state {
        case .began:
            didTriggerBookEndOnCurrentPan = false
            didCommitInstantPanTurn = false
            panActivationDelta = 0
            lastInteractionPoint = gesture.location(in: view)
            if let active = activeTransition {
                // 新手势比排队中的外部导航更新，先丢弃避免 finalize 里又开一个新过渡互相覆盖。
                pendingPageIndex = nil
                finalizeTransition(completed: active.shouldCompleteOnEnd, notifyCallback: notifyOnCompletion)
                gesture.setTranslation(.zero, in: view)
            }
            let freshTranslation = gesture.translation(in: view)
            let freshDelta = isVertical ? freshTranslation.y : (freshTranslation.x * horizontalSign)
            if abs(freshDelta) > activationThreshold || abs(axisVelocity) > 12 {
                let dir: TurnDirection = (freshDelta != 0 ? freshDelta < 0 : axisVelocity < 0) ? .forward : .reverse
                if beginInteractiveTransition(direction: dir, mode: mode) {
                    if abs(freshDelta) > activationThreshold {
                        panActivationDelta = freshDelta > 0 ? activationThreshold : -activationThreshold
                    }
                    if abs(freshDelta) > activationThreshold,
                       mode != .none,
                       mode != .eInkFlash,
                       var transition = activeTransition {
                        let effectiveDelta = freshDelta - panActivationDelta
                        let initialProgress = min(max(dir == .forward ? (-effectiveDelta / axisLength) : (effectiveDelta / axisLength), 0), 1)
                        transition.progress = initialProgress
                        activeTransition = transition
                        applyVisualProgress(initialProgress, for: transition)
                    }
                }
            }

        case .changed:
            if didCommitInstantPanTurn { return }
            if let active = activeTransition, active.isAnimatingToEnd, displayLink == nil {
                finalizeTransition(completed: active.shouldCompleteOnEnd, notifyCallback: notifyOnCompletion)
            }
            if activeTransition == nil {
                guard abs(axisDelta) > activationThreshold else { return }
                let dir: TurnDirection = axisDelta < 0 ? .forward : .reverse
                if !beginInteractiveTransition(direction: dir, mode: mode) {
                    if dir == .forward && -axisDelta >= 48 {
                        notifyBookEndFromPanIfNeeded(state: state)
                    }
                    return
                }
                panActivationDelta = axisDelta > 0 ? activationThreshold : -activationThreshold
            }
            guard var transition = activeTransition, !transition.isAnimatingToEnd else { return }
            let effectiveDelta = axisDelta - panActivationDelta
            var rawProgress: CGFloat = transition.direction == .forward
                ? (-effectiveDelta / axisLength)
                : (effectiveDelta / axisLength)

            // Support seamless reverse-across-origin dragging so pulling back past the start point
            // immediately transitions in the opposite direction instead of stalling at progress 0.
            if rawProgress < -0.005, mode != .none, mode != .eInkFlash {
                let opposite: TurnDirection = transition.direction == .forward ? .reverse : .forward
                finalizeTransition(completed: false, notifyCallback: false)
                lastInteractionPoint = gesture.location(in: view)
                panActivationDelta = 0
                guard beginInteractiveTransition(direction: opposite, mode: mode),
                      let flipped = activeTransition else {
                    if opposite == .forward && -axisDelta >= 48 {
                        notifyBookEndFromPanIfNeeded(state: state)
                    }
                    return
                }
                transition = flipped
                rawProgress = opposite == .forward ? (-axisDelta / axisLength) : (axisDelta / axisLength)
            }

            let clamped = min(max(rawProgress, 0), 1)
            transition.progress = clamped
            activeTransition = transition

            // For zero-latency / e-ink modes without continuous drag displacement, commit immediately
            // once the drag crosses the responsiveness-scaled threshold.
            if mode == .none || mode == .eInkFlash {
                let directedDrag = transition.direction == .forward ? -axisDelta : axisDelta
                if directedDrag >= tuning.instantSwipeThreshold {
                    didCommitInstantPanTurn = true
                    if mode == .none {
                        AppHaptics.light(intensity: 0.45)
                        finalizeTransition(completed: true, notifyCallback: true)
                    } else {
                        runEInkFlashCommit(transition: transition, notifyCallback: true)
                    }
                }
                return
            }

            applyVisualProgress(clamped, for: transition)

        case .ended, .cancelled, .failed:
            if didCommitInstantPanTurn {
                didCommitInstantPanTurn = false
                return
            }
            if let active = activeTransition, active.isAnimatingToEnd, displayLink == nil {
                finalizeTransition(completed: active.shouldCompleteOnEnd, notifyCallback: notifyOnCompletion)
                return
            }
            guard let transition = activeTransition, !transition.isAnimatingToEnd else {
                if gesture.state == .ended && (-axisDelta > 28 || -axisVelocity > tuning.commitVelocityThreshold) {
                    notifyBookEndFromPanIfNeeded(state: state)
                }
                return
            }
            let forwardVelocity = transition.direction == .forward ? -axisVelocity : axisVelocity
            let shouldComplete = ReaderPageTurnPhysics.shouldCompleteDrag(
                progress: transition.progress,
                forwardVelocity: forwardVelocity,
                wasCancelled: gesture.state == .cancelled || gesture.state == .failed,
                tuning: tuning
            )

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
                let directedVelocity = shouldComplete ? forwardVelocity : -forwardVelocity
                let duration = ReaderPageTurnPhysics.settleDuration(
                    remainingProgress: remaining,
                    axisLength: axisLength,
                    directedVelocity: directedVelocity,
                    baseDuration: defaultDuration(for: mode),
                    tuning: tuning
                )
                animateActiveTransition(to: shouldComplete ? 1.0 : 0.0, duration: duration, completeOnEnd: shouldComplete)
            }

        default:
            break
        }
    }
}
