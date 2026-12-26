import Foundation
import XCTest
@testable import NovelReader

private final class LegadoStalledProtocol: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var started: Set<String> = []
    nonisolated(unsafe) private static var stopped: Set<String> = []
    static func hasStarted(_ url: String) -> Bool { lock.withLock { started.contains(url) } }
    static func hasStopped(_ url: String) -> Bool { lock.withLock { stopped.contains(url) } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { _ = Self.lock.withLock { Self.started.insert(request.url!.absoluteString) } }
    override func stopLoading() { _ = Self.lock.withLock { Self.stopped.insert(request.url!.absoluteString) } }
}

final class LegadoExecutionTests: XCTestCase {
    func testExecutionUsesAtMostFourConcurrentWorkers() async throws {
        final class Counter: @unchecked Sendable {
            let lock = NSLock()
            var active = 0
            var peak = 0
            func run() {
                lock.withLock { active += 1; peak = max(peak, active) }
                Thread.sleep(forTimeInterval: 0.01)
                lock.withLock { active -= 1 }
            }
        }
        let counter = Counter()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<24 {
                group.addTask { try await LegadoExecutor.run(timeout: 3) { counter.run() } }
            }
            try await group.waitForAll()
        }
        XCTAssertLessThanOrEqual(counter.peak, 4)
        XCTAssertGreaterThan(counter.peak, 1)
    }

    @MainActor
    func testExpiredScriptCannotOpenNonAwaitBrowser() async throws {
        let url = "https://expired-browser.test/" + UUID().uuidString
        do {
            _ = try await LegadoJSSandbox.evaluateAsync(script: "Packages.java.lang.Thread.sleep(200); java.startBrowser('\(url)', 'late'); java.showBrowser('\(url)', 'late');", result: "", config: LegadoJSContextConfig(baseUrl: url, executionTimeout: 0.05))
            XCTFail("Script ignored deadline")
        } catch {}
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertNil(LegadoUIBridge.shared.activeBrowserRequest)
        if let request = LegadoUIBridge.shared.activeBrowserRequest {
            LegadoUIBridge.shared.cancelBrowserRequest(request.id)
        }
    }

    func testNativeNetworkWaitCancelsItsTaskOnDeadlineAndCancellation() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [LegadoStalledProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        for shouldCancel in [false, true] {
            let url = "https://stall.test/" + UUID().uuidString
            let task = Task { try await LegadoJSSandbox.evaluateAsync(script: "java.ajax('\(url)');", result: "", config: LegadoJSContextConfig(baseUrl: url, session: session, executionTimeout: shouldCancel ? 3 : 0.2)) }
            let startDeadline = Date().addingTimeInterval(2)
            while !LegadoStalledProtocol.hasStarted(url), Date() < startDeadline { try await Task.sleep(for: .milliseconds(5)) }
            XCTAssertTrue(LegadoStalledProtocol.hasStarted(url))
            if shouldCancel { task.cancel() }
            do { _ = try await task.value; XCTFail("Native wait ignored cancellation/deadline") }
            catch { if shouldCancel { XCTAssertTrue(error is CancellationError) } }
            let stopDeadline = Date().addingTimeInterval(1)
            while !LegadoStalledProtocol.hasStopped(url), Date() < stopDeadline { try await Task.sleep(for: .milliseconds(5)) }
            XCTAssertTrue(LegadoStalledProtocol.hasStopped(url), "Underlying URLSession task retained after its JS waiter left")
        }
    }

    @MainActor
    func testBrowserWaitDeadlineAndCancellationCloseOnlyTheirOwnRequest() async throws {
        // Warm JavaScriptCore once so cold-start compilation does not eat the 0.2s deadline test budget.
        _ = try await LegadoJSSandbox.evaluateAsync(
            script: "'ready';",
            result: "",
            config: LegadoJSContextConfig(baseUrl: "https://browser-deadline-warmup.test", executionTimeout: 5)
        )
        for shouldCancel in [false, true] {
            let url = "https://browser-deadline.test/" + UUID().uuidString
            let task = Task { try await LegadoJSSandbox.evaluateAsync(script: "java.startBrowserAwait('\(url)', 'test').body();", result: "", config: LegadoJSContextConfig(baseUrl: url, executionTimeout: shouldCancel ? 3 : 0.2)) }
            let startDeadline = Date().addingTimeInterval(1)
            while LegadoUIBridge.shared.activeBrowserRequest?.url != url, Date() < startDeadline { try await Task.sleep(for: .milliseconds(5)) }
            XCTAssertEqual(LegadoUIBridge.shared.activeBrowserRequest?.url, url)
            if shouldCancel { task.cancel() }
            do { _ = try await task.value; XCTFail("Browser waiter ignored cancellation/deadline") }
            catch { if shouldCancel { XCTAssertTrue(error is CancellationError) } }
            let clearDeadline = Date().addingTimeInterval(1)
            while LegadoUIBridge.shared.activeBrowserRequest != nil, Date() < clearDeadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertNil(LegadoUIBridge.shared.activeBrowserRequest)
            if let request = LegadoUIBridge.shared.activeBrowserRequest {
                LegadoUIBridge.shared.cancelBrowserRequest(request.id)
            }
        }
    }

    func testParallelFiniteScriptsAndNestedDynamicHeadersComplete() async throws {
        let source = LegadoBookSource(bookSourceUrl: "https://execution.test", bookSourceName: "有限脚本", header: "<js>JSON.stringify({'X-Test':'ok'});</js>")
        let values = try await withThrowingTaskGroup(of: String.self) { group in
            for i in 0..<12 {
                group.addTask {
                    try await LegadoJSSandbox.evaluateAsync(script: "Packages.java.lang.Thread.sleep(10); result;", result: String(i), config: LegadoJSContextConfig(source: source, baseUrl: source.bookSourceUrl, executionTimeout: 3))
                }
            }
            var values: [String] = []
            for try await value in group { values.append(value) }
            return values
        }
        XCTAssertEqual(Set(values), Set((0..<12).map(String.init)))
    }

    func testCancelledAndExpiredQueuedScriptsNeverRun() async throws {
        let bag = LegadoVarBag()
        let workers = (0..<4).map { i in Task {
            try await LegadoJSSandbox.evaluateAsync(script: "java.put('start\(i)','yes'); Packages.java.lang.Thread.sleep(600); 'done';", result: "", config: LegadoJSContextConfig(baseUrl: "https://queue.test", varBag: bag, executionTimeout: 3))
        }}
        let deadline = Date().addingTimeInterval(2)
        while (0..<4).contains(where: { bag.get("start\($0)") != "yes" }), Date() < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue((0..<4).allSatisfy { bag.get("start\($0)") == "yes" })
        let cancelled = Task { try await LegadoJSSandbox.evaluateAsync(script: "java.put('cancelled','ran');", result: "", config: LegadoJSContextConfig(baseUrl: "https://queue.test", varBag: bag)) }
        try await Task.sleep(for: .milliseconds(20))
        cancelled.cancel()
        do { _ = try await cancelled.value; XCTFail("Cancelled queued script ran") } catch is CancellationError {}
        do {
            _ = try await LegadoJSSandbox.evaluateAsync(script: "java.put('expired','ran');", result: "", config: LegadoJSContextConfig(baseUrl: "https://queue.test", varBag: bag, executionTimeout: 0.05))
            XCTFail("Queued script ignored deadline")
        } catch {}
        for worker in workers { _ = try await worker.value }
        XCTAssertEqual(bag.get("cancelled"), "")
        XCTAssertEqual(bag.get("expired"), "")
    }

    @MainActor
    func testLateBrowserCompletionCannotCompleteNewRequest() {
        let bridge = LegadoUIBridge()
        var values: [String] = []
        let a = bridge.openBrowser(url: "https://a.test", title: "A") { values.append("A:\($0.body)") }
        let b = bridge.openBrowser(url: "https://b.test", title: "B") { values.append("B:\($0.body)") }
        XCTAssertEqual(values, ["A:"])
        bridge.finishBrowser(requestID: a, result: LegadoBrowserResult(url: "https://a.test", body: "late"))
        XCTAssertEqual(bridge.activeBrowserRequest?.url, "https://b.test")
        XCTAssertEqual(values, ["A:"])
        bridge.cancelBrowserRequest(a)
        XCTAssertEqual(bridge.activeBrowserRequest?.url, "https://b.test")
        bridge.finishBrowser(requestID: b, result: LegadoBrowserResult(url: "https://b.test", body: "correct"))
        bridge.finishBrowser(requestID: b, result: LegadoBrowserResult(url: "https://b.test", body: "duplicate"))
        XCTAssertEqual(values, ["A:", "B:correct"])
    }
}
