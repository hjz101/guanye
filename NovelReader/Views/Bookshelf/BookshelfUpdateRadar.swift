import Foundation
import Observation
import SwiftData

/// Owns physical request slots across batches, including providers that ignore cancellation.
/// No task-group scope waits for a timed-out provider to return.
@Observable @MainActor
final class BookshelfUpdateCoordinator {
    static let shared = BookshelfUpdateCoordinator()
    static let concurrencyLimit = 3
    let maxConcurrent: Int
    static let timeoutSeconds: UInt64 = 30

    enum State: Equatable {
        case checking, caching(Int), success(Int), failed(String), cancelled

        var isPending: Bool {
            switch self {
            case .checking, .caching: return true
            default: return false
            }
        }
    }
    struct Entry: Identifiable {
        let id: UUID
        let title: String
        var state: State
        var cacheMessage: String? = nil
    }
    struct Job {
        let book: Book
        let provider: any BookContentProvider
        let descriptor: BookDescriptor

        @MainActor
        init(book: Book, provider: any BookContentProvider) {
            self.book = book
            self.provider = provider
            self.descriptor = BookDescriptor(book: book)
        }
    }
    private struct CacheTarget {
        let chapterID: UUID
        let meta: ChapterMeta
    }
    typealias TimeoutScheduler = (@escaping @MainActor () -> Void) -> Task<Void, Never>

    private(set) var entries: [Entry] = []
    private(set) var isRunning = false
    private var generation = UUID()
    private var pending: [Job] = []
    private var active: [UUID: Task<Void, Never>] = [:]
    private var requestByBook: [UUID: UUID] = [:]
    private var timers: [UUID: Task<Void, Never>] = [:]
    private var waiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var context: ModelContext?
    private var privacyState: () -> (isLocked: Bool, generation: UInt64) = { (false, 0) }
    private var privacyGeneration: UInt64 = 0
    private var environmentLocked = false
    private var precacheLatestChapter = false
    private let now: () -> Date
    private let scheduleTimeout: TimeoutScheduler

    init(maxConcurrent: Int = BookshelfUpdateCoordinator.concurrencyLimit,
         now: @escaping () -> Date = Date.init, scheduleTimeout: @escaping TimeoutScheduler = { action in
        Task { @MainActor in
            do { try await Task.sleep(for: .seconds(BookshelfUpdateCoordinator.timeoutSeconds)) }
            catch { return }
            action()
        }
    }) {
        self.maxConcurrent = min(max(1, maxConcurrent), LegadoExecutor.workerLimit)
        self.now = now
        self.scheduleTimeout = scheduleTimeout
    }

    static func provider(
        for book: Book,
        sources: [BookSourceRecord],
        api: CustomAPISettingsSnapshot
    ) -> (any BookContentProvider)? {
        if book.sourceType == .customAPI, api.isEnabled {
            return CustomAPIProvider(config: api)
        }
        guard book.sourceType.isLegadoBacked else { return nil }
        let matched = sources.first(where: { $0.sourceURL == book.sourceIdentifier && $0.enabled })
            ?? sources.first(where: { $0.sourceURL == book.sourceIdentifier })
        guard let source = matched?.parsedSource else { return nil }
        return LegadoProvider(source: source)
    }

    static func jobs(
        books: [Book],
        sources: [BookSourceRecord],
        api: CustomAPISettingsSnapshot,
        includeDisabled: Bool = false
    ) -> [Job] {
        let enabledSourcesByURL = Dictionary(
            sources.filter(\.enabled).map { ($0.sourceURL, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        return books.compactMap { book in
            guard book.resolvedMediaCategory == .novel else { return nil }
            if !includeDisabled && book.autoUpdateDisabled { return nil }
            if book.sourceType == .customAPI, api.isEnabled {
                return Job(book: book, provider: CustomAPIProvider(config: api))
            }
            guard book.sourceType.isLegadoBacked,
                  let source = enabledSourcesByURL[book.sourceIdentifier]?.parsedSource else { return nil }
            return Job(book: book, provider: LegadoProvider(source: source))
        }
    }

    func setPrivacyLocked(_ locked: Bool) {
        environmentLocked = locked
        if locked { cancel() }
    }

    func start(jobs: [Job], context: ModelContext, precacheLatestChapter: Bool = false,
               privacyState: @escaping () -> (isLocked: Bool, generation: UInt64) = { (false, 0) }) {
        guard !isRunning, !environmentLocked, !privacyState().isLocked else { return }
        generation = UUID()
        self.context = context
        self.precacheLatestChapter = precacheLatestChapter
        self.privacyState = privacyState
        privacyGeneration = privacyState().generation
        entries = jobs.map { Entry(id: $0.book.id, title: $0.book.title, state: .checking) }
        pending = jobs
        isRunning = !jobs.isEmpty
        let batch = generation
        // Every book owns a deadline from the moment the batch starts, so a stuck transport can
        // never strand the queue. `pump()` restarts it when the request really leaves the queue,
        // so a book that waited 25s still gets its full budget instead of 5.
        for job in jobs {
            let id = job.book.id
            timers[id] = scheduleTimeout { [weak self] in self?.timeout(bookID: id, batch: batch) }
        }
        pump()
    }

    func cancel() {
        guard isRunning else { return }
        generation = UUID()
        for index in entries.indices where entries[index].state.isPending { entries[index].state = .cancelled }
        pending.removeAll()
        for request in requestByBook.values { active[request]?.cancel() }
        requestByBook.removeAll()
        for timer in timers.values { timer.cancel() }
        timers.removeAll()
        isRunning = false
        context = nil
        resumeWaiters()
    }

    /// Cancels any active check and clears batch results so the radar panel can be fully dismissed.
    func dismiss() {
        cancel()
        entries.removeAll()
    }

    func waitForCompletion() async {
        let waiterID = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if isRunning, !Task.isCancelled { waiters[waiterID] = continuation }
                else { continuation.resume() }
            }
        } onCancel: {
            // SwiftUI may replace its refresh task while the progress card updates.
            // A waiter does not own the batch; only explicit cancel/privacy/deadlines do.
            Task { @MainActor [weak self] in
                self?.waiters.removeValue(forKey: waiterID)?.resume()
            }
        }
    }

    private func resumeWaiters() {
        let completed = Array(waiters.values)
        waiters.removeAll()
        for waiter in completed { waiter.resume() }
    }

    private func valid(_ batch: UUID) -> Bool {
        guard batch == generation, isRunning else { return false }
        let state = privacyState()
        guard !environmentLocked, !state.isLocked, state.generation == privacyGeneration else {
            cancel()
            return false
        }
        return true
    }

    private func pump() {
        let batch = generation
        guard valid(batch) else { return }
        while active.count < maxConcurrent, !pending.isEmpty {
            guard valid(batch) else { return }
            let job = pending.removeFirst()
            let descriptor = job.descriptor
            let provider = job.provider
            let request = UUID()
            requestByBook[descriptor.id] = request
            let id = descriptor.id
            // Restart this book's deadline now that it is actually in flight.
            timers.removeValue(forKey: id)?.cancel()
            timers[id] = scheduleTimeout { [weak self] in self?.timeout(bookID: id, batch: batch) }
            active[request] = Task { [weak self] in
                let lifetime = ProviderRequestLifetime { [weak self] in
                    Task { @MainActor in self?.release(request: request) }
                }
                defer { lifetime.finish() }
                guard let self, self.valid(batch), !Task.isCancelled else {
                    self?.complete(request: request, descriptor: descriptor, batch: batch, result: .failure(CancellationError()))
                    return
                }
                let result: Result<[ChapterMeta], Error>
                do {
                    result = .success(try await ProviderRequestLifetime.$current.withValue(lifetime) {
                        try await provider.fetchChapters(for: descriptor)
                    })
                } catch { result = .failure(error) }
                if let latest = self.complete(request: request, descriptor: descriptor, batch: batch, result: result) {
                    let content: Result<ParsedStructuredChapter, Error>
                    do {
                        content = .success(try await ProviderRequestLifetime.$current.withValue(lifetime) {
                            try Task.checkCancellation()
                            if let legado = provider as? LegadoProvider {
                                return try await legado.fetchStructuredContent(for: descriptor, chapter: latest.meta)
                            }
                            let text = try await provider.fetchContent(for: descriptor, chapter: latest.meta)
                            return ParsedStructuredChapter(plainText: text, comments: .empty)
                        })
                    } catch { content = .failure(error) }
                    self.completeCache(request: request, descriptor: descriptor, target: latest,
                                       batch: batch, result: content)
                }
            }
        }
    }

    private func release(request: UUID) {
        active.removeValue(forKey: request)
        pump()
    }

    @discardableResult
    private func complete(request: UUID, descriptor: BookDescriptor, batch: UUID, result: Result<[ChapterMeta], Error>) -> CacheTarget? {
        let bookID = descriptor.id
        guard valid(batch), requestByBook[bookID] == request,
              let index = entries.firstIndex(where: { $0.id == bookID }), let context else {
            return nil // Logical return alone cannot release a detached worker/transport lease.
        }
        do {
            let fetched = try result.get()
            // Duplicate source indices are tolerated here: `mergeOnlineDirectory` collapses them.
            // Rejecting them made the radar and `refreshTOC` persist different states for one source.
            guard !fetched.isEmpty, fetched.allSatisfy({ $0.index >= 0 }) else {
                throw BookProviderError.parseError("目录为空或章节序号非法")
            }
            let id = bookID
            let query = FetchDescriptor<Book>(predicate: #Predicate { $0.id == id })
            if let book = try context.fetch(query).first, book.isOnlineNovel {
                guard matchesSource(book, descriptor: descriptor) else {
                    throw BookProviderError.parseError("书源已变化，已忽略旧目录")
                }
                let added = book.mergeOnlineDirectory(fetched, in: context, discoveredAt: now())
                if added > 0 {
                    UpdateCadenceStore.shared.recordUpdate(
                        bookID: book.id,
                        bookTitle: book.title,
                        addedChapters: added,
                        at: now()
                    )
                    FattenGoalAlertManager.shared.evaluateAfterUpdate(book: book)
                }
                try context.save()
                if precacheLatestChapter, added > 0, let latest = book.sortedChapters.last,
                   latest.cachedContent?.isEmpty != false {
                    entries[index].state = .caching(added)
                    return CacheTarget(chapterID: latest.id, meta: latest.meta)
                }
                entries[index].state = .success(added)
            } else {
                entries[index].state = .failed("书籍已移出书架或不再是在线小说")
            }
        } catch {
            entries[index].state = .failed(error.localizedDescription)
        }
        finishRequest(bookID: bookID)
        return nil
    }

    private func completeCache(request: UUID, descriptor: BookDescriptor, target: CacheTarget, batch: UUID,
                               result: Result<ParsedStructuredChapter, Error>) {
        let bookID = descriptor.id
        guard valid(batch), requestByBook[bookID] == request,
              let index = entries.firstIndex(where: { $0.id == bookID }),
              case .caching(let added) = entries[index].state, let context else { return }
        let bookTitle = entries[index].title
        let downloadID = OfflineDownloadManager.shared.beginMirrored(
            kind: .chapter, bookID: bookID, bookTitle: bookTitle, title: "最新章预缓存"
        )
        var cachedBytes: Int64 = 0
        defer { OfflineDownloadManager.shared.finishMirrored(id: downloadID, bytes: cachedBytes) }
        do {
            let parsed = try result.get()
            guard !parsed.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw BookProviderError.parseError("最新章正文为空")
            }
            let id = bookID
            let book = try context.fetch(FetchDescriptor<Book>(predicate: #Predicate { $0.id == id })).first
            if let book, book.isOnlineNovel, matchesSource(book, descriptor: descriptor),
               let chapter = book.chapters.first(where: { $0.id == target.chapterID && $0.meta == target.meta }) {
                chapter.cachedContent = parsed.plainText
                if !parsed.comments.anchors.isEmpty {
                    chapter.cachedCommentsJSON = String(data: try JSONEncoder().encode(parsed.comments), encoding: .utf8)
                }
                try context.save()
                cachedBytes = Int64(parsed.plainText.utf8.count)
                entries[index].cacheMessage = "最新章已缓存"
            } else {
                entries[index].cacheMessage = "预缓存未保存：书源或章节已变化"
            }
        } catch {
            entries[index].cacheMessage = "预缓存失败：\(error.localizedDescription)"
        }
        entries[index].state = .success(added) // A body failure never hides a successful directory check.
        finishRequest(bookID: bookID)
    }

    private func matchesSource(_ book: Book, descriptor: BookDescriptor) -> Bool {
        book.id == descriptor.id && book.sourceType == descriptor.sourceType
            && book.sourceIdentifier == descriptor.sourceIdentifier
            && book.bookURL == descriptor.bookURL && book.tocURL == descriptor.tocURL
    }

    private func finishRequest(bookID: UUID) {
        requestByBook.removeValue(forKey: bookID)
        timers.removeValue(forKey: bookID)?.cancel()
        finishOrPump()
    }

    private func timeout(bookID: UUID, batch: UUID) {
        guard valid(batch), let index = entries.firstIndex(where: { $0.id == bookID }), entries[index].state.isPending else { return }
        if case .caching(let added) = entries[index].state {
            entries[index].state = .success(added)
            entries[index].cacheMessage = "预缓存超时"
        } else {
            entries[index].state = .failed("检查超时（含排队，30 秒）")
        }
        pending.removeAll { $0.book.id == bookID }
        if let request = requestByBook.removeValue(forKey: bookID) { active[request]?.cancel() }
        timers.removeValue(forKey: bookID)?.cancel()
        // Keep its physical slot through provider, worker and transport completion.
        finishOrPump()
    }

    private func finishOrPump() {
        if entries.allSatisfy({ !$0.state.isPending }) {
            isRunning = false
            context = nil
            resumeWaiters()
        } else { pump() }
    }

    var completedCount: Int { entries.filter { !$0.state.isPending }.count }

    var summary: String {
        var success = 0, failed = 0, cancelled = 0, added = 0
        for entry in entries {
            switch entry.state {
            case .checking, .caching: break
            case .success(let count): success += 1; added += count
            case .failed: failed += 1
            case .cancelled: cancelled += 1
            }
        }
        return "成功 \(success) · 失败 \(failed) · 取消 \(cancelled) · 新增 \(added) 章"
    }
}

// Keep the original shelf/test call sites on the same coordinator, not a second scheduler.
typealias BookshelfUpdateRadar = BookshelfUpdateCoordinator
