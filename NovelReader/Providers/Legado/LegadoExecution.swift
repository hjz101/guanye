import Foundation
import os

/// Cooperative budget for a rule operation, including its native bridges. Public JSC APIs
/// cannot interrupt arbitrary CPU-only JavaScript; a timed-out script may retain one worker.
final class LegadoExecution: @unchecked Sendable {
    let deadline: TimeInterval
    let requestLifetime: ProviderRequestLifetime?
    private let lock = NSLock()
    private var cancelled = false

    init(timeout: TimeInterval, requestLifetime: ProviderRequestLifetime? = ProviderRequestLifetime.current) {
        deadline = ProcessInfo.processInfo.systemUptime + max(0, timeout)
        self.requestLifetime = requestLifetime
    }
    func cancel() { lock.withLock { cancelled = true } }
    func check() throws {
        if lock.withLock({ cancelled }) { throw CancellationError() }
        if remaining <= 0 { throw BookProviderError.parseError("书源执行超过时间预算") }
    }
    var remaining: TimeInterval { max(0, deadline - ProcessInfo.processInfo.systemUptime) }

    func wait(_ semaphore: DispatchSemaphore, maximum: TimeInterval) throws {
        let end = ProcessInfo.processInfo.systemUptime + min(maximum, remaining)
        while true {
            try check()
            let left = end - ProcessInfo.processInfo.systemUptime
            guard left > 0 else { throw BookProviderError.networkError("书源原生操作等待超时") }
            if semaphore.wait(timeout: .now() + min(left, 0.025)) == .success { try check(); return }
        }
    }
}

/// Single-assignment result across the JS worker and MainActor. The ID exists before
/// scheduling presentation, so cancellation can never accidentally target a later sheet.
final class LegadoBrowserWait: @unchecked Sendable {
    let requestID = UUID()
    let semaphore = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private let url: String
    private var result: LegadoBrowserResult?
    init(url: String) { self.url = url }
    var isComplete: Bool { lock.withLock { result != nil } }
    var value: LegadoBrowserResult { lock.withLock { result ?? LegadoBrowserResult(url: url, body: "") } }
    func complete(_ value: LegadoBrowserResult) {
        lock.lock()
        guard result == nil else { lock.unlock(); return }
        result = value
        lock.unlock()
        semaphore.signal()
    }
}

private final class LegadoCompletion<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Error>?
    private var result: Result<Value, Error>?
    func attach(_ continuation: CheckedContinuation<Value, Error>) {
        lock.lock()
        if let result { lock.unlock(); continuation.resume(with: result) }
        else { self.continuation = continuation; lock.unlock() }
    }
    @discardableResult
    func finish(_ result: Result<Value, Error>) -> Bool {
        lock.lock()
        guard self.result == nil else { lock.unlock(); return false }
        self.result = result
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(with: result)
        return true
    }
}

private final class OnceLeaseBox: Sendable {
    private let lock: OSAllocatedUnfairLock<ProviderRequestLifetime.Lease?>

    init(_ lease: ProviderRequestLifetime.Lease?) {
        self.lock = OSAllocatedUnfairLock(initialState: lease)
    }

    func release() {
        let taken = lock.withLock { state -> ProviderRequestLifetime.Lease? in
            let current = state
            state = nil
            return current
        }
        withExtendedLifetime(taken) {}
    }
}

/// Fixed serial workers avoid GCD overcommit from blocked admission semaphores. Nested
/// sync calls inherit their worker and deadline, so dynamic source headers cannot deadlock.
enum LegadoExecutor {
    private static let key = DispatchSpecificKey<Int>()
    private static let lock = NSLock()
    nonisolated(unsafe) private static var next = 0
    nonisolated(unsafe) private static var quarantinedWorkers = 0
    private static let maxQuarantinedWorkers = 12
    private static let executionKey = "LegadoExecution.current"
    static let workerLimit = 4
    private static func makeWorker(index: Int, generation: Int = 0) -> DispatchQueue {
        let queue = DispatchQueue(label: "com.novelreader.legado.worker.\(index).\(generation)", qos: .utility)
        queue.setSpecific(key: key, value: index)
        return queue
    }
    nonisolated(unsafe) private static var workers: [DispatchQueue] = (0..<workerLimit).map { index in
        makeWorker(index: index)
    }
    static var current: LegadoExecution? { Thread.current.threadDictionary[executionKey] as? LegadoExecution }
    static func worker() -> Int {
        if let index = DispatchQueue.getSpecific(key: key) { return index }
        return lock.withLock { let index = next; next = (next + 1) % workers.count; return index }
    }
    private static func workerQueue(at index: Int) -> DispatchQueue {
        lock.withLock { workers[index % workers.count] }
    }
    @discardableResult
    private static func retireWedgedWorker(at index: Int, expected queue: DispatchQueue) -> Bool {
        lock.withLock {
            let slot = index % workers.count
            guard workers[slot] === queue, quarantinedWorkers < maxQuarantinedWorkers else { return false }
            quarantinedWorkers += 1
            workers[slot] = makeWorker(index: slot, generation: quarantinedWorkers)
            return true
        }
    }
    private static func reclaimRetiredWorker() {
        lock.withLock {
            if quarantinedWorkers > 0 {
                quarantinedWorkers -= 1
            }
        }
    }
    static func sync<T>(worker: Int, execution: LegadoExecution, _ body: () throws -> T) throws -> T {
        func operation() throws -> T {
            let previous = Thread.current.threadDictionary[executionKey]
            Thread.current.threadDictionary[executionKey] = execution
            defer { Thread.current.threadDictionary[executionKey] = previous }
            try execution.check()
            let value = try body()
            try execution.check()
            return value
        }
        if DispatchQueue.getSpecific(key: key) == worker { return try operation() }
        return try workerQueue(at: worker).sync(execute: operation)
    }
    private struct WorkerLifecycleState: Sendable {
        var exited = false
        var retired = false
    }
    static func run<T: Sendable>(timeout: TimeInterval, _ body: @escaping @Sendable () throws -> T) async throws -> T {
        let execution = LegadoExecution(timeout: timeout)
        let completion = LegadoCompletion<T>()
        let index = worker()
        let targetQueue = workerQueue(at: index)
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                completion.attach(continuation)
                let leaseBox = OnceLeaseBox(execution.requestLifetime?.retain())
                let workerState = OSAllocatedUnfairLock(initialState: WorkerLifecycleState())
                targetQueue.async {
                    defer {
                        let shouldReclaim = workerState.withLock { state -> Bool in
                            state.exited = true
                            let wasRetired = state.retired
                            state.retired = false
                            return wasRetired
                        }
                        if shouldReclaim {
                            reclaimRetiredWorker()
                        }
                        leaseBox.release()
                    }
                    let outcome = Result { try sync(worker: index, execution: execution, body) }
                    workerState.withLock { $0.exited = true }
                    completion.finish(outcome)
                }
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + execution.remaining) {
                    let stillRunning = workerState.withLock { !$0.exited }
                    if stillRunning {
                        execution.cancel()
                        if retireWedgedWorker(at: index, expected: targetQueue) {
                            let alreadyExited = workerState.withLock { state -> Bool in
                                if state.exited { return true }
                                state.retired = true
                                return false
                            }
                            if alreadyExited {
                                reclaimRetiredWorker()
                            }
                        }
                        leaseBox.release()
                        _ = completion.finish(.failure(BookProviderError.parseError("书源执行超过时间预算")))
                    }
                }
            }
        } onCancel: {
            execution.cancel()
            completion.finish(.failure(CancellationError()))
        }
    }
}
