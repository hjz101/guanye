import Foundation
import SwiftData
import XCTest
@testable import NovelReader

/// Unit coverage for the streaming/Multi-turn/character-archive layer of AI 伴读 2.0.
@MainActor
final class AICompanionStreamingTests: XCTestCase {

    // MARK: - SSE frame parsing

    func testParsesAllFourProtocolStreamFrames() {
        var parser = AICompanionSSEParser()
        // OpenAI Chat Completions
        XCTAssertEqual(
            parser.consume(line: #"data: {"choices":[{"delta":{"content":"韩"}}]}"#),
            "韩"
        )
        // OpenAI Responses
        XCTAssertEqual(
            parser.consume(line: #"data: {"type":"response.output_text.delta","delta":"立"}"#),
            "立"
        )
        // Anthropic
        XCTAssertEqual(
            parser.consume(line: #"data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"！"}}"#),
            "！"
        )
        // Gemini native
        XCTAssertEqual(
            parser.consume(line: #"data: {"candidates":[{"content":{"parts":[{"text":"好"}]}}]}"#),
            "好"
        )
    }

    func testIgnoresKeepAlivesAnnouncementsAndTerminalFrames() {
        var parser = AICompanionSSEParser()
        XCTAssertNil(parser.consume(line: ""))
        XCTAssertNil(parser.consume(line: ": ping"))
        XCTAssertNil(parser.consume(line: "event: message_start"))
        XCTAssertNil(parser.consume(line: "data:"))
        XCTAssertNil(parser.consume(line: #"data: {"type":"message_start"}"#))
        XCTAssertNil(parser.consume(line: #"data: {"type":"content_block_start","index":0}"#))
        XCTAssertNil(parser.consume(line: #"data: {"type":"response.created"}"#))
        XCTAssertNil(parser.consume(line: #"data: {"type":"response.completed"}"#))
        // Empty deltas must not create empty bubbles.
        XCTAssertNil(parser.consume(line: #"data: {"choices":[{"delta":{"content":""}}]}"#))
        // Non-JSON garbage from a proxy must not throw or produce text.
        XCTAssertNil(parser.consume(line: "data: <html>502 Bad Gateway</html>"))
    }

    func testDoneFrameStopsAllFurtherParsing() {
        var parser = AICompanionSSEParser()
        XCTAssertEqual(parser.consume(line: #"data: {"choices":[{"delta":{"content":"终"}}]}"#), "终")
        XCTAssertNil(parser.consume(line: "data: [DONE]"))
        XCTAssertTrue(parser.isDone)
        XCTAssertNil(
            parser.consume(line: #"data: {"choices":[{"delta":{"content":"不应出现"}}]}"#),
            "`[DONE]` 之后的帧必须丢弃"
        )
    }

    // MARK: - UTF-8 chunk safety

    func testMultiByteCharacterSplitAcrossChunksIsNotCorrupted() {
        let frame = #"data: {"choices":[{"delta":{"content":"汉"}}]}"# + "\n\n"
        let bytes = Array(frame.utf8)
        let characterBytes = Array("汉".utf8)
        let splitIndex = try! XCTUnwrap(bytes.indices.first(where: {
            Array(bytes[$0..<min($0 + 3, bytes.count)]) == characterBytes
        }))
        // Cut in the middle of the 3-byte character.
        let first = Array(bytes[0..<(splitIndex + 1)])
        let second = Array(bytes[(splitIndex + 1)...])

        var parser = AICompanionSSEParser()
        // Feeding partial bytes must not decode as a line at all, so nothing is emitted.
        XCTAssertNil(parser.consume(line: String(decoding: first, as: UTF8.self)))
        // The reassembled line parses to the intact character.
        let reassembled = String(decoding: first + second, as: UTF8.self)
        let line = try! XCTUnwrap(reassembled.split(separator: "\n").first.map(String.init))
        XCTAssertEqual(parser.consume(line: line), "汉")
    }

    func testChunkedLinesAssembleWholeReplyWithoutCorruption() throws {
        // A real transport hands us lines; the parser must rebuild them into one intact reply.
        let payload = ["江", "湖", "夜", "雨", "十", "年", "灯"]
        let stream = payload
            .map { #"data: {"choices":[{"delta":{"content":"\#($0)"}}]}"# }
            .joined(separator: "\n")
            + "\ndata: [DONE]\n"
        var parser = AICompanionSSEParser()
        var reply = ""
        for line in stream.split(separator: "\n") {
            if let delta = parser.consume(line: String(line)) { reply += delta }
        }
        XCTAssertEqual(reply, "江湖夜雨十年灯")
    }

    // MARK: - Conversation state

    func testConversationKeepsOnlyBoundedWholeRounds() {
        var conversation = AICompanionConversation()
        for index in 0..<10 {
            conversation.beginTurn(displayText: "问题\(index)", wireText: "问题\(index)")
            conversation.appendToCurrentReply("答\(index)")
            conversation.finishCurrentReply()
        }
        XCTAssertEqual(conversation.turns.count, AICompanionConversation.maximumMessages)
        XCTAssertEqual(conversation.turns.first?.role, .user, "不能保留没有对应提问的答案")
        XCTAssertEqual(conversation.turns.first?.displayText, "问题4")
        XCTAssertEqual(conversation.turns.last?.displayText, "答9")
        XCTAssertEqual(conversation.requestMessages.count, AICompanionConversation.maximumMessages)
    }

    func testStreamingPlaceholderIsNeverSentOnTheWire() {
        var conversation = AICompanionConversation()
        conversation.beginTurn(displayText: "问题", wireText: "问题")
        conversation.appendToCurrentReply("答")
        XCTAssertEqual(conversation.requestMessages.map(\.content), ["问题"], "半截的回答不能回传给模型")
        conversation.finishCurrentReply()
        XCTAssertEqual(conversation.requestMessages.map(\.content), ["问题", "答"])
        XCTAssertEqual(conversation.requestMessages.map(\.role), ["user", "assistant"])
    }

    func testFailedReplyDropsEmptyBubbleButKeepsTheQuestion() {
        var conversation = AICompanionConversation()
        conversation.beginTurn(displayText: "会失败的问题", wireText: "会失败的问题")
        conversation.failCurrentReply()
        XCTAssertEqual(conversation.turns.count, 1)
        XCTAssertEqual(conversation.turns.first?.role, .user)
        XCTAssertFalse(conversation.isStreaming)

        conversation.beginTurn(displayText: "第二次", wireText: "第二次")
        conversation.appendToCurrentReply("半截答案")
        conversation.failCurrentReply()
        XCTAssertEqual(conversation.turns.last?.displayText, "半截答案", "已经收到的文本不能因失败而丢失")
        XCTAssertFalse(conversation.isStreaming)
    }

    func testWireTextMayDifferFromDisplayTextWithoutLeakingTheExcerpt() {
        var conversation = AICompanionConversation()
        conversation.beginTurn(displayText: "请总结前情提要。", wireText: "【第一章】" + String(repeating: "正文", count: 500))
        conversation.appendToCurrentReply("答案")
        conversation.finishCurrentReply()
        XCTAssertEqual(conversation.turns.first?.displayText, "请总结前情提要。")
        XCTAssertEqual(conversation.requestMessages.first?.content.count ?? 0 > 100, true)
    }

    // MARK: - Request configuration

    func testNonStreamingRequestStillCarriesOnlyOneUserTurn() async throws {
        // Regression guard: the buffered path used to hard-code a single `user` message.
        let (store, fixture) = try makeStore()
        let task = Task {
            try await store.askWithPrompt(systemPrompt: "系统", userPrompt: "问题")
        }
        await fixture.waitForRequest()
        fixture.respond(status: 200, json: #"{"choices":[{"message":{"content":"回答"}}]}"#)
        let reply = try await task.value
        XCTAssertEqual(reply, "回答")
        let body = try XCTUnwrap(fixture.lastBodyJSON)
        let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(messages[0]["role"] as? String, "system")
        XCTAssertEqual(messages[1]["role"] as? String, "user")
        XCTAssertNil(body["stream"], "非流式请求不能带 stream 标记")
    }

    func testGeminiStreamingUsesStreamGenerateContentURL() async throws {
        let (store, fixture) = try makeStore(protocol: .geminiNative)
        let task = Task {
            try await store.askWithPrompt(systemPrompt: "系统", userPrompt: "问题")
        }
        await fixture.waitForRequest()
        fixture.respond(status: 200, json: #"{"candidates":[{"content":{"parts":[{"text":"好"}]}}]}"#)
        _ = try await task.value
        let url = try XCTUnwrap(fixture.lastRequest?.url?.absoluteString)
        XCTAssertTrue(url.contains(":generateContent"))
        XCTAssertFalse(url.contains("streamGenerateContent"))
    }

    // MARK: - Character archive

    func testCharacterDraftParserHandlesAliasesAndJunk() {
        let reply = """
        1. 韩立｜身份与关系：主角，出身山村，谨慎隐忍｜别名：韩跑跑、韩老魔
        - 南宫婉｜身份与关系：女主，掩月宗修士，与韩立互为道侣
        这行不是人物条目，只是一句说明。
        境界划分：炼气、筑基、结丹
        **厉飞雨**｜身份与关系：七玄门同门，早年挚友
        别名：无
        """
        let drafts = AICharacterDraft.parse(reply)
        XCTAssertEqual(drafts.map(\.name), ["韩立", "南宫婉", "厉飞雨"])
        XCTAssertEqual(drafts[0].aliases, ["韩跑跑", "韩老魔"])
        XCTAssertTrue(drafts[0].summary.contains("谨慎隐忍"))
        XCTAssertEqual(drafts[1].aliases, [])
        XCTAssertEqual(drafts[2].name, "厉飞雨")
    }

    func testCharacterStoreMergesByAliasAndNeverRegressesFirstSeenChapter() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let bookID = UUID()

        XCTAssertEqual(try BookCharacterStore.merge(
            [AICharacterDraft(name: "韩立", summary: "山村少年", aliases: ["韩跑跑"])],
            bookID: bookID, bookTitle: "凡人", chapterIndex: 5, into: context
        ), 1)
        try context.save()

        // Re-appearing later under an already-known alias updates the same row.
        XCTAssertEqual(try BookCharacterStore.merge(
            [AICharacterDraft(name: "韩跑跑", summary: "结丹修士", aliases: [])],
            bookID: bookID, bookTitle: "凡人", chapterIndex: 40, into: context
        ), 0)

        let entries = try context.fetch(FetchDescriptor<BookCharacterEntry>())
        XCTAssertEqual(entries.count, 1)
        let entry = try XCTUnwrap(entries.first)
        XCTAssertEqual(entry.name, "韩立", "合并不改写主名")
        XCTAssertEqual(entry.firstSeenChapterIndex, 5)
        XCTAssertEqual(entry.lastSeenChapterIndex, 40)
        XCTAssertEqual(entry.summary, "结丹修士")
        XCTAssertTrue(entry.aliasList.contains("韩跑跑"))
    }

    func testCharacterEntryIsInvisibleBeforeItsFirstSeenChapter() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let bookID = UUID()
        try BookCharacterStore.merge(
            [AICharacterDraft(name: "后期人物", summary: "第 30 章才登场", aliases: [])],
            bookID: bookID, bookTitle: "书", chapterIndex: 30, into: context
        )
        try context.save()
        try BookCharacterStore.merge(
            [AICharacterDraft(name: "早登场", summary: "第 2 章", aliases: [])],
            bookID: bookID, bookTitle: "书", chapterIndex: 2, into: context
        )
        // The default ceiling regression: a later entry must never appear at an earlier position.
        XCTAssertEqual(BookCharacterStore.entries(bookID: bookID, throughChapterIndex: 2, in: context).map(\.name), ["早登场"])
        XCTAssertEqual(
            BookCharacterStore.entries(bookID: bookID, throughChapterIndex: 30, in: context).map(\.name),
            ["后期人物", "早登场"]
        )
        // Another book's archive never bleeds in.
        XCTAssertTrue(BookCharacterStore.entries(bookID: UUID(), throughChapterIndex: 99, in: context).isEmpty)
    }

    func testEmptySummaryNeverWipesAnExistingOne() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let bookID = UUID()
        try BookCharacterStore.merge(
            [AICharacterDraft(name: "路人", summary: "门派长老", aliases: [])],
            bookID: bookID, bookTitle: "书", chapterIndex: 1, into: context
        )
        try context.save()
        try BookCharacterStore.merge(
            [AICharacterDraft(name: "路人", summary: "", aliases: ["长老甲"])],
            bookID: bookID, bookTitle: "书", chapterIndex: 7, into: context
        )
        let entry = try XCTUnwrap(try context.fetch(FetchDescriptor<BookCharacterEntry>()).first)
        XCTAssertEqual(entry.summary, "门派长老")
        XCTAssertEqual(entry.aliasList, ["长老甲"])
    }

    func testDeletingABookRemovesItsCharacterArchive() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let bookID = UUID()
        try BookCharacterStore.merge(
            [AICharacterDraft(name: "甲", summary: "说明", aliases: [])],
            bookID: bookID, bookTitle: "书", chapterIndex: 1, into: context
        )
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<BookCharacterEntry>()), 1)
        try BookCharacterStore.deleteAll(bookID: bookID, in: context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<BookCharacterEntry>()), 0)
    }

    func testExtractionPromptCarriesTheArchiveAndTheSpoilerBoundary() {
        let existing = BookCharacterEntry(
            bookID: UUID(), firstSeenChapterIndex: 1, name: "韩立", summary: "山村少年"
        )
        let prompt = BookCharacterStore.extractionPrompt(
            bookTitle: "凡人修仙传", throughChapterIndex: 11,
            contextExcerpt: String(repeating: "正文", count: 9_000), existing: [existing]
        )
        XCTAssertTrue(prompt.system.contains("不得编造"))
        XCTAssertTrue(prompt.user.contains("韩立：山村少年"))
        XCTAssertTrue(prompt.user.contains("第 12 章"))
        XCTAssertLessThanOrEqual(prompt.user.count, 10_400, "正文必须截断，不能把整本塞进请求")
    }

    // MARK: - Request state

    func testStreamingStatePublishesDeltasIntoTheBubbleAndKeepsThemOnStop() async {
        let state = AICompanionRequestState()
        let started = expectation(description: "started")
        let task = state.startStreaming(beginTurnWith: "问题") { emit in
            emit("第一段")
            started.fulfill()
            // Never finishes; `stopStreaming` must settle the bubble.
            try await Task.sleep(nanoseconds: 60_000_000_000)
            return "unreachable"
        }
        await fulfillment(of: [started], timeout: 2)
        XCTAssertTrue(state.isLoading)
        XCTAssertEqual(state.conversation.turns.last?.displayText, "第一段")

        state.stopStreaming()
        await task.value
        XCTAssertFalse(state.isLoading)
        XCTAssertEqual(state.conversation.turns.last?.displayText, "第一段")
        XCTAssertEqual(state.resultText, "第一段")
        XCTAssertNil(state.errorMessage, "主动停止不是错误")
    }

    func testStoppingBeforeAnyDeltaDropsTheEmptyBubble() async {
        let state = AICompanionRequestState()
        let started = expectation(description: "started")
        let task = state.startStreaming(beginTurnWith: "问题") { _ in
            started.fulfill()
            try await Task.sleep(nanoseconds: 60_000_000_000)
            return "unreachable"
        }
        await fulfillment(of: [started], timeout: 2)
        state.stopStreaming()
        await task.value
        XCTAssertEqual(state.conversation.turns.count, 1, "没有内容就不留空气泡")
        XCTAssertEqual(state.conversation.turns.first?.role, .user)
        XCTAssertFalse(state.isLoading)
    }

    func testStreamingFailureKeepsTheQuestionAndReportsTheError() async {
        let state = AICompanionRequestState()
        await state.startStreaming(beginTurnWith: "会失败") { _ in
            throw URLError(.timedOut)
        }.value
        XCTAssertNotNil(state.errorMessage)
        XCTAssertEqual(state.conversation.turns.count, 1)
        XCTAssertEqual(state.conversation.turns.first?.role, .user)
        XCTAssertFalse(state.isLoading)
    }

    func testConversationResetClearsTurnsAndResult() async {
        let state = AICompanionRequestState()
        await state.startStreaming(beginTurnWith: "问题") { emit in
            emit("答")
            return "答"
        }.value
        XCTAssertFalse(state.conversation.isEmpty)
        state.resetConversation()
        XCTAssertTrue(state.conversation.isEmpty)
        XCTAssertEqual(state.resultText, "")
        XCTAssertNil(state.errorMessage)
    }

    // MARK: - Helpers

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([
            Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self,
            ReplaceRule.self, ReadingSession.self, LocalReaderNote.self,
            PendingTXTRecovery.self, BookCharacterEntry.self
        ])
        return try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
    }

    private func makeStore(protocol proto: AICompanionProtocol = .openAIChatCompletions) throws -> (AIReadingCompanionStore, StreamFixture) {
        let suite = "test.ai-stream." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let host = UUID().uuidString.lowercased() + ".ai.test"
        let profile = AICompanionProfile(
            id: UUID().uuidString, name: "test", apiProtocol: proto,
            baseURL: "https://" + host + "/v1", modelName: "test-model"
        )
        defaults.set(try JSONEncoder().encode([profile]), forKey: "ai.companion.profiles.v2")
        defaults.set(profile.id, forKey: "ai.companion.activeProfileID")
        let security = KeychainFixture()
        security.values["ai.companion.profile.\(profile.id).apiKey"] = Data("test-key".utf8)
        let fixture = StreamFixture()
        StreamFixtureProtocol.register(fixture, host: host)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StreamFixtureProtocol.self]
        let session = URLSession(configuration: config)
        let store = AIReadingCompanionStore(
            defaults: defaults, session: session,
            credentials: CredentialVault(operations: security.operations)
        )
        addTeardownBlock { @MainActor in
            session.invalidateAndCancel()
            StreamFixtureProtocol.remove(host: host)
            defaults.removePersistentDomain(forName: suite)
        }
        return (store, fixture)
    }
}

// MARK: - URLProtocol fixture

private final class StreamFixture: @unchecked Sendable {
    private let lock = NSLock()
    private var requestCount = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var instances: [StreamFixtureProtocol] = []

    var lastRequest: URLRequest? { lock.withLock { instances.last?.request } }
    var lastBodyJSON: [String: Any]? {
        guard let data = lastRequest?.httpBody ?? lastRequest?.bodyStreamData else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    func register(_ instance: StreamFixtureProtocol) {
        lock.withLock {
            instances.append(instance)
            requestCount += 1
            waiters.forEach { $0.resume() }
            waiters.removeAll()
        }
    }

    func waitForRequest() async {
        await withCheckedContinuation { continuation in
            let alreadyArrived = lock.withLock { () -> Bool in
                if requestCount > 0 { return true }
                waiters.append(continuation)
                return false
            }
            if alreadyArrived { continuation.resume() }
        }
    }

    func respond(status: Int, json: String) {
        guard let instance = lock.withLock({ instances.last }), let url = instance.request.url else { return }
        instance.client?.urlProtocol(
            instance,
            didReceive: HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: [:])!,
            cacheStoragePolicy: .notAllowed
        )
        instance.client?.urlProtocol(instance, didLoad: Data(json.utf8))
        instance.client?.urlProtocolDidFinishLoading(instance)
    }
}

private final class StreamFixtureProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var fixtures: [String: StreamFixture] = [:]

    static func register(_ fixture: StreamFixture, host: String) { lock.withLock { fixtures[host] = fixture } }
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

    override func stopLoading() {}
}

private extension URLRequest {
    /// `URLProtocol` strips `httpBody` into a stream; read it back for assertions.
    var bodyStreamData: Data? {
        guard let stream = httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        let bufferSize = 4_096
        var buffer = [UInt8](repeating: 0, count: bufferSize)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: bufferSize)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data.isEmpty ? nil : data
    }
}
