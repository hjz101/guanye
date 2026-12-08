import SwiftData
import SwiftUI
import UIKit

/// Owns chapter identity for bootstrap and privacy-resume payloads across view reloads.
@MainActor
final class ChapterMediaResources<Resource> {
    private struct Payload {
        let chapterIndex: Int
        let resource: Resource
    }

    private var initial: Payload?
    private var active: Payload?
    private var privacyResume: Payload?

    init(initial: Resource?, chapterIndex: Int) {
        self.initial = initial.map { Payload(chapterIndex: chapterIndex, resource: $0) }
    }

    func bootstrap(at index: Int, use: (Resource) -> Void, resolve: () async -> Void) async {
        let initial = self.initial
        self.initial = nil
        if let initial, initial.chapterIndex == index {
            use(initial.resource)
            return
        }
        if let resumed = takePrivacyResume(at: index) {
            use(resumed)
            return
        }
        await resolve()
    }

    func beginChapter() {
        active = nil
        privacyResume = nil
    }

    func commit(_ resource: Resource, at index: Int) {
        active = Payload(chapterIndex: index, resource: resource)
    }

    func pauseForPrivacy() {
        if let active { privacyResume = active }
        active = nil
    }

    func takePrivacyResume(at index: Int) -> Resource? {
        guard let saved = privacyResume, saved.chapterIndex == index else { return nil }
        privacyResume = nil
        return saved.resource
    }

    func clear() {
        initial = nil
        active = nil
        privacyResume = nil
    }
}

/// Lightweight memory + disk image cache for manga pages with custom Legado anti-hotlink headers.
final class MangaImageCache: @unchecked Sendable {
    static let shared = MangaImageCache()
    private let memory = NSCache<NSString, UIImage>()
    private let flights = SharedMediaFlights<UIImage>()
    private let disk: MediaDiskStore
    private let session: URLSession

    init(directory: URL? = nil, session: URLSession = .shared) {
        self.session = session
        memory.countLimit = 60
        memory.totalCostLimit = 128 * 1024 * 1024
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        disk = MediaDiskStore(directory: directory ?? caches.appendingPathComponent("NovelReader/MangaCache", isDirectory: true)) { $0.pathExtension == "img" }
    }

    private func request(for item: LegadoProvider.ResolvedMangaImage) -> URLRequest {
        var request = URLRequest(url: item.url, timeoutInterval: 25)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.httpShouldHandleCookies = false
        for key in item.headers.keys.sorted() { request.setValue(item.headers[key], forHTTPHeaderField: key) }
        if request.value(forHTTPHeaderField: "User-Agent") == nil {
            request.setValue(
                "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148",
                forHTTPHeaderField: "User-Agent"
            )
        }
        return request
    }

    func cacheKey(for item: LegadoProvider.ResolvedMangaImage) -> String { mediaRequestKey(request(for: item)) }
    func memoryImage(for item: LegadoProvider.ResolvedMangaImage) -> UIImage? { memory.object(forKey: cacheKey(for: item) as NSString) }

    func fetchImage(_ item: LegadoProvider.ResolvedMangaImage) async throws -> UIImage {
        try Task.checkCancellation()
        let request = request(for: item)
        let key = mediaRequestKey(request)
        if let image = memory.object(forKey: key as NSString) { return image }
        return try await flights.value(for: key) { [self] token in
            try token.check()
            if let image = memory.object(forKey: key as NSString) { return image }
            let file = disk.directory.appendingPathComponent(key + ".img")
            if let data = disk.read(file) {
                if let image = Self.decode(data) {
                    try token.commit { memory.setObject(image, forKey: key as NSString, cost: data.count) }
                    return image
                }
                try token.commit { disk.remove(file) }
            }
            let (data, response) = try await session.data(for: request)
            try token.check()
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw NSError(domain: "MangaImageCache", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "图片加载失败（HTTP \(http.statusCode)）"])
            }
            guard let image = Self.decode(data) else {
                throw NSError(domain: "MangaImageCache", code: -1, userInfo: [NSLocalizedDescriptionKey: "无法解码漫画图片"])
            }
            try token.commit {
                _ = try? disk.write(data, to: file)
                memory.setObject(image, forKey: key as NSString, cost: data.count)
            }
            return image
        }
    }

    private static func decode(_ data: Data) -> UIImage? {
        guard let image = UIImage(data: data) else { return nil }
        return image.preparingForDisplay() ?? image
    }

    func clearCache() {
        flights.clear { memory.removeAllObjects(); disk.clear() }
    }
}

/// Native continuous infinite-scroll vertical webtoon manga reader (`bookSourceType == 2` or image-dominant aggregate chapters).
/// Scrolling down automatically appends the next chapter seamlessly below the current one—no tapping "Next Chapter" required.
struct MangaReaderView: View {
    private struct LoadedChapterSection: Identifiable, Equatable {
        let id = UUID()
        let epoch: UUID
        let chapterIndex: Int
        let chapterTitle: String
        let images: [LegadoProvider.ResolvedMangaImage]
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPrivacyLocked) private var appPrivacyLocked
    @Environment(ThemeManager.self) private var themeManager
    @Environment(TTSPlayer.self) private var ttsPlayer
    @Environment(ReaderSettingsStore.self) private var settings
    @Query private var sourceRecords: [BookSourceRecord]

    let book: Book
    var chapterResolver: ((BookDescriptor) async throws -> [ChapterMeta])? = nil
    @State private var resources: ChapterMediaResources<[LegadoProvider.ResolvedMangaImage]>

    init(book: Book, initialImages: [LegadoProvider.ResolvedMangaImage]? = nil, chapterResolver: ((BookDescriptor) async throws -> [ChapterMeta])? = nil) {
        self.book = book
        self.chapterResolver = chapterResolver
        _resources = State(initialValue: ChapterMediaResources(
            initial: initialImages.flatMap { $0.isEmpty ? nil : $0 }, chapterIndex: book.currentChapterIndex
        ))
    }

    @State private var chapters: [Chapter] = []
    @State private var loadedSections: [LoadedChapterSection] = []
    @State private var currentChapterIndex: Int = 0
    @State private var visiblePageIndex: Int = 0
    @State private var visibleChapterTotalPages: Int = 0
    @State private var isLoadingInitial = true
    @State private var initialErrorMessage: String?
    @State private var loadingNextChapterIndex: Int? = nil
    @State private var nextChapterError: (chapterIndex: Int, message: String)? = nil
    @State private var showHUD = true
    @State private var showTOC = false
    @State private var zoomScale: CGFloat = 1.0
    @State private var gestureScale: CGFloat = 1.0
    @State private var scrollResetToken = UUID()
    @State private var prefetchTask: Task<Void, Never>?
    @State private var loads = MediaLoadSession()
    @State private var isVisible = false
    @State private var privacyRequiresReload = false
    @State private var loadPrivacyGeneration: UInt64?

    private var isPrivacyLocked: Bool { appPrivacyLocked || ttsPlayer.isPrivacyLocked }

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
        let epoch = loads.begin()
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

    // MARK: - Continuous Stream Loading & Progress Tracking

    private func pauseForPrivacyLock() {
        privacyRequiresReload = true
        resources.pauseForPrivacy()
        _ = loads.begin()
        prefetchTask?.cancel()
        prefetchTask = nil
        loadingNextChapterIndex = nil
        isLoadingInitial = false
    }

    private func beginLoad() -> UUID {
        loadPrivacyGeneration = ttsPlayer.privacyGeneration
        return loads.begin()
    }

    private var hasCurrentPrivacyGeneration: Bool {
        loadPrivacyGeneration == ttsPlayer.privacyGeneration
    }

    private func canCommit(epoch: UUID) -> Bool {
        isVisible && !isPrivacyLocked && !privacyRequiresReload && hasCurrentPrivacyGeneration
            && loads.isCurrent(epoch) && !Task.isCancelled
    }

    private func resolveProvider() -> LegadoProvider? {
        guard let rec = sourceRecords.first(where: { $0.sourceURL == book.sourceIdentifier }),
              let src = rec.parsedSource else {
            return nil
        }
        return LegadoProvider(source: src)
    }

    private func handleTileAppear(section: LoadedChapterSection, pageIndex: Int) {
        guard canCommit(epoch: section.epoch), loadedSections.contains(where: { $0.id == section.id }) else { return }
        visiblePageIndex = pageIndex
        visibleChapterTotalPages = section.images.count

        if currentChapterIndex != section.chapterIndex {
            currentChapterIndex = section.chapterIndex
            resources.commit(section.images, at: section.chapterIndex)
            persistProgress(chapterIndex: section.chapterIndex)
        }

        // Seamless infinite scroll: when reaching the last 3 pages of the final loaded chapter,
        // automatically append the next chapter directly into `loadedSections`!
        if section.chapterIndex == loadedSections.last?.chapterIndex,
           pageIndex >= max(0, section.images.count - 3) {
            Task { await appendNextChapterIfNeeded() }
        }
    }

    private func persistProgress(chapterIndex: Int) {
        guard isVisible, !isPrivacyLocked, !privacyRequiresReload, hasCurrentPrivacyGeneration else { return }
        book.currentChapterIndex = chapterIndex
        book.lastReadAt = .now
        if book.unreadUpdateCount > 0 { book.unreadUpdateCount = 0 }
        try? modelContext.save()
    }

    private func bootstrap() async {
        guard isVisible, !isPrivacyLocked, !privacyRequiresReload, !Task.isCancelled else { return }
        let epoch = beginLoad()
        chapters = book.sortedChapters
        currentChapterIndex = min(max(book.currentChapterIndex, 0), max(0, chapters.count - 1))

        let fetchChapters = chapterResolver ?? resolveProvider().map { provider in
            { (descriptor: BookDescriptor) in try await provider.fetchChapters(for: descriptor) }
        }
        if chapters.isEmpty, let fetchChapters {
            isLoadingInitial = true
            var failed = false
            await loads.load(epoch: epoch, resolve: {
                try await fetchChapters(BookDescriptor(book: book))
            }, success: { metas in
                guard canCommit(epoch: epoch) else { return }
                for m in metas {
                    let ch = Chapter(index: m.index, title: m.title, url: m.url, book: book)
                    modelContext.insert(ch)
                }
                book.totalChapters = metas.count
                try? modelContext.save()
                chapters = book.sortedChapters
                currentChapterIndex = min(max(book.currentChapterIndex, 0), max(0, chapters.count - 1))
            }, failure: { error in
                guard canCommit(epoch: epoch) else { return }
                failed = true
                initialErrorMessage = "目录加载失败：\(error.localizedDescription)"
                isLoadingInitial = false
            })
            guard !failed, canCommit(epoch: epoch) else { return }
        }

        guard canCommit(epoch: epoch) else { return }
        await resources.bootstrap(at: currentChapterIndex, use: { images in
            let title = chapters.indices.contains(currentChapterIndex) ? chapters[currentChapterIndex].title : book.title
            commitChapter(images, index: currentChapterIndex, title: title, epoch: epoch)
        }, resolve: {
            await jumpToChapter(currentChapterIndex)
        })
    }

    /// Resets the continuous stream cleanly to `index` (used on initial open, TOC jump, or HUD prev/next tap).
    private func jumpToChapter(_ index: Int) async {
        guard isVisible, !isPrivacyLocked, !privacyRequiresReload, !Task.isCancelled else { return }
        resources.beginChapter()
        let epoch = beginLoad()
        prefetchTask?.cancel()
        prefetchTask = nil
        loadedSections = []
        loadingNextChapterIndex = nil
        nextChapterError = nil
        initialErrorMessage = nil
        guard chapters.indices.contains(index) else {
            isLoadingInitial = false
            initialErrorMessage = "当前漫画暂无可用章节"
            return
        }
        guard let provider = resolveProvider() else {
            isLoadingInitial = false
            initialErrorMessage = "未找到对应的漫画书源"
            return
        }

        currentChapterIndex = index
        visiblePageIndex = 0
        zoomScale = 1.0
        isLoadingInitial = true

        let ch = chapters[index]
        let meta = ChapterMeta(index: ch.index, title: ch.title, url: ch.url)
        await loads.load(epoch: epoch, resolve: {
            try await provider.fetchMangaImages(for: BookDescriptor(book: book), chapter: meta)
        }, success: { resolved in
            commitChapter(resolved, index: index, title: ch.title, epoch: epoch)
        }, failure: { error in
            guard canCommit(epoch: epoch) else { return }
            initialErrorMessage = error.localizedDescription
            isLoadingInitial = false
        })
    }

    private func commitChapter(_ images: [LegadoProvider.ResolvedMangaImage], index: Int, title: String, epoch: UUID) {
        guard canCommit(epoch: epoch) else { return }
        resources.commit(images, at: index)
        loadedSections = [LoadedChapterSection(epoch: epoch, chapterIndex: index, chapterTitle: title, images: images)]
        currentChapterIndex = index
        visibleChapterTotalPages = images.count
        scrollResetToken = UUID()
        isLoadingInitial = false
        persistProgress(chapterIndex: index)
        prewarmImages(Array(images.prefix(4)), epoch: epoch)
    }

    /// Seamlessly appends the chapter immediately following `loadedSections.last` for uninterrupted vertical scrolling.
    private func appendNextChapterIfNeeded() async {
        guard isVisible, !isPrivacyLocked, !privacyRequiresReload, hasCurrentPrivacyGeneration, loadingNextChapterIndex == nil,
              let lastLoaded = loadedSections.last else { return }
        let epoch = loads.epoch
        guard lastLoaded.epoch == epoch, !Task.isCancelled else { return }
        let nextIdx = lastLoaded.chapterIndex + 1
        guard chapters.indices.contains(nextIdx),
              !loadedSections.contains(where: { $0.chapterIndex == nextIdx }),
              let provider = resolveProvider() else { return }

        loadingNextChapterIndex = nextIdx
        nextChapterError = nil

        let ch = chapters[nextIdx]
        let meta = ChapterMeta(index: ch.index, title: ch.title, url: ch.url)
        await loads.load(epoch: epoch, resolve: {
            try await provider.fetchMangaImages(for: BookDescriptor(book: book), chapter: meta)
        }, success: { resolved in
            guard canCommit(epoch: epoch),
                  loadedSections.last?.id == lastLoaded.id, loadedSections.last?.chapterIndex == nextIdx - 1 else { return }
            if !loadedSections.contains(where: { $0.chapterIndex == nextIdx }) {
                loadedSections.append(LoadedChapterSection(epoch: epoch, chapterIndex: nextIdx, chapterTitle: ch.title, images: resolved))
                // Cap memory footprint on ultra-long binges by keeping the latest 8 chapters in view hierarchy
                if loadedSections.count > 8 {
                    loadedSections.removeFirst(loadedSections.count - 8)
                }
            }
            loadingNextChapterIndex = nil
            prewarmImages(Array(resolved.prefix(4)), epoch: epoch)
        }, failure: { error in
            guard canCommit(epoch: epoch),
                  loadedSections.last?.id == lastLoaded.id, loadingNextChapterIndex == nextIdx else { return }
            loadingNextChapterIndex = nil
            nextChapterError = (nextIdx, error.localizedDescription)
        })
    }

    private func prewarmImages(_ items: [LegadoProvider.ResolvedMangaImage], epoch: UUID) {
        prefetchTask?.cancel()
        guard !items.isEmpty, canCommit(epoch: epoch) else { return }
        prefetchTask = Task(priority: .utility) {
            for item in items {
                guard canCommit(epoch: epoch) else { return }
                _ = try? await MangaImageCache.shared.fetchImage(item)
            }
        }
    }
}

private struct MangaPageTileView: View {
    let item: LegadoProvider.ResolvedMangaImage
    let palette: AppSkinPalette

    @State private var loadedImage: UIImage?
    @State private var loadError: String?
    @State private var loadedKey: String?
    @State private var loads = MediaLoadSession()
    @State private var retryTask: Task<Void, Never>?

    private var requestKey: String { MangaImageCache.shared.cacheKey(for: item) }

    var body: some View {
        Group {
            if loadedKey == requestKey, let img = loadedImage {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity)
            } else if loadedKey == requestKey, let loadError {
                VStack(spacing: 8) {
                    Image(systemName: "photo")
                        .font(.title3)
                        .foregroundStyle(palette.inkMuted)
                    Text("第 \(item.index + 1) 页加载失败：\(loadError)")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .multilineTextAlignment(.center)
                    Button("重试") {
                        retryTask?.cancel()
                        retryTask = Task { await load() }
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.accent)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 220)
                .background(palette.cardElevated)
            } else {
                VStack(spacing: 8) {
                    ProgressView()
                        .tint(palette.accent)
                    Text("第 \(item.index + 1) 页")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(palette.inkMuted)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 360)
                .background(palette.cardSurface.opacity(0.6))
            }
        }
        .task(id: requestKey) {
            await load()
        }
        .onDisappear {
            _ = loads.begin()
            retryTask?.cancel()
            retryTask = nil
        }
    }

    private func load() async {
        guard !Task.isCancelled else { return }
        let epoch = loads.begin()
        let key = requestKey
        loadedKey = key
        loadedImage = nil
        loadError = nil
        if let hit = MangaImageCache.shared.memoryImage(for: item) {
            loadedImage = hit
            return
        }
        await loads.load(epoch: epoch, resolve: {
            try await MangaImageCache.shared.fetchImage(item)
        }, success: { image in
            loadedImage = image
        }, failure: { error in
            loadError = error.localizedDescription
        })
    }
}
