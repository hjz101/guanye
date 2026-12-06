import Foundation
import XCTest
@testable import NovelReader

@MainActor
final class AIRequestLifecycleTests: XCTestCase {
    func testOldSuccessAndFinalizerCannotPublishOverReplacement() async {
        let state = AICompanionRequestState()
        let oldStarted = expectation(description: "old started")
        let newStarted = expectation(description: "new started")
        var oldContinuation: CheckedContinuation<String, Error>?
        var newContinuation: CheckedContinuation<String, Error>?
        let old = state.start {
            try await withCheckedThrowingContinuation { oldContinuation = $0; oldStarted.fulfill() }
        }
        await fulfillment(of: [oldStarted], timeout: 2)
        let replacement = state.start {
            try await withCheckedThrowingContinuation { newContinuation = $0; newStarted.fulfill() }
        }
        await fulfillment(of: [newStarted], timeout: 2)
        oldContinuation?.resume(returning: "late old result")
        await old.value
        XCTAssertTrue(state.isLoading, "Old finalizer cannot stop the new spinner")
        XCTAssertEqual(state.resultText, "")
        XCTAssertNil(state.errorMessage)
        newContinuation?.resume(returning: "new result")
        await replacement.value
        XCTAssertFalse(state.isLoading)
        XCTAssertEqual(state.resultText, "new result")
    }

    func testLateErrorCannotReplaceNewSuccessAndDismissedSuccessIsIgnored() async {
        let state = AICompanionRequestState()
        let oldStarted = expectation(description: "old started")
        var oldContinuation: CheckedContinuation<String, Error>?
        let old = state.start {
            try await withCheckedThrowingContinuation { oldContinuation = $0; oldStarted.fulfill() }
        }
        await fulfillment(of: [oldStarted], timeout: 2)
        await state.start { "new result" }.value
        oldContinuation?.resume(throwing: URLError(.badServerResponse))
        await old.value
        XCTAssertEqual(state.resultText, "new result")
        XCTAssertNil(state.errorMessage)
        XCTAssertFalse(state.isLoading)

        let dismissedStarted = expectation(description: "dismissed started")
        var dismissedContinuation: CheckedContinuation<String, Error>?
        let dismissed = state.start {
            try await withCheckedThrowingContinuation { dismissedContinuation = $0; dismissedStarted.fulfill() }
        }
        await fulfillment(of: [dismissedStarted], timeout: 2)
        state.cancel()
        dismissedContinuation?.resume(returning: "hidden result")
        await dismissed.value
        XCTAssertEqual(state.resultText, "new result")
        XCTAssertNil(state.errorMessage)
        XCTAssertFalse(state.isLoading)
    }

    func testCancellationErrorsAreSilent() async {
        let state = AICompanionRequestState()
        await state.start { throw CancellationError() }.value
        XCTAssertNil(state.errorMessage)
        XCTAssertFalse(state.isLoading)
        await state.start { throw URLError(.cancelled) }.value
        XCTAssertNil(state.errorMessage)
        XCTAssertFalse(state.isLoading)
    }

    func testContextBoundsStayWithinReadChaptersForEmptyAndStalePositions() {
        XCTAssertTrue(aiCompanionContextIndices(currentIndex: 0, chapterCount: 0, lookbackCount: 4).isEmpty)
        XCTAssertTrue(aiCompanionContextIndices(currentIndex: 100, chapterCount: 1, lookbackCount: 4).isEmpty)
        XCTAssertTrue(aiCompanionContextIndices(currentIndex: Int.min, chapterCount: 2, lookbackCount: 4).isEmpty)
        XCTAssertTrue(aiCompanionContextIndices(currentIndex: Int.max, chapterCount: 2, lookbackCount: Int.max).isEmpty)
        XCTAssertEqual(Array(aiCompanionContextIndices(currentIndex: 2, chapterCount: 10, lookbackCount: 2)), [1, 2])
        XCTAssertEqual(Array(aiCompanionContextIndices(currentIndex: 0, chapterCount: 10, lookbackCount: 8)), [0])
    }

    func testFallbackUpdatesOriginatingProfileAfterUserSelectsAnotherProfile() async throws {
        let first = expectation(description: "chat request")
        let second = expectation(description: "responses fallback")
        let (store, fixture, origin, other) = try makeStore(requests: [first, second])
        let task = Task { try await store.testConnection() }
        await fulfillment(of: [first], timeout: 2)
        store.selectProfile(other.id)
        fixture.respond(index: 0, status: 400, json: #"{"error":{"code":"chat_completions_disabled"}}"#)
        await fulfillment(of: [second], timeout: 2)
        fixture.respond(index: 1, status: 200, json: #"{"output_text":"origin reply"}"#)
        let reply = try await task.value
        XCTAssertEqual(reply, "origin reply")
        XCTAssertEqual(store.profiles.first(where: { $0.id == origin.id })?.apiProtocol, .openAIResponses)
        XCTAssertEqual(store.profiles.first(where: { $0.id == other.id })?.apiProtocol, .anthropicMessages)
        XCTAssertEqual(store.activeProfileID, other.id)
    }

    func testFallbackCannotRewriteOriginatingProfileEditedDuringRequest() async throws {
        let first = expectation(description: "chat request")
        let second = expectation(description: "responses fallback")
        let (store, fixture, origin, _) = try makeStore(requests: [first, second])
        let task = Task { try await store.testConnection() }
        await fulfillment(of: [first], timeout: 2)
        store.modelName = "newly-edited-model"
        fixture.respond(index: 0, status: 400, json: #"{"error":{"code":"chat_completions_disabled"}}"#)
        await fulfillment(of: [second], timeout: 2)
        fixture.respond(index: 1, status: 200, json: #"{"output_text":"old request reply"}"#)
        _ = try await task.value
        let edited = try XCTUnwrap(store.profiles.first(where: { $0.id == origin.id }))
        XCTAssertEqual(edited.modelName, "newly-edited-model")
        XCTAssertEqual(edited.apiProtocol, .openAIChatCompletions)
    }

    func testCancellationStopsUnderlyingRequestWithoutFallbackOrProfileMutation() async throws {
        let first = expectation(description: "chat request")
        let stopped = expectation(description: "URLProtocol.stopLoading")
        let (store, fixture, origin, _) = try makeStore(requests: [first], stopped: stopped)
        let state = AICompanionRequestState()
        let task = state.start { try await store.testConnection() }
        await fulfillment(of: [first], timeout: 2)
        state.cancel()
        await task.value
        await fulfillment(of: [stopped], timeout: 2)
        XCTAssertEqual(fixture.requests.count, 1)
        XCTAssertNil(state.errorMessage)
        XCTAssertEqual(state.resultText, "")
        XCTAssertFalse(state.isLoading)
        XCTAssertEqual(store.profiles.first(where: { $0.id == origin.id })?.apiProtocol, .openAIChatCompletions)
    }

    func testFallbackCannotRewriteProfileWhoseCredentialChanged() async throws {
        let first = expectation(description: "chat request")
        let second = expectation(description: "responses fallback")
        let (store, fixture, origin, _) = try makeStore(requests: [first, second])
        let task = Task { try await store.testConnection() }
        await fulfillment(of: [first], timeout: 2)
        store.setAPIKey("new-key", for: origin.id)
        fixture.respond(index: 0, status: 400, json: #"{"error":{"code":"chat_completions_disabled"}}"#)
        await fulfillment(of: [second], timeout: 2)
        fixture.respond(index: 1, status: 200, json: #"{"output_text":"old key result"}"#)
        _ = try await task.value
        XCTAssertEqual(store.profiles.first(where: { $0.id == origin.id })?.apiProtocol, .openAIChatCompletions)
        XCTAssertEqual(store.apiKey(for: origin.id), "new-key")
    }

    func testCapturedConfigurationSurvivesSelectionBeforeTaskStarts() async throws {
        let first = expectation(description: "origin request")
        let (store, fixture, _, other) = try makeStore(requests: [first])
        let configuration = try store.captureRequestConfiguration()
        store.selectProfile(other.id)
        let task = Task { try await store.ask(mode: .recap, bookTitle: "Book", author: "", currentChapterTitle: "Chapter", contextExcerpt: "Read text", configuration: configuration) }
        await fulfillment(of: [first], timeout: 2)
        XCTAssertTrue(fixture.requests.first?.url?.path.hasSuffix("chat/completions") == true)
        XCTAssertEqual(fixture.requests.first?.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
        fixture.respond(index: 0, status: 200, json: #"{"choices":[{"message":{"content":"origin result"}}]}"#)
        _ = try await task.value
        XCTAssertEqual(store.activeProfileID, other.id)
    }

    private func makeStore(requests: [XCTestExpectation], stopped: XCTestExpectation? = nil) throws -> (AIReadingCompanionStore, AIControlledFixture, AICompanionProfile, AICompanionProfile) {
        let suite = "test.ai-lifecycle.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let host = UUID().uuidString.lowercased() + ".ai.test"
        let origin = AICompanionProfile(id: UUID().uuidString, name: "origin", baseURL: "https://" + host + "/v1", modelName: "original-model")
        let other = AICompanionProfile(id: UUID().uuidString, name: "other", apiProtocol: .anthropicMessages, baseURL: "https://" + host + "/v1", modelName: "other-model")
        defaults.set(try JSONEncoder().encode([origin, other]), forKey: "ai.companion.profiles.v2")
        defaults.set(origin.id, forKey: "ai.companion.activeProfileID")
        let security = KeychainFixture()
        security.values["ai.companion.profile.\(origin.id).apiKey"] = Data("test-key".utf8)
        let fixture = AIControlledFixture(expectations: requests, stopped: stopped)
        AIControlledProtocol.register(fixture, host: host)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AIControlledProtocol.self]
        let session = URLSession(configuration: config)
        let store = AIReadingCompanionStore(defaults: defaults, session: session, credentials: CredentialVault(operations: security.operations))
        addTeardownBlock { @MainActor in
            session.invalidateAndCancel()
            AIControlledProtocol.remove(host: host)
            defaults.removePersistentDomain(forName: suite)
        }
        return (store, fixture, origin, other)
    }
}

private final class AIControlledFixture: @unchecked Sendable {
    private let lock = NSLock()
    private var protocols: [AIControlledProtocol] = []
    private let expectations: [XCTestExpectation]
    private let stopped: XCTestExpectation?
    init(expectations: [XCTestExpectation], stopped: XCTestExpectation?) { self.expectations = expectations; self.stopped = stopped }
    var requests: [URLRequest] { lock.withLock { protocols.map(\.request) } }
    func start(_ instance: AIControlledProtocol) {
        let expectation = lock.withLock {
            let index = protocols.count
            protocols.append(instance)
            return expectations.indices.contains(index) ? expectations[index] : nil
        }
        expectation?.fulfill()
    }
    func stop() { stopped?.fulfill() }
    func respond(index: Int, status: Int, json: String) {
        guard let instance = lock.withLock({ protocols.indices.contains(index) ? protocols[index] : nil }), let url = instance.request.url else { return }
        instance.client?.urlProtocol(instance, didReceive: HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: [:])!, cacheStoragePolicy: .notAllowed)
        instance.client?.urlProtocol(instance, didLoad: Data(json.utf8))
        instance.client?.urlProtocolDidFinishLoading(instance)
    }
}

private final class AIControlledProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var fixtures: [String: AIControlledFixture] = [:]
    static func register(_ fixture: AIControlledFixture, host: String) { lock.withLock { fixtures[host] = fixture } }
    static func remove(host: String) { _ = lock.withLock { fixtures.removeValue(forKey: host) } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let fixture = Self.lock.withLock({ Self.fixtures[request.url?.host ?? ""] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL)); return
        }
        fixture.start(self)
    }
    override func stopLoading() { Self.lock.withLock { Self.fixtures[request.url?.host ?? ""] }?.stop() }
}
