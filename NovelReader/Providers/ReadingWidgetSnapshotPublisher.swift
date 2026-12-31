import Foundation
import SwiftData
import SwiftUI
import UIKit

/// Value-only input: no SwiftData model crosses the asynchronous thumbnail boundary.
struct ReadingWidgetBookInput: Hashable, Sendable {
    let id: String
    let title: String
    let author: String
    let chapterTitle: String
    let chapterIndex: Int
    let totalChapters: Int
    let sourceType: String
    let isAudio: Bool
    let updatedAt: Date
    let coverFileURL: URL?

    var progress: Double {
        guard totalChapters > 0 else { return 0 }
        return min(max(Double(chapterIndex + 1) / Double(totalChapters), 0), 1)
    }

    /// Selects the top-N most recently read books in a single O(N) pass without sorting the entire library.
    @MainActor
    static func topRecentBooks(from books: [Book], limit: Int = 3) -> [Book] {
        _ = PrivateBookshelfStore.shared.privateBookIDs
        guard limit > 0, !books.isEmpty else { return [] }
        var top: [Book] = []
        top.reserveCapacity(limit)
        for book in books where !PrivateBookshelfStore.shared.isPrivate(book.id) {
            var insertAt: Int? = nil
            for idx in top.indices {
                let existing = top[idx]
                if book.lastReadAt > existing.lastReadAt
                    || (book.lastReadAt == existing.lastReadAt && book.id.uuidString < existing.id.uuidString) {
                    insertAt = idx
                    break
                }
            }
            if let insertAt {
                top.insert(book, at: insertAt)
                if top.count > limit { top.removeLast() }
            } else if top.count < limit {
                top.append(book)
            }
        }
        return top
    }

    @MainActor
    private static func resolveCurrentChapterTitle(for book: Book, modelContext: ModelContext?) -> String {
        let targetIndex = book.currentChapterIndex
        guard targetIndex >= 0 else { return "" }
        if let ctx = modelContext ?? book.modelContext {
            let targetBookID = book.id
            var descriptor = FetchDescriptor<Chapter>(
                predicate: #Predicate<Chapter> { $0.book?.id == targetBookID && $0.index == targetIndex }
            )
            descriptor.fetchLimit = 1
            if let hit = try? ctx.fetch(descriptor).first {
                return hit.title
            }
        }
        // Fallback for detached in-memory test fixtures without a live ModelContext
        return book.chapters.first(where: { $0.index == targetIndex })?.title ?? ""
    }

    @MainActor
    static func recent(from books: [Book], modelContext: ModelContext? = nil) -> [Self] {
        topRecentBooks(from: books, limit: 3).map { book in
            let chapterTitle = resolveCurrentChapterTitle(for: book, modelContext: modelContext)
            let coverURL = book.coverLocalPath.map {
                LocalFileStorage.booksRootDirectory
                    .appendingPathComponent(book.id.uuidString, isDirectory: true)
                    .appendingPathComponent($0)
            }
            return Self(
                id: book.id.uuidString, title: book.title, author: book.author,
                chapterTitle: chapterTitle, chapterIndex: book.currentChapterIndex,
                totalChapters: book.totalChapters, sourceType: book.sourceTypeRaw,
                isAudio: book.isAudioBook, updatedAt: book.lastReadAt, coverFileURL: coverURL
            )
        }
    }
}

@MainActor
final class ReadingWidgetSnapshotPublisher {
    private struct CoverIdentity: Hashable {
        let bookID: String
        let url: URL
    }

    private let sleep: @Sendable () async throws -> Void
    private let thumbnail: @Sendable (URL) async -> Data?
    private let save: ([WidgetBookSnapshot]) -> Void
    private var task: Task<Void, Never>?
    private var generation: UInt64 = 0
    private var requestedInputs: [ReadingWidgetBookInput]?
    private var publishedInputs: [ReadingWidgetBookInput]?
    private var thumbnails: [CoverIdentity: Task<Data?, Never>] = [:]

    init(
        sleep: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: .milliseconds(400)) },
        thumbnail: @escaping @Sendable (URL) async -> Data? = loadReadingWidgetThumbnail,
        save: @escaping ([WidgetBookSnapshot]) -> Void = { ReadingWidgetSnapshotStore.save($0) }
    ) {
        self.sleep = sleep
        self.thumbnail = thumbnail
        self.save = save
    }

    @discardableResult
    func update(_ inputs: [ReadingWidgetBookInput]) -> Task<Void, Never> {
        if requestedInputs == inputs { return task ?? Task {} }
        requestedInputs = inputs
        generation &+= 1
        let token = generation
        task?.cancel()
        let work = Task {
            defer { if generation == token { task = nil } }
            do { try await sleep() } catch { return }
            guard !Task.isCancelled, generation == token else { return }
            await publish(inputs, generation: token)
        }
        task = work
        return work
    }

    /// Bypass the debounce when leaving the shelf or entering the background.
    func flush(_ inputs: [ReadingWidgetBookInput]) async {
        generation &+= 1
        let token = generation
        task?.cancel()
        task = nil
        requestedInputs = inputs
        await publish(inputs, generation: token)
    }

    private func publish(_ inputs: [ReadingWidgetBookInput], generation token: UInt64) async {
        guard !Task.isCancelled, generation == token, publishedInputs != inputs else { return }
        var snapshots: [WidgetBookSnapshot] = []
        var usedCovers: Set<CoverIdentity> = []
        for book in inputs.prefix(3) {
            var coverData: Data?
            if let url = book.coverFileURL {
                let key = CoverIdentity(bookID: book.id, url: url)
                usedCovers.insert(key)
                let work: Task<Data?, Never>
                if let cached = thumbnails[key] {
                    work = cached
                } else {
                    work = Task { await thumbnail(url) }
                    thumbnails[key] = work
                }
                coverData = await work.value
                guard !Task.isCancelled, generation == token else { return }
            }
            snapshots.append(WidgetBookSnapshot(
                id: book.id, title: book.title, author: book.author,
                chapterTitle: book.chapterTitle, progress: book.progress, isAudio: book.isAudio,
                updatedAt: book.updatedAt, coverJPEGData: coverData
            ))
        }
        guard !Task.isCancelled, generation == token else { return }
        thumbnails = thumbnails.filter { usedCovers.contains($0.key) }
        save(snapshots)
        publishedInputs = inputs
    }
}

/// Shared by the real bookshelf and its mounted observation regression test.
struct ReadingWidgetSnapshotModifier: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appPrivacyLocked) private var appPrivacyLocked
    @Environment(\.modelContext) private var modelContext
    let books: [Book]
    let publisher: ReadingWidgetSnapshotPublisher
    var redactForPrivacyLock: Bool = false

    @State private var lastJournalPublishUptime: TimeInterval = 0
    @State private var lastPublishedRedacted: Bool?
    @State private var lastPublishedPrivateIDs: Set<UUID>?

    private struct ScalarTriggerKey: Equatable {
        struct Entry: Equatable {
            let id: UUID
            let title: String
            let currentChapterIndex: Int
            let totalChapters: Int
            let lastReadAt: Date
        }
        let redacted: Bool
        let privateBookIDs: Set<UUID>
        let topThree: [Entry]
    }

    private var isRedacted: Bool {
        redactForPrivacyLock || appPrivacyLocked
    }

    private var scalarTriggerKey: ScalarTriggerKey {
        let privateIDs = PrivateBookshelfStore.shared.privateBookIDs
        if isRedacted {
            return ScalarTriggerKey(redacted: true, privateBookIDs: privateIDs, topThree: [])
        }
        let top = ReadingWidgetBookInput.topRecentBooks(from: books, limit: 3).map {
            ScalarTriggerKey.Entry(
                id: $0.id,
                title: $0.title,
                currentChapterIndex: $0.currentChapterIndex,
                totalChapters: $0.totalChapters,
                lastReadAt: $0.lastReadAt
            )
        }
        return ScalarTriggerKey(redacted: false, privateBookIDs: privateIDs, topThree: top)
    }

    private var currentInputs: [ReadingWidgetBookInput] {
        isRedacted ? [] : ReadingWidgetBookInput.recent(from: books, modelContext: modelContext)
    }

    private var needsImmediateJournalRepublish: Bool {
        lastPublishedRedacted != isRedacted
            || lastPublishedPrivateIDs != PrivateBookshelfStore.shared.privateBookIDs
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: scalarTriggerKey, initial: true) { _, _ in
                publisher.update(currentInputs)
                scheduleJournalSnapshotPublish(force: needsImmediateJournalRepublish)
            }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active {
                    let latest = currentInputs
                    publishJournalSnapshot(force: needsImmediateJournalRepublish)
                    Task { await publisher.flush(latest) }
                }
            }
            .onDisappear {
                let latest = currentInputs
                scheduleJournalSnapshotPublish(force: needsImmediateJournalRepublish)
                Task { await publisher.flush(latest) }
            }
    }

    private func scheduleJournalSnapshotPublish(force: Bool) {
        if isRedacted && lastPublishedRedacted != true {
            // Privacy lock redaction must apply synchronously without delay.
            publishJournalSnapshot(force: true)
            return
        }
        Task { @MainActor in
            await Task.yield()
            publishJournalSnapshot(force: force)
        }
    }

    private func publishJournalSnapshot(force: Bool = false) {
        let nowUptime = ProcessInfo.processInfo.systemUptime
        let currentPrivateIDs = PrivateBookshelfStore.shared.privateBookIDs
        if !force,
           lastPublishedRedacted == isRedacted,
           lastPublishedPrivateIDs == currentPrivateIDs,
           (nowUptime - lastJournalPublishUptime) < 45 {
            return
        }
        lastJournalPublishUptime = nowUptime
        lastPublishedRedacted = isRedacted
        lastPublishedPrivateIDs = currentPrivateIDs
        if isRedacted {
            ReadingJournalWidgetStore.save(.empty)
            DailyQuoteWidgetStore.save(nil)
            SpotlightIndexService.syncIndex(books: [], notes: [], isPrivacyLocked: true)
            return
        }
        let allSessions = (try? modelContext.fetch(FetchDescriptor<ReadingSession>())) ?? []
        let allNotes = (try? modelContext.fetch(FetchDescriptor<LocalReaderNote>())) ?? []
        let fetchedBooks = (try? modelContext.fetch(FetchDescriptor<Book>())) ?? []
        var combinedBooksByID: [UUID: Book] = [:]
        for b in fetchedBooks { combinedBooksByID[b.id] = b }
        for b in books { combinedBooksByID[b.id] = b }
        let allKnownBooks = Array(combinedBooksByID.values)
        let privateTitles = Set(
            allKnownBooks
                .filter { PrivateBookshelfStore.shared.isPrivate($0.id) }
                .map(\.title)
                .filter { !$0.isEmpty }
        )
        let sessions = allSessions.filter {
            !PrivateBookshelfStore.shared.isPrivate($0.bookID)
                && ($0.bookTitle.isEmpty || !privateTitles.contains($0.bookTitle))
        }
        let notes = allNotes.filter { !PrivateBookshelfStore.shared.isPrivate($0.bookID) }
        let todayKey = ReadingStatsCalculator.dayKey(for: .now)
        let snapshot = Self.buildJournalStatsSnapshot(
            sessions: sessions,
            dailyGoalMinutes: max(1, (ReadingGoalStore.shared.goal(on: todayKey)?.readingSeconds ?? 1800) / 60),
            now: .now
        )
        ReadingJournalWidgetStore.save(snapshot)
        DailyQuoteReviewStore.shared.publishDailyQuoteToWidget(from: notes, isPrivacyLocked: false, dayKey: todayKey)
        SpotlightIndexService.syncIndex(books: allKnownBooks, notes: notes, isPrivacyLocked: false)
    }

    nonisolated private static func fastDayKey(for date: Date, calendar: Calendar) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        let y = comps.year ?? 1970
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    nonisolated static func buildJournalStatsSnapshot(
        sessions: [ReadingSession],
        dailyGoalMinutes: Int,
        now: Date = .now
    ) -> WidgetJournalStatsSnapshot {
        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: now)

        var secondsByDay: [String: Int] = [:]
        for session in sessions {
            secondsByDay[session.dayKey, default: 0] += max(0, session.durationSeconds)
        }

        let todayKey = fastDayKey(for: todayStart, calendar: cal)
        let todayMins = (secondsByDay[todayKey] ?? 0) / 60

        // Consecutive reading days streak ending today (or yesterday if not read yet today).
        var streak = 0
        var cursor = todayStart
        if (secondsByDay[todayKey] ?? 0) == 0,
           let yesterday = cal.date(byAdding: .day, value: -1, to: todayStart) {
            cursor = yesterday
        }
        for _ in 0..<365 {
            let key = fastDayKey(for: cursor, calendar: cal)
            if (secondsByDay[key] ?? 0) > 0 {
                streak += 1
                guard let prev = cal.date(byAdding: .day, value: -1, to: cursor) else { break }
                cursor = prev
            } else {
                break
            }
        }

        // Last 28 days (oldest -> today)
        var recent28: [Int] = []
        recent28.reserveCapacity(28)
        for offset in stride(from: -27, through: 0, by: 1) {
            if let day = cal.date(byAdding: .day, value: offset, to: todayStart) {
                let key = fastDayKey(for: day, calendar: cal)
                recent28.append((secondsByDay[key] ?? 0) / 60)
            } else {
                recent28.append(0)
            }
        }

        // Current month total reading minutes
        let monthPrefix = String(todayKey.prefix(7))
        var monthSeconds = 0
        for (key, value) in secondsByDay where key.hasPrefix(monthPrefix) {
            monthSeconds += value
        }

        return WidgetJournalStatsSnapshot(
            todayReadingMinutes: todayMins,
            dailyGoalMinutes: max(1, dailyGoalMinutes),
            streakDays: streak,
            monthTotalMinutes: monthSeconds / 60,
            recent28DayMinutes: recent28,
            updatedAt: now
        )
    }
}

private func loadReadingWidgetThumbnail(_ url: URL) async -> Data? {
    await Task.detached(priority: .utility) { () -> Data? in
        guard !Task.isCancelled, let image = UIImage(contentsOfFile: url.path) else { return nil }
        let size = CGSize(width: 120, height: 168)
        let rendered = UIGraphicsImageRenderer(size: size).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return rendered.jpegData(compressionQuality: 0.65)
    }.value
}
