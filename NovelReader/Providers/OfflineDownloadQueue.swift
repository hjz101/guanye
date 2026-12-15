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
    private(set) var isPrivacyLocked = false
    private(set) var privacyGeneration: UInt64 = 0
    let maxConcurrent: Int

    @ObservationIgnored private var network: OfflineNetworkMonitor
    @ObservationIgnored private var activeTasks: [String: (token: UUID, task: Task<Void, Never>)] = [:]
    @ObservationIgnored private var runner: (@MainActor (OfflineDownloadTask) async throws -> Int64)?
    @ObservationIgnored private var mirroredRunners: [String: @MainActor @Sendable (OfflineDownloadTask) async throws -> Int64] = [:]

    init(network: OfflineNetworkMonitor = OfflineNetworkMonitor(), maxConcurrent: Int = 3) {
        self.network = network
        self.maxConcurrent = max(1, min(maxConcurrent, 4))
        network.onChange = { [weak self] in self?.networkDidChange() }
    }

    /// Injects the fetcher. Returns the number of bytes committed to disk.
    func configure(runner: @escaping @MainActor (OfflineDownloadTask) async throws -> Int64) {
        self.runner = runner
        pump()
    }

    // MARK: - Queue control

    func enqueue(_ newTasks: [OfflineDownloadTask]) {
        var existing = Set(tasks.map(\.id))
        let additions = newTasks.filter { !$0.state.isTerminal && existing.insert($0.id).inserted }
        guard !additions.isEmpty else { return }
        AppDiagnosticLog.shared.debug(.download, "入队 \(additions.count) 个离线任务")
        tasks.append(contentsOf: additions)
        pump()
    }

    func pause() {
        isPaused = true
        stopExecution()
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
        if let entry = activeTasks.removeValue(forKey: id) {
            entry.task.cancel()
            activeTaskID = activeTasks.keys.first
        }
        tasks.removeAll { $0.id == id }
        mirroredRunners.removeValue(forKey: id)
        pump()
    }

    func retry(id: String) {
        guard let index = tasks.firstIndex(where: { $0.id == id }),
              case .failed = tasks[index].state else { return }
        tasks[index].state = .queued
        tasks[index].bytesDownloaded = 0
        pump()
    }

    @discardableResult
    func retryAllFailed() -> Int {
        var retried = 0
        for index in tasks.indices {
            if case .failed = tasks[index].state {
                tasks[index].state = .queued
                tasks[index].bytesDownloaded = 0
                retried += 1
            }
        }
        if retried > 0 {
            pump()
        }
        return retried
    }

    func cancelDownloads(for bookID: UUID) {
        let doomedIDs = Set(tasks.filter { $0.bookID == bookID && !$0.state.isTerminal }.map(\.id))
        for id in doomedIDs {
            if let entry = activeTasks.removeValue(forKey: id) {
                entry.task.cancel()
            }
        }
        activeTaskID = activeTasks.keys.first
        tasks.removeAll { $0.bookID == bookID && !$0.state.isTerminal }
        let activeIDs = Set(tasks.map(\.id))
        mirroredRunners = mirroredRunners.filter { activeIDs.contains($0.key) }
        pump()
    }

    func setPrivacyLocked(_ locked: Bool) {
        guard locked != isPrivacyLocked else { return }
        isPrivacyLocked = locked
        privacyGeneration &+= 1
        if locked { requeueActiveExecution() } else { pump() }
    }

    func clearCompleted() {
        tasks.removeAll { $0.state.isTerminal }
        let activeIDs = Set(tasks.map(\.id))
        mirroredRunners = mirroredRunners.filter { activeIDs.contains($0.key) }
    }

    func clearSuccessfulTasks(for bookID: UUID, preservingAudio: Bool) {
        tasks.removeAll { $0.bookID == bookID && $0.state == .succeeded
            && !(preservingAudio && $0.kind == .audioEpisode) }
        let activeIDs = Set(tasks.map(\.id))
        mirroredRunners = mirroredRunners.filter { activeIDs.contains($0.key) }
    }

    func setWiFiOnly(_ enabled: Bool) {
        wifiOnly = enabled
        networkDidChange()
    }

    /// Clears cached files for a book, skipping the one currently playing.
    func clearCache(for bookID: UUID, using clear: @MainActor (UUID) -> Void) {
        guard !OfflineDownloadPolicy.isPlaying(bookID, activePlaybackBookID: activePlaybackBookID) else { return }
        cancelDownloads(for: bookID)
        clear(bookID)
        // Terminal tasks are the ones that actually put bytes on disk.
        tasks.removeAll { $0.bookID == bookID && $0.state == .succeeded }
    }

    // MARK: - Execution

    private func pump() {
        guard !isPaused, !isPrivacyLocked else { return }
        guard OfflineDownloadPolicy.mayStart(
            wifiOnly: wifiOnly,
            isOnWiFi: network.isOnWiFi,
            hasWiFi: network.hasWiFi
        ) else { return }

        while activeTasks.count < maxConcurrent {
            guard let nextIndex = tasks.firstIndex(where: { task in
                if case .queued = task.state { return activeTasks[task.id] == nil }
                return false
            }) else { break }

            let work = tasks[nextIndex]
            let taskID = work.id
            guard let taskRunner = mirroredRunners[taskID] ?? runner else { break }

            let token = UUID()
            let handle = Task { [weak self] in
                guard let self, self.activeTasks[taskID]?.token == token, !Task.isCancelled else { return }
                guard let startIndex = self.tasks.firstIndex(where: { $0.id == taskID }) else { return }
                self.tasks[startIndex].state = .running(progress: 0)
                defer {
                    if self.activeTasks[taskID]?.token == token {
                        self.activeTasks.removeValue(forKey: taskID)
                        self.activeTaskID = self.activeTasks.keys.first
                        self.pump()
                    }
                }
                do {
                    let bytes = try await taskRunner(work)
                    try Task.checkCancellation()
                    guard self.activeTasks[taskID]?.token == token else { return }
                    guard let currentIndex = self.tasks.firstIndex(where: { $0.id == taskID }) else { return }
                    self.tasks[currentIndex].bytesDownloaded = bytes
                    self.tasks[currentIndex].state = .succeeded
                    AppDiagnosticLog.shared.debug(.download, "任务完成 kind=\(work.kind.rawValue) bytes=\(bytes)")
                } catch {
                    guard self.activeTasks[taskID]?.token == token, !Task.isCancelled else { return }
                    guard let currentIndex = self.tasks.firstIndex(where: { $0.id == taskID }) else { return }
                    self.tasks[currentIndex].state = .failed(error.localizedDescription)
                    AppDiagnosticLog.shared.error(.download, "任务失败 kind=\(work.kind.rawValue): \(error.localizedDescription)")
                }
            }
            activeTasks[taskID] = (token, handle)
            activeTaskID = activeTasks.keys.first
        }
    }

    private func stopExecution() {
        let running = activeTasks
        activeTasks.removeAll()
        activeTaskID = nil
        for (_, entry) in running {
            entry.task.cancel()
        }
    }

    private func requeueActiveExecution() {
        let ids = Set(activeTasks.keys)
        stopExecution()
        for index in tasks.indices where ids.contains(tasks[index].id) {
            tasks[index].state = .queued
        }
    }

    private func networkDidChange() {
        if isNetworkBlocked { requeueActiveExecution() }
        pump()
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

    /// True when a wifi-only user should be blocked from starting a new download right now.
    var isNetworkBlocked: Bool {
        !OfflineDownloadPolicy.mayStart(wifiOnly: wifiOnly, isOnWiFi: network.isOnWiFi, hasWiFi: network.hasWiFi)
    }

    // MARK: - Mirroring existing cache paths

    /// Mirrors a cache operation that is already driven by its own provider.
    /// Returns the task id for the caller to pass to `finishMirrored`.
    @discardableResult
    func beginMirrored(
        kind: OfflineDownloadKind,
        bookID: UUID,
        bookTitle: String,
        title: String,
        retryRunner: (@MainActor @Sendable (OfflineDownloadTask) async throws -> Int64)? = nil
    ) -> String? {
        // A wifi-only user cannot start new work on cellular; existing paths keep their own policy.
        guard !isNetworkBlocked, !isPrivacyLocked else { return nil }
        let task = OfflineDownloadTask(kind: kind, bookID: bookID, bookTitle: bookTitle, title: title)
        // Re-use an existing row (including a finished one): a second caching pass of the same
        // chapter/audio episode replaces the previous state rather than stacking duplicate rows.
        if let index = tasks.firstIndex(where: { $0.id == task.id }) {
            tasks[index].state = .running(progress: 0)
            tasks[index].bytesDownloaded = 0
        } else {
            var started = task
            started.state = .running(progress: 0)
            tasks.append(started)
        }
        if let retryRunner { mirroredRunners[task.id] = retryRunner }
        return task.id
    }

    /// Marks a mirrored task as succeeded or failed. Bytes are optional for progress display.
    func finishMirrored(id: String?, bytes: Int64, error: String? = nil) {
        guard let id, let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[index].bytesDownloaded = bytes
        tasks[index].state = error.map { .failed($0) } ?? .succeeded
    }

    /// Updates a mirrored task's progress without starting a queue runner.
    func updateMirrored(id: String?, fraction: Double) {
        reportProgress(id: id ?? "", fraction: fraction)
    }
}
