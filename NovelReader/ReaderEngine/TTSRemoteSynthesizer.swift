import Foundation

enum TTSSynthesisError: LocalizedError, Sendable {
    case invalidConfiguration(String)
    case networkFailure(String)
    case emptyAudio(String)
    case protocolError(String)

    var errorDescription: String? {
        switch self {
        case .invalidConfiguration(let msg): return msg
        case .networkFailure(let msg): return msg
        case .emptyAudio(let msg): return msg
        case .protocolError(let msg): return msg
        }
    }
}

// MARK: - Unified Remote Audio Synthesizer

protocol EdgeTTSSocket: AnyObject, Sendable {
    var handshakeResponse: HTTPURLResponse? { get }
    func resume()
    func close()
    func send(_ message: URLSessionWebSocketTask.Message) async throws
    func receive() async throws -> URLSessionWebSocketTask.Message
}

extension URLSessionWebSocketTask: EdgeTTSSocket {
    var handshakeResponse: HTTPURLResponse? { response as? HTTPURLResponse }
    func close() { cancel(with: .goingAway, reason: nil) }
}

private struct EdgeClockCorrectionRequired: LocalizedError {
    let underlying: any Error
    var errorDescription: String? { underlying.localizedDescription }
}

enum TTSRemoteSynthesizer {
    static func synthesize(
        text: String,
        rateMultiplier: Double,
        config: TTSEngineConfigSnapshot,
        session: URLSession = .shared
    ) async throws -> Data {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            throw TTSSynthesisError.emptyAudio("朗读内容为空")
        }

        switch config.activeEngine {
        case .system:
            throw TTSSynthesisError.invalidConfiguration("系统离线语音由 AVSpeechSynthesizer 直接驱动")
        case .edgeTTS:
            return try await synthesizeEdgeTTS(
                text: clean,
                voice: config.edgeVoiceID,
                rateMultiplier: rateMultiplier,
                session: session
            )
        case .openAICompat:
            return try await synthesizeOpenAICompat(
                text: clean,
                rateMultiplier: rateMultiplier,
                config: config,
                session: session
            )
        case .customHTTP:
            return try await synthesizeCustomHTTP(
                text: clean,
                rateMultiplier: rateMultiplier,
                config: config.customHTTP,
                session: session
            )
        }
    }

    // MARK: - 1. Microsoft Edge TTS WebSocket Engine

    static func synthesizeEdgeTTS(
        text: String,
        voice: String,
        rateMultiplier: Double,
        session: URLSession = .shared,
        makeSocket: (@Sendable (URLRequest) -> any EdgeTTSSocket)? = nil
    ) async throws -> Data {
        let factory: @Sendable (URLRequest) -> any EdgeTTSSocket = makeSocket ?? { session.webSocketTask(with: $0) }
        do {
            return try await performEdgeTTSAttempt(text: text, voice: voice, rateMultiplier: rateMultiplier, makeSocket: factory)
        } catch is EdgeClockCorrectionRequired {
            try Task.checkCancellation()
            return try await performEdgeTTSAttempt(text: text, voice: voice, rateMultiplier: rateMultiplier, makeSocket: factory)
        }
    }

    private static func performEdgeTTSAttempt(
        text: String,
        voice: String,
        rateMultiplier: Double,
        makeSocket: @Sendable (URLRequest) -> any EdgeTTSSocket
    ) async throws -> Data {
        let connID = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let secMSGEC = EdgeTTSDRM.generateSecMSGECv2()
        let urlStr = "wss://\(EdgeTTSDRM.baseURL)/edge/v1?TrustedClientToken=\(EdgeTTSDRM.trustedClientToken)&ConnectionId=\(connID)&Sec-MS-GEC=\(secMSGEC)&Sec-MS-GEC-Version=\(EdgeTTSDRM.secMSGECVersion)"

        guard let url = URL(string: urlStr) else {
            throw TTSSynthesisError.invalidConfiguration("Edge TTS 连接地址无效")
        }

        var request = URLRequest(url: url, timeoutInterval: 18)
        request.setValue("no-cache", forHTTPHeaderField: "Pragma")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue("chrome-extension://jdiccldimpdaibmpdkjnbmckianbfold", forHTTPHeaderField: "Origin")
        request.setValue(
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/\(EdgeTTSDRM.chromiumMajorVersion).0.0.0 Safari/537.36 Edg/\(EdgeTTSDRM.chromiumMajorVersion).0.0.0",
            forHTTPHeaderField: "User-Agent"
        )
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        request.setValue("muid=\(EdgeTTSDRM.generateMUID());", forHTTPHeaderField: "Cookie")

        let task = makeSocket(request)
        defer { task.close() }

        let timestamp = edgeDateString()
        let configPayload =
            "X-Timestamp:\(timestamp)\r\n" +
            "Content-Type:application/json; charset=utf-8\r\n" +
            "Path:speech.config\r\n\r\n" +
            #"{"context":{"synthesis":{"audio":{"metadataoptions":{"sentenceBoundaryEnabled":"false","wordBoundaryEnabled":"false"},"outputFormat":"audio-24khz-48kbitrate-mono-mp3"}}}}"# +
            "\r\n"

        let requestID = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let ratePct = Int(((min(max(rateMultiplier, 0.5), 2.0) - 1.0) * 100.0).rounded())
        let rateStr = ratePct >= 0 ? "+\(ratePct)%" : "\(ratePct)%"
        let escaped = sanitizeAndEscapeSSML(text)
        let ssml =
            "<speak version='1.0' xmlns='http://www.w3.org/2001/10/synthesis' xml:lang='en-US'>" +
            "<voice name='\(voice.isEmpty ? "zh-CN-XiaoxiaoNeural" : voice)'>" +
            "<prosody pitch='+0Hz' rate='\(rateStr)' volume='+0%'>\(escaped)</prosody>" +
            "</voice></speak>"
        let ssmlPayload =
            "X-RequestId:\(requestID)\r\n" +
            "Content-Type:application/ssml+xml\r\n" +
            "X-Timestamp:\(timestamp)Z\r\n" +
            "Path:ssml\r\n\r\n" +
            ssml

        return try await withTaskCancellationHandler {
            do {
                try Task.checkCancellation()
                task.resume()
                try await task.send(.string(configPayload))
                try Task.checkCancellation()
                try await task.send(.string(ssmlPayload))
                try Task.checkCancellation()
                var audioBuffer = Data()
                audioBuffer.reserveCapacity(32_768)
                while true {
                    try Task.checkCancellation()
                    let message = try await task.receive()
                    try Task.checkCancellation()
                    switch message {
                    case .string(let textMessage):
                        if textMessage.contains("Path:turn.end") {
                            guard !audioBuffer.isEmpty else {
                                throw TTSSynthesisError.emptyAudio("Edge TTS 未返回音频数据")
                            }
                            try Task.checkCancellation()
                            return audioBuffer
                        }
                    case .data(let data):
                        guard data.count >= 2 else { continue }
                        let headerLength = Int(data[0]) << 8 | Int(data[1])
                        let payloadStart = headerLength + 2
                        guard payloadStart < data.count,
                              let header = String(data: data[2..<payloadStart], encoding: .utf8),
                              header.contains("Path:audio") else { continue }
                        audioBuffer.append(data[payloadStart...])
                    @unknown default:
                        break
                    }
                }
            } catch {
                try Task.checkCancellation()
                let native = error as NSError
                if error is CancellationError || (native.domain == NSURLErrorDomain && native.code == NSURLErrorCancelled) {
                    throw CancellationError()
                }
                if native.domain == NSURLErrorDomain && native.code == NSURLErrorTimedOut { throw error }
                if let response = task.handshakeResponse, response.statusCode == 403,
                   let date = response.value(forHTTPHeaderField: "Date"),
                   EdgeTTSDRM.adjustClockSkew(fromServerDateHeader: date) {
                    throw EdgeClockCorrectionRequired(underlying: error)
                }
                throw error
            }
        } onCancel: {
            task.close()
        }
    }

    static func fetchOnlineEdgeChineseVoices(session: URLSession = .shared) async throws -> [EdgeVoicePreset] {
        let secMSGEC = EdgeTTSDRM.generateSecMSGECv2()
        let urlStr = "https://\(EdgeTTSDRM.baseURL)/voices/list?trustedclienttoken=\(EdgeTTSDRM.trustedClientToken)&Sec-MS-GEC=\(secMSGEC)&Sec-MS-GEC-Version=\(EdgeTTSDRM.secMSGECVersion)"
        guard let url = URL(string: urlStr) else {
            throw TTSSynthesisError.invalidConfiguration("Edge 音色列表地址无效")
        }

        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue(
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/\(EdgeTTSDRM.chromiumMajorVersion).0.0.0 Safari/537.36 Edg/\(EdgeTTSDRM.chromiumMajorVersion).0.0.0",
            forHTTPHeaderField: "User-Agent"
        )
        req.setValue("muid=\(EdgeTTSDRM.generateMUID());", forHTTPHeaderField: "Cookie")

        let (data, resp) = try await session.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            if let serverDate = http.value(forHTTPHeaderField: "Date") {
                EdgeTTSDRM.adjustClockSkew(fromServerDateHeader: serverDate)
            }
            throw TTSSynthesisError.networkFailure("拉取 Edge 音色失败 (HTTP \(http.statusCode))")
        }

        struct RawEdgeVoice: Decodable {
            let ShortName: String
            let FriendlyName: String?
            let Gender: String?
            let Locale: String
        }

        let decoded = try JSONDecoder().decode([RawEdgeVoice].self, from: data)
        let chinese = decoded.filter { $0.Locale.lowercased().hasPrefix("zh") }
        let knownNames = Dictionary(uniqueKeysWithValues: EdgeVoicePreset.builtInChinese.map { ($0.id, $0) })

        return chinese.map { item in
            if let curated = knownNames[item.ShortName] {
                return curated
            }
            let rawName = item.ShortName.components(separatedBy: "-").last?
                .replacingOccurrences(of: "Neural", with: "") ?? item.ShortName
            let gender = item.Gender == "Female" ? "女声" : (item.Gender == "Male" ? "男声" : "神经音色")
            return EdgeVoicePreset(
                id: item.ShortName,
                displayName: rawName,
                styleNote: "\(item.Locale) · \(gender)",
                locale: item.Locale
            )
        }
    }

    // MARK: - 2. OpenAI-Compatible AI TTS Engine (`/v1/audio/speech`)

    static func synthesizeOpenAICompat(
        text: String,
        rateMultiplier: Double,
        config: TTSEngineConfigSnapshot,
        session: URLSession = .shared
    ) async throws -> Data {
        let endpoint = resolveOpenAISpeechURL(baseURL: config.openAIBaseURL)
        guard let url = URL(string: endpoint) else {
            throw TTSSynthesisError.invalidConfiguration("AI 语音接口地址格式无效，请检查 Base URL")
        }

        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let error = config.credentialFailure { throw error }
        let trimmedKey = config.openAIAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedKey.isEmpty {
            request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
        }

        let payload: [String: Any] = [
            "model": config.openAIModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "gpt-4o-mini-tts" : config.openAIModel.trimmingCharacters(in: .whitespacesAndNewlines),
            "input": text,
            "voice": config.openAIVoice.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "alloy" : config.openAIVoice.trimmingCharacters(in: .whitespacesAndNewlines),
            "response_format": config.openAIResponseFormat.isEmpty ? "mp3" : config.openAIResponseFormat,
            "speed": min(max(rateMultiplier, 0.25), 4.0)
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw TTSSynthesisError.networkFailure("AI 语音接口未返回有效 HTTP 响应")
        }
        guard (200...299).contains(http.statusCode) else {
            let detail = extractServerErrorMessage(from: data) ?? "HTTP \(http.statusCode)"
            throw TTSSynthesisError.networkFailure("AI 语音接口报错：\(detail)")
        }
        guard data.count > 128 else {
            throw TTSSynthesisError.emptyAudio("AI 语音接口返回音频为空")
        }
        return data
    }

    static func resolveOpenAISpeechURL(baseURL: String) -> String {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmed.isEmpty else { return "" }
        if trimmed.hasSuffix("/audio/speech") {
            return trimmed
        }
        if trimmed.hasSuffix("/v1") {
            return "\(trimmed)/audio/speech"
        }
        return "\(trimmed)/v1/audio/speech"
    }

    // MARK: - Edge Helpers

    private static let edgeDateLock = NSLock()
    private nonisolated(unsafe) static let edgeDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE MMM dd yyyy HH:mm:ss 'GMT+0000 (Coordinated Universal Time)'"
        return formatter
    }()

    private static func edgeDateString() -> String {
        edgeDateLock.lock()
        defer { edgeDateLock.unlock() }
        return edgeDateFormatter.string(from: Date())
    }

    /// Single-pass control-character sanitization and XML entity escaping for Edge SSML.
    private static func sanitizeAndEscapeSSML(_ input: String) -> String {
        var result = ""
        result.reserveCapacity(input.utf8.count + 16)
        for scalar in input.unicodeScalars {
            let v = scalar.value
            if (v <= 8) || (v >= 11 && v <= 12) || (v >= 14 && v <= 31) {
                result.append(" ")
            } else {
                switch scalar {
                case "&": result.append("&amp;")
                case "<": result.append("&lt;")
                case ">": result.append("&gt;")
                case "\"": result.append("&quot;")
                case "'": result.append("&apos;")
                default: result.unicodeScalars.append(scalar)
                }
            }
        }
        return result
    }
}
