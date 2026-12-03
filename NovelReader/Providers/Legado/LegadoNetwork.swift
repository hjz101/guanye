import Foundation

/// Parses Legado 3.0 URL specs (`url,{"method":"POST","body":"...","charset":"gbk","headers":{...}}`)
/// and performs HTTP requests with automatic UTF-8 / GB18030 decoding.
enum LegadoNetwork {
    private struct RequestOption: Decodable {
        let method: String?
        let body: String?
        let charset: String?
        let headers: [String: String]?
    }

    private static let defaultUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    static func fetch(
        urlSpec: String,
        baseUrl: String,
        sourceHeaderJSON: String? = nil,
        keyword: String = "",
        page: Int = 1,
        session: URLSession = .shared
    ) async throws -> (finalURL: String, body: String, statusCode: Int) {
        let (rawURL, option) = parseURLSpec(urlSpec)

        let charsetName = option?.charset?.lowercased() ?? "utf-8"
        let encodedKey = encodeKeyword(keyword, charset: charsetName)

        let interpolatedURL = rawURL
            .replacingOccurrences(of: "{{key}}", with: encodedKey)
            .replacingOccurrences(of: "{{page}}", with: "\(page)")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard let targetURL = resolveURL(interpolatedURL, baseUrl: baseUrl) else {
            throw BookProviderError.networkError("无效的请求地址：\(interpolatedURL)")
        }

        var request = URLRequest(url: targetURL)
        request.httpMethod = (option?.method ?? "GET").uppercased()
        request.timeoutInterval = 15
        request.setValue(defaultUserAgent, forHTTPHeaderField: "User-Agent")

        if let sourceHeaderJSON,
           let data = sourceHeaderJSON.data(using: .utf8),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: String] {
            for (k, v) in dict {
                request.setValue(v, forHTTPHeaderField: k)
            }
        }

        if let headers = option?.headers {
            for (k, v) in headers {
                request.setValue(v, forHTTPHeaderField: k)
            }
        }

        if let bodyTemplate = option?.body {
            let interpolatedBody = bodyTemplate
                .replacingOccurrences(of: "{{key}}", with: encodedKey)
                .replacingOccurrences(of: "{{page}}", with: "\(page)")
            request.httpBody = interpolatedBody.data(using: .utf8)
            if request.value(forHTTPHeaderField: "Content-Type") == nil {
                request.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
            }
        }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw BookProviderError.networkError("无效的 HTTP 响应")
        }
        guard (200...399).contains(http.statusCode) else {
            throw BookProviderError.networkError("HTTP \(http.statusCode)")
        }

        let decodedBody = decodeResponseData(data, explicitCharset: option?.charset, response: http)
        return (http.url?.absoluteString ?? targetURL.absoluteString, decodedBody, http.statusCode)
    }

    private static func parseURLSpec(_ spec: String) -> (url: String, option: RequestOption?) {
        let trimmed = spec.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let commaIdx = trimmed.firstIndex(of: ",") else {
            return (trimmed, nil)
        }
        let afterComma = String(trimmed[trimmed.index(after: commaIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard afterComma.hasPrefix("{"),
              let data = afterComma.data(using: .utf8),
              let option = try? JSONDecoder().decode(RequestOption.self, from: data) else {
            return (trimmed, nil)
        }
        let urlPart = String(trimmed[..<commaIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
        return (urlPart, option)
    }

    private static func resolveURL(_ raw: String, baseUrl: String) -> URL? {
        if raw.lowercased().hasPrefix("http://") || raw.lowercased().hasPrefix("https://") {
            return URL(string: raw)
        }
        guard let base = URL(string: baseUrl) else { return nil }
        return URL(string: raw, relativeTo: base)?.absoluteURL
    }

    private static func encodeKeyword(_ keyword: String, charset: String) -> String {
        if charset.contains("gb") {
            let gbEnc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
            if let data = keyword.data(using: String.Encoding(rawValue: gbEnc)) {
                return data.map { byte in
                    let scalar = UnicodeScalar(byte)
                    if CharacterSet.alphanumerics.contains(scalar) {
                        return String(Character(scalar))
                    }
                    return String(format: "%%%02X", byte)
                }.joined()
            }
        }
        return keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? keyword
    }

    private static func decodeResponseData(_ data: Data, explicitCharset: String?, response: HTTPURLResponse) -> String {
        let headerCharset = explicitCharset?.lowercased()
            ?? response.textEncodingName?.lowercased()
            ?? ""

        if headerCharset.contains("gb") {
            let gbEnc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
            if let s = String(data: data, encoding: String.Encoding(rawValue: gbEnc)) {
                return s
            }
        }

        return (try? LocalTXTProvider.decodeText(from: data)) ?? ""
    }
}
