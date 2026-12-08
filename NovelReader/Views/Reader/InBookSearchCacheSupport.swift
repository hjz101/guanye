import SwiftUI

enum InBookSearchCacheSupport {
    @MainActor
    static func cachedCount(_ chapters: [Chapter]) -> Int {
        chapters.filter { $0.cachedContent?.isEmpty == false }.count
    }
}

struct InBookSearchCacheCard: View {
    let book: Book
    let chapters: [Chapter]
    let palette: AppSkinPalette
    @Environment(\.appPrivacyLocked) private var appPrivacyLocked
    @Environment(TTSPlayer.self) private var player
    @State private var downloads = OfflineDownloadManager.shared
    @State private var notice: String?

    private var locked: Bool { appPrivacyLocked || player.isPrivacyLocked || downloads.isPrivacyLocked }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("已缓存 \(InBookSearchCacheSupport.cachedCount(chapters)) / \(max(book.totalChapters, chapters.count)) 章，搜索仅覆盖已缓存内容")
                .font(.caption.monospacedDigit())
                .foregroundStyle(palette.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { actions }
                VStack(alignment: .leading, spacing: 12) { actions }
            }
            if let notice { Text(notice).font(.caption2.monospacedDigit()).foregroundStyle(palette.inkMuted) }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }

    @ViewBuilder private var actions: some View {
        Button("缓存全本") {
            guard !locked, book.isOnlineNovel else { return }
            let tasks = OfflineDownloadTask.chapterTasks(for: book, positions: Array(book.sortedChapters.indices))
            downloads.enqueue(tasks)
            notice = "已将 \(tasks.count) 章加入下载队列，完成后可重新搜索"
        }
        .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
        .disabled(locked || chapters.isEmpty)
        Button("缓存后续 30 章") {
            guard !locked, book.isOnlineNovel else { return }
            let tasks = OfflineDownloadTask.chapterTasks(for: book, positions: Array(book.sortedChapters.indices))
            let pending = tasks.filter { $0.chapterTarget?.position ?? -1 > book.currentChapterIndex &&
                ($0.chapterTarget?.position ?? 0) <= book.currentChapterIndex + 30 }
            downloads.enqueue(pending)
            notice = pending.isEmpty ? "后续章节均已缓存或没有更多章节" : "已将 \(pending.count) 章加入下载队列"
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(palette.accent)
        .disabled(locked || chapters.isEmpty)
        NavigationLink {
            OfflineDownloadCenterView()
        } label: {
            Label("离线下载中心", systemImage: "arrow.down.circle").font(.caption).foregroundStyle(palette.accent)
        }
    }
}
