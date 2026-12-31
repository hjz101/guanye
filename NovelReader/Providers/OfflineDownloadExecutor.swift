import Foundation
import SwiftData
import CryptoKit

/// Captured at admission, never reconstructed from a title or a source index after suspension.
struct OfflineChapterTarget: Equatable, Sendable {
    let chapterID: UUID
    let position: Int
    let meta: ChapterMeta
    let sourceType: BookSourceType
    let sourceIdentifier: String
    let bookURL: String
    let tocURL: String
    let directoryHash: String

    init(
        chapterID: UUID,
        position: Int,
        meta: ChapterMeta,
        sourceType: BookSourceType,
        sourceIdentifier: String,
        bookURL: String,
        tocURL: String,
        directoryHash: String
    ) {
        self.chapterID = chapterID
        self.position = position
        self.meta = meta
        self.sourceType = sourceType
        self.sourceIdentifier = sourceIdentifier
        self.bookURL = bookURL
        self.tocURL = tocURL
        self.directoryHash = directoryHash
    }

    init(
        chapterID: UUID,
        position: Int,
        meta: ChapterMeta,
        sourceType: BookSourceType,
        sourceIdentifier: String,
        bookURL: String,
        tocURL: String,
        directoryIDs: [UUID]
    ) {
        self.init(
            chapterID: chapterID,
            position: position,
            meta: meta,
            sourceType: sourceType,
            sourceIdentifier: sourceIdentifier,
            bookURL: bookURL,
            tocURL: tocURL,
            directoryHash: Self.hash(directoryIDs)
        )
    }

    static func hash(_ ids: [UUID]) -> String {
        SHA256.hash(data: Data(ids.map(\.uuidString).joined().utf8)).description
    }

    @MainActor
    func matches(_ book: Book) -> Bool {
        let ordered = book.sortedChapters
        return book.sourceType == sourceType && book.sourceIdentifier == sourceIdentifier
            && book.bookURL == bookURL && book.tocURL == tocURL
            && Self.hash(ordered.map(\.id)) == directoryHash && ordered.indices.contains(position)
            && ordered[position].id == chapterID && ordered[position].meta == meta
    }
}

extension OfflineDownloadTask {
    @MainActor
    static func chapterTasks(for book: Book, positions: [Int], kind requestedKind: OfflineDownloadKind? = nil) -> [Self] {
        let chapters = book.sortedChapters
        let directoryKey = OfflineChapterTarget.hash(chapters.map(\.id))
        let kind: OfflineDownloadKind = requestedKind ?? (book.isAudioBook ? .audioEpisode : (book.isMangaBook ? .mangaPage : .chapter))
        return positions.compactMap { position in
            guard chapters.indices.contains(position) else { return nil }
            let chapter = chapters[position]
            if kind == .chapter, chapter.cachedContent?.isEmpty == false { return nil }
            let target = OfflineChapterTarget(chapterID: chapter.id, position: position, meta: chapter.meta,
                sourceType: book.sourceType, sourceIdentifier: book.sourceIdentifier,
                bookURL: book.bookURL, tocURL: book.tocURL, directoryHash: directoryKey)
            // A changed source/metadata gets a distinct ID; duplicate chapter titles never collide.
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            let metadata = (try? encoder.encode(chapter.meta).base64EncodedString()) ?? ""
            let fields = [kind.rawValue, book.sourceType.rawValue, book.sourceIdentifier, book.bookURL,
                          book.tocURL, directoryKey, chapter.id.uuidString, metadata]
            let identity = fields.map { "\($0.utf8.count):\($0)" }.joined()
            let id = "offline-\(book.id)-\(SHA256.hash(data: Data(identity.utf8)).description)"
            return Self(id: id, kind: kind, bookID: book.id, bookTitle: book.title,
                        title: chapter.title, chapterTarget: target)
        }
    }
}

@MainActor
final class OfflineDownloadExecutor {
    let modelContext: ModelContext
    let apiSnapshot: @MainActor () -> CustomAPISettingsSnapshot
    let privacyState: @MainActor () -> (locked: Bool, generation: UInt64)

    init(modelContext: ModelContext,
         apiSnapshot: @escaping @MainActor () -> CustomAPISettingsSnapshot,
         privacyState: @escaping @MainActor () -> (locked: Bool, generation: UInt64)) {
        self.modelContext = modelContext
        self.apiSnapshot = apiSnapshot
        self.privacyState = privacyState
    }

    func run(_ task: OfflineDownloadTask) async throws -> Int64 {
        let privacy = privacyState()
        guard !privacy.locked else { throw CancellationError() }
        guard let target = task.chapterTarget else {
            throw BookProviderError.notConfigured("任务缺少章节身份，请从阅读页重新加入队列")
        }
        let id = task.bookID
        let query = FetchDescriptor<Book>(predicate: #Predicate { $0.id == id })
        guard let book = try modelContext.fetch(query).first else {
            throw BookProviderError.fileNotFound("书籍已移出书架")
        }
        let validate: @MainActor @Sendable () throws -> Void = { [self] in
            try Task.checkCancellation()
            let current = privacyState()
            guard !current.locked, current.generation == privacy.generation else { throw CancellationError() }
            guard !book.isDeleted, target.matches(book) else {
                throw BookProviderError.parseError("书源或目录已变更，请重新加入下载队列")
            }
        }
        try validate()
        let descriptor = BookDescriptor(book: book)
        let source: LegadoBookSource?
        if book.sourceType.isLegadoBacked {
            let sourceURL = book.sourceIdentifier
            let query = FetchDescriptor<BookSourceRecord>(predicate: #Predicate { $0.sourceURL == sourceURL })
            source = try modelContext.fetch(query).first?.parsedSource
            guard source != nil else { throw BookProviderError.notConfigured("未找到书源配置") }
        } else { source = nil }

        switch task.kind {
        case .chapter:
            let parsed: ParsedStructuredChapter
            if book.sourceType == .customAPI {
                let provider = CustomAPIProvider(config: apiSnapshot())
                let text = try await provider.fetchContent(for: descriptor, chapter: target.meta)
                try validate()
                let comments = await provider.fetchComments(for: descriptor, chapter: target.meta)
                parsed = ParsedStructuredChapter(plainText: text, comments: comments)
            } else if let source {
                parsed = try await LegadoProvider(source: source).fetchStructuredContent(for: descriptor, chapter: target.meta)
            } else { throw BookProviderError.notConfigured("该书不支持在线章节缓存") }
            try validate()
            guard !parsed.plainText.isEmpty else { throw BookProviderError.parseError("章节正文为空") }
            let chapter = book.sortedChapters[target.position]
            let comments = String(data: try JSONEncoder().encode(parsed.comments), encoding: .utf8)
            let previousContent = chapter.cachedContent
            let previousComments = chapter.cachedCommentsJSON
            chapter.cachedContent = parsed.plainText
            chapter.cachedCommentsJSON = comments
            do { try modelContext.save() } catch {
                chapter.cachedContent = previousContent
                chapter.cachedCommentsJSON = previousComments
                throw error
            }
            return Int64(parsed.plainText.utf8.count + (comments?.utf8.count ?? 0))
        case .audioEpisode:
            guard let source else { throw BookProviderError.notConfigured("该书不支持有声下载") }
            let stream = try await LegadoProvider(source: source).fetchAudioStream(for: descriptor, chapter: target.meta)
            try validate()
            guard let file = try await AudioEpisodeCache.shared.downloadEpisode(
                bookID: id,
                chapterIndex: target.meta.index,
                stream: stream,
                sourceBaseURL: source.bookSourceUrl,
                beforeCommit: validate
            ) else { throw BookProviderError.parseError("该音频流不支持离线缓存") }
            try validate()
            return Int64((try file.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? 0)
        case .mangaPage:
            guard let source else { throw BookProviderError.notConfigured("该书不支持漫画下载") }
            let images: [LegadoProvider.ResolvedMangaImage]
            if let cached = MangaImageCache.shared.cachedChapterImages(for: descriptor, chapter: target.meta) {
                images = cached
            } else {
                images = try await LegadoProvider(source: source).fetchMangaImages(for: descriptor, chapter: target.meta)
            }
            try validate()
            guard !images.isEmpty else { throw BookProviderError.parseError("漫画章节没有图片") }
            let totalImages = images.count
            let taskID = task.id
            let sourceBaseURL = source.bookSourceUrl
            let maxPageConcurrency = 4
            var nextIndex = 0
            var completedImages = 0
            try await withThrowingTaskGroup(of: Void.self) { group in
                func enqueueNext() {
                    guard nextIndex < totalImages else { return }
                    let image = images[nextIndex]
                    nextIndex += 1
                    group.addTask {
                        try await validate()
                        _ = try await MangaImageCache.shared.fetchImage(image, sourceURL: sourceBaseURL, beforeCommit: validate)
                    }
                }
                for _ in 0..<min(maxPageConcurrency, totalImages) {
                    enqueueNext()
                }
                for try await _ in group {
                    try validate()
                    completedImages += 1
                    OfflineDownloadManager.shared.reportProgress(
                        id: taskID,
                        fraction: Double(completedImages) / Double(totalImages)
                    )
                    enqueueNext()
                }
            }
            try validate()
            MangaImageCache.shared.register(images, for: id)
            try MangaImageCache.shared.registerChapter(images, for: descriptor, chapter: target.meta)
            return MangaImageCache.shared.diskCacheSizeBytes(for: images)
        }
    }
}

extension OfflineDownloadManager {
    func configureProduction(modelContext: ModelContext,
                             apiSnapshot: @escaping @MainActor () -> CustomAPISettingsSnapshot) {
        let executor = OfflineDownloadExecutor(modelContext: modelContext, apiSnapshot: apiSnapshot) { [weak self] in
            (self?.isPrivacyLocked ?? true, self?.privacyGeneration ?? 0)
        }
        configure { task in try await executor.run(task) }
    }
}
