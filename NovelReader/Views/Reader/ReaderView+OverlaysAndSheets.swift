import SwiftUI

extension ReaderView {
    @ViewBuilder
    func readerOverlayStack(vm: ReaderViewModel) -> some View {
        ZStack {
                ChapterOfflineTranslationBridgeView()
                ThemeAutoRuleHostView(book: book)
                ChapterDwellTrackerHostView(
                    bookID: book.id,
                    chapterIndex: vm.currentChapterIndex,
                    highlightCount: vm.currentChapterLocalNotes.count
                )

                ReadingRecapFloatingHostView(
                    book: book,
                    chapters: vm.chapters,
                    currentChapterIndex: vm.currentChapterIndex,
                    initialLastReadAt: initialLastReadAt,
                    palette: palette,
                    hidden: showHUD || sheetRouter.isSettingsPresented || PanicScreenStore.shared.isActive,
                    onOpenAICompanion: { seed in
                        sheetRouter.present(.aiCompanion(initialQuery: seed))
                    }
                )

                ReaderAIMascotOrbHostView(
                    book: book,
                    currentChapterIndex: vm.currentChapterIndex,
                    currentChapterTitle: vm.currentChapterTitle,
                    currentChapterParagraphs: vm.cleanedParagraphs,
                    currentChapterReadTextProvider: { vm.aiReadContextText },
                    palette: palette,
                    hidden: showHUD
                        || sheetRouter.isSettingsPresented
                        || PanicScreenStore.shared.isActive
                        || selectedText != nil
                        || selectedParagraph != nil
                        || inlineAIQuery != nil
                        || characterLookupRequest != nil
                        || inlineTranslationText != nil
                        || isAutoPaging
                        || showSerialEndBanner,
                    ttsPlayer: ttsPlayer,
                    onStartTTS: {
                        startTTSForCurrentChapter(vm: vm)
                    },
                    onExpandFullAudioPlayer: {
                        showAudioPlayer = true
                    },
                    onCloseTTS: {
                        ttsPlayer.stop()
                        syncVolumeMonitor(vm: vm)
                    },
                    onOpenCompanion: {
                        sheetRouter.present(.aiCompanion(initialQuery: ""))
                    },
                    onSimulatedCommentsUpdated: {
                        vm.refreshSimulatedCommentsAndRepaginate()
                    },
                    onJumpToChapter: { chapterIndex in
                        Task {
                            _ = await vm.loadChapter(at: chapterIndex, targetCharOffset: 0, jumpToLastPage: false)
                        }
                    }
                )

                SilentFailoverToastHostView(
                    bookID: book.id,
                    palette: palette,
                    hidden: showHUD || sheetRouter.isSettingsPresented || PanicScreenStore.shared.isActive
                ) {
                    sheetRouter.present(.sourceSwitch(autoSwitchBest: true))
                }

                ReaderJumpBackCapsuleHostView(
                    origin: vm.latestJumpBackOrigin,
                    stackDepth: vm.jumpBackStack.count,
                    revision: vm.jumpBackRevision,
                    palette: palette,
                    isHUDVisible: showHUD,
                    isSuppressed: sheetRouter.isSettingsPresented
                        || PanicScreenStore.shared.isActive
                        || selectedText != nil
                        || selectedParagraph != nil
                        || inlineAIQuery != nil
                        || characterLookupRequest != nil
                        || inlineTranslationText != nil
                        || showSerialEndBanner,
                    onJumpBack: {
                        Task {
                            if let returned = await vm.jumpBackToPreviousOrigin() {
                                showQuickToast("已回到第 \(returned.chapterIndex + 1) 章")
                            }
                        }
                    },
                    onDismiss: {
                        vm.dismissJumpBackHistory()
                    }
                )

                if book.sourceType == .localEPUB, vm.chapters.indices.contains(vm.currentChapterIndex) {
                    EPUBFootnoteFloatingHostView(
                        bookID: book.id,
                        chapterURL: vm.chapters[vm.currentChapterIndex].url,
                        palette: palette,
                        hidden: showHUD || sheetRouter.isSettingsPresented || PanicScreenStore.shared.isActive
                    )
                }

                if ReadingEnhancementStore.shared.readingRulerEnabled && !settings.verticalWritingEnabled && !showHUD && !sheetRouter.isSettingsPresented && !PanicScreenStore.shared.isActive {
                    ReadingRulerOverlayView(store: ReadingEnhancementStore.shared, palette: palette)
                }

                if (FocusRitualStore.shared.isRunning || FocusRitualStore.shared.showCompletionSealBanner) && !showHUD && !PanicScreenStore.shared.isActive {
                    FocusRitualOverlayBar(store: FocusRitualStore.shared, palette: palette)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                if let issue = chapterQualityIssue, !showHUD && !sheetRouter.isSettingsPresented && !PanicScreenStore.shared.isActive {
                    VStack {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(palette.accent)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(issue.summary)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.inkPrimary)
                                Text(issue.detail)
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkSecondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            if book.isOnlineNovel {
                                Button("一键换源") {
                                    withAnimation(AppMotion.snappy) {
                                        chapterQualityIssue = nil
                                    }
                                    sheetRouter.present(.sourceSwitch(autoSwitchBest: true))
                                }
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(palette.primaryButtonFg)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(palette.accent, in: Capsule())
                                .buttonStyle(.plain)
                            }
                            Button {
                                withAnimation(AppMotion.snappy) {
                                    chapterQualityIssue = nil
                                }
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(palette.inkMuted)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .padding(.horizontal, 16)
                        .padding(.top, 52)
                        Spacer()
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                }

                if (sheetRouter.isSettingsPresented && !showHUD) || selectedParagraph != nil || selectedText != nil || characterLookupRequest != nil || inlineTranslationText != nil || inlineAIQuery != nil {
                    Color.clear
                        .contentShape(Rectangle())
                        .ignoresSafeArea()
                        .onTapGesture {
                            withAnimation(AppMotion.snappy) {
                                characterLookupRequest = nil
                                inlineTranslationText = nil
                                inlineAIQuery = nil
                            }
                            dismissAllReaderOverlays()
                        }
                }

                if let lookup = characterLookupRequest {
                    ReaderCharacterQuickLookupCard(
                        bookID: book.id,
                        bookTitle: book.title,
                        currentChapterIndex: vm.currentChapterIndex,
                        entries: lookup.entries,
                        fallbackQuery: lookup.fallbackQuery,
                        palette: palette,
                        onOpenFullGraph: {
                            characterLookupRequest = nil
                            sheetRouter.present(.characterGraph)
                        },
                        onOpenSpoilerFreeRecall: { query in
                            characterLookupRequest = nil
                            sheetRouter.present(.spoilerFreeRecall(query))
                        },
                        onHighlightRuleAdded: { addedName in
                            vm.applyTypographyChange()
                            showQuickToast("已将「\(addedName)」加入本书人名微胶囊")
                        },
                        onDismiss: {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                characterLookupRequest = nil
                            }
                        }
                    )
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if let translationSource = inlineTranslationText {
                    InlineTranslationCard(
                        sourceText: translationSource,
                        palette: palette,
                        onRequestAITranslation: { prompt in
                            inlineTranslationText = nil
                            sheetRouter.present(.aiCompanion(initialQuery: prompt))
                        },
                        onDismiss: {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                inlineTranslationText = nil
                            }
                        }
                    )
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if let inlineTarget = inlineAIQuery {
                    ReaderInlineAIQuickCard(
                        book: book,
                        currentChapterIndex: vm.currentChapterIndex,
                        currentChapterTitle: vm.currentChapterTitle,
                        currentReadText: vm.aiReadContextText,
                        selectedText: inlineTarget.text,
                        surroundingExcerpt: ReaderTextSelectionResolver.context(
                            in: inlineTarget.pageText,
                            around: inlineTarget.range
                        ),
                        palette: palette,
                        onOpenFullCompanion: { excerpt in
                            inlineAIQuery = nil
                            sheetRouter.present(.aiCompanion(initialQuery: excerpt))
                        },
                        onDismiss: {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                inlineAIQuery = nil
                            }
                        }
                    )
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if let selected = selectedText {
                    textSelectionDock(selection: selected, vm: vm)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if let para = selectedParagraph {
                    paragraphActionDock(para: para, vm: vm)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if isAutoPaging && !showHUD {
                    ReaderAutoPageControlPill(
                        palette: palette,
                        intervalSeconds: settings.autoPageIntervalSeconds,
                        isPaused: isAutoPagePaused,
                        onAdjustInterval: { delta in adjustAutoPageInterval(by: delta, vm: vm) },
                        onTogglePause: { toggleAutoPagePause(vm: vm) },
                        onStop: { stopAutoPaging() }
                    )
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if showSerialEndBanner && !showHUD {
                    VStack {
                        Spacer()
                        Button {
                            serialEndBannerTask?.cancel()
                            withAnimation(AppMotion.snappy) { showSerialEndBanner = false }
                            sheetRouter.present(.completionCard)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "bookmark.circle.fill")
                                    .font(.subheadline)
                                    .foregroundStyle(palette.accent)
                                Text("已读至最新章 · 查看阅读纪念卡 ›")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.inkPrimary)
                            }
                            .padding(.horizontal, 16)
                            .frame(minHeight: 44)
                            .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                            .shadow(color: palette.shelfShadow, radius: 10, y: 4)
                        }
                        .buttonStyle(.plain)
                        .padding(.bottom, 18)
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                // Split top/bottom edge-sliding HUD kept mounted at outer level so edges always glide cleanly.
                hudOverlay(
                    vm: vm,
                    isVisible: showHUD
                        && characterLookupRequest == nil
                        && inlineTranslationText == nil
                        && inlineAIQuery == nil
                        && selectedText == nil
                        && selectedParagraph == nil
                )

                // Left-edge vertical brightness gesture strip
                if settings.brightnessGestureEnabled && !showHUD && !sheetRouter.isSettingsPresented {
                    HStack {
                        Color.clear
                            .frame(width: 26)
                            .contentShape(Rectangle())
                            .gesture(
                                DragGesture(minimumDistance: 12)
                                    .onChanged { value in
                                        guard abs(value.translation.height) > abs(value.translation.width) else { return }
                                        adjustBrightness(verticalTranslation: value.translation.height)
                                    }
                                    .onEnded { _ in
                                        dragStartBrightness = nil
                                        scheduleHideBrightnessHUD()
                                    }
                            )
                        Spacer()
                    }
                    .ignoresSafeArea()
                }

                // Optional swipe-up gesture to exit reading (with tactile threshold preview pill)
                let swipeExitTurnMode = settings.effectivePageTurnMode(for: book.id)
                ReaderSwipeUpExitHostView(
                    isEnabled: settings.swipeUpToExitEnabled
                        && !showHUD
                        && !sheetRouter.isSettingsPresented
                        && !PanicScreenStore.shared.isActive
                        && selectedText == nil
                        && selectedParagraph == nil
                        && inlineAIQuery == nil
                        && characterLookupRequest == nil
                        && inlineTranslationText == nil,
                    restrictToBottomZone: swipeExitTurnMode == .vertical
                        || swipeExitTurnMode.isVerticalPaged,
                    palette: palette
                ) {
                    if !book.isInBookshelf {
                        showPreviewShelfPrompt = true
                    } else {
                        closeReader()
                    }
                }

                // Eye-rest Pomodoro completion glass banner (isolated subview so 1Hz ticks never re-render ReaderView)
                ReadingFocusCompletedBannerHostView(palette: palette)

                // Quick action toast pill (e.g. Copy / Purify feedback)
                if let toast = quickToast {
                    VStack {
                        Text(toast)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .liquidGlassSurface(palette, in: Capsule())
                            .shadow(color: palette.shelfShadow, radius: 10, y: 4)
                            .padding(.top, 56)
                        Spacer()
                    }
                    .allowsHitTesting(false)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }

                // Brightness visual HUD pill
                if let brightness = brightnessHUDValue {
                    VStack {
                        HStack(spacing: 10) {
                            Image(systemName: brightness > 0.5 ? "sun.max.fill" : "sun.min.fill")
                                .font(.caption)
                                .foregroundStyle(palette.accent)
                            ProgressView(value: Double(brightness))
                                .tint(palette.accent)
                                .frame(width: 110)
                            Text("\(Int(brightness * 100))%")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(palette.inkPrimary)
                                .frame(width: 34, alignment: .trailing)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .liquidGlassSurface(palette, in: Capsule())
                        .shadow(color: palette.shelfShadow.opacity(0.14), radius: 10, y: 4)
                        .padding(.top, 56)
                        Spacer()
                    }
                    .allowsHitTesting(false)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
                if PanicScreenStore.shared.isActive {
                    PanicScreenOverlayView(store: PanicScreenStore.shared)
                        .zIndex(999)
                }
        }
        .animation(AppMotion.snappy, value: showHUD)
        .animation(AppMotion.snappy, value: chapterQualityIssue != nil)
        .animation(AppMotion.snappy, value: FocusRitualStore.shared.isRunning)
        .animation(AppMotion.snappy, value: FocusRitualStore.shared.showCompletionSealBanner)
        .animation(AppMotion.snappy, value: inlineTranslationText != nil)
        .animation(AppMotion.snappy, value: inlineAIQuery != nil)
        .animation(AppMotion.snappy, value: characterLookupRequest != nil)
        .animation(AppMotion.snappy, value: selectedText != nil)
        .animation(AppMotion.snappy, value: selectedParagraph != nil)
        .animation(.easeInOut(duration: 0.2), value: isAutoPaging)
        .animation(.easeInOut(duration: 0.2), value: ttsPlayer.isActive)
    }

    var readerRootStage: some View {
        AnyView(readerMediaCoversStage)
            .sheet(item: $sheetRouter.activeSheet, onDismiss: {
                if let dismissed = sheetRouter.handleSheetDismissed(),
                   dismissed.needsTypographyRefreshOnDismiss {
                    viewModel?.applyTypographyChange()
                }
            }) { route in
                readerSheetContent(for: route)
            }
    }

    @ViewBuilder
    private var readerMediaCoversStage: some View {
        AnyView(readerLifecycleStage)
        .fullScreenCover(isPresented: $showAudioPlayer, onDismiss: {
            if viewModel?.detectedAudioStream != nil {
                dismiss()
            }
        }) {
            AudiobookPlayerView {
                showAudioPlayer = false
            }
        }
        .fullScreenCover(isPresented: $showMangaReader, onDismiss: {
            if viewModel?.detectedMangaImages != nil {
                dismiss()
            }
        }) {
            MangaReaderView(book: book, initialImages: viewModel?.detectedMangaImages)
        }
        .fullScreenCover(isPresented: $showVideoPlayer, onDismiss: {
            if viewModel?.detectedVideoStream != nil {
                dismiss()
            }
        }) {
            VideoPlayerView(book: book, initialStream: viewModel?.detectedVideoStream)
        }
        .alert("是否加入书架？", isPresented: $showPreviewShelfPrompt) {
            Button("加入书架") {
                previewAutoAdd.stop(clearAccumulatedFor: book.id)
                BookshelfPreviewCoordinator.promoteToBookshelf(book, in: modelContext)
                closeReader()
            }
            Button("不加入", role: .destructive) {
                previewAutoAdd.stop(clearAccumulatedFor: book.id)
                viewModel?.cancelChapterLoading()
                viewModel?.cancelBatchCache()
                BookshelfPreviewCoordinator.discardPreviewBook(
                    book,
                    in: modelContext,
                    ttsPlayer: ttsPlayer,
                    themeManager: themeManager
                )
                dismiss()
            }
            Button("继续阅读", role: .cancel) {}
        } message: {
            Text("是否将《\(book.title)》加入书架，保留当前阅读进度？")
        }
    }
}

/// Isolated Pomodoro completion banner so 1Hz `ReadingFocusTimer.shared.state` ticks never invalidate `ReaderView.body`.
private struct ReadingFocusCompletedBannerHostView: View {
    let palette: AppSkinPalette

    private let timer = ReadingFocusTimer.shared

    var body: some View {
        Group {
            if case .completed(let mins) = timer.state {
                VStack {
                    HStack(spacing: 10) {
                        Image(systemName: "eye.circle.fill")
                            .font(.title3)
                            .foregroundStyle(palette.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("已专注阅读 \(mins) 分钟")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                            Text("远眺 20 秒让眼睛休息一下")
                                .font(.caption2)
                                .foregroundStyle(palette.inkSecondary)
                        }
                        Spacer(minLength: 4)
                        Button("再设 \(mins)分") {
                            timer.start(minutes: mins)
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 44)
                        .background(palette.accent.opacity(0.12), in: Capsule())
                        .buttonStyle(.plain)

                        Button("知道了") {
                            timer.dismissCompletedNotice()
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(palette.accent, in: Capsule())
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .shadow(color: palette.shelfShadow, radius: 12, y: 4)
                    .padding(.horizontal, 16)
                    .padding(.top, 56)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(AppMotion.snappy, value: timer.state)
    }
}

/// Pure threshold and gesture-zone policy for the optional swipe-up-to-exit-reading gesture.
enum ReaderSwipeUpExitPolicy {
    static let triggerDistance: CGFloat = 92
    static let flickDistance: CGFloat = 52
    static let flickVelocity: CGFloat = -680
    static let leftBrightnessExclusionWidth: CGFloat = 36
    static let bottomZoneHeight: CGFloat = 104

    nonisolated static func shouldBegin(
        location: CGPoint,
        bounds: CGSize,
        velocity: CGPoint,
        restrictToBottomZone: Bool
    ) -> Bool {
        guard bounds.width > 0, bounds.height > 0 else { return false }
        // Never collide with the left-edge brightness gesture strip.
        guard location.x > leftBrightnessExclusionWidth else { return false }
        // Must be a clear upward gesture (never horizontal page-turn or downward drag).
        guard velocity.y < -40, abs(velocity.y) > abs(velocity.x) * 1.6 else { return false }
        if restrictToBottomZone {
            return location.y >= bounds.height - bottomZoneHeight
        }
        return true
    }

    nonisolated static func shouldTriggerExit(translation: CGPoint, velocity: CGPoint) -> Bool {
        guard translation.y < 0, abs(translation.y) > abs(translation.x) * 1.4 else { return false }
        if translation.y <= -triggerDistance { return true }
        return translation.y <= -flickDistance && velocity.y <= flickVelocity
    }
}

/// Isolated swipe-up-to-exit host so drag progress updates never re-render `ReaderView.body`.
struct ReaderSwipeUpExitHostView: View {
    let isEnabled: Bool
    let restrictToBottomZone: Bool
    let palette: AppSkinPalette
    let onExit: () -> Void

    @State private var upwardPull: CGFloat = 0
    @State private var isReadyToExit = false

    var body: some View {
        ZStack(alignment: .bottom) {
            ReaderSwipeUpExitRecognizerView(
                isEnabled: isEnabled,
                restrictToBottomZone: restrictToBottomZone,
                onProgress: { pull, ready in
                    if ready && !isReadyToExit {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    }
                    upwardPull = pull
                    isReadyToExit = ready
                },
                onTriggerExit: {
                    upwardPull = 0
                    isReadyToExit = false
                    onExit()
                }
            )
            .frame(width: 1, height: 1)
            .allowsHitTesting(false)

            if isEnabled && upwardPull > 22 {
                let progress = min(1.0, upwardPull / ReaderSwipeUpExitPolicy.triggerDistance)
                HStack(spacing: 6) {
                    Image(systemName: isReadyToExit ? "arrow.up.circle.fill" : "chevron.up")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(isReadyToExit ? palette.primaryButtonFg : palette.accent)
                    Text(isReadyToExit ? "松手退出阅读" : "继续上滑退出阅读")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(isReadyToExit ? palette.primaryButtonFg : palette.inkPrimary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background {
                    if isReadyToExit {
                        Capsule().fill(palette.accent)
                    }
                }
                .liquidGlassSurface(palette, in: Capsule())
                .shadow(color: palette.shelfShadow.opacity(0.22), radius: 10, y: 4)
                .padding(.bottom, 26 + progress * 22)
                .opacity(Double(min(1, (upwardPull - 18) / 28)))
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
        .animation(.easeOut(duration: 0.14), value: isReadyToExit)
        .animation(.easeOut(duration: 0.16), value: upwardPull > 22)
    }
}

private struct ReaderSwipeUpExitRecognizerView: UIViewRepresentable {
    let isEnabled: Bool
    let restrictToBottomZone: Bool
    let onProgress: (CGFloat, Bool) -> Void
    let onTriggerExit: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> HostProbeView {
        let view = HostProbeView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.onAttachToHost = { [weak coordinator = context.coordinator] host in
            coordinator?.attach(to: host)
        }
        return view
    }

    func updateUIView(_ uiView: HostProbeView, context: Context) {
        let wasEnabled = context.coordinator.lastEnabled
        context.coordinator.parent = self
        context.coordinator.lastEnabled = isEnabled
        context.coordinator.panRecognizer?.isEnabled = isEnabled
        if wasEnabled && !isEnabled {
            let notify = onProgress
            DispatchQueue.main.async {
                notify(0, false)
            }
        }
    }

    static func dismantleUIView(_ uiView: HostProbeView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class HostProbeView: UIView {
        var onAttachToHost: ((UIView?) -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else {
                onAttachToHost?(nil)
                return
            }
            var ancestor = superview
            while let current = ancestor {
                if current.isUserInteractionEnabled && current.bounds.height >= 200 {
                    onAttachToHost?(current)
                    return
                }
                ancestor = current.superview
            }
            onAttachToHost?(superview)
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: ReaderSwipeUpExitRecognizerView
        var lastEnabled: Bool
        weak var attachedView: UIView?
        var panRecognizer: UIPanGestureRecognizer?

        init(parent: ReaderSwipeUpExitRecognizerView) {
            self.parent = parent
            self.lastEnabled = parent.isEnabled
        }

        func attach(to host: UIView?) {
            if attachedView === host { return }
            detach()
            guard let host else { return }
            let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
            pan.cancelsTouchesInView = false
            pan.delaysTouchesBegan = false
            pan.delaysTouchesEnded = false
            pan.maximumNumberOfTouches = 1
            pan.isEnabled = parent.isEnabled
            pan.delegate = self
            host.addGestureRecognizer(pan)
            attachedView = host
            panRecognizer = pan
        }

        func detach() {
            if let pan = panRecognizer, let host = attachedView {
                host.removeGestureRecognizer(pan)
            }
            panRecognizer = nil
            attachedView = nil
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard parent.isEnabled,
                  let pan = gestureRecognizer as? UIPanGestureRecognizer,
                  let view = pan.view else { return false }
            let location = pan.location(in: view)
            let velocity = pan.velocity(in: view)
            return ReaderSwipeUpExitPolicy.shouldBegin(
                location: location,
                bounds: view.bounds.size,
                velocity: velocity,
                restrictToBottomZone: parent.restrictToBottomZone
            )
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }

        @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
            guard parent.isEnabled, let view = gesture.view else {
                parent.onProgress(0, false)
                return
            }
            let translation = gesture.translation(in: view)
            let velocity = gesture.velocity(in: view)

            switch gesture.state {
            case .began, .changed:
                let validUpward = translation.y < 0 && abs(translation.y) > abs(translation.x) * 1.35
                let pull = validUpward ? -translation.y : 0
                let ready = validUpward && pull >= ReaderSwipeUpExitPolicy.triggerDistance
                parent.onProgress(pull, ready)
            case .ended:
                if ReaderSwipeUpExitPolicy.shouldTriggerExit(translation: translation, velocity: velocity) {
                    parent.onTriggerExit()
                } else {
                    parent.onProgress(0, false)
                }
            case .cancelled, .failed:
                parent.onProgress(0, false)
            default:
                break
            }
        }
    }
}
