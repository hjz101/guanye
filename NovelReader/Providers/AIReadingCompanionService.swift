import Foundation
import Observation

enum AICompanionMode: String, CaseIterable, Identifiable, Sendable {
    case recap = "前情提要"
    case characterLookup = "人物速查"
    case chapterSummary = "本章精要"

    var id: String { rawValue }

    var systemIcon: String {
        switch self {
        case .recap: return "clock.arrow.circlepath"
        case .characterLookup: return "person.2.fill"
        case .chapterSummary: return "sparkles"
        }
    }

    var subtitle: String {
        switch self {
        case .recap: return "基于最近已读章节梳理主线脉络，严防剧透"
        case .characterLookup: return "根据已读内容速查人物身份、阵营与近期动向"
        case .chapterSummary: return "提炼当前章节核心冲突、关键信息与伏笔"
        }
    }
}

/// Persisted OpenAI-compatible AI Reading Companion config & chat completions client.
@Observable
@MainActor
final class AIReadingCompanionStore {
    static let shared = AIReadingCompanionStore()

    private enum Keys {
        static let baseURL = "ai.companion.baseURL"
        static let model = "ai.companion.model"
        static let apiKeyAccount = "ai.companion.apiKey"
    }

    private let defaults: UserDefaults

    var baseURL: String {
        didSet { defaults.set(baseURL, forKey: Keys.baseURL) }
    }
    var modelName: String {
        didSet { defaults.set(modelName, forKey: Keys.model) }
    }
    var apiKey: String {
        didSet { KeychainHelper.save(apiKey, account: Keys.apiKeyAccount) }
    }

    var isConfigured: Bool {
        !baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.baseURL = defaults.string(forKey: Keys.baseURL) ?? "https://api.openai.com/v1"
        self.modelName = defaults.string(forKey: Keys.model) ?? "gpt-4o-mini"
        self.apiKey = KeychainHelper.read(account: Keys.apiKeyAccount)
    }

    /// Resolves `/chat/completions` URL cleanly regardless of whether the user entered `/v1`, root host, or full endpoint.
    static func resolveChatCompletionsURL(from rawBaseURL: String) -> URL? {
        let trimmed = rawBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let clean = trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
        if clean.hasSuffix("/chat/completions") {
            return URL(string: clean)
        }
        if clean.hasSuffix("/v1") {
            return URL(string: "\(clean)/chat/completions")
        }
        return URL(string: "\(clean)/v1/chat/completions")
    }

    /// Builds a spoiler-safe prompt grounded strictly in already-read chapter excerpts.
    static func buildPrompt(
        mode: AICompanionMode,
        bookTitle: String,
        author: String,
        currentChapterTitle: String,
        contextExcerpt: String,
        userQuery: String = ""
    ) -> (system: String, user: String) {
        let system = """
        你是「观页」书房的 AI 伴读助手。请严格仅基于用户提供的已读正文片段回答，绝不可编造或剧透尚未读到的后续剧情。回答请使用简洁清晰的中文条目，直击重点。
        """

        let trimmedQuery = userQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let taskLine: String
        switch mode {
        case .recap:
            taskLine = "请根据以下已读章节内容，用 3-5 条精炼要点总结「前情提要」，帮助读者迅速接上剧情脉络。"
        case .characterLookup:
            if trimmedQuery.isEmpty {
                taskLine = "请根据以下已读章节内容，整理近期登场的核心人物（身份、立场关系、最新动向）。"
            } else {
                taskLine = "请根据以下已读章节内容，重点速查「\(trimmedQuery)」的身份背景、与主角关系及近期相关事件。如片段中未提及请如实说明。"
            }
        case .chapterSummary:
            taskLine = "请提炼当前章节《\(currentChapterTitle)》的核心事件、人物变化与值得留意的伏笔。"
        }

        let user = """
        书名：《\(bookTitle)》（作者：\(author.isEmpty ? "未知" : author)）
        当前阅读位置：\(currentChapterTitle)
        任务：\(taskLine)

        --- 已读正文参考（已截断防剧透） ---
        \(String(contextExcerpt.prefix(10000)))
        """
        return (system, user)
    }

    func ask(
        mode: AICompanionMode,
        bookTitle: String,
        author: String,
        currentChapterTitle: String,
        contextExcerpt: String,
        userQuery: String = ""
    ) async throws -> String {
        guard let url = Self.resolveChatCompletionsURL(from: baseURL) else {
            throw NSError(domain: "AICompanion", code: 1, userInfo: [NSLocalizedDescriptionKey: "请先配置有效的 OpenAI 兼容接口地址"])
        }
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            throw NSError(domain: "AICompanion", code: 2, userInfo: [NSLocalizedDescriptionKey: "请先填写 API Key"])
        }

        let prompt = Self.buildPrompt(
            mode: mode,
            bookTitle: bookTitle,
            author: author,
            currentChapterTitle: currentChapterTitle,
            contextExcerpt: contextExcerpt,
            userQuery: userQuery
        )

        let body: [String: Any] = [
            "model": modelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "gpt-4o-mini" : modelName,
            "temperature": 0.4,
            "messages": [
                ["role": "system", "content": prompt.system],
                ["role": "user", "content": prompt.user]
            ]
        ]

        var request = URLRequest(url: url, timeoutInterval: 45)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let errText = String(data: data.prefix(300), encoding: .utf8) ?? ""
            throw NSError(domain: "AICompanion", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "接口返回 HTTP \(http.statusCode)：\(errText)"])
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw NSError(domain: "AICompanion", code: 3, userInfo: [NSLocalizedDescriptionKey: "无法解析 AI 返回内容"])
        }
        return content.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
