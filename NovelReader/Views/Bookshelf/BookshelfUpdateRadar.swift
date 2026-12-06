import Foundation
import Observation
import SwiftData

/// Owns physical request slots across batches, including providers that ignore cancellation.
/// No task-group scope waits for a timed-out provider to return.
@Observable @MainActor
final class BookshelfUpdateRadar {
    static let shared = BookshelfUpdateRadar()
    static let concurrencyLimit = 5 // Existing bookshelf source budget.
    static let timeoutSeconds: UInt64 = 30

    enum State: Equatable {
        case checking, success(Int), failed(String), cancelled
    }
    struct Entry: Identifiable {
        let id: UUID
        let title: String
        var state: State
    }
    struct Job {
        let book: Book
        let provider: any BookContentProvider
    }
    typealias TimeoutScheduler = (@escaping @MainActor () -> Void) -> Task<Void, Never>

    private(set) var entries: [Entry] = []
    private(set) var isRunning = false
    private var generation = UUID()
    private var pending: [Job] = []
    private var active: [UUID: Task<Void, Never>] = [:]
    private var requestByBook: [UUID: UUID] = [:]
    private var timers: [UUID: Task<Void, Never>] = [:]
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var context: ModelContext?
    private var privacyState: () -> (isLocked: Bool, generation: UInt64) = { (false, 0) }
    private var privacyGeneration: UInt64 = 0
    private var environmentLocked = false
    private var discoveredAt = Date.distantPast
    private let now: () -> Date
    private let scheduleTimeout: TimeoutScheduler

    init(now: @escaping () -> Date = Date.init, scheduleTimeout: @escaping TimeoutScheduler = { action in
        Task { @MainActor in
            do { try await Task.sleep(for: .seconds(BookshelfUpdateRadar.timeoutSeconds)) }
            catch { return }
            action()
        }
    }) {
        self.now = now
        self.scheduleTimeout = scheduleTimeout
    }

    static func jobs(books: [Book], sources: [BookSourceRecord], api: CustomAPISettingsSnapshot) -> [Job] {
        books.compactMap { book in
            guard book.resolvedMediaCategory == .novel else { return nil }
            if book.sourceType == .customAPI, api.isEnabled {
                return Job(book: book, provider: CustomAPIProvider(config: api))
            }
            guard book.sourceType.isLegadoBacked,
                  let source = sources.first(where: { $0.sourceURL == book.sourceIdentifier && $0.enabled })?.parsedSource else { return nil }
            return Job(book: book, provider: LegadoProvider(source: source))
        }
    }

    func setPrivacyLocked(_ locked: Bool) {
        environmentLocked = locked
        if locked { cancel() }
    }

    func start(jobs: [Job], context: ModelContext,
               privacyState: @escaping () -> (isLocked: Bool, generation: UInt64) = { (false, 0) }) {
        guard !isRunning, !environmentLocked, !privacyState().isLocked else { return }
        generation = UUID()
        self.context = context
        self.privacyState = privacyState
        privacyGeneration = privacyState().generation
        discoveredAt = now()
        entries = jobs.map { Entry(id: $0.book.id, title: $0.book.title, state: .checking) }
        pending = jobs
        isRunning = !jobs.isEmpty
        let batch = generation
        // Queued books also have a deadline: five stuck providers must not strand a batch.
        for job in jobs {
            let id = job.book.id
            timers[id] = scheduleTimeout { [weak self] in self?.timeout(bookID: id, batch: batch) }
        }
        pump()
    }

    func cancel() {
        guard isRunning else { return }
        generation = UUID()
        for index in entries.indices where entries[index].state == .checking { entries[index].state = .cancelled }
        pending.removeAll()
        for request in requestByBook.values { active[request]?.cancel() }
        requestByBook.removeAll()
        for timer in timers.values { timer.cancel() }
        timers.removeAll()
        isRunning = false
        context = nil
        resumeWaiters()
    }

    func waitForCompletion() async {
        let batch = generation
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if isRunning { waiters.append(continuation) }
                else { continuation.resume() }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, self.generation == batch else { return }
                self.cancel()
            }
        }
    }

    private func resumeWaiters() {
        let completed = waiters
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
        while active.count < Self.concurrencyLimit, !pending.isEmpty {
            guard valid(batch) else { return }
            let job = pending.removeFirst()
            let descriptor = BookDescriptor(book: job.book)
            let provider = job.provider
            let request = UUID()
            requestByBook[descriptor.id] = request
            active[request] = Task { [weak self] in
                guard let self, self.valid(batch), !Task.isCancelled else {
                    self?.complete(request: request, bookID: descriptor.id, batch: batch, result: .failure(CancellationError()))
                    return
                }
                let result: Result<[ChapterMeta], Error>
                do { result = .success(try await provider.fetchChapters(for: descriptor)) }
                catch { result = .failure(error) }
                self.complete(request: request, bookID: descriptor.id, batch: batch, result: result)
            }
        }
    }

    private func complete(request: UUID, bookID: UUID, batch: UUID, result: Result<[ChapterMeta], Error>) {
        active.removeValue(forKey: request)
        guard valid(batch), requestByBook[bookID] == request else {
            pump() // A late old request releases its physical slot, never its result.
            return
        }
        requestByBook.removeValue(forKey: bookID)
        timers.removeValue(forKey: bookID)?.cancel()
        guard let index = entries.firstIndex(where: { $0.id == bookID }), let context else { return }
        do {
            let fetched = try result.get()
            guard !fetched.isEmpty, Set(fetched.map(\.index)).count == fetched.count,
                  fetched.allSatisfy({ $0.index >= 0 }) else {
                throw BookProviderError.parseError("目录为空或章节序号重复")
            }
            let id = bookID
            let query = FetchDescriptor<Book>(predicate: #Predicate { $0.id == id })
            if let book = try context.fetch(query).first {
                let added = book.mergeOnlineDirectory(fetched, in: context, discoveredAt: discoveredAt)
                try context.save()
                entries[index].state = .success(added)
            } else {
                entries[index].state = .failed("书籍已移出书架")
            }
        } catch {
            entries[index].state = .failed(error.localizedDescription)
        }
        finishOrPump()
    }

    private func timeout(bookID: UUID, batch: UUID) {
        guard valid(batch), let index = entries.firstIndex(where: { $0.id == bookID }), entries[index].state == .checking else { return }
        entries[index].state = .failed("检查超时（含排队，30 秒）")
        pending.removeAll { $0.book.id == bookID }
        if let request = requestByBook.removeValue(forKey: bookID) { active[request]?.cancel() }
        timers.removeValue(forKey: bookID)?.cancel()
        // Keep its physical slot until the provider actually returns.
        finishOrPump()
    }

    private func finishOrPump() {
        if entries.allSatisfy({ $0.state != .checking }) {
            isRunning = false
            context = nil
            resumeWaiters()
        } else { pump() }
    }

    var summary: String {
        var success = 0, failed = 0, cancelled = 0, added = 0
        for entry in entries {
            switch entry.state {
            case .checking: break
            case .success(let count): success += 1; added += count
            case .failed: failed += 1
            case .cancelled: cancelled += 1
            }
        }
        return "成功 \(success) · 失败 \(failed) · 取消 \(cancelled) · 新增 \(added) 章"
    }
}
