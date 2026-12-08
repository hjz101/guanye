import Foundation
import XCTest
@testable import NovelReader

@MainActor
final class BugReviewAIFallbackRegressionTests: XCTestCase {
    func testBufferedFallbackPublishesTheAnswerIntoTheConversation() async throws {
        let (store, fixture) = try makeAIStore()
        let state = AICompanionRequestState()
        let task = state.startStreaming(beginTurnWith: "请总结。") { emit in
            try await store.streamMessages(systemPrompt: "严格基于正文",
                messages: [(role: "user", content: "请总结。")], onDelta: emit)
        }
        await fixture.waitForRequests(1)
        fixture.respond(index: 0, json: #"{"choices":[{"message":{"content":"缓冲回退的完整答案"}}]}"#)
        await fixture.waitForRequests(2)
        fixture.respond(index: 1, json: #"{"choices":[{"message":{"content":"缓冲回退的完整答案"}}]}"#)
        await task.value
        XCTAssertFalse(state.isLoading)
        XCTAssertNil(state.errorMessage)
        XCTAssertEqual(state.resultText, "缓冲回退的完整答案", "前置：回退请求成功且取得了答案")
        XCTAssertEqual(fixture.requestCount, 2)
        XCTAssertEqual(state.conversation.turns.last?.role, .assistant)
        XCTAssertEqual(state.conversation.turns.last?.displayText, "缓冲回退的完整答案",
            "成功回退的答案必须出现在 sheet 实际渲染的 conversation 中")
        XCTAssertEqual(state.conversation.requestMessages.map(\.content), ["请总结。", "缓冲回退的完整答案"],
            "后续追问必须携带这次已经成功返回的回答")
    }

    private func makeAIStore() throws -> (AIReadingCompanionStore, Review2AIProtocolFixture) {
        let suite = "review2.ai.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let host = UUID().uuidString.lowercased() + ".review2.test"
        let profile = AICompanionProfile(id: UUID().uuidString, name: "审查替身", apiProtocol: .openAIChatCompletions,
            baseURL: "https://" + host + "/v1", modelName: "audit")
        defaults.set(try JSONEncoder().encode([profile]), forKey: "ai.companion.profiles.v2")
        defaults.set(profile.id, forKey: "ai.companion.activeProfileID")
        let keychain = KeychainFixture()
        keychain.values["ai.companion.profile.\(profile.id).apiKey"] = Data("audit-key".utf8)
        let fixture = Review2AIProtocolFixture()
        Review2AIURLProtocol.register(fixture, host: host)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Review2AIURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let store = AIReadingCompanionStore(defaults: defaults, session: session, credentials: CredentialVault(operations: keychain.operations))
        addTeardownBlock { @MainActor in
            session.invalidateAndCancel()
            Review2AIURLProtocol.remove(host: host)
            defaults.removePersistentDomain(forName: suite)
        }
        return (store, fixture)
    }
}

private final class Review2AIProtocolFixture: @unchecked Sendable {
    private let lock = NSLock()
    private var instances: [Review2AIURLProtocol] = []
    private var waiters: [(Int, CheckedContinuation<Void, Never>)] = []
    var requestCount: Int { lock.withLock { instances.count } }
    func register(_ instance: Review2AIURLProtocol) {
        let ready = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            instances.append(instance)
            let ready = waiters.filter { instances.count >= $0.0 }.map(\.1)
            waiters.removeAll { instances.count >= $0.0 }
            return ready
        }
        ready.forEach { $0.resume() }
    }
    func waitForRequests(_ count: Int) async {
        await withCheckedContinuation { continuation in
            let already = lock.withLock { () -> Bool in
                if instances.count >= count { return true }
                waiters.append((count, continuation))
                return false
            }
            if already { continuation.resume() }
        }
    }
    func respond(index: Int, json: String) {
        guard let instance = lock.withLock({ instances.indices.contains(index) ? instances[index] : nil }),
              let url = instance.request.url else { return }
        instance.client?.urlProtocol(instance, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
            headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
        instance.client?.urlProtocol(instance, didLoad: Data(json.utf8))
        instance.client?.urlProtocolDidFinishLoading(instance)
    }
}

private final class Review2AIURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var fixtures: [String: Review2AIProtocolFixture] = [:]
    static func register(_ fixture: Review2AIProtocolFixture, host: String) { lock.withLock { fixtures[host] = fixture } }
    static func remove(host: String) { _ = lock.withLock { fixtures.removeValue(forKey: host) } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let fixture = Self.lock.withLock({ Self.fixtures[request.url?.host ?? ""] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL)); return
        }
        fixture.register(self)
    }
    override func stopLoading() {}
}
