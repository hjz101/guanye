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
    @Query var sourceRecords: [BookSourceRecord]

    let book: Book
    var chapterResolver: ((BookDescriptor) async throws -> [ChapterMeta])? = nil
    @State var resources: ChapterMediaResources<[LegadoProvider.ResolvedMangaImage]>

    init(book: Book, initialImages: [LegadoProvider.ResolvedMangaImage]? = nil, chapterResolver: ((BookDescriptor) async throws -> [ChapterMeta])? = nil) {
        self.book = book
        self.chapterResolver = chapterResolver
        _resources = State(initialValue: ChapterMediaResources(
            initial: initialImages.flatMap { $0.isEmpty ? nil : $0 }, chapterIndex: book.currentChapterIndex
        ))
    }

    @State var chapters: [Chapter] = []
    @State var loadedSections: [LoadedChapterSection] = []
    @State var currentChapterIndex: Int = 0
    @State var visiblePageIndex: Int = 0
    @State var visibleChapterTotalPages: Int = 0
    @State var isLoadingInitial = true
    @State var initialErrorMessage: String?
    @State var loadingNextChapterIndex: Int? = nil
    @State var nextChapterError: (chapterIndex: Int, message: String)? = nil
    @State private var showHUD = true
    @State private var showTOC = false
    @State private var showOfflineCache = false
    @State private var mangaReadRecorder = ReadingIntervalRecorder()
    @State private var previewAutoAdd = PreviewAutoAddTimer()
    @State private var showPreviewShelfPrompt = false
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
        ZStack {
            palette.canvasBottom.ignoresSafeArea()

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
                VStack(spacing: 12) {
                    ProgressView()
                        .tint(palette.accent)
                    Text("正在解析本话漫画图片…")
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                }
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
            } else if settings.mangaReadingMode.isPaged {
                pagedMangaContent
            } else {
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
                                    MangaPageTileView(item: item, palette: palette)
                                        .id(PageTarget(sectionID: section.id, pageIndex: pageIndex))
                                        .onAppear {
                                            handleTileAppear(section: section, pageIndex: pageIndex)
                                        }
                                }
                            }

                            // Continuous auto-load tail sentinel
                            bottomStreamFooter
                        }
                        .frame(width: UIScreen.main.bounds.width * max(1.0, min(zoomScale * gestureScale, 2.8)))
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
                    .onChange(of: scrollResetToken) { _, _ in
                        proxy.scrollTo("manga-top", anchor: .top)
                    }
                    .onChange(of: scrollRequestToken) { _, _ in
                        guard let target = scrollTarget, canCommit(epoch: loads.epoch) else { return }
                        proxy.scrollTo(target, anchor: .top)
                    }
                }
                .ignoresSafeArea()
            }

            // Floating Frosted Capsule HUD
            if showHUD {
                VStack {
                    topHUD
                    Spacer()
                    bottomHUD
                }
                .transition(.opacity)
            }
        }
        .eyeCareDisplay(eyeCare, surface: .reader)
        .statusBarHidden(!showHUD)
        .onChange(of: settings.mangaReadingMode) { _, _ in resetZoom() }
        .onChange(of: settings.mangaDoublePageEnabled) { _, _ in resetZoom() }
        .sheet(isPresented: $showTOC) {
            ReaderTOCView(
                chapters: chapters,
                currentChapterIndex: currentChapterIndex,
                isAudioBook: false
            ) { idx in
                showTOC = false
                Task { await jumpToChapter(idx) }
            }
        }
        .sheet(isPresented: $showOfflineCache) {
            MangaOfflineCacheSheet(book: book, currentPosition: currentChapterIndex,
                                   currentImages: loadedSections.first(where: { $0.chapterIndex == currentChapterIndex })?.images ?? [])
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .task {
            guard !Task.isCancelled else { return }
            isVisible = true
            guard !isPrivacyLocked else { privacyRequiresReload = true; return }
            mangaReadRecorder.begin(bookID: book.id, bookTitle: book.title, at: .now)
            syncMangaPreviewAutoAdd()
            await bootstrap()
        }
        .onChange(of: isPrivacyLocked, initial: true) { _, locked in
            if locked {
                mangaReadRecorder.suspend(at: .now)
                previewAutoAdd.pause()
                pauseForPrivacyLock()
            } else if isVisible {
                mangaReadRecorder.begin(bookID: book.id, bookTitle: book.title, at: .now)
                syncMangaPreviewAutoAdd()
            }
        }
        .onChange(of: scenePhase) { _, _ in
            syncMangaPreviewAutoAdd()
        }
        .onChange(of: ttsPlayer.privacyGeneration) { _, _ in
            previewAutoAdd.pause()
            pauseForPrivacyLock()
        }
        .onDisappear {
            isVisible = false
            previewAutoAdd.pause()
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
        }
        .alert("是否加入书架？", isPresented: $showPreviewShelfPrompt) {
            Button("加入书架") {
                previewAutoAdd.stop(clearAccumulatedFor: book.id)
                BookshelfPreviewCoordinator.promoteToBookshelf(book, in: modelContext)
                dismiss()
            }
            Button("不加入", role: .destructive) {
                previewAutoAdd.stop(clearAccumulatedFor: book.id)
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

    private func syncMangaPreviewAutoAdd() {
        if isVisible && !isPrivacyLocked && scenePhase == .active {
            previewAutoAdd.start(book: book, modelContext: modelContext)
        } else {
            previewAutoAdd.pause()
        }
    }

    private var pagedRows: [PagedRow] {
        loadedSections.flatMap { section in
            MangaPageLayout.rows(pageCount: section.images.count,
                                 doublePage: settings.mangaDoublePageEnabled,
                                 rightToLeft: settings.mangaReadingMode == .rightToLeft)
                .map { PagedRow(section: section, pages: $0) }
        }
    }

    private var selectedPagedTarget: PageTarget? {
        guard let section = loadedSections.first(where: { $0.chapterIndex == currentChapterIndex }) else { return pagedRows.first?.id }
        return PageTarget(sectionID: section.id, pageIndex: MangaReaderInteraction.spreadAnchor(
            pageIndex: visiblePageIndex, doublePage: settings.mangaDoublePageEnabled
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
                            .tag(Optional(row.id))
                            .onAppear {
                                guard selectedPagedTarget == row.id else { return }
                                handleTileAppear(section: row.section, pageIndex: visiblePageIndex)
                            }
                    }
                }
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
                    MangaPageTileView(item: row.section.images[pageIndex], palette: palette)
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
        HStack(spacing: 12) {
            Button {
                if !book.isInBookshelf {
                    showPreviewShelfPrompt = true
                } else {
                    dismiss()
                }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)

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

            Spacer()

            Button {
                showOfflineCache = true
            } label: {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(palette.accent)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .disabled(isPrivacyLocked)
            .accessibilityLabel("离线缓存")
            .accessibilityIdentifier("manga-offline-cache")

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
                }
                .buttonStyle(.plain)
            }

            if visibleChapterTotalPages > 0 {
                Text("\(min(visiblePageIndex + 1, visibleChapterTotalPages))/\(visibleChapterTotalPages)")
                    .font(.system(.caption2, design: .monospaced).weight(.medium))
                    .foregroundStyle(palette.inkSecondary)
                    .padding(.trailing, 4)
            }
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
                HStack(spacing: 10) {
                    Text("\(min(visiblePageIndex + 1, visibleChapterTotalPages))/\(visibleChapterTotalPages)")
                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                        .foregroundStyle(palette.inkSecondary)
                    Slider(value: Binding(
                        get: { Double(min(max(visiblePageIndex, 0), visibleChapterTotalPages - 1)) },
                        set: { jumpToPage($0) }
                    ), in: 0...Double(visibleChapterTotalPages - 1), step: 1)
                    .tint(palette.accent)
                    .accessibilityLabel("本话页码")
                    .accessibilityValue("第 \(visiblePageIndex + 1) 页，共 \(visibleChapterTotalPages) 页")
                    .accessibilityIdentifier("manga-page-slider")
                }
                .padding(.horizontal, 10)
            }
            chapterControls
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
    }

    private var chapterControls: some View {
        HStack(spacing: 14) {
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
            }
            .buttonStyle(.plain)

            Spacer()

            Button {
                let all = MangaReadingMode.allCases
                let next = all[(all.firstIndex(of: settings.mangaReadingMode)! + 1) % all.count]
                settings.mangaReadingMode = next
                scrollResetToken = UUID()
            } label: {
                Image(systemName: settings.mangaReadingMode.systemImage)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.accent)
                    .frame(width: 34, height: 34)
                    .background(palette.accent.opacity(0.12), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("阅读方向（\(settings.mangaReadingMode.label)）")

            if settings.mangaReadingMode.isPaged {
                Button {
                    settings.mangaDoublePageEnabled.toggle()
                } label: {
                    Image(systemName: settings.mangaDoublePageEnabled ? "rectangle.split.2x1" : "rectangle")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .frame(width: 34, height: 34)
                        .background(palette.cardElevated.opacity(0.82), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(settings.mangaDoublePageEnabled ? "关闭双页跨页" : "开启双页跨页")
            }

            Text("第 \(currentChapterIndex + 1)/\(max(1, chapters.count)) 话")
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(palette.inkSecondary)

            Spacer()

            Button {
                if currentChapterIndex + 1 < chapters.count {
                    Task { await jumpToChapter(currentChapterIndex + 1) }
                }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(currentChapterIndex + 1 < chapters.count ? palette.inkPrimary : palette.inkMuted)
                    .frame(width: 34, height: 34)
            }
            .disabled(currentChapterIndex + 1 >= chapters.count)
            .buttonStyle(.plain)
        }
    }
}
