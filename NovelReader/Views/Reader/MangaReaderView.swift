import SwiftData
import SwiftUI
import UIKit

/// Lightweight memory + disk image cache for manga pages with custom Legado anti-hotlink headers.
final class MangaImageCache: @unchecked Sendable {
    static let shared = MangaImageCache()

    private let memCache = NSCache<NSString, UIImage>()
    private let diskDir: URL

    private init() {
        memCache.countLimit = 40
        memCache.totalCostLimit = 96 * 1024 * 1024
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        diskDir = caches.appendingPathComponent("NovelReader/MangaCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: diskDir, withIntermediateDirectories: true)
    }

    func cachedImage(for url: URL) -> UIImage? {
        let key = cacheKey(for: url)
        if let hit = memCache.object(forKey: key as NSString) {
            return hit
        }
        let fileURL = diskDir.appendingPathComponent(key)
        guard let data = try? Data(contentsOf: fileURL),
              let img = UIImage(data: data) else {
            return nil
        }
        memCache.setObject(img, forKey: key as NSString, cost: data.count)
        return img
    }

    func fetchImage(_ item: LegadoProvider.ResolvedMangaImage) async throws -> UIImage {
        if let hit = cachedImage(for: item.url) {
            return hit
        }
        var request = URLRequest(url: item.url, timeoutInterval: 25)
        for (k, v) in item.headers {
            request.setValue(v, forHTTPHeaderField: k)
        }
        if request.value(forHTTPHeaderField: "User-Agent") == nil {
            request.setValue(
                "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148",
                forHTTPHeaderField: "User-Agent"
            )
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw NSError(domain: "MangaImageCache", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "图片加载失败（HTTP \(http.statusCode)）"])
        }
        guard let img = UIImage(data: data) else {
            throw NSError(domain: "MangaImageCache", code: -1, userInfo: [NSLocalizedDescriptionKey: "无法解码漫画图片"])
        }
        let key = cacheKey(for: item.url)
        memCache.setObject(img, forKey: key as NSString, cost: data.count)
        let fileURL = diskDir.appendingPathComponent(key)
        try? data.write(to: fileURL, options: .atomic)
        return img
    }

    private func cacheKey(for url: URL) -> String {
        let raw = url.absoluteString
        var hash: UInt64 = 14695981039346656037
        for byte in raw.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return String(format: "m_%016llx.img", hash)
    }
}

/// Native vertical webtoon manga reader (`bookSourceType == 2` or image-dominant aggregate chapters).
/// Supports seamless vertical strip scrolling, pinch/double-tap zoom, custom Legado image headers,
/// next-chapter image prefetching, and floating frosted capsule HUD.
struct MangaReaderView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager
    @Query private var sourceRecords: [BookSourceRecord]

    let book: Book
    var initialImages: [LegadoProvider.ResolvedMangaImage]? = nil

    @State private var chapters: [Chapter] = []
    @State private var currentChapterIndex: Int = 0
    @State private var images: [LegadoProvider.ResolvedMangaImage] = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var showHUD = true
    @State private var showTOC = false
    @State private var zoomScale: CGFloat = 1.0
    @State private var gestureScale: CGFloat = 1.0
    @State private var visiblePageIndex: Int = 0
    @State private var prefetchTask: Task<Void, Never>?

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var currentChapterTitle: String {
        guard chapters.indices.contains(currentChapterIndex) else { return book.title }
        return chapters[currentChapterIndex].title
    }

    var body: some View {
        ZStack {
            palette.canvasBottom.ignoresSafeArea()

            if isLoading && images.isEmpty {
                VStack(spacing: 12) {
                    ProgressView()
                        .tint(palette.accent)
                    Text("正在解析本话漫画图片…")
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                }
            } else if let errorMessage, images.isEmpty {
                VStack(spacing: 14) {
                    Image(systemName: "photo.badge.exclamationmark")
                        .font(.largeTitle)
                        .foregroundStyle(palette.accent)
                    Text(errorMessage)
                        .font(.subheadline)
                        .foregroundStyle(palette.inkPrimary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                    Button("重试加载") {
                        Task { await loadChapter(at: currentChapterIndex) }
                    }
                    .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                }
            } else {
                ScrollViewReader { proxy in
                    ScrollView([.vertical, zoomScale > 1.01 ? .horizontal : []], showsIndicators: false) {
                        LazyVStack(spacing: 0) {
                            Color.clear.frame(height: 1).id("manga-top")

                            ForEach(images) { item in
                                MangaPageTileView(item: item, palette: palette)
                                    .onAppear {
                                        visiblePageIndex = item.index
                                        if item.index >= max(0, images.count - 3) {
                                            scheduleNextChapterPrefetch()
                                        }
                                    }
                            }

                            // End-of-chapter footer strip
                            VStack(spacing: 14) {
                                Text("本话完 · \(currentChapterTitle)")
                                    .font(.bookSerif(size: 15, weight: .semibold))
                                    .foregroundStyle(palette.inkSecondary)

                                HStack(spacing: 12) {
                                    if currentChapterIndex > 0 {
                                        Button {
                                            Task {
                                                await loadChapter(at: currentChapterIndex - 1)
                                                proxy.scrollTo("manga-top", anchor: .top)
                                            }
                                        } label: {
                                            Label("上一话", systemImage: "chevron.left")
                                                .font(.subheadline.weight(.medium))
                                                .foregroundStyle(palette.inkPrimary)
                                                .padding(.horizontal, 18)
                                                .padding(.vertical, 10)
                                                .studyCard(palette, cornerRadius: 999)
                                        }
                                        .buttonStyle(.plain)
                                    }

                                    if currentChapterIndex + 1 < chapters.count {
                                        Button {
                                            Task {
                                                await loadChapter(at: currentChapterIndex + 1)
                                                proxy.scrollTo("manga-top", anchor: .top)
                                            }
                                        } label: {
                                            Label("下一话", systemImage: "chevron.right")
                                        }
                                        .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 36)
                        }
                        .frame(width: UIScreen.main.bounds.width * max(1.0, min(zoomScale * gestureScale, 2.8)))
                    }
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
                Task { await loadChapter(at: idx) }
            }
        }
        .task {
            await bootstrap()
        }
        .onDisappear {
            prefetchTask?.cancel()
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

            if !images.isEmpty {
                Text("\(min(visiblePageIndex + 1, images.count))/\(images.count)")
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
                    Task { await loadChapter(at: currentChapterIndex - 1) }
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

            Text("第 \(currentChapterIndex + 1)/\(max(1, chapters.count)) 话")
                .font(.caption.monospacedDigit())
                .foregroundStyle(palette.inkSecondary)

            Spacer()

            Button {
                if currentChapterIndex + 1 < chapters.count {
                    Task { await loadChapter(at: currentChapterIndex + 1) }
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

    // MARK: - Data Loading

    private func resolveProvider() -> LegadoProvider? {
        guard let rec = sourceRecords.first(where: { $0.sourceURL == book.sourceIdentifier }),
              let src = rec.parsedSource else {
            return nil
        }
        return LegadoProvider(source: src)
    }

    private func bootstrap() async {
        chapters = book.sortedChapters
        currentChapterIndex = min(max(book.currentChapterIndex, 0), max(0, chapters.count - 1))

        if chapters.isEmpty, let provider = resolveProvider() {
            isLoading = true
            do {
                let metas = try await provider.fetchChapters(for: BookDescriptor(book: book))
                for m in metas {
                    let ch = Chapter(index: m.index, title: m.title, url: m.url, book: book)
                    modelContext.insert(ch)
                }
                book.totalChapters = metas.count
                try? modelContext.save()
                chapters = book.sortedChapters
            } catch {
                errorMessage = "目录加载失败：\(error.localizedDescription)"
                isLoading = false
                return
            }
        }

        if let initialImages, !initialImages.isEmpty {
            images = initialImages
            isLoading = false
            return
        }

        await loadChapter(at: currentChapterIndex)
    }

    private func loadChapter(at index: Int) async {
        guard chapters.indices.contains(index) else {
            isLoading = false
            errorMessage = "当前漫画暂无可用章节"
            return
        }
        guard let provider = resolveProvider() else {
            isLoading = false
            errorMessage = "未找到对应的漫画书源"
            return
        }

        currentChapterIndex = index
        visiblePageIndex = 0
        zoomScale = 1.0
        isLoading = true
        errorMessage = nil

        book.currentChapterIndex = index
        book.lastReadAt = .now
        if book.unreadUpdateCount > 0 { book.unreadUpdateCount = 0 }
        try? modelContext.save()

        let ch = chapters[index]
        let meta = ChapterMeta(index: ch.index, title: ch.title, url: ch.url)
        do {
            let resolved = try await provider.fetchMangaImages(for: BookDescriptor(book: book), chapter: meta)
            images = resolved
            isLoading = false
        } catch {
            images = []
            errorMessage = error.localizedDescription
            isLoading = false
        }
    }

    private func scheduleNextChapterPrefetch() {
        let nextIdx = currentChapterIndex + 1
        guard chapters.indices.contains(nextIdx),
              prefetchTask == nil,
              let provider = resolveProvider() else { return }

        let nextCh = chapters[nextIdx]
        let descriptor = BookDescriptor(book: book)
        let meta = ChapterMeta(index: nextCh.index, title: nextCh.title, url: nextCh.url)

        prefetchTask = Task.detached(priority: .utility) {
            if let nextImgs = try? await provider.fetchMangaImages(for: descriptor, chapter: meta) {
                for item in nextImgs.prefix(4) {
                    if Task.isCancelled { break }
                    _ = try? await MangaImageCache.shared.fetchImage(item)
                }
            }
            await MainActor.run {
                self.prefetchTask = nil
            }
        }
    }
}

private struct MangaPageTileView: View {
    let item: LegadoProvider.ResolvedMangaImage
    let palette: AppSkinPalette

    @State private var loadedImage: UIImage?
    @State private var loadError: String?
    @State private var isLoading = false

    var body: some View {
        Group {
            if let img = loadedImage {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity)
            } else if let loadError {
                VStack(spacing: 8) {
                    Image(systemName: "photo")
                        .font(.title3)
                        .foregroundStyle(palette.inkMuted)
                    Text("第 \(item.index + 1) 页加载失败：\(loadError)")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .multilineTextAlignment(.center)
                    Button("重试") {
                        Task { await load() }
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
        .task(id: item.id) {
            await load()
        }
    }

    private func load() async {
        if let hit = MangaImageCache.shared.cachedImage(for: item.url) {
            loadedImage = hit
            loadError = nil
            return
        }
        guard !isLoading else { return }
        isLoading = true
        loadError = nil
        do {
            loadedImage = try await MangaImageCache.shared.fetchImage(item)
        } catch {
            loadError = error.localizedDescription
        }
        isLoading = false
    }
}
