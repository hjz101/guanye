import Foundation

extension TTSRemoteSynthesizer {
    // MARK: - 3. Custom HTTP Audio Engine (Legado httpTTS Compatible)

    static func synthesizeCustomHTTP(
        text: String,
        rateMultiplier: Double,
        config: CustomHTTPTTSConfig,
        session: URLSession = .shared,
        store: LegadoRuntimeStore = .shared
    ) async throws -> Data {
        if config.isQingYueHTMLScript {
            return try await QingYueTTSRuntimePool.shared.synthesize(
                text: text,
                rateMultiplier: rateMultiplier,
                config: config,
                session: session,
                store: store
            )
        }

        let rawTemplate = config.urlTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawTemplate.isEmpty else {
            throw TTSSynthesisError.invalidConfiguration("请先填写自定义音频接口 URL 模板")
        }

        let clampedRate = min(max(rateMultiplier, 0.5), 2.0)
        let legadoSpeed = Int((clampedRate * 10.0).rounded())
        let cleanSpeakText = text
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let jsSource = config.asLegadoBookSource()
        let jsConfig = LegadoJSContextConfig(
            source: jsSource,
            baseUrl: jsSource.bookSourceUrl,
            speakText: cleanSpeakText,
            speakSpeed: legadoSpeed,
            store: store,
            session: session
        )

        var request: URLRequest
        if config.isLegadoJSScript {
            // Full Legado 3.0 `@js:` / `<js>...</js>` dynamic httpTTS script
            let scriptBody: String
            if rawTemplate.range(of: "@js:", options: [.caseInsensitive, .anchored]) != nil {
                scriptBody = String(rawTemplate.dropFirst(4))
            } else if let s = rawTemplate.range(of: "<js>", options: [.caseInsensitive]),
                      let e = rawTemplate.range(of: "</js>", options: [.caseInsensitive], range: s.upperBound..<rawTemplate.endIndex) {
                scriptBody = String(rawTemplate[s.upperBound..<e.lowerBound])
            } else {
                scriptBody = rawTemplate
            }

            let evaluatedSpec = try await LegadoJSSandbox.evaluateAsync(
                script: scriptBody,
                result: cleanSpeakText,
                config: jsConfig
            ).trimmingCharacters(in: .whitespacesAndNewlines)

            guard !evaluatedSpec.isEmpty else {
                throw TTSSynthesisError.invalidConfiguration("自定义音频 JS 脚本未返回有效请求地址")
            }

            request = try buildRequestFromEvaluatedLegadoSpec(
                evaluatedSpec,
                fallbackHeadersJSON: config.headersJSON
            )
        } else {
            // Template mode: supports classic placeholders (`{{speakText}}`, `{{speakSpeed}}`, `{{voice}}`)
            // AND arbitrary Legado JS expressions (`{{encodeURIComponent(speakText)}}`, `{{java.encodeURI(...)}}`, `{{(speakSpeed + 5) / 10 + 4}}`)
            let renderedURLStr = try await renderTemplateWithJS(
                rawTemplate,
                text: cleanSpeakText,
                rateMultiplier: clampedRate,
                voice: config.voiceName,
                forURL: true,
                escapeJSON: false,
                jsConfig: jsConfig
            ).trimmingCharacters(in: .whitespacesAndNewlines)

            guard let url = URL(string: renderedURLStr) else {
                throw TTSSynthesisError.invalidConfiguration("渲染后的自定义音频 URL 无效：\(renderedURLStr)")
            }

            request = URLRequest(url: url, timeoutInterval: 30)
            let method = config.method.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            request.httpMethod = method.isEmpty ? "GET" : method

            applyHeadersJSON(config.headersJSON, to: &request)

            if request.httpMethod != "GET" && request.httpMethod != "HEAD" {
                let bodyTpl = config.bodyTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
                if !bodyTpl.isEmpty {
                    let isJSONBody = bodyTpl.hasPrefix("{") || bodyTpl.hasPrefix("[")
                    let renderedBody = try await renderTemplateWithJS(
                        bodyTpl,
                        text: cleanSpeakText,
                        rateMultiplier: clampedRate,
                        voice: config.voiceName,
                        forURL: !isJSONBody && (request.value(forHTTPHeaderField: "Content-Type")?.contains("x-www-form-urlencoded") ?? false),
                        escapeJSON: isJSONBody,
                        jsConfig: jsConfig
                    )
                    request.httpBody = renderedBody.data(using: .utf8)
                    if request.value(forHTTPHeaderField: "Content-Type") == nil {
                        request.setValue(
                            isJSONBody ? "application/json; charset=utf-8" : "application/x-www-form-urlencoded; charset=utf-8",
                            forHTTPHeaderField: "Content-Type"
                        )
                    }
                }
            }
        }

        guard let reqURL = request.url,
              let reqScheme = reqURL.scheme?.lowercased(),
              (reqScheme == "http" || reqScheme == "https"),
              WebArticleImporter.isAllowedBookSourceURL(reqURL, sourceBaseURL: config.urlTemplate) else {
            throw TTSSynthesisError.invalidConfiguration("已拦截不安全或非 HTTP(S) 的自定义音频请求地址")
        }

        if request.value(forHTTPHeaderField: "User-Agent") == nil {
            request.setValue(LegadoNetwork.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        }

        let maxCustomAudioBytes = 15 * 1024 * 1024
        let redirectDelegate = WebArticleImporter.SafeRedirectDelegate(sourceBaseURL: config.urlTemplate)
        let (data, response) = try await session.data(for: request, delegate: redirectDelegate)
        if redirectDelegate.didBlockRedirect {
            throw TTSSynthesisError.invalidConfiguration("已拦截自定义音频接口的不安全重定向")
        }
        guard data.count <= maxCustomAudioBytes else {
            throw TTSSynthesisError.protocolError("自定义音频接口响应超过 15 MB 上限")
        }
        guard let http = response as? HTTPURLResponse else {
            throw TTSSynthesisError.networkFailure("自定义音频接口无有效 HTTP 响应")
        }
        guard (200...299).contains(http.statusCode) else {
            let detail = extractServerErrorMessage(from: data) ?? "HTTP \(http.statusCode)"
            throw TTSSynthesisError.networkFailure("自定义音频接口报错：\(detail)")
        }

        return try await decodeCustomAudioResponse(
            data: data,
            contentType: http.value(forHTTPHeaderField: "Content-Type") ?? config.contentType,
            mode: config.responseMode,
            jsonFieldPath: config.jsonFieldPath,
            session: session,
            sourceBaseURL: config.urlTemplate
        )
    }

    private static func buildRequestFromEvaluatedLegadoSpec(
        _ spec: String,
        fallbackHeadersJSON: String
    ) throws -> URLRequest {
        let (rawURL, option) = LegadoNetwork.parseURLSpec(spec)
        let targetStr = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: targetStr)
            ?? targetStr.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed).flatMap(URL.init(string:)) else {
            throw TTSSynthesisError.invalidConfiguration("JS 生成的音频地址无效：\(targetStr)")
        }

        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = (option?.method ?? (option?.body != nil ? "POST" : "GET")).uppercased()

        applyHeadersJSON(fallbackHeadersJSON, to: &request)
        if let headers = option?.headers {
            for (k, v) in headers where !v.isEmpty {
                request.setValue(v, forHTTPHeaderField: k)
                if k.caseInsensitiveCompare("Cookie") == .orderedSame {
                    request.httpShouldHandleCookies = false
                }
            }
        }

        if let body = option?.body, !body.isEmpty {
            let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
            let isJSON = trimmedBody.hasPrefix("{") || trimmedBody.hasPrefix("[")
            let normalizedBody: String = isJSON ? body : normalizeFormEncodedBodyIfNeeded(body)
            request.httpBody = normalizedBody.data(using: .utf8)
            if request.value(forHTTPHeaderField: "Content-Type") == nil {
                request.setValue(
                    isJSON ? "application/json; charset=utf-8" : "application/x-www-form-urlencoded; charset=utf-8",
                    forHTTPHeaderField: "Content-Type"
                )
            }
        }
        return request
    }

    /// URL-encodes raw non-ASCII or space/quote characters inside `key=value&...` form bodies
    /// generated by JS scripts that forgot `encodeURIComponent(speakText)`.
    private static func normalizeFormEncodedBodyIfNeeded(_ body: String) -> String {
        guard body.contains("=") else { return body }
        let needsEncoding = body.unicodeScalars.contains { scalar in
            !scalar.isASCII || scalar == " " || scalar == "\"" || scalar == "\n" || scalar == "\r"
        }
        guard needsEncoding else { return body }
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+?#/")
        return body
            .components(separatedBy: "&")
            .map { pair -> String in
                guard let eq = pair.firstIndex(of: "=") else { return pair }
                let k = String(pair[..<eq])
                let v = String(pair[pair.index(after: eq)...])
                let encV = v.addingPercentEncoding(withAllowedCharacters: allowed) ?? v
                return "\(k)=\(encV)"
            }
            .joined(separator: "&")
    }

    private static func applyHeadersJSON(_ rawJSON: String, to request: inout URLRequest) {
        let headerText = rawJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !headerText.isEmpty,
              let hData = headerText.data(using: .utf8),
              let hDict = try? JSONSerialization.jsonObject(with: hData) as? [String: Any] else {
            return
        }
        for (k, v) in hDict {
            request.setValue(String(describing: v), forHTTPHeaderField: k)
        }
    }

    /// Expands classic placeholders first, then evaluates any remaining `{{...}}` JS expressions
    /// (e.g. `{{encodeURIComponent(speakText)}}`, `{{java.encodeURI(java.encodeURI(speakText))}}`, `{{(speakSpeed + 5) / 10 + 4}}`).
    static func renderTemplateWithJS(
        _ template: String,
        text: String,
        rateMultiplier: Double,
        voice: String,
        forURL: Bool,
        escapeJSON: Bool = false,
        jsConfig: LegadoJSContextConfig
    ) async throws -> String {
        // Scan the ORIGINAL template so book prose substituted for {{text}} is never re-scanned as JS.
        let matches = extractBalancedTemplates(in: template)
        guard !matches.isEmpty else { return template }

        let clamped = min(max(rateMultiplier, 0.5), 2.0)
        let ratePct = Int(((clamped - 1.0) * 100.0).rounded())
        var strictQuery = CharacterSet.urlQueryAllowed
        strictQuery.remove(charactersIn: "&=+?#/")
        let encodedText = text.addingPercentEncoding(withAllowedCharacters: strictQuery) ?? text
        let encodedVoice = voice.addingPercentEncoding(withAllowedCharacters: strictQuery) ?? voice
        let textReplacement = forURL ? encodedText : (escapeJSON ? escapeJSONString(text) : text)
        let voiceReplacement = forURL ? encodedVoice : (escapeJSON ? escapeJSONString(voice) : voice)
        let builtins: [String: String] = [
            "urlEncode(speakText)": encodedText,
            "java.encodeURI(speakText)": encodedText,
            "speakText": textReplacement,
            "text": textReplacement,
            "speakSpeed": String(format: "%.2f", clamped),
            "legadoSpeed": String(Int((clamped * 10.0).rounded())),
            "ratePercent": ratePct >= 0 ? "+\(ratePct)%" : "\(ratePct)%",
            "voice": voiceReplacement
        ]
        var urlSafe = CharacterSet.urlQueryAllowed
        urlSafe.insert(charactersIn: "%&=+?#/:")

        var session: LegadoJSSandbox.LegadoJSSession?
        var out = ""
        var cursor = template.startIndex
        for match in matches {
            out += template[cursor..<match.range.lowerBound]
            cursor = match.range.upperBound
            let expr = match.expr.trimmingCharacters(in: .whitespacesAndNewlines)
            if expr.isEmpty { continue }
            if let built = builtins[expr] {
                out += built
                continue
            }
            if session == nil { session = try LegadoJSSandbox.LegadoJSSession(config: jsConfig) }
            let val = try session!.evaluate(script: expr, result: text, parseResultAsJSON: false)
            if escapeJSON {
                out += escapeJSONString(val)
            } else if forURL {
                out += val.addingPercentEncoding(withAllowedCharacters: urlSafe) ?? val
            } else {
                out += val
            }
        }
        out += template[cursor...]
        return out
    }

    private static func extractBalancedTemplates(in template: String) -> [(range: Range<String.Index>, expr: String)] {
        var results: [(Range<String.Index>, String)] = []
        var idx = template.startIndex
        while idx < template.endIndex {
            let next = template.index(after: idx)
            if next < template.endIndex && template[idx] == "{" && template[next] == "{" {
                let exprStart = template.index(after: next)
                var cur = exprStart
                var depth = 0
                var quote: Character?
                var foundEnd: String.Index?
                while cur < template.endIndex {
                    let ch = template[cur]
                    if let q = quote {
                        if ch == "\\" {
                            let afterEsc = template.index(after: cur)
                            if afterEsc < template.endIndex {
                                cur = template.index(after: afterEsc)
                                continue
                            }
                        }
                        if ch == q { quote = nil }
                    } else {
                        if ch == "'" || ch == "\"" || ch == "`" {
                            quote = ch
                        } else if ch == "{" {
                            depth += 1
                        } else if ch == "}" {
                            let nextCur = template.index(after: cur)
                            if depth == 0 && nextCur < template.endIndex && template[nextCur] == "}" {
                                foundEnd = cur
                                break
                            } else if depth > 0 {
                                depth -= 1
                            }
                        }
                    }
                    cur = template.index(after: cur)
                }
                if let end = foundEnd {
                    let fullEnd = template.index(end, offsetBy: 2)
                    results.append((idx..<fullEnd, String(template[exprStart..<end])))
                    idx = fullEnd
                    continue
                }
            }
            idx = next
        }
        return results
    }

    static func renderTemplate(
        _ template: String,
        text: String,
        rateMultiplier: Double,
        voice: String,
        forURL: Bool,
        escapeJSON: Bool = false
    ) -> String {
        let clamped = min(max(rateMultiplier, 0.5), 2.0)
        let speedStr = String(format: "%.2f", clamped)
        let legadoSpeed = String(Int((clamped * 10.0).rounded()))
        let ratePct = Int(((clamped - 1.0) * 100.0).rounded())
        let ratePctStr = ratePct >= 0 ? "+\(ratePct)%" : "\(ratePct)%"
        var strictQuery = CharacterSet.urlQueryAllowed
        strictQuery.remove(charactersIn: "&=+?#/")
        let encodedText = text.addingPercentEncoding(withAllowedCharacters: strictQuery) ?? text
        let encodedVoice = voice.addingPercentEncoding(withAllowedCharacters: strictQuery) ?? voice

        let textReplacement: String
        let voiceReplacement: String
        if forURL {
            textReplacement = encodedText
            voiceReplacement = encodedVoice
        } else if escapeJSON {
            textReplacement = escapeJSONString(text)
            voiceReplacement = escapeJSONString(voice)
        } else {
            textReplacement = text
            voiceReplacement = voice
        }

        var result = template
        result = result.replacingOccurrences(of: "{{urlEncode(speakText)}}", with: encodedText)
        result = result.replacingOccurrences(of: "{{java.encodeURI(speakText)}}", with: encodedText)
        result = result.replacingOccurrences(of: "{{speakText}}", with: textReplacement)
        result = result.replacingOccurrences(of: "{{text}}", with: textReplacement)
        result = result.replacingOccurrences(of: "{{speakSpeed}}", with: speedStr)
        result = result.replacingOccurrences(of: "{{legadoSpeed}}", with: legadoSpeed)
        result = result.replacingOccurrences(of: "{{ratePercent}}", with: ratePctStr)
        result = result.replacingOccurrences(of: "{{voice}}", with: voiceReplacement)
        return result
    }

    static func decodeCustomAudioResponse(
        data: Data,
        contentType: String,
        mode: CustomHTTPResponseMode,
        jsonFieldPath: String,
        session: URLSession,
        sourceBaseURL: String? = nil
    ) async throws -> Data {
        let maxCustomAudioBytes = 15 * 1024 * 1024
        guard data.count <= maxCustomAudioBytes else {
            throw TTSSynthesisError.protocolError("自定义音频接口响应超过 15 MB 上限")
        }
        let lowerCT = contentType.lowercased()
        let looksLikeJSON = lowerCT.contains("json") ||
            (data.first == UInt8(ascii: "{") || data.first == UInt8(ascii: "["))

        switch mode {
        case .rawAudio:
            guard data.count > 64 else {
                throw TTSSynthesisError.emptyAudio("自定义接口返回的音频数据过短")
            }
            return data

        case .jsonAudioURL:
            let audioURLStr = try extractStringField(from: data, path: jsonFieldPath, fallbackKeys: ["url", "audio_url", "audioUrl", "data"])
            return try await downloadAudioFromURL(audioURLStr, session: session, sourceBaseURL: sourceBaseURL)

        case .jsonBase64:
            let b64 = try extractStringField(from: data, path: jsonFieldPath, fallbackKeys: ["audio", "base64", "data", "content"])
            return try decodeBase64Audio(b64)

        case .auto:
            if !looksLikeJSON && data.count > 64 {
                return data
            }
            if looksLikeJSON,
               let field = try? extractStringField(
                   from: data,
                   path: jsonFieldPath,
                   fallbackKeys: ["audio_url", "audioUrl", "tts_url", "ttsUrl", "mp3", "url", "audio", "audio_data", "audioData", "speech", "base64", "data"]
               ) {
                let trimmed = field.trimmingCharacters(in: .whitespacesAndNewlines)
                let lowerTrimmed = trimmed.lowercased()
                if lowerTrimmed.hasPrefix("http://") || lowerTrimmed.hasPrefix("https://") {
                    return try await downloadAudioFromURL(trimmed, session: session, sourceBaseURL: sourceBaseURL)
                }
                if lowerTrimmed.hasPrefix("file://") {
                    throw TTSSynthesisError.invalidConfiguration("已拦截不安全的本地文件音频链接")
                }
                if let decoded = try? decodeBase64Audio(trimmed) {
                    return decoded
                }
            }
            if let serverErr = extractServerErrorMessage(from: data) {
                throw TTSSynthesisError.protocolError("接口返回非音频 JSON：\(serverErr)")
            }
            throw TTSSynthesisError.protocolError("无法解析自定义音频接口响应，请检查响应模式或 JSON 字段路径")
        }
    }

    private static func downloadAudioFromURL(
        _ urlStr: String,
        session: URLSession,
        sourceBaseURL: String? = nil
    ) async throws -> Data {
        guard let url = URL(string: urlStr.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https") else {
            throw TTSSynthesisError.protocolError("JSON 返回的音频链接无效或非 HTTP(S)：\(urlStr)")
        }
        let isAllowed: Bool
        if let sourceBaseURL {
            isAllowed = WebArticleImporter.isAllowedBookSourceURL(url, sourceBaseURL: sourceBaseURL)
        } else {
            isAllowed = WebArticleImporter.isSafePublicURL(url)
        }
        guard isAllowed else {
            throw TTSSynthesisError.invalidConfiguration("已拦截不安全的本地或私网音频下载链接：\(urlStr)")
        }
        let maxCustomAudioBytes = 15 * 1024 * 1024
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue(LegadoNetwork.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        let redirectDelegate = WebArticleImporter.SafeRedirectDelegate(sourceBaseURL: sourceBaseURL)
        let (audioData, resp) = try await session.data(for: request, delegate: redirectDelegate)
        if redirectDelegate.didBlockRedirect {
            throw TTSSynthesisError.invalidConfiguration("已拦截音频下载的不安全重定向")
        }
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            throw TTSSynthesisError.networkFailure("下载音频文件失败 (HTTP \(status))")
        }
        guard audioData.count <= maxCustomAudioBytes else {
            throw TTSSynthesisError.protocolError("下载的音频文件超过 15 MB 上限")
        }
        guard audioData.count > 64 else {
            throw TTSSynthesisError.emptyAudio("下载的音频文件为空")
        }
        return audioData
    }

    private static func decodeBase64Audio(_ raw: String) throws -> Data {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let comma = cleaned.range(of: ";base64,") {
            cleaned = String(cleaned[comma.upperBound...])
        }
        cleaned = cleaned.replacingOccurrences(of: "\n", with: "").replacingOccurrences(of: "\r", with: "")
        guard let decoded = Data(base64Encoded: cleaned), decoded.count > 64 else {
            throw TTSSynthesisError.protocolError("Base64 音频解码失败")
        }
        guard decoded.count <= 15 * 1024 * 1024 else {
            throw TTSSynthesisError.protocolError("Base64 音频体积超过 15 MB 上限")
        }
        return decoded
    }

    private static func extractStringField(from data: Data, path: String, fallbackKeys: [String]) throws -> String {
        guard let obj = try? JSONSerialization.jsonObject(with: data) else {
            throw TTSSynthesisError.protocolError("响应不是合法 JSON")
        }
        let cleanPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanPath.isEmpty {
            let parts = cleanPath.components(separatedBy: ".")
            var cursor: Any = obj
            for part in parts {
                if let dict = cursor as? [String: Any], let next = dict[part] {
                    cursor = next
                } else {
                    throw TTSSynthesisError.protocolError("JSON 中未找到字段路径：\(cleanPath)")
                }
            }
            if let str = cursor as? String, !str.isEmpty { return str }
        }

        if let dict = obj as? [String: Any] {
            for key in fallbackKeys {
                if let str = dict[key] as? String, !str.isEmpty { return str }
            }
            for nestedKey in ["data", "result", "payload"] {
                if let nested = dict[nestedKey] as? [String: Any] {
                    for key in fallbackKeys {
                        if let str = nested[key] as? String, !str.isEmpty { return str }
                    }
                }
            }
        }
        throw TTSSynthesisError.protocolError("JSON 中未找到音频字段，请手动指定 JSON 字段路径")
    }

    // MARK: - Helpers

    static func extractServerErrorMessage(from data: Data) -> String? {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let rawMsg: String? = {
                if let err = obj["error"] as? [String: Any], let m = err["message"] as? String, !m.isEmpty { return m }
                for key in ["message", "msg", "errmsg", "errMsg", "detail", "reason"] {
                    if let m = obj[key] as? String, !m.isEmpty { return m }
                }
                return nil
            }()
            let codeVal: String? = {
                if let c = obj["code"] { return "\(c)" }
                if let c = obj["errno"] { return "\(c)" }
                return nil
            }()
            if let rawMsg {
                let prefix = codeVal.map { "code \($0) · \(rawMsg)" } ?? rawMsg
                let lower = rawMsg.lowercased()
                let isAuthIssue = codeVal == "100004" || codeVal == "401" || codeVal == "403"
                    || lower.contains("权限") || lower.contains("过期") || lower.contains("登录")
                    || lower.contains("cookie") || lower.contains("token") || lower.contains("unauthorized")
                if isAuthIssue {
                    return "\(prefix)（该语音接口 Cookie/Token 已失效，请在听书引擎→接口配置中更新 Cookie 或换用其他语音）"
                }
                return prefix
            }
        }
        if let str = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !str.isEmpty {
            return String(str.prefix(160))
        }
        return nil
    }


    private static func escapeJSONString(_ input: String) -> String {
        input
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\t", with: "\\t")
    }
}
