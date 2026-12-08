import Foundation

/// What a queued offline job downloads.
enum OfflineDownloadKind: String, Sendable {
    case chapter
    case mangaPage
    case audioEpisode
}

enum OfflineDownloadState: Equatable, Sendable {
    case queued
    case running(progress: Double)
    case paused
    case succeeded
    case failed(String)

    var isTerminal: Bool {
        if case .succeeded = self { return true }
        if case .failed = self { return true }
        return false
    }

    var isRunning: Bool {
        if case .running = self { return true }
        return false
    }
}

/// One unit of offline work. Identity is stable so pause/cancel can target a job.
struct OfflineDownloadTask: Identifiable, Equatable, Sendable {
    let id: String
    let kind: OfflineDownloadKind
    let bookID: UUID
    let bookTitle: String
    let title: String
    var state: OfflineDownloadState
    var bytesDownloaded: Int64
    let chapterTarget: OfflineChapterTarget?

    init(
        id: String? = nil,
        kind: OfflineDownloadKind,
        bookID: UUID,
        bookTitle: String,
        title: String,
        state: OfflineDownloadState = .queued,
        bytesDownloaded: Int64 = 0,
        chapterTarget: OfflineChapterTarget? = nil
    ) {
        self.id = id ?? "\(kind.rawValue)-\(bookID.uuidString)-\(title)"
        self.kind = kind
        self.bookID = bookID
        self.bookTitle = bookTitle
        self.title = title
        self.state = state
        self.bytesDownloaded = bytesDownloaded
        self.chapterTarget = chapterTarget
    }
}

/// Pure policy helpers: Wi-Fi gating, progress clamping and per-book space aggregation.
enum OfflineDownloadPolicy {
    /// A download may start on cellular only when `wifiOnly` is off.
    static func mayStart(wifiOnly: Bool, isOnWiFi: Bool, hasWiFi: Bool) -> Bool {
        guard wifiOnly else { return true }
        // Unknown network (no interface yet) is treated as cellular: fail closed.
        return hasWiFi && isOnWiFi
    }

    static func clampedProgress(_ value: Double) -> Double {
        min(max(value.isFinite ? value : 0, 0), 1)
    }

    static func groupedBytes(_ tasks: [OfflineDownloadTask]) -> [(bookID: UUID, title: String, bytes: Int64)] {
        var groups: [UUID: (title: String, bytes: Int64)] = [:]
        for task in tasks where task.state == .succeeded {
            let entry = groups[task.bookID] ?? (task.bookTitle, 0)
            groups[task.bookID] = (entry.title, entry.bytes + task.bytesDownloaded)
        }
        return groups.map { (bookID: $0.key, title: $0.value.title, bytes: $0.value.bytes) }
            .sorted { $0.bytes > $1.bytes }
    }

    static func isPlaying(_ bookID: UUID, activePlaybackBookID: UUID?) -> Bool {
        activePlaybackBookID == bookID
    }
}
