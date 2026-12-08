import SwiftData
import SwiftUI

struct CacheStorageView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager
    @Query private var chapters: [Chapter]

    @State private var coverBytes: Int64 = 0
    @State private var audioCacheBytes: Int64 = 0
    @State private var localBooksBytes: Int64 = 0
    @State private var statusBanner: String?

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var cachedOnlineChapters: [Chapter] {
        chapters.filter { ch in
            let hasContent = !(ch.cachedContent?.isEmpty ?? true)
            let hasComments = !(ch.cachedCommentsJSON?.isEmpty ?? true)
            return hasContent || hasComments
        }
    }

    private var textCacheBytes: Int64 {
        var total: Int64 = 0
        for ch in cachedOnlineChapters {
            if let text = ch.cachedContent { total += Int64(text.utf8.count) }
            if let comments = ch.cachedCommentsJSON { total += Int64(comments.utf8.count) }
        }
        return total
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
                        Text("已缓存 \(cachedOnlineChapters.count) 章（清理不影响书架与阅读进度）")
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
                .disabled(cachedOnlineChapters.isEmpty)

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
                    AudioEpisodeCache.shared.clearCache()
                    refreshSizes()
                    statusBanner = "已清理在线有声剧集缓存。"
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
                    AudioEpisodeCache.shared.clearCache()
                    clearOnlineChapterCache()
                    statusBanner = "已清理全部封面、正文、段评与有声缓存。"
                } label: {
                    HStack {
                        Spacer()
                        Label("一键清理全部缓存", systemImage: "trash")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                    }
                }
                .disabled(coverBytes == 0 && audioCacheBytes == 0 && cachedOnlineChapters.isEmpty)
            }
            .listRowBackground(palette.cardSurface)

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
    }

    private func refreshSizes() {
        coverBytes = CoverImageCache.shared.diskCacheSizeBytes()
        audioCacheBytes = AudioEpisodeCache.shared.diskCacheSizeBytes()
        localBooksBytes = LocalFileStorage.booksStorageSizeBytes()
    }

    private func clearOnlineChapterCache() {
        let targets = cachedOnlineChapters
        for ch in targets {
            ch.cachedContent = nil
            ch.cachedCommentsJSON = nil
        }
        try? modelContext.save()
        refreshSizes()
        statusBanner = "已释放 \(targets.count) 章在线正文与段评缓存。"
    }

    private func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
