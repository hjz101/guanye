import Foundation

/// Coordinates a bounded, pausable offline download queue across chapters, manga pages and audio.
///
/// Execution is injected as closures: the manager owns ordering, Wi-Fi gating, pause/cancel and
/// state, while each caller supplies the actual fetch. This keeps the queue logic unit-testable
/// without hitting the network.
@Observable
@MainActor
final class OfflineDownloadManager {
    static let shared = OfflineDownloadManager()

    private(set) var tasks: [OfflineDownloadTask] = []
    private(set) var isPaused = false
    private(set) var wifiOnly = true
    private(set) var activeTaskID: String?
    /// Book whose audio is currently playing. Its cached files must never be evicted.
    var activePlaybackBookID: UUID?

    @ObservationIgnored private var network: OfflineNetworkMonitor
    @ObservationIgnored private var runTask: Task<Void, Never>?
    @ObservationIgnored private var runner: (@MainActor (OfflineDownloadTask) async throws -> Int64)?

    init(network: OfflineNetworkMonitor = OfflineNetworkMonitor()) {
        self.network = network
    }

    /// Injects the fetcher. Returns the number of bytes committed to disk.
    func configure(runner: @escaping @MainActor (OfflineDownloadTask) async throws -> Int64) {
        self.runner = runner
    }

    // MARK: - Queue control

    func enqueue(_ newTasks: [OfflineDownloadTask]) {
        let existing = Set(tasks.map(\.id))
        let additions = newTasks.filter { !existing.contains($0.id) && !$0.state.isTerminal }
        guard !additions.isEmpty else { return }
        tasks.append(contentsOf: additions)
        pump()
    }

    func pause() {
        isPaused = true
        runTask?.cancel()
        runTask = nil
        activeTaskID = nil
        // Running jobs return to the queue so a later resume retries them from the start.
        for index in tasks.indices where tasks[index].state.isRunning {
            tasks[index].state = .paused
        }
    }

    func resume() {
        isPaused = false
        for index in tasks.indices where tasks[index].state == .paused {
            tasks[index].state = .queued
        }
        pump()
    }

    func cancel(id: String) {
        tasks.removeAll { $0.id == id }
        if activeTaskID == id {
            runTask?.cancel()
            runTask = nil
            activeTaskID = nil
        }
        pump()
    }

    func clearCompleted() {
        tasks.removeAll { $0.state.isTerminal }
    }

    func setWiFiOnly(_ enabled: Bool) {
        wifiOnly = enabled
        pump()
    }

    /// Clears cached files for a book, skipping the one currently playing.
    func clearCache(for bookID: UUID, using clear: @MainActor (UUID) -> Void) {
        guard !OfflineDownloadPolicy.isPlaying(bookID, activePlaybackBookID: activePlaybackBookID) else { return }
        clear(bookID)
        // Terminal tasks are the ones that actually put bytes on disk.
        tasks.removeAll { $0.bookID == bookID && $0.state == .succeeded }
    }

    // MARK: - Execution

    private func pump() {
        guard runTask == nil, !isPaused, let runner else { return }
        let nextIndex = tasks.firstIndex {
            if case .queued = $0.state { return true }
            return false
        }
        guard let nextIndex else { return }

        let taskID = tasks[nextIndex].id
        guard OfflineDownloadPolicy.mayStart(
            wifiOnly: wifiOnly,
            isOnWiFi: network.isOnWiFi,
            hasWiFi: network.hasWiFi
        ) else { return }

        activeTaskID = taskID
        tasks[nextIndex].state = .running(progress: 0)
        runTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.runTask = nil
                self.activeTaskID = nil
                self.pump()
            }
            do {
                let bytes = try await runner(self.tasks[nextIndex])
                guard let currentIndex = self.tasks.firstIndex(where: { $0.id == taskID }) else { return }
                self.tasks[currentIndex].bytesDownloaded = bytes
                self.tasks[currentIndex].state = .succeeded
            } catch {
                guard let currentIndex = self.tasks.firstIndex(where: { $0.id == taskID }) else { return }
                self.tasks[currentIndex].state = .failed(error.localizedDescription)
            }
        }
    }

    /// Allows an injected runner to report partial progress from its own callbacks.
    func reportProgress(id: String, fraction: Double) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        guard tasks[index].state.isRunning else { return }
        tasks[index].state = .running(progress: OfflineDownloadPolicy.clampedProgress(fraction))
    }

    var groupedSpace: [(bookID: UUID, title: String, bytes: Int64)] {
        OfflineDownloadPolicy.groupedBytes(tasks)
    }

    /// Network status for the UI, forwarded from the monitor.
    var networkDescription: String { network.description }
    var isOnWiFi: Bool { network.isOnWiFi }
}
