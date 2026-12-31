import SwiftData
import SwiftUI

struct ReaderView: View {
    enum InitialPresentation {
        case body, hud, toc, settings, search
    }

    struct SelectedParagraph: Equatable, Identifiable {
        let index: Int
        let text: String
        var id: Int { index }
    }

    /// A word/phrase selected by double-tap in the CoreText page, with its page-relative range.
    struct SelectedText: Equatable, Identifiable {
        let text: String
        let pageText: String
        let range: ReaderTextSelection
        var id: String { "\(range.start)-\(range.end)-\(text)" }
    }

    @Environment(\.colorScheme) var colorScheme
    @Environment(\.horizontalSizeClass) var horizontalSizeClass
    @Environment(\.dismiss) var dismiss
    @Environment(\.scenePhase) var scenePhase
    @Environment(\.modelContext) var modelContext
    @Environment(\.appPrivacyLocked) var appPrivacyLocked
    @Environment(ReaderSettingsStore.self) var settings
    @Environment(CustomAPIConfigStore.self) var apiConfig
    @Environment(ThemeManager.self) var themeManager
    @Environment(TTSPlayer.self) var ttsPlayer
    private let eyeCare = EyeCareSettingsStore.shared

    let book: Book
    private let initialPresentation: InitialPresentation
    private let suppliedViewModel: ReaderViewModel?
    private let onReaderReady: (@MainActor () -> Void)?
    /// Chapter index to open instead of the saved reading position (used by local library search).
    private let jumpToChapterIndex: Int?
    private let localSearchTarget: LocalLibraryReadingTarget?
    let onRequestClose: (() -> Void)?
    let initialLastReadAt: Date?

    @State var viewModel: ReaderViewModel?
    @State var volumeMonitor = VolumeKeyMonitor()
    @State var chapterSyncOwner = UUID()
    @State var restoreChapterSyncOnAppear = false
    @State private var deferredInitialBootstrap = false
    @State var showHUD = false
    @State var sheetRouter = ReaderSheetRouter()
    @State var showAudioPlayer = false
    @State var showMangaReader = false
    @State var showVideoPlayer = false
    @State var showSplitCompanionSidebar = false
    @State var showSidebarTOC = false
    @State var showSettingsPopover = false
    @State var isEditingFreeMargins = false
    @State var showSerialEndBanner = false
    @State var serialEndBannerTask: Task<Void, Never>? = nil
    @State var selectedParagraph: SelectedParagraph? = nil
    @State var selectedText: SelectedText? = nil
    @State var dictionaryTerm: String? = nil
    @State var characterLookupRequest: CharacterLookupRequest? = nil
    @State var inlineTranslationText: String? = nil
    @State var inlineAIQuery: SelectedText? = nil
    @State var chapterQualityIssue: ChapterQualityIssue? = nil

    struct CharacterLookupRequest: Equatable, Identifiable {
        let id = UUID()
        let entries: [BookCharacterEntry]
        let fallbackQuery: String?

        static func == (lhs: CharacterLookupRequest, rhs: CharacterLookupRequest) -> Bool {
            lhs.id == rhs.id
        }
    }
    @State var quickToast: String? = nil
    @State var toastTask: Task<Void, Never>? = nil

    @State var isAutoPaging = false
    @State var isAutoPagePaused = false
    @State var autoPageTask: Task<Void, Never>?
    /// Tracks whether the reader viewport should auto-turn/auto-scroll with TTS playback.
    /// Automatically pauses when the user manually turns pages or scrolls away so reading ahead is never interrupted.
    @State var isTTSAutoFollowActive = true
    final class VerticalScrollMetricsBox {
        var value = VerticalScrollMetrics()
    }
    final class VerticalParagraphVisibilityBox {
        var value = ReaderVerticalParagraphVisibility()
    }

    @State var teleprompter = TeleprompterAutoScroller()
    @State var verticalScrollPosition = ScrollPosition(edge: .top)
    @State var verticalScrollMetricsBox = VerticalScrollMetricsBox()
    @State var teleprompterAdvanceInFlight = false
    @State var brightnessHUDValue: CGFloat? = nil
    @State var dragStartBrightness: CGFloat? = nil
    @State var brightnessHideTask: Task<Void, Never>?
    @State var activeWindowScene: UIWindowScene? = nil
    @State var readingRecorder = ReadingIntervalRecorder()
    @State var previewAutoAdd = PreviewAutoAddTimer()
    @State var showPreviewShelfPrompt = false
    @State var isReaderVisible = false
    @State var draggingChapterIndex: Double? = nil
    @State var verticalParagraphVisibilityBox = VerticalParagraphVisibilityBox()

    var palette: AppSkinPalette {
        settings.readerPalette
    }

    init(
        book: Book,
        initialPresentation: InitialPresentation = .body,
        viewModel: ReaderViewModel? = nil,
        onReaderReady: (@MainActor () -> Void)? = nil,
        jumpToChapterIndex: Int? = nil,
        localSearchTarget: LocalLibraryReadingTarget? = nil,
        onRequestClose: (() -> Void)? = nil
    ) {
        precondition(viewModel == nil || viewModel?.book.id == book.id)
        self.book = book
        self.initialPresentation = initialPresentation
        self.suppliedViewModel = viewModel
        self.onReaderReady = onReaderReady
        self.jumpToChapterIndex = jumpToChapterIndex
        self.localSearchTarget = localSearchTarget
        self.onRequestClose = onRequestClose
        self.initialLastReadAt = book.lastReadAt
        _showHUD = State(initialValue: initialPresentation == .hud)
    }

    func closeReader() {
        if let onRequestClose {
            onRequestClose()
        } else {
            dismiss()
        }
    }

    var body: some View {
        Group {
            if book.sourceType == .localPDF {
                // PDF has its own PDFKit-based reader, Eye Care overlay, and reading-session recorder.
                PDFReaderView(
                    book: book,
                    initialPageIndex: localSearchTarget?.chapterIndex ?? jumpToChapterIndex,
                    onRequestClose: closeReader
                )
                    .onAppear {
                        if book.isInBookshelf && !PrivateBookshelfStore.shared.isPrivate(book.id) {
                            RecentBookBridge.remember(book.id)
                        }
                    }
            } else {
                // Stack guard: keeps ReaderView.Body < 8 KB for iOS 1 MB main-thread stack.
                AnyView(readerRootStage)
                    .eyeCareDisplay(eyeCare, surface: .reader)
                    .onAppear {
                        isReaderVisible = true
                        settings.activateBookScope(book.id)
                        let activePackID = themeManager.effectiveReaderPack(for: settings.effectiveIsDark ? .dark : .light).id
                        AmbientSoundPlayer.shared.setReaderActive(true, themePackID: activePackID)
                        ReadingFocusTimer.shared.setReaderActive(true)
                        if book.isInBookshelf && !PrivateBookshelfStore.shared.isPrivate(book.id) {
                            RecentBookBridge.remember(book.id)
                        }
                        updateReadingSession()
                        UIApplication.shared.isIdleTimerDisabled = settings.keepScreenAwake && !appPrivacyLocked
                        AppDiagnosticLog.shared.debug(.reader, "进入阅读器 mode=\(settings.effectivePageTurnMode(for: book.id).rawValue) source=\(book.sourceTypeRaw) chapters=\(book.totalChapters)")
                    }
                    .onDisappear {
                        isReaderVisible = false
                        serialEndBannerTask?.cancel()
                        serialEndBannerTask = nil
                        toastTask?.cancel()
                        toastTask = nil
                        brightnessHideTask?.cancel()
                        brightnessHideTask = nil
                        settings.deactivateBookScope(book.id)
                        teleprompter.stop()
                        AmbientSoundPlayer.shared.setReaderActive(false, themePackID: nil)
                        ReadingFocusTimer.shared.setReaderActive(false)
                        recordReadingSession()
                        UIApplication.shared.isIdleTimerDisabled = false
                        AppDiagnosticLog.shared.debug(.reader, "离开阅读器 mode=\(settings.effectivePageTurnMode(for: book.id).rawValue)")
                    }
                    .onChange(of: shouldTrackReading) { _, _ in
                        updateReadingSession()
                    }
                    .onChange(of: settings.keepScreenAwake) { _, awake in
                        UIApplication.shared.isIdleTimerDisabled = (awake || isAutoPaging || teleprompter.isActive) && !appPrivacyLocked
                    }
                    .onChange(of: teleprompter.isActive) { _, active in
                        UIApplication.shared.isIdleTimerDisabled = (settings.keepScreenAwake || isAutoPaging || active) && !appPrivacyLocked
                    }
                    .onChange(of: appPrivacyLocked) { _, locked in
                        viewModel?.setPrivacyLocked(locked)
                        UIApplication.shared.isIdleTimerDisabled = (settings.keepScreenAwake || isAutoPaging || teleprompter.isActive) && !locked
                        if locked {
                            volumeMonitor.stop()
                            stopAutoPaging()
                            teleprompter.stop()
                            AmbientSoundPlayer.shared.setReaderActive(false, themePackID: nil)
                            ReadingFocusTimer.shared.setReaderActive(false)
                        } else if deferredInitialBootstrap,
                                  let vm = viewModel,
                                  vm.renderedChapterIndex == nil,
                                  !vm.isChapterLoadInFlight {
                            Task { await bootstrapReaderIfNeeded(vm: vm) }
                        } else if isReaderVisible {
                            let activePackID = themeManager.effectiveReaderPack(for: settings.effectiveIsDark ? .dark : .light).id
                            AmbientSoundPlayer.shared.setReaderActive(true, themePackID: activePackID)
                            ReadingFocusTimer.shared.setReaderActive(true)
                        }
                    }
                    .onChange(of: settings.volumeKeyPagingEnabled) { _, _ in
                        if let vm = viewModel { syncVolumeMonitor(vm: vm) }
                    }
                    .onChange(of: scenePhase) { _, phase in
                        if phase != .active {
                            volumeMonitor.stop()
                            viewModel?.flushProgressSave(updateLastReadAt: true)
                        } else if let vm = viewModel {
                            syncVolumeMonitor(vm: vm)
                        }
                    }
                    .onChange(of: ttsPlayer.isActive) { _, _ in
                        if let vm = viewModel { syncVolumeMonitor(vm: vm) }
                    }
                    .onChange(of: settings.typographyConfig(forBookID: book.id, bookTitle: book.title)) { _, _ in
                        viewModel?.applyTypographyChange()
                    }
                    .onChange(of: settings.readerPalette.accent) { _, _ in
                        viewModel?.applyTypographyChange()
                    }
                    .onChange(of: themeManager.effectiveReaderPack(for: settings.effectiveIsDark ? .dark : .light)) { _, newPack in
                        AmbientSoundPlayer.shared.setActiveThemePackID(newPack.id)
                        viewModel?.applyTypographyChange()
                    }
                    .onChange(of: viewModel?.reachedBookEndSignal) { _, signal in
                        guard signal != nil, !appPrivacyLocked else { return }
                        handleBookEndReached()
                    }
                    .onChange(of: viewModel?.currentChapterText) { _, newText in
                        guard let newText, !newText.isEmpty, !appPrivacyLocked else {
                            chapterQualityIssue = nil
                            ChapterBilingualStore.shared.cancelActiveTranslation()
                            return
                        }
                        ReadingEnhancementStore.shared.applyDynamicSceneAmbienceIfNeeded(for: newText)
                        let inspectedText = newText
                        Task.detached(priority: .utility) {
                            let issue = ChapterQualityInspector.inspect(chapterText: inspectedText)
                            await MainActor.run {
                                if viewModel?.currentChapterText == inspectedText {
                                    chapterQualityIssue = issue
                                }
                            }
                        }
                        if ChapterBilingualStore.shared.mode != .off {
                            ChapterBilingualStore.shared.ensureTranslations(for: book.id, chapterText: newText) {
                                viewModel?.applyTypographyChange()
                            }
                        }
                    }
            }
        }
    }

    private var readerCoreCanvas: some View {
        let shouldCaptureHardwareKeys = isReaderVisible
            && !appPrivacyLocked
            && !sheetRouter.hasActiveSheet
            && !isEditingFreeMargins
        return ZStack {
            ReaderPaperBackdropLayer().ignoresSafeArea()
            if let vm = viewModel {
                ReaderHardwareKeyBridgeView(isActive: shouldCaptureHardwareKeys) { key in
                    handleHardwareKey(key, vm: vm)
                }
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                ReaderQuickGestureBridgeView(isActive: shouldCaptureHardwareKeys || PanicScreenStore.shared.isActive) { gesture in
                    handleCustomGesture(gesture, vm: vm)
                }
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                HStack(spacing: 0) {
                    if showSidebarTOC && horizontalSizeClass == .regular {
                        readerLeftTOCSidebar(vm: vm)
                            .frame(width: 316)
                            .transition(.move(edge: .leading).combined(with: .opacity))
                    }

                    ZStack {
                        AnyView(readerMainContent(vm: vm))
                        if !isEditingFreeMargins {
                            AnyView(readerOverlayStack(vm: vm))
                        }
                        if isEditingFreeMargins {
                            AnyView(
                                ReaderFreeMarginEditorOverlay(
                                    initialConfig: vm.activeTypographyConfig.headerFooterStyle,
                                    displayContext: ReaderMarginDisplayContext(
                                        bookTitle: book.title,
                                        chapterTitle: vm.currentChapterTitle,
                                        pageIndex: vm.currentPageIndex,
                                        pageCount: max(1, vm.pageSlices.count),
                                        chapterIndex: vm.currentChapterIndex,
                                        totalChapters: max(1, vm.chapters.count),
                                        chapterProgressText: vm.chapterProgressText,
                                        sessionReadingMinutes: ReaderStatusTicker.shared.snapshot.sessionReadingMinutes,
                                        remainingChapterMinutes: max(1, Int(ceil(Double(max(1, vm.pageSlices.count - vm.currentPageIndex)) * 0.5)))
                                    ),
                                    textColor: settings.effectiveTextColor,
                                    palette: palette,
                                    leftMargin: CGFloat(settings.leftMargin),
                                    rightMargin: CGFloat(settings.rightMargin),
                                    onCommit: { updated in
                                        let targetScheme: ColorScheme = settings.baseIsDark ? .dark : .light
                                        ThemeSubpagePackMutator.mutateEffectiveReaderPack(
                                            themeManager: themeManager,
                                            colorScheme: targetScheme
                                        ) { pack in
                                            pack.headerFooter = updated
                                        }
                                        ThemeSubpagePackMutator.flush(themeManager: themeManager)
                                        withAnimation(AppMotion.snappy) {
                                            isEditingFreeMargins = false
                                        }
                                        vm.applyTypographyChange()
                                        showQuickToast(
                                            updated.layoutMode == .freeCanvas
                                                ? "已保存自由页眉页脚排版（\(updated.freeWidgets.count) 项）"
                                                : "已切回经典六宫格页眉页脚"
                                        )
                                    },
                                    onCancel: {
                                        withAnimation(AppMotion.snappy) {
                                            isEditingFreeMargins = false
                                        }
                                    }
                                )
                                .transition(.opacity)
                            )
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .popover(isPresented: $showSettingsPopover, arrowEdge: .bottom) {
                        ReaderSettingsSheet(
                            bookID: book.id,
                            bookTitle: book.title,
                            onOpenFreeMarginEditor: {
                                showSettingsPopover = false
                                showHUD = false
                                withAnimation(AppMotion.snappy) {
                                    isEditingFreeMargins = true
                                }
                            }
                        ) {
                            vm.applyTypographyChange()
                        }
                        .frame(width: 400, height: 560)
                    }

                    if showSplitCompanionSidebar && horizontalSizeClass == .regular {
                        ReaderSplitCompanionSidebar(
                            book: book,
                            vm: vm,
                            palette: palette,
                            onClose: {
                                withAnimation(AppMotion.snappy) {
                                    showSplitCompanionSidebar = false
                                    settings.readerCompanionSidebarRememberOpen = false
                                }
                            },
                            onJumpToChapter: { targetChapterIdx in
                                Task {
                                    _ = await vm.loadChapter(at: targetChapterIdx, targetCharOffset: 0, jumpToLastPage: false)
                                }
                            },
                            onOpenAICompanion: { query in
                                sheetRouter.present(.aiCompanion(initialQuery: query))
                            },
                            isResizable: true
                        )
                        .frame(width: AdaptiveLayoutMetrics.clampedCompanionSidebarWidth(CGFloat(settings.readerCompanionSidebarWidth)))
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .animation(AppMotion.snappy, value: showSplitCompanionSidebar)
                .animation(AppMotion.snappy, value: showSidebarTOC)
                .onWindowSceneChange { activeWindowScene = $0 }
                .background {
                    readerIPadKeyboardShortcuts(vm: vm)
                }
                .onAppear {
                    if horizontalSizeClass == .regular && settings.readerCompanionSidebarRememberOpen {
                        showSplitCompanionSidebar = true
                    }
                }
                .sheet(isPresented: Binding(
                    get: { showSplitCompanionSidebar && horizontalSizeClass != .regular },
                    set: { if !$0 { showSplitCompanionSidebar = false } }
                )) {
                    ReaderSplitCompanionSidebar(
                        book: book,
                        vm: vm,
                        palette: palette,
                        onClose: { showSplitCompanionSidebar = false },
                        onJumpToChapter: { targetChapterIdx in
                            showSplitCompanionSidebar = false
                            Task {
                                _ = await vm.loadChapter(at: targetChapterIdx, targetCharOffset: 0, jumpToLastPage: false)
                            }
                        }
                    )
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
                }
            }
        }
    }

    private func handleHardwareKey(_ key: ReaderHardwareKey, vm: ReaderViewModel) {
        let action = ReaderKeyBindingStore.shared.action(for: key)
        switch action {
        case .nextPage:
            if settings.effectivePageTurnMode(for: book.id) == .vertical {
                let metrics = verticalScrollMetricsBox.value
                let step = max(240, metrics.containerHeight * 0.78)
                let nextY = min(metrics.maxScrollableY, metrics.contentOffsetY + step)
                if metrics.isNearBottom && vm.hasNextChapter {
                    Task { await vm.goToNextChapter() }
                } else {
                    withAnimation(.easeOut(duration: 0.22)) {
                        verticalScrollPosition.scrollTo(y: nextY)
                    }
                }
            } else {
                Task { await vm.turnPageForward() }
            }
        case .previousPage:
            if settings.effectivePageTurnMode(for: book.id) == .vertical {
                let metrics = verticalScrollMetricsBox.value
                let step = max(240, metrics.containerHeight * 0.78)
                let prevY = max(0, metrics.contentOffsetY - step)
                if metrics.contentOffsetY <= 4 && vm.currentChapterIndex > 0 {
                    Task { await vm.goToPreviousChapter(jumpToLastPage: false) }
                } else {
                    withAnimation(.easeOut(duration: 0.22)) {
                        verticalScrollPosition.scrollTo(y: prevY)
                    }
                }
            } else {
                Task { await vm.turnPageBackward() }
            }
        case .toggleHUD:
            toggleOrDismissHUD()
        case .toggleTTS:
            let listening = ttsPlayer.isActive && ttsPlayer.activeBook?.id == book.id
            if listening {
                showAudioPlayer = true
            } else {
                startTTSForCurrentChapter(vm: vm)
                showAudioPlayer = true
            }
        case .toggleAutoScroll:
            if settings.effectivePageTurnMode(for: book.id) == .vertical {
                if teleprompter.isActive {
                    teleprompter.stop()
                } else {
                    showHUD = false
                    teleprompter.start()
                }
            } else if isAutoPaging {
                stopAutoPaging()
            } else {
                showHUD = false
                startAutoPaging(vm: vm)
            }
        case .openTOC:
            showHUD = false
            sheetRouter.present(.toc)
        case .openSearch:
            showHUD = false
            sheetRouter.present(.inBookSearch)
        case .none:
            break
        }
    }

    @ViewBuilder
    private func readerMainContent(vm: ReaderViewModel) -> some View {
        Group {
            if let audioStream = vm.detectedAudioStream {
                VStack(spacing: 16) {
                    Image(systemName: "headphones.circle.fill")
                        .font(.system(size: 52))
                        .foregroundStyle(palette.accent)
                    Text("已识别为有声书章节")
                        .font(.bookSerif(size: 19, weight: .bold))
                        .foregroundStyle(palette.inkPrimary)
                    Text(vm.currentChapterTitle.isEmpty ? book.title : vm.currentChapterTitle)
                        .font(.subheadline)
                        .foregroundStyle(palette.inkSecondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                    Button {
                        launchDetectedAudioStream(audioStream, vm: vm)
                    } label: {
                        Label("打开有声播放器", systemImage: "play.fill")
                    }
                    .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                }
                .padding(28)
            } else {
                readerContent(vm: vm)
            }
        }
        .overlay {
            if vm.isLoading {
                VStack(spacing: 12) {
                    AppLoadingIndicator(text: "正在载入章节…", useReaderTheme: true)
                    Button("取消加载") {
                        vm.cancelChapterLoading()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                    .padding(.horizontal, 14)
                    .frame(minWidth: 44, minHeight: 32)
                    .background(palette.cardElevated.opacity(0.85), in: Capsule())
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("reader.loading.cancel")
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 18)
                .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .animation(AppMotion.gentle, value: vm.isLoading)
        .overlay {
            if let error = vm.errorMessage {
                VStack(spacing: 12) {
                    Text(error)
                        .font(.subheadline)
                        .foregroundStyle(palette.inkPrimary)
                        .multilineTextAlignment(.center)
                    HStack(spacing: 10) {
                        if !vm.currentChapterText.isEmpty {
                            Button("关闭") {
                                vm.dismissChapterError()
                            }
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.inkSecondary)
                            .padding(.horizontal, 16)
                            .frame(minWidth: 44, minHeight: 40)
                            .background(palette.cardElevated, in: Capsule())
                            .buttonStyle(.plain)
                        } else {
                            Button("返回") {
                                if !book.isInBookshelf {
                                    showPreviewShelfPrompt = true
                                } else {
                                    closeReader()
                                }
                            }
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.inkSecondary)
                            .padding(.horizontal, 16)
                            .frame(minWidth: 44, minHeight: 40)
                            .background(palette.cardElevated, in: Capsule())
                            .buttonStyle(.plain)
                        }
                        if book.isOnlineNovel {
                            Button("智能换源") {
                                sheetRouter.present(.sourceSwitch(autoSwitchBest: true))
                            }
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 14)
                            .frame(minWidth: 44, minHeight: 40)
                            .background(palette.accent.opacity(0.12), in: Capsule())
                            .buttonStyle(.plain)
                        }
                        Button("重试") {
                            Task {
                                await vm.refreshCurrentChapter()
                            }
                        }
                        .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 18)
                .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .padding(.horizontal, 24)
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .animation(AppMotion.gentle, value: vm.errorMessage != nil)
    }

    var readerLifecycleStage: some View {
        AnyView(readerCoreCanvas)
        .onAppear {
            themeManager.activeBookOverrideID = book.id
            themeManager.activeBookGroupOverride = book.shelfGroup
            let effectiveBoundID = themeManager.boundThemePackID(for: book.id)
                ?? themeManager.boundThemePackID(forShelfGroup: book.shelfGroup)
            if let boundID = effectiveBoundID,
               let boundPack = themeManager.allPacks.first(where: { $0.id == boundID }),
               boundPack.readerPaper.linkPaperColors {
                settings.followThemePaperColors = true
            }
            if restoreChapterSyncOnAppear, let vm = viewModel, !appPrivacyLocked, !vm.isPrivacyLocked,
               !vm.pageSlices.isEmpty, vm.detectedAudioStream == nil,
               vm.detectedMangaImages == nil, vm.detectedVideoStream == nil {
                bindTTSChapterSync(vm: vm)
                syncVolumeMonitor(vm: vm)
                onReaderReady?()
            }
        }
        .onDisappear {
            if book.modelContext != nil, !book.isDeleted {
                viewModel?.flushProgressSave(updateLastReadAt: true)
            }
            viewModel?.cancelChapterLoading()
            viewModel?.cancelBatchCache()
            ttsPlayer.clearChapterSyncHandler(owner: chapterSyncOwner)
            restoreChapterSyncOnAppear = true
            if themeManager.activeBookOverrideID == book.id {
                themeManager.activeBookOverrideID = nil
                themeManager.activeBookGroupOverride = nil
            }
            volumeMonitor.stop()
            stopAutoPaging()
            WebDAVAutoSyncCoordinator.shared.scheduleSilentSync(modelContext: modelContext, trigger: "退出阅读器")
        }
        .statusBarHidden(settings.hideStatusBarWhileReading && !showHUD)
        .preferredColorScheme(settings.effectiveIsDark ? .dark : .light)
        .task {
            if viewModel == nil {
                let vm = suppliedViewModel ?? ReaderViewModel(
                    book: book,
                    modelContext: modelContext,
                    settings: settings,
                    apiConfigSnapshot: apiConfig.snapshot,
                    privacyStateProvider: { (ttsPlayer.isPrivacyLocked, ttsPlayer.privacyGeneration) }
                )
                if suppliedViewModel == nil {
                    vm.deferIntraChapterPersistence = true
                }
                viewModel = vm
                vm.setPrivacyLocked(appPrivacyLocked)
                await bootstrapReaderIfNeeded(vm: vm)
            }
        }
        .onChange(of: viewModel?.detectedAudioStream) { _, newStream in
            guard !appPrivacyLocked, !ttsPlayer.isPrivacyLocked else { return }
            if let newStream, let vm = viewModel {
                launchDetectedAudioStream(newStream, vm: vm)
            }
        }
        .onChange(of: viewModel?.detectedMangaImages) { _, imgs in
            guard !appPrivacyLocked, !ttsPlayer.isPrivacyLocked else { return }
            if let imgs, !imgs.isEmpty {
                showMangaReader = true
            }
        }
        .onChange(of: viewModel?.detectedVideoStream) { _, stream in
            guard !appPrivacyLocked, !ttsPlayer.isPrivacyLocked else { return }
            if stream != nil {
                showVideoPlayer = true
            }
        }
            .onChange(of: ttsPlayer.currentParagraphIndex) { oldChunkIdx, newChunkIdx in
                guard let vm = viewModel,
                      ttsPlayer.isActive,
                      !ttsPlayer.isAudioStreamMode,
                      ttsPlayer.activeBook?.id == book.id,
                      ttsPlayer.currentChapterIndex == vm.currentChapterIndex else { return }
                guard settings.effectivePageTurnMode(for: book.id) != .vertical else { return }

                let titleOffset = vm.currentChapterTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0 : 1
                let oldBodyIdx = oldChunkIdx - titleOffset
                let newBodyIdx = newChunkIdx - titleOffset
                let oldPage: Int? = oldBodyIdx < 0 ? 0 : vm.pageIndex(containingParagraph: oldBodyIdx)
                guard let targetPage = (newBodyIdx < 0 ? 0 : vm.pageIndex(containingParagraph: newBodyIdx)) else { return }

                if let oldPage, vm.currentPageIndex != oldPage && vm.currentPageIndex != targetPage {
                    isTTSAutoFollowActive = false
                    return
                }
                if ReaderViewModel.shouldAutoFollowTTSPage(
                    currentPageIndex: vm.currentPageIndex,
                    previousSpokenPageIndex: oldPage,
                    nextSpokenPageIndex: targetPage,
                    isAutoFollowEnabled: isTTSAutoFollowActive
                ) {
                    vm.jumpToPage(targetPage)
                }
            }
    }

    private func bootstrapReaderIfNeeded(vm: ReaderViewModel) async {
        let privacyGeneration = vm.currentPrivacyGeneration()
        guard !appPrivacyLocked, !vm.isPrivacyLocked else {
            deferredInitialBootstrap = true
            return
        }
        deferredInitialBootstrap = false
        await vm.loadInitialChapter()
        guard vm.currentPrivacyGeneration() == privacyGeneration, !Task.isCancelled, !vm.isPrivacyLocked else { return }
        if let localSearchTarget {
            await vm.loadLocalLibraryTarget(localSearchTarget)
            guard vm.currentPrivacyGeneration() == privacyGeneration, !Task.isCancelled, !vm.isPrivacyLocked else { return }
        } else if let targetChapter = jumpToChapterIndex, vm.chapters.indices.contains(targetChapter) {
            await vm.loadChapter(at: targetChapter, targetCharOffset: 0, jumpToLastPage: false)
            guard vm.currentPrivacyGeneration() == privacyGeneration, !Task.isCancelled else { return }
        }
        if let audioStream = vm.detectedAudioStream {
            launchDetectedAudioStream(audioStream, vm: vm)
        } else if let imgs = vm.detectedMangaImages, !imgs.isEmpty {
            showMangaReader = true
        } else if vm.detectedVideoStream != nil {
            showVideoPlayer = true
        } else {
            bindTTSChapterSync(vm: vm)
            syncVolumeMonitor(vm: vm)
        }
        switch initialPresentation {
        case .toc: sheetRouter.present(.toc)
        case .settings: sheetRouter.present(.settings)
        case .search: sheetRouter.present(.inBookSearch)
        case .body, .hud: break
        }
        onReaderReady?()
    }

    @ViewBuilder
    private func readerContent(vm: ReaderViewModel) -> some View {
        let activeTurnMode = settings.effectivePageTurnMode(for: book.id)
        if activeTurnMode == .vertical {
            verticalScrollReader(vm: vm)
        } else {
            ZStack {
                // Safe-area probe (NOT ignoring safe area) supplies the initial safe viewport height before
                // UIKit's first layout pass. Once UIKit reports exact safeAreaInsets-adjusted bounds via
                // `onAvailableViewportSizeChanged`, SwiftUI never overwrites it with zeroed `.ignoresSafeArea()` insets.
                GeometryReader { safeGeo in
                    Color.clear
                        .onAppear {
                            if vm.viewportSize.width <= 40 || vm.viewportSize.height <= 80 {
                                vm.updateViewportSize(safeGeo.size)
                            }
                        }
                }

                GeometryReader { geo in
                    let hasWallpaper = !settings.isEInkHighContrastPaperActive && themeManager
                        .effectiveReaderPack(for: settings.effectiveIsDark ? .dark : .light)
                        .readerPaper.resolvedBackgroundImageFilename(isDark: settings.effectiveIsDark) != nil
                    let bgFill: Color = hasWallpaper ? .clear : settings.effectiveBackgroundColor

                    Group {
                        if activeTurnMode.usesCustomInteractiveContainer {
                            InteractiveReaderPageRepresentable(
                                pageTurnMode: activeTurnMode,
                                bookTitle: book.title,
                                chapterTitle: vm.currentChapterTitle,
                                chapterProgressText: vm.chapterProgressText,
                                chapterIndex: vm.currentChapterIndex,
                                totalChapters: max(1, vm.chapters.count),
                                fullAttributedText: vm.fullAttributedText,
                                slices: vm.pageSlices,
                                currentPageIndex: vm.currentPageIndex,
                                config: vm.activeTypographyConfig,
                                renderToken: vm.renderToken,
                                hasPreviousChapter: vm.hasPreviousChapter,
                                hasNextChapter: vm.hasNextChapter,
                                previousChapterLastPage: vm.previousChapterLastPage,
                                nextChapterFirstPage: vm.nextChapterFirstPage,
                                isLoadingChapter: vm.isLoading,
                                tapPagingLayout: settings.tapPagingLayout,
                                tapZones: settings.effectiveTapZones,
                                pageTurnTuning: settings.pageTurnTuning,
                                reverseHorizontalPaging: settings.verticalWritingEnabled && !settings.verticalWritingStandardTapDirection,
                                highlightedParagraphIndex: selectedParagraph?.index,
                                paragraphHighlights: vm.paragraphHighlights,
                                ttsSpokenParagraphIndex: activeTTSSpokenParagraphIndex(for: vm),
                                pencilDirectHighlightEnabled: settings.pencilDirectHighlightEnabled,
                                onPageChanged: { index in
                                    if selectedParagraph != nil { selectedParagraph = nil }
                                    PaperFoleyEngine.shared.playPageTurnFeedback(store: ReadingEnhancementStore.shared)
                                    vm.handlePageChanged(to: index)
                                },
                                onRequestNextChapter: {
                                    selectedParagraph = nil
                                    Task { await vm.goToNextChapter() }
                                },
                                onRequestPreviousChapter: {
                                    selectedParagraph = nil
                                    Task { await vm.goToPreviousChapter(jumpToLastPage: true) }
                                },
                                onReachBookEnd: {
                                    selectedParagraph = nil
                                    vm.notifyReachedBookEnd()
                                },
                                onToggleHUD: {
                                    toggleOrDismissHUD()
                                },
                                onSelectCommentAnchor: { anchorID in
                                    selectedParagraph = nil
                                    if let anchor = vm.chapterComments.anchor(withID: anchorID) {
                                        sheetRouter.present(.comments(vm.commentSelection(for: anchor)))
                                    }
                                },
                                onLongPressParagraph: { paraIdx in
                                    let paras = vm.cleanedParagraphs
                                    guard paras.indices.contains(paraIdx) else { return }
                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                        showHUD = false
                                        sheetRouter.dismissSettingsIfNeeded()
                                        selectedParagraph = SelectedParagraph(index: paraIdx, text: paras[paraIdx])
                                    }
                                },
                                onAvailableViewportSizeChanged: { availableSize in
                                    vm.updateViewportSize(availableSize)
                                },
                                onRenderedPageOverflow: { availableSize in
                                    vm.handleRenderedPageOverflow(availableSize: availableSize)
                                },
                                onToggleBookmark: {
                                    vm.toggleBookmark()
                                },
                                onToggleTheme: {
                                    toggleThemeFromTapZone()
                                },
                                onShowAICompanion: {
                                    showHUD = false
                                    sheetRouter.present(.aiCompanion(initialQuery: ""))
                                },
                                onPencilBarrelAction: {
                                    settings.pencilDirectHighlightEnabled.toggle()
                                    showQuickToast(
                                        settings.pencilDirectHighlightEnabled
                                            ? "Apple Pencil：已切换为直接划线批注"
                                            : "Apple Pencil：已切换为普通翻页"
                                    )
                                },
                                onChangeBrightness: { delta in
                                    let current = Double(activeScreen?.brightness ?? 0.5)
                                    setBrightness(current + delta)
                                },
                                onSelectText: { text, pageText, range in
                                    withAnimation(.easeInOut(duration: 0.16)) {
                                        selectedParagraph = nil
                                        showHUD = false
                                        selectedText = SelectedText(text: text, pageText: pageText, range: range)
                                    }
                                },
                                hasActiveTextSelection: selectedText != nil,
                                isHUDVisible: showHUD
                            )
                        } else {
                            ReaderPageViewControllerRepresentable(
                                transitionStyle: activeTurnMode == .curl ? .pageCurl : .scroll,
                                bookTitle: book.title,
                                chapterTitle: vm.currentChapterTitle,
                                chapterProgressText: vm.chapterProgressText,
                                chapterIndex: vm.currentChapterIndex,
                                totalChapters: max(1, vm.chapters.count),
                                fullAttributedText: vm.fullAttributedText,
                                slices: vm.pageSlices,
                                currentPageIndex: vm.currentPageIndex,
                                config: vm.activeTypographyConfig,
                                renderToken: vm.renderToken,
                                hasPreviousChapter: vm.hasPreviousChapter,
                                hasNextChapter: vm.hasNextChapter,
                                previousChapterLastPage: vm.previousChapterLastPage,
                                nextChapterFirstPage: vm.nextChapterFirstPage,
                                isLoadingChapter: vm.isLoading,
                                tapPagingLayout: settings.tapPagingLayout,
                                tapZones: settings.effectiveTapZones,
                                highlightedParagraphIndex: selectedParagraph?.index,
                                paragraphHighlights: vm.paragraphHighlights,
                                ttsSpokenParagraphIndex: activeTTSSpokenParagraphIndex(for: vm),
                                pencilDirectHighlightEnabled: settings.pencilDirectHighlightEnabled,
                                onPageChanged: { index in
                                    if selectedParagraph != nil { selectedParagraph = nil }
                                    PaperFoleyEngine.shared.playPageTurnFeedback(store: ReadingEnhancementStore.shared)
                                    vm.handlePageChanged(to: index)
                                },
                                onRequestNextChapter: {
                                    selectedParagraph = nil
                                    Task { await vm.goToNextChapter() }
                                },
                                onRequestPreviousChapter: {
                                    selectedParagraph = nil
                                    Task { await vm.goToPreviousChapter(jumpToLastPage: true) }
                                },
                                onReachBookEnd: {
                                    selectedParagraph = nil
                                    vm.notifyReachedBookEnd()
                                },
                                onToggleHUD: {
                                    toggleOrDismissHUD()
                                },
                                onSelectCommentAnchor: { anchorID in
                                    selectedParagraph = nil
                                    if let anchor = vm.chapterComments.anchor(withID: anchorID) {
                                        sheetRouter.present(.comments(vm.commentSelection(for: anchor)))
                                    }
                                },
                                onLongPressParagraph: { paraIdx in
                                    let paras = vm.cleanedParagraphs
                                    guard paras.indices.contains(paraIdx) else { return }
                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                        showHUD = false
                                        sheetRouter.dismissSettingsIfNeeded()
                                        selectedParagraph = SelectedParagraph(index: paraIdx, text: paras[paraIdx])
                                    }
                                },
                                onAvailableViewportSizeChanged: { availableSize in
                                    vm.updateViewportSize(availableSize)
                                },
                                onRenderedPageOverflow: { availableSize in
                                    vm.handleRenderedPageOverflow(availableSize: availableSize)
                                },
                                onToggleBookmark: {
                                    vm.toggleBookmark()
                                },
                                onToggleTheme: {
                                    toggleThemeFromTapZone()
                                },
                                onShowAICompanion: {
                                    showHUD = false
                                    sheetRouter.present(.aiCompanion(initialQuery: ""))
                                },
                                onPencilBarrelAction: {
                                    settings.pencilDirectHighlightEnabled.toggle()
                                    showQuickToast(
                                        settings.pencilDirectHighlightEnabled
                                            ? "Apple Pencil：已切换为直接划线批注"
                                            : "Apple Pencil：已切换为普通翻页"
                                    )
                                },
                                onChangeBrightness: { delta in
                                    let current = Double(activeScreen?.brightness ?? 0.5)
                                    setBrightness(current + delta)
                                },
                                onSelectText: { text, pageText, range in
                                    withAnimation(.easeInOut(duration: 0.16)) {
                                        selectedParagraph = nil
                                        showHUD = false
                                        selectedText = SelectedText(text: text, pageText: pageText, range: range)
                                    }
                                },
                                hasActiveTextSelection: selectedText != nil,
                                isHUDVisible: showHUD
                            )
                        }
                    }
                    .frame(width: ceil(geo.size.width), height: ceil(geo.size.height))
                    .background(bgFill)
                    .clipped()
                    .id(activeTurnMode.usesCustomInteractiveContainer
                        ? "customInteractive"
                        : "\(activeTurnMode.rawValue)-\(hasWallpaper ? "wp" : "solid")")
                }
                .ignoresSafeArea()
            }
        }
    }

    /// Isolated static backdrop view that does not observe `ReaderViewModel`, preventing SwiftUI
    /// from re-evaluating wallpaper/texture/artwork views on every page turn.
    private struct ReaderPaperBackdropLayer: View {
        @Environment(\.colorScheme) private var colorScheme
        @Environment(ReaderSettingsStore.self) private var settings
        @Environment(ThemeManager.self) private var themeManager
        @State private var loadedImage: UIImage?
        @State private var loadedKey: String = ""

        var body: some View {
            let isDark = settings.effectiveIsDark
            let eInkPaper = settings.isEInkHighContrastPaperActive
            let pack = themeManager.effectiveReaderPack(for: isDark ? .dark : .light)
            let bgFilename = eInkPaper ? nil : pack.readerPaper.resolvedBackgroundImageFilename(isDark: isDark)
            let blurRadius = pack.readerPaper.backgroundBlur
            let taskKey = "\(bgFilename ?? "")_b\(Int(blurRadius.rounded()))"
            let displayImage: UIImage? = {
                guard let bgFilename, !bgFilename.isEmpty else { return nil }
                if loadedKey == taskKey, let loadedImage { return loadedImage }
                return ThemeAssetStore.shared.cachedBlurredImage(named: bgFilename, radius: blurRadius)
            }()
            ZStack {
                settings.effectiveBackgroundColor
                if let img = displayImage {
                    let fitMode = settings.landscapeWallpaperFitMode
                    GeometryReader { geo in
                        if pack.readerPaper.backgroundTileMode {
                            Image(uiImage: img)
                                .resizable(resizingMode: .tile)
                                .frame(width: geo.size.width, height: geo.size.height)
                                .clipped()
                        } else if AdaptiveLayoutMetrics.shouldUseAmbientLandscapeExtend(
                            imageSize: img.size,
                            viewportSize: geo.size,
                            mode: fitMode
                        ) {
                            ZStack {
                                Image(uiImage: img)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: geo.size.width, height: geo.size.height)
                                    .blur(radius: 26)
                                    .opacity(0.76)
                                    .clipped()
                                Image(uiImage: img)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: geo.size.width, height: geo.size.height)
                            }
                            .clipped()
                        } else {
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFill()
                                .frame(
                                    width: geo.size.width,
                                    height: geo.size.height,
                                    alignment: fitMode == .topAnchored ? .top : .center
                                )
                                .clipped()
                        }
                    }
                    .transition(.opacity)
                    settings.effectiveBackgroundColor.opacity(min(max(pack.readerPaper.backgroundOverlayOpacity, 0.15), 0.92))
                }
            }
            .animation(AppMotion.gentle, value: settings.effectiveBackgroundColor)
            .animation(AppMotion.gentle, value: loadedKey)
            .task(id: taskKey) {
                guard let bgFilename, !bgFilename.isEmpty else {
                    withAnimation(AppMotion.gentle) {
                        loadedKey = taskKey
                        loadedImage = nil
                    }
                    return
                }
                if let hit = ThemeAssetStore.shared.cachedBlurredImage(named: bgFilename, radius: blurRadius) {
                    withAnimation(AppMotion.gentle) {
                        loadedKey = taskKey
                        loadedImage = hit
                    }
                    return
                }
                let img = await ThemeAssetImagePipeline.shared.blurredBackdrop(
                    named: bgFilename,
                    radius: blurRadius,
                    from: ThemeAssetStore.shared
                )
                if !Task.isCancelled {
                    withAnimation(AppMotion.gentle) {
                        loadedKey = taskKey
                        loadedImage = img
                    }
                }
            }
        }
    }
}
