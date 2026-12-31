import Foundation
import SwiftData
import Testing
@testable import NovelReader

@Suite("M7 系统分享收件箱协调器与路径安全")
struct ShareInboxCoordinatorTests {

    @Test("防路径穿越拦截非法相对路径并放行正常子路径")
    func pathSafetyRejectsTraversal() throws {
        let tempBase = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShareInboxSafety_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempBase, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempBase) }

        #expect(!ShareInboxPathSafety.isSafeRelativePath("../secret.txt"))
        #expect(!ShareInboxPathSafety.isSafeRelativePath("Files/../../escape.txt"))
        #expect(!ShareInboxPathSafety.isSafeRelativePath("/etc/passwd"))
        #expect(!ShareInboxPathSafety.isSafeRelativePath("Files\\win.txt"))
        #expect(!ShareInboxPathSafety.isSafeRelativePath(""))

        #expect(ShareInboxPathSafety.isSafeRelativePath("Files/sample_book.epub"))
        let validated = ShareInboxPathSafety.validatedFileURL(
            baseDirectory: tempBase,
            relativePath: "Files/sample_book.epub"
        )
        #expect(validated != nil)
        #expect(validated?.lastPathComponent == "sample_book.epub")
        #expect(
            ShareInboxPathSafety.validatedFileURL(
                baseDirectory: tempBase,
                relativePath: "../escape.txt"
            ) == nil
        )
    }

    @Test("收件箱目录不存在时优雅降级返回零记录")
    @MainActor
    func missingInboxDegradesGracefully() async throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Book.self, Chapter.self, Bookmark.self, configurations: config)
        let nonexistent = FileManager.default.temporaryDirectory
            .appendingPathComponent("NonExistentShareInbox_\(UUID().uuidString)", isDirectory: true)

        let coordinator = ShareInboxCoordinator()
        let result = await coordinator.drainInbox(
            at: nonexistent,
            modelContext: container.mainContext,
            onEnqueueFile: { _ in }
        )

        #expect(result.importedArticlesCount == 0)
        #expect(result.forwardedFilesCount == 0)
        #expect(result.discardedInvalidCount == 0)
    }

    @Test("收件箱消费纯文本、文件与恶意路径载荷后自动清理")
    @MainActor
    func drainsPlainTextFileAndDiscardsTraversal() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("ShareInboxTest_\(UUID().uuidString)", isDirectory: true)
        let inboxDir = root.appendingPathComponent("ShareInbox", isDirectory: true)
        let filesDir = inboxDir.appendingPathComponent("Files", isDirectory: true)
        let booksRoot = root.appendingPathComponent("Books", isDirectory: true)
        try fm.createDirectory(at: filesDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: booksRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601

        // 1. Plain text payload -> should save to Bookshelf under "稍后阅读"
        let textPayload = ShareInboxPayload(
            id: UUID(),
            kind: .plainText,
            title: "夜雨随笔",
            urlString: nil,
            textContent: "窗外夜雨淅沥，案头青灯如豆，翻开旧书竟觉心安。这是一段来自系统分享的长文本测试内容。",
            relativeFilePath: nil,
            originalFileName: nil,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        try encoder.encode(textPayload).write(to: inboxDir.appendingPathComponent("\(textPayload.id.uuidString).json"))

        // 2. Valid file payload -> should forward to AppFileImport callback
        let sampleFileID = UUID()
        let storedFileName = "\(sampleFileID.uuidString)_demo.txt"
        try Data("第一章 试读\n正文内容".utf8).write(to: filesDir.appendingPathComponent(storedFileName))
        let filePayload = ShareInboxPayload(
            id: sampleFileID,
            kind: .file,
            title: "demo.txt",
            urlString: nil,
            textContent: nil,
            relativeFilePath: "Files/\(storedFileName)",
            originalFileName: "demo.txt",
            createdAt: Date(timeIntervalSince1970: 1_700_000_010)
        )
        try encoder.encode(filePayload).write(to: inboxDir.appendingPathComponent("\(filePayload.id.uuidString).json"))

        // 3. Traversal payload -> must be discarded safely
        let badPayload = ShareInboxPayload(
            id: UUID(),
            kind: .file,
            title: "evil.txt",
            urlString: nil,
            textContent: nil,
            relativeFilePath: "../outside.txt",
            originalFileName: "evil.txt",
            createdAt: Date(timeIntervalSince1970: 1_700_000_020)
        )
        try encoder.encode(badPayload).write(to: inboxDir.appendingPathComponent("\(badPayload.id.uuidString).json"))

        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Book.self, Chapter.self, Bookmark.self, configurations: config)
        let coordinator = ShareInboxCoordinator()
        var forwardedURLs: [URL] = []

        let result = await coordinator.drainInbox(
            at: inboxDir,
            modelContext: container.mainContext,
            storageRoot: booksRoot,
            onEnqueueFile: { url in
                forwardedURLs.append(url)
            }
        )

        #expect(result.importedArticlesCount == 1)
        #expect(result.forwardedFilesCount == 1)
        #expect(result.discardedInvalidCount == 1)
        #expect(forwardedURLs.count == 1)
        #expect(forwardedURLs.first?.lastPathComponent == "demo.txt")

        let books = try container.mainContext.fetch(FetchDescriptor<Book>())
        #expect(books.count == 1)
        #expect(books.first?.title == "夜雨随笔")
        #expect(books.first?.shelfGroup == "稍后阅读")

        let remainingJSONs = (try? fm.contentsOfDirectory(at: inboxDir, includingPropertiesForKeys: nil))?
            .filter { $0.pathExtension == "json" } ?? []
        #expect(remainingJSONs.isEmpty)
    }

    @Test("离线抓取报 ExtractionError.networkFailure 时保留网页链接队列并在恢复联网后成功导入")
    @MainActor
    func keepsOfflineWebURLQueuedUntilNetworkRecovers() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("ShareInboxOffline_\(UUID().uuidString)", isDirectory: true)
        let inboxDir = root.appendingPathComponent("ShareInbox", isDirectory: true)
        let booksRoot = root.appendingPathComponent("Books", isDirectory: true)
        try fm.createDirectory(at: inboxDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: booksRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let webPayload = ShareInboxPayload(
            id: UUID(),
            kind: .webURL,
            title: "地铁分享好文",
            urlString: "https://example.com/article/42",
            textContent: "【好文推荐】https://example.com/article/42",
            relativeFilePath: nil,
            originalFileName: nil,
            createdAt: .now
        )
        let envelopeURL = inboxDir.appendingPathComponent("\(webPayload.id.uuidString).json")
        try encoder.encode(webPayload).write(to: envelopeURL)

        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Book.self, Chapter.self, Bookmark.self, configurations: config)
        let coordinator = ShareInboxCoordinator()

        // 1. Offline attempt throws wrapped ExtractionError.networkFailure -> must stay queued (not deleted or turned into 1-line link stub)
        let offlineResult = await coordinator.drainInbox(
            at: inboxDir,
            modelContext: container.mainContext,
            storageRoot: booksRoot,
            fetchArticle: { _ in
                throw WebArticleExtractor.ExtractionError.networkFailure("NSURLErrorNotConnectedToInternet")
            },
            onEnqueueFile: { _ in }
        )
        #expect(offlineResult.importedArticlesCount == 0)
        #expect(offlineResult.discardedInvalidCount == 0)
        #expect(fm.fileExists(atPath: envelopeURL.path))
        #expect(((try? container.mainContext.fetch(FetchDescriptor<Book>())) ?? []).isEmpty)

        // 2. Online retry succeeds -> imports full article and deletes envelope
        let onlineResult = await coordinator.drainInbox(
            at: inboxDir,
            modelContext: container.mainContext,
            storageRoot: booksRoot,
            fetchArticle: { urlStr in
                ExtractedWebArticle(
                    title: "联网恢复后的完整长文",
                    author: "专栏作者",
                    siteName: "示例站点",
                    sourceURL: urlStr,
                    excerpt: "正文摘要",
                    bodyText: String(repeating: "恢复联网后抓取到的完整正文段落。\n", count: 12),
                    wordCount: 180,
                    coverImageURL: nil
                )
            },
            onEnqueueFile: { _ in }
        )
        #expect(onlineResult.importedArticlesCount == 1)
        #expect(!fm.fileExists(atPath: envelopeURL.path))
        let books = try container.mainContext.fetch(FetchDescriptor<Book>())
        #expect(books.count == 1)
        #expect(books.first?.title == "联网恢复后的完整长文")
    }

    @Test("文件载荷暂存至 temporaryDirectory/ShareInboxStaging 且自动清理超过 24 小时的孤立共享文件")
    @MainActor
    func stagesFilesInTemporaryDirectoryAndPrunesStaleOrphans() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("ShareInboxOrphanTest_\(UUID().uuidString)", isDirectory: true)
        let inboxDir = root.appendingPathComponent("ShareInbox", isDirectory: true)
        let filesDir = inboxDir.appendingPathComponent("Files", isDirectory: true)
        try fm.createDirectory(at: filesDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        // 1. Stale orphan (> 24h old, no referencing .json) -> must be deleted
        let staleOrphan = filesDir.appendingPathComponent("stale_orphan.epub")
        try Data("stale".utf8).write(to: staleOrphan)
        try fm.setAttributes(
            [.modificationDate: Date.now.addingTimeInterval(-90_000)],
            ofItemAtPath: staleOrphan.path
        )

        // 2. Fresh orphan (< 24h old, e.g. Share Extension mid-write) -> must be preserved
        let freshOrphan = filesDir.appendingPathComponent("fresh_in_flight.epub")
        try Data("fresh".utf8).write(to: freshOrphan)

        // 3. Valid file envelope -> must stage into temporaryDirectory/ShareInboxStaging/<UUID>/
        let validID = UUID()
        let storedName = "\(validID.uuidString)_book.txt"
        try Data("第一章 测试".utf8).write(to: filesDir.appendingPathComponent(storedName))
        let payload = ShareInboxPayload(
            id: validID,
            kind: .file,
            title: "book.txt",
            urlString: nil,
            textContent: nil,
            relativeFilePath: "Files/\(storedName)",
            originalFileName: "book.txt",
            createdAt: .now
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(payload).write(to: inboxDir.appendingPathComponent("\(validID.uuidString).json"))

        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Book.self, Chapter.self, Bookmark.self, configurations: config)
        let coordinator = ShareInboxCoordinator()
        var stagedURLs: [URL] = []

        let result = await coordinator.drainInbox(
            at: inboxDir,
            modelContext: container.mainContext,
            onEnqueueFile: { stagedURLs.append($0) }
        )
        defer {
            for url in stagedURLs {
                AppFileImport.cleanupInboxFileIfNeeded(url)
            }
        }

        #expect(result.forwardedFilesCount == 1)
        let staged = try #require(stagedURLs.first)
        let tempStagingPrefix = fm.temporaryDirectory
            .appendingPathComponent("ShareInboxStaging", isDirectory: true)
            .resolvingSymlinksInPath()
            .path + "/"
        #expect(staged.resolvingSymlinksInPath().path.hasPrefix(tempStagingPrefix))
        #expect(!fm.fileExists(atPath: staleOrphan.path))
        #expect(fm.fileExists(atPath: freshOrphan.path))
    }
}
