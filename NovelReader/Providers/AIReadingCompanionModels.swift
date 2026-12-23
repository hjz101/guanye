import Foundation
import Observation

enum AICompanionMode: String, CaseIterable, Identifiable, Codable, Sendable {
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
        case .recap: return "基于已读章节与长期记忆梳理主线脉络，严防剧透"
        case .characterLookup: return "结合人物志与历史章节速查身份、阵营与近期动向"
        case .chapterSummary: return "仅总结本章已显示的正文，不引用后续内容"
        }
    }
}

/// Companion personality / tone presets that steer style without asking the user to author long prompts.
enum AICompanionPersona: String, CaseIterable, Identifiable, Codable, Sendable {
    case balanced = "balanced"
    case critic = "critic"
    case scholar = "scholar"
    case buddy = "buddy"
    case concise = "concise"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .balanced: return "书房伴读"
        case .critic: return "冷静书评"
        case .scholar: return "考据细节"
        case .buddy: return "吐槽搭子"
        case .concise: return "极简速查"
        }
    }

    var systemIcon: String {
        switch self {
        case .balanced: return "book.pages"
        case .critic: return "eyeglasses"
        case .scholar: return "building.columns"
        case .buddy: return "face.smiling"
        case .concise: return "bolt.fill"
        }
    }

    var shortDescription: String {
        switch self {
        case .balanced: return "条理清晰、克制温和的标准阅读助手"
        case .critic: return "分析叙事节奏、人物动机与结构伏笔"
        case .scholar: return "深挖历史典故、制度官职与细节呼应"
        case .buddy: return "轻松幽默像书友聊天，会接梗不剧透"
        case .concise: return "三行内直给结论，极省时间"
        }
    }

    var promptDirective: String {
        switch self {
        case .balanced:
            return "语气自然克制，使用清晰的中文要点与短段落，直击核心。"
        case .critic:
            return "以冷静敏锐的文学书评人视角回答，重点拆解人物动机、叙事张力与伏笔结构。"
        case .scholar:
            return "以严谨考据党视角回答，重点解释历史背景、官职制度、地理风物及前后文细节呼应；无法证实之处如实标明。"
        case .buddy:
            return "像一起追更的老书友一样轻松聊书，适当带一点风趣点评和共鸣，但绝不脱离原文瞎编或剧透。"
        case .concise:
            return "极度精简，优先用 2-4 条短句直接给结论，避免寒暄和铺垫。"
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

enum AICompanionModelTier: String, Codable, Sendable {
    case strong
    case fast
}

struct AICompanionCustomCommand: Identifiable, Codable, Equatable, Sendable {
    let id: String
    var title: String
    var systemIcon: String
    var prompt: String
    var mode: AICompanionMode

    init(
        id: String = UUID().uuidString,
        title: String,
        systemIcon: String = "sparkle",
        prompt: String,
        mode: AICompanionMode = .recap
    ) {
        self.id = id
        self.title = title
        self.systemIcon = systemIcon
        self.prompt = prompt
        self.mode = mode
    }
}

struct AICompanionCustomPersona: Identifiable, Codable, Equatable, Sendable {
    let id: String
    var name: String
    var directive: String

    init(id: String = UUID().uuidString, name: String, directive: String) {
        self.id = id
        self.name = name
        self.directive = directive
    }
}

struct AICompanionUsageContext: Sendable {
    let bookID: UUID?
    let bookTitle: String
    let taskTag: String

    init(bookID: UUID? = nil, bookTitle: String = "", taskTag: String = "伴读对话") {
        self.bookID = bookID
        self.bookTitle = bookTitle
        self.taskTag = taskTag
    }
}

struct AICompanionRequestConfiguration: Sendable {
    let profile: AICompanionProfile
    let apiKey: String
    let customInstruction: String
    let persona: AICompanionPersona
    let customPersonaDirective: String?

    init(
        profile: AICompanionProfile,
        apiKey: String,
        customInstruction: String,
        persona: AICompanionPersona = .balanced,
        customPersonaDirective: String? = nil
    ) {
        self.profile = profile
        self.apiKey = apiKey
        self.customInstruction = customInstruction
        self.persona = persona
        self.customPersonaDirective = customPersonaDirective
    }

    var effectivePersonaDirective: String {
        let trimmed = customPersonaDirective?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? persona.promptDirective : trimmed
    }
}
