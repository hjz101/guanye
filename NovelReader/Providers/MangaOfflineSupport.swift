import CryptoKit
import Foundation

enum MangaOfflineSupport {
    /// Positions belong to the sorted directory; cached indices belong to source metadata.
    /// A limit means the following N chapters; nil means every missing chapter in the book.
    static func pendingTasks(_ tasks: [OfflineDownloadTask], cachedChapterIndices: Set<Int>,
                             currentPosition: Int, limit: Int?, isOnline: Bool, isPrivacyLocked: Bool) -> [OfflineDownloadTask] {
        guard isOnline, !isPrivacyLocked else { return [] }
        return tasks.filter { task in
            guard task.kind == .mangaPage, let target = task.chapterTarget,
                  !cachedChapterIndices.contains(target.meta.index) else { return false }
            guard let limit else { return true }
            return limit > 0 && target.position > currentPosition && target.position - currentPosition <= limit
        }
    }

    static func chapterKey(book: BookDescriptor, chapter: ChapterMeta) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let metadata = (try? encoder.encode(chapter).base64EncodedString()) ?? ""
        let parts = [book.sourceType.rawValue, book.sourceIdentifier, book.bookURL, book.tocURL, metadata]
        let identity = parts.map { "\($0.utf8.count):\($0)" }.joined()
        return book.id.uuidString + ":" + SHA256.hash(data: Data(identity.utf8)).description
    }
}
