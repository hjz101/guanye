import SwiftData
import SwiftUI
import UIKit

/// Native continuous infinite-scroll vertical webtoon manga reader (`bookSourceType == 2` or image-dominant aggregate chapters).
/// Scrolling down automatically appends the next chapter seamlessly below the current one—no tapping "Next Chapter" required.
struct MangaReaderView: View {
    struct LoadedChapterSection: Identifiable, Equatable {
        let id = UUID()
        let epoch: UUID
        let chapterIndex: Int
        let chapterTitle: String
        let images: [LegadoProvider.ResolvedMangaImage]
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPrivacyLocked) var appPrivacyLocked
    @Environment(ThemeManager.self) private var themeManager
    @Environment(TTSPlayer.self) var ttsPlayer
    @Environment(ReaderSettingsStore.self) private var settings
    private let eyeCare = EyeCareSettingsStore.shared

    let book: Book
    var chapterResolver: ((BookDescriptor) async throws -> [ChapterMeta])? = nil
    var onRequestClose: (() -> Void)? = nil
    @State var resources: ChapterMediaResources<[LegadoProvider.ResolvedMangaImage]>

    init(
        book: Book,
        initialImages: [LegadoProvider.ResolvedMangaImage]? = nil,
        chapterResolver: ((BookDescriptor) async throws -> [ChapterMeta])? = nil,
        onRequestClose: (() -> Void)? = nil
    ) {
        self.book = book
        self.chapterResolver = chapterResolver
        self.onRequestClose = onRequestClose
        _resources = State(initialValue: ChapterMediaResources(
            initial: initialImages.flatMap { $0.isEmpty ? nil : $0 }, chapterIndex: book.currentChapterIndex
        ))
    }

    private func closeMangaReader() {
        if let onRequestClose {
            onRequestClose()
        } else {
            dismiss()
        }
    }

    @State var chapters: [Chapter] = []
    @State var loadedSections: [LoadedChapterSection] = []
    @State var currentChapterIndex: Int = 0
    @State var visiblePageIndex: Int = 0
    @State var visibleChapterTotalPages: Int = 0
    @State var pendingVerticalRestoreTarget: PageTarget? = nil
    @State var isLoadingInitial = true
    @State var initialErrorMessage: String?
    @State var loadingNextChapterIndex: Int? = nil
    @State var nextChapterError: (chapterIndex: Int, message: String)? = nil
    @State private var showHUD = true
    @State private var showTOC = false
    @State private var showOfflineCache = false
    @State private var showSourceSwitch = false
    @State private var mangaReadRecorder = ReadingIntervalRecorder()
    @State private var previewAutoAdd = PreviewAutoAddTimer()
    @State private var showPreviewShelfPrompt = false
    @State private var isAutoScrolling = false
    @State private var autoScrollIntervalSeconds: Double = 4.0
    @State private var autoScrollTask: Task<Void, Never>?
    @State private var volumeMonitor = VolumeKeyMonitor()
    @State private var dragStartBrightness: CGFloat? = nil
    @State private var brightnessHUDValue: CGFloat? = nil
    @State private var brightnessHideTask: Task<Void, Never>?
    @State private var toastMessage: String? = nil
    @State private var toastTask: Task<Void, Never>?
    @State private var cachedTOCIndices: Set<Int> = []
    @State private var cachedTOCTask: Task<Void, Never>? = nil
    @State private var isGuidedViewEnabled = false
    @State private var guidedImage: UIImage? = nil
    @State private var guidedPanels: [CGRect] = []
    @State private var guidedPanelIndex: Int = 0
    @State private var isDetectingGuidedPanels = false
    @State private var guidedLoadTask: Task<Void, Never>? = nil
    @State private var guidedLoadToken = UUID()
    @State private var motionDrama = MangaMotionDramaEngine()
    @State private var excerptCaptureImage: UIImage? = nil
    @State private var excerptCapturePanels: [CGRect] = []
    @State private var scrubbingPageIndex: Double? = nil
    struct PageTarget: Hashable {
        let sectionID: UUID
        let pageIndex: Int
    }

    private struct PagedRow: Identifiable {
        let section: LoadedChapterSection
        let pages: [Int]
        var id: PageTarget { PageTarget(sectionID: section.id, pageIndex: pages.min() ?? 0) }
    }

    @State var pageZoom = MangaPageZoom()
    @State var gestureScale: CGFloat = 1.0
    @State private var panOrigin: CGSize?
    @State var scrollTarget: PageTarget?
    @State var scrollRequestToken = UUID()
    var zoomScale: CGFloat { pageZoom.scale }
    @State var scrollResetToken = UUID()
    @State var prefetchTask: Task<Void, Never>?
    @State var pagePrefetchTask: Task<Void, Never>?
    @State var progressSaveTask: Task<Void, Never>?
    @State var pendingProgressSave: (chapterIndex: Int, pageIndex: Int)?
    @State private var viewportSize: CGSize = .zero
    @State private var activeWindowScene: UIWindowScene? = nil

    private var effectiveDoublePage: Bool {
        AdaptiveLayoutMetrics.effectiveMangaDoublePage(
            containerSize: viewportSize,
            manualEnabled: settings.mangaDoublePageEnabled,
            autoInLandscape: settings.mangaAutoDoublePageInLandscape
        )
    }
    @State var loads = MediaLoadSession()
    @State var isVisible = false
    @State var privacyRequiresReload = false
    @State var loadPrivacyGeneration: UInt64?

    var isPrivacyLocked: Bool { appPrivacyLocked || ttsPlayer.isPrivacyLocked }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var currentChapterTitle: String {
        guard chapters.indices.contains(currentChapterIndex) else { return book.title }
        return chapters[currentChapterIndex].title
    }

    private var hasMoreChaptersAfterLastLoaded: Bool {
        guard let last = loadedSections.last else { return false }
        return last.chapterIndex + 1 < chapters.count
    }

    var body: some View {
        // iOS 1 MB stack guard: separates reader ZStack from outer modal/lifecycle modifiers.
        AnyView(mangaCanvasStage)
            .sheet(isPresented: $showTOC) {
                ReaderTOCView(
                    chapters: chapters,
                    currentChapterIndex: currentChapterIndex,
                    cachedIndicesOverride: cachedTOCIndices,
                    isAudioBook: false
                ) { idx in
                    showTOC = false
                    Task { await jumpToChapter(idx) }
                }
                .onAppear { refreshCachedTOCIndices() }
            }
            .sheet(isPresented: $showSourceSwitch) {
                SourceSwitchSheet(book: book, currentChapterTitle: currentChapterTitle) {
                    Task { await reloadAfterSourceSwitch() }
                }
            }
            .sheet(isPresented: $showOfflineCache) {
                MangaOfflineCacheSheet(book: book, currentPosition: currentChapterIndex,
                                       currentImages: loadedSections.first(where: { $0.chapterIndex == currentChapterIndex })?.images ?? [])
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: Binding(
                get: { excerptCaptureImage != nil },
                set: { if !$0 { excerptCaptureImage = nil } }
            )) {
                if let img = excerptCaptureImage {
                    MangaPanelExcerptSheet(
                        pageImage: img,
                        detectedPanels: excerptCapturePanels,
                        book: book,
                        chapterIndex: currentChapterIndex,
                        chapterTitle: currentChapterTitle,
                        pageIndex: visiblePageIndex,
                        palette: palette,
                        onSaved: { showMangaToast($0) }
                    )
                }
            }
            .task {
                guard !Task.isCancelled else { return }
                isVisible = true
                syncMangaIdleTimer()
                syncMangaVolumeMonitor()
                guard !isPrivacyLocked else { privacyRequiresReload = true; return }
                mangaReadRecorder.begin(bookID: book.id, bookTitle: book.title, at: .now)
                syncMangaPreviewAutoAdd()
                await bootstrap()
            }
            .onChange(of: isPrivacyLocked, initial: true) { _, locked in
                syncMangaIdleTimer()
                syncMangaVolumeMonitor()
                if locked {
                    stopAutoScroll()
                    mangaReadRecorder.suspend(at: .now)
                    previewAutoAdd.pause()
                    pauseForPrivacyLock()
                } else if isVisible {
                    mangaReadRecorder.begin(bookID: book.id, bookTitle: book.title, at: .now)
                    syncMangaPreviewAutoAdd()
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active {
                    stopAutoScroll()
                    volumeMonitor.stop()
                    flushPendingProgressSave()
                } else {
                    syncMangaVolumeMonitor()
                }
                syncMangaPreviewAutoAdd()
            }
            .onChange(of: ttsPlayer.privacyGeneration) { _, _ in
                stopAutoScroll()
                previewAutoAdd.pause()
                pauseForPrivacyLock()
            }
            .onDisappear {
                isVisible = false
                stopAutoScroll()
                motionDrama.stop()
                volumeMonitor.stop()
                brightnessHideTask?.cancel()
                toastTask?.cancel()
                UIApplication.shared.isIdleTimerDisabled = false
                previewAutoAdd.pause()
                flushPendingProgressSave()
                for interval in mangaReadRecorder.finish(at: .now, minimumSeconds: 5) {
                    modelContext.insert(ReadingSession(
                        bookID: interval.bookID, bookTitle: interval.bookTitle,
                        dayKey: interval.dayKey, durationSeconds: interval.durationSeconds,
                        startedAt: interval.startedAt, activityKind: .reading
                    ))
                }
                try? modelContext.save()
                _ = loads.begin()
                loadingNextChapterIndex = nil
                resources.clear()
                prefetchTask?.cancel()
                prefetchTask = nil
                pagePrefetchTask?.cancel()
                pagePrefetchTask = nil
                guidedLoadTask?.cancel()
                guidedLoadTask = nil
                guidedImage = nil
                cachedTOCTask?.cancel()
                cachedTOCTask = nil
            }
            .alert("是否加入书架？", isPresented: $showPreviewShelfPrompt) {
                Button("加入书架") {
                    previewAutoAdd.stop(clearAccumulatedFor: book.id)
                    BookshelfPreviewCoordinator.promoteToBookshelf(book, in: modelContext)
                    closeMangaReader()
                }
                Button("不加入", role: .destructive) {
                    previewAutoAdd.stop(clearAccumulatedFor: book.id)
                    progressSaveTask?.cancel()
                    progressSaveTask = nil
                    pendingProgressSave = nil
                    BookshelfPreviewCoordinator.discardPreviewBook(
                        book,
                        in: modelContext,
                        ttsPlayer: ttsPlayer,
                        themeManager: themeManager
                    )
                    dismiss()
                }
                Button("继续看漫", role: .cancel) {}
            } message: {
                Text("是否将《\(book.title)》加入书架，保留当前阅读进度？")
            }
    }

    private var mangaCanvasStage: some View {
        ZStack {
            palette.canvasBottom.ignoresSafeArea()
                .onWindowSceneChange { activeWindowScene = $0 }

            if privacyRequiresReload {
                VStack(spacing: 12) {
                    Text("漫画加载已暂停")
                        .font(.bookSerif(size: 18, weight: .semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Button("继续加载") {
                        guard !isPrivacyLocked else { return }
                        privacyRequiresReload = false
                        Task { await bootstrap() }
                    }
                    .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                }
            } else if isLoadingInitial && loadedSections.isEmpty {
                AppLoadingIndicator(text: "正在解析本话漫画图片…")
            } else if let initialErrorMessage, loadedSections.isEmpty {
                VStack(spacing: 14) {
                    Image(systemName: "photo.badge.exclamationmark")
                        .font(.largeTitle)
                        .foregroundStyle(palette.accent)
                    Text(initialErrorMessage)
                        .font(.subheadline)
                        .foregroundStyle(palette.inkPrimary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                    Button("重试加载") {
                        Task { await jumpToChapter(currentChapterIndex) }
                    }
                    .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                }
            } else if isGuidedViewEnabled {
                AnyView(guidedMangaContent)
            } else if settings.mangaReadingMode.isPaged {
                AnyView(pagedMangaContent)
            } else {
                GeometryReader { containerGeo in
                let containerWidth = max(1, containerGeo.size.width)
                ScrollViewReader { proxy in
                    ScrollView([.vertical, zoomScale > 1.01 ? .horizontal : []], showsIndicators: false) {
                        LazyVStack(spacing: 0) {
                            Color.clear.frame(height: 1).id("manga-top")

                            ForEach(loadedSections) { section in
                                // Subtle continuous chapter transition divider between appended chapters
                                if section.chapterIndex != loadedSections.first?.chapterIndex {
                                    chapterDividerBanner(section: section)
                                }

                                ForEach(Array(section.images.enumerated()), id: \.offset) { pageIndex, item in
                                    MangaPageTileView(item: item, palette: palette, onToast: showMangaToast)
                                        .id(PageTarget(sectionID: section.id, pageIndex: pageIndex))
                                        .onAppear {
                                            handleTileAppear(section: section, pageIndex: pageIndex)
                                        }
                                }
                            }

                            // Continuous auto-load tail sentinel
                            bottomStreamFooter
                        }
                        .frame(width: containerWidth * max(1.0, min(zoomScale * gestureScale, 2.8)))
                    }
                    .id(scrollResetToken)
                    .simultaneousGesture(
                        MagnifyGesture()
                            .onChanged { value in
                                guard canCommit(epoch: loads.epoch) else { return }
                                gestureScale = value.magnification
                            }
                            .onEnded { value in
                                guard canCommit(epoch: loads.epoch) else { return }
                                pageZoom.setScale(zoomScale * value.magnification)
                                gestureScale = 1.0
                            }
                    )
                    .onTapGesture(count: 2) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            guard canCommit(epoch: loads.epoch) else { return }
                            pageZoom.toggleDoubleTap()
                        }
                    }
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            showHUD.toggle()
                        }
                    }
                    .onAppear {
                        guard let target = scrollTarget, canCommit(epoch: loads.epoch) else { return }
                        DispatchQueue.main.async {
                            guard canCommit(epoch: loads.epoch) else { return }
                            proxy.scrollTo(target, anchor: .top)
                        }
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(450))
                            if pendingVerticalRestoreTarget == target {
                                pendingVerticalRestoreTarget = nil
                            }
                            if scrollTarget == target {
                                scrollTarget = nil
                            }
                        }
                    }
                    .onChange(of: scrollResetToken) { _, _ in
                        guard scrollTarget == nil else { return }
                        proxy.scrollTo("manga-top", anchor: .top)
                    }
                    .onChange(of: scrollRequestToken) { _, _ in
                        guard let target = scrollTarget, canCommit(epoch: loads.epoch) else { return }
                        proxy.scrollTo(target, anchor: .top)
                    }
                }
                }
                .ignoresSafeArea()
            }

            // Left-edge vertical brightness gesture strip
            if settings.brightnessGestureEnabled && !showHUD {
                HStack {
                    Color.clear
                        .frame(width: 26)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 12)
                                .onChanged { value in
                                    guard abs(value.translation.height) > abs(value.translation.width) else { return }
                                    adjustMangaBrightness(verticalTranslation: value.translation.height)
                                }
                                .onEnded { _ in
                                    dragStartBrightness = nil
                                    brightnessHideTask?.cancel()
                                    brightnessHideTask = Task {
                                        try? await Task.sleep(for: .milliseconds(900))
                                        if !Task.isCancelled { brightnessHUDValue = nil }
                                    }
                                }
                        )
                    Spacer()
                }
                .ignoresSafeArea()
            }

            if let bVal = brightnessHUDValue {
                VStack {
                    HStack(spacing: 8) {
                        Image(systemName: "sun.max.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                        Text("亮度 \(Int((bVal * 100).rounded()))%")
                            .font(.caption.monospacedDigit().weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .liquidGlassSurface(palette, in: Capsule())
                    .padding(.top, 56)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.move(edge: .top).combined(with: .opacity))
            } else if let toastMessage {
                VStack {
                    Text(toastMessage)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .liquidGlassSurface(palette, in: Capsule())
                        .padding(.top, 56)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            // Floating auto-scroll control pill (vertical webtoon hands-free reading)
            if isAutoScrolling && !showHUD {
                VStack {
                    Spacer()
                    HStack(spacing: 4) {
                        Button {
                            autoScrollIntervalSeconds = max(1.5, autoScrollIntervalSeconds - 0.5)
                        } label: {
                            Image(systemName: "minus")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(palette.inkPrimary)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Text(String(format: "自动滚 · %.1fs/页", autoScrollIntervalSeconds))
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)

                        Button {
                            autoScrollIntervalSeconds = min(12.0, autoScrollIntervalSeconds + 0.5)
                        } label: {
                            Image(systemName: "plus")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(palette.inkPrimary)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Button {
                            stopAutoScroll()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.accent)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 6)
                    .liquidGlassSurface(palette, in: Capsule())
                    .padding(.bottom, 22)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // Floating Frosted Capsule HUD (outer VStack stays mounted so top/bottom edge slides fire cleanly)
            VStack {
                if showHUD {
                    AnyView(topHUD)
                        .adaptiveHUDWidth()
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                Spacer()
                if showHUD {
                    AnyView(bottomHUD)
                        .adaptiveHUDWidth()
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .allowsHitTesting(showHUD)
        }
        .onGeometryChange(for: CGSize.self) { proxy in
            proxy.size
        } action: { newSize in
            if newSize.width > 0, newSize.height > 0,
               abs(viewportSize.width - newSize.width) > 2 || abs(viewportSize.height - newSize.height) > 2 {
                viewportSize = newSize
            }
        }
        .animation(AppMotion.snappy, value: showHUD)
        .animation(AppMotion.snappy, value: isAutoScrolling)
        .animation(AppMotion.snappy, value: toastMessage)
        .animation(AppMotion.snappy, value: brightnessHUDValue != nil)
        .eyeCareDisplay(eyeCare, surface: .reader)
        .statusBarHidden(!showHUD)
        .onChange(of: settings.mangaReadingMode) { _, mode in
            resetZoom()
            if mode.isPaged { stopAutoScroll() }
        }
        .onChange(of: effectiveDoublePage) { _, _ in resetZoom() }
        .onChange(of: settings.keepScreenAwake) { _, _ in syncMangaIdleTimer() }
        .onChange(of: isAutoScrolling) { _, _ in syncMangaIdleTimer() }
        .onChange(of: settings.volumeKeyPagingEnabled) { _, _ in syncMangaVolumeMonitor() }
        .onChange(of: ttsPlayer.isActive) { _, _ in syncMangaVolumeMonitor() }
    }

    private func syncMangaPreviewAutoAdd() {
        if isVisible && !isPrivacyLocked && scenePhase == .active {
            previewAutoAdd.start(book: book, modelContext: modelContext)
        } else {
            previewAutoAdd.pause()
        }
    }

    private var pagedRows: [PagedRow] {
        let enhancerStore = MangaImageEnhancerStore.shared
        let defaultPortrait = CGSize(width: 800, height: 1200)
        return loadedSections.flatMap { section in
            let sizes = section.images.map { item in
                enhancerStore.pageSizesByKey[MangaImageCache.shared.cacheKey(for: item)] ?? defaultPortrait
            }
            return MangaSpreadLayoutEngine.smartSpreadRows(
                pageSizes: sizes,
                doublePage: effectiveDoublePage,
                rightToLeft: settings.mangaReadingMode == .rightToLeft,
                preserveCoverSingle: enhancerStore.preserveCoverSingle
            ).map { PagedRow(section: section, pages: $0) }
        }
    }

    private var selectedPagedTarget: PageTarget? {
        guard let section = loadedSections.first(where: { $0.chapterIndex == currentChapterIndex }) else { return pagedRows.first?.id }
        return PageTarget(sectionID: section.id, pageIndex: MangaReaderInteraction.spreadAnchor(
            pageIndex: visiblePageIndex, doublePage: effectiveDoublePage
        ))
    }

    /// Each spread keeps its chapter identity; chapter-local page numbers never collide.
    private var pagedMangaContent: some View {
        ZStack {
            if pagedRows.isEmpty {
                ProgressView().tint(palette.accent)
            } else {
                TabView(selection: Binding(
                    get: { selectedPagedTarget },
                    set: { target in
                        guard let target else { return }
                        selectPagedTarget(target)
                    }
                )) {
                    ForEach(pagedRows) { row in
                        pagedSpread(row)
                            .environment(\.layoutDirection, .leftToRight)
                            .tag(Optional(row.id))
                            .onAppear {
                                guard selectedPagedTarget == row.id else { return }
                                handleTileAppear(section: row.section, pageIndex: visiblePageIndex)
                            }
                    }
                }
                .environment(\.layoutDirection, settings.mangaReadingMode == .rightToLeft ? .rightToLeft : .leftToRight)
                .tabViewStyle(.page(indexDisplayMode: .never))
                .ignoresSafeArea()
            }
        }
        .onAppear { prefetchImages(loadedSections.flatMap(\.images)) }
    }

    private func pagedSpread(_ row: PagedRow) -> some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                ForEach(row.pages, id: \.self) { pageIndex in
                    MangaPageTileView(item: row.section.images[pageIndex], palette: palette, onToast: showMangaToast)
                        .frame(width: geometry.size.width / CGFloat(max(1, row.pages.count)))
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .scaleEffect(min(max(zoomScale * gestureScale, 1), 2.8))
            .offset(pageZoom.offset)
            .contentShape(Rectangle())
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { value in
                        guard canCommit(epoch: row.section.epoch), selectedPagedTarget == row.id else { return }
                        gestureScale = value.magnification
                    }
                    .onEnded { value in
                        guard canCommit(epoch: row.section.epoch), selectedPagedTarget == row.id else { return }
                        pageZoom.setScale(zoomScale * value.magnification)
                        pageZoom.pan(to: pageZoom.offset, viewport: geometry.size)
                        gestureScale = 1
                    }
            )
            .highPriorityGesture(
                DragGesture()
                    .onChanged { value in
                        guard canCommit(epoch: row.section.epoch), pageZoom.capturesPan, selectedPagedTarget == row.id else { return }
                        if panOrigin == nil { panOrigin = pageZoom.offset }
                        let origin = panOrigin ?? .zero
                        pageZoom.pan(to: CGSize(width: origin.width + value.translation.width,
                                                height: origin.height + value.translation.height), viewport: geometry.size)
                    }
                    .onEnded { _ in panOrigin = nil },
                including: pageZoom.capturesPan ? .all : .subviews
            )
            .onTapGesture(count: 2) {
                guard canCommit(epoch: row.section.epoch), selectedPagedTarget == row.id else { return }
                withAnimation(.easeInOut(duration: 0.2)) { pageZoom.toggleDoubleTap() }
                gestureScale = 1
                panOrigin = nil
            }
            .onTapGesture {
                guard canCommit(epoch: row.section.epoch) else { return }
                withAnimation(.easeInOut(duration: 0.18)) { showHUD.toggle() }
            }
            .clipped()
        }
    }

    func resetZoom() {
        pageZoom.reset()
        gestureScale = 1
        panOrigin = nil
    }

    private func prefetchImages(_ images: [LegadoProvider.ResolvedMangaImage]) {
        prefetchTask?.cancel()
        let epoch = loads.epoch
        let window = MangaPageLayout.prefetchWindow(current: visiblePageIndex, pageCount: images.count)
        prefetchTask = Task(priority: .utility) {
            for index in window {
                guard canCommit(epoch: epoch), images.indices.contains(index) else { return }
                _ = try? await MangaImageCache.shared.fetchImage(images[index])
            }
        }
    }

    private func chapterDividerBanner(section: LoadedChapterSection) -> some View {
        HStack(spacing: 10) {
            Rectangle().fill(palette.cardBorder).frame(height: 0.7)
            Text("第 \(section.chapterIndex + 1) 话 · \(section.chapterTitle)")
                .font(.bookSerif(size: 12.5, weight: .semibold))
                .foregroundStyle(palette.inkSecondary)
                .lineLimit(1)
            Rectangle().fill(palette.cardBorder).frame(height: 0.7)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(palette.canvasBottom)
    }

    @ViewBuilder
    private var bottomStreamFooter: some View {
        if let err = nextChapterError {
            VStack(spacing: 10) {
                Text("下一话加载失败：\(err.message)")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .multilineTextAlignment(.center)
                Button("重试加载下一话") {
                    nextChapterError = nil
                    Task { await appendNextChapterIfNeeded() }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.accent)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .studyCard(palette, cornerRadius: 999)
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 28)
        } else if loadingNextChapterIndex != nil {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small).tint(palette.accent)
                Text("正在无缝加载下一话…")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 28)
        } else if hasMoreChaptersAfterLastLoaded {
            Color.clear
                .frame(height: 80)
                .onAppear {
                    Task { await appendNextChapterIfNeeded() }
                }
        } else {
            VStack(spacing: 6) {
                Text("— 已滑至最新一话 —")
                    .font(.bookSerif(size: 13.5, weight: .semibold))
                    .foregroundStyle(palette.inkMuted)
                Text(currentChapterTitle)
                    .font(.bookSerif(size: 11.5, weight: .regular))
                    .foregroundStyle(palette.inkMuted.opacity(0.8))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 36)
        }
    }

    private var topHUD: some View {
        let ocrOn = MangaBubbleTranslatorStore.shared.isOverlayEnabled
        let hasActiveSecondaryMode = ocrOn || isGuidedViewEnabled || motionDrama.isActive

        return HStack(spacing: 6) {
            Button {
                if !book.isInBookshelf {
                    showPreviewShelfPrompt = true
                } else {
                    closeMangaReader()
                }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("返回")

            VStack(alignment: .leading, spacing: 2) {
                Text(book.title)
                    .font(.bookSerif(size: 14.5, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(1)
                Text(currentChapterTitle)
                    .font(.bookSerif(size: 11.5, weight: .regular))
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)

            if zoomScale > 1.05 {
                Button {
                    withAnimation { resetZoom() }
                } label: {
                    Text("\(Int(zoomScale * 100))%")
                        .font(.system(.caption2, design: .monospaced).weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(palette.accent.opacity(0.12), in: Capsule())
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("重置缩放")
            }

            if visibleChapterTotalPages > 0 {
                Text("\(min(visiblePageIndex + 1, visibleChapterTotalPages))/\(visibleChapterTotalPages)")
                    .font(.system(.caption2, design: .monospaced).weight(.medium))
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }

            Button {
                showOfflineCache = true
            } label: {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(palette.accent)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isPrivacyLocked)
            .accessibilityLabel("离线缓存")
            .accessibilityIdentifier("manga-offline-cache")

            Menu {
                if book.sourceType == .legadoManga {
                    Button {
                        showSourceSwitch = true
                    } label: {
                        Label("切换漫画书源", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(isPrivacyLocked)

                    Divider()
                }

                Button {
                    let translator = MangaBubbleTranslatorStore.shared
                    withAnimation(AppMotion.snappy) {
                        translator.isOverlayEnabled.toggle()
                    }
                    showMangaToast(translator.isOverlayEnabled ? "已开启生肉气泡翻译（点击译文可对比原文）" : "已关闭生肉气泡翻译")
                } label: {
                    Label(
                        ocrOn ? "关闭生肉气泡翻译" : "生肉气泡翻译",
                        systemImage: ocrOn ? "checkmark.circle.fill" : "text.bubble"
                    )
                }

                Button {
                    withAnimation(AppMotion.snappy) {
                        isGuidedViewEnabled.toggle()
                    }
                    if isGuidedViewEnabled {
                        loadGuidedPanelsForCurrentPage()
                        showMangaToast("已开启智能分镜阅读（点左右边缘切换分镜）")
                    } else {
                        motionDrama.stop()
                        guidedLoadTask?.cancel()
                        showMangaToast("已退出智能分镜阅读")
                    }
                } label: {
                    Label(
                        isGuidedViewEnabled ? "退出智能分镜阅读" : "智能分镜阅读",
                        systemImage: isGuidedViewEnabled ? "checkmark.circle.fill" : "rectangle.split.2x2"
                    )
                }

                Button {
                    toggleMotionDramaMode()
                } label: {
                    Label(
                        motionDrama.isActive ? "退出有声漫剧配音" : "有声漫剧配音",
                        systemImage: motionDrama.isActive ? "checkmark.circle.fill" : "waveform.circle"
                    )
                }

                Divider()

                Button {
                    captureCurrentPageForExcerpt()
                } label: {
                    Label("截取名场面分镜入书房", systemImage: "scissors")
                }
            } label: {
                Image(systemName: hasActiveSecondaryMode ? "ellipsis.circle.fill" : "ellipsis.circle")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(hasActiveSecondaryMode ? palette.accent : palette.inkPrimary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("更多漫画功能")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .liquidGlassSurface(palette, in: Capsule())
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private var bottomHUD: some View {
        VStack(spacing: 4) {
            if visibleChapterTotalPages > 1 {
                let displayPage = Int((scrubbingPageIndex ?? Double(min(max(visiblePageIndex, 0), visibleChapterTotalPages - 1))).rounded())
                HStack(spacing: 10) {
                    Text("\(min(displayPage + 1, visibleChapterTotalPages))/\(visibleChapterTotalPages)")
                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)
                        .fixedSize()
                    Slider(
                        value: Binding(
                            get: { scrubbingPageIndex ?? Double(min(max(visiblePageIndex, 0), visibleChapterTotalPages - 1)) },
                            set: { scrubbingPageIndex = $0 }
                        ),
                        in: 0...Double(visibleChapterTotalPages - 1),
                        step: 1,
                        onEditingChanged: { editing in
                            if !editing, let target = scrubbingPageIndex {
                                scrubbingPageIndex = nil
                                jumpToPage(target)
                            }
                        }
                    )
                    .tint(palette.accent)
                    .accessibilityLabel("本话页码")
                    .accessibilityValue("第 \(displayPage + 1) 页，共 \(visibleChapterTotalPages) 页")
                    .accessibilityIdentifier("manga-page-slider")
                    Text("第 \(currentChapterIndex + 1)/\(max(1, chapters.count)) 话")
                        .font(.system(.caption, design: .monospaced).weight(.medium))
                        .foregroundStyle(palette.inkSecondary)
                        .lineLimit(1)
                        .fixedSize()
                }
                .padding(.horizontal, 6)
            }
            chapterControls
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    private var chapterControls: some View {
        HStack(spacing: 10) {
            Button {
                if currentChapterIndex > 0 {
                    Task { await jumpToChapter(currentChapterIndex - 1) }
                }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(currentChapterIndex > 0 ? palette.inkPrimary : palette.inkMuted)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .disabled(currentChapterIndex <= 0)
            .buttonStyle(.plain)

            Button {
                showTOC = true
            } label: {
                Label("目录", systemImage: "list.bullet")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer(minLength: 4)

            Button {
                let all = MangaReadingMode.allCases
                let next = all[(all.firstIndex(of: settings.mangaReadingMode)! + 1) % all.count]
                if !next.isPaged,
                   let activeSection = loadedSections.first(where: { $0.chapterIndex == currentChapterIndex }) ?? loadedSections.first {
                    let clampedPage = min(max(0, visiblePageIndex), max(0, activeSection.images.count - 1))
                    let target = PageTarget(sectionID: activeSection.id, pageIndex: clampedPage)
                    pendingVerticalRestoreTarget = target
                    scrollTarget = target
                } else {
                    scrollTarget = nil
                }
                settings.mangaReadingMode = next
                scrollResetToken = UUID()
            } label: {
                Image(systemName: settings.mangaReadingMode.systemImage)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.accent)
                    .frame(width: 44, height: 44)
                    .background(palette.accent.opacity(0.12), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("阅读方向（\(settings.mangaReadingMode.label)）")

            Menu {
                ForEach(MangaInkFilterMode.allCases) { mode in
                    Button {
                        MangaImageEnhancerStore.shared.filterMode = mode
                        showMangaToast("已切换漫画画质：\(mode.label)")
                    } label: {
                        Label(mode.label, systemImage: MangaImageEnhancerStore.shared.filterMode == mode ? "checkmark" : mode.systemImage)
                    }
                }
            } label: {
                let activeFilter = MangaImageEnhancerStore.shared.filterMode
                Image(systemName: activeFilter.systemImage)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(activeFilter == .original ? palette.inkPrimary : palette.accent)
                    .frame(width: 44, height: 44)
                    .background(activeFilter == .original ? palette.cardElevated.opacity(0.82) : palette.accent.opacity(0.14), in: Circle())
                    .contentShape(Circle())
            }
            .accessibilityLabel("漫画滤镜与去灰锐化")

            if settings.mangaReadingMode.isPaged {
                Menu {
                    Button {
                        settings.mangaAutoDoublePageInLandscape.toggle()
                        showMangaToast(settings.mangaAutoDoublePageInLandscape ? "已开启横屏自动双页" : "已关闭横屏自动双页")
                    } label: {
                        Label(
                            "横屏自动双页（iPad 推荐）",
                            systemImage: settings.mangaAutoDoublePageInLandscape ? "checkmark.circle.fill" : "circle"
                        )
                    }
                    Button {
                        settings.mangaDoublePageEnabled.toggle()
                        showMangaToast(settings.mangaDoublePageEnabled ? "已始终开启双页跨页" : "已关闭强制双页")
                    } label: {
                        Label(
                            "始终强制双页",
                            systemImage: settings.mangaDoublePageEnabled ? "checkmark.circle.fill" : "circle"
                        )
                    }
                    Divider()
                    Button {
                        MangaImageEnhancerStore.shared.preserveCoverSingle.toggle()
                        let single = MangaImageEnhancerStore.shared.preserveCoverSingle
                        showMangaToast(single ? "已启用跨页 +1 偏移（封面单页对齐）" : "已关闭跨页偏移（第 1-2 页直接配对）")
                    } label: {
                        Label(
                            "双页跨页偏移 (+1 页对齐)",
                            systemImage: MangaImageEnhancerStore.shared.preserveCoverSingle ? "checkmark.circle.fill" : "circle"
                        )
                    }
                } label: {
                    Image(systemName: effectiveDoublePage ? "rectangle.split.2x1" : "rectangle")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(effectiveDoublePage ? palette.accent : palette.inkPrimary)
                        .frame(width: 44, height: 44)
                        .background(effectiveDoublePage ? palette.accent.opacity(0.14) : palette.cardElevated.opacity(0.82), in: Circle())
                        .contentShape(Circle())
                }
                .accessibilityLabel(effectiveDoublePage ? "双页跨页已开启" : "开启双页跨页")
            } else {
                Button {
                    if isAutoScrolling {
                        stopAutoScroll()
                    } else {
                        startAutoScroll()
                        withAnimation(.easeInOut(duration: 0.18)) { showHUD = false }
                    }
                } label: {
                    Image(systemName: isAutoScrolling ? "pause.circle.fill" : "play.circle")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(isAutoScrolling ? palette.accent : palette.inkPrimary)
                        .frame(width: 44, height: 44)
                        .background(isAutoScrolling ? palette.accent.opacity(0.14) : palette.cardElevated.opacity(0.82), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isAutoScrolling ? "停止自动滚动" : "开启条漫自动滚动")
            }

            if visibleChapterTotalPages <= 1 {
                Text("第 \(currentChapterIndex + 1)/\(max(1, chapters.count)) 话")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)
                    .fixedSize()
            }

            Spacer(minLength: 4)

            Button {
                if currentChapterIndex + 1 < chapters.count {
                    Task { await jumpToChapter(currentChapterIndex + 1) }
                }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(currentChapterIndex + 1 < chapters.count ? palette.inkPrimary : palette.inkMuted)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .disabled(currentChapterIndex + 1 >= chapters.count)
            .buttonStyle(.plain)
        }
    }

    private func syncMangaIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = isVisible && (settings.keepScreenAwake || isAutoScrolling) && !isPrivacyLocked
    }

    private func syncMangaVolumeMonitor() {
        if isVisible && !isPrivacyLocked && settings.volumeKeyPagingEnabled && !ttsPlayer.isActive {
            volumeMonitor.onVolumeUp = { stepMangaPage(by: -1) }
            volumeMonitor.onVolumeDown = { stepMangaPage(by: 1) }
            volumeMonitor.start()
        } else {
            volumeMonitor.stop()
        }
    }

    private func stepMangaPage(by delta: Int) {
        guard visibleChapterTotalPages > 0 else { return }
        let step = (settings.mangaReadingMode.isPaged && effectiveDoublePage) ? 2 : 1
        let target = visiblePageIndex + delta * step
        if target >= 0 && target < visibleChapterTotalPages {
            jumpToPage(Double(target))
        } else if delta > 0 && currentChapterIndex + 1 < chapters.count {
            Task { await jumpToChapter(currentChapterIndex + 1) }
        } else if delta < 0 && currentChapterIndex > 0 {
            Task { await jumpToChapter(currentChapterIndex - 1) }
        }
    }

    private func startAutoScroll() {
        stopAutoScroll()
        guard !isPrivacyLocked else { return }
        isAutoScrolling = true
        autoScrollTask = Task {
            while !Task.isCancelled && isAutoScrolling {
                try? await Task.sleep(for: .seconds(max(1.5, autoScrollIntervalSeconds)))
                if Task.isCancelled || !isAutoScrolling || isPrivacyLocked { break }
                if visiblePageIndex + 1 < visibleChapterTotalPages {
                    jumpToPage(Double(visiblePageIndex + 1))
                } else if currentChapterIndex + 1 < chapters.count {
                    await jumpToChapter(currentChapterIndex + 1)
                } else {
                    stopAutoScroll()
                    showMangaToast("已自动滚动至最后一页")
                    break
                }
            }
        }
    }

    private func stopAutoScroll() {
        autoScrollTask?.cancel()
        autoScrollTask = nil
        isAutoScrolling = false
    }

    private func adjustMangaBrightness(verticalTranslation: CGFloat) {
        guard let screen = WindowSceneResolver.screen(for: activeWindowScene) else { return }
        if dragStartBrightness == nil { dragStartBrightness = screen.brightness }
        let base = dragStartBrightness ?? screen.brightness
        let next = min(max(0.02, base - verticalTranslation / 280.0), 1.0)
        screen.brightness = next
        brightnessHUDValue = next
    }

    private func showMangaToast(_ message: String) {
        toastTask?.cancel()
        withAnimation(.easeInOut(duration: 0.18)) { toastMessage = message }
        toastTask = Task {
            try? await Task.sleep(for: .seconds(1.8))
            if !Task.isCancelled {
                withAnimation(.easeInOut(duration: 0.2)) { toastMessage = nil }
            }
        }
    }

    // MARK: - Guided View (Smart Panel-by-Panel Zoom)

    private var guidedMangaContent: some View {
        GeometryReader { geo in
            ZStack {
                palette.canvasBottom.ignoresSafeArea()

                if let image = guidedImage {
                    let activePanel: CGRect = guidedPanels.indices.contains(guidedPanelIndex)
                        ? guidedPanels[guidedPanelIndex]
                        : CGRect(x: 0, y: 0, width: 1, height: 1)
                    let imgAspect = max(0.2, image.size.width / max(1, image.size.height))
                    let viewAspect = max(0.2, geo.size.width / max(1, geo.size.height))
                    let fittedSize: CGSize = imgAspect > viewAspect
                        ? CGSize(width: geo.size.width, height: geo.size.width / imgAspect)
                        : CGSize(width: geo.size.height * imgAspect, height: geo.size.height)

                    let panelW = max(0.18, activePanel.width) * fittedSize.width
                    let panelH = max(0.14, activePanel.height) * fittedSize.height
                    let zoom = min(3.4, max(1.0, min((geo.size.width * 0.92) / panelW, (geo.size.height * 0.84) / panelH)))
                    let dx = (0.5 - activePanel.midX) * fittedSize.width * zoom
                    let dy = (0.5 - activePanel.midY) * fittedSize.height * zoom

                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: fittedSize.width, height: fittedSize.height)
                        .scaleEffect(zoom)
                        .offset(x: dx, y: dy)
                        .animation(.spring(response: 0.42, dampingFraction: 0.86), value: guidedPanelIndex)
                        .animation(.spring(response: 0.42, dampingFraction: 0.86), value: guidedImage)
                } else if isDetectingGuidedPanels {
                    AppLoadingIndicator(text: "正在智能识别本页分镜…")
                } else {
                    Text("当前页暂无可识别图片")
                        .font(.subheadline)
                        .foregroundStyle(palette.inkSecondary)
                }

                HStack(spacing: 0) {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { stepGuidedPanel(by: settings.mangaReadingMode == .rightToLeft ? 1 : -1) }
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { withAnimation(AppMotion.snappy) { showHUD.toggle() } }
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { stepGuidedPanel(by: settings.mangaReadingMode == .rightToLeft ? -1 : 1) }
                }

                if motionDrama.isActive {
                    VStack {
                        Spacer()
                        MangaMotionDramaControlPill(
                            engine: motionDrama,
                            panelIndex: guidedPanelIndex,
                            panelCount: guidedPanels.count,
                            palette: palette,
                            onNextPanel: { stepGuidedPanel(by: 1) },
                            onStop: {
                                motionDrama.stop()
                                showMangaToast("已退出有声漫剧模式")
                            }
                        )
                        .padding(.bottom, showHUD ? 116 : 20)
                    }
                } else if !showHUD && !guidedPanels.isEmpty {
                    VStack {
                        Spacer()
                        HStack(spacing: 8) {
                            Button {
                                stepGuidedPanel(by: -1)
                            } label: {
                                Image(systemName: "chevron.left")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(palette.inkPrimary)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("上一格分镜")

                            Text("分镜 \(guidedPanelIndex + 1)/\(guidedPanels.count) · 第\(visiblePageIndex + 1)页")
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)

                            Button {
                                stepGuidedPanel(by: 1)
                            } label: {
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(palette.accent)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("下一格分镜")
                        }
                        .padding(.horizontal, 6)
                        .liquidGlassSurface(palette, in: Capsule())
                        .padding(.bottom, 20)
                    }
                }
            }
        }
        .ignoresSafeArea()
        .onAppear { loadGuidedPanelsForCurrentPage() }
        .onChange(of: visiblePageIndex) { _, _ in
            if isGuidedViewEnabled { loadGuidedPanelsForCurrentPage() }
        }
        .onChange(of: currentChapterIndex) { _, _ in
            if isGuidedViewEnabled { loadGuidedPanelsForCurrentPage() }
        }
        .onChange(of: guidedPanelIndex) { _, _ in
            triggerMotionDramaForActivePanel()
        }
    }

    private func toggleMotionDramaMode() {
        if motionDrama.isActive {
            motionDrama.stop()
            showMangaToast("已退出有声漫剧模式")
        } else {
            if !isGuidedViewEnabled {
                isGuidedViewEnabled = true
                loadGuidedPanelsForCurrentPage()
            }
            motionDrama.activate {
                stepGuidedPanel(by: 1)
            }
            showHUD = false
            showMangaToast("已开启有声漫剧模式（自动运镜 + 气泡配音）")
            triggerMotionDramaForActivePanel()
        }
    }

    private func triggerMotionDramaForActivePanel() {
        guard motionDrama.isActive,
              let img = guidedImage,
              guidedPanels.indices.contains(guidedPanelIndex),
              let section = loadedSections.first(where: { $0.chapterIndex == currentChapterIndex }) ?? loadedSections.first,
              !section.images.isEmpty else { return }
        let clampedPage = min(max(0, visiblePageIndex), section.images.count - 1)
        let key = MangaImageCache.shared.cacheKey(for: section.images[clampedPage])
        motionDrama.playPanel(
            image: img,
            cacheKey: key,
            panelRect: guidedPanels[guidedPanelIndex],
            rightToLeft: settings.mangaReadingMode == .rightToLeft
        )
    }

    private func captureCurrentPageForExcerpt() {
        guard let section = loadedSections.first(where: { $0.chapterIndex == currentChapterIndex }) ?? loadedSections.first,
              !section.images.isEmpty else {
            showMangaToast("当前页尚未加载完成")
            return
        }
        let clampedPage = min(max(0, visiblePageIndex), section.images.count - 1)
        let item = section.images[clampedPage]
        let isRTL = (settings.mangaReadingMode == .rightToLeft)
        Task {
            guard let img = try? await MangaImageCache.shared.fetchImage(item) else {
                showMangaToast("未能获取当前页原图")
                return
            }
            let panels = await Task.detached(priority: .userInitiated) {
                MangaGuidedViewDetector.detectPanels(in: img, rightToLeft: isRTL)
            }.value
            excerptCapturePanels = panels
            excerptCaptureImage = img
        }
    }

    private func loadGuidedPanelsForCurrentPage() {
        guidedLoadTask?.cancel()
        let token = UUID()
        guidedLoadToken = token
        guard let section = loadedSections.first(where: { $0.chapterIndex == currentChapterIndex }) ?? loadedSections.first,
              !section.images.isEmpty else {
            guidedImage = nil
            guidedPanels = []
            isDetectingGuidedPanels = false
            return
        }
        let clampedPage = min(max(0, visiblePageIndex), section.images.count - 1)
        let item = section.images[clampedPage]
        let isRTL = (settings.mangaReadingMode == .rightToLeft)
        isDetectingGuidedPanels = true
        guidedLoadTask = Task {
            defer {
                if guidedLoadToken == token {
                    isDetectingGuidedPanels = false
                }
            }
            guard let img = try? await MangaImageCache.shared.fetchImage(item),
                  !Task.isCancelled,
                  guidedLoadToken == token else { return }
            let panels = await Task.detached(priority: .userInitiated) {
                MangaGuidedViewDetector.detectPanels(in: img, rightToLeft: isRTL)
            }.value
            guard !Task.isCancelled, guidedLoadToken == token else { return }
            guidedImage = img
            guidedPanels = panels
            guidedPanelIndex = 0
            triggerMotionDramaForActivePanel()
        }
    }

    private func stepGuidedPanel(by delta: Int) {
        let nextPanel = guidedPanelIndex + delta
        if guidedPanels.indices.contains(nextPanel) {
            guidedPanelIndex = nextPanel
        } else if delta > 0 {
            if visiblePageIndex + 1 < visibleChapterTotalPages {
                jumpToPage(Double(visiblePageIndex + 1))
            } else if currentChapterIndex + 1 < chapters.count {
                Task { await jumpToChapter(currentChapterIndex + 1) }
            } else {
                showMangaToast("已浏览至最后一格分镜")
            }
        } else if delta < 0 {
            if visiblePageIndex > 0 {
                jumpToPage(Double(visiblePageIndex - 1))
            } else if currentChapterIndex > 0 {
                Task { await jumpToChapter(currentChapterIndex - 1) }
            }
        }
    }

    private func refreshCachedTOCIndices() {
        cachedTOCTask?.cancel()
        let descriptor = BookDescriptor(book: book)
        let isLocalCBZ = (book.sourceType == .localCBZ)
        let chapterMetas = chapters.map(\.meta)
        if isLocalCBZ {
            cachedTOCIndices = Set(chapterMetas.indices)
            return
        }
        cachedTOCTask = Task {
            let cached = await Task.detached(priority: .userInitiated) {
                var result: Set<Int> = []
                for (pos, meta) in chapterMetas.enumerated() {
                    if Task.isCancelled { return result }
                    if MangaImageCache.shared.cachedChapterImages(for: descriptor, chapter: meta) != nil {
                        result.insert(pos)
                    }
                }
                return result
            }.value
            guard !Task.isCancelled else { return }
            cachedTOCIndices = cached
        }
    }
}
