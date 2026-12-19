import SwiftData
import SwiftUI

/// Cache & Storage management — redesigned per Scheme 5B:
/// Circular ring storage gauge hero + 3-column Bento category tiles + horizontal preload strip + book usage ranking.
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

    private var mangaCacheBytes: Int64 {
        bookUsage.reduce(0) { $0 + $1.mangaBytes }
    }

    private var totalCleanableBytes: Int64 {
        coverBytes + textCacheBytes + audioCacheBytes + mangaCacheBytes
    }

    private var canClearAnything: Bool {
        coverBytes > 0 || audioCacheBytes > 0 || cachedOnlineChapterCount > 0 || mangaCacheBytes > 0
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let statusBanner {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(palette.accent)
                        Text(statusBanner)
                            .font(.caption)
                            .foregroundStyle(palette.inkPrimary)
                        Spacer()
                        Button {
                            withAnimation(AppMotion.snappy) { self.statusBanner = nil }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(palette.inkMuted)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(12)
                    .studyCard(palette, cornerRadius: 14, showOrnament: false)
                }

                ringGaugeHeroCard
                bentoCategoryCards
                preloadStripCard
                bookUsageCard
                localBooksSummaryCard
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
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

    // MARK: - 5B Circular Ring Gauge Hero Card

    private var ringGaugeHeroCard: some View {
        let total = max(Double(totalCleanableBytes), 1)
        let coverFrac = totalCleanableBytes > 0 ? Double(coverBytes) / total : 0
        let textFrac = totalCleanableBytes > 0 ? Double(textCacheBytes + mangaCacheBytes) / total : 0
        let audioFrac = totalCleanableBytes > 0 ? Double(audioCacheBytes) / total : 0

        return VStack(spacing: 16) {
            ZStack {
                Circle()
                    .stroke(palette.cardElevated, lineWidth: 14)

                if totalCleanableBytes > 0 {
                    // Cover segment
                    if coverFrac > 0.005 {
                        Circle()
                            .trim(from: 0, to: CGFloat(coverFrac))
                            .stroke(palette.accent, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    // Text + manga segment
                    if textFrac > 0.005 {
                        Circle()
                            .trim(from: CGFloat(coverFrac), to: CGFloat(min(1, coverFrac + textFrac)))
                            .stroke(Color.orange.opacity(0.85), style: StrokeStyle(lineWidth: 14, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    // Audio segment
                    if audioFrac > 0.005 {
                        Circle()
                            .trim(from: CGFloat(min(1, coverFrac + textFrac)), to: CGFloat(min(1, coverFrac + textFrac + audioFrac)))
                            .stroke(palette.accent.opacity(0.45), style: StrokeStyle(lineWidth: 14, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                } else {
                    Circle()
                        .trim(from: 0, to: 0.08)
                        .stroke(palette.accent.opacity(0.35), style: StrokeStyle(lineWidth: 14, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }

                VStack(spacing: 3) {
                    Text(formatBytes(totalCleanableBytes))
                        .font(.title2.weight(.bold).monospacedDigit())
                        .foregroundStyle(palette.inkPrimary)
                        .minimumScaleFactor(0.75)
                        .lineLimit(1)
                    Text("已用缓存空间")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
                .padding(.horizontal, 16)
            }
            .frame(width: 144, height: 144)
            .animation(AppMotion.fluid, value: totalCleanableBytes)

            Button {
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
                Label("一键清理全部缓存", systemImage: "trash")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(canClearAnything ? palette.primaryButtonFg : palette.inkMuted)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 10)
                    .background(
                        canClearAnything ? palette.primaryButtonBg : palette.cardElevated,
                        in: Capsule()
                    )
            }
            .buttonStyle(.plain)
            .disabled(!canClearAnything)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
        .padding(.horizontal, 16)
        .studyCard(palette, cornerRadius: 22, showOrnament: false)
    }

    // MARK: - 3-Column Bento Cache Category Tiles

    private var bentoCategoryCards: some View {
        HStack(spacing: 10) {
            cacheBentoTile(
                icon: "photo.on.rectangle.angled",
                title: "封面图片",
                sizeText: formatBytes(coverBytes),
                sublabel: "离线书封",
                enabled: coverBytes > 0
            ) {
                CoverImageCache.shared.clearCache()
                refreshSizes()
                statusBanner = "已清理封面图片缓存。"
            }

            cacheBentoTile(
                icon: "doc.text",
                title: "正文段评",
                sizeText: formatBytes(textCacheBytes),
                sublabel: "\(cachedOnlineChapterCount) 章",
                enabled: cachedOnlineChapterCount > 0
            ) {
                clearOnlineChapterCache()
            }

            cacheBentoTile(
                icon: "headphones",
                title: "有声剧集",
                sizeText: formatBytes(audioCacheBytes),
                sublabel: "音频缓存",
                enabled: audioCacheBytes > 0
            ) {
                clearAudioCache()
                refreshSizes()
                statusBanner = OfflineDownloadManager.shared.activePlaybackBookID == nil
                    ? "已清理在线有声剧集缓存。"
                    : "已清理其他音频，正在播放的书籍音频已保留。"
            }
        }
    }

    private func cacheBentoTile(
        icon: String,
        title: String,
        sizeText: String,
        sublabel: String,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(palette.accent)
                .frame(width: 36, height: 36)
                .background(palette.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(spacing: 2) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(1)
                Text(sizeText)
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)
                Text(sublabel)
                    .font(.system(size: 10))
                    .foregroundStyle(palette.inkMuted)
                    .lineLimit(1)
            }

            Button(action: action) {
                Text("清理")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(enabled ? palette.accent : palette.inkMuted)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(
                        enabled ? palette.accent.opacity(0.12) : palette.cardElevated,
                        in: Capsule()
                    )
            }
            .buttonStyle(.plain)
            .disabled(!enabled)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .studyCard(palette, cornerRadius: 18, showOrnament: false)
    }

    // MARK: - Horizontal Auto-Preload Strip

    private var preloadStripCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("自动预缓存后续章节")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text(settings.chapterPreloadCount == 0 ? "已关闭" : "提前 \(settings.chapterPreloadCount) 章")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(palette.accent)
            }

            HStack(spacing: 6) {
                ForEach([0, 2, 3, 5, 10], id: \.self) { count in
                    let selected = settings.chapterPreloadCount == count
                    Button {
                        withAnimation(AppMotion.snappy) {
                            settings.chapterPreloadCount = count
                        }
                    } label: {
                        Text(count == 0 ? "关闭" : "\(count)章")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .background(
                                selected ? palette.primaryButtonBg : palette.cardElevated,
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            Text("阅读在线书籍时后台静默预缓存，设为关闭可节省流量。")
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18, showOrnament: false)
    }

    // MARK: - Book Storage Usage Ranking

    private var bookUsageCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("按书籍占用（由大到小）")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text("\(bookUsage.count) 本")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(palette.inkMuted)
            }

            if bookUsage.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "books.vertical")
                        .font(.subheadline)
                        .foregroundStyle(palette.inkMuted)
                    Text("暂无书籍缓存与本地文件")
                        .font(.footnote)
                        .foregroundStyle(palette.inkMuted)
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 14)
            } else {
                VStack(spacing: 10) {
                    ForEach(bookUsage) { usage in
                        bookStorageRow(usage)
                    }
                }
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18, showOrnament: false)
    }

    private func bookStorageRow(_ usage: BookCacheUsage) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(usage.title)
                    .font(.bookSerif(size: 15, weight: .semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(2)
                Spacer(minLength: 8)
                Text(formatBytes(usage.totalBytes))
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                    .fixedSize()
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { usageLabels(usage) }
                VStack(alignment: .leading, spacing: 4) { usageLabels(usage) }
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(palette.inkMuted)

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
                    .foregroundStyle(usage.cacheBytes > 0 ? palette.accent : palette.inkMuted)
                    .disabled(usage.cacheBytes == 0)
                    .buttonStyle(.plain)
            }
        }
        .padding(12)
        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    }

    @ViewBuilder
    private func usageLabels(_ usage: BookCacheUsage) -> some View {
        Text("正文 \(formatBytes(usage.textBytes))")
        Text("音频 \(formatBytes(usage.audioBytes))")
        Text("漫画 \(formatBytes(usage.mangaBytes))")
        Text("本地 \(formatBytes(usage.localBytes))")
    }

    // MARK: - Local Books Summary Footer

    private var localBooksSummaryCard: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("本地藏书占用（仅统计，不会清理）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Text("已导入 TXT / EPUB / 有声书与自定义书封")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            }
            Spacer()
            Text(formatBytes(localBooksBytes))
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .foregroundStyle(palette.inkSecondary)
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16, showOrnament: false)
    }

    // MARK: - Storage Actions

    private func clearBook(_ id: UUID) {
        guard let book = books.first(where: { $0.id == id }) else { return }
        do {
            let protected = try BookCacheStorage.clear(book: book, context: modelContext)
            statusBanner = protected ? "已清理《\(book.title)》缓存，正在播放的音频已保留。"
                : "已清理《\(book.title)》缓存，本地原文件已保留。"
        } catch {
            statusBanner = "清理失败：\(error.localizedDescription)"
        }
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
        textCacheBytes = onlineTextBytes + ChapterBilingualDiskCache.totalBytes()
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
        ChapterBilingualDiskCache.clearAll()
        try? modelContext.save()
        refreshSizes()
        statusBanner = "已释放 \(cleared) 章在线正文与段评缓存。"
    }

    private func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
