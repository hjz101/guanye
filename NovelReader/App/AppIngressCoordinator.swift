import Foundation
import Observation

/// Keeps Files access alive while authentication or an in-flight preparation is pending.
final class ScopedIngressFile: @unchecked Sendable {
    let url: URL
    private let lock = NSLock()
    private var isAccessing: Bool
    private let stop: @Sendable (URL) -> Void

    init(url: URL, start: @Sendable (URL) -> Bool = { $0.startAccessingSecurityScopedResource() }, stop: @escaping @Sendable (URL) -> Void = { $0.stopAccessingSecurityScopedResource() }) {
        self.url = url
        self.stop = stop
        isAccessing = start(url)
    }

    func release() {
        let shouldStop = lock.withLock {
            let previous = isAccessing
            isAccessing = false
            return previous
        }
        if shouldStop { stop(url) }
    }
    deinit { release() }
}

/// Process-wide URL relay written directly by `WindowGroup.onOpenURL` so cold-launch and
/// modal-presented Open-In deliveries are never lost behind nested sheets or `AnyView` wrappers.
@Observable
@MainActor
final class ExternalURLRelay {
    static let shared = ExternalURLRelay()

    private(set) var revision: Int = 0
    private var queuedURLs: [URL] = []

    func enqueue(_ url: URL) {
        queuedURLs.append(url)
        revision &+= 1
    }

    func drain() -> [URL] {
        guard !queuedURLs.isEmpty else { return [] }
        let items = queuedURLs
        queuedURLs.removeAll()
        return items
    }
}

/// The root URL entry point and the post-await commit share this MainActor gate.
/// A prepared result stays queued through re-locking, so import files are not created twice.
@Observable
@MainActor
final class AppIngressCoordinator<Prepared: Sendable> {
    private final class FileEntry {
        let url: URL
        let access: ScopedIngressFile
        var result: Result<Prepared, Error>?
        init(url: URL, access: ScopedIngressFile) { self.url = url; self.access = access }
    }
    private(set) var isLocked = true
    private(set) var pendingNavigation: URL?
    var pendingFileCount: Int { files.count }
    private var files: [FileEntry] = []
    private var overflowed = false
    private let maximumFiles: Int
    @ObservationIgnored private let acquire: (URL) -> ScopedIngressFile
    @ObservationIgnored private var task: Task<Void, Never>?

    init(maximumFiles: Int = 16, acquire: @escaping (URL) -> ScopedIngressFile = { ScopedIngressFile(url: $0) }) {
        self.maximumFiles = max(1, maximumFiles)
        self.acquire = acquire
    }

    func setLocked(_ locked: Bool) { isLocked = locked }

    /// The production URL callback uses this overload, including before root onAppear.
    func receive(_ url: URL, lockManager: AppLockManager, lockEnabled: Bool, sceneActive: Bool) {
        lockManager.initialize(enabled: lockEnabled)
        setLocked(lockEnabled && (lockManager.isLocked || !sceneActive))
        receive(url)
    }

    func receive(_ url: URL) {
        let scheme = url.scheme?.lowercased()
        if scheme == "guanye" {
            pendingNavigation = url
        } else if scheme == "http" || scheme == "https" {
            pendingNavigation = AppIntentRoute.importWebArticle(url: url.absoluteString)
        } else if url.isFileURL {
            // Preserve the callback URL's security scope; normalize only its deduplication identity.
            let normalized = url.standardizedFileURL
            guard !files.contains(where: { $0.url.standardizedFileURL == normalized }) else { return }
            guard files.count < maximumFiles else { overflowed = true; return }
            files.append(FileEntry(url: url, access: acquire(url)))
        }
    }

    @discardableResult
    func resume(
        onBeginFile: (@MainActor (URL) -> Void)? = nil,
        prepare: @escaping @MainActor (URL) async throws -> Prepared,
        commit: @escaping @MainActor (URL, Prepared) throws -> Void,
        navigate: @escaping @MainActor (URL) -> Void,
        reportFailure: @escaping @MainActor (String) -> Void
    ) -> Task<Void, Never>? {
        guard !isLocked, task == nil else { return task }
        let newTask = Task { [weak self] in
            guard let self else { return }
            defer { self.task = nil }
            while !self.isLocked, !Task.isCancelled {
                if self.overflowed {
                    self.overflowed = false
                    reportFailure("待导入文件过多，请重新打开未加入的文件")
                }
                if let navigation = self.pendingNavigation {
                    self.pendingNavigation = nil
                    navigate(navigation)
                }
                guard !self.isLocked, let entry = self.files.first else { return }
                if entry.result == nil {
                    onBeginFile?(entry.url)
                    do { entry.result = .success(try await prepare(entry.url)) }
                    catch { entry.result = .failure(error) }
                }
                guard !self.isLocked, !Task.isCancelled else { return }
                self.files.removeFirst()
                defer { entry.access.release() }
                do { try commit(entry.url, try entry.result!.get()) }
                catch { reportFailure("导入失败：" + error.localizedDescription) }
            }
        }
        task = newTask
        return newTask
    }
}
