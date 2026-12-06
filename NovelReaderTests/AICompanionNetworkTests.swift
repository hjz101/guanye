import Foundation
import XCTest
@testable import NovelReader

@MainActor
final class AICompanionNetworkTests: XCTestCase {
    func testBothNetworkErrorPathsRedactFullCredentialBeforeDisplayTruncation() async throws {
        let key = "private:" + String(repeating: "fragment/", count: 65) + "end"
        let body = Data((String(repeating: "x", count: 180) + key + "末尾").utf8)
        for models in [true, false] {
            let (store, fixture) = try makeStore(key: key, responses: [(500, body)])
            do {
                if models { _ = try await store.fetchAvailableModels() }
                else { _ = try await store.testConnection() }
                XCTFail("Expected HTTP failure")
            } catch {
                XCTAssertFalse(error.localizedDescription.contains("private:"))
                XCTAssertFalse(error.localizedDescription.contains("fragment/"))
                XCTAssertTrue(error.localizedDescription.contains("[REDACTED]"))
                XCTAssertFalse(String(describing: error).contains(key))
            }
            XCTAssertEqual(fixture.requests.count, 1)
        }
    }

    func testProtocolFallbackClassificationIsIndependentOfDisplayLimit() async throws {
        let body = Data(("{\"error\":{\"message\":\"" + String(repeating: "padding", count: 100) + "\",\"code\":\"chat_completions_disabled\"}}").utf8)
        let reply = Data(#"{"output_text":"连接正常"}"#.utf8)
        let (store, fixture) = try makeStore(key: "test-secret", responses: [(400, body), (200, reply)])
        let result = try await store.testConnection()
        XCTAssertEqual(result, "连接正常")
        XCTAssertEqual(fixture.requests.map { $0.url?.path }, ["/v1/chat/completions", "/v1/responses"])
        XCTAssertEqual(store.apiProtocol, .openAIResponses)
    }

    func testOrdinaryErrorDoesNotRetryWithAnotherProtocol() async throws {
        let (store, fixture) = try makeStore(key: "test-secret", responses: [(401, Data(#"{"error":{"code":"invalid_api_key"}}"#.utf8))])
        do { _ = try await store.testConnection(); XCTFail("Expected HTTP failure") } catch {}
        XCTAssertEqual(fixture.requests.count, 1)
        XCTAssertEqual(store.apiProtocol, .openAIChatCompletions)
    }

    private func makeStore(key: String, responses: [(Int, Data)]) throws -> (AIReadingCompanionStore, AIErrorFixture) {
        let suite = "test.ai-network.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let host = UUID().uuidString.lowercased() + ".ai.test"
        let profile = AICompanionProfile(id: UUID().uuidString, name: "test", apiProtocol: .openAIChatCompletions, baseURL: "https://" + host + "/v1", modelName: "test-model")
        defaults.set(try JSONEncoder().encode([profile]), forKey: "ai.companion.profiles.v2")
        defaults.set(profile.id, forKey: "ai.companion.activeProfileID")
        let fixture = AIErrorFixture(responses)
        AIErrorProtocol.register(fixture, host: host)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AIErrorProtocol.self]
        let session = URLSession(configuration: configuration)
        let store = AIReadingCompanionStore(defaults: defaults, session: session)
        store.apiKey = key
        addTeardownBlock { @MainActor in
            store.apiKey = ""
            defaults.removePersistentDomain(forName: suite)
            session.invalidateAndCancel()
            AIErrorProtocol.remove(host: host)
        }
        return (store, fixture)
    }
}

private final class AIErrorFixture: @unchecked Sendable {
    private let lock = NSLock()
    private var replies: [(Int, Data)]
    private var recorded: [URLRequest] = []
    init(_ replies: [(Int, Data)]) { self.replies = replies }
    var requests: [URLRequest] { lock.withLock { recorded } }
    func next(_ request: URLRequest) -> (Int, Data) {
        lock.withLock {
            recorded.append(request)
            return replies.isEmpty ? (500, Data()) : replies.removeFirst()
        }
    }
}

private final class AIErrorProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var fixtures: [String: AIErrorFixture] = [:]
    static func register(_ fixture: AIErrorFixture, host: String) { lock.withLock { fixtures[host] = fixture } }
    static func remove(host: String) { _ = lock.withLock { fixtures.removeValue(forKey: host) } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url, let fixture = Self.lock.withLock({ Self.fixtures[url.host ?? ""] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL)); return
        }
        let (status, data) = fixture.next(request)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: [:])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
