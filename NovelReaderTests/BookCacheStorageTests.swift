import Foundation
import SwiftData
import XCTest
@testable import NovelReader

@MainActor
final class BookCacheStorageTests: XCTestCase {
    func testPerBookBytesCountUTF8AndRegularFilesOnly() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let book = Book(title: "统计", sourceType: .customAPI)
        let chapter = Chapter(index: 1, title: "一", cachedContent: "中文", book: book)
        chapter.cachedCommentsJSON = "{}"
        book.chapters = [chapter]
        let folder = try LocalFileStorage.bookDirectory(for: book.id, root: root)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("nested"), withIntermediateDirectories: true)
        try Data(repeating: 1, count: 23).write(to: folder.appendingPathComponent("nested/book.txt"))
        XCTAssertEqual(BookCacheStorage.textBytes(for: book), 8)
        XCTAssertEqual(BookCacheStorage.fileBytes(in: folder), 23)
        let local = Book(title: "本地", sourceType: .localTXT)
        local.chapters = [Chapter(index: 0, title: "本地正文", cachedContent: "不能清除", book: local)]
        XCTAssertEqual(BookCacheStorage.textBytes(for: local), 0)
    }

    func testSingleBookClearProtectsPlayingAudioAndPreservesOtherBookAndOriginals() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let audio = AudioEpisodeCache(directory: root.appendingPathComponent("audio"))
        let manga = MangaImageCache(directory: root.appendingPathComponent("manga"))
        let container = try ModelContainer(for: Book.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let a = Book(title: "播放中", sourceType: .legadoAudio)
        let b = Book(title: "另一书", sourceType: .customAPI)
        context.insert(a)
        context.insert(b)
        let ca = Chapter(index: 0, title: "甲", cachedContent: "甲缓存", book: a)
        let cb = Chapter(index: 0, title: "乙", cachedContent: "乙缓存", book: b)
        context.insert(ca)
        context.insert(cb)
        try context.save()
        for book in [a, b] {
            let folder = audio.bookFolder(for: book.id)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(repeating: 7, count: 2048).write(to: folder.appendingPathComponent("ep_00000.mp3"))
        }
        let original = try LocalFileStorage.bookDirectory(for: a.id, root: root)
        try Data([1, 2, 3]).write(to: original.appendingPathComponent("book.pdf"))
        let manager = OfflineDownloadManager(network: OfflineNetworkMonitor(startsMonitoring: false))
        manager.activePlaybackBookID = a.id
        let protected = try BookCacheStorage.clear(book: a, context: context, manager: manager, audio: audio, manga: manga)
        XCTAssertTrue(protected)
        XCTAssertNil(ca.cachedContent)
        XCTAssertEqual(cb.cachedContent, "乙缓存")
        XCTAssertEqual(audio.diskCacheSizeBytes(for: a.id), 2048)
        XCTAssertEqual(audio.diskCacheSizeBytes(for: b.id), 2048)
        XCTAssertEqual(BookCacheStorage.fileBytes(in: original), 3)
        manager.activePlaybackBookID = nil
        XCTAssertFalse(try BookCacheStorage.clear(book: a, context: context, manager: manager, audio: audio, manga: manga))
        XCTAssertEqual(audio.diskCacheSizeBytes(for: a.id), 0)
        XCTAssertEqual(audio.diskCacheSizeBytes(for: b.id), 2048)
    }

    func testMangaOwnershipSurvivesReloadAndClearPreservesSharedPages() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let a = UUID(), b = UUID()
        let image = LegadoProvider.ResolvedMangaImage(index: 0, url: URL(string: "https://example.invalid/page.jpg")!, headers: [:])
        let cache = MangaImageCache(directory: root)
        cache.register([image], for: a)
        cache.register([image], for: b)
        try Data(repeating: 8, count: 45).write(to: root.appendingPathComponent(cache.cacheKey(for: image) + ".img"))
        let reloaded = MangaImageCache(directory: root)
        XCTAssertEqual(reloaded.diskCacheSizeBytes(for: a), 45)
        XCTAssertEqual(reloaded.diskCacheSizeBytes(for: [image, image]), 45, "同一话的重复图片只计一次")
        reloaded.clearCache(for: a)
        XCTAssertEqual(reloaded.diskCacheSizeBytes(for: a), 0)
        XCTAssertEqual(reloaded.diskCacheSizeBytes(for: b), 45)
        reloaded.clearCache(for: b)
        XCTAssertEqual(reloaded.diskCacheSizeBytes(for: b), 0)
    }

    func testMangaGlobalClearRemovesPersistedOwnershipBeforeNewDownloads() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let previousBook = UUID(), nextBook = UUID()
        let image = LegadoProvider.ResolvedMangaImage(index: 0, url: URL(string: "https://example.invalid/page.jpg")!, headers: [:])
        let cache = MangaImageCache(directory: root)
        cache.register([image], for: previousBook)
        cache.clearCache()
        let reloaded = MangaImageCache(directory: root)
        reloaded.register([image], for: nextBook)
        try Data(repeating: 1, count: 31).write(to: root.appendingPathComponent(reloaded.cacheKey(for: image) + ".img"))
        XCTAssertEqual(reloaded.diskCacheSizeBytes(for: previousBook), 0)
        XCTAssertEqual(reloaded.diskCacheSizeBytes(for: [image]), 31)
        reloaded.clearCache(for: nextBook)
        XCTAssertEqual(reloaded.diskCacheSizeBytes(for: [image]), 0, "旧归属不能阻止清理重新下载的图片")
    }
}
