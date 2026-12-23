import Foundation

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

    static let qingyueHTMLMarker = "@qysg-html:\n"

    /// Full Legado 3.0 `httpTTS` runtime fields so `@js:`/`<js>`, `loginUi` voice switchers,
    /// `loginUrl` scripts, `jsLib`, and `source.getLoginHeader()` / `source.getVariable()` work natively.
    var loginUrl: String = ""
    var loginUi: String = ""
    var jsLib: String = ""
    var contentType: String = ""
    var sourceKey: String = ""
    /// Full HTML+JS document for QingYueShiGuang (`轻悦时光`) `flutter_inappwebview` TTS sources.
    var htmlScript: String = ""

    var isQingYueHTMLScript: Bool {
        !htmlScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var isLegadoJSScript: Bool {
        let t = urlTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.hasPrefix("@js:") || (t.contains("<js>") && t.contains("</js>"))
    }

    var hasLoginConfig: Bool {
        isQingYueHTMLScript
            || !loginUi.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !loginUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var effectiveSourceKey: String {
        let k = sourceKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !k.isEmpty { return k }
        if isQingYueHTMLScript {
            let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmedName.isEmpty ? "qysgTTS:\(id.uuidString)" : "qysgTTS:\(trimmedName)"
        }
        return "httpTTS:\(id.uuidString)"
    }

    /// Bridges this `httpTTS` / QingYue HTML TTS profile into a `LegadoBookSource` so `LegadoJSSandbox`,
    /// `QingYueTTSRuntimePool`, and `BookSourceLoginView` execute its login panel seamlessly.
    func asLegadoBookSource() -> LegadoBookSource {
        let bridgedLoginURL: String? = {
            if isQingYueHTMLScript {
                return Self.qingyueHTMLMarker + htmlScript
            }
            return loginUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : loginUrl
        }()
        return LegadoBookSource(
            bookSourceUrl: effectiveSourceKey,
            bookSourceName: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "自定义语音接口" : name,
            bookSourceType: 1,
            enabled: true,
            enabledCookieJar: true,
            header: headersJSON.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : headersJSON,
            jsLib: jsLib.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : jsLib,
            loginUrl: bridgedLoginURL,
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
        sourceKey: String = "",
        htmlScript: String = ""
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
        self.htmlScript = htmlScript
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, method, urlTemplate, headersJSON, bodyTemplate, voiceName, responseMode, jsonFieldPath
        case loginUrl, loginUi, jsLib, contentType, sourceKey, htmlScript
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
        self.htmlScript = try c.decodeIfPresent(String.self, forKey: .htmlScript) ?? ""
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
            && htmlScript == other.htmlScript
    }

    /// Parses standard Legado `httpTTS` JSON AND QingYueShiGuang (`轻悦时光`) HTML+JS TTS JSON
    /// (single object, array, or concatenated JSON arrays `[...][...]`).
    static func parseLegadoHttpTTSList(_ raw: String) -> [CustomHTTPTTSConfig] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let dicts = decodeTopLevelJSONDictionaries(from: trimmed)
        return dicts.compactMap(parseLegadoHttpTTSDict(_:))
    }

    private static func decodeTopLevelJSONDictionaries(from trimmed: String) -> [[String: Any]] {
        if let data = trimmed.data(using: .utf8),
           let parsed = try? JSONSerialization.jsonObject(with: data) {
            if let obj = parsed as? [String: Any] { return [obj] }
            if let arr = parsed as? [[String: Any]] { return arr }
        }
        // Fallback: split concatenated top-level JSON values (e.g. `[...][...]`) cleanly outside strings.
        var segments: [String] = []
        var depth = 0
        var inString = false
        var escaped = false
        var startIdx: String.Index?
        var idx = trimmed.startIndex
        while idx < trimmed.endIndex {
            let ch = trimmed[idx]
            if inString {
                if escaped { escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == "\"" { inString = false }
            } else {
                if ch == "\"" {
                    inString = true
                } else if ch == "[" || ch == "{" {
                    if depth == 0 { startIdx = idx }
                    depth += 1
                } else if ch == "]" || ch == "}" {
                    depth -= 1
                    if depth == 0, let s = startIdx {
                        segments.append(String(trimmed[s...idx]))
                        startIdx = nil
                    } else if depth < 0 {
                        break
                    }
                }
            }
            idx = trimmed.index(after: idx)
        }
        guard segments.count > 1 else { return [] }
        var out: [[String: Any]] = []
        for seg in segments {
            guard let data = seg.data(using: .utf8),
                  let parsed = try? JSONSerialization.jsonObject(with: data) else { continue }
            if let obj = parsed as? [String: Any] { out.append(obj) }
            else if let arr = parsed as? [[String: Any]] { out.append(contentsOf: arr) }
        }
        return out
    }

    /// Parses the first valid entry from Legado `httpTTS` or QingYue HTML TTS JSON.
    static func parseLegadoHttpTTSJSON(_ raw: String) -> CustomHTTPTTSConfig? {
        parseLegadoHttpTTSList(raw).first
    }

    private static func parseLegadoHttpTTSDict(_ dict: [String: Any]) -> CustomHTTPTTSConfig? {
        // QingYueShiGuang (`轻悦时光`) HTML+JS TTS format: `{ "name": "...", "html": "<!DOCTYPE html>...<script>...getttsurl...", "login": true }`
        if let rawHTML = dict["html"] as? String {
            let trimmedHTML = rawHTML.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedHTML.isEmpty && (trimmedHTML.contains("<script") || trimmedHTML.contains("getttsurl")) {
                var config = CustomHTTPTTSConfig()
                let resolvedName = (dict["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                config.name = (resolvedName?.isEmpty == false) ? resolvedName! : "轻悦语音音源"
                config.htmlScript = trimmedHTML
                config.urlTemplate = "qysg://\(config.name)"
                config.method = "POST"
                config.bodyTemplate = ""
                config.headersJSON = ""
                config.sourceKey = "qysgTTS:\(config.name)"
                return config
            }
        }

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
