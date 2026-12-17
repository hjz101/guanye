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

/// Process-wide URL relay written by both `UISceneDelegate` / `UIApplicationDelegate` and
/// `WindowGroup.onOpenURL` so cold-launch, in-place Files opens, and modal-presented Open-In
/// deliveries never lose security-scoped access or get dropped behind sheets.
@Observable
@MainActor
final class ExternalURLRelay {
    static let shared = ExternalURLRelay()
    static let didEnqueueNotification = Notification.Name("NovelReader.externalURLDidEnqueue")

    struct Entry {
        let url: URL
        let access: ScopedIngressFile?
    }

    private(set) var revision: Int = 0
    private var queuedEntries: [Entry] = []
    private var recentDeliveryTimes: [String: Date] = [:]

    func enqueue(_ url: URL) {
        let key = url.isFileURL ? url.standardizedFileURL.path : url.absoluteString
        let now = Date()
        recentDeliveryTimes = recentDeliveryTimes.filter { now.timeIntervalSince($0.value) < 3.0 }
        // Deduplicate dual delivery when both UISceneDelegate and SwiftUI WindowGroup.onOpenURL fire.
        if let prev = recentDeliveryTimes[key], now.timeIntervalSince(prev) < 1.5 {
            return
        }
        if queuedEntries.contains(where: {
            let existingKey = $0.url.isFileURL ? $0.url.standardizedFileURL.path : $0.url.absoluteString
            return existingKey == key
        }) {
            return
        }
        recentDeliveryTimes[key] = now
        let access = url.isFileURL ? ScopedIngressFile(url: url) : nil
        queuedEntries.append(Entry(url: url, access: access))
        revision &+= 1
        NotificationCenter.default.post(name: Self.didEnqueueNotification, object: nil)
    }

    func drainEntries() -> [Entry] {
        guard !queuedEntries.isEmpty else { return [] }
        let items = queuedEntries
        queuedEntries.removeAll()
        return items
    }

    func drain() -> [URL] {
        drainEntries().map(\.url)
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
    func receive(_ url: URL, access: ScopedIngressFile? = nil, lockManager: AppLockManager, lockEnabled: Bool, sceneActive: Bool) {
        lockManager.initialize(enabled: lockEnabled)
        setLocked(lockEnabled && (lockManager.isLocked || !sceneActive))
        receive(url, access: access)
    }

    func receive(_ url: URL) {
        receive(url, access: nil)
    }

    func receive(_ url: URL, access: ScopedIngressFile?) {
        let scheme = url.scheme?.lowercased()
        if scheme == "guanye" {
            pendingNavigation = url
        } else if scheme == "http" || scheme == "https" {
            pendingNavigation = AppIntentRoute.importWebArticle(url: url.absoluteString)
        } else if url.isFileURL {
            // Preserve the callback URL's security scope; normalize only its deduplication identity.
            let normalized = url.standardizedFileURL
            guard !files.contains(where: { $0.url.standardizedFileURL == normalized }) else {
                access?.release()
                return
            }
            guard files.count < maximumFiles else {
                access?.release()
                overflowed = true
                return
            }
            files.append(FileEntry(url: url, access: access ?? acquire(url)))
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
