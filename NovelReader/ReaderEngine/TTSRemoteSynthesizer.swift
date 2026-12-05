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

// MARK: - Microsoft Edge TTS v2 DRM (Bit-Exact Port of rany2/edge-tts drm.py)

enum EdgeTTSDRM {
    static let baseURL = "speech.platform.bing.com/consumer/speech/synthesize/readaloud"
    static let trustedClientToken = "6A5AA1D4EAFF4E9FB37E23D68491D6F4"
    static let chromiumFullVersion = "143.0.3650.75"
    static let chromiumMajorVersion = "143"
    static let secMSGECVersion = "2-\(chromiumFullVersion)"

    private static let winEpoch: Double = 11_644_473_600.0
    private static let sToNs: Double = 1e9

    private static let skewLock = NSLock()
    nonisolated(unsafe) private static var clockSkewSeconds: Double = 0.0

    static func adjustClockSkew(fromServerDateHeader dateStr: String) {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        guard let serverDate = formatter.date(from: dateStr) else { return }
        skewLock.lock()
        let currentClient = Date().timeIntervalSince1970 + clockSkewSeconds
        clockSkewSeconds += (serverDate.timeIntervalSince1970 - currentClient)
        skewLock.unlock()
    }

    static func currentAdjustedTimestamp() -> Double {
        skewLock.lock()
        let skew = clockSkewSeconds
        skewLock.unlock()
        return Date().timeIntervalSince1970 + skew
    }

    static func generateMUID() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        for i in 0..<16 {
            bytes[i] = UInt8.random(in: 0...255)
        }
        return bytes.map { String(format: "%02X", $0) }.joined()
    }

    static func generateSecMSGECv2(unixTimestamp: Double? = nil) -> String {
        var ticks = unixTimestamp ?? currentAdjustedTimestamp()
        ticks += winEpoch
        ticks -= ticks.truncatingRemainder(dividingBy: 300.0)
        ticks *= sToNs / 100.0
        let strToHash = String(format: "%.0f%@", ticks, trustedClientToken)
        let data = Array(strToHash.utf8)
        let digest = sha256Digest(data)
        let (w0, w1) = cs64Digest(data: data, digest: digest)

        var cs64Bytes = [UInt8]()
        cs64Bytes.reserveCapacity(8)
        cs64Bytes.append(UInt8(w0 & 0xFF))
        cs64Bytes.append(UInt8((w0 >> 8) & 0xFF))
        cs64Bytes.append(UInt8((w0 >> 16) & 0xFF))
        cs64Bytes.append(UInt8((w0 >> 24) & 0xFF))
        cs64Bytes.append(UInt8(w1 & 0xFF))
        cs64Bytes.append(UInt8((w1 >> 8) & 0xFF))
        cs64Bytes.append(UInt8((w1 >> 16) & 0xFF))
        cs64Bytes.append(UInt8((w1 >> 24) & 0xFF))

        let cs64Hex = cs64Bytes.map { String(format: "%02X", $0) }.joined()
        let shaHex = digest.map { String(format: "%02X", $0) }.joined()
        return "\(cs64Hex)-\(shaHex)"
    }

    // MARK: - Custom v2 SHA-256 + CS64 Constants & Primitives

    private static let sha256Initial: [UInt32] = [
        0x6A09E667, 0xBB67AE85, 0x3C6EF372, 0xA54FF53A,
        0x510E527F, 0x9B05688C, 0x1F83D9AB, 0x5BE0CD19
    ]

    private static let sha256State: [UInt32] = [
        0xFD9FBEA2, 0x91243CE7, 0xBE499094, 0xCD2E1E0A,
        0x6C006F49, 0x04BD35AB, 0xFEB0A7E4, 0x03EFFBD2
    ]

    private static let sha256Schedule: [UInt32] = [
        0xEB24BF9E, 0x1558691F, 0xA0C09EE2, 0x0CFA32BA,
        0xA622EE8C, 0xD1DD9491, 0xC0DD25A0, 0xF9E70AB6,
        0xF0C31573, 0x7058CE4E, 0x7188E606, 0x00E5AB33,
        0xD258B060, 0x72766564
    ]

    private static let sha256RoundConstants: [UInt32] = [
        0x428A2F98, 0x71374491, 0xB5C0FBCF, 0xE9B5DBA5, 0x3956C25B, 0x59F111F1, 0x923F82A4, 0xAB1C5ED5,
        0xD807AA98, 0x12835B01, 0x243185BE, 0x550C7DC3, 0x72BE5D74, 0x80DEB1FE, 0x9BDC06A7, 0xC19BF174,
        0xE49B69C1, 0xEFBE4786, 0x0FC19DC6, 0x240CA1CC, 0x2DE92C6F, 0x4A7484AA, 0x5CB0A9DC, 0x76F988DA,
        0x983E5152, 0xA831C66D, 0xB00327C8, 0xBF597FC7, 0xC6E00BF3, 0xD5A79147, 0x06CA6351, 0x14292967,
        0x27B70A85, 0x2E1B2138, 0x4D2C6DFC, 0x53380D13, 0x650A7354, 0x766A0ABB, 0x81C2C92E, 0x92722C85,
        0xA2BFE8A1, 0xA81A664B, 0xC24B8B70, 0xC76C51A3, 0xD192E819, 0xD6990624, 0xF40E3585, 0x106AA070,
        0x19A4C116, 0x1E376C08, 0x2748774C, 0x34B0BCB5, 0x391C0CB3, 0x4ED8AA4A, 0x5B9CCA4F, 0x682E6FF3,
        0x748F82EE, 0x78A5636F, 0x84C87814, 0x8CC70208, 0x90BEFFFA, 0xA4506CEB, 0xBEF9A3F7, 0xC67178F2
    ]

    private static let sha256Adjustment: UInt32 = 0xC9DC06A7
    private static let sha256Sigma0Adjustment: UInt32 = 0x059C0B80
    private static let sha256Sigma1Adjustment: UInt32 = 0x000B92C0

    private static let cs64Coefficients: [(UInt32, UInt32)] = [
        (0xE82E91B1, 0xB32700D0), (0x44DE24C6, 0x88DFF51D), (0x3BEB65BC, 0x29514038),
        (0xC89C5933, 0xB328CBDF), (0x8D1EC211, 0xD405B4D5), (0x314EF5D5, 0x26E55F3C),
        (0xE92491B1, 0x607801C6), (0xF0A5B9D5, 0x82B2C1FB), (0x06064CF3, 0xFA51A3DA),
        (0xDA79FA60, 0x207CC464), (0xBED20560, 0x3C3C74F3), (0x89F9C9F8, 0xD2D14B61),
        (0x35FA38C6, 0xBB04A2C1), (0xCB49E3C6, 0xC5626167)
    ]

    private static let cs64Factor: UInt32 = 0x82893933
    private static let cs64Adjustment0: UInt32 = 0xF2F90B1A
    private static let cs64Adjustment1: UInt32 = 0x0B1A0000

    @inline(__always)
    private static func rotr(_ x: UInt32, _ n: UInt32) -> UInt32 {
        (x >> n) | (x << (32 - n))
    }

    @inline(__always)
    private static func rol16(_ x: UInt32) -> UInt32 {
        (x << 16) | (x >> 16)
    }

    @inline(__always)
    private static func sigma0(_ x: UInt32) -> UInt32 {
        rotr(x, 7) ^ rotr(x, 18) ^ (x >> 3)
    }

    @inline(__always)
    private static func sigma1(_ x: UInt32) -> UInt32 {
        rotr(x, 17) ^ rotr(x, 19) ^ (x >> 10)
    }

    private static func expandSchedule(_ words: inout [UInt32], from firstWord: Int) {
        for i in firstWord..<64 {
            let s1 = sigma1(words[i - 2])
            let s0 = sigma0(words[i - 15])
            words.append(s1 &+ words[i - 7] &+ s0 &+ words[i - 16])
        }
    }

    private static func runSHA256Rounds(state: [UInt32], words: [UInt32], firstRound: Int = 0) -> [UInt32] {
        var a = state[0], b = state[1], c = state[2], d = state[3]
        var e = state[4], f = state[5], g = state[6], h = state[7]

        for idx in firstRound..<64 {
            let k: UInt32 = (firstRound == 14 && idx == 14) ? sha256Adjustment : sha256RoundConstants[idx]
            let S1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)
            let ch = (e & f) ^ ((~e) & g)
            let t1 = h &+ S1 &+ ch &+ k &+ words[idx]
            let S0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)
            let maj = (a & b) ^ (a & c) ^ (b & c)
            let t2 = S0 &+ maj

            h = g; g = f; f = e; e = d &+ t1
            d = c; c = b; b = a; a = t1 &+ t2
        }
        return [a, b, c, d, e, f, g, h]
    }

    private static func sha256Init(_ prefix7: ArraySlice<UInt8>) -> [UInt32] {
        let p = Array(prefix7)
        var words = [UInt32](repeating: 0, count: 14)
        let w14 = (UInt32(p[0]) << 16) | (UInt32(p[1]) << 8) | UInt32(p[2])
        let w15 = (UInt32(p[3]) << 24) | (UInt32(p[4]) << 16) | (UInt32(p[5]) << 8) | UInt32(p[6])
        words.append(w14)
        words.append(w15)

        for index in 16..<30 {
            var value = sha256Schedule[index - 16]
            if index - 2 >= 14 {
                let s1 = sigma1(words[index - 2])
                value &+= (index == 16) ? (s1 ^ sha256Sigma1Adjustment) : s1
            }
            if index - 7 >= 14 {
                value &+= words[index - 7]
            }
            if index - 15 >= 14 {
                let s0 = sigma0(words[index - 15])
                value &+= (index == 29) ? (s0 ^ sha256Sigma0Adjustment) : s0
            }
            words.append(value)
        }

        let w30 = sigma1(words[28])
            &+ words[23]
            &+ sigma0(words[15])
            &+ words[14]
            &+ sha256Adjustment
            &- sha256RoundConstants[14]
        words.append(w30)
        expandSchedule(&words, from: 31)

        let working = runSHA256Rounds(state: sha256State, words: words, firstRound: 14)
        return (0..<8).map { sha256Initial[$0] &+ working[$0] }
    }

    private static func sha256Digest(_ data: [UInt8]) -> [UInt8] {
        precondition(data.count >= 7)
        let totalLength = UInt64(57 + data.count)
        var padded = Array(data[7...])
        padded.append(0x80)
        let rem = (55 - Int(totalLength) % 64 + 64) % 64
        padded.append(contentsOf: repeatElement(UInt8(0), count: rem))
        let bitLen = totalLength * 8
        for shift in stride(from: 56, through: 0, by: -8) {
            padded.append(UInt8((bitLen >> shift) & 0xFF))
        }

        var state = sha256Init(data[0..<7])
        var offset = 0
        while offset < padded.count {
            var words = [UInt32]()
            words.reserveCapacity(64)
            for i in 0..<16 {
                let base = offset + i * 4
                let w = (UInt32(padded[base]) << 24)
                    | (UInt32(padded[base + 1]) << 16)
                    | (UInt32(padded[base + 2]) << 8)
                    | UInt32(padded[base + 3])
                words.append(w)
            }
            expandSchedule(&words, from: 16)
            let working = runSHA256Rounds(state: state, words: words)
            state = (0..<8).map { state[$0] &+ working[$0] }
            offset += 64
        }

        var out = [UInt8]()
        out.reserveCapacity(32)
        for w in state {
            out.append(UInt8((w >> 24) & 0xFF))
            out.append(UInt8((w >> 16) & 0xFF))
            out.append(UInt8((w >> 8) & 0xFF))
            out.append(UInt8(w & 0xFF))
        }
        return out
    }

    private static func wordsLE4Even(_ data: [UInt8]) -> [UInt32] {
        var padded = data
        let padCount = (4 - (padded.count % 4)) % 4
        if padCount > 0 {
            padded.append(contentsOf: repeatElement(UInt8(0), count: padCount))
        }
        guard !padded.isEmpty else { return [] }
        var words = [UInt32]()
        words.reserveCapacity(padded.count / 4 + 1)
        var i = 0
        while i < padded.count {
            let w = UInt32(padded[i])
                | (UInt32(padded[i + 1]) << 8)
                | (UInt32(padded[i + 2]) << 16)
                | (UInt32(padded[i + 3]) << 24)
            words.append(w)
            i += 4
        }
        if words.count % 2 != 0 {
            words.append(0)
        }
        return words
    }

    private static func cs64Digest(data: [UInt8], digest: [UInt8]) -> (UInt32, UInt32) {
        var keyA = UInt32(digest[0]) | (UInt32(digest[1]) << 8) | (UInt32(digest[2]) << 16) | (UInt32(digest[3]) << 24)
        var keyB = UInt32(digest[4]) | (UInt32(digest[5]) << 8) | (UInt32(digest[6]) << 16) | (UInt32(digest[7]) << 24)
        keyA |= 1
        keyB |= 1

        let factor0 = keyA &* cs64Factor
        let factor1 = keyB &* cs64Factor

        var terms = [UInt32]()
        var offsets = [UInt32]()
        for (idx, pair) in cs64Coefficients.enumerated() {
            terms.append(pair.0 &* (idx % 2 == 0 ? factor0 : factor1))
            offsets.append(pair.1)
        }

        var prefixed = [UInt8]()
        prefixed.reserveCapacity(data.count + 1)
        prefixed.append(0)
        prefixed.append(contentsOf: data)

        for (idx, word) in wordsLE4Even(prefixed).enumerated() {
            var term = word &* (idx % 2 == 0 ? keyA : keyB)
            var offset = rol16(word) &* (idx % 2 == 0 ? 0xEF0569FB : 0xC31713DB)
            if idx == 0 {
                term &+= cs64Adjustment0 &* factor0
                offset &+= cs64Adjustment1
            }
            terms.append(term)
            offsets.append(offset)
        }

        var swapAcc: UInt32 = 0
        var swapLast: UInt32 = 0
        var state: UInt32 = 0
        var acc: UInt32 = 0

        var idx = 0
        while idx < terms.count {
            let x = terms[idx]
            let y = terms[idx + 1]

            var t = rol16(offsets[idx] &+ x)
            var q = t &* 0x76F50F34
            swapAcc &+= (rol16(q) &* 0xC3EFEA97 &+ q)

            t = rol16(offsets[idx + 1] &+ y)
            q = t &* 0x1881CE3C
            swapLast = rol16(q) &* 0x35BD1EC9 &+ q
            swapAcc &+= swapLast

            state = state &* keyA &+ x
            state = rol16(state) &* 0xCF98B111
            state = rol16(state) &* 0x87085B9F
            state = rol16(state) &* 0x12CEB96D
            state = rol16(state) &* 0x257E1D83
            acc &+= state

            t = state &* keyB &+ y
            t = rol16(t) &* 0xA27416F5
            t = rol16(t) &* 0xD38396FF
            state = rol16(rol16(t) &* 0x7C932B89) &* 0xBFA49F69
            acc &+= state

            idx += 2
        }

        return (swapLast ^ state, swapAcc ^ acc)
    }
}

// MARK: - Unified Remote Audio Synthesizer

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
        session: URLSession = .shared
    ) async throws -> Data {
        do {
            return try await performEdgeTTSAttempt(text: text, voice: voice, rateMultiplier: rateMultiplier, session: session)
        } catch {
            // One retry after clock-skew correction (if 403 returned a Server Date header)
            if let nsErr = error as NSError?, nsErr.code != NSURLErrorCancelled {
                return try await performEdgeTTSAttempt(text: text, voice: voice, rateMultiplier: rateMultiplier, session: session)
            }
            throw error
        }
    }

    private static func performEdgeTTSAttempt(
        text: String,
        voice: String,
        rateMultiplier: Double,
        session: URLSession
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

        let task = session.webSocketTask(with: request)
        task.resume()
        defer { task.cancel(with: .normalClosure, reason: nil) }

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
        let escaped = escapeXML(stripIncompatibleControlChars(text))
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

        do {
            try await task.send(.string(configPayload))
            try await task.send(.string(ssmlPayload))
        } catch {
            if let httpResp = task.response as? HTTPURLResponse,
               let serverDate = httpResp.value(forHTTPHeaderField: "Date") {
                EdgeTTSDRM.adjustClockSkew(fromServerDateHeader: serverDate)
            }
            throw TTSSynthesisError.networkFailure("Edge TTS 握手失败：\(error.localizedDescription)")
        }

        var audioBuffer = Data()
        while true {
            try Task.checkCancellation()
            let message: URLSessionWebSocketTask.Message
            do {
                message = try await task.receive()
            } catch {
                if let httpResp = task.response as? HTTPURLResponse,
                   let serverDate = httpResp.value(forHTTPHeaderField: "Date") {
                    EdgeTTSDRM.adjustClockSkew(fromServerDateHeader: serverDate)
                }
                if !audioBuffer.isEmpty { break }
                throw TTSSynthesisError.networkFailure("Edge TTS 接收失败：\(error.localizedDescription)")
            }

            switch message {
            case .string(let textMsg):
                if textMsg.contains("Path:turn.end") {
                    guard !audioBuffer.isEmpty else {
                        throw TTSSynthesisError.emptyAudio("Edge TTS 未返回音频数据")
                    }
                    return audioBuffer
                }
            case .data(let binData):
                guard binData.count >= 2 else { continue }
                let headerLength = Int(binData[0]) << 8 | Int(binData[1])
                let payloadStart = headerLength + 2
                guard payloadStart <= binData.count else { continue }
                let headerEnd = min(binData.count, 2 + headerLength)
                if let headerStr = String(data: binData[2..<headerEnd], encoding: .utf8),
                   headerStr.contains("Path:audio"),
                   payloadStart < binData.count {
                    audioBuffer.append(binData[payloadStart...])
                }
            @unknown default:
                break
            }
        }

        guard !audioBuffer.isEmpty else {
            throw TTSSynthesisError.emptyAudio("Edge TTS 未返回音频数据")
        }
        return audioBuffer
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

    // MARK: - 3. Custom HTTP Audio Engine (Legado httpTTS Compatible)

    static func synthesizeCustomHTTP(
        text: String,
        rateMultiplier: Double,
        config: CustomHTTPTTSConfig,
        session: URLSession = .shared,
        store: LegadoRuntimeStore = .shared
    ) async throws -> Data {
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
            if rawTemplate.hasPrefix("@js:") {
                scriptBody = String(rawTemplate.dropFirst(4))
            } else if let s = rawTemplate.range(of: "<js>"), let e = rawTemplate.range(of: "</js>") {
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

        if request.value(forHTTPHeaderField: "User-Agent") == nil {
            request.setValue(LegadoNetwork.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        }

        let (data, response) = try await session.data(for: request)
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
            session: session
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
                if k.lowercased() == "cookie" {
                    // Prevent iOS URLSession HTTPCookieStorage from overwriting an explicit JS-provided Cookie header
                    request.httpShouldHandleCookies = false
                }
            }
        }
        if request.value(forHTTPHeaderField: "Cookie") != nil {
            request.httpShouldHandleCookies = false
        }

        if let body = option?.body, !body.isEmpty {
            request.httpBody = body.data(using: .utf8)
            if request.value(forHTTPHeaderField: "Content-Type") == nil {
                let isJSON = body.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{")
                request.setValue(
                    isJSON ? "application/json; charset=utf-8" : "application/x-www-form-urlencoded; charset=utf-8",
                    forHTTPHeaderField: "Content-Type"
                )
            }
        }
        return request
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
        var rendered = renderTemplate(
            template,
            text: text,
            rateMultiplier: rateMultiplier,
            voice: voice,
            forURL: forURL,
            escapeJSON: escapeJSON
        )
        guard rendered.contains("{{") && rendered.contains("}}") else {
            return rendered
        }

        let matches = extractBalancedTemplates(in: rendered)
        guard !matches.isEmpty else { return rendered }

        let session = try LegadoJSSandbox.LegadoJSSession(config: jsConfig)
        for match in matches.reversed() {
            let expr = match.expr.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !expr.isEmpty else { continue }
            let val = try session.evaluate(script: expr, result: text, parseResultAsJSON: false)
            rendered.replaceSubrange(match.range, with: val)
        }
        return rendered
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

    private static func decodeCustomAudioResponse(
        data: Data,
        contentType: String,
        mode: CustomHTTPResponseMode,
        jsonFieldPath: String,
        session: URLSession
    ) async throws -> Data {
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
            return try await downloadAudioFromURL(audioURLStr, session: session)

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
                   fallbackKeys: [
                       "audio_url", "audioUrl", "mp3", "mp3_url", "play_url", "playUrl",
                       "tts_url", "voice_url", "audio_data", "audioContent", "audio",
                       "base64", "url", "src", "link", "data"
                   ]
               ) {
                let trimmed = field.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
                    return try await downloadAudioFromURL(trimmed, session: session)
                }
                if let decoded = try? decodeBase64Audio(trimmed) {
                    return decoded
                }
            }
            if looksLikeJSON,
               let obj = try? JSONSerialization.jsonObject(with: data),
               let found = findAudioFieldRecursively(
                   in: obj,
                   preferredKeys: ["audio_url", "audioUrl", "mp3_url", "play_url", "url", "audio", "base64", "src"],
                   depth: 0
               ) {
                if found.hasPrefix("http://") || found.hasPrefix("https://") {
                    return try await downloadAudioFromURL(found, session: session)
                }
                if let decoded = try? decodeBase64Audio(found) {
                    return decoded
                }
            }
            if let serverErr = extractServerErrorMessage(from: data) {
                throw TTSSynthesisError.protocolError("接口返回非音频 JSON：\(serverErr)")
            }
            throw TTSSynthesisError.protocolError("无法解析自定义音频接口响应，请检查响应模式或 JSON 字段路径")
        }
    }

    private static func downloadAudioFromURL(_ urlStr: String, session: URLSession) async throws -> Data {
        guard let url = URL(string: urlStr.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw TTSSynthesisError.protocolError("JSON 返回的音频链接无效：\(urlStr)")
        }
        let (audioData, resp) = try await session.data(from: url)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw TTSSynthesisError.networkFailure("下载音频文件失败 (HTTP \(http.statusCode))")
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

        if let found = findAudioFieldRecursively(in: obj, preferredKeys: fallbackKeys, depth: 0) {
            return found
        }
        throw TTSSynthesisError.protocolError("JSON 中未找到音频字段，请手动指定 JSON 字段路径")
    }

    static func findAudioFieldRecursively(in node: Any, preferredKeys: [String], depth: Int) -> String? {
        guard depth <= 5 else { return nil }
        if let dict = node as? [String: Any] {
            for key in preferredKeys {
                if let str = dict[key] as? String {
                    let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
                    if isLikelyAudioPayloadString(trimmed) {
                        return trimmed
                    }
                }
            }
            for (_, val) in dict {
                if let hit = findAudioFieldRecursively(in: val, preferredKeys: preferredKeys, depth: depth + 1) {
                    return hit
                }
            }
        } else if let arr = node as? [Any] {
            for item in arr {
                if let hit = findAudioFieldRecursively(in: item, preferredKeys: preferredKeys, depth: depth + 1) {
                    return hit
                }
            }
        } else if let str = node as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("data:audio/") || isDirectAudioURL(trimmed) {
                return trimmed
            }
        }
        return nil
    }

    private static func isLikelyAudioPayloadString(_ s: String) -> Bool {
        guard !s.isEmpty else { return false }
        if s.hasPrefix("http://") || s.hasPrefix("https://") || s.hasPrefix("data:audio/") {
            return true
        }
        // Raw base64 audio blob is typically >= 120 chars and contains only base64 alphabet
        if s.count >= 120 {
            let sample = s.prefix(80)
            return sample.unicodeScalars.allSatisfy {
                ($0.value >= 48 && $0.value <= 57) || ($0.value >= 65 && $0.value <= 90)
                || ($0.value >= 97 && $0.value <= 122) || $0 == "+" || $0 == "/" || $0 == "=" || $0 == "\n" || $0 == "\r"
            }
        }
        return false
    }

    private static func isDirectAudioURL(_ s: String) -> Bool {
        let lower = s.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://") else { return false }
        return [".mp3", ".wav", ".m4a", ".aac", ".ogg", ".opus", ".flac"].contains(where: { lower.contains($0) })
    }

    // MARK: - Helpers

    private static func extractServerErrorMessage(from data: Data) -> String? {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let err = obj["error"] as? [String: Any], let msg = err["message"] as? String, !msg.isEmpty {
                return msg
            }
            for key in ["errmsg", "err_msg", "error_msg", "msg", "message", "detail", "reason", "info"] {
                if let msg = obj[key] as? String, !msg.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let codePrefix: String = {
                        if let code = obj["errno"] ?? obj["code"] ?? obj["errcode"] {
                            return "[\(code)] "
                        }
                        return ""
                    }()
                    return codePrefix + msg
                }
            }
        }
        if let str = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !str.isEmpty {
            return String(str.prefix(160))
        }
        return nil
    }

    private static func edgeDateString() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE MMM dd yyyy HH:mm:ss 'GMT+0000 (Coordinated Universal Time)'"
        return formatter.string(from: Date())
    }

    private static func stripIncompatibleControlChars(_ input: String) -> String {
        String(input.unicodeScalars.map { scalar in
            let v = scalar.value
            if (v <= 8) || (v >= 11 && v <= 12) || (v >= 14 && v <= 31) {
                return " "
            }
            return Character(scalar)
        })
    }

    private static func escapeXML(_ input: String) -> String {
        input
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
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
