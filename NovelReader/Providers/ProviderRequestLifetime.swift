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
            let task = lock.withLock { cancelled = true; return self.task }
            task?.cancel()
        }
    }
}

/// Drops credential headers when a redirect leaves the original origin or downgrades https to http.
final class SameOriginAuthRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let credentialHeaders = ["Authorization", "x-api-key", "x-goog-api-key", "Proxy-Authorization"]
    private let extraHeaders: [String]
    init(extraStrippedHeaders: [String] = []) { self.extraHeaders = extraStrippedHeaders }

    private static func origin(_ url: URL?) -> (String, String, Int)? {
        guard let url, let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased() else { return nil }
        return (scheme, host, url.port ?? (scheme == "https" ? 443 : 80))
    }

    static func shouldStripCredentials(from: URL?, to: URL?) -> Bool {
        guard let a = origin(from), let b = origin(to) else { return true }
        if a.0 == "https" && b.0 != "https" { return true }
        return a != b
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        var redirected = request
        if Self.shouldStripCredentials(from: task.originalRequest?.url, to: request.url) {
            for name in Self.credentialHeaders + extraHeaders { redirected.setValue(nil, forHTTPHeaderField: name) }
        }
        completionHandler(redirected)
    }
}
