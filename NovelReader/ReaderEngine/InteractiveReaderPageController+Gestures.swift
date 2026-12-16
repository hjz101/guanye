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
        tapPagingLayout: TapPagingLayout
    ) -> Bool {
        if mode == .none || mode == .eInkFlash {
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

extension InteractiveReaderPageContainerController {
    // MARK: - Gesture Recognizers

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard gestureRecognizer === doubleTapRecognizer, let state else { return true }
        if state.hasActiveTextSelection { return false }
        let location = touch.location(in: view)
        return ReaderTapZoneHelper.shouldAllowDoubleTapSelection(
            at: location,
            in: view.bounds.size,
            mode: state.pageTurnMode,
            tapZones: state.tapZones,
            tapPagingLayout: state.tapPagingLayout
        )
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === panRecognizer,
              let pan = gestureRecognizer as? UIPanGestureRecognizer,
              let state else { return true }
        if state.hasActiveTextSelection { return false }
        let velocity = pan.velocity(in: view)
        if state.pageTurnMode.isVerticalPaged {
            return abs(velocity.y) > abs(velocity.x)
        } else {
            return abs(velocity.x) >= abs(velocity.y)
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
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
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
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            onLongPressParagraph(paraIdx)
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
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        state.onReachBookEnd?()
    }

    @objc func handlePan(_ gesture: UIPanGestureRecognizer) {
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
            didTriggerBookEndOnCurrentPan = false
            didCommitInstantPanTurn = false
            lastInteractionPoint = gesture.location(in: view)
            if let active = activeTransition {
                // 新手势比排队中的外部导航更新，先丢弃避免 finalize 里又开一个新过渡互相覆盖。
                pendingPageIndex = nil
                finalizeTransition(completed: active.shouldCompleteOnEnd, notifyCallback: notifyOnCompletion)
            }
            if abs(axisDelta) > 2 || abs(axisVelocity) > 20 {
                let dir: TurnDirection = (axisDelta != 0 ? axisDelta < 0 : axisVelocity < 0) ? .forward : .reverse
                beginInteractiveTransition(direction: dir, mode: mode)
            }

        case .changed:
            if didCommitInstantPanTurn { return }
            if let active = activeTransition, active.isAnimatingToEnd, displayLink == nil {
                finalizeTransition(completed: active.shouldCompleteOnEnd, notifyCallback: notifyOnCompletion)
            }
            if activeTransition == nil {
                guard abs(axisDelta) > 4 else { return }
                let dir: TurnDirection = axisDelta < 0 ? .forward : .reverse
                if !beginInteractiveTransition(direction: dir, mode: mode) {
                    if dir == .forward && -axisDelta >= 48 {
                        notifyBookEndFromPanIfNeeded(state: state)
                    }
                    return
                }
            }
            guard var transition = activeTransition, !transition.isAnimatingToEnd else { return }
            let rawProgress: CGFloat = transition.direction == .forward
                ? (-axisDelta / axisLength)
                : (axisDelta / axisLength)
            let clamped = min(max(rawProgress, 0), 1)
            transition.progress = clamped
            activeTransition = transition

            // For zero-latency / e-ink modes without continuous drag displacement, commit immediately
            // once the drag crosses a crisp 36pt threshold so swiping feels responsive rather than dead.
            if mode == .none || mode == .eInkFlash {
                let directedDrag = transition.direction == .forward ? -axisDelta : axisDelta
                if directedDrag >= 36 {
                    didCommitInstantPanTurn = true
                    if mode == .none {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.45)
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
                if gesture.state == .ended && (-axisDelta > 28 || -axisVelocity > 300) {
                    notifyBookEndFromPanIfNeeded(state: state)
                }
                return
            }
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
}
