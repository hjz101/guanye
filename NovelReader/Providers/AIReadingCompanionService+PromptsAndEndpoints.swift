import Foundation

extension AIReadingCompanionStore {
    // MARK: - Endpoint Resolution

    /// Backward-compatible helper for OpenAI Chat Completions URL resolution.
    static func resolveChatCompletionsURL(from rawBaseURL: String) -> URL? {
        resolveEndpointURL(from: rawBaseURL, protocol: .openAIChatCompletions, modelName: "gpt-4o-mini")
    }

    private static func hasAllowedScheme(_ raw: String) -> Bool {
        guard let r = raw.range(of: "://") else { return true }
        let scheme = raw[..<r.lowerBound].lowercased()
        return scheme == "http" || scheme == "https"
    }

    /// Resolves the final request URL cleanly across all 4 supported protocols.
    static func resolveEndpointURL(
        from rawBaseURL: String,
        protocol proto: AICompanionProtocol,
        modelName: String
    ) -> URL? {
        let trimmed = rawBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, Self.hasAllowedScheme(trimmed) else { return nil }
        let clean = trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
        let lower = clean.lowercased()
        let versionedSuffixes = ["/v1", "/v2", "/v3", "/v4", "/openai"]

        switch proto {
        case .openAIChatCompletions:
            if lower.hasSuffix("/chat/completions") { return URL(string: clean) }
            if versionedSuffixes.contains(where: { lower.hasSuffix($0) }) {
                return URL(string: "\(clean)/chat/completions")
            }
            return URL(string: "\(clean)/v1/chat/completions")

        case .openAIResponses:
            if lower.hasSuffix("/responses") { return URL(string: clean) }
            if lower.hasSuffix("/chat/completions") {
                let prefix = String(clean.dropLast("/chat/completions".count))
                return URL(string: "\(prefix)/responses")
            }
            if versionedSuffixes.contains(where: { lower.hasSuffix($0) }) {
                return URL(string: "\(clean)/responses")
            }
            return URL(string: "\(clean)/v1/responses")

        case .anthropicMessages:
            if lower.hasSuffix("/messages") { return URL(string: clean) }
            if lower.hasSuffix("/v1") {
                return URL(string: "\(clean)/messages")
            }
            return URL(string: "\(clean)/v1/messages")

        case .geminiNative:
            if lower.contains(":generatecontent") { return URL(string: clean) }
            let cleanModel = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedModel = cleanModel.isEmpty ? "gemini-2.5-flash" : cleanModel
            let encodedModel = resolvedModel.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? resolvedModel
            if lower.hasSuffix("/v1beta") || lower.hasSuffix("/v1") {
                return URL(string: "\(clean)/models/\(encodedModel):generateContent")
            }
            return URL(string: "\(clean)/v1beta/models/\(encodedModel):generateContent")
        }
    }

    static func resolveModelsListURL(from rawBaseURL: String, protocol proto: AICompanionProtocol) -> URL? {
        let trimmed = rawBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, Self.hasAllowedScheme(trimmed) else { return nil }
        var clean = trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
        for suffix in ["/chat/completions", "/responses", "/messages"] {
            if clean.lowercased().hasSuffix(suffix) {
                clean = String(clean.dropLast(suffix.count))
            }
        }
        let lower = clean.lowercased()
        switch proto {
        case .geminiNative:
            if lower.hasSuffix("/v1beta") || lower.hasSuffix("/v1") {
                return URL(string: "\(clean)/models")
            }
            return URL(string: "\(clean)/v1beta/models")
        case .openAIChatCompletions, .openAIResponses, .anthropicMessages:
            if ["/v1", "/v2", "/v3", "/v4", "/openai"].contains(where: { lower.hasSuffix($0) }) {
                return URL(string: "\(clean)/models")
            }
            return URL(string: "\(clean)/v1/models")
        }
    }

    // MARK: - Prompt Builder & Response Parsers

    /// Builds a spoiler-safe prompt grounded strictly in already-read chapter excerpts.
    static func buildPrompt(
        mode: AICompanionMode,
        bookTitle: String,
        author: String,
        currentChapterTitle: String,
        contextExcerpt: String,
        userQuery: String = "",
        customInstruction: String = "",
        persona: AICompanionPersona = .balanced
    ) -> (system: String, user: String) {
        var system = """
        你是「观页」书房的 AI 伴读助手。请严格仅基于用户提供的已读正文、人物志、阶段摘要与历史回忆回答，绝不可编造或剧透尚未读到的后续剧情。
        \(persona.promptDirective)
        当引用前文情节时，尽量顺手标注对应的章节号（如「第12章」），方便读者点击回看核对。
        """
        let extra = customInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
        if !extra.isEmpty {
            system += "\n用户补充偏好：\(extra)"
        }

        let trimmedQuery = userQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let taskLine: String
        switch mode {
        case .recap:
            if trimmedQuery.isEmpty {
                taskLine = "请根据以下已读章节内容，用 3-5 条精炼要点总结「前情提要」，帮助读者迅速接上剧情脉络。"
            } else {
                taskLine = "请严格在不剧透边界内回答读者关于前情/伏笔的问题：\(trimmedQuery)"
            }
        case .characterLookup:
            if trimmedQuery.isEmpty {
                taskLine = "请根据以下已读章节内容，整理近期登场的核心人物（身份、立场关系、最新动向）。"
            } else {
                taskLine = "请根据以下已读章节内容，重点速查「\(trimmedQuery)」的身份背景、与主角关系及近期相关事件。如片段中未提及请如实说明。"
            }
        case .chapterSummary:
            if trimmedQuery.isEmpty {
                taskLine = "请仅根据本章《\(currentChapterTitle)》已显示的正文片段提炼事件和人物变化，不推断本章后续情节。"
            } else {
                taskLine = "请仅基于本章《\(currentChapterTitle)》已显示的正文回答读者问题：\(trimmedQuery)"
            }
        }

        let user = """
        书名：《\(bookTitle)》（作者：\(author.isEmpty ? "未知" : author)）
        当前阅读位置：\(currentChapterTitle)
        任务：\(taskLine)

        --- 已读正文参考（已截断防剧透） ---
        \(String(contextExcerpt.prefix(12000)))
        """
        return (system, user)
    }

    /// Prompt for a follow-up session: the excerpt lives in the system prompt so it survives
    /// history trimming and stays provider-cacheable, and only questions ride in the messages.
    static func buildSessionPrompt(
        mode: AICompanionMode,
        bookTitle: String,
        author: String,
        currentChapterTitle: String,
        contextExcerpt: String,
        userQuery: String = "",
        customInstruction: String = "",
        persona: AICompanionPersona = .balanced,
        includeFollowUpHints: Bool = true
    ) -> (system: String, firstUser: String) {
        let prompt = buildPrompt(
            mode: mode,
            bookTitle: bookTitle,
            author: author,
            currentChapterTitle: currentChapterTitle,
            contextExcerpt: "",
            userQuery: userQuery,
            customInstruction: customInstruction,
            persona: persona
        )
        let trimmedQuery = userQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        var system = prompt.system
        system += "\n\n书名：《\(bookTitle)》（作者：\(author.isEmpty ? "未知" : author)），当前阅读位置：\(currentChapterTitle)。"
        system += "\n你正在与读者进行多轮伴读对话，所有回答必须严守当前阅读位置的防剧透边界。"
        if includeFollowUpHints {
            system += "\n回答末尾可附 2 条简短的不剧透追问建议，格式固定为单独一段：\n【可继续追问】\n- 问题1\n- 问题2"
        }
        system += "\n\n--- 已读记忆与正文参考（严格防剧透） ---\n\(String(contextExcerpt.prefix(12000)))"

        let firstUser: String
        if !trimmedQuery.isEmpty {
            switch mode {
            case .characterLookup:
                firstUser = trimmedQuery.count <= 24 && !trimmedQuery.contains("请")
                    ? "请速查「\(trimmedQuery)」的身份、关系与最新动向。"
                    : trimmedQuery
            case .recap, .chapterSummary:
                firstUser = trimmedQuery
            }
        } else {
            switch mode {
            case .recap: firstUser = "请总结前情提要。"
            case .characterLookup: firstUser = "请整理近期核心人物。"
            case .chapterSummary: firstUser = "请提炼本章精要。"
            }
        }
        return (system, firstUser)
    }

    /// Compact spoiler-safe prompt for the in-reader inline selection streaming bubble.
    static func buildInlineSelectionPrompt(
        bookTitle: String,
        author: String,
        currentChapterTitle: String,
        selectedExcerpt: String,
        surroundingContext: String,
        actionPrompt: String,
        persona: AICompanionPersona = .balanced,
        customInstruction: String = ""
    ) -> (system: String, user: String) {
        var system = """
        你是「观页」阅读器内的划词伴读助手。严禁剧透当前阅读位置之后的情节。
        \(persona.promptDirective)
        请用简洁自然的中文在 120-260 字内直接回答，不要输出【可继续追问】块。
        """
        let extra = customInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
        if !extra.isEmpty {
            system += "\n用户补充偏好：\(extra)"
        }
        let user = """
        书名：《\(bookTitle)》（作者：\(author.isEmpty ? "未知" : author)）
        当前章节：\(currentChapterTitle)
        选中片段：「\(String(selectedExcerpt.prefix(600)))」
        指令：\(actionPrompt)

        --- 截至当前已读上下文 ---
        \(String(surroundingContext.prefix(6000)))
        """
        return (system, user)
    }

    static func extractResponseText(from data: Data, protocol proto: AICompanionProtocol) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }

        // 1. OpenAI Responses API (`output_text` or `output[].content[].text`)
        if proto == .openAIResponses || json["output"] != nil || json["output_text"] != nil {
            if let direct = json["output_text"] as? String, !direct.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return direct.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let outputs = json["output"] as? [[String: Any]] {
                var parts: [String] = []
                for item in outputs {
                    if let contentArr = item["content"] as? [[String: Any]] {
                        for block in contentArr {
                            if let txt = block["text"] as? String, !txt.isEmpty {
                                parts.append(txt)
                            }
                        }
                    } else if let txt = item["text"] as? String, !txt.isEmpty {
                        parts.append(txt)
                    }
                }
                let joined = parts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                if !joined.isEmpty { return joined }
            }
        }

        // 2. Anthropic Messages API (`content[].text`)
        if proto == .anthropicMessages, let contentArr = json["content"] as? [[String: Any]] {
            let joined = contentArr
                .compactMap { $0["text"] as? String }
                .joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty { return joined }
        }

        // 3. Gemini Native API (`candidates[0].content.parts[].text`)
        if proto == .geminiNative,
           let candidates = json["candidates"] as? [[String: Any]],
           let content = candidates.first?["content"] as? [String: Any],
           let parts = content["parts"] as? [[String: Any]] {
            let joined = parts
                .filter { ($0["thought"] as? Bool) != true }
                .compactMap { $0["text"] as? String }
                .joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty { return joined }
        }

        // 4. OpenAI Chat Completions (`choices[0].message.content` as String or content-block array)
        if let choices = json["choices"] as? [[String: Any]],
           let message = choices.first?["message"] as? [String: Any] {
            if let content = message["content"] as? String {
                let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
            if let blocks = message["content"] as? [[String: Any]] {
                let joined = blocks
                    .compactMap { $0["text"] as? String }
                    .joined(separator: "\n")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !joined.isEmpty { return joined }
            }
        }

        return nil
    }
}
