import SwiftData
import SwiftUI
import UIKit
import XCTest
@testable import NovelReader

final class ReaderOptimizationTests: XCTestCase {
    func testMangaPendingTasksRespectChapterPositionsCacheAndPrivacy() {
        let bookID = UUID()
        let tasks = (0..<15).map { position in
            OfflineDownloadTask(kind: .mangaPage, bookID: bookID, bookTitle: "漫画", title: "同名",
                chapterTarget: OfflineChapterTarget(chapterID: UUID(), position: position,
                    meta: ChapterMeta(index: position * 2, title: "同名", url: "https://site.test/\(position)"),
                    sourceType: .legadoManga, sourceIdentifier: "source", bookURL: "book", tocURL: "toc", directoryIDs: []))
        }
        let pending = MangaOfflineSupport.pendingTasks(tasks, cachedChapterIndices: [6, 10], currentPosition: 2, limit: 10,
                                                       isOnline: true, isPrivacyLocked: false)
        XCTAssertEqual(pending.compactMap { $0.chapterTarget?.position }, [4, 6, 7, 8, 9, 10, 11, 12])
        let all = MangaOfflineSupport.pendingTasks(tasks, cachedChapterIndices: [6, 10], currentPosition: 14, limit: nil,
                                                   isOnline: true, isPrivacyLocked: false)
        XCTAssertEqual(all.count, 13)
        XCTAssertEqual(all.first?.chapterTarget?.position, 0)
        XCTAssertTrue(MangaOfflineSupport.pendingTasks(tasks, cachedChapterIndices: [], currentPosition: 2, limit: 10,
                                                       isOnline: false, isPrivacyLocked: false).isEmpty)
        XCTAssertTrue(MangaOfflineSupport.pendingTasks(tasks, cachedChapterIndices: [], currentPosition: 2, limit: 10,
                                                       isOnline: true, isPrivacyLocked: true).isEmpty)
    }

    func testMangaChapterManifestUsesSourceIdentityAndVerifiesEveryDiskPage() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("MangaManifest-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let page = directory.appendingPathComponent("page.png")
        try Data([1, 2, 3]).write(to: page)
        let image = LegadoProvider.ResolvedMangaImage(index: 0, url: page, headers: [:])
        let book = BookDescriptor(id: UUID(), title: "漫画", sourceType: .legadoManga, sourceIdentifier: "A", bookURL: "book", tocURL: "toc")
        let chapter = ChapterMeta(index: 20, title: "第二话", url: "https://site.test/chapter")
        let cache = MangaImageCache(directory: directory)
        XCTAssertNil(cache.cachedChapterImages(for: book, chapter: chapter))
        try cache.registerChapter([image], for: book, chapter: chapter)
        XCTAssertEqual(cache.cachedChapterImages(for: book, chapter: chapter), [image])
        let reloaded = MangaImageCache(directory: directory)
        XCTAssertEqual(reloaded.cachedChapterImages(for: book, chapter: chapter), [image])
        let switched = BookDescriptor(id: book.id, title: book.title, sourceType: book.sourceType, sourceIdentifier: "B", bookURL: "book", tocURL: "toc")
        XCTAssertNil(cache.cachedChapterImages(for: switched, chapter: chapter))
        XCTAssertNil(cache.cachedChapterImages(for: book, chapter: ChapterMeta(index: 20, title: "第二话", url: "https://site.test/changed")))
        try FileManager.default.removeItem(at: page)
        XCTAssertNil(cache.cachedChapterImages(for: book, chapter: chapter))
        try Data([1]).write(to: page)
        cache.clearCache(for: book.id)
        XCTAssertNil(cache.cachedChapterImages(for: book, chapter: chapter))
    }

    func testMediaDiagnosticsNeverContainCredentialsOrOpaqueOutput() {
        for raw in [#"{"password":"password-secret","sessionid":"cookie-secret"}"#,
                    "https://user:password-secret@cdn.test/private/token-secret.mp3?token=token-secret",
                    "Authorization: Bearer token-secret; Cookie: sessionid=cookie-secret",
                    "<html>password-secret token-secret</html>", "opaque-secret"] {
            let log = LegadoMediaDiagnostic.line(media: "音频", sourceName: "测试源", finalURL: "https://user:pw@cdn.test/token-secret?token=cookie-secret",
                                                  statusCode: 403, output: raw)
            for secret in ["password-secret", "cookie-secret", "token-secret", "opaque-secret", "user:pw"] {
                XCTAssertFalse(log.contains(secret), log)
            }
            XCTAssertTrue(log.contains("cdn.test"))
            XCTAssertTrue(log.contains("403"))
            XCTAssertLessThanOrEqual(LegadoMediaDiagnostic.summary(raw).count, 120)
        }
    }

    func testExportRetainsUnknownFieldsAndOverridesCurrentRecordFlags() throws {
        let raw = #"{"bookSourceUrl":"https://source.test","bookSourceName":"源","enabled":true,"futureField":{"x":1},"ruleContent":{"webView":"1","webJs":"play()"}}"#
        let data = try BookSourceJSONExport.encode([.init(rawJSON: raw, enabled: false, group: "收藏")])
        let array = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        XCTAssertEqual(array.count, 1)
        XCTAssertEqual(array[0]["enabled"] as? Bool, false)
        XCTAssertEqual(array[0]["bookSourceGroup"] as? String, "收藏")
        XCTAssertEqual((array[0]["futureField"] as? [String: Int])?["x"], 1)
        XCTAssertEqual(try LegadoBookSource.decodeSources(from: data).count, 1)
        XCTAssertThrowsError(try BookSourceJSONExport.encode([.init(rawJSON: "{}", enabled: true, group: "")]))
        XCTAssertThrowsError(try BookSourceJSONExport.encode([]))
    }

    func testAudioSourceMigrationPreservesAggregateAudioAndRejectsTextCandidates() {
        func candidate(_ type: BookSourceType, _ url: String = "https://site.test/book") -> SearchBookResult {
            SearchBookResult(id: "candidate", title: "书", author: "作者", intro: "", coverURL: nil,
                             bookURL: url, tocURL: "toc", latestChapter: nil, sourceName: "源", sourceIdentifier: "source", sourceType: type)
        }
        XCTAssertEqual(SourceSwitchPolicy.targetType(currentIsAudio: true, candidate: candidate(.legadoAudio)), .legadoAudio)
        XCTAssertEqual(SourceSwitchPolicy.targetType(currentIsAudio: true, candidate: candidate(.legadoSource, "https://site.test/book?tab=audio")), .legadoAudio)
        XCTAssertEqual(SourceSwitchPolicy.targetType(currentIsAudio: true, candidate: candidate(.legadoSource), sourceInAudioMode: true), .legadoAudio)
        XCTAssertNil(SourceSwitchPolicy.targetType(currentIsAudio: true, candidate: candidate(.legadoSource)))
        XCTAssertNil(SourceSwitchPolicy.targetType(currentIsAudio: true, candidate: candidate(.customAPI)))
        XCTAssertEqual(SourceSwitchPolicy.targetType(currentIsAudio: false, candidate: candidate(.legadoSource)), .legadoSource)
        let chapters = [ChapterMeta(index: 10, title: "第一集", url: "a"), ChapterMeta(index: 30, title: " 第二集 ", url: "b")]
        XCTAssertEqual(SourceSwitchPolicy.chapterPosition(chapters, title: "第二集", fallback: 99), 1)
        XCTAssertEqual(SourceSwitchPolicy.chapterPosition(chapters, title: "缺失", fallback: -1), 0)
        XCTAssertEqual(SourceSwitchPolicy.chapterPosition(chapters, title: "缺失", fallback: 99), 1)
    }

    @MainActor
    func testSearchCacheCoverageIgnoresEmptyBodiesAndQueueTargetsUsePositions() {
        let book = Book(title: "在线小说", sourceType: .legadoSource)
        let chapters = [Chapter(index: 5, title: "一", cachedContent: "已缓存", book: book),
                        Chapter(index: 10, title: "二", cachedContent: "", book: book),
                        Chapter(index: 99, title: "三", book: book)]
        book.chapters = chapters
        XCTAssertEqual(InBookSearchCacheSupport.cachedCount(chapters), 1)
        let pending = OfflineDownloadTask.chapterTasks(for: book, positions: Array(chapters.indices))
        XCTAssertEqual(pending.compactMap { $0.chapterTarget?.position }, [1, 2])
        XCTAssertEqual(pending.compactMap { $0.chapterTarget?.meta.index }, [10, 99])
    }

    func testLegadoNetworkSessionFailFastConfiguration() {
        let config = LegadoNetwork.session.configuration
        XCTAssertLessThanOrEqual(config.timeoutIntervalForRequest, 20)
        XCTAssertLessThanOrEqual(config.timeoutIntervalForResource, 45)
        XCTAssertLessThanOrEqual(config.httpMaximumConnectionsPerHost, 6)
        XCTAssertFalse(config.waitsForConnectivity)
    }

    func testLocalCoverImageCacheAsyncLoadAndMemoryTrim() async throws {
        let bookID = UUID()
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 96))
        let img = renderer.image { ctx in
            UIColor.systemBrown.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 96))
        }
        let jpeg = try XCTUnwrap(img.jpegData(compressionQuality: 0.8))
        let relPath = try LocalFileStorage.saveCustomCover(jpeg, for: bookID)
        defer {
            LocalCoverImageCache.invalidate(bookID: bookID, relativePath: relPath)
            try? FileManager.default.removeItem(
                at: LocalFileStorage.booksRootDirectory.appendingPathComponent(bookID.uuidString, isDirectory: true)
            )
        }

        LocalCoverImageCache.invalidate(bookID: bookID, relativePath: relPath)
        XCTAssertNil(LocalCoverImageCache.memoryImage(bookID: bookID, relativePath: relPath))

        let loaded = await LocalCoverImageCache.loadImage(bookID: bookID, relativePath: relPath)
        XCTAssertNotNil(loaded)
        XCTAssertNotNil(LocalCoverImageCache.memoryImage(bookID: bookID, relativePath: relPath))

        LocalCoverImageCache.trimMemory()
        XCTAssertNil(LocalCoverImageCache.memoryImage(bookID: bookID, relativePath: relPath))
    }

    func testTTSFloatingOrbSnapsToNearestEdgeAndClampsVerticalBounds() {
        let size = CGSize(width: 390, height: 844)

        let leftSnap = TTSFloatingOrbGeometry.snappedEdgeAndRatio(for: CGPoint(x: 90, y: 20), in: size)
        XCTAssertTrue(leftSnap.isLeadingEdge)
        XCTAssertEqual(leftSnap.yRatio, 0, accuracy: 0.001)

        let rightSnap = TTSFloatingOrbGeometry.snappedEdgeAndRatio(for: CGPoint(x: 320, y: 900), in: size)
        XCTAssertFalse(rightSnap.isLeadingEdge)
        XCTAssertEqual(rightSnap.yRatio, 1, accuracy: 0.001)

        let centerRight = TTSFloatingOrbGeometry.centerPosition(in: size, isLeadingEdge: false, yRatio: 0.5)
        XCTAssertEqual(
            centerRight.x,
            size.width - TTSFloatingOrbGeometry.horizontalInset - TTSFloatingOrbGeometry.orbSize / 2,
            accuracy: 0.001
        )
        let bounds = TTSFloatingOrbGeometry.verticalBounds(in: size.height)
        XCTAssertEqual(centerRight.y, (bounds.minY + bounds.maxY) / 2, accuracy: 0.001)

        // Wide mini-capsule stays fully inside both left and right horizontal margins
        let pillSize = CGSize(width: TTSFloatingOrbGeometry.pillWidth, height: TTSFloatingOrbGeometry.pillHeight)
        let pillRight = TTSFloatingOrbGeometry.centerPosition(in: size, itemSize: pillSize, isLeadingEdge: false, yRatio: 0.8)
        XCTAssertEqual(pillRight.x + pillSize.width / 2, size.width - TTSFloatingOrbGeometry.horizontalInset, accuracy: 0.001)
        let pillLeft = TTSFloatingOrbGeometry.centerPosition(in: size, itemSize: pillSize, isLeadingEdge: true, yRatio: 0.8)
        XCTAssertEqual(pillLeft.x - pillSize.width / 2, TTSFloatingOrbGeometry.horizontalInset, accuracy: 0.001)
    }

    func testDiscoverScrollOptimizationLimitsAndShelfEquality() {
        XCTAssertGreaterThanOrEqual(DiscoverView.maxConcurrentAggregatedShelves, 2)
        XCTAssertLessThanOrEqual(DiscoverView.maxConcurrentAggregatedShelves, 6)
        XCTAssertGreaterThanOrEqual(DiscoverView.lazyShelfDwellMilliseconds, 40)

        let bookA = SearchBookResult(
            id: "book-1", title: "书一", author: "作者", intro: "", coverURL: "https://cdn.test/1.jpg",
            bookURL: "https://site.test/1", tocURL: "toc", latestChapter: nil,
            sourceName: "源", sourceIdentifier: "src", sourceType: .legadoSource
        )
        let shelf1 = DiscoverShelfState(
            id: "s1", sourceURL: "src", sourceName: "源", kind: nil,
            title: "热榜", books: [bookA], isLoading: false, hasLoaded: true, errorMessage: nil
        )
        let shelf2 = shelf1
        var shelf3 = shelf1
        shelf3.isLoading = true

        XCTAssertEqual(shelf1, shelf2)
        XCTAssertNotEqual(shelf1, shelf3)
    }

    @MainActor
    func testDiscoverCancellationClassifierAndCompactLoaderSizing() {
        XCTAssertTrue(DiscoverView.isCancellationError(CancellationError()))
        XCTAssertTrue(DiscoverView.isCancellationError(URLError(.cancelled)))
        XCTAssertTrue(DiscoverView.isCancellationError(NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled)))
        XCTAssertFalse(DiscoverView.isCancellationError(URLError(.timedOut)))

        // A large 240x240 animated image inside AppLoadingIndicator(compact: true) must stay bounded within its compact frame.
        let largeImage = UIGraphicsImageRenderer(size: CGSize(width: 240, height: 240)).image { ctx in
            UIColor.systemPink.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 240, height: 240))
        }
        let host = UIHostingController(rootView: CachedAnimatedUIImageView(image: largeImage, size: 24).frame(width: 24, height: 24))
        let fitted = host.sizeThatFits(in: CGSize(width: 200, height: 200))
        XCTAssertLessThanOrEqual(fitted.width, 25)
        XCTAssertLessThanOrEqual(fitted.height, 25)
    }
}
