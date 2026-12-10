import SwiftData
import SwiftUI

struct CacheStorageView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager
    @Query private var books: [Book]

    @State private var coverBytes: Int64 = 0
    @State private var audioCacheBytes: Int64 = 0
    @State private var localBooksBytes: Int64 = 0
    @State private var cachedOnlineChapterCount = 0
    @State private var textCacheBytes: Int64 = 0
    @State private var statusBanner: String?
    @State private var bookUsage: [BookCacheUsage] = []
    @State private var refreshTask: Task<Void, Never>?

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        Form {
            if let statusBanner {
                Section {
                    Text(statusBanner)
                        .font(.footnote)
                        .foregroundStyle(palette.accent)
                }
                .listRowBackground(palette.cardSurface)
            }

            Section {
                Stepper(
                    value: Binding(
                        get: { settings.chapterPreloadCount },
                        set: { settings.chapterPreloadCount = $0 }
                    ),
                    in: 0...ReaderSettingsStore.maxChapterPreloadCount
                ) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("自动预缓存后续章节")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                        Text(settings.chapterPreloadCount == 0 ? "已关闭，翻章时实时加载" : "当前每次提前缓存后续 \(settings.chapterPreloadCount) 章")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(palette.inkMuted)
                    }
                }
                .frame(minHeight: 44)

                HStack(spacing: 8) {
                    ForEach([2, 3, 5, 10], id: \.self) { count in
                        let selected = settings.chapterPreloadCount == count
                        Button {
                            settings.chapterPreloadCount = count
                        } label: {
                            Text("\(count) 章")
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                                .background(
                                    selected ? palette.primaryButtonBg : palette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            } header: {
                Text("章节缓存")
            } footer: {
                Text("阅读在线书籍时在后台静默缓存后续章节，最多 \(ReaderSettingsStore.maxChapterPreloadCount) 章；设为 0 可关闭以节省流量。")
                    .foregroundStyle(palette.inkMuted)
            }
            .listRowBackground(palette.cardSurface)

            Section("可清理缓存") {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("封面图片缓存")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                        Text("书架、发现与搜索页的离线书封")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }
                    Spacer()
                    Text(formatBytes(coverBytes))
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(palette.inkSecondary)
                }

                Button {
                    CoverImageCache.shared.clearCache()
                    refreshSizes()
                    statusBanner = "已清理封面图片缓存。"
                } label: {
                    Label("清理封面缓存", systemImage: "photo.on.rectangle.angled")
                        .foregroundStyle(palette.accent)
                }
                .disabled(coverBytes == 0)

                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("在线章节与段评缓存")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                        Text("已缓存 \(cachedOnlineChapterCount) 章（清理不影响书架与阅读进度）")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(palette.inkMuted)
                    }
                    Spacer()
                    Text(formatBytes(textCacheBytes))
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(palette.inkSecondary)
                }

                Button {
                    clearOnlineChapterCache()
                } label: {
                    Label("清理正文与段评缓存", systemImage: "doc.text")
                        .foregroundStyle(palette.accent)
                }
                .disabled(cachedOnlineChapterCount == 0)

                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("在线有声剧集缓存")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                        Text("预加载与离线缓存的在线有声书音频")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }
                    Spacer()
                    Text(formatBytes(audioCacheBytes))
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(palette.inkSecondary)
                }

                Button {
                    clearAudioCache()
                    refreshSizes()
                    statusBanner = OfflineDownloadManager.shared.activePlaybackBookID == nil
                        ? "已清理在线有声剧集缓存。" : "已清理其他音频，正在播放的书籍音频已保留。"
                } label: {
                    Label("清理有声缓存", systemImage: "headphones")
                        .foregroundStyle(palette.accent)
                }
                .disabled(audioCacheBytes == 0)
            }
            .listRowBackground(palette.cardSurface)

            Section {
                Button(role: .destructive) {
                    CoverImageCache.shared.clearCache()
                    clearAudioCache()
                    for book in books {
                        OfflineDownloadManager.shared.cancelDownloads(for: book.id)
                        MangaImageCache.shared.clearCache(for: book.id)
                    }
                    clearOnlineChapterCache()
                    statusBanner = OfflineDownloadManager.shared.activePlaybackBookID == nil
                        ? "已清理封面、正文、段评、漫画与有声缓存。"
                        : "已清理缓存；正在播放的音频与本地原文件已保留。"
                } label: {
                    HStack {
                        Spacer()
                        Label("一键清理全部缓存", systemImage: "trash")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                    }
                }
                .foregroundStyle(palette.accent)
                .disabled(coverBytes == 0 && audioCacheBytes == 0 && cachedOnlineChapterCount == 0 && bookUsage.allSatisfy { $0.mangaBytes == 0 })
            }
            .listRowBackground(palette.cardSurface)

            Section("按书籍占用（由大到小）") {
                ForEach(bookUsage) { usage in
                    bookStorageRow(usage)
                        .listRowBackground(palette.canvasTop)
                        .listRowSeparator(.hidden)
                }
                if bookUsage.isEmpty {
                    Text("暂无书籍缓存与本地文件")
                        .font(.footnote)
                        .foregroundStyle(palette.inkMuted)
                        .listRowBackground(palette.cardSurface)
                }
            }

            Section("本地藏书占用（仅统计，不会清理）") {
                HStack {
                    Text("已导入 TXT / EPUB / 有声书与自定义书封")
                        .font(.subheadline)
                        .foregroundStyle(palette.inkPrimary)
                    Spacer()
                    Text(formatBytes(localBooksBytes))
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(palette.inkSecondary)
                }
            }
            .listRowBackground(palette.cardSurface)
        }
        .scrollContentBackground(.hidden)
        .studyCanvas(palette)
        .navigationTitle("缓存与存储空间")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .onAppear {
            refreshSizes()
        }
        .onChange(of: books.map(\.id)) { _, _ in refreshSizes() }
        .onReceive(NotificationCenter.default.publisher(for: AudioEpisodeCache.didChange)) { _ in refreshSizes() }
        .onDisappear { refreshTask?.cancel() }
    }

    private func bookStorageRow(_ usage: BookCacheUsage) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(usage.title)
                    .font(.bookSerif(size: 16, weight: .semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(2)
                Spacer(minLength: 8)
                Text(formatBytes(usage.totalBytes))
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                    .fixedSize()
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { usageLabels(usage) }
                VStack(alignment: .leading, spacing: 5) { usageLabels(usage) }
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(palette.inkSecondary)
            if OfflineDownloadManager.shared.activePlaybackBookID == usage.id {
                Label("正在播放：清理时保留音频缓存", systemImage: "headphones")
                    .font(.caption2)
                    .foregroundStyle(palette.accent)
            }
            HStack {
                Text("本地原文件仅统计，清理后仍保留")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
                Spacer()
                Button("清理缓存") { clearBook(usage.id) }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .disabled(usage.cacheBytes == 0)
                    .buttonStyle(.plain)
            }
        }
        .padding(12)
        .studyCard(palette)
    }

    @ViewBuilder private func usageLabels(_ usage: BookCacheUsage) -> some View {
        Text("正文 \(formatBytes(usage.textBytes))")
        Text("音频 \(formatBytes(usage.audioBytes))")
        Text("漫画 \(formatBytes(usage.mangaBytes))")
        Text("本地 \(formatBytes(usage.localBytes))")
    }

    private func clearBook(_ id: UUID) {
        guard let book = books.first(where: { $0.id == id }) else { return }
        do {
            let protected = try BookCacheStorage.clear(book: book, context: modelContext)
            statusBanner = protected ? "已清理《\(book.title)》缓存，正在播放的音频已保留。"
                : "已清理《\(book.title)》缓存，本地原文件已保留。"
        } catch { statusBanner = "清理失败：\(error.localizedDescription)" }
        refreshSizes()
    }

    private func clearAudioCache() {
        let manager = OfflineDownloadManager.shared
        for book in books { manager.cancelDownloads(for: book.id) }
        AudioEpisodeCache.shared.clearCache(excluding: manager.activePlaybackBookID)
    }

    private func refreshSizes() {
        var chapterCount = 0
        var onlineTextBytes: Int64 = 0
        let snapshots: [BookCacheUsage] = books.map { book in
            let textBytes = BookCacheStorage.textBytes(for: book)
            if book.sourceType == .customAPI || book.sourceType.isLegadoBacked {
                onlineTextBytes += textBytes
                chapterCount += book.chapters.reduce(0) { acc, ch in
                    let hasContent = !(ch.cachedContent?.isEmpty ?? true)
                    let hasComments = !(ch.cachedCommentsJSON?.isEmpty ?? true)
                    return acc + ((hasContent || hasComments) ? 1 : 0)
                }
            }
            return BookCacheUsage(id: book.id, title: book.title, textBytes: textBytes,
                                  audioBytes: 0, mangaBytes: 0, localBytes: 0)
        }
        cachedOnlineChapterCount = chapterCount
        textCacheBytes = onlineTextBytes
        let root = LocalFileStorage.booksRootDirectory
        refreshTask?.cancel()
        refreshTask = Task {
            let work = Task.detached(priority: .utility) {
                let covers = CoverImageCache.shared.diskCacheSizeBytes()
                let audio = AudioEpisodeCache.shared.diskCacheSizeBytes()
                let local = LocalFileStorage.booksStorageSizeBytes()
                let measured = snapshots.map { BookCacheStorage.measure($0, localRoot: root) }
                let sorted = measured.sorted {
                    if $0.totalBytes == $1.totalBytes { return $0.id.uuidString < $1.id.uuidString }
                    return $0.totalBytes > $1.totalBytes
                }
                return (covers, audio, local, sorted)
            }
            let result = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled else { return }
            coverBytes = result.0
            audioCacheBytes = result.1
            localBooksBytes = result.2
            bookUsage = result.3
        }
    }

    private func clearOnlineChapterCache() {
        var cleared = 0
        for book in books {
            OfflineDownloadManager.shared.cancelDownloads(for: book.id)
            guard book.sourceType == .customAPI || book.sourceType.isLegadoBacked else { continue }
            for ch in book.chapters where !(ch.cachedContent?.isEmpty ?? true) || !(ch.cachedCommentsJSON?.isEmpty ?? true) {
                ch.cachedContent = nil
                ch.cachedCommentsJSON = nil
                cleared += 1
            }
        }
        try? modelContext.save()
        refreshSizes()
        statusBanner = "已释放 \(cleared) 章在线正文与段评缓存。"
    }

    private func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
