import SwiftUI

struct MangaOfflineCacheSheet: View {
    let book: Book
    let currentPosition: Int
    let currentImages: [LegadoProvider.ResolvedMangaImage]

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPrivacyLocked) private var appPrivacyLocked
    @Environment(ThemeManager.self) private var themeManager
    @Environment(TTSPlayer.self) private var player
    @State private var downloads = OfflineDownloadManager.shared
    @State private var notice: String?

    private var palette: AppSkinPalette { themeManager.resolvedPalette(colorScheme: colorScheme) }
    private var locked: Bool { appPrivacyLocked || player.isPrivacyLocked || downloads.isPrivacyLocked }
    private var isOnline: Bool { book.sourceType.isLegadoBacked }
    private var cachedIndices: Set<Int> {
        // Queue completion invalidates the disk-derived count while this sheet is visible.
        _ = downloads.tasks
        let descriptor = BookDescriptor(book: book)
        return Set(book.sortedChapters.compactMap { chapter in
            MangaImageCache.shared.cachedChapterImages(for: descriptor, chapter: chapter.meta) == nil ? nil : chapter.index
        })
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(book.title)
                        .font(.bookSerif(size: 21, weight: .bold))
                        .foregroundStyle(palette.inkPrimary)
                    VStack(alignment: .leading, spacing: 10) {
                        if book.sourceType == .localCBZ {
                            Text("本地漫画已全本离线")
                                .font(.subheadline)
                        } else {
                            Text("已缓存 \(cachedIndices.count) / \(book.sortedChapters.count) 话")
                                .font(.subheadline.monospacedDigit())
                            Text("当前话图片已缓存 \(MangaImageCache.shared.cachedPageCount(currentImages)) / \(currentImages.count) 页")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(palette.inkSecondary)
                        }
                        if isOnline {
                            Button("缓存后 10 话") { enqueue(limit: 10) }
                                .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                                .disabled(locked || book.sortedChapters.isEmpty)
                            Button("缓存全本未缓存章节") { enqueue(limit: nil) }
                                .foregroundStyle(palette.accent)
                                .disabled(locked || book.sortedChapters.isEmpty)
                        }
                        if let notice {
                            Text(notice).font(.caption.monospacedDigit()).foregroundStyle(palette.inkSecondary)
                        }
                    }
                    .foregroundStyle(palette.inkPrimary)
                    .padding(16)
                    .studyCard(palette)
                    NavigationLink {
                        OfflineDownloadCenterView()
                    } label: {
                        Label("离线下载中心", systemImage: "arrow.down.circle")
                            .foregroundStyle(palette.accent)
                    }
                }
                .padding(20)
            }
            .scrollContentBackground(.hidden)
            .studyCanvas(palette)
            .navigationTitle("离线缓存")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }.foregroundStyle(palette.inkPrimary)
                }
            }
        }
        .tint(palette.accent)
    }

    private func enqueue(limit: Int?) {
        guard !locked, isOnline else { return }
        let tasks = OfflineDownloadTask.chapterTasks(for: book, positions: Array(book.sortedChapters.indices), kind: .mangaPage)
        let pending = MangaOfflineSupport.pendingTasks(tasks, cachedChapterIndices: cachedIndices,
                                                      currentPosition: currentPosition, limit: limit,
                                                      isOnline: isOnline, isPrivacyLocked: locked)
        downloads.enqueue(pending)
        notice = pending.isEmpty ? "所选章节均已缓存或已到书末" : "已将 \(pending.count) 话加入下载队列"
    }
}
