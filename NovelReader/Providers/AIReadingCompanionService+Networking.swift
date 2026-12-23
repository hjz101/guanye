import Foundation

extension AIReadingCompanionStore {
    // MARK: - Network Execution

    func ask(
        mode: AICompanionMode,
        bookTitle: String,
        author: String,
        currentChapterTitle: String,
        contextExcerpt: String,
        userQuery: String = "",
        configuration: AICompanionRequestConfiguration? = nil
    ) async throws -> String {
        let configuration = try configuration ?? captureRequestConfiguration()
        let prompt = Self.buildPrompt(
            mode: mode,
            bookTitle: bookTitle,
            author: author,
            currentChapterTitle: currentChapterTitle,
            contextExcerpt: contextExcerpt,
            userQuery: userQuery,
            customInstruction: configuration.customInstruction
        )
        return try await sendRequest(systemPrompt: prompt.system, userPrompt: prompt.user, maxTokens: nil, configuration: configuration)
    }

    /// Buffered call with a caller-supplied prompt (used for structured extraction tasks).
    func askWithPrompt(
        systemPrompt: String,
        userPrompt: String,
        maxTokens: Int = 1_200,
        tier: AICompanionModelTier = .strong,
        configuration: AICompanionRequestConfiguration? = nil,
        usageContext: AICompanionUsageContext? = nil
    ) async throws -> String {
        let resolvedConfig = try configuration ?? captureRequestConfiguration(tier: tier)
        return try await sendMessages(
            systemPrompt: systemPrompt,
            messages: [(role: "user", content: userPrompt)],
            maxTokens: maxTokens,
            configuration: resolvedConfig,
            usageContext: usageContext
        )
    }

    /// Streams one follow-up question on top of the existing conversation.
    func continueSession(
        systemPrompt: String,
        conversation: AICompanionConversation,
        question: String,
        configuration: AICompanionRequestConfiguration? = nil,
        usageContext: AICompanionUsageContext? = nil,
        onDelta: @escaping @MainActor (String) -> Void,
        onThinking: (@MainActor (String) -> Void)? = nil
    ) async throws -> String {
        var messages = conversation.requestMessages
        messages.append((role: "user", content: question))
        return try await streamMessages(
            systemPrompt: systemPrompt,
            messages: messages,
            configuration: configuration,
            usageContext: usageContext,
            onDelta: onDelta,
            onThinking: onThinking
        )
    }

    func testConnection() async throws -> String {
        try await sendRequest(
            systemPrompt: "你是连接测试助手。",
            userPrompt: "请简短回复：连接正常",
            maxTokens: 32
        )
    }

    func fetchAvailableModels(forceRefresh: Bool = false) async throws -> [String] {
        try Task.checkCancellation()
        let profile = activeProfile
        if let error = credentialState(for: profile.id).readFailure { throw error }
        let key = apiKey(for: profile.id).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            throw NSError(domain: "AICompanion", code: 2, userInfo: [NSLocalizedDescriptionKey: "请先填写 API Key"])
        }
        guard let url = Self.resolveModelsListURL(from: profile.baseURL, protocol: profile.apiProtocol) else {
            throw NSError(domain: "AICompanion", code: 1, userInfo: [NSLocalizedDescriptionKey: "请先配置有效的接口地址"])
        }
        let cacheKey = "\(profile.apiProtocol.rawValue)|\(url.absoluteString)|\(key.hashValue)"
        if !forceRefresh, session === URLSession.shared,
           let cached = AICompanionModelsCache.shared.models(for: cacheKey) {
            return cached
        }

        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "GET"
        switch profile.apiProtocol {
        case .anthropicMessages:
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        case .geminiNative:
            request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        case .openAIChatCompletions, .openAIResponses:
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }

        try Task.checkCancellation()
        let (data, response) = try await session.data(for: request, delegate: SameOriginAuthRedirectDelegate())
        try Task.checkCancellation()
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw AICompanionHTTPError(statusCode: http.statusCode, data: data, apiKey: key, operation: "获取模型列表失败")
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "AICompanion", code: 4, userInfo: [NSLocalizedDescriptionKey: "模型列表返回格式无法解析"])
        }

        var names: [String] = []
        if let arr = json["data"] as? [[String: Any]] {
            names = arr.compactMap { $0["id"] as? String }
        } else if let arr = json["models"] as? [[String: Any]] {
            names = arr.compactMap { item in
                guard let raw = item["name"] as? String else { return nil }
                return raw.hasPrefix("models/") ? String(raw.dropFirst("models/".count)) : raw
            }
        }
        let sorted = Array(Set(names.filter { !$0.isEmpty })).sorted()
        guard !sorted.isEmpty else {
            throw NSError(domain: "AICompanion", code: 5, userInfo: [NSLocalizedDescriptionKey: "接口未返回可用模型列表，请手动填写模型名"])
        }
        if session === URLSession.shared {
            AICompanionModelsCache.shared.store(sorted, for: cacheKey)
        }
        return sorted
    }

    func captureRequestConfiguration(tier: AICompanionModelTier = .strong) throws -> AICompanionRequestConfiguration {
        let profile = (tier == .fast) ? resolvedFastProfile : activeProfile
        if let error = credentialState(for: profile.id).readFailure { throw error }
        let key = apiKey(for: profile.id).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            throw NSError(domain: "AICompanion", code: 2, userInfo: [NSLocalizedDescriptionKey: "请先填写 API Key"])
        }
        return AICompanionRequestConfiguration(
            profile: profile,
            apiKey: key,
            customInstruction: customInstruction,
            persona: persona,
            customPersonaDirective: activeCustomPersona?.directive
        )
    }

    private func sendRequest(
        systemPrompt: String,
        userPrompt: String,
        maxTokens: Int?,
        configuration: AICompanionRequestConfiguration? = nil,
        usageContext: AICompanionUsageContext? = nil
    ) async throws -> String {
        try await sendMessages(
            systemPrompt: systemPrompt,
            messages: [(role: "user", content: userPrompt)],
            maxTokens: maxTokens,
            configuration: configuration,
            usageContext: usageContext
        )
    }

    /// Multi-turn non-streaming request. `messages` is the full conversation in wire order.
    private func sendMessages(
        systemPrompt: String,
        messages: [(role: String, content: String)],
        maxTokens: Int?,
        configuration: AICompanionRequestConfiguration? = nil,
        usageContext: AICompanionUsageContext? = nil
    ) async throws -> String {
        try Task.checkCancellation()
        let configuration = try configuration ?? captureRequestConfiguration()
        let profile = configuration.profile
        let key = configuration.apiKey
        do {
            let result = try await performSingleProtocolRequestWithUsage(
                profile: profile,
                proto: profile.apiProtocol,
                apiKey: key,
                systemPrompt: systemPrompt,
                messages: messages,
                maxTokens: maxTokens
            )
            try Task.checkCancellation()
            recordUsageIfLive(
                profile: profile,
                systemPrompt: systemPrompt,
                messages: messages,
                outputText: result.text,
                exactUsage: result.usage,
                usageContext: usageContext
            )
            return result.text
        } catch let err as AICompanionHTTPError {
            try Task.checkCancellation()
            // Auto-fallback to OpenAI Responses API when a relay disables `/v1/chat/completions`
            if profile.apiProtocol == .openAIChatCompletions,
               err.kind == .requiresResponses {
                let result = try await performSingleProtocolRequestWithUsage(
                    profile: profile,
                    proto: .openAIResponses,
                    apiKey: key,
                    systemPrompt: systemPrompt,
                    messages: messages,
                    maxTokens: maxTokens
                )
                // Automatically switch this profile's protocol to `.openAIResponses` so subsequent calls succeed directly!
                try Task.checkCancellation()
                promoteToResponsesProtocol(profile: profile, apiKey: key)
                recordUsageIfLive(
                    profile: profile,
                    systemPrompt: systemPrompt,
                    messages: messages,
                    outputText: result.text,
                    exactUsage: result.usage,
                    usageContext: usageContext
                )
                return result.text
            }
            throw err
        }
    }

    private func recordUsageIfLive(
        profile: AICompanionProfile,
        systemPrompt: String,
        messages: [(role: String, content: String)],
        outputText: String,
        exactUsage: (input: Int, output: Int)?,
        usageContext: AICompanionUsageContext?
    ) {
        guard session === URLSession.shared else { return }
        let inputTokens: Int
        let outputTokens: Int
        let isEstimated: Bool
        if let exactUsage {
            inputTokens = exactUsage.input
            outputTokens = exactUsage.output
            isEstimated = false
        } else {
            let inputRaw = systemPrompt + "\n" + messages.map(\.content).joined(separator: "\n")
            inputTokens = AICompanionTokenEstimator.estimate(text: inputRaw)
            outputTokens = AICompanionTokenEstimator.estimate(text: outputText)
            isEstimated = true
        }
        AICompanionUsageStore.shared.record(
            bookID: usageContext?.bookID,
            bookTitle: usageContext?.bookTitle ?? "",
            profileName: profile.name,
            modelName: profile.modelName.isEmpty ? "gpt-4o-mini" : profile.modelName,
            taskTag: usageContext?.taskTag ?? "伴读请求",
            inputTokens: inputTokens,
            outputTokens: outputTokens,
            isEstimated: isEstimated
        )
    }

    /// Records that a relay only serves the Responses API, but never for a request whose profile moved on.
    private func promoteToResponsesProtocol(profile: AICompanionProfile, apiKey key: String) {
        guard let index = profiles.firstIndex(where: { $0 == profile }),
              credentialState(for: profile.id).readFailure == nil,
              apiKey(for: profile.id).trimmingCharacters(in: .whitespacesAndNewlines) == key else { return }
        profiles[index].apiProtocol = .openAIResponses
        persistProfiles()
    }

    /// Builds the protocol-specific request for one protocol. Shared by the buffered and streaming paths.
    private static func makeRequest(
        profile: AICompanionProfile,
        proto: AICompanionProtocol,
        apiKey: String,
        systemPrompt: String,
        messages: [(role: String, content: String)],
        maxTokens: Int?,
        streaming: Bool,
        timeout: TimeInterval
    ) throws -> URLRequest {
        let resolvedModel = profile.modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = resolvedModel.isEmpty ? "gpt-4o-mini" : resolvedModel

        guard let base = resolveEndpointURL(from: profile.baseURL, protocol: proto, modelName: model) else {
            throw NSError(domain: "AICompanion", code: 1, userInfo: [NSLocalizedDescriptionKey: "请先配置有效的 AI 接口地址"])
        }
        // Gemini streams from a sibling method; the other three flip a `stream` flag on the same URL.
        let url: URL = {
            guard streaming, proto == .geminiNative,
                  var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return base }
            components.path = components.path.replacingOccurrences(
                of: ":generateContent", with: ":streamGenerateContent", options: .caseInsensitive
            )
            var items = components.queryItems ?? []
            if !items.contains(where: { $0.name == "alt" }) { items.append(URLQueryItem(name: "alt", value: "sse")) }
            components.queryItems = items
            return components.url ?? base
        }()

        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if streaming {
            request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        }

        let wire: [[String: Any]] = messages.map { ["role": $0.role, "content": $0.content] }
        let body: [String: Any]
        switch proto {
        case .openAIChatCompletions:
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            var payload: [String: Any] = [
                "model": model,
                "temperature": 0.4,
                "messages": [["role": "system", "content": systemPrompt]] + wire
            ]
            if let maxTokens { payload["max_tokens"] = maxTokens }
            if streaming { payload["stream"] = true }
            body = payload

        case .openAIResponses:
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            var payload: [String: Any] = [
                "model": model,
                "instructions": systemPrompt,
                "input": wire
            ]
            if let maxTokens { payload["max_output_tokens"] = maxTokens }
            if streaming { payload["stream"] = true }
            body = payload

        case .anthropicMessages:
            request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            var payload: [String: Any] = [
                "model": model,
                "max_tokens": maxTokens ?? 1024,
                "system": systemPrompt,
                "messages": wire
            ]
            if streaming { payload["stream"] = true }
            body = payload

        case .geminiNative:
            request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
            var genConfig: [String: Any] = ["temperature": 0.4]
            if let maxTokens { genConfig["maxOutputTokens"] = maxTokens }
            body = [
                "systemInstruction": ["parts": [["text": systemPrompt]]],
                "contents": messages.map { message in
                    ["role": message.role == "assistant" ? "model" : "user", "parts": [["text": message.content]]]
                },
                "generationConfig": genConfig
            ]
        }

        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private func performSingleProtocolRequestWithUsage(
        profile: AICompanionProfile,
        proto: AICompanionProtocol,
        apiKey: String,
        systemPrompt: String,
        messages: [(role: String, content: String)],
        maxTokens: Int?
    ) async throws -> (text: String, usage: (input: Int, output: Int)?) {
        let request = try Self.makeRequest(
            profile: profile, proto: proto, apiKey: apiKey,
            systemPrompt: systemPrompt, messages: messages, maxTokens: maxTokens,
            streaming: false, timeout: 45
        )

        try Task.checkCancellation()
        let (data, response) = try await session.data(for: request, delegate: SameOriginAuthRedirectDelegate())
        try Task.checkCancellation()
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw AICompanionHTTPError(statusCode: http.statusCode, data: data, apiKey: apiKey, operation: "接口返回错误")
        }

        guard let text = Self.extractResponseText(from: data, protocol: proto), !text.isEmpty else {
            throw NSError(domain: "AICompanion", code: 3, userInfo: [NSLocalizedDescriptionKey: "无法解析 AI 返回内容（请确认接口协议与模型名匹配）"])
        }
        let usage = AICompanionTokenEstimator.extractAPIUsage(from: data)
        return (text, usage)
    }

    // MARK: - Streaming

    /// Streams a multi-turn reply, invoking `onDelta` with each newly received fragment.
    ///
    /// Falls back to a buffered request when the relay ignores `stream: true` and answers with a plain
    /// JSON body, so a non-streaming relay still works behind the same call.
    func streamMessages(
        systemPrompt: String,
        messages: [(role: String, content: String)],
        maxTokens: Int? = nil,
        configuration: AICompanionRequestConfiguration? = nil,
        usageContext: AICompanionUsageContext? = nil,
        onDelta: @MainActor (String) -> Void,
        onThinking: (@MainActor (String) -> Void)? = nil
    ) async throws -> String {
        try Task.checkCancellation()
        let configuration = try configuration ?? captureRequestConfiguration()
        let profile = configuration.profile
        let key = configuration.apiKey

        do {
            do {
                let text = try await performStreamingRequest(
                    profile: profile,
                    proto: profile.apiProtocol,
                    apiKey: key,
                    systemPrompt: systemPrompt,
                    messages: messages,
                    maxTokens: maxTokens,
                    onDelta: onDelta,
                    onThinking: onThinking
                )
                recordUsageIfLive(
                    profile: profile,
                    systemPrompt: systemPrompt,
                    messages: messages,
                    outputText: text,
                    exactUsage: nil,
                    usageContext: usageContext
                )
                return text
            } catch AICompanionStreamError.emptyStream {
                // A relay that rejected `stream: true` answers with an ordinary JSON body; read it buffered.
            }
        } catch let err as AICompanionHTTPError {
            try Task.checkCancellation()
            guard profile.apiProtocol == .openAIChatCompletions, err.kind == .requiresResponses else { throw err }
            let text = try await performStreamingRequest(
                profile: profile,
                proto: .openAIResponses,
                apiKey: key,
                systemPrompt: systemPrompt,
                messages: messages,
                maxTokens: maxTokens,
                onDelta: onDelta,
                onThinking: onThinking
            )
            try Task.checkCancellation()
            promoteToResponsesProtocol(profile: profile, apiKey: key)
            recordUsageIfLive(
                profile: profile,
                systemPrompt: systemPrompt,
                messages: messages,
                outputText: text,
                exactUsage: nil,
                usageContext: usageContext
            )
            return text
        }

        try Task.checkCancellation()
        let buffered = try await performSingleProtocolRequestWithUsage(
            profile: profile,
            proto: profile.apiProtocol,
            apiKey: key,
            systemPrompt: systemPrompt,
            messages: messages,
            maxTokens: maxTokens
        )
        let rawText = buffered.text
        try Task.checkCancellation()
        recordUsageIfLive(
            profile: profile,
            systemPrompt: systemPrompt,
            messages: messages,
            outputText: rawText,
            exactUsage: buffered.usage,
            usageContext: usageContext
        )
        if let onThinking {
            var splitter = AICompanionInlineThinkSplitter()
            let first = splitter.push(rawText)
            let tail = splitter.finish()
            let thinking = first.thinking + tail.thinking
            let content = first.content + tail.content
            if !thinking.isEmpty { onThinking(thinking) }
            let visible = content.isEmpty ? rawText : content
            onDelta(visible)
            return visible
        }
        onDelta(rawText)
        return rawText
    }

    private func performStreamingRequest(
        profile: AICompanionProfile,
        proto: AICompanionProtocol,
        apiKey: String,
        systemPrompt: String,
        messages: [(role: String, content: String)],
        maxTokens: Int?,
        onDelta: @MainActor (String) -> Void,
        onThinking: (@MainActor (String) -> Void)?
    ) async throws -> String {
        // Response headers are not known until the stream opens, so allow a slow first byte.
        let request = try Self.makeRequest(
            profile: profile, proto: proto, apiKey: apiKey,
            systemPrompt: systemPrompt, messages: messages, maxTokens: maxTokens,
            streaming: true, timeout: 90
        )

        try Task.checkCancellation()
        let (bytes, response) = try await session.bytes(for: request, delegate: SameOriginAuthRedirectDelegate())
        try Task.checkCancellation()

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            var body = Data()
            // Read a bounded prefix so the error body can be sanitized and shown.
            for try await byte in bytes {
                body.append(byte)
                if body.count >= 8_192 { break }
            }
            throw AICompanionHTTPError(statusCode: http.statusCode, data: body, apiKey: apiKey, operation: "接口返回错误")
        }

        var parser = AICompanionSSEParser()
        var thinkSplitter = AICompanionInlineThinkSplitter()
        var reply = ""
        var pendingDelta = ""
        var pendingThinking = ""
        let clock = ContinuousClock()
        var lastEmit: ContinuousClock.Instant? = nil
        // Coalesce only on the real transport. Injected/mock sessions keep one delta per SSE
        // frame, which is the documented streamMessages contract exercised by transport tests.
        let coalesceInterval: Duration = session === URLSession.shared ? .milliseconds(33) : .zero

        func flushIfDue(force: Bool = false) {
            let now = clock.now
            guard force || lastEmit == nil || (now - lastEmit!) >= coalesceInterval else { return }
            if !pendingThinking.isEmpty {
                onThinking?(pendingThinking)
                pendingThinking.removeAll(keepingCapacity: true)
            }
            if !pendingDelta.isEmpty {
                onDelta(pendingDelta)
                pendingDelta.removeAll(keepingCapacity: true)
            }
            lastEmit = now
        }

        for try await line in bytes.lines {
            try Task.checkCancellation()
            if let event = parser.consumeEvent(line: line) {
                if !event.thinking.isEmpty {
                    pendingThinking += event.thinking
                }
                if !event.content.isEmpty {
                    if onThinking != nil {
                        let split = thinkSplitter.push(event.content)
                        if !split.thinking.isEmpty { pendingThinking += split.thinking }
                        if !split.content.isEmpty {
                            reply += split.content
                            pendingDelta += split.content
                        }
                    } else {
                        reply += event.content
                        pendingDelta += event.content
                    }
                }
                flushIfDue()
            }
            if parser.isDone { break }
        }
        if onThinking != nil {
            let tail = thinkSplitter.finish()
            if !tail.thinking.isEmpty { pendingThinking += tail.thinking }
            if !tail.content.isEmpty {
                reply += tail.content
                pendingDelta += tail.content
            }
        }
        flushIfDue(force: true)

        guard !reply.isEmpty else { throw AICompanionStreamError.emptyStream }
        return reply
    }
}

@MainActor
private final class AICompanionModelsCache {
    static let shared = AICompanionModelsCache()
    private let ttl: TimeInterval = 300
    private var storage: [String: (models: [String], expiresAt: Date)] = [:]

    func models(for key: String) -> [String]? {
        guard let entry = storage[key] else { return nil }
        if entry.expiresAt <= Date() {
            storage.removeValue(forKey: key)
            return nil
        }
        return entry.models
    }

    func store(_ models: [String], for key: String) {
        storage[key] = (models, Date().addingTimeInterval(ttl))
    }
}
