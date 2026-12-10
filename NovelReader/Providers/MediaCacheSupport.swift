import CryptoKit
import Foundation

/// Length-prefixed fields prevent ambiguous concatenation; sensitive headers never become filenames.
func mediaRequestKey(_ request: URLRequest) -> String {
    var headers: [(String, String)] = []
    for (key, value) in request.allHTTPHeaderFields ?? [:] { headers.append((key.lowercased(), value)) }
    headers.sort { lhs, rhs in lhs.0 == rhs.0 ? lhs.1 < rhs.1 : lhs.0 < rhs.0 }
    var fields = [request.url?.absoluteString ?? ""]
    for (key, value) in headers { fields.append(key); fields.append(value) }
    let encoded = fields.map { "\($0.utf8.count):\($0)" }.joined()
    return SHA256.hash(data: Data(encoded.utf8)).map { String(format: "%02x", $0) }.joined()
}

/// Serializes publication with cancellation/clear, including workers that ignore cancellation.
final class MediaFlightToken: @unchecked Sendable {
    private let lock = NSLock()
    private var valid = true

    func invalidate() { lock.withLock { valid = false } }
    func check() throws { try commit {} }

    func commit<T>(_ body: () throws -> T) throws -> T {
        try lock.withLock {
            guard valid, !Task.isCancelled else { throw CancellationError() }
            return try body()
        }
    }
}

/// A subscriber completes once even if cancellation precedes continuation registration.
private final class MediaWaiter<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Error>?
    private var result: Result<Value, Error>?

    var isFinished: Bool { lock.withLock { result != nil } }

    func install(_ continuation: CheckedContinuation<Value, Error>) {
        let result = lock.withLock { () -> Result<Value, Error>? in
            if let result { return result }
            self.continuation = continuation
            return nil as Result<Value, Error>?
        }
        if let result { continuation.resume(with: result) }
    }

    func finish(_ result: Result<Value, Error>) {
        let continuation = lock.withLock {
            guard self.result == nil else { return nil as CheckedContinuation<Value, Error>? }
            self.result = result
            defer { self.continuation = nil }
            return self.continuation
        }
        continuation?.resume(with: result)
    }
}

/// Only owns shared-work lifetime; networking and cache policy stay in the three caches.
final class SharedMediaFlights<Value: Sendable>: @unchecked Sendable {
    private final class Flight: @unchecked Sendable {
        let id = UUID()
        let token = MediaFlightToken()
        var waiters: [UUID: MediaWaiter<Value>] = [:]
        var task: Task<Void, Never>?
    }

    private let lock = NSLock()
    private var flights: [String: Flight] = [:]

    func value(for key: String, operation: @escaping @Sendable (MediaFlightToken) async throws -> Value) async throws -> Value {
        let waiterID = UUID()
        let waiter = MediaWaiter<Value>()
        let value = try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                waiter.install(continuation)
                lock.withLock {
                    guard !waiter.isFinished else { return }
                    if let flight = flights[key] {
                        flight.waiters[waiterID] = waiter
                        return
                    }
                    let flight = Flight()
                    flight.waiters[waiterID] = waiter
                    flights[key] = flight
                    // Detached deliberately: disk I/O and image preparation must not inherit MainActor.
                    flight.task = Task.detached(priority: .utility) { [self] in
                        let result: Result<Value, Error>
                        do {
                            let value = try await operation(flight.token)
                            try flight.token.check()
                            result = .success(value)
                        } catch { result = .failure(error) }
                        finish(key: key, id: flight.id, result: result)
                    }
                }
            }
        } onCancel: {
            waiter.finish(.failure(CancellationError()))
            self.cancel(key: key, waiterID: waiterID)
        }
        try Task.checkCancellation()
        return value
    }

    private func finish(key: String, id: UUID, result: Result<Value, Error>) {
        let waiters = lock.withLock {
            guard let flight = flights[key], flight.id == id else { return [MediaWaiter<Value>]() }
            flights.removeValue(forKey: key)
            return Array(flight.waiters.values)
        }
        for waiter in waiters { waiter.finish(result) }
    }

    private func cancel(key: String, waiterID: UUID) {
        lock.withLock {
            guard let flight = flights[key] else { return }
            flight.waiters.removeValue(forKey: waiterID)
            if flight.waiters.isEmpty {
                flights.removeValue(forKey: key)
                flight.token.invalidate()
                flight.task?.cancel()
            }
        }
    }

    /// Admission and cleanup share one critical section, so clear cannot erase a new flight's write.
    func clear(where matches: (String) -> Bool = { _ in true }, cleanup: () -> Void) {
        let removed = lock.withLock {
            let keys = flights.keys.filter(matches)
            let removed = keys.compactMap { flights.removeValue(forKey: $0) }
            for flight in removed { flight.token.invalidate(); flight.task?.cancel() }
            cleanup()
            return removed
        }
        for flight in removed {
            for waiter in flight.waiters.values { waiter.finish(.failure(CancellationError())) }
        }
    }
}

/// One serial domain per cache, shared by disk hits, atomic writes, clearing, and eviction.
final class MediaDiskStore: @unchecked Sendable {
    struct Revision: Sendable {
        let target: String
        let identity: String
        let id: UUID
    }

    let directory: URL
    private let queue = DispatchQueue(label: "NovelReader.media.disk.\(UUID().uuidString)", qos: .utility)
    private let accepts: @Sendable (URL) -> Bool
    private let byteLimit: Int64
    private let fileLimit: Int
    private var revisions: [String: Revision] = [:]
    private var pins: [URL: Int] = [:]

    init(directory: URL, byteLimit: Int64 = 200 * 1024 * 1024, fileLimit: Int = 500, accepts: @escaping @Sendable (URL) -> Bool) {
        self.directory = directory
        self.accepts = accepts
        self.byteLimit = max(0, byteLimit)
        self.fileLimit = max(0, fileLimit)
        queue.sync { try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        queue.async { [self] in prune() }
    }

    func reserve(target: String, identity: String) -> Revision {
        queue.sync {
            if let old = revisions[target], old.identity == identity { return old }
            let revision = Revision(target: target, identity: identity, id: UUID())
            revisions[target] = revision
            return revision
        }
    }

    func read(_ url: URL) -> Data? {
        queue.sync {
            guard let data = try? Data(contentsOf: url) else { return nil }
            touch(url)
            return data
        }
    }

    func find(in folder: URL, prefix: String, minimumSize: Int = 0, pin: Bool = false) -> URL? {
        queue.sync {
            let minBytes = Int64(minimumSize)
            let match = fileEntries(in: folder)
                .filter { $0.url.lastPathComponent.hasPrefix(prefix) && $0.size > minBytes }
                .max { $0.date < $1.date }?.url
            if let match {
                touch(match)
                if pin { pins[match, default: 0] += 1 }
            }
            return match
        }
    }

    func allFiles(in folder: URL? = nil, minimumSize: Int = -1) -> [URL] {
        let minBytes = Int64(minimumSize)
        return queue.sync { fileEntries(in: folder ?? directory).compactMap { $0.size > minBytes ? $0.url : nil } }
    }
    func sizeBytes() -> Int64 { queue.sync { fileEntries(in: directory).reduce(0) { $0 + $1.size } } }
    func remove(_ url: URL) { queue.sync { _ = try? FileManager.default.removeItem(at: url) } }

    func write(_ data: Data, to destination: URL, revision: Revision? = nil) throws -> URL? {
        try queue.sync {
            try validate(revision)
            guard fileLimit > 0, Int64(data.count) <= byteLimit else { return nil }
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: destination, options: .atomic)
            touch(destination)
            prune(protecting: destination)
            return destination
        }
    }

    func move(_ source: URL, to destination: URL, revision: Revision) throws -> URL? {
        try queue.sync {
            try validate(revision)
            guard fileLimit > 0, size(source) <= byteLimit else { return nil }
            let parent = destination.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            let staging = parent.appendingPathComponent(".\(UUID().uuidString).tmp")
            defer { try? FileManager.default.removeItem(at: staging) }
            try FileManager.default.moveItem(at: source, to: staging)
            if FileManager.default.fileExists(atPath: destination.path) {
                _ = try FileManager.default.replaceItemAt(destination, withItemAt: staging)
            } else {
                try FileManager.default.moveItem(at: staging, to: destination)
            }
            touch(destination)
            prune(protecting: destination)
            return destination
        }
    }

    func clear(in folder: URL? = nil) {
        queue.sync {
            let root = folder ?? directory
            revisions = revisions.filter { !$0.key.hasPrefix(root.path + "/") }
            pins = pins.filter { !$0.key.path.hasPrefix(root.path + "/") }
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }

    func unpin(_ url: URL) {
        queue.sync {
            if let count = pins[url], count > 1 { pins[url] = count - 1 }
            else { pins.removeValue(forKey: url) }
            prune()
        }
    }

    private struct DiskFileEntry {
        let url: URL
        let size: Int64
        let date: Date
    }

    private func prune(protecting protected: URL? = nil) {
        let entries = fileEntries(in: directory)
        var bytes = entries.reduce(Int64(0)) { $0 + $1.size }
        var count = entries.count
        guard bytes > byteLimit || count > fileLimit else { return }
        for entry in entries.sorted(by: { $0.date < $1.date }) {
            guard bytes > byteLimit || count > fileLimit else { break }
            guard entry.url != protected, pins[entry.url] == nil else { continue }
            do {
                try FileManager.default.removeItem(at: entry.url)
                bytes -= entry.size
                count -= 1
            } catch { /* A failed removal is retried on the next cache operation. */ }
        }
    }

    private func validate(_ revision: Revision?) throws {
        if let revision, revisions[revision.target]?.id != revision.id { throw CancellationError() }
    }

    private static let resourceKeys: Set<URLResourceKey> = [
        .isRegularFileKey,
        .fileSizeKey,
        .contentModificationDateKey
    ]

    private func fileEntries(in root: URL) -> [DiskFileEntry] {
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: Array(Self.resourceKeys),
            options: [.skipsHiddenFiles]
        ) else { return [] }
        var results: [DiskFileEntry] = []
        for case let url as URL in enumerator {
            guard accepts(url),
                  let values = try? url.resourceValues(forKeys: Self.resourceKeys),
                  values.isRegularFile == true else { continue }
            results.append(DiskFileEntry(
                url: url,
                size: Int64(values.fileSize ?? 0),
                date: values.contentModificationDate ?? .distantPast
            ))
        }
        return results
    }

    private func size(_ url: URL) -> Int64 { Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    private func touch(_ url: URL) { try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path) }
}

/// View-local owner for chapter resolution. No provider, model, or presentation state is retained here.
@MainActor
final class MediaLoadSession {
    private(set) var epoch = UUID()
    private var task: Task<Void, Never>?
    private var jobID: UUID?

    func begin() -> UUID {
        epoch = UUID()
        task?.cancel()
        task = nil
        jobID = nil
        return epoch
    }
    func isCurrent(_ token: UUID) -> Bool { token == epoch }

    func load<Value: Sendable>(
        epoch: UUID,
        resolve: @escaping @MainActor () async throws -> Value,
        success: @escaping @MainActor (Value) -> Void,
        failure: @escaping @MainActor (Error) -> Void
    ) async {
        guard isCurrent(epoch), !Task.isCancelled else { return }
        task?.cancel()
        let id = UUID()
        jobID = id
        let work = Task { @MainActor [weak self] in
            do {
                try Task.checkCancellation()
                let value = try await resolve()
                guard let self, self.isCurrent(epoch), self.jobID == id, !Task.isCancelled else { return }
                success(value)
            } catch {
                guard let self, self.isCurrent(epoch), self.jobID == id, !Task.isCancelled,
                      !(error is CancellationError), (error as? URLError)?.code != .cancelled else { return }
                failure(error)
            }
        }
        task = work
        await withTaskCancellationHandler {
            await work.value
        } onCancel: { work.cancel() }
        if jobID == id { task = nil; jobID = nil }
    }
}
