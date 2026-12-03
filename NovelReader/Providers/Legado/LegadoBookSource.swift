import Foundation

/// Lenient Codable model compatible with Android Legado (阅读 3.0) book source JSON schema.
struct LegadoBookSource: Codable, Sendable, Hashable {
    var bookSourceUrl: String
    var bookSourceName: String
    var bookSourceGroup: String?
    var bookSourceType: Int
    var enabled: Bool
    var header: String?
    var searchUrl: String?
    var exploreUrl: String?
    var bookUrlPattern: String?
    var ruleSearch: LegadoRuleSearch?
    var ruleBookInfo: LegadoRuleBookInfo?
    var ruleToc: LegadoRuleToc?
    var ruleContent: LegadoRuleContent?

    enum CodingKeys: String, CodingKey {
        case bookSourceUrl, bookSourceName, bookSourceGroup, bookSourceType
        case enabled, header, searchUrl, exploreUrl, bookUrlPattern
        case ruleSearch, ruleBookInfo, ruleToc, ruleContent
    }

    init(
        bookSourceUrl: String,
        bookSourceName: String,
        bookSourceGroup: String? = nil,
        bookSourceType: Int = 0,
        enabled: Bool = true,
        header: String? = nil,
        searchUrl: String? = nil,
        exploreUrl: String? = nil,
        bookUrlPattern: String? = nil,
        ruleSearch: LegadoRuleSearch? = nil,
        ruleBookInfo: LegadoRuleBookInfo? = nil,
        ruleToc: LegadoRuleToc? = nil,
        ruleContent: LegadoRuleContent? = nil
    ) {
        self.bookSourceUrl = bookSourceUrl
        self.bookSourceName = bookSourceName
        self.bookSourceGroup = bookSourceGroup
        self.bookSourceType = bookSourceType
        self.enabled = enabled
        self.header = header
        self.searchUrl = searchUrl
        self.exploreUrl = exploreUrl
        self.bookUrlPattern = bookUrlPattern
        self.ruleSearch = ruleSearch
        self.ruleBookInfo = ruleBookInfo
        self.ruleToc = ruleToc
        self.ruleContent = ruleContent
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.bookSourceUrl = (try? c.decode(String.self, forKey: .bookSourceUrl))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.bookSourceName = (try? c.decode(String.self, forKey: .bookSourceName))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.bookSourceGroup = try? c.decodeIfPresent(String.self, forKey: .bookSourceGroup)
        self.bookSourceType = Self.decodeLenientInt(c, forKey: .bookSourceType) ?? 0
        self.enabled = Self.decodeLenientBool(c, forKey: .enabled) ?? true
        self.header = try? c.decodeIfPresent(String.self, forKey: .header)
        self.searchUrl = try? c.decodeIfPresent(String.self, forKey: .searchUrl)
        self.exploreUrl = try? c.decodeIfPresent(String.self, forKey: .exploreUrl)
        self.bookUrlPattern = try? c.decodeIfPresent(String.self, forKey: .bookUrlPattern)
        self.ruleSearch = try? c.decodeIfPresent(LegadoRuleSearch.self, forKey: .ruleSearch)
        self.ruleBookInfo = try? c.decodeIfPresent(LegadoRuleBookInfo.self, forKey: .ruleBookInfo)
        self.ruleToc = try? c.decodeIfPresent(LegadoRuleToc.self, forKey: .ruleToc)
        self.ruleContent = try? c.decodeIfPresent(LegadoRuleContent.self, forKey: .ruleContent)

        if self.bookSourceUrl.isEmpty || self.bookSourceName.isEmpty {
            throw BookProviderError.parseError("书源缺少必填字段 bookSourceUrl 或 bookSourceName")
        }
    }

    private static func decodeLenientInt(_ c: KeyedDecodingContainer<CodingKeys>, forKey key: CodingKeys) -> Int? {
        if let v = try? c.decode(Int.self, forKey: key) { return v }
        if let s = try? c.decode(String.self, forKey: key), let v = Int(s) { return v }
        return nil
    }

    private static func decodeLenientBool(_ c: KeyedDecodingContainer<CodingKeys>, forKey key: CodingKeys) -> Bool? {
        if let v = try? c.decode(Bool.self, forKey: key) { return v }
        if let i = try? c.decode(Int.self, forKey: key) { return i != 0 }
        if let s = try? c.decode(String.self, forKey: key) {
            return s.lowercased() == "true" || s == "1"
        }
        return nil
    }

    /// Decodes either a JSON array of sources or a single source JSON object.
    static func decodeSources(from data: Data) throws -> [LegadoBookSource] {
        let decoder = JSONDecoder()
        if let single = try? decoder.decode(LegadoBookSource.self, from: data) {
            return [single]
        }

        // Tolerant array decoding: keep valid entries even if one source in a large bundle is malformed
        guard let rawArray = try JSONSerialization.jsonObject(with: data) as? [Any] else {
            throw BookProviderError.parseError("JSON 格式无效：需要书源对象或书源数组")
        }

        var decoded: [LegadoBookSource] = []
        for item in rawArray {
            guard JSONSerialization.isValidJSONObject(item),
                  let itemData = try? JSONSerialization.data(withJSONObject: item),
                  let source = try? decoder.decode(LegadoBookSource.self, from: itemData) else {
                continue
            }
            decoded.append(source)
        }
        if decoded.isEmpty {
            throw BookProviderError.parseError("未解析到任何有效的阅读 3.0 书源")
        }
        return decoded
    }

    func toPrettyJSONString() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(self), let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }
}

struct LegadoRuleSearch: Codable, Sendable, Hashable {
    var bookList: String?
    var name: String?
    var author: String?
    var intro: String?
    var kind: String?
    var lastChapter: String?
    var coverUrl: String?
    var bookUrl: String?
    var wordCount: String?
}

struct LegadoRuleBookInfo: Codable, Sendable, Hashable {
    var initRule: String?
    var name: String?
    var author: String?
    var intro: String?
    var kind: String?
    var lastChapter: String?
    var coverUrl: String?
    var tocUrl: String?

    enum CodingKeys: String, CodingKey {
        case initRule = "init"
        case name, author, intro, kind, lastChapter, coverUrl, tocUrl
    }
}

struct LegadoRuleToc: Codable, Sendable, Hashable {
    var chapterList: String?
    var chapterName: String?
    var chapterUrl: String?
    var nextTocUrl: String?
}

struct LegadoRuleContent: Codable, Sendable, Hashable {
    var content: String?
    var nextContentUrl: String?
    var replaceRegex: String?
}
