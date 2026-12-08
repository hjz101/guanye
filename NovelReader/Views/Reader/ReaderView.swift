import SwiftData
import SwiftUI

struct ReaderView: View {
    enum InitialPresentation {
        case body, hud, toc, settings, search
    }

    private struct SelectedParagraph: Equatable, Identifiable {
        let index: Int
        let text: String
        var id: Int { index }
    }

    /// A word/phrase selected by double-tap in the CoreText page, with its page-relative range.
    private struct SelectedText: Equatable, Identifiable {
        let text: String
        let pageText: String
        let range: ReaderTextSelection
        var id: String { "\(range.start)-\(range.end)-\(text)" }
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appPrivacyLocked) private var appPrivacyLocked
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(CustomAPIConfigStore.self) private var apiConfig
    @Environment(ThemeManager.self) private var themeManager
    @Environment(TTSPlayer.self) private var ttsPlayer

    let book: Book
    private let initialPresentation: InitialPresentation
    private let suppliedViewModel: ReaderViewModel?
    private let onReaderReady: (@MainActor () -> Void)?
    /// Chapter index to open instead of the saved reading position (used by local library search).
    private let jumpToChapterIndex: Int?

    @State private var viewModel: ReaderViewModel?
    @State private var volumeMonitor = VolumeKeyMonitor()
    @State private var chapterSyncOwner = UUID()
    @State private var restoreChapterSyncOnAppear = false
    @State private var showHUD = false
    @State private var showTOC = false
    @State private var showSettings = false
    @State private var showSourceSwitch = false
    @State private var showInBookSearch = false
    @State private var showAudioPlayer = false
    @State private var showMangaReader = false
    @State private var showVideoPlayer = false
    @State private var showAICompanion = false
    @State private var showIllustrationGallery = false
    @State private var illustrationURLs: [URL] = []
    @State private var showHighlightRules = false
    @State private var aiCompanionInitialQuery: String = ""
    @State private var activeCommentSelection: ReaderViewModel.CommentSelection?
    @State private var selectedParagraph: SelectedParagraph? = nil
    @State private var selectedText: SelectedText? = nil
    @State private var dictionaryTerm: String? = nil
    @State private var quoteCardParagraph: SelectedParagraph? = nil
    @State private var quickToast: String? = nil
    @State private var toastTask: Task<Void, Never>? = nil

    @State private var isAutoPaging = false
    @State private var autoPageTask: Task<Void, Never>?
    @State private var brightnessHUDValue: CGFloat? = nil
    @State private var dragStartBrightness: CGFloat? = nil
    @State private var brightnessHideTask: Task<Void, Never>?
    @State private var readingRecorder = ReadingIntervalRecorder()
    @State private var isReaderVisible = false

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    init(
        book: Book,
        initialPresentation: InitialPresentation = .body,
        viewModel: ReaderViewModel? = nil,
        onReaderReady: (@MainActor () -> Void)? = nil,
        jumpToChapterIndex: Int? = nil
    ) {
        precondition(viewModel == nil || viewModel?.book.id == book.id)
        self.book = book
        self.initialPresentation = initialPresentation
        self.suppliedViewModel = viewModel
        self.onReaderReady = onReaderReady
        self.jumpToChapterIndex = jumpToChapterIndex
        _showHUD = State(initialValue: initialPresentation == .hud)
    }

    var body: some View {
        Group {
            if book.sourceType == .localPDF {
                // PDF has its own PDFKit-based reader; the CoreText pipeline has no text to paginate.
                PDFReaderView(book: book, initialPageIndex: jumpToChapterIndex)
            } else {
                readerRootStage
            }
        }
            .onAppear {
                isReaderVisible = true
                RecentBookBridge.remember(book.id)
                updateReadingSession()
                UIApplication.shared.isIdleTimerDisabled = settings.keepScreenAwake && !appPrivacyLocked
            }
            .onChange(of: shouldTrackReading) { _, _ in
                updateReadingSession()
            }
            .onChange(of: settings.keepScreenAwake) { _, awake in
                UIApplication.shared.isIdleTimerDisabled = awake && !appPrivacyLocked
            }
            .onChange(of: appPrivacyLocked) { _, locked in
                viewModel?.setPrivacyLocked(locked)
                UIApplication.shared.isIdleTimerDisabled = settings.keepScreenAwake && !locked
                if locked {
                    volumeMonitor.stop()
                    stopAutoPaging()
                }
            }
            .onChange(of: settings.volumeKeyPagingEnabled) { _, _ in
                if let vm = viewModel { syncVolumeMonitor(vm: vm) }
            }
            .onChange(of: settings.typographyConfig(forBookTitle: book.title)) { _, _ in
                viewModel?.applyTypographyChange()
            }
            .onChange(of: settings.readerPalette.accent) { _, _ in
                viewModel?.applyTypographyChange()
            }
    }

    private var readerCoreCanvas: some View {
        ZStack {
            ReaderPaperBackdropLayer().ignoresSafeArea()
            if let vm = viewModel {
                readerMainContent(vm: vm)
                readerOverlayStack(vm: vm)
            }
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
                ProgressView()
                    .padding(18)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
        .overlay {
            if let error = vm.errorMessage {
                VStack(spacing: 12) {
                    Text(error)
                        .font(.subheadline)
                        .foregroundStyle(settings.effectiveTextColor)
                        .multilineTextAlignment(.center)
                    Button("重试") {
                        Task {
                            if vm.chapters.isEmpty {
                                await vm.loadInitialChapter()
                            } else {
                                await vm.loadChapter(at: vm.currentChapterIndex)
                            }
                        }
                    }
                    .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                }
                .padding(24)
            }
        }
    }

    @ViewBuilder
    private func readerOverlayStack(vm: ReaderViewModel) -> some View {
        Group {

                if (showSettings && !showHUD) || selectedParagraph != nil || selectedText != nil {
                    Color.clear
                        .contentShape(Rectangle())
                        .ignoresSafeArea()
                        .onTapGesture {
                            dismissAllReaderOverlays()
                        }
                }

                if let selected = selectedText {
                    textSelectionDock(selection: selected)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if let para = selectedParagraph {
                    paragraphActionDock(para: para, vm: vm)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if showHUD {
                    hudOverlay(vm: vm)
                        .transition(.opacity.combined(with: .scale(scale: 0.985)))
                } else if ttsPlayer.isActive {
                    VStack {
                        Spacer()
                        TTSMiniPlayerBar(
                            player: ttsPlayer,
                            onExpand: {
                                showAudioPlayer = true
                            },
                            onClose: {
                                ttsPlayer.stop()
                                syncVolumeMonitor(vm: vm)
                            }
                        )
                        .padding(.horizontal, 14)
                        .padding(.bottom, 12)
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if isAutoPaging {
                    VStack {
                        Spacer()
                        HStack(spacing: 12) {
                            Image(systemName: "play.circle.fill")
                                .foregroundStyle(palette.accent)
                            Text("自动翻页 · 每 \(Int(settings.autoPageIntervalSeconds)) 秒")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(palette.inkPrimary)
                            Button("暂停") {
                                stopAutoPaging()
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: 0.6))
                        .shadow(color: palette.shelfShadow, radius: 10, y: 4)
                        .padding(.bottom, 22)
                    }
                    .transition(.opacity)
                }

                // Left-edge vertical brightness gesture strip
                if settings.brightnessGestureEnabled && !showHUD && !showSettings {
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

                // Quick action toast pill (e.g. Copy / Purify feedback)
                if let toast = quickToast {
                    VStack {
                        Text(toast)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: 0.7))
                            .shadow(color: palette.shelfShadow, radius: 10, y: 4)
                            .padding(.top, 56)
                        Spacer()
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity)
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
                        .background(.ultraThinMaterial, in: Capsule())
                        .shadow(color: palette.shelfShadow.opacity(0.14), radius: 10, y: 4)
                        .padding(.top, 56)
                        Spacer()
                    }
                    .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
    }

    private var readerLifecycleStage: some View {
        readerCoreCanvas
        .onAppear {
            themeManager.activeBookOverrideID = book.id
            if let boundID = themeManager.boundThemePackID(for: book.id),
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
            isReaderVisible = false
            viewModel?.flushProgressSave(updateLastReadAt: true)
            ttsPlayer.clearChapterSyncHandler(owner: chapterSyncOwner)
            restoreChapterSyncOnAppear = true
            if themeManager.activeBookOverrideID == book.id {
                themeManager.activeBookOverrideID = nil
            }
            recordReadingSession()
            UIApplication.shared.isIdleTimerDisabled = false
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
                let privacyGeneration = vm.currentPrivacyGeneration()
                guard !vm.isPrivacyLocked else { return }
                await vm.loadInitialChapter()
                guard vm.currentPrivacyGeneration() == privacyGeneration, !Task.isCancelled, !vm.isPrivacyLocked else { return }
                if let targetChapter = jumpToChapterIndex, vm.chapters.indices.contains(targetChapter) {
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
                case .toc: showTOC = true
                case .settings: showSettings = true
                case .search: showInBookSearch = true
                case .body, .hud: break
                }
                onReaderReady?()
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
        .onChange(of: ttsPlayer.currentParagraphIndex) { _, newChunkIdx in
            guard let vm = viewModel,
                  ttsPlayer.isActive,
                  !ttsPlayer.isAudioStreamMode,
                  ttsPlayer.activeBook?.id == book.id,
                  ttsPlayer.currentChapterIndex == vm.currentChapterIndex else { return }
            let bodyIdx = newChunkIdx - (vm.currentChapterTitle.isEmpty ? 0 : 1)
            if settings.pageTurnMode != .vertical,
               let targetPage = vm.pageIndex(containingParagraph: bodyIdx),
               targetPage != vm.currentPageIndex {
                vm.jumpToPage(targetPage)
            }
        }
    }

    private var readerRootStage: some View {
        readerMediaCoversStage
        .sheet(isPresented: $showTOC) {
            if let vm = viewModel {
                ReaderTOCView(
                    chapters: vm.chapters,
                    currentChapterIndex: vm.currentChapterIndex,
                    isRefreshing: vm.isRefreshingTOC,
                    refreshMessage: vm.tocRefreshMessage,
                    onRefreshTOC: {
                        Task { await vm.refreshTOC() }
                    }
                ) { targetIndex in
                    showTOC = false
                    showHUD = false
                    Task { await vm.loadChapter(at: targetIndex, targetCharOffset: 0, jumpToLastPage: false) }
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
            }
        }
        .sheet(isPresented: $showSourceSwitch) {
            if let vm = viewModel {
                SourceSwitchSheet(
                    book: book,
                    currentChapterTitle: vm.currentChapterTitle
                ) {
                    Task { await vm.reloadAfterSourceSwitch() }
                }
            }
        }
        .sheet(isPresented: $showInBookSearch) {
            if let vm = viewModel {
                InBookSearchSheet(book: book, chapters: vm.chapters) { match in
                    showHUD = false
                    Task { await vm.loadSearchMatch(match) }
                }
            }
        }
        .sheet(isPresented: $showSettings) {
            ReaderSettingsSheet(
                bookID: book.id,
                bookTitle: book.title,
                isAutoPaging: isAutoPaging,
                onToggleAutoPaging: {
                    showSettings = false
                    if isAutoPaging {
                        stopAutoPaging()
                    } else if let vm = viewModel {
                        startAutoPaging(vm: vm)
                    }
                },
                onOpenInBookSearch: {
                    showSettings = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        showInBookSearch = true
                    }
                },
                canBatchCache: book.sourceType == .customAPI || book.sourceType == .legadoSource,
                isBatchCaching: viewModel?.isBatchCaching ?? false,
                batchCacheCompleted: viewModel?.batchCacheCompleted ?? 0,
                batchCacheTotal: viewModel?.batchCacheTotal ?? 0,
                onBatchCache: { limit in viewModel?.startBatchCache(limit: limit) },
                onCancelBatchCache: { viewModel?.cancelBatchCache() }
            ) {
                viewModel?.applyTypographyChange()
            }
            .presentationDetents([.height(424), .large])
            .presentationBackgroundInteraction(.enabled(upThrough: .height(424)))
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(28)
        }
        .sheet(item: $activeCommentSelection) { selection in
            if let vm = viewModel {
                ChapterCommentsSheet(
                    chapterTitle: vm.currentChapterTitle,
                    anchorID: selection.anchor.id,
                    chapterGodHighlights: vm.chapterGodHighlights,
                    localNotes: vm.localNotes(for: selection.anchor.paragraphIndex).map {
                        ChapterCommentsSheet.LocalNoteRow(
                            id: $0.id,
                            content: $0.content,
                            paragraphExcerpt: $0.paragraphExcerpt,
                            createdAt: $0.createdAt
                        )
                    },
                    onAddLocalNote: { content in
                        vm.submitLocalNote(content, for: selection)
                    },
                    onDeleteLocalNote: { noteID in
                        guard vm.commentAnchor(for: selection) != nil else { return }
                        guard let note = vm.currentChapterLocalNotes.first(where: { $0.id == noteID }) else { return }
                        vm.deleteLocalNote(note)
                    },
                    commentAnchorProvider: { _ in
                        vm.commentAnchor(for: selection)
                    }
                )
            }
        }
    }

    @ViewBuilder
    private var readerMediaCoversStage: some View {
        readerLifecycleStage
        .sheet(item: $quoteCardParagraph) { para in
            QuoteCardSheet(
                excerpt: para.text,
                noteText: viewModel?.localNotes(for: para.index).first(where: { !$0.content.isEmpty })?.content ?? "",
                bookTitle: book.title,
                author: book.author,
                chapterTitle: viewModel?.currentChapterTitle ?? ""
            )
        }
        .sheet(isPresented: $showIllustrationGallery) {
            EPUBIllustrationGallery(urls: illustrationURLs, chapterTitle: viewModel?.currentChapterTitle ?? "")
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showAICompanion) {
            if let vm = viewModel {
                AIReadingCompanionSheet(
                    book: book,
                    currentChapterIndex: vm.currentChapterIndex,
                    currentChapterTitle: vm.currentChapterTitle,
                    currentChapterText: vm.aiReadContextText,
                    initialQuery: aiCompanionInitialQuery
                )
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
        }
        .sheet(isPresented: $showHighlightRules, onDismiss: {
            viewModel?.applyTypographyChange()
        }) {
            HighlightRulesView(currentBookTitle: book.title, isSheet: true)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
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
    }

    @ViewBuilder
    private func readerContent(vm: ReaderViewModel) -> some View {
        if settings.pageTurnMode == .vertical {
            verticalScrollReader(vm: vm)
        } else {
            ZStack {
                // Safe-area probe (not ignoring safe area) supplies the initial pagination height immediately.
                GeometryReader { safeGeo in
                    Color.clear
                        .onAppear {
                            vm.updateViewportSize(safeGeo.size)
                        }
                        .onChange(of: safeGeo.size) { _, newSize in
                            vm.updateViewportSize(newSize)
                        }
                }

                GeometryReader { geo in
                    let hasWallpaper = themeManager
                        .effectivePack(for: settings.effectiveIsDark ? .dark : .light)
                        .readerPaper.resolvedBackgroundImageFilename(isDark: settings.effectiveIsDark) != nil
                    let bgFill: Color = hasWallpaper ? .clear : settings.effectiveBackgroundColor

                    Group {
                        if settings.pageTurnMode.usesCustomInteractiveContainer {
                            InteractiveReaderPageRepresentable(
                                pageTurnMode: settings.pageTurnMode,
                                bookTitle: book.title,
                                chapterTitle: vm.currentChapterTitle,
                                chapterProgressText: vm.chapterProgressText,
                                fullAttributedText: vm.fullAttributedText,
                                slices: vm.pageSlices,
                                currentPageIndex: vm.currentPageIndex,
                                config: vm.activeTypographyConfig,
                                renderToken: vm.renderToken,
                                hasPreviousChapter: vm.hasPreviousChapter,
                                hasNextChapter: vm.hasNextChapter,
                                previousChapterLastPage: vm.previousChapterLastPage,
                                nextChapterFirstPage: vm.nextChapterFirstPage,
                                tapPagingLayout: settings.tapPagingLayout,
                                tapZones: settings.tapZones,
                                highlightedParagraphIndex: selectedParagraph?.index,
                                paragraphHighlights: vm.paragraphHighlights,
                                ttsSpokenParagraphIndex: activeTTSSpokenParagraphIndex(for: vm),
                                onPageChanged: { index in
                                    if selectedParagraph != nil { selectedParagraph = nil }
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
                                onToggleHUD: {
                                    toggleOrDismissHUD()
                                },
                                onSelectCommentAnchor: { anchorID in
                                    selectedParagraph = nil
                                    if let anchor = vm.chapterComments.anchor(withID: anchorID) {
                                        activeCommentSelection = vm.commentSelection(for: anchor)
                                    }
                                },
                                onLongPressParagraph: { paraIdx in
                                    let paras = vm.cleanedParagraphs
                                    guard paras.indices.contains(paraIdx) else { return }
                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                        showHUD = false
                                        showSettings = false
                                        selectedParagraph = SelectedParagraph(index: paraIdx, text: paras[paraIdx])
                                    }
                                },
                                onAvailableViewportSizeChanged: { availableSize in
                                    vm.updateViewportSize(availableSize)
                                },
                                onToggleBookmark: {
                                    vm.toggleBookmark()
                                },
                                onToggleTheme: {
                                    toggleThemeFromTapZone()
                                },
                                onShowAICompanion: {
                                    aiCompanionInitialQuery = ""
                                    showHUD = false
                                    showAICompanion = true
                                },
                                onChangeBrightness: { delta in
                                    setBrightness(Double(UIScreen.main.brightness) + delta)
                                },
                                onSelectText: { text, pageText, range in
                                    withAnimation(.easeInOut(duration: 0.16)) {
                                        selectedParagraph = nil
                                        showHUD = false
                                        selectedText = SelectedText(text: text, pageText: pageText, range: range)
                                    }
                                },
                                hasActiveTextSelection: selectedText != nil,
                            )
                        } else {
                            ReaderPageViewControllerRepresentable(
                                transitionStyle: settings.pageTurnMode == .curl ? .pageCurl : .scroll,
                                bookTitle: book.title,
                                chapterTitle: vm.currentChapterTitle,
                                chapterProgressText: vm.chapterProgressText,
                                fullAttributedText: vm.fullAttributedText,
                                slices: vm.pageSlices,
                                currentPageIndex: vm.currentPageIndex,
                                config: vm.activeTypographyConfig,
                                renderToken: vm.renderToken,
                                hasPreviousChapter: vm.hasPreviousChapter,
                                hasNextChapter: vm.hasNextChapter,
                                previousChapterLastPage: vm.previousChapterLastPage,
                                nextChapterFirstPage: vm.nextChapterFirstPage,
                                tapPagingLayout: settings.tapPagingLayout,
                                tapZones: settings.tapZones,
                                highlightedParagraphIndex: selectedParagraph?.index,
                                paragraphHighlights: vm.paragraphHighlights,
                                ttsSpokenParagraphIndex: activeTTSSpokenParagraphIndex(for: vm),
                                onPageChanged: { index in
                                    if selectedParagraph != nil { selectedParagraph = nil }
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
                                onToggleHUD: {
                                    toggleOrDismissHUD()
                                },
                                onSelectCommentAnchor: { anchorID in
                                    selectedParagraph = nil
                                    if let anchor = vm.chapterComments.anchor(withID: anchorID) {
                                        activeCommentSelection = vm.commentSelection(for: anchor)
                                    }
                                },
                                onLongPressParagraph: { paraIdx in
                                    let paras = vm.cleanedParagraphs
                                    guard paras.indices.contains(paraIdx) else { return }
                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                        showHUD = false
                                        showSettings = false
                                        selectedParagraph = SelectedParagraph(index: paraIdx, text: paras[paraIdx])
                                    }
                                },
                                onAvailableViewportSizeChanged: { availableSize in
                                    vm.updateViewportSize(availableSize)
                                },
                                onToggleBookmark: {
                                    vm.toggleBookmark()
                                },
                                onToggleTheme: {
                                    toggleThemeFromTapZone()
                                },
                                onShowAICompanion: {
                                    aiCompanionInitialQuery = ""
                                    showHUD = false
                                    showAICompanion = true
                                },
                                onChangeBrightness: { delta in
                                    setBrightness(Double(UIScreen.main.brightness) + delta)
                                },
                                onSelectText: { text, pageText, range in
                                    withAnimation(.easeInOut(duration: 0.16)) {
                                        selectedParagraph = nil
                                        showHUD = false
                                        selectedText = SelectedText(text: text, pageText: pageText, range: range)
                                    }
                                },
                                hasActiveTextSelection: selectedText != nil,
                            )
                        }
                    }
                    .frame(width: ceil(geo.size.width), height: ceil(geo.size.height))
                    .background(bgFill)
                    .clipped()
                    .id(settings.pageTurnMode.usesCustomInteractiveContainer ? "customInteractive" : settings.pageTurnMode.rawValue)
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

        var body: some View {
            let isDark = settings.effectiveIsDark
            let pack = themeManager.effectivePack(for: isDark ? .dark : .light)
            let bgFilename = pack.readerPaper.resolvedBackgroundImageFilename(isDark: isDark)
            let palette = themeManager.resolvedPalette(colorScheme: colorScheme)
            ZStack {
                settings.effectiveBackgroundColor
                if let img = ThemeAssetStore.shared.blurredImage(named: bgFilename, radius: pack.readerPaper.backgroundBlur) {
                    GeometryReader { geo in
                        if pack.readerPaper.backgroundTileMode {
                            Image(uiImage: img)
                                .resizable(resizingMode: .tile)
                                .frame(width: geo.size.width, height: geo.size.height)
                                .clipped()
                        } else {
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFill()
                                .frame(width: geo.size.width, height: geo.size.height)
                                .clipped()
                        }
                    }
                    settings.effectiveBackgroundColor.opacity(min(max(pack.readerPaper.backgroundOverlayOpacity, 0.15), 0.92))
                }
                if pack.readerPaper.texture != .none {
                    ProceduralPaperTextureView(
                        texture: pack.readerPaper.texture,
                        intensity: pack.readerPaper.textureIntensity,
                        isDark: isDark
                    )
                }
                if pack.readerPaper.backdropArtwork != .none {
                    ReaderBackdropArtworkView(
                        artwork: pack.readerPaper.backdropArtwork,
                        accentColor: palette.accent,
                        inkColor: settings.effectiveTextColor,
                        isDark: isDark
                    )
                }
            }
        }
    }

    private func verticalScrollReader(vm: ReaderViewModel) -> some View {
        let cfg = settings.typographyConfig(forBookTitle: book.title)
        let titleStyle = cfg.chapterTitleStyle
        let cStyle = cfg.commentStyle
        let bodyFont = Font(cfg.resolvedUIFont(size: cfg.fontSize, weight: .regular))
        let titleWeight: UIFont.Weight = titleStyle.isBold ? .semibold : .regular
        let titleUIFont: UIFont = titleStyle.fontFamily?.uiFont(size: cfg.fontSize + CGFloat(titleStyle.sizeDelta), weight: titleWeight)
            ?? cfg.resolvedUIFont(size: cfg.fontSize + CGFloat(titleStyle.sizeDelta), weight: titleWeight)
        let titleFont = Font(titleUIFont)
        let defaultAccent = palette.accent
        let bubbleAlpha = min(max(cStyle.bubbleOpacity, 0.35), 1.0)
        let accentColor = (cStyle.bubbleTextHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) } ?? defaultAccent)
            .opacity(bubbleAlpha)
        let titleColor = titleStyle.colorHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) } ?? settings.effectiveTextColor
        let ttsAccent = cfg.ttsHighlightHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) } ?? defaultAccent
        let bubbleFill = (cStyle.bubbleFillHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) } ?? accentColor.opacity(0.12))
            .opacity(bubbleAlpha)
        let bubbleBorder = (cStyle.bubbleBorderHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) } ?? accentColor.opacity(0.55))
            .opacity(bubbleAlpha)
        let paraAnchors = settings.showInlineComments ? vm.chapterComments.paragraphAnchorsByIndex : [:]
        let godAnchors = settings.showInlineComments ? vm.chapterComments.godCommentsByParagraphIndex : [:]
        let splitHeading = titleStyle.splitChapterNumber
            ? ChapterTitleThemeConfig.splitHeading(vm.currentChapterTitle)
            : (kicker: nil as String?, mainTitle: vm.currentChapterTitle)
        let renderToken = vm.renderToken

        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: settings.paragraphSpacing) {
                    Color.clear.frame(height: 1).id("vertical-chapter-top")

                    // Custom Chapter Title Header
                    VStack(alignment: titleStyle.alignment == .center ? .center : .leading, spacing: 6) {
                        if let kicker = splitHeading.kicker {
                            Text(kicker)
                                .font(.system(size: max(11, cfg.fontSize * 0.76), weight: .medium, design: .monospaced))
                                .foregroundStyle(titleColor.opacity(0.66))
                        }

                        HStack(spacing: 6) {
                            if titleStyle.decoration == .cinnabarStamp {
                                RoundedRectangle(cornerRadius: 2, style: .continuous)
                                    .fill(defaultAccent)
                                    .frame(width: 4, height: cfg.fontSize + CGFloat(titleStyle.sizeDelta))
                            }
                            Text(splitHeading.mainTitle)
                                .font(titleFont)
                                .foregroundStyle(titleColor)
                                .multilineTextAlignment(titleStyle.alignment == .center ? .center : .leading)
                        }

                        if titleStyle.decoration == .thinLine {
                            Rectangle()
                                .fill(defaultAccent.opacity(0.55))
                                .frame(width: 110, height: 1.2)
                        } else if titleStyle.decoration == .doubleBookLine {
                            VStack(spacing: 3) {
                                Rectangle().fill(defaultAccent.opacity(0.55)).frame(height: 1.2)
                                Rectangle().fill(defaultAccent.opacity(0.28)).frame(height: 0.7)
                            }
                        } else if titleStyle.decoration == .diamondOrnament {
                            HStack(spacing: 8) {
                                Rectangle().fill(defaultAccent.opacity(0.42)).frame(width: 48, height: 0.9)
                                Rectangle()
                                    .fill(defaultAccent.opacity(0.78))
                                    .frame(width: 5.5, height: 5.5)
                                    .rotationEffect(.degrees(45))
                                Rectangle().fill(defaultAccent.opacity(0.42)).frame(width: 48, height: 0.9)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: titleStyle.alignment == .center ? .center : .leading)
                    .padding(.horizontal, titleStyle.decoration == .bannerTint ? 12 : 0)
                    .padding(.vertical, titleStyle.decoration == .bannerTint ? 10 : 0)
                    .background(
                        titleStyle.decoration == .bannerTint
                            ? defaultAccent.opacity(settings.effectiveIsDark ? 0.16 : 0.09)
                            : .clear,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .padding(.top, max(12, 16 + CGFloat(titleStyle.topSpacing)))
                    .padding(.bottom, max(6, CGFloat(titleStyle.bottomSpacing) - settings.paragraphSpacing))

                ForEach(vm.verticalStyling.paragraphs) { paragraph in
                    verticalParagraphRow(
                        paragraph: paragraph,
                        vm: vm,
                        cfg: cfg,
                        bodyFont: bodyFont,
                        accentColor: accentColor,
                        ttsAccent: ttsAccent,
                        bubbleFill: bubbleFill,
                        bubbleBorder: bubbleBorder,
                        cStyle: cStyle,
                        anchor: paraAnchors[paragraph.id],
                        gods: godAnchors[paragraph.id] ?? []
                    )
                    .id("para-\(paragraph.id)")
                }

                // Completion is visibility of the actual body end, not paragraph creation
                // or chapter loading. The captured render identity rejects stale callbacks.
                Color.clear.frame(height: 1)
                    .id(renderToken)
                    .onScrollVisibilityChange(threshold: 1) { visible in
                        if visible { vm.markVerticalChapterEndVisible(renderToken: renderToken) }
                    }

                // Chapter-level 本章说 card
                Button {
                    activeCommentSelection = vm.commentSelection(for: vm.chapterCommentAnchor())
                } label: {
                    let chapterAnchor = vm.chapterCommentAnchor()
                    HStack(spacing: 8) {
                        Image(systemName: "bubble.left.and.bubble.right")
                            .foregroundStyle(accentColor)
                        Text(chapterAnchor.count > 0 ? "本章说 · \(chapterAnchor.count) 条热评与书评" : "本章说 · 写下你的本章书评")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(settings.effectiveTextColor)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(settings.effectiveTextColor.opacity(0.5))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(settings.effectiveTextColor.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .padding(.top, 12)

                HStack(spacing: 14) {
                    Button {
                        Task { await vm.goToPreviousChapter(jumpToLastPage: false) }
                    } label: {
                        Text("上一章")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(vm.currentChapterIndex == 0 ? palette.inkMuted : palette.inkPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .studyCard(palette, cornerRadius: 14)
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.currentChapterIndex == 0)

                    Button {
                        Task { await vm.goToNextChapter() }
                    } label: {
                        Text(vm.hasNextChapter ? "继续下一章 ›" : "已读至最新章")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(vm.hasNextChapter ? palette.primaryButtonFg : palette.inkMuted)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(
                                vm.hasNextChapter ? palette.accent : palette.cardElevated,
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(!vm.hasNextChapter)
                }
                .padding(.vertical, 20)
            }
            .padding(.horizontal, settings.horizontalMargin)
        }
        .id(vm.currentChapterIndex)
        .onChange(of: vm.renderToken) { _, _ in
            // 换章、搜索与书签锚点都要重新驱动滚动视口；换章时偏移为 0，等价于回顶。
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                scrollVerticalToAnchor(proxy, vm: vm)
            }
        }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                scrollVerticalToAnchor(proxy, vm: vm)
            }
        }
        .onChange(of: ttsPlayer.currentParagraphIndex) { _, _ in
            if let bodyIdx = activeTTSSpokenParagraphIndex(for: vm) {
                withAnimation(.easeInOut(duration: 0.3)) {
                    proxy.scrollTo("para-\(bodyIdx)", anchor: .center)
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            toggleOrDismissHUD()
        }
    }
    }

    /// 让滚动视口跟随模型里的字符锚点（恢复、书签与搜索定位都只改偏移）。
    /// 锚点段落尚未注册 id 时 `scrollTo` 是空操作，因此无需额外判空。
    private func scrollVerticalToAnchor(_ proxy: ScrollViewProxy, vm: ReaderViewModel) {
        guard let paragraphIndex = verticalAnchorParagraphIndex(for: vm), paragraphIndex > 0 else {
            withAnimation(.easeOut(duration: 0.2)) {
                proxy.scrollTo("vertical-chapter-top", anchor: .top)
            }
            return
        }
        proxy.scrollTo("para-\(paragraphIndex)", anchor: .top)
    }

    /// 由字符偏移向前找到所属段落的 `.novelParagraphIndex`（标题行与评论行没有该属性，会自动跳过）。
    private func verticalAnchorParagraphIndex(for vm: ReaderViewModel) -> Int? {
        let text = vm.fullAttributedText
        guard text.length > 0 else { return nil }
        var cursor = min(max(0, vm.currentCharOffset), text.length - 1)
        while cursor < text.length {
            var effective = NSRange(location: cursor, length: 0)
            let attrs = text.attributes(at: cursor, effectiveRange: &effective)
            if let index = attrs[.novelParagraphIndex] as? Int { return index }
            cursor = max(NSMaxRange(effective), cursor + 1)
        }
        return nil
    }

    @ViewBuilder
    private func verticalParagraphRow(
        paragraph: ReaderParagraphStyler.Paragraph,
        vm: ReaderViewModel,
        cfg: ReaderTypographyConfig,
        bodyFont: Font,
        accentColor: Color,
        ttsAccent: Color,
        bubbleFill: Color,
        bubbleBorder: Color,
        cStyle: CommentStyleThemeConfig,
        anchor: CommentAnchor?,
        gods: [CommentAnchor]
    ) -> some View {
        let idx = paragraph.id
        let para = paragraph.rawText
        let isTTSSpoken = (activeTTSSpokenParagraphIndex(for: vm) == idx)
        let userHiColor: Color? = vm.paragraphHighlights[idx]
            .flatMap { UIColor(hexString: $0) }
            .map { Color(uiColor: $0) }
        let showTTSPill = isTTSSpoken && cfg.ttsHighlightStyle == .tintPill
        let showTTSUnderline = isTTSSpoken && cfg.ttsHighlightStyle == .underline
        let showTTSLeftBar = isTTSSpoken && cfg.ttsHighlightStyle == .leftBar
        let hasTint = showTTSPill || userHiColor != nil
        let bgFill: Color = {
            if showTTSPill {
                return ttsAccent.opacity(settings.effectiveIsDark ? 0.28 : 0.16)
            }
            if let userHiColor {
                return userHiColor.opacity(settings.effectiveIsDark ? 0.22 : 0.14)
            }
            return .clear
        }()

        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .bottom, spacing: 6) {
                Text(paragraph.styledText)
                    .onScrollVisibilityChange(threshold: 1) { visible in
                        if visible {
                            vm.markAIParagraphVisible(idx, text: para)
                            // 滚动模式没有翻页事件，用刚完整可见的段落反推所在页，走 handlePageChanged 的延迟保存。
                            // 页号未变即同一位置，因此天然节流。
                            // shortcut: 仅认「整段可见」的段落，比视口还高的超长段落不会触发写回，
                            // 需要时改成按滚动偏移采样。
                            if let page = vm.pageIndex(containingParagraph: idx), page != vm.currentPageIndex {
                                vm.handlePageChanged(to: page)
                            }
                        }
                    }
                    .font(bodyFont)
                    .lineSpacing(settings.lineSpacing)
                    .foregroundStyle(settings.effectiveTextColor)
                    .padding(.leading, showTTSLeftBar ? 10 : (hasTint ? 6 : 0))
                    .padding(.trailing, hasTint ? 6 : 0)
                    .padding(.vertical, hasTint ? 3 : 0)
                    .background(bgFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(alignment: .leading) {
                        if showTTSLeftBar {
                            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                .fill(ttsAccent.opacity(0.88))
                                .frame(width: 3)
                                .padding(.vertical, 2)
                        }
                    }
                    .overlay(alignment: .bottom) {
                        if showTTSUnderline {
                            Rectangle()
                                .fill(ttsAccent.opacity(0.82))
                                .frame(height: 1.8)
                                .padding(.horizontal, 2)
                        } else if let userHiColor {
                            Rectangle()
                                .fill(userHiColor.opacity(0.68))
                                .frame(height: 1.4)
                                .padding(.horizontal, 4)
                        }
                    }
                    .contextMenu {
                        Button {
                            startTTSForCurrentChapter(vm: vm, startingAt: idx + (vm.currentChapterTitle.isEmpty ? 0 : 1))
                            showQuickToast("已开始本页高亮跟读")
                        } label: {
                            Label("本页高亮跟读", systemImage: "waveform")
                        }
                        Button {
                            startTTSForCurrentChapter(vm: vm, startingAt: idx + (vm.currentChapterTitle.isEmpty ? 0 : 1))
                            showAudioPlayer = true
                        } label: {
                            Label("打开听书播放器", systemImage: "headphones")
                        }
                        Menu("多色划线高亮") {
                            ForEach(HighlightInkColor.allCases) { ink in
                                Button(ink.displayName) {
                                    vm.toggleHighlight(paragraphIndex: idx, paragraphText: para, color: ink)
                                    showQuickToast("已更新「\(ink.displayName)」划线")
                                }
                            }
                        }
                        Button {
                            quoteCardParagraph = SelectedParagraph(index: idx, text: para)
                        } label: {
                            Label("生成金句卡片", systemImage: "rectangle.portrait.on.rectangle.portrait")
                        }
                        Button {
                            activeCommentSelection = vm.commentSelection(for: vm.paragraphCommentAnchor(for: idx, paragraphText: para))
                        } label: {
                            Label("写段评 / 查看批注", systemImage: "text.bubble")
                        }
                        Button {
                            UIPasteboard.general.string = para
                            showQuickToast("已复制该段正文")
                        } label: {
                            Label("复制本段", systemImage: "doc.on.doc")
                        }
                        Button {
                            vm.addQuickReplaceRule(for: para)
                            showQuickToast("已加入正文净化规则")
                        } label: {
                            Label("一键净化此句", systemImage: "wand.and.stars")
                        }
                    }

                if let anchor, anchor.count >= max(1, cStyle.minHotCommentCount) {
                    Button {
                        activeCommentSelection = vm.commentSelection(for: anchor)
                    } label: {
                        verticalCommentBubble(
                            count: anchor.count,
                            baseFontSize: cfg.fontSize,
                            style: cStyle,
                            textColor: accentColor,
                            fillColor: bubbleFill,
                            borderColor: bubbleBorder
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            if !gods.isEmpty {
                ForEach(gods) { god in
                    Button {
                        activeCommentSelection = vm.commentSelection(for: god)
                    } label: {
                        verticalGodCommentCard(
                            text: god.previewText,
                            style: cStyle.godCommentStyle,
                            accentColor: accentColor
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private func verticalCommentBubble(
        count: Int,
        baseFontSize: CGFloat,
        style: CommentStyleThemeConfig,
        textColor: Color,
        fillColor: Color,
        borderColor: Color
    ) -> some View {
        let radius = CGFloat(min(max(style.bubbleCornerRadius, 3), 12))
        let bubbleFontSize = max(10, baseFontSize * CGFloat(min(max(style.bubbleFontScale, 0.58), 0.92)))
        let countLabel = style.bubbleShowIcon ? "✦\(count)" : "\(count)"
        switch style.bubbleStyle {
        case .brackets:
            Text("〔\(countLabel)〕")
                .font(.system(size: bubbleFontSize, weight: .semibold, design: .monospaced))
                .foregroundStyle(textColor)
        case .capsule:
            Text(countLabel)
                .font(.system(size: bubbleFontSize, weight: .semibold, design: .monospaced))
                .foregroundStyle(textColor)
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(fillColor, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(borderColor, lineWidth: 0.8)
                )
        case .stamp:
            Text(countLabel)
                .font(.system(size: bubbleFontSize, weight: .bold, design: .monospaced))
                .foregroundStyle(textColor)
                .padding(.horizontal, 5.5)
                .padding(.vertical, 2)
                .background(fillColor.opacity(0.45), in: RoundedRectangle(cornerRadius: min(radius, 4), style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: min(radius, 4), style: .continuous)
                        .strokeBorder(borderColor, lineWidth: 1.1)
                )
        case .minimal:
            Text(countLabel)
                .font(.system(size: bubbleFontSize, weight: .medium, design: .monospaced))
                .foregroundStyle(textColor.opacity(0.85))
        }
    }

    @ViewBuilder
    private func verticalGodCommentCard(
        text: String,
        style: GodCommentCardStyle,
        accentColor: Color
    ) -> some View {
        HStack(alignment: .top, spacing: 8) {
            if style == .accentBar {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(accentColor)
                    .frame(width: 2.8)
            }
            Text("神评")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(accentColor)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(accentColor.opacity(0.12), in: Capsule())
            Text(text)
                .font(.footnote)
                .foregroundStyle(settings.effectiveTextColor.opacity(0.76))
                .multilineTextAlignment(.leading)
                .lineSpacing(3)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, style == .accentBar ? 6 : 10)
        .padding(.vertical, style == .accentBar ? 4 : 8)
        .background {
            switch style {
            case .accentBar:
                Color.clear
            case .tintedCard:
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(accentColor.opacity(0.08))
            case .classicBox:
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(accentColor.opacity(0.04))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(accentColor.opacity(0.32), lineWidth: 0.8)
                    )
            }
        }
    }

    // MARK: - Minimalist Floating Bookcraft HUD

    private func hudOverlay(vm: ReaderViewModel) -> some View {
        let isListeningThisBook = ttsPlayer.isActive && ttsPlayer.activeBook?.id == book.id

        return VStack(spacing: 0) {
            // Clean Floating Top Capsule: Back + Wide Title/Chapter + Overflow Menu
            HStack(spacing: 10) {
                Button {
                    dismiss()
                } label: {
                    ThemeSlotIconView(slot: .readerBack, size: 15, weight: .semibold)
                        .foregroundStyle(palette.inkPrimary)
                        .frame(width: 36, height: 36)
                        .background(palette.cardElevated.opacity(0.75), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回")

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(book.title)
                        .font(.bookSerif(size: 16, weight: .semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)
                    Text(vm.currentChapterTitle)
                        .font(.caption2)
                        .foregroundStyle(palette.inkSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                if isAutoPaging {
                    Button {
                        stopAutoPaging()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "pause.fill")
                                .font(.system(size: 10, weight: .bold))
                            Text("自动中")
                                .font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(palette.accent.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    showHUD = false
                    showHighlightRules = true
                } label: {
                    Image(systemName: "highlighter")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .frame(width: 34, height: 34)
                        .background(palette.cardElevated.opacity(0.82), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("正文高亮规则")

                if book.sourceType == .localEPUB {
                    Button {
                        let chapter = book.sortedChapters.first(where: { $0.index == vm.currentChapterIndex })
                        illustrationURLs = chapter.map {
                            LocalEPUBProvider().illustrationURLs(for: book.id, chapter: $0.meta)
                        } ?? []
                        if !illustrationURLs.isEmpty {
                            showHUD = false
                            showIllustrationGallery = true
                        }
                    } label: {
                        Image(systemName: "photo.on.rectangle")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(palette.accent)
                            .frame(width: 34, height: 34)
                            .background(palette.accent.opacity(0.12), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("本章插图")
                }

                Button {
                    aiCompanionInitialQuery = ""
                    showHUD = false
                    showAICompanion = true
                } label: {
                    Image(systemName: "sparkles")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.accent)
                        .frame(width: 34, height: 34)
                        .background(palette.accent.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("AI 伴读助手")

                Button {
                    showSourceSwitch = true
                } label: {
                    HStack(spacing: 4) {
                        ThemeSlotIconView(slot: .readerSourceSwitch, size: 14, weight: .semibold)
                        Text("换源")
                            .font(.caption.weight(.medium))
                    }
                    .foregroundStyle(palette.inkPrimary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(palette.cardElevated.opacity(0.82), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("切换书源")
            }
            .padding(.leading, 8)
            .padding(.trailing, 10)
            .padding(.vertical, 7)
            .background {
                Capsule()
                    .fill(.ultraThinMaterial)
                    .overlay(Capsule().fill(palette.cardSurface.opacity(0.72)))
            }
            .overlay(
                Capsule()
                    .strokeBorder(palette.cardBorder, lineWidth: palette.cardBorderWidth)
                    .allowsHitTesting(false)
            )
            .shadow(color: palette.shelfShadow.opacity(0.85), radius: 14, y: 6)
            .padding(.horizontal, 14)
            .padding(.top, 4)

            Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture {
                    dismissAllReaderOverlays()
                }

            // Slim 2-Tier Floating Bottom Dock (Chapter Progress + 5 Core Actions)
            VStack(spacing: 12) {
                if vm.chapters.count > 1 {
                    HStack(spacing: 10) {
                        Button {
                            Task { await vm.goToPreviousChapter(jumpToLastPage: false) }
                        } label: {
                            Text("上一章")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(vm.currentChapterIndex == 0 ? palette.inkMuted : palette.inkPrimary)
                                .padding(.vertical, 6)
                                .padding(.horizontal, 4)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(vm.currentChapterIndex == 0)

                        Slider(
                            value: Binding(
                                get: { Double(vm.currentChapterIndex) },
                                set: { newVal in
                                    let idx = Int(newVal.rounded())
                                    if idx != vm.currentChapterIndex {
                                        Task { await vm.loadChapter(at: idx) }
                                    }
                                }
                            ),
                            in: 0...Double(max(1, vm.chapters.count - 1)),
                            step: 1
                        )
                        .tint(palette.accent)

                        Button {
                            Task { await vm.goToNextChapter() }
                        } label: {
                            Text("下一章")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(vm.currentChapterIndex + 1 >= vm.chapters.count ? palette.inkMuted : palette.inkPrimary)
                                .padding(.vertical, 6)
                                .padding(.horizontal, 4)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(vm.currentChapterIndex + 1 >= vm.chapters.count)
                    }

                    Divider().opacity(0.32)
                }

                HStack(spacing: 0) {
                    hudActionButton(title: "目录", slot: .readerTOC) {
                        showTOC = true
                    }
                    Spacer()
                    hudActionButton(
                        title: "章评",
                        slot: .readerComments,
                        badgeCount: vm.totalChapterCommentCount
                    ) {
                        showHUD = false
                        activeCommentSelection = vm.commentSelection(for: vm.chapterCommentAnchor())
                    }
                    Spacer()
                    hudActionButton(
                        title: isListeningThisBook ? "听书页" : "听书",
                        slot: .readerTTS,
                        fallbackSymbol: isListeningThisBook ? "waveform" : "headphones",
                        isHighlighted: isListeningThisBook
                    ) {
                        showHUD = false
                        if isListeningThisBook {
                            showAudioPlayer = true
                        } else {
                            startTTSForCurrentChapter(vm: vm)
                            showAudioPlayer = true
                        }
                    }
                    Spacer()
                    hudActionButton(
                        title: settings.effectiveIsDark ? "日间" : "夜间",
                        slot: .readerNight,
                        fallbackSymbol: settings.effectiveIsDark ? "sun.max.fill" : "moon.fill"
                    ) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            settings.theme = settings.effectiveIsDark ? .paper : .dark
                        }
                        vm.applyTypographyChange()
                    }
                    Spacer()
                    hudActionButton(
                        title: "设置",
                        slot: .readerTypography,
                        fallbackSymbol: "gearshape"
                    ) {
                        showHUD = false
                        showSettings = true
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .background {
                if palette.dockStyle == .solidPaper {
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .fill(palette.cardSurface)
                } else {
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay(
                            RoundedRectangle(cornerRadius: 26, style: .continuous)
                                .fill(palette.cardSurface.opacity(0.76))
                        )
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(palette.cardBorder, lineWidth: palette.cardBorderWidth)
                    .allowsHitTesting(false)
            )
            .shadow(color: palette.shelfShadow.opacity(0.95), radius: 16, y: 6)
            .padding(.horizontal, 12)
            .padding(.bottom, 2)
        }
    }

    private func paragraphActionDock(para: SelectedParagraph, vm: ReaderViewModel) -> some View {
        VStack(spacing: 0) {
            Spacer()

            VStack(spacing: 12) {
                HStack(spacing: 8) {
                    Text(para.text)
                        .font(.bookSerif(size: 13, weight: .regular))
                        .foregroundStyle(palette.inkSecondary)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            selectedParagraph = nil
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(palette.inkMuted)
                            .frame(width: 26, height: 26)
                            .background(palette.cardElevated, in: Circle())
                    }
                    .buttonStyle(.plain)
                }

                Divider().opacity(0.32)

                // 4-Color Quick Highlight Bar + Quote Card Entry
                HStack(spacing: 10) {
                    Text("划线")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.inkMuted)

                    ForEach(HighlightInkColor.allCases) { ink in
                        let isActive = (vm.paragraphHighlights[para.index] == ink.hex)
                        let swatchUIColor = UIColor(hexString: ink.hex) ?? UIColor(palette.accent)
                        let swatch = Color(uiColor: swatchUIColor)
                        let checkInk = AppSkinPalette.palette(for: .tactileBookcraft, colorScheme: swatchUIColor.isPerceivedDark ? .dark : .light).inkPrimary
                        Button {
                            vm.toggleHighlight(paragraphIndex: para.index, paragraphText: para.text, color: ink)
                            showQuickToast(isActive ? "已清除划线" : "已添加「\(ink.displayName)」划线")
                        } label: {
                            Circle()
                                .fill(swatch)
                                .frame(width: 22, height: 22)
                                .overlay {
                                    if isActive {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(checkInk)
                                    }
                                }
                                .overlay(
                                    Circle().strokeBorder(palette.cardBorder, lineWidth: isActive ? 1.5 : 0.6)
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(ink.displayName)划线")
                    }

                    Spacer()

                    Button {
                        let target = para
                        selectedParagraph = nil
                        quoteCardParagraph = target
                    } label: {
                        Label("金句卡片", systemImage: "rectangle.portrait.on.rectangle.portrait")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(palette.accent.opacity(0.11), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                HStack(spacing: 8) {
                    paragraphActionPill(title: "高亮跟读", icon: "waveform", accent: true) {
                        selectedParagraph = nil
                        let startIdx = para.index + (vm.currentChapterTitle.isEmpty ? 0 : 1)
                        startTTSForCurrentChapter(vm: vm, startingAt: startIdx)
                        showQuickToast("已开始本页高亮跟读")
                    }

                    paragraphActionPill(title: "听书面板", icon: "headphones") {
                        selectedParagraph = nil
                        let startIdx = para.index + (vm.currentChapterTitle.isEmpty ? 0 : 1)
                        startTTSForCurrentChapter(vm: vm, startingAt: startIdx)
                        showAudioPlayer = true
                    }

                    paragraphActionPill(title: "写段评", icon: "text.bubble") {
                        selectedParagraph = nil
                        activeCommentSelection = vm.commentSelection(for: vm.paragraphCommentAnchor(for: para.index, paragraphText: para.text))
                    }

                    paragraphActionPill(title: "复制", icon: "doc.on.doc") {
                        UIPasteboard.general.string = para.text
                        selectedParagraph = nil
                        showQuickToast("已复制该段正文")
                    }

                    paragraphActionPill(title: "净化", icon: "wand.and.stars") {
                        vm.addQuickReplaceRule(for: para.text)
                        selectedParagraph = nil
                        showQuickToast("已加入正文净化规则")
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .fill(palette.cardSurface.opacity(0.84))
                    )
            }
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(palette.cardBorder, lineWidth: palette.cardBorderWidth)
                    .allowsHitTesting(false)
            )
            .shadow(color: palette.shelfShadow.opacity(0.95), radius: 16, y: 6)
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
        }
    }

    /// Action bar for a double-tapped word/phrase. Reuses the frosted study-card dock style so it
    /// never introduces a new visual language into the reading area.
    private func textSelectionDock(selection: SelectedText) -> some View {
        VStack(spacing: 0) {
            Spacer()
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text(selection.text)
                        .font(.bookSerif(size: 15, weight: .semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) { selectedText = nil }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(palette.inkMuted)
                            .frame(width: 26, height: 26)
                            .background(palette.cardElevated, in: Circle())
                    }
                    .buttonStyle(.plain)
                }

                Divider().opacity(0.32)

                HStack(spacing: 8) {
                    paragraphActionPill(title: "词典", icon: "book", accent: true) {
                        dictionaryTerm = selection.text
                    }
                    paragraphActionPill(title: "AI 解释", icon: "sparkles") {
                        aiCompanionInitialQuery = ReaderTextSelectionResolver.context(
                            in: selection.pageText, around: selection.range
                        )
                        selectedText = nil
                        showAICompanion = true
                    }
                    paragraphActionPill(title: "写摘录", icon: "square.and.pencil") {
                        quoteCardParagraph = SelectedParagraph(index: 0, text: selection.text)
                        selectedText = nil
                    }
                    paragraphActionPill(title: "复制", icon: "doc.on.doc") {
                        UIPasteboard.general.string = selection.text
                        selectedText = nil
                        showQuickToast("已复制选中文字")
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(palette.cardSurface.opacity(0.84)))
            }
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(palette.cardBorder, lineWidth: palette.cardBorderWidth)
            )
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
        .sheet(item: Binding(
            get: { dictionaryTerm.map { DictionaryTerm(value: $0) } },
            set: { if $0 == nil { dictionaryTerm = nil } }
        )) { term in
            SystemDictionarySheet(term: term.value)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }

    private struct DictionaryTerm: Identifiable {
        let value: String
        var id: String { value }
    }

    private func paragraphActionPill(
        title: String,
        icon: String,
        accent: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(accent ? palette.accent : palette.inkPrimary)
                Text(title)
                    .font(.caption2.weight(accent ? .semibold : .medium))
                    .foregroundStyle(accent ? palette.accent : palette.inkSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(
                accent ? palette.accent.opacity(0.11) : palette.cardElevated.opacity(0.72),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func showQuickToast(_ text: String) {
        toastTask?.cancel()
        withAnimation(.easeInOut(duration: 0.2)) {
            quickToast = text
        }
        toastTask = Task {
            try? await Task.sleep(for: .seconds(1.8))
            if !Task.isCancelled {
                withAnimation(.easeOut(duration: 0.25)) {
                    quickToast = nil
                }
            }
        }
    }

    private func dismissAllReaderOverlays() {
        withAnimation(.easeInOut(duration: 0.2)) {
            showSettings = false
            showHUD = false
            selectedParagraph = nil
            selectedText = nil
        }
    }

    private func toggleOrDismissHUD() {
        withAnimation(.easeInOut(duration: 0.22)) {
            if showSettings || showHUD || selectedParagraph != nil || selectedText != nil {
                showSettings = false
                showHUD = false
                selectedParagraph = nil
                selectedText = nil
            } else {
                showHUD = true
            }
        }
    }

    private func hudActionButton(
        title: String,
        slot: ThemeIconSlot,
        fallbackSymbol: String? = nil,
        badgeCount: Int = 0,
        isHighlighted: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 4.5) {
                ThemeSlotIconView(slot: slot, size: 18, weight: .medium, fallbackSymbol: fallbackSymbol)
                    .foregroundStyle(isHighlighted ? palette.accent : palette.inkPrimary)
                    .overlay(alignment: .topTrailing) {
                        if badgeCount > 0 {
                            Text(badgeCount > 99 ? "99+" : "\(badgeCount)")
                                .font(.system(size: 8.5, weight: .bold).monospacedDigit())
                                .foregroundStyle(palette.primaryButtonFg)
                                .padding(.horizontal, 4.5)
                                .padding(.vertical, 1)
                                .background(palette.accent, in: Capsule())
                                .offset(x: 11, y: -6)
                        }
                    }
                Text(title)
                    .font(.caption2.weight(isHighlighted ? .semibold : .regular))
                    .foregroundStyle(isHighlighted ? palette.accent : palette.inkSecondary)
                    .lineLimit(1)
            }
            .frame(minWidth: 52, minHeight: 42)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func activeTTSSpokenParagraphIndex(for vm: ReaderViewModel) -> Int? {
        guard ttsPlayer.isActive,
              !ttsPlayer.isAudioStreamMode,
              ttsPlayer.activeBook?.id == book.id,
              ttsPlayer.currentChapterIndex == vm.currentChapterIndex else {
            return nil
        }
        let bodyIdx = ttsPlayer.currentParagraphIndex - (vm.currentChapterTitle.isEmpty ? 0 : 1)
        return bodyIdx >= 0 ? bodyIdx : nil
    }

    private func bindTTSChapterSync(vm: ReaderViewModel) {
        ttsPlayer.setChapterSyncHandler(owner: chapterSyncOwner) { syncedBookID, chapterIdx in
            guard !vm.isPrivacyLocked, syncedBookID == book.id, chapterIdx != vm.currentChapterIndex else { return }
            let privacyGeneration = vm.currentPrivacyGeneration()
            Task {
                guard vm.currentPrivacyGeneration() == privacyGeneration else { return }
                await vm.loadChapter(at: chapterIdx, targetCharOffset: 0, jumpToLastPage: false)
            }
        }
        restoreChapterSyncOnAppear = false
    }

    private func launchDetectedAudioStream(_ stream: LegadoProvider.ResolvedAudioStream, vm: ReaderViewModel) {
        guard !showAudioPlayer, !appPrivacyLocked, !vm.isPrivacyLocked else { return }
        recordReadingSession()
        volumeMonitor.stop()
        ttsPlayer.startAudioBook(
            book: book,
            chapterIndex: vm.currentChapterIndex,
            resumeSeconds: 0,
            preResolvedStream: stream,
            modelContext: modelContext,
            settings: settings,
            apiConfig: apiConfig.snapshot
        )
        updateReadingSession()
        showAudioPlayer = true
    }

    private func startTTSForCurrentChapter(vm: ReaderViewModel, startingAt paragraphIndex: Int = 0) {
        recordReadingSession()
        bindTTSChapterSync(vm: vm)
        ttsPlayer.startBookPlayback(
            book: book,
            chapters: vm.chapters,
            chapterIndex: vm.currentChapterIndex,
            chapterTitle: vm.currentChapterTitle,
            text: vm.currentChapterText,
            modelContext: modelContext,
            settings: settings,
            apiConfigSnapshot: apiConfig.snapshot,
            startingAt: paragraphIndex
        )
        updateReadingSession()
        volumeMonitor.stop()
    }

    private func syncVolumeMonitor(vm: ReaderViewModel) {
        if !appPrivacyLocked && !vm.isPrivacyLocked && settings.volumeKeyPagingEnabled && !ttsPlayer.isActive {
            volumeMonitor.onVolumeUp = {
                Task { await vm.turnPageBackward() }
            }
            volumeMonitor.onVolumeDown = {
                Task { await vm.turnPageForward() }
            }
            volumeMonitor.start()
        } else {
            volumeMonitor.stop()
        }
    }

    private func startAutoPaging(vm: ReaderViewModel) {
        let privacyGeneration = vm.currentPrivacyGeneration()
        guard !appPrivacyLocked, !vm.isPrivacyLocked else { return }
        stopAutoPaging()
        isAutoPaging = true
        autoPageTask = Task {
            while !Task.isCancelled && isAutoPaging {
                let seconds = max(2.0, settings.autoPageIntervalSeconds)
                try? await Task.sleep(for: .seconds(seconds))
                if Task.isCancelled || !isAutoPaging { break }
                guard vm.currentPrivacyGeneration() == privacyGeneration, !vm.isPrivacyLocked else {
                    isAutoPaging = false
                    break
                }
                if vm.currentChapterIndex + 1 >= vm.chapters.count && vm.currentPageIndex + 1 >= vm.pageSlices.count {
                    isAutoPaging = false
                    break
                }
                await vm.turnPageForward()
            }
        }
    }

    private func stopAutoPaging() {
        autoPageTask?.cancel()
        autoPageTask = nil
        isAutoPaging = false
    }

    private var activeScreen: UIScreen? {
        (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.screen
    }

    private func adjustBrightness(verticalTranslation: CGFloat) {
        guard let screen = activeScreen else { return }
        if dragStartBrightness == nil {
            dragStartBrightness = screen.brightness
        }
        let base = dragStartBrightness ?? screen.brightness
        let delta = -verticalTranslation / 320.0
        setBrightness(base + delta)
    }

    /// Shared by the left-edge drag strip and custom tap zones, so both show the same HUD.
    private func setBrightness(_ target: Double) {
        guard let screen = activeScreen else { return }
        let clamped = min(max(target, 0.02), 1.0)
        screen.brightness = clamped
        brightnessHUDValue = clamped
        brightnessHideTask?.cancel()
        scheduleHideBrightnessHUD()
    }

    private func toggleThemeFromTapZone() {
        withAnimation(.easeInOut(duration: 0.2)) {
            settings.theme = settings.theme.isDark ? .paper : .dark
        }
    }

    private func scheduleHideBrightnessHUD() {
        brightnessHideTask?.cancel()
        brightnessHideTask = Task {
            try? await Task.sleep(for: .seconds(1.2))
            if !Task.isCancelled {
                withAnimation(.easeOut(duration: 0.25)) {
                    brightnessHUDValue = nil
                }
            }
        }
    }

    private var shouldTrackReading: Bool {
        isReaderVisible && scenePhase == .active && !ttsPlayer.wantsPlayback && !ttsPlayer.isPrivacyLocked
    }

    private func updateReadingSession() {
        if shouldTrackReading {
            readingRecorder.begin(bookID: book.id, bookTitle: book.title, at: .now)
        } else {
            viewModel?.flushProgressSave(updateLastReadAt: true)
            recordReadingSession()
        }
    }

    private func recordReadingSession() {
        let now = Date.now
        let records = readingRecorder.finish(at: now, minimumSeconds: 5)
        guard !records.isEmpty else { return }
        for record in records {
            modelContext.insert(ReadingSession(bookID: record.bookID, bookTitle: record.bookTitle,
                dayKey: record.dayKey, durationSeconds: record.durationSeconds,
                recordedAt: now, startedAt: record.startedAt, activityKind: .reading))
        }
        try? modelContext.save()
    }
}

/// Thin SwiftUI bridge to Apple's built-in offline dictionary / translation view.
/// `UIReferenceLibraryViewController` is zero-dependency and works without network.
private struct SystemDictionarySheet: UIViewControllerRepresentable {
    let term: String

    func makeUIViewController(context: Context) -> UIReferenceLibraryViewController {
        UIReferenceLibraryViewController(term: term)
    }

    func updateUIViewController(_ uiViewController: UIReferenceLibraryViewController, context: Context) {}
}
