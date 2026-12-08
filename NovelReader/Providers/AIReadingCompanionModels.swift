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
        case .chapterSummary: return "仅总结本章已显示的正文，不引用后续内容"
        }
    }
}

enum AICompanionProtocol: String, CaseIterable, Identifiable, Codable, Sendable {
    case openAIChatCompletions = "openai_chat"
    case openAIResponses = "openai_responses"
    case anthropicMessages = "anthropic_messages"
    case geminiNative = "gemini_native"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .openAIChatCompletions: return "OpenAI Chat"
        case .openAIResponses: return "OpenAI Responses"
        case .anthropicMessages: return "Claude (Anthropic)"
        case .geminiNative: return "Gemini 原生"
        }
    }

    var shortBadge: String {
        switch self {
        case .openAIChatCompletions: return "Chat"
        case .openAIResponses: return "Responses"
        case .anthropicMessages: return "Claude"
        case .geminiNative: return "Gemini"
        }
    }

    var endpointHint: String {
        switch self {
        case .openAIChatCompletions: return "/v1/chat/completions"
        case .openAIResponses: return "/v1/responses"
        case .anthropicMessages: return "/v1/messages"
        case .geminiNative: return "/v1beta/models/{model}:generateContent"
        }
    }
}

struct AICompanionProfile: Identifiable, Codable, Hashable, Sendable {
    let id: String
    var name: String
    var apiProtocol: AICompanionProtocol
    var baseURL: String
    var modelName: String

    init(
        id: String = UUID().uuidString,
        name: String,
        apiProtocol: AICompanionProtocol = .openAIChatCompletions,
        baseURL: String,
        modelName: String
    ) {
        self.id = id
        self.name = name
        self.apiProtocol = apiProtocol
        self.baseURL = baseURL
        self.modelName = modelName
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "AI 接口"
        apiProtocol = try c.decodeIfPresent(AICompanionProtocol.self, forKey: .apiProtocol) ?? .openAIChatCompletions
        baseURL = try c.decodeIfPresent(String.self, forKey: .baseURL) ?? "https://api.openai.com/v1"
        modelName = try c.decodeIfPresent(String.self, forKey: .modelName) ?? "gpt-4o-mini"
    }
}

/// Server error bodies may echo request headers. Scrub credential-shaped text before showing it in the UI.
func sanitizedAIErrorText(_ raw: String, apiKey: String) -> String {
    var text = raw
    if !apiKey.isEmpty {
        text = text.replacingOccurrences(of: apiKey, with: "[REDACTED]")
    }
    let patterns = [
        #"(?i)Bearer\s+[A-Za-z0-9._~+/=-]{8,}"#,
        #"(?i)(x-api-key|x-goog-api-key|api[_-]?key)[\s:=\" ]{1,4}[A-Za-z0-9._~+/=-]{8,}"#,
        #"\b(sk|ghp|gho|ghu|ghs|ghr)-[A-Za-z0-9_-]{16,}\b"#
    ]
    for pattern in patterns {
        text = text.replacingOccurrences(of: pattern, with: "[REDACTED]", options: .regularExpression)
    }
    return String(text.prefix(240))
}

/// Keep protocol decisions separate from the redacted, shortened text shown to users.
struct AICompanionHTTPError: LocalizedError {
    enum Kind { case requiresResponses, other }
    let statusCode: Int
    let kind: Kind
    let safeDescription: String
    var errorDescription: String? { safeDescription }

    init(statusCode: Int, data: Data, apiKey: String, operation: String) {
        self.statusCode = statusCode
        let raw = String(decoding: data, as: UTF8.self)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let error = json?["error"] as? [String: Any]
        let identifiers = [error?["code"] as? String, error?["type"] as? String].compactMap { $0 }
        let message = error?["message"] as? String ?? raw
        let classification = (identifiers + [message]).joined(separator: "\n").lowercased()
        kind = classification.contains("chat_completions_disabled") || classification.contains("/v1/responses") || classification.contains("responses api") ? .requiresResponses : .other
        safeDescription = "\(operation)（HTTP \(statusCode)）：\(sanitizedAIErrorText(raw, apiKey: apiKey))"
    }
}

struct AICompanionRequestConfiguration: Sendable {
    let profile: AICompanionProfile
    let apiKey: String
    let customInstruction: String
}
