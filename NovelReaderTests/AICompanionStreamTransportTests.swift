import Foundation
import SwiftData
import XCTest
@testable import NovelReader

/// Exercises the real `URLSession.bytes(for:)` path: chunk delivery, fallback, and cancellation.
@MainActor
final class AICompanionStreamTransportTests: XCTestCase {

    func testStreamedChunksArriveInOrderAndProduceTheWholeReply() async throws {
        let (store, fixture) = try makeStore()
        let received = Received()
        var deltas: [String] = []

        let task = Task {
            try await store.streamMessages(
                systemPrompt: "系统",
                messages: [(role: "user", content: "问题")],
                onDelta: { delta in
                    deltas.append(delta)
                    received.record(delta)
                }
            )
        }
        await fixture.waitForRequest()
        // Delivered in fragments, exactly as a network would: one frame may span chunks.
        fixture.stream([
            #"data: {"choices":[{"delta":{"content":"江"}}]}"# + "\n\n",
            #"data: {"choices":[{"delta":{"content":"湖"}}]}"# + "\n",
            // A frame split across two chunks.
            "\n" + #"data: {"choices":[{"delta":{"conte"#,
            #"nt":"夜雨"}}]}"# + "\n\n",
            "data: [DONE]\n\n"
        ])
        let reply = try await task.value

        XCTAssertEqual(reply, "江湖夜雨")
        XCTAssertEqual(deltas.joined(), "江湖夜雨")
        XCTAssertEqual(received.deltas, ["江", "湖", "夜雨"], "每一帧只推一次增量，不重复整段")
    }

    func testRelayThatIgnoresStreamFlagFallsBackToBufferedReply() async throws {
        let (store, fixture) = try makeStore()
        var deltas: [String] = []

        let task = Task {
            try await store.streamMessages(
                systemPrompt: "系统",
                messages: [(role: "user", content: "问题")],
                onDelta: { deltas.append($0) }
            )
        }
        await fixture.waitForRequests(1)
        // First request asked for a stream but the relay answered with ordinary JSON and no SSE frames.
        fixture.respond(status: 200, json: #"{"choices":[{"message":{"content":"缓冲回答"}}]}"#)
        // The client must retry buffered rather than give up.
        await fixture.waitForRequests(2)
        fixture.respond(status: 200, json: #"{"choices":[{"message":{"content":"缓冲回答"}}]}"#)
        let reply = try await task.value

        XCTAssertEqual(reply, "缓冲回答")
        XCTAssertEqual(deltas, ["缓冲回答"], "缓冲回答必须通过发布回调进入气泡，且只发送一次")
        XCTAssertEqual(fixture.requestCount, 2, "先试流式，再回退到缓冲请求")
    }

    func testHTTPErrorBodyIsRedactedAndSurfaced() async throws {
        let key = "sk-" + String(repeating: "a", count: 40)
        let (store, fixture) = try makeStore(apiKey: key)
        let task = Task {
            try await store.streamMessages(
                systemPrompt: "系统",
                messages: [(role: "user", content: "问题")],
                onDelta: { _ in }
            )
        }
        await fixture.waitForRequest()
        fixture.respond(status: 401, json: #"{"error":{"message":"invalid key \#(key)"}}"#)
        do {
            _ = try await task.value
            XCTFail("预期 HTTP 错误")
        } catch {
            XCTAssertFalse(error.localizedDescription.contains(key))
            XCTAssertTrue(error.localizedDescription.contains("[REDACTED]"))
        }
    }

    func testCancellationAbortsBeforeAnyReplyIsPublished() async throws {
        let (store, fixture) = try makeStore()
        var deltas: [String] = []
        let task = Task {
            try await store.streamMessages(
                systemPrompt: "系统",
                messages: [(role: "user", content: "问题")],
                onDelta: { deltas.append($0) }
            )
        }
        await fixture.waitForRequest()
        // Keep the response open so cancellation happens before a reply can complete.
        fixture.stream([], finish: false)
        task.cancel()
        let result = await task.result
        switch result {
        case .success:
            XCTFail("取消后必须抛错")
        case .failure(let error):
            XCTAssertTrue(error is CancellationError || (error as? URLError)?.code == .cancelled)
        }
        await fixture.waitForStop()
        XCTAssertTrue(deltas.isEmpty, "取消后不能发布回答")
        XCTAssertEqual(fixture.requestCount, 1, "取消不能触发缓冲回退请求")
    }

    func testSecondTurnSendsTheWholeConversationIncludingTheFirstAnswer() async throws {
        let (store, fixture) = try makeStore()
        var conversation = AICompanionConversation()
        conversation.beginTurn(displayText: "第一问", wireText: "第一问")
        conversation.finishCurrentReply()

        let task = Task {
            try await store.continueSession(
                systemPrompt: "系统",
                conversation: conversation,
                question: "第二问",
                onDelta: { _ in }
            )
        }
        await fixture.waitForRequest()
        fixture.stream([
            #"data: {"choices":[{"delta":{"content":"答"}}]}"# + "\n\n",
            "data: [DONE]\n\n"
        ])
        _ = try await task.value

        let body = try XCTUnwrap(fixture.lastBodyJSON)
        let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.map { $0["role"] as? String }, ["system", "user", "user"])
        XCTAssertEqual(messages.map { $0["content"] as? String }, ["系统", "第一问", "第二问"])
        XCTAssertEqual(body["stream"] as? Bool, true)
        XCTAssertEqual(fixture.lastRequest?.value(forHTTPHeaderField: "Accept"), "text/event-stream")
    }

    // MARK: - Helpers

    private func makeStore(apiKey: String = "test-key") throws -> (AIReadingCompanionStore, StreamTransportFixture) {
        let suite = "test.ai-transport." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let host = UUID().uuidString.lowercased() + ".ai.test"
        let profile = AICompanionProfile(
            id: UUID().uuidString, name: "test", apiProtocol: .openAIChatCompletions,
            baseURL: "https://" + host + "/v1", modelName: "test-model"
        )
        defaults.set(try JSONEncoder().encode([profile]), forKey: "ai.companion.profiles.v2")
        defaults.set(profile.id, forKey: "ai.companion.activeProfileID")
        let security = KeychainFixture()
        security.values["ai.companion.profile.\(profile.id).apiKey"] = Data(apiKey.utf8)
        let fixture = StreamTransportFixture()
        StreamTransportProtocol.register(fixture, host: host)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StreamTransportProtocol.self]
        let session = URLSession(configuration: config)
        let store = AIReadingCompanionStore(
            defaults: defaults, session: session,
            credentials: CredentialVault(operations: security.operations)
        )
        addTeardownBlock { @MainActor in
            session.invalidateAndCancel()
            StreamTransportProtocol.remove(host: host)
            defaults.removePersistentDomain(forName: suite)
        }
        return (store, fixture)
    }
}

private final class Received: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    var deltas: [String] { lock.withLock { values } }
    func record(_ value: String) { lock.withLock { values.append(value) } }
}

// MARK: - Fixture

private final class StreamTransportFixture: @unchecked Sendable {
    private let lock = NSLock()
    private var instances: [StreamTransportProtocol] = []
    private var requestWaiters: [(Int, CheckedContinuation<Void, Never>)] = []
    private var stopWaiters: [CheckedContinuation<Void, Never>] = []
    private var didStop = false

    var requestCount: Int { lock.withLock { instances.count } }
    var lastRequest: URLRequest? { lock.withLock { instances.last?.request } }
    var lastBodyJSON: [String: Any]? {
        guard let body = HttpBodyReader.read(lastRequest) else { return nil }
        return (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
    }

    func register(_ instance: StreamTransportProtocol) {
        let resumed = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            instances.append(instance)
            let ready = requestWaiters.filter { instances.count >= $0.0 }.map(\.1)
            requestWaiters.removeAll { instances.count >= $0.0 }
            return ready
        }
        resumed.forEach { $0.resume() }
    }

    func waitForRequest() async {
        await waitForRequests(1)
    }

    /// Waits until at least `count` requests have been opened (the fallback path opens a second one).
    func waitForRequests(_ count: Int) async {
        await withCheckedContinuation { continuation in
            let already = lock.withLock { () -> Bool in
                if instances.count >= count { return true }
                requestWaiters.append((count, continuation))
                return false
            }
            if already { continuation.resume() }
        }
    }
    func noteStop() {
        let resumed = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            didStop = true
            let pending = stopWaiters
            stopWaiters.removeAll()
            return pending
        }
        resumed.forEach { $0.resume() }
    }

    func waitForStop() async {
        await withCheckedContinuation { continuation in
            let already = lock.withLock { () -> Bool in
                if didStop { return true }
                stopWaiters.append(continuation)
                return false
            }
            if already { continuation.resume() }
        }
    }

    func respond(status: Int, json: String) {
        guard let instance = lock.withLock({ instances.last }), let url = instance.request.url else { return }
        instance.deliver(
            response: HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: [:])!,
            chunks: [Data(json.utf8)],
            finish: true
        )
    }

    /// Delivers an SSE response; cancellation tests can leave it open with no reply bytes.
    func stream(_ chunks: [String], finish: Bool = true) {
        guard let instance = lock.withLock({ instances.last }), let url = instance.request.url else { return }
        instance.deliver(
            response: HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: nil,
                headerFields: ["Content-Type": "text/event-stream"]
            )!,
            chunks: chunks.map { Data($0.utf8) },
            finish: finish
        )
    }
}

private final class StreamTransportProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var fixtures: [String: StreamTransportFixture] = [:]

    static func register(_ fixture: StreamTransportFixture, host: String) { lock.withLock { fixtures[host] = fixture } }
    static func remove(host: String) { _ = lock.withLock { fixtures.removeValue(forKey: host) } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let fixture = Self.lock.withLock({ Self.fixtures[request.url?.host ?? ""] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        fixture.register(self)
    }

    override func stopLoading() {
        Self.lock.withLock { Self.fixtures[request.url?.host ?? ""] }?.noteStop()
    }

    func deliver(response: HTTPURLResponse, chunks: [Data], finish: Bool) {
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        for chunk in chunks { client?.urlProtocol(self, didLoad: chunk) }
        if finish { client?.urlProtocolDidFinishLoading(self) }
    }
}

private enum HttpBodyReader {
    static func read(_ request: URLRequest?) -> Data? {
        guard let request else { return nil }
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4_096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data.isEmpty ? nil : data
    }
}
