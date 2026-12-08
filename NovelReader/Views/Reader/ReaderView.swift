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

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appPrivacyLocked) private var appPrivacyLocked
    @Environment(ReaderSettingsStore.self) var settings
    @Environment(CustomAPIConfigStore.self) private var apiConfig
    @Environment(ThemeManager.self) private var themeManager
    @Environment(TTSPlayer.self) var ttsPlayer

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
    @State var showHUD = false
    @State var showTOC = false
    @State var showSettings = false
    @State var showSourceSwitch = false
    @State private var showInBookSearch = false
    @State var showAudioPlayer = false
    @State private var showMangaReader = false
    @State private var showVideoPlayer = false
    @State var showAICompanion = false
    @State var showIllustrationGallery = false
    @State var illustrationURLs: [URL] = []
    @State var showHighlightRules = false
    @State var aiCompanionInitialQuery: String = ""
    @State var activeCommentSelection: ReaderViewModel.CommentSelection?
    @State var selectedParagraph: SelectedParagraph? = nil
    @State var selectedText: SelectedText? = nil
    @State var dictionaryTerm: String? = nil
    @State var quoteCardParagraph: SelectedParagraph? = nil
    @State private var quickToast: String? = nil
    @State private var toastTask: Task<Void, Never>? = nil

    @State var isAutoPaging = false
    @State private var autoPageTask: Task<Void, Never>?
    @State private var brightnessHUDValue: CGFloat? = nil
    @State private var dragStartBrightness: CGFloat? = nil
    @State private var brightnessHideTask: Task<Void, Never>?
    @State private var readingRecorder = ReadingIntervalRecorder()
    @State private var isReaderVisible = false

    var palette: AppSkinPalette {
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

    func showQuickToast(_ text: String) {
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

    func dismissAllReaderOverlays() {
        withAnimation(.easeInOut(duration: 0.2)) {
            showSettings = false
            showHUD = false
            selectedParagraph = nil
            selectedText = nil
        }
    }

    func toggleOrDismissHUD() {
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

    func activeTTSSpokenParagraphIndex(for vm: ReaderViewModel) -> Int? {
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

    func startTTSForCurrentChapter(vm: ReaderViewModel, startingAt paragraphIndex: Int = 0) {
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

    func stopAutoPaging() {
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
