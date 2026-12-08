import Foundation
import SwiftData

struct BookCacheUsage: Identifiable, Sendable {
    let id: UUID
    let title: String
    let textBytes: Int64
    let audioBytes: Int64
    let mangaBytes: Int64
    /// Imported originals are counted but never removed by cache cleanup.
    let localBytes: Int64
    var cacheBytes: Int64 { textBytes + audioBytes + mangaBytes }
    var totalBytes: Int64 { cacheBytes + localBytes }
}

enum BookCacheStorage {
    static func measure(_ snapshot: BookCacheUsage, localRoot: URL) -> BookCacheUsage {
        let audio = AudioEpisodeCache.shared.diskCacheSizeBytes(for: snapshot.id)
        let manga = MangaImageCache.shared.diskCacheSizeBytes(for: snapshot.id)
        let local = fileBytes(in: localRoot.appendingPathComponent(snapshot.id.uuidString))
        return BookCacheUsage(id: snapshot.id, title: snapshot.title, textBytes: snapshot.textBytes,
                             audioBytes: audio, mangaBytes: manga, localBytes: local)
    }

    @MainActor
    static func textBytes(for book: Book) -> Int64 {
        guard book.sourceType == .customAPI || book.sourceType.isLegadoBacked else { return 0 }
        return book.chapters.reduce(0) {
            $0 + Int64(($1.cachedContent?.utf8.count ?? 0) + ($1.cachedCommentsJSON?.utf8.count ?? 0))
        }
    }

    static func fileBytes(in folder: URL) -> Int64 {
        guard let files = FileManager.default.enumerator(at: folder,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey], options: [.skipsHiddenFiles]) else { return 0 }
        var bytes: Int64 = 0
        for case let url as URL in files {
            guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), info.isRegularFile == true else { continue }
            bytes += Int64(info.fileSize ?? 0)
        }
        return bytes
    }

    /// Returns true if audio was protected. Keeps imported originals and the other books intact.
    @MainActor
    @discardableResult
    static func clear(book: Book, context: ModelContext, manager: OfflineDownloadManager = .shared,
                      audio: AudioEpisodeCache = .shared, manga: MangaImageCache = .shared) throws -> Bool {
        manager.cancelDownloads(for: book.id)
        let protected = manager.activePlaybackBookID == book.id
        if book.sourceType == .customAPI || book.sourceType.isLegadoBacked {
            let previous = book.chapters.map { ($0, $0.cachedContent, $0.cachedCommentsJSON) }
            for chapter in book.chapters { chapter.cachedContent = nil; chapter.cachedCommentsJSON = nil }
            do { try context.save() } catch {
                for (chapter, text, comments) in previous {
                    chapter.cachedContent = text
                    chapter.cachedCommentsJSON = comments
                }
                throw error
            }
        }
        if !protected { audio.clearCache(for: book.id) }
        manga.clearCache(for: book.id)
        manager.clearSuccessfulTasks(for: book.id, preservingAudio: protected)
        return protected
    }
}
