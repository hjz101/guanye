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

/// Multi-profile, multi-protocol AI Reading Companion store (OpenAI Chat, OpenAI Responses, Anthropic Claude, Gemini Native).
@Observable
@MainActor
final class AIReadingCompanionStore {
    static let shared = AIReadingCompanionStore()

    private enum Keys {
        static let legacyBaseURL = "ai.companion.baseURL"
        static let legacyModel = "ai.companion.model"
        static let legacyAPIKeyAccount = "ai.companion.apiKey"
        static let profilesJSON = "ai.companion.profiles.v2"
        static let legacyCredentialMigrationTarget = "ai.companion.legacyCredentialMigrationTarget.v1"
        static let activeProfileID = "ai.companion.activeProfileID"
        static let defaultMode = "ai.companion.defaultMode"
        static let contextChapterCount = "ai.companion.contextChapterCount"
        static let customInstruction = "ai.companion.customInstruction"
    }

    private let defaults: UserDefaults
    private let session: URLSession
    private let credentials: CredentialVault

    var profiles: [AICompanionProfile] = []
    var activeProfileID: String {
        didSet { defaults.set(activeProfileID, forKey: Keys.activeProfileID) }
    }
    private var migrationFailures: [String: CredentialFailure] = [:]

    var defaultMode: AICompanionMode {
        didSet { defaults.set(defaultMode.rawValue, forKey: Keys.defaultMode) }
    }
    var contextChapterCount: Int {
        didSet {
            let clamped = min(max(contextChapterCount, 1), 8)
            if clamped != contextChapterCount {
                contextChapterCount = clamped
                return
            }
            defaults.set(clamped, forKey: Keys.contextChapterCount)
        }
    }
    var customInstruction: String {
        didSet { defaults.set(customInstruction, forKey: Keys.customInstruction) }
    }

    // MARK: - Active Profile Computed Properties (Backward-Compatible)

    var activeProfile: AICompanionProfile {
        if let found = profiles.first(where: { $0.id == activeProfileID }) {
            return found
        }
        return profiles.first ?? AICompanionProfile(name: "默认 OpenAI", baseURL: "https://api.openai.com/v1", modelName: "gpt-4o-mini")
    }

    var activeProfileName: String {
        get { activeProfile.name }
        set { mutateActiveProfile { $0.name = newValue } }
    }

    var apiProtocol: AICompanionProtocol {
        get { activeProfile.apiProtocol }
        set { mutateActiveProfile { $0.apiProtocol = newValue } }
    }

    var baseURL: String {
        get { activeProfile.baseURL }
        set { mutateActiveProfile { $0.baseURL = newValue } }
    }

    var modelName: String {
        get { activeProfile.modelName }
        set { mutateActiveProfile { $0.modelName = newValue } }
    }

    var apiKey: String {
        get { apiKey(for: activeProfile.id) }
        set { setAPIKey(newValue, for: activeProfile.id, debounce: true) }
    }
    var credentialState: CredentialState { credentialState(for: activeProfile.id) }
    func credentialState(for profileID: String) -> CredentialState {
        if let error = migrationFailures[profileID] { return .failure(error) }
        return credentials.state(account: keychainAccount(for: profileID))
    }
    func flushCredentials() {
        for profile in profiles { credentials.flush(account: keychainAccount(for: profile.id)) }
    }
    func retryCredential() {
        let id = activeProfile.id
        credentials.retry(account: keychainAccount(for: id))
        if defaults.string(forKey: Keys.legacyCredentialMigrationTarget) == id {
            migrationFailures.removeValue(forKey: id)
            if credentials.state(account: Keys.legacyAPIKeyAccount).readFailure != nil {
                credentials.retry(account: Keys.legacyAPIKeyAccount)
            }
            migrateLegacyCredential(to: id)
        }
    }

    var isConfigured: Bool {
        isProfileConfigured(activeProfile)
    }

    func isProfileConfigured(_ profile: AICompanionProfile) -> Bool {
        !profile.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !apiKey(for: profile.id).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    init(defaults: UserDefaults = .standard, session: URLSession = .shared, credentials: CredentialVault = .shared) {
        self.defaults = defaults
        self.session = session
        self.credentials = credentials
        self.activeProfileID = defaults.string(forKey: Keys.activeProfileID) ?? ""

        if let rawMode = defaults.string(forKey: Keys.defaultMode),
           let parsedMode = AICompanionMode(rawValue: rawMode) {
            self.defaultMode = parsedMode
        } else {
            self.defaultMode = .recap
        }
        let storedCount = defaults.object(forKey: Keys.contextChapterCount) as? Int ?? 4
        self.contextChapterCount = min(max(storedCount, 1), 8)
        self.customInstruction = defaults.string(forKey: Keys.customInstruction) ?? ""

        loadOrMigrateProfiles()
    }

    private func loadOrMigrateProfiles() {
        if let data = defaults.data(forKey: Keys.profilesJSON),
           let decoded = try? JSONDecoder().decode([AICompanionProfile].self, from: data),
           !decoded.isEmpty {
            self.profiles = decoded
        } else {
            let legacyBase = defaults.string(forKey: Keys.legacyBaseURL) ?? "https://api.openai.com/v1"
            let legacyModel = defaults.string(forKey: Keys.legacyModel) ?? "gpt-4o-mini"
            let initial = AICompanionProfile(
                id: "default",
                name: "默认 AI 接口",
                apiProtocol: .openAIChatCompletions,
                baseURL: legacyBase,
                modelName: legacyModel
            )
            self.profiles = [initial]
            defaults.set(initial.id, forKey: Keys.legacyCredentialMigrationTarget)
            persistProfiles()
        }
        if let target = defaults.string(forKey: Keys.legacyCredentialMigrationTarget) {
            if profiles.contains(where: { $0.id == target }) { migrateLegacyCredential(to: target) }
            else { completeLegacyCredentialMigration(for: target) }
        }

        for profile in profiles {
            _ = credentials.value(account: keychainAccount(for: profile.id))
        }

        if !profiles.contains(where: { $0.id == activeProfileID }), let first = profiles.first {
            activeProfileID = first.id
        }
    }

    private func keychainAccount(for profileID: String) -> String {
        "ai.companion.profile.\(profileID).apiKey"
    }
    private func migrateLegacyCredential(to profileID: String) {
        let targetAccount = keychainAccount(for: profileID)
        let targetState = credentials.state(account: targetAccount)
        // A failed target read is not proof of absence. Keep eligibility on disk
        // until a retry/restart can confirm whether copying is safe.
        if case .failure = targetState { return }
        guard targetState == .notFound else {
            completeLegacyCredentialMigration(for: profileID)
            return
        }
        let legacyKey = credentials.value(account: Keys.legacyAPIKeyAccount)
        if let error = credentials.state(account: Keys.legacyAPIKeyAccount).readFailure {
            migrationFailures[profileID] = error
            return
        }
        if !legacyKey.isEmpty {
            credentials.set(legacyKey, account: targetAccount, debounce: false)
            guard credentials.state(account: targetAccount) == .saved else { return }
        }
        completeLegacyCredentialMigration(for: profileID)
    }

    private func completeLegacyCredentialMigration(for profileID: String) {
        migrationFailures.removeValue(forKey: profileID)
        if defaults.string(forKey: Keys.legacyCredentialMigrationTarget) == profileID {
            defaults.removeObject(forKey: Keys.legacyCredentialMigrationTarget)
        }
    }

    private func persistProfiles() {
        if let data = try? JSONEncoder().encode(profiles) {
            defaults.set(data, forKey: Keys.profilesJSON)
        }
    }

    private func mutateActiveProfile(_ mutate: (inout AICompanionProfile) -> Void) {
        if let idx = profiles.firstIndex(where: { $0.id == activeProfileID }) {
            mutate(&profiles[idx])
            persistProfiles()
        } else if !profiles.isEmpty {
            activeProfileID = profiles[0].id
            mutate(&profiles[0])
            persistProfiles()
        }
    }

    // MARK: - Profile Management

    func apiKey(for profileID: String) -> String {
        credentials.value(account: keychainAccount(for: profileID))
    }

    func setAPIKey(_ value: String, for profileID: String, debounce: Bool = false) {
        // Explicit input (including clearing) takes ownership from legacy migration.
        completeLegacyCredentialMigration(for: profileID)
        credentials.set(value, account: keychainAccount(for: profileID), debounce: debounce)
    }

    func selectProfile(_ id: String) {
        guard profiles.contains(where: { $0.id == id }) else { return }
        activeProfileID = id
    }

    @discardableResult
    func addProfile(
        name: String,
        apiProtocol: AICompanionProtocol = .openAIChatCompletions,
        baseURL: String = "https://api.openai.com/v1",
        modelName: String = "gpt-4o-mini",
        apiKey: String = ""
    ) -> AICompanionProfile {
        let profile = AICompanionProfile(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "新 AI 配置 \(profiles.count + 1)" : name,
            apiProtocol: apiProtocol,
            baseURL: baseURL,
            modelName: modelName
        )
        profiles.append(profile)
        persistProfiles()
        if !apiKey.isEmpty {
            setAPIKey(apiKey, for: profile.id)
        }
        activeProfileID = profile.id
        return profile
    }

    func deleteProfile(_ id: String) {
        guard let idx = profiles.firstIndex(where: { $0.id == id }) else { return }
        completeLegacyCredentialMigration(for: id)
        credentials.delete(account: keychainAccount(for: id))
        if case .failure = credentials.state(account: keychainAccount(for: id)) { return }
        profiles.remove(at: idx)
        migrationFailures.removeValue(forKey: id)
        if profiles.isEmpty {
            let fallback = AICompanionProfile(name: "默认 OpenAI", baseURL: "https://api.openai.com/v1", modelName: "gpt-4o-mini")
            profiles = [fallback]
        }
        if activeProfileID == id || !profiles.contains(where: { $0.id == activeProfileID }) {
            activeProfileID = profiles[0].id
        }
        persistProfiles()
    }

    // MARK: - Endpoint Resolution

    /// Backward-compatible helper for OpenAI Chat Completions URL resolution.
    static func resolveChatCompletionsURL(from rawBaseURL: String) -> URL? {
        resolveEndpointURL(from: rawBaseURL, protocol: .openAIChatCompletions, modelName: "gpt-4o-mini")
    }

    /// Resolves the final request URL cleanly across all 4 supported protocols.
    static func resolveEndpointURL(
        from rawBaseURL: String,
        protocol proto: AICompanionProtocol,
        modelName: String
    ) -> URL? {
        let trimmed = rawBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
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
        guard !trimmed.isEmpty else { return nil }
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
        customInstruction: String = ""
    ) -> (system: String, user: String) {
        var system = """
        你是「观页」书房的 AI 伴读助手。请严格仅基于用户提供的已读正文片段回答，绝不可编造或剧透尚未读到的后续剧情。回答请使用简洁清晰的中文条目，直击重点。
        """
        let extra = customInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
        if !extra.isEmpty {
            system += "\n用户补充偏好：\(extra)"
        }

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
            taskLine = "请仅根据本章《\(currentChapterTitle)》已显示的正文片段提炼事件和人物变化，不推断本章后续情节。"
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

    /// Prompt for a follow-up session: the excerpt lives in the system prompt so it survives
    /// history trimming and stays provider-cacheable, and only questions ride in the messages.
    static func buildSessionPrompt(
        mode: AICompanionMode,
        bookTitle: String,
        author: String,
        currentChapterTitle: String,
        contextExcerpt: String,
        userQuery: String = "",
        customInstruction: String = ""
    ) -> (system: String, firstUser: String) {
        let prompt = buildPrompt(
            mode: mode,
            bookTitle: bookTitle,
            author: author,
            currentChapterTitle: currentChapterTitle,
            contextExcerpt: "",
            userQuery: userQuery,
            customInstruction: customInstruction
        )
        let trimmedQuery = userQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        var system = prompt.system
        system += "\n\n你正在与读者进行多轮对话，后续问题沿用同一条防剧透边界。"
        switch mode {
        case .recap:
            system += "\n任务：请根据已读正文，用 3-5 条精炼要点总结「前情提要」，帮助读者迅速接上剧情脉络。"
        case .characterLookup:
            system += trimmedQuery.isEmpty
                ? "\n任务：请根据已读正文，整理近期登场的核心人物（身份、立场关系、最新动向）。"
                : "\n任务：请根据已读正文，重点速查「\(trimmedQuery)」的身份背景、与主角关系及近期相关事件。如片段中未提及请如实说明。"
        case .chapterSummary:
            system += "\n任务：请仅根据本章《\(currentChapterTitle)》已显示的正文片段提炼事件和人物变化，不推断本章后续情节。"
        }
        system += "\n\n--- 已读正文参考（已截断防剧透） ---\n\(String(contextExcerpt.prefix(10000)))"

        let firstUser: String
        switch mode {
        case .recap: firstUser = "请总结前情提要。"
        case .characterLookup: firstUser = trimmedQuery.isEmpty ? "请整理近期核心人物。" : "请速查「\(trimmedQuery)」。"
        case .chapterSummary: firstUser = "请提炼本章精要。"
        }
        return (system, firstUser)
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
        configuration: AICompanionRequestConfiguration? = nil
    ) async throws -> String {
        try await sendMessages(
            systemPrompt: systemPrompt,
            messages: [(role: "user", content: userPrompt)],
            maxTokens: 1_200,
            configuration: configuration
        )
    }

    /// Streams one follow-up question on top of the existing conversation.
    func continueSession(
        systemPrompt: String,
        conversation: AICompanionConversation,
        question: String,
        configuration: AICompanionRequestConfiguration? = nil,
        onDelta: @escaping @MainActor (String) -> Void
    ) async throws -> String {
        var messages = conversation.requestMessages
        messages.append((role: "user", content: question))
        return try await streamMessages(
            systemPrompt: systemPrompt,
            messages: messages,
            configuration: configuration,
            onDelta: onDelta
        )
    }

    func testConnection() async throws -> String {
        try await sendRequest(
            systemPrompt: "你是连接测试助手。",
            userPrompt: "请简短回复：连接正常",
            maxTokens: 32
        )
    }

    func fetchAvailableModels() async throws -> [String] {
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
        let (data, response) = try await session.data(for: request)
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
        return sorted
    }

    func captureRequestConfiguration() throws -> AICompanionRequestConfiguration {
        let profile = activeProfile
        if let error = credentialState(for: profile.id).readFailure { throw error }
        let key = apiKey(for: profile.id).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            throw NSError(domain: "AICompanion", code: 2, userInfo: [NSLocalizedDescriptionKey: "请先填写 API Key"])
        }
        return AICompanionRequestConfiguration(profile: profile, apiKey: key, customInstruction: customInstruction)
    }

    private func sendRequest(systemPrompt: String, userPrompt: String, maxTokens: Int?, configuration: AICompanionRequestConfiguration? = nil) async throws -> String {
        try await sendMessages(
            systemPrompt: systemPrompt,
            messages: [(role: "user", content: userPrompt)],
            maxTokens: maxTokens,
            configuration: configuration
        )
    }

    /// Multi-turn non-streaming request. `messages` is the full conversation in wire order.
    private func sendMessages(
        systemPrompt: String,
        messages: [(role: String, content: String)],
        maxTokens: Int?,
        configuration: AICompanionRequestConfiguration? = nil
    ) async throws -> String {
        try Task.checkCancellation()
        let configuration = try configuration ?? captureRequestConfiguration()
        let profile = configuration.profile
        let key = configuration.apiKey
        do {
            let reply = try await performSingleProtocolRequest(
                profile: profile,
                proto: profile.apiProtocol,
                apiKey: key,
                systemPrompt: systemPrompt,
                messages: messages,
                maxTokens: maxTokens
            )
            try Task.checkCancellation()
            return reply
        } catch let err as AICompanionHTTPError {
            try Task.checkCancellation()
            // Auto-fallback to OpenAI Responses API when a relay disables `/v1/chat/completions`
            if profile.apiProtocol == .openAIChatCompletions,
               err.kind == .requiresResponses {
                let reply = try await performSingleProtocolRequest(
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
                return reply
            }
            throw err
        }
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
                  let streamingURL = URL(string: base.absoluteString.replacingOccurrences(
                      of: ":generateContent", with: ":streamGenerateContent"
                  ) + "?alt=sse") else { return base }
            return streamingURL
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

    private func performSingleProtocolRequest(
        profile: AICompanionProfile,
        proto: AICompanionProtocol,
        apiKey: String,
        systemPrompt: String,
        messages: [(role: String, content: String)],
        maxTokens: Int?
    ) async throws -> String {
        let request = try Self.makeRequest(
            profile: profile, proto: proto, apiKey: apiKey,
            systemPrompt: systemPrompt, messages: messages, maxTokens: maxTokens,
            streaming: false, timeout: 45
        )

        try Task.checkCancellation()
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw AICompanionHTTPError(statusCode: http.statusCode, data: data, apiKey: apiKey, operation: "接口返回错误")
        }

        guard let text = Self.extractResponseText(from: data, protocol: proto), !text.isEmpty else {
            throw NSError(domain: "AICompanion", code: 3, userInfo: [NSLocalizedDescriptionKey: "无法解析 AI 返回内容（请确认接口协议与模型名匹配）"])
        }
        return text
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
        onDelta: @MainActor (String) -> Void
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
                    onDelta: onDelta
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
                onDelta: onDelta
            )
            try Task.checkCancellation()
            promoteToResponsesProtocol(profile: profile, apiKey: key)
            return text
        }

        try Task.checkCancellation()
        return try await performSingleProtocolRequest(
            profile: profile,
            proto: profile.apiProtocol,
            apiKey: key,
            systemPrompt: systemPrompt,
            messages: messages,
            maxTokens: maxTokens
        )
    }

    private func performStreamingRequest(
        profile: AICompanionProfile,
        proto: AICompanionProtocol,
        apiKey: String,
        systemPrompt: String,
        messages: [(role: String, content: String)],
        maxTokens: Int?,
        onDelta: @MainActor (String) -> Void
    ) async throws -> String {
        // Response headers are not known until the stream opens, so allow a slow first byte.
        let request = try Self.makeRequest(
            profile: profile, proto: proto, apiKey: apiKey,
            systemPrompt: systemPrompt, messages: messages, maxTokens: maxTokens,
            streaming: true, timeout: 90
        )

        try Task.checkCancellation()
        let (bytes, response) = try await session.bytes(for: request)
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
        var reply = ""
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard let delta = parser.consume(line: line), !delta.isEmpty else { continue }
            reply += delta
            onDelta(delta)
            if parser.isDone { break }
        }

        guard !reply.isEmpty else { throw AICompanionStreamError.emptyStream }
        return reply
    }
}
