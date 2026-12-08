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
    @Environment(\.modelContext) var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPrivacyLocked) var appPrivacyLocked
    @Environment(ThemeManager.self) private var themeManager
    @Environment(TTSPlayer.self) var ttsPlayer
    @Environment(ReaderSettingsStore.self) private var settings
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
    @State var zoomScale: CGFloat = 1.0
    @State private var gestureScale: CGFloat = 1.0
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

                                ForEach(section.images) { item in
                                    MangaPageTileView(item: item, palette: palette)
                                        .onAppear {
                                            handleTileAppear(section: section, pageIndex: item.index)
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
                                gestureScale = value.magnification
                            }
                            .onEnded { value in
                                zoomScale = min(max(zoomScale * value.magnification, 1.0), 2.8)
                                gestureScale = 1.0
                            }
                    )
                    .onTapGesture(count: 2) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            zoomScale = zoomScale > 1.2 ? 1.0 : 2.0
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
        .statusBarHidden(!showHUD)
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
        .task {
            guard !Task.isCancelled else { return }
            isVisible = true
            guard !isPrivacyLocked else { privacyRequiresReload = true; return }
            await bootstrap()
        }
        .onChange(of: isPrivacyLocked, initial: true) { _, locked in
            guard locked else { return }
            pauseForPrivacyLock()
        }
        .onChange(of: ttsPlayer.privacyGeneration) { _, _ in
            pauseForPrivacyLock()
        }
        .onDisappear {
            isVisible = false
            _ = loads.begin()
            loadingNextChapterIndex = nil
            resources.clear()
            prefetchTask?.cancel()
            prefetchTask = nil
        }
    }

    /// Page-by-page reading for Japanese-style right-to-left and left-to-right modes.
    /// The vertical webtoon path above stays untouched; both share `handleTileAppear` for progress.
    private var pagedMangaContent: some View {
        let images = loadedSections.flatMap(\.images)
        let rows = MangaPageLayout.rows(
            pageCount: images.count,
            doublePage: settings.mangaDoublePageEnabled,
            rightToLeft: settings.mangaReadingMode == .rightToLeft
        )
        let indices = Array(rows.indices)
        return ZStack {
            if rows.isEmpty {
                ProgressView().tint(palette.accent)
            } else {
                TabView(selection: Binding(
                    get: { min(max(0, visiblePageIndex), max(0, images.count - 1)) },
                    set: { newValue in
                        visiblePageIndex = newValue
                        if let item = images.indices.contains(newValue) ? images[newValue] : nil,
                           let section = loadedSections.first(where: { $0.images.contains(item) }) {
                            handleTileAppear(section: section, pageIndex: item.index)
                        }
                    }
                )) {
                    ForEach(indices, id: \.self) { rowIndex in
                        HStack(spacing: 0) {
                            ForEach(rows[rowIndex], id: \.self) { pageIndex in
                                if images.indices.contains(pageIndex) {
                                    MangaPageTileView(item: images[pageIndex], palette: palette)
                                        .onAppear {
                                            if let section = loadedSections.first(where: { $0.images.contains(images[pageIndex]) }) {
                                                handleTileAppear(section: section, pageIndex: images[pageIndex].index)
                                            }
                                        }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .tag(rows[rowIndex].first ?? 0)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .ignoresSafeArea()
            }

            // Lightweight prefetch progress strip at the top, visible while images are fetched.
            if prefetchTask != nil, visibleChapterTotalPages > 0 {
                VStack {
                    ProgressView(value: Double(min(visiblePageIndex + 1, visibleChapterTotalPages)),
                                 total: Double(max(1, visibleChapterTotalPages)))
                        .tint(palette.accent)
                        .padding(.horizontal, 20)
                    Spacer()
                }
                .padding(.top, 54)
            }
        }
        .onAppear {
            prefetchImages(images)
        }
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
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted.opacity(0.8))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 36)
        }
    }

    private var topHUD: some View {
        HStack(spacing: 12) {
            Button {
                dismiss()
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
                    .font(.caption2)
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)
            }

            Spacer()

            if zoomScale > 1.05 {
                Button {
                    withAnimation { zoomScale = 1.0 }
                } label: {
                    Text("\(Int(zoomScale * 100))%")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(palette.accent.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            if visibleChapterTotalPages > 0 {
                Text("\(min(visiblePageIndex + 1, visibleChapterTotalPages))/\(visibleChapterTotalPages)")
                    .font(.caption2.monospacedDigit().weight(.medium))
                    .foregroundStyle(palette.inkSecondary)
                    .padding(.trailing, 4)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: 0.8))
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private var bottomHUD: some View {
        HStack(spacing: 14) {
            Button {
                if currentChapterIndex > 0 {
                    Task { await jumpToChapter(currentChapterIndex - 1) }
                }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(currentChapterIndex > 0 ? palette.inkPrimary : palette.inkMuted)
                    .frame(width: 34, height: 34)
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
                .font(.caption.monospacedDigit())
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
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: 0.8))
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
    }
}
