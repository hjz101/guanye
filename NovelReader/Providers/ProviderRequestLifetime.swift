import Foundation

/// A radar slot outlives logical cancellation. Every detached worker and transport callback
/// retains a lease; only their actual exits return the slot to the shared batch budget.
final class ProviderRequestLifetime: @unchecked Sendable {
    @TaskLocal static var current: ProviderRequestLifetime?
    private let lock = NSLock()
    private var count = 1 // Provider's async operation.
    private let drained: @Sendable () -> Void

    init(drained: @escaping @Sendable () -> Void) { self.drained = drained }

    func retain() -> Lease {
        lock.withLock { count += 1 }
        return Lease(owner: self)
    }

    func finish() {
        let isDrained = lock.withLock { count -= 1; return count == 0 }
        if isDrained { drained() }
    }

    final class Lease: Sendable {
        private let owner: ProviderRequestLifetime
        fileprivate init(owner: ProviderRequestLifetime) { self.owner = owner }
        deinit { owner.finish() }
    }

    /// URLSession's async cancellation can resume before physical teardown. The completion
    /// callback, unlike that continuation, acknowledges the transport's terminal state.
    static func data(for request: URLRequest, session: URLSession,
                     delegate: (any URLSessionTaskDelegate)? = nil) async throws -> (Data, URLResponse) {
        try Task.checkCancellation()
        guard let lifetime = current else { return try await session.data(for: request, delegate: delegate) }
        let cancellation = Cancellation()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                let lease = lifetime.retain()
                let task = session.dataTask(with: request) { data, response, error in
                    withExtendedLifetime(lease) {
                        if let error { continuation.resume(throwing: error) }
                        else if let data, let response { continuation.resume(returning: (data, response)) }
                        else { continuation.resume(throwing: URLError(.badServerResponse)) }
                    }
                }
                task.delegate = delegate
                cancellation.start(task)
            }
        } onCancel: { cancellation.cancel() }
    }

    private final class Cancellation: @unchecked Sendable {
        private let lock = NSLock()
        private var task: URLSessionDataTask?
        private var cancelled = false
        func start(_ task: URLSessionDataTask) {
            lock.withLock {
                self.task = task
                // Resume a pre-cancelled task too: URLSession must deliver its completion
                // and release the lease even when cancellation wins task creation.
                if cancelled { task.cancel() }
                task.resume()
            }
        }
        func cancel() {
            let task = lock.withLock { cancelled = true; return task }
            task?.cancel()
        }
    }
}
