import Foundation
import SwiftData

/// Coordinates temporary trial/preview books opened from Search/Discover before they join the bookshelf:
/// - Automatically promotes a preview book to the bookshelf after 10 minutes (600s) of active reading/watching/listening.
/// - Cleanly discards declined preview books and any orphaned preview records left after an unexpected quit.
@MainActor
enum BookshelfPreviewCoordinator {
    static let autoAddThresholdSeconds: TimeInterval = 600

    /// Tracks accumulated active preview seconds per book ID during the current app session
    /// so pausing/resuming or switching foreground/background does not reset the 10-minute timer.
    private static var accumulatedSecondsByBook: [UUID: TimeInterval] = [:]

    static func accumulatedSeconds(for bookID: UUID) -> TimeInterval {
        accumulatedSecondsByBook[bookID] ?? 0
    }

    static func recordElapsed(_ delta: TimeInterval, for bookID: UUID) -> TimeInterval {
        guard delta > 0 else { return accumulatedSeconds(for: bookID) }
        let updated = (accumulatedSecondsByBook[bookID] ?? 0) + delta
        accumulatedSecondsByBook[bookID] = updated
        return updated
    }

    static func clearAccumulated(for bookID: UUID) {
        accumulatedSecondsByBook.removeValue(forKey: bookID)
    }

    static func autoAddNotice(for book: Book) -> String {
        switch book.resolvedMediaCategory {
        case .novel: return "已阅读满 10 分钟，已自动加入书架"
        case .manga: return "已看漫满 10 分钟，已自动加入书架"
        case .video: return "已观看满 10 分钟，已自动加入书架"
        case .audio: return "已听书满 10 分钟，已自动加入书架"
        }
    }

    /// Promotes a preview book into the real bookshelf, preserving all reading progress, chapters, and notes.
    @discardableResult
    static func promoteToBookshelf(
        _ book: Book,
        in modelContext: ModelContext,
        showAutoAddToast: Bool = false
    ) -> Bool {
        guard !book.isInBookshelf else { return false }
        book.isPreviewOnly = nil
        book.addedAt = .now
        book.lastReadAt = .now
        try? modelContext.save()
        clearAccumulated(for: book.id)
        if showAutoAddToast {
            LegadoUIBridge.shared.showToast(autoAddNotice(for: book), long: true)
        }
        notifyLegadoShelfEvent("addBookShelf", for: book, in: modelContext)
        return true
    }

    /// Fires `ruleContent.callBackJs` (`addBookShelf` / `delBookShelf`) in the background when the book's
    /// Legado source enables `eventListener`.
    static func notifyLegadoShelfEvent(_ event: String, for book: Book, in modelContext: ModelContext) {
        guard book.sourceType.isLegadoBacked else { return }
        let sourceURL = book.sourceIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sourceURL.isEmpty else { return }
        let query = FetchDescriptor<BookSourceRecord>(predicate: #Predicate { $0.sourceURL == sourceURL })
        guard let source = (try? modelContext.fetch(query).first)?.parsedSource else { return }
        let provider = LegadoProvider(source: source)
        guard provider.supportsEventListener else { return }
        let descriptor = BookDescriptor(book: book)
        Task.detached(priority: .utility) {
            _ = try? await provider.runContentCallback(event: event, book: descriptor)
        }
    }

    /// Deletes a temporary preview book and all of its associated caches/notes when the user declines adding it.
    static func discardPreviewBook(
        _ book: Book,
        in modelContext: ModelContext,
        ttsPlayer: TTSPlayer? = nil,
        themeManager: ThemeManager? = nil
    ) {
        guard !book.isInBookshelf else { return }
        let bookID = book.id
        clearAccumulated(for: bookID)
        RecentBookBridge.clearIfMatching(bookID)
        if ttsPlayer?.activeBook?.id == bookID {
            ttsPlayer?.stop()
        }
        OfflineDownloadManager.shared.cancelDownloads(for: bookID)
        LocalFileStorage.deleteBookFiles(for: bookID)
        AudioEpisodeCache.shared.clearCache(for: bookID)
        MangaImageCache.shared.clearCache(for: bookID)
        themeManager?.bindTheme(nil, for: bookID)
        try? BookCharacterStore.deleteAll(bookID: bookID, in: modelContext)
        if let notes = try? modelContext.fetch(FetchDescriptor<LocalReaderNote>(predicate: #Predicate { $0.bookID == bookID })) {
            for note in notes { modelContext.delete(note) }
        }
        if let recoveries = try? modelContext.fetch(FetchDescriptor<PendingTXTRecovery>(predicate: #Predicate { $0.bookID == bookID })) {
            for recovery in recoveries { modelContext.delete(recovery) }
        }
        modelContext.delete(book)
        try? modelContext.save()
    }

    /// Cleans up any orphaned preview-only books left behind after a crash or force quit.
    static func cleanupOrphanPreviewBooks(
        in modelContext: ModelContext,
        excludingBookID: UUID? = nil,
        themeManager: ThemeManager? = nil
    ) {
        guard let allBooks = try? modelContext.fetch(FetchDescriptor<Book>()) else { return }
        let orphans = allBooks.filter { !$0.isInBookshelf && $0.id != excludingBookID }
        guard !orphans.isEmpty else { return }
        for book in orphans {
            discardPreviewBook(book, in: modelContext, themeManager: themeManager)
        }
    }
}

/// Lightweight single-sleep timer that promotes a preview book to the bookshelf once active
/// consumption time reaches `thresholdSeconds` (default 10 minutes), pausing cleanly on lock/background/pause.
@MainActor
final class PreviewAutoAddTimer {
    private var task: Task<Void, Never>?
    private var activeBookID: UUID?
    private var startedAt: Date?

    func start(
        book: Book,
        modelContext: ModelContext,
        thresholdSeconds: TimeInterval = BookshelfPreviewCoordinator.autoAddThresholdSeconds,
        onAutoAdded: (@MainActor (String) -> Void)? = nil
    ) {
        guard !book.isInBookshelf else {
            stop()
            return
        }
        if activeBookID == book.id, task != nil {
            return
        }
        pause()

        let bookID = book.id
        let already = BookshelfPreviewCoordinator.accumulatedSeconds(for: bookID)
        let remaining = max(0, thresholdSeconds - already)
        if remaining <= 0.05 {
            if BookshelfPreviewCoordinator.promoteToBookshelf(book, in: modelContext, showAutoAddToast: true) {
                onAutoAdded?(BookshelfPreviewCoordinator.autoAddNotice(for: book))
            }
            return
        }

        activeBookID = bookID
        startedAt = .now
        task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(remaining))
            guard let self, !Task.isCancelled else { return }
            self.task = nil
            self.startedAt = nil
            self.activeBookID = nil
            guard !book.isInBookshelf else { return }
            if BookshelfPreviewCoordinator.promoteToBookshelf(book, in: modelContext, showAutoAddToast: true) {
                onAutoAdded?(BookshelfPreviewCoordinator.autoAddNotice(for: book))
            }
        }
    }

    func pause() {
        if let bookID = activeBookID, let startedAt {
            _ = BookshelfPreviewCoordinator.recordElapsed(Date.now.timeIntervalSince(startedAt), for: bookID)
        }
        task?.cancel()
        task = nil
        startedAt = nil
        activeBookID = nil
    }

    func stop(clearAccumulatedFor bookID: UUID? = nil) {
        task?.cancel()
        task = nil
        startedAt = nil
        activeBookID = nil
        if let bookID {
            BookshelfPreviewCoordinator.clearAccumulated(for: bookID)
        }
    }
}
