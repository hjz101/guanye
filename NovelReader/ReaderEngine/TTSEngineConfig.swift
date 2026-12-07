import Foundation
import Observation

enum TTSEngineKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case system = "system"
    case edgeTTS = "edgeTTS"
    case openAICompat = "openAICompat"
    case customHTTP = "customHTTP"

    var id: String { rawValue }

    var shortName: String {
        switch self {
        case .system: return "系统"
        case .edgeTTS: return "Edge"
        case .openAICompat: return "AI 接口"
        case .customHTTP: return "自定义"
        }
    }

    var displayName: String {
        switch self {
        case .system: return "系统离线语音"
        case .edgeTTS: return "Edge TTS 神经语音"
        case .openAICompat: return "AI 语音接口 (OpenAI 兼容)"
        case .customHTTP: return "自定义音频接口 (httpTTS)"
        }
    }

    var tagline: String {
        switch self {
        case .system: return "完全离线 · 零流量"
        case .edgeTTS: return "免费免 Key · 微软神经音色"
        case .openAICompat: return "OpenAI / 硅基流动 / CosyVoice / 豆包代理"
        case .customHTTP: return "兼容 Legado httpTTS 模板与任意音频 API"
        }
    }
}

struct EdgeVoicePreset: Identifiable, Hashable, Codable, Sendable {
    let id: String          // ShortName, e.g. "zh-CN-XiaoxiaoNeural"
    let displayName: String // e.g. "晓晓"
    let styleNote: String   // e.g. "温暖自然 · 女声"
    let locale: String      // e.g. "zh-CN"

    static let builtInChinese: [EdgeVoicePreset] = [
        EdgeVoicePreset(id: "zh-CN-XiaoxiaoNeural", displayName: "晓晓", styleNote: "温暖自然 · 女声（推荐）", locale: "zh-CN"),
        EdgeVoicePreset(id: "zh-CN-YunxiNeural", displayName: "云希", styleNote: "清朗叙事 · 男声（推荐）", locale: "zh-CN"),
        EdgeVoicePreset(id: "zh-CN-YunjianNeural", displayName: "云健", styleNote: "沉稳有声书 · 男声", locale: "zh-CN"),
        EdgeVoicePreset(id: "zh-CN-XiaoyiNeural", displayName: "晓伊", styleNote: "灵动轻快 · 女声", locale: "zh-CN"),
        EdgeVoicePreset(id: "zh-CN-YunyangNeural", displayName: "云扬", styleNote: "专业播音 · 男声", locale: "zh-CN"),
        EdgeVoicePreset(id: "zh-CN-YunxiaNeural", displayName: "云夏", styleNote: "少年清脆 · 男声", locale: "zh-CN"),
        EdgeVoicePreset(id: "zh-CN-liaoning-XiaobeiNeural", displayName: "晓北", styleNote: "东北方言 · 女声", locale: "zh-CN"),
        EdgeVoicePreset(id: "zh-CN-shaanxi-XiaoniNeural", displayName: "晓妮", styleNote: "陕西方言 · 女声", locale: "zh-CN"),
        EdgeVoicePreset(id: "zh-HK-HiuMaanNeural", displayName: "晓曼", styleNote: "粤语标准 · 女声", locale: "zh-HK"),
        EdgeVoicePreset(id: "zh-HK-WanLungNeural", displayName: "云龙", styleNote: "粤语沉稳 · 男声", locale: "zh-HK"),
        EdgeVoicePreset(id: "zh-TW-HsiaoChenNeural", displayName: "晓臻", styleNote: "台湾柔和 · 女声", locale: "zh-TW"),
        EdgeVoicePreset(id: "zh-TW-YunJheNeural", displayName: "云哲", styleNote: "台湾清朗 · 男声", locale: "zh-TW")
    ]
}

struct OpenAITTSPreset: Identifiable, Sendable {
    let id: String
    let title: String
    let baseURL: String
    let model: String
    let voice: String
    let suggestedVoices: [String]

    static let presets: [OpenAITTSPreset] = [
        OpenAITTSPreset(
            id: "openai",
            title: "OpenAI 官方 / 中转",
            baseURL: "https://api.openai.com/v1",
            model: "gpt-4o-mini-tts",
            voice: "nova",
            suggestedVoices: ["alloy", "ash", "coral", "echo", "fable", "nova", "onyx", "sage", "shimmer"]
        ),
        OpenAITTSPreset(
            id: "siliconflow-cosyvoice",
            title: "硅基流动 CosyVoice2",
            baseURL: "https://api.siliconflow.cn/v1",
            model: "FunAudioLLM/CosyVoice2-0.5B",
            voice: "FunAudioLLM/CosyVoice2-0.5B:alex",
            suggestedVoices: [
                "FunAudioLLM/CosyVoice2-0.5B:alex",
                "FunAudioLLM/CosyVoice2-0.5B:anna",
                "FunAudioLLM/CosyVoice2-0.5B:bella",
                "FunAudioLLM/CosyVoice2-0.5B:benjamin",
                "FunAudioLLM/CosyVoice2-0.5B:charles",
                "FunAudioLLM/CosyVoice2-0.5B:claire"
            ]
        ),
        OpenAITTSPreset(
            id: "siliconflow-fish",
            title: "硅基流动 FishSpeech",
            baseURL: "https://api.siliconflow.cn/v1",
            model: "fishaudio/fish-speech-1.5",
            voice: "fishaudio/fish-speech-1.5:alex",
            suggestedVoices: [
                "fishaudio/fish-speech-1.5:alex",
                "fishaudio/fish-speech-1.5:anna",
                "fishaudio/fish-speech-1.5:bella",
                "fishaudio/fish-speech-1.5:charles"
            ]
        ),
        OpenAITTSPreset(
            id: "local-openai",
            title: "自建 OpenAI 兼容服务",
            baseURL: "http://127.0.0.1:8880/v1",
            model: "kokoro",
            voice: "zf_xiaobei",
            suggestedVoices: ["zf_xiaobei", "zf_xiaoni", "zf_xiaoxiao", "zm_yunxi", "alloy"]
        )
    ]
}

enum CustomHTTPResponseMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case auto = "auto"
    case rawAudio = "rawAudio"
    case jsonAudioURL = "jsonAudioURL"
    case jsonBase64 = "jsonBase64"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return "自动识别"
        case .rawAudio: return "直接音频流"
        case .jsonAudioURL: return "JSON 音频链接"
        case .jsonBase64: return "JSON Base64"
        }
    }
}

struct CustomHTTPTTSConfig: Identifiable, Codable, Equatable, Sendable {
    var id: UUID = UUID()
    var name: String = "自定义语音接口"
    var method: String = "POST"
    var urlTemplate: String = ""
    var headersJSON: String = #"{"Content-Type":"application/json"}"#
    var bodyTemplate: String = #"{"text":"{{speakText}}","voice":"{{voice}}","speed":{{speakSpeed}}}"#
    var voiceName: String = "default"
    var responseMode: CustomHTTPResponseMode = .auto
    var jsonFieldPath: String = ""

    /// Full Legado 3.0 `httpTTS` runtime fields so `@js:`/`<js>`, `loginUi` voice switchers,
    /// `loginUrl` scripts, `jsLib`, and `source.getLoginHeader()` / `source.getVariable()` work natively.
    var loginUrl: String = ""
    var loginUi: String = ""
    var jsLib: String = ""
    var contentType: String = ""
    var sourceKey: String = ""

    var isLegadoJSScript: Bool {
        let t = urlTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.hasPrefix("@js:") || (t.contains("<js>") && t.contains("</js>"))
    }

    var hasLoginConfig: Bool {
        !loginUi.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !loginUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var effectiveSourceKey: String {
        let k = sourceKey.trimmingCharacters(in: .whitespacesAndNewlines)
        return k.isEmpty ? "httpTTS:\(id.uuidString)" : k
    }

    /// Bridges this `httpTTS` profile into a `LegadoBookSource` so `LegadoJSSandbox` and
    /// `BookSourceLoginView` execute its `loginUi` / `loginUrl` / `jsLib` seamlessly.
    func asLegadoBookSource() -> LegadoBookSource {
        LegadoBookSource(
            bookSourceUrl: effectiveSourceKey,
            bookSourceName: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "自定义语音接口" : name,
            bookSourceType: 1,
            enabled: true,
            enabledCookieJar: true,
            header: headersJSON.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : headersJSON,
            jsLib: jsLib.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : jsLib,
            loginUrl: loginUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : loginUrl,
            loginUi: loginUi.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : loginUi
        )
    }

    init(
        id: UUID = UUID(),
        name: String = "自定义语音接口",
        method: String = "POST",
        urlTemplate: String = "",
        headersJSON: String = #"{"Content-Type":"application/json"}"#,
        bodyTemplate: String = #"{"text":"{{speakText}}","voice":"{{voice}}","speed":{{speakSpeed}}}"#,
        voiceName: String = "default",
        responseMode: CustomHTTPResponseMode = .auto,
        jsonFieldPath: String = "",
        loginUrl: String = "",
        loginUi: String = "",
        jsLib: String = "",
        contentType: String = "",
        sourceKey: String = ""
    ) {
        self.id = id
        self.name = name
        self.method = method
        self.urlTemplate = urlTemplate
        self.headersJSON = headersJSON
        self.bodyTemplate = bodyTemplate
        self.voiceName = voiceName
        self.responseMode = responseMode
        self.jsonFieldPath = jsonFieldPath
        self.loginUrl = loginUrl
        self.loginUi = loginUi
        self.jsLib = jsLib
        self.contentType = contentType
        self.sourceKey = sourceKey
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, method, urlTemplate, headersJSON, bodyTemplate, voiceName, responseMode, jsonFieldPath
        case loginUrl, loginUi, jsLib, contentType, sourceKey
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.name = try c.decodeIfPresent(String.self, forKey: .name) ?? "自定义语音接口"
        self.method = try c.decodeIfPresent(String.self, forKey: .method) ?? "POST"
        self.urlTemplate = try c.decodeIfPresent(String.self, forKey: .urlTemplate) ?? ""
        self.headersJSON = try c.decodeIfPresent(String.self, forKey: .headersJSON) ?? #"{"Content-Type":"application/json"}"#
        self.bodyTemplate = try c.decodeIfPresent(String.self, forKey: .bodyTemplate) ?? #"{"text":"{{speakText}}","voice":"{{voice}}","speed":{{speakSpeed}}}"#
        self.voiceName = try c.decodeIfPresent(String.self, forKey: .voiceName) ?? "default"
        self.responseMode = try c.decodeIfPresent(CustomHTTPResponseMode.self, forKey: .responseMode) ?? .auto
        self.jsonFieldPath = try c.decodeIfPresent(String.self, forKey: .jsonFieldPath) ?? ""
        self.loginUrl = try c.decodeIfPresent(String.self, forKey: .loginUrl) ?? ""
        self.loginUi = try c.decodeIfPresent(String.self, forKey: .loginUi) ?? ""
        self.jsLib = try c.decodeIfPresent(String.self, forKey: .jsLib) ?? ""
        self.contentType = try c.decodeIfPresent(String.self, forKey: .contentType) ?? ""
        self.sourceKey = try c.decodeIfPresent(String.self, forKey: .sourceKey) ?? ""
    }

    /// Compares all endpoint parameters ignoring `id`.
    func hasSameParameters(as other: CustomHTTPTTSConfig) -> Bool {
        name == other.name
            && method == other.method
            && urlTemplate == other.urlTemplate
            && headersJSON == other.headersJSON
            && bodyTemplate == other.bodyTemplate
            && voiceName == other.voiceName
            && responseMode == other.responseMode
            && jsonFieldPath == other.jsonFieldPath
            && loginUrl == other.loginUrl
            && loginUi == other.loginUi
            && jsLib == other.jsLib
            && contentType == other.contentType
            && sourceKey == other.sourceKey
    }

    /// Parses standard Legado `httpTTS` JSON (single object or array of objects) into one or more configs.
    static func parseLegadoHttpTTSList(_ raw: String) -> [CustomHTTPTTSConfig] {
        guard let data = raw.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data) else {
            return []
        }

        let dicts: [[String: Any]]
        if let obj = parsed as? [String: Any] {
            dicts = [obj]
        } else if let arr = parsed as? [[String: Any]] {
            dicts = arr
        } else {
            return []
        }

        return dicts.compactMap(parseLegadoHttpTTSDict(_:))
    }

    /// Parses the first valid entry from Legado `httpTTS` JSON.
    static func parseLegadoHttpTTSJSON(_ raw: String) -> CustomHTTPTTSConfig? {
        parseLegadoHttpTTSList(raw).first
    }

    private static func parseLegadoHttpTTSDict(_ dict: [String: Any]) -> CustomHTTPTTSConfig? {
        guard let rawURL = dict["url"] as? String else {
            return nil
        }
        let trimmedURL = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedURL.isEmpty else { return nil }

        var config = CustomHTTPTTSConfig()
        if let name = dict["name"] as? String, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            config.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let rawID = dict["id"] {
            let idStr = String(describing: rawID).trimmingCharacters(in: .whitespacesAndNewlines)
            if !idStr.isEmpty {
                config.sourceKey = "httpTTS:\(idStr)"
            }
        }
        if let loginUrl = dict["loginUrl"] as? String {
            config.loginUrl = loginUrl
        }
        if let loginUi = dict["loginUi"] as? String {
            config.loginUi = loginUi
        }
        if let jsLib = dict["jsLib"] as? String {
            config.jsLib = jsLib
        }
        if let contentType = dict["contentType"] as? String {
            config.contentType = contentType.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // Case 1: Full `@js:` or `<js>...</js>` script — keep verbatim without splitting embedded `,{`
        if trimmedURL.hasPrefix("@js:") || (trimmedURL.contains("<js>") && trimmedURL.contains("</js>")) {
            config.urlTemplate = trimmedURL
            config.method = "POST"
            config.bodyTemplate = ""
            config.headersJSON = (dict["header"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return config
        }

        // Case 2: Standard Legado `url,{"method":"POST","body":"...","headers":{...}}` (allowing newlines after `,`)
        if let commaBrace = trimmedURL.range(of: #",\s*\{"#, options: .regularExpression) {
            let left = String(trimmedURL[..<commaBrace.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let braceIdx = trimmedURL[commaBrace].firstIndex(of: "{") ?? commaBrace.lowerBound
            let optStr = String(trimmedURL[braceIdx...]).trimmingCharacters(in: .whitespacesAndNewlines)

            if let optData = optStr.data(using: .utf8),
               let optObj = try? JSONSerialization.jsonObject(with: optData) as? [String: Any] {
                config.urlTemplate = left
                if let m = optObj["method"] as? String, !m.isEmpty {
                    config.method = m.uppercased()
                } else {
                    config.method = optObj["body"] != nil ? "POST" : "GET"
                }
                if let bodyStr = optObj["body"] as? String {
                    config.bodyTemplate = bodyStr
                } else if let bodyObj = optObj["body"],
                          JSONSerialization.isValidJSONObject(bodyObj),
                          let bData = try? JSONSerialization.data(withJSONObject: bodyObj),
                          let bStr = String(data: bData, encoding: .utf8) {
                    config.bodyTemplate = bStr
                } else {
                    config.bodyTemplate = ""
                }
                if let headersObj = optObj["headers"],
                   JSONSerialization.isValidJSONObject(headersObj),
                   let hData = try? JSONSerialization.data(withJSONObject: headersObj),
                   let hStr = String(data: hData, encoding: .utf8) {
                    config.headersJSON = hStr
                } else {
                    config.headersJSON = ""
                }
            } else {
                config.urlTemplate = trimmedURL
                config.method = "GET"
                config.bodyTemplate = ""
                config.headersJSON = ""
            }
        } else {
            config.urlTemplate = trimmedURL
            config.method = "GET"
            config.bodyTemplate = ""
            config.headersJSON = ""
        }

        if let headerStr = dict["header"] as? String, !headerStr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            config.headersJSON = headerStr.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return config
    }
}

struct TTSEngineConfigSnapshot: Sendable {
    let activeEngine: TTSEngineKind
    var edgeVoiceID: String
    let openAIBaseURL: String
    let openAIAPIKey: String
    let openAIModel: String
    var openAIVoice: String
    let openAIResponseFormat: String
    let customHTTP: CustomHTTPTTSConfig
    let autoFallbackToSystem: Bool
    var credentialFailure: CredentialFailure? = nil
    /// Splits each paragraph into narration and quoted dialogue, spoken with different voices.
    var dualVoiceEnabled: Bool = false
    /// Dialogue voice per engine. Empty falls back to the narration voice, so enabling the switch
    /// before choosing a second voice still speaks instead of going silent.
    var systemDialogueVoiceID: String = ""
    var edgeDialogueVoiceID: String = ""
    var openAIDialogueVoice: String = ""
    /// Applied on top of the user's speed, for dialogue only. 1.0 = same pace as narration.
    var dialogueRateScale: Double = 1.0
    /// `customHTTP` is a single template with one `voiceName`, so it has no second voice to switch to.
    var canSplitVoices: Bool { dualVoiceEnabled && activeEngine != .customHTTP }
}

extension TTSEngineConfigSnapshot {
    /// The same snapshot with the voice a `role` should use. Narration returns `self` unchanged so
    /// the existing path — cache key, request body, preview — stays byte-identical.
    func voice(for role: TTSDialogueRole) -> TTSEngineConfigSnapshot {
        guard role == .dialogue, canSplitVoices else { return self }
        var copy = self
        switch activeEngine {
        case .system, .customHTTP:
            // `systemDialogueVoiceID` is read by the player, which owns `AVSpeechSynthesisVoice`.
            break
        case .edgeTTS:
            if !edgeDialogueVoiceID.isEmpty { copy.edgeVoiceID = edgeDialogueVoiceID }
        case .openAICompat:
            if !openAIDialogueVoice.isEmpty { copy.openAIVoice = openAIDialogueVoice }
        }
        return copy
    }

    /// Speed multiplier for a segment; the dialogue scale never applies to narration.
    func rate(for role: TTSDialogueRole, base: Double) -> Double {
        guard role == .dialogue, canSplitVoices else { return base }
        return min(max(base * dialogueRateScale, 0.5), 2.0)
    }
}

@Observable
@MainActor
final class TTSEngineConfigStore {
    private enum Keys {
        static let activeEngine = "tts.engine.active"
        static let edgeVoiceID = "tts.engine.edgeVoiceID"
        static let openAIBaseURL = "tts.engine.openai.baseURL"
        static let openAIModel = "tts.engine.openai.model"
        static let openAIVoice = "tts.engine.openai.voice"
        static let openAIFormat = "tts.engine.openai.format"
        static let customHTTPJSON = "tts.engine.customHTTP"
        static let customHTTPProfilesJSON = "tts.engine.customHTTP.profiles"
        static let customHTTPSelectedID = "tts.engine.customHTTP.selectedID"
        static let autoFallback = "tts.engine.autoFallback"
        static let apiKeyAccount = "ai.tts.openai.apiKey"
        static let dualVoiceEnabled = "tts.engine.dualVoice.enabled"
        static let systemDialogueVoiceID = "tts.engine.dualVoice.systemVoiceID"
        static let edgeDialogueVoiceID = "tts.engine.dualVoice.edgeVoiceID"
        static let openAIDialogueVoice = "tts.engine.dualVoice.openAIVoice"
        static let dialogueRateScale = "tts.engine.dualVoice.rateScale"
    }

    private let defaults: UserDefaults
    private let credentials: CredentialVault

    var activeEngine: TTSEngineKind {
        didSet { defaults.set(activeEngine.rawValue, forKey: Keys.activeEngine) }
    }

    var edgeVoiceID: String {
        didSet { defaults.set(edgeVoiceID, forKey: Keys.edgeVoiceID) }
    }

    var openAIBaseURL: String {
        didSet { defaults.set(openAIBaseURL, forKey: Keys.openAIBaseURL) }
    }

    var openAIAPIKey: String {
        get { credentials.value(account: Keys.apiKeyAccount) }
        set { credentials.set(newValue, account: Keys.apiKeyAccount) }
    }
    var credentialState: CredentialState { credentials.state(account: Keys.apiKeyAccount) }
    func retryCredential() { credentials.retry(account: Keys.apiKeyAccount) }
    func flushCredentials() { credentials.flush(account: Keys.apiKeyAccount) }

    var openAIModel: String {
        didSet { defaults.set(openAIModel, forKey: Keys.openAIModel) }
    }

    var openAIVoice: String {
        didSet { defaults.set(openAIVoice, forKey: Keys.openAIVoice) }
    }

    var openAIResponseFormat: String {
        didSet { defaults.set(openAIResponseFormat, forKey: Keys.openAIFormat) }
    }

    var customHTTP: CustomHTTPTTSConfig {
        didSet {
            if let data = try? JSONEncoder().encode(customHTTP) {
                defaults.set(data, forKey: Keys.customHTTPJSON)
            }
        }
    }

    /// Multiple saved custom HTTP audio endpoints that can coexist and be switched freely.
    var savedCustomHTTPProfiles: [CustomHTTPTTSConfig] {
        didSet {
            if let data = try? JSONEncoder().encode(savedCustomHTTPProfiles) {
                defaults.set(data, forKey: Keys.customHTTPProfilesJSON)
            }
        }
    }

    var selectedCustomHTTPProfileID: UUID? {
        didSet {
            if let id = selectedCustomHTTPProfileID {
                defaults.set(id.uuidString, forKey: Keys.customHTTPSelectedID)
            } else {
                defaults.removeObject(forKey: Keys.customHTTPSelectedID)
            }
        }
    }

    var autoFallbackToSystem: Bool {
        didSet { defaults.set(autoFallbackToSystem, forKey: Keys.autoFallback) }
    }

    // MARK: - Dual Voice (narration vs quoted dialogue)

    var dualVoiceEnabled: Bool {
        didSet {
            defaults.set(dualVoiceEnabled, forKey: Keys.dualVoiceEnabled)
            onDualVoiceChange?()
        }
    }

    var systemDialogueVoiceID: String {
        didSet {
            defaults.set(systemDialogueVoiceID, forKey: Keys.systemDialogueVoiceID)
            onDualVoiceChange?()
        }
    }

    var edgeDialogueVoiceID: String {
        didSet {
            defaults.set(edgeDialogueVoiceID, forKey: Keys.edgeDialogueVoiceID)
            onDualVoiceChange?()
        }
    }

    var openAIDialogueVoice: String {
        didSet {
            defaults.set(openAIDialogueVoice, forKey: Keys.openAIDialogueVoice)
            onDualVoiceChange?()
        }
    }

    var dialogueRateScale: Double {
        didSet {
            let clamped = min(max(dialogueRateScale, 0.5), 2.0)
            if clamped != dialogueRateScale {
                dialogueRateScale = clamped
                return
            }
            defaults.set(clamped, forKey: Keys.dialogueRateScale)
            onDualVoiceChange?()
        }
    }

    /// The player restarts the current paragraph after a voice change, the same way an engine
    /// switch does. Assigned by `TTSPlayer` at construction.
    @ObservationIgnored var onDualVoiceChange: (() -> Void)?

    /// Runtime list of online Edge voices (starts with curated built-ins, can be refreshed online).
    var edgeVoices: [EdgeVoicePreset] = EdgeVoicePreset.builtInChinese

    init(defaults: UserDefaults = .standard, credentials: CredentialVault = .shared) {
        self.defaults = defaults
        self.credentials = credentials
        self.activeEngine = TTSEngineKind(rawValue: defaults.string(forKey: Keys.activeEngine) ?? "") ?? .system
        self.edgeVoiceID = defaults.string(forKey: Keys.edgeVoiceID) ?? EdgeVoicePreset.builtInChinese[0].id
        self.openAIBaseURL = defaults.string(forKey: Keys.openAIBaseURL) ?? "https://api.openai.com/v1"
        self.openAIModel = defaults.string(forKey: Keys.openAIModel) ?? "gpt-4o-mini-tts"
        self.openAIVoice = defaults.string(forKey: Keys.openAIVoice) ?? "nova"
        self.openAIResponseFormat = defaults.string(forKey: Keys.openAIFormat) ?? "mp3"
        let loadedCustom: CustomHTTPTTSConfig
        if let data = defaults.data(forKey: Keys.customHTTPJSON),
           let decoded = try? JSONDecoder().decode(CustomHTTPTTSConfig.self, from: data) {
            loadedCustom = decoded
        } else {
            loadedCustom = CustomHTTPTTSConfig()
        }
        self.customHTTP = loadedCustom

        if let profilesData = defaults.data(forKey: Keys.customHTTPProfilesJSON),
           let decodedProfiles = try? JSONDecoder().decode([CustomHTTPTTSConfig].self, from: profilesData) {
            self.savedCustomHTTPProfiles = decodedProfiles
            if let rawSel = defaults.string(forKey: Keys.customHTTPSelectedID),
               let selID = UUID(uuidString: rawSel),
               decodedProfiles.contains(where: { $0.id == selID }) {
                self.selectedCustomHTTPProfileID = selID
            } else {
                self.selectedCustomHTTPProfileID = nil
            }
        } else if !loadedCustom.urlTemplate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            // Migrate legacy single custom HTTP config into the first saved profile seamlessly
            self.savedCustomHTTPProfiles = [loadedCustom]
            self.selectedCustomHTTPProfileID = loadedCustom.id
            if let data = try? JSONEncoder().encode([loadedCustom]) {
                defaults.set(data, forKey: Keys.customHTTPProfilesJSON)
            }
            defaults.set(loadedCustom.id.uuidString, forKey: Keys.customHTTPSelectedID)
        } else {
            self.savedCustomHTTPProfiles = []
            self.selectedCustomHTTPProfileID = nil
        }
        if defaults.object(forKey: Keys.autoFallback) == nil {
            self.autoFallbackToSystem = true
        } else {
            self.autoFallbackToSystem = defaults.bool(forKey: Keys.autoFallback)
        }
        self.dualVoiceEnabled = defaults.bool(forKey: Keys.dualVoiceEnabled)
        self.systemDialogueVoiceID = defaults.string(forKey: Keys.systemDialogueVoiceID) ?? ""
        self.edgeDialogueVoiceID = defaults.string(forKey: Keys.edgeDialogueVoiceID) ?? ""
        self.openAIDialogueVoice = defaults.string(forKey: Keys.openAIDialogueVoice) ?? ""
        let storedScale = defaults.object(forKey: Keys.dialogueRateScale) as? Double ?? 1.0
        self.dialogueRateScale = min(max(storedScale, 0.5), 2.0)
    }

    var snapshot: TTSEngineConfigSnapshot {
        TTSEngineConfigSnapshot(
            activeEngine: activeEngine,
            edgeVoiceID: edgeVoiceID,
            openAIBaseURL: openAIBaseURL,
            openAIAPIKey: openAIAPIKey,
            openAIModel: openAIModel,
            openAIVoice: openAIVoice,
            openAIResponseFormat: openAIResponseFormat,
            customHTTP: customHTTP,
            autoFallbackToSystem: autoFallbackToSystem,
            credentialFailure: credentialState.readFailure,
            dualVoiceEnabled: dualVoiceEnabled,
            systemDialogueVoiceID: systemDialogueVoiceID,
            edgeDialogueVoiceID: edgeDialogueVoiceID,
            openAIDialogueVoice: openAIDialogueVoice,
            dialogueRateScale: dialogueRateScale
        )
    }

    var activeVoiceShortLabel: String {
        switch activeEngine {
        case .system:
            return "系统"
        case .edgeTTS:
            if let preset = edgeVoices.first(where: { $0.id == edgeVoiceID }) {
                return "Edge · \(preset.displayName)"
            }
            return "Edge"
        case .openAICompat:
            let tail = openAIVoice.components(separatedBy: ":").last ?? openAIVoice
            let clean = tail.trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? "AI 语音" : "AI · \(clean)"
        case .customHTTP:
            let name = customHTTP.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? "自定义接口" : name
        }
    }

    func applyOpenAIPreset(_ preset: OpenAITTSPreset) {
        openAIBaseURL = preset.baseURL
        openAIModel = preset.model
        openAIVoice = preset.voice
    }

    // MARK: - Multi-Profile Custom HTTP Audio Endpoints

    var selectedCustomHTTPProfile: CustomHTTPTTSConfig? {
        guard let id = selectedCustomHTTPProfileID else { return nil }
        return savedCustomHTTPProfiles.first(where: { $0.id == id })
    }

    var hasUnsavedCustomHTTPChanges: Bool {
        let trimmedURL = customHTTP.urlTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedURL.isEmpty else { return false }
        guard let selected = selectedCustomHTTPProfile else { return true }
        return !selected.hasSameParameters(as: customHTTP)
    }

    /// Saves the active custom HTTP editor config: updates the selected saved profile in place,
    /// or appends a new saved profile when editing a new draft.
    @discardableResult
    func saveCurrentCustomHTTPProfile() -> (profile: CustomHTTPTTSConfig, isNew: Bool)? {
        let normalized = normalizedCustomHTTP(customHTTP)
        guard !normalized.urlTemplate.isEmpty else { return nil }

        if let selID = selectedCustomHTTPProfileID,
           let idx = savedCustomHTTPProfiles.firstIndex(where: { $0.id == selID }) {
            var updated = normalized
            updated.id = selID
            savedCustomHTTPProfiles[idx] = updated
            customHTTP = updated
            return (updated, false)
        }

        var created = normalized
        created.id = UUID()
        savedCustomHTTPProfiles.append(created)
        selectedCustomHTTPProfileID = created.id
        customHTTP = created
        return (created, true)
    }

    /// Saves a duplicate copy of the current custom HTTP config as an independent new profile.
    @discardableResult
    func saveCurrentCustomHTTPAsNewProfile() -> CustomHTTPTTSConfig? {
        var created = normalizedCustomHTTP(customHTTP)
        guard !created.urlTemplate.isEmpty else { return nil }

        created.id = UUID()
        created.name = uniqueProfileName(basedOn: created.name)
        savedCustomHTTPProfiles.append(created)
        selectedCustomHTTPProfileID = created.id
        customHTTP = created
        return created
    }

    func selectCustomHTTPProfile(_ profile: CustomHTTPTTSConfig) {
        selectedCustomHTTPProfileID = profile.id
        customHTTP = profile
    }

    func createNewCustomHTTPDraft() {
        selectedCustomHTTPProfileID = nil
        customHTTP = CustomHTTPTTSConfig()
    }

    func deleteCustomHTTPProfile(id: UUID) {
        guard let idx = savedCustomHTTPProfiles.firstIndex(where: { $0.id == id }) else { return }
        savedCustomHTTPProfiles.remove(at: idx)
        if selectedCustomHTTPProfileID == id {
            if let fallback = savedCustomHTTPProfiles.first {
                selectCustomHTTPProfile(fallback)
            } else {
                selectedCustomHTTPProfileID = nil
            }
        }
    }

    /// Imports one or multiple Legado `httpTTS` JSON entries into `savedCustomHTTPProfiles`
    /// without overwriting unrelated existing profiles, and activates the first imported profile.
    @discardableResult
    func importLegadoHttpTTSProfiles(_ raw: String) -> [CustomHTTPTTSConfig] {
        let parsedList = CustomHTTPTTSConfig.parseLegadoHttpTTSList(raw).map(normalizedCustomHTTP(_:))
        guard !parsedList.isEmpty else { return [] }

        var imported: [CustomHTTPTTSConfig] = []
        for item in parsedList {
            if let existingIdx = savedCustomHTTPProfiles.firstIndex(where: {
                $0.name == item.name && $0.urlTemplate == item.urlTemplate
            }) {
                var updated = item
                updated.id = savedCustomHTTPProfiles[existingIdx].id
                savedCustomHTTPProfiles[existingIdx] = updated
                imported.append(updated)
            } else {
                var fresh = item
                fresh.id = UUID()
                savedCustomHTTPProfiles.append(fresh)
                imported.append(fresh)
            }
        }

        if let first = imported.first {
            selectCustomHTTPProfile(first)
        }
        return imported
    }

    private func normalizedCustomHTTP(_ raw: CustomHTTPTTSConfig) -> CustomHTTPTTSConfig {
        var out = raw
        out.urlTemplate = raw.urlTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedName = raw.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedName.isEmpty {
            let host = URL(string: out.urlTemplate)?.host ?? ""
            out.name = host.isEmpty ? "自定义语音接口" : host
        } else {
            out.name = trimmedName
        }
        let m = raw.method.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        out.method = m.isEmpty ? "POST" : m
        return out
    }

    private func uniqueProfileName(basedOn base: String) -> String {
        let existingNames = Set(savedCustomHTTPProfiles.map(\.name))
        if !existingNames.contains(base) { return base }
        var n = 2
        while existingNames.contains("\(base) (\(n))") {
            n += 1
        }
        return "\(base) (\(n))"
    }
}
