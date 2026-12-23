import Foundation

/// Lenient Codable model compatible with Android Legado (阅读 3.0) book source JSON schema,
/// including advanced JS runtime fields (`jsLib`, `loginUrl`, `loginUi`, `exploreUrl`, `bookSourceComment`).
struct LegadoBookSource: Codable, Sendable, Hashable {
    var bookSourceUrl: String
    var bookSourceName: String
    var bookSourceGroup: String?
    var bookSourceComment: String?
    var bookSourceType: Int
    var customOrder: Int?
    var enabled: Bool
    var enabledCookieJar: Bool
    var customButton: Bool?
    var eventListener: Bool?
    var concurrentRate: String?
    var header: String?
    var jsLib: String?
    var loginUrl: String?
    var loginUi: String?
    var searchUrl: String?
    var exploreUrl: String?
    var bookUrlPattern: String?
    var ruleSearch: LegadoRuleSearch?
    var ruleExplore: LegadoRuleSearch?
    var ruleBookInfo: LegadoRuleBookInfo?
    var ruleToc: LegadoRuleToc?
    var ruleContent: LegadoRuleContent?

    /// Legado 3.0 `bookSourceType == 1` indicates an audio/audiobook stream source.
    var isAudioSource: Bool {
        bookSourceType == 1
    }

    /// Legado 3.0 `bookSourceType == 2` indicates an image/manga source.
    var isMangaSource: Bool {
        bookSourceType == 2
    }

    /// Legado 3.0 / 源阅 `bookSourceType == 3` or `4` indicates a video/short-drama source.
    var isVideoSource: Bool {
        bookSourceType == 3 || bookSourceType == 4
    }

    var preferredBookSourceType: BookSourceType {
        switch bookSourceType {
        case 1: return .legadoAudio
        case 2: return .legadoManga
        case 3, 4: return .legadoVideo
        default: return .legadoSource
        }
    }

    var mediaCategoryLabel: String {
        switch bookSourceType {
        case 1: return "听书"
        case 2: return "漫画"
        case 3, 4: return "短剧"
        default: return "小说"
        }
    }

    /// True when the source defines non-empty Discover/Explore rules.
    var hasExploreRules: Bool {
        !(exploreUrl?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    /// True when the source defines a `loginUi` form/panel or `loginUrl`.
    var hasLoginConfig: Bool {
        !(loginUi?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            || !(loginUrl?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    /// Extracts the embedded QingYueShiGuang HTML+JS TTS payload when bridged from `CustomHTTPTTSConfig`.
    var qingyueHTMLScript: String? {
        guard let raw = loginUrl, raw.hasPrefix(CustomHTTPTTSConfig.qingyueHTMLMarker) else { return nil }
        let html = String(raw.dropFirst(CustomHTTPTTSConfig.qingyueHTMLMarker.count))
        return html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : html
    }

    enum CodingKeys: String, CodingKey {
        case bookSourceUrl, bookSourceName, bookSourceGroup, bookSourceComment, bookSourceType, customOrder
        case enabled, enabledCookieJar, customButton, eventListener, concurrentRate, header, jsLib, loginUrl, loginUi
        case searchUrl, exploreUrl, bookUrlPattern
        case ruleSearch, ruleExplore, ruleBookInfo, ruleToc, ruleContent
    }

    init(
        bookSourceUrl: String,
        bookSourceName: String,
        bookSourceGroup: String? = nil,
        bookSourceComment: String? = nil,
        bookSourceType: Int = 0,
        customOrder: Int? = nil,
        enabled: Bool = true,
        enabledCookieJar: Bool = false,
        customButton: Bool? = nil,
        eventListener: Bool? = nil,
        concurrentRate: String? = nil,
        header: String? = nil,
        jsLib: String? = nil,
        loginUrl: String? = nil,
        loginUi: String? = nil,
        searchUrl: String? = nil,
        exploreUrl: String? = nil,
        bookUrlPattern: String? = nil,
        ruleSearch: LegadoRuleSearch? = nil,
        ruleExplore: LegadoRuleSearch? = nil,
        ruleBookInfo: LegadoRuleBookInfo? = nil,
        ruleToc: LegadoRuleToc? = nil,
        ruleContent: LegadoRuleContent? = nil
    ) {
        self.bookSourceUrl = bookSourceUrl
        self.bookSourceName = bookSourceName
        self.bookSourceGroup = bookSourceGroup
        self.bookSourceComment = bookSourceComment
        self.bookSourceType = bookSourceType
        self.customOrder = customOrder
        self.enabled = enabled
        self.enabledCookieJar = enabledCookieJar
        self.customButton = customButton
        self.eventListener = eventListener
        self.concurrentRate = concurrentRate
        self.header = header
        self.jsLib = jsLib
        self.loginUrl = loginUrl
        self.loginUi = loginUi
        self.searchUrl = searchUrl
        self.exploreUrl = exploreUrl
        self.bookUrlPattern = bookUrlPattern
        self.ruleSearch = ruleSearch
        self.ruleExplore = ruleExplore
        self.ruleBookInfo = ruleBookInfo
        self.ruleToc = ruleToc
        self.ruleContent = ruleContent
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.bookSourceUrl = (try? c.decode(String.self, forKey: .bookSourceUrl))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.bookSourceName = (try? c.decode(String.self, forKey: .bookSourceName))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.bookSourceGroup = try? c.decodeIfPresent(String.self, forKey: .bookSourceGroup)
        self.bookSourceComment = try? c.decodeIfPresent(String.self, forKey: .bookSourceComment)
        self.bookSourceType = Self.decodeLenientInt(c, forKey: .bookSourceType) ?? 0
        self.customOrder = Self.decodeLenientInt(c, forKey: .customOrder)
        self.enabled = Self.decodeLenientBool(c, forKey: .enabled) ?? true
        self.enabledCookieJar = Self.decodeLenientBool(c, forKey: .enabledCookieJar) ?? false
        self.customButton = Self.decodeLenientBool(c, forKey: .customButton)
        self.eventListener = Self.decodeLenientBool(c, forKey: .eventListener)
        self.concurrentRate = try? c.decodeIfPresent(String.self, forKey: .concurrentRate)
        self.header = try? c.decodeIfPresent(String.self, forKey: .header)
        self.jsLib = try? c.decodeIfPresent(String.self, forKey: .jsLib)
        self.loginUrl = try? c.decodeIfPresent(String.self, forKey: .loginUrl)
        self.loginUi = try? c.decodeIfPresent(String.self, forKey: .loginUi)
        self.searchUrl = try? c.decodeIfPresent(String.self, forKey: .searchUrl)
        self.exploreUrl = try? c.decodeIfPresent(String.self, forKey: .exploreUrl)
        self.bookUrlPattern = try? c.decodeIfPresent(String.self, forKey: .bookUrlPattern)
        self.ruleSearch = try? c.decodeIfPresent(LegadoRuleSearch.self, forKey: .ruleSearch)
        self.ruleExplore = try? c.decodeIfPresent(LegadoRuleSearch.self, forKey: .ruleExplore)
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

    fileprivate static func decodeLenientBool<Key: CodingKey>(_ c: KeyedDecodingContainer<Key>, forKey key: Key) -> Bool? {
        if let v = try? c.decode(Bool.self, forKey: key) { return v }
        if let i = try? c.decode(Int.self, forKey: key) { return i != 0 }
        if let s = try? c.decode(String.self, forKey: key) {
            return s.lowercased() == "true" || s == "1"
        }
        return nil
    }

    var parsedLoginUI: [LegadoLoginUIItem] {
        guard let loginUi else { return [] }
        return Self.decodeLoginUI(from: loginUi)
    }

    static func decodeLoginUI(from raw: String) -> [LegadoLoginUIItem] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("["), let data = trimmed.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([LegadoLoginUIItem].self, from: data)) ?? []
    }

    /// Decodes either a JSON array of sources or a single source JSON object.
    static func decodeSources(from data: Data) throws -> [LegadoBookSource] {
        let decoder = JSONDecoder()
        if let single = try? decoder.decode(LegadoBookSource.self, from: data) {
            return [single]
        }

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

struct LegadoLoginUIItem: Codable, Identifiable, Sendable, Hashable {
    var id: String { "\(type):\(name):\(action ?? "")" }
    let name: String
    let type: String // "text", "password", "button", "select", "toggle"
    let action: String?
    let chars: [String]?
    let defaultValue: String?
    let style: Style?

    var isSelect: Bool {
        type.lowercased() == "select" && !(chars?.isEmpty ?? true)
    }

    var isToggle: Bool {
        type.lowercased() == "toggle"
    }

    var isOptionControl: Bool {
        isSelect || isToggle
    }

    /// Off/on character pair for `type: "toggle"` items (defaults to `["", "✅"]` if `chars` has fewer than 2 entries).
    var toggleOptions: [String] {
        if let chars, chars.count >= 2 { return chars }
        return ["", "✅"]
    }

    struct Style: Codable, Sendable, Hashable {
        let layout_flexGrow: Double?
        let layout_flexBasisPercent: Double?

        enum CodingKeys: String, CodingKey {
            case layout_flexGrow, layout_flexBasisPercent
        }

        init(layout_flexGrow: Double? = nil, layout_flexBasisPercent: Double? = nil) {
            self.layout_flexGrow = layout_flexGrow
            self.layout_flexBasisPercent = layout_flexBasisPercent
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.layout_flexGrow = Self.decodeLenientDouble(c, forKey: .layout_flexGrow)
            self.layout_flexBasisPercent = Self.decodeLenientDouble(c, forKey: .layout_flexBasisPercent)
        }

        private static func decodeLenientDouble(_ c: KeyedDecodingContainer<CodingKeys>, forKey key: CodingKeys) -> Double? {
            if let d = try? c.decode(Double.self, forKey: key) { return d }
            if let i = try? c.decode(Int.self, forKey: key) { return Double(i) }
            if let s = try? c.decode(String.self, forKey: key) { return Double(s) }
            return nil
        }
    }

    enum CodingKeys: String, CodingKey {
        case name, type, action, chars, style
        case defaultValue = "default"
    }

    init(
        name: String,
        type: String,
        action: String? = nil,
        chars: [String]? = nil,
        defaultValue: String? = nil,
        style: Style? = nil
    ) {
        self.name = name
        self.type = type
        self.action = action
        self.chars = chars
        self.defaultValue = defaultValue
        self.style = style
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.name = (try? c.decode(String.self, forKey: .name)) ?? ""
        self.type = ((try? c.decode(String.self, forKey: .type)) ?? "text").lowercased()
        self.action = try? c.decodeIfPresent(String.self, forKey: .action)
        self.style = try? c.decodeIfPresent(Style.self, forKey: .style)

        if let arr = try? c.decodeIfPresent([String].self, forKey: .chars) {
            self.chars = arr.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        } else if let str = try? c.decodeIfPresent(String.self, forKey: .chars) {
            self.chars = str
                .components(separatedBy: CharacterSet(charactersIn: ",\n"))
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        } else {
            self.chars = nil
        }

        if let s = try? c.decodeIfPresent(String.self, forKey: .defaultValue) {
            self.defaultValue = s
        } else if let i = try? c.decodeIfPresent(Int.self, forKey: .defaultValue) {
            self.defaultValue = String(i)
        } else if let d = try? c.decodeIfPresent(Double.self, forKey: .defaultValue) {
            self.defaultValue = String(d)
        } else if let b = try? c.decodeIfPresent(Bool.self, forKey: .defaultValue) {
            self.defaultValue = b ? "true" : "false"
        } else {
            self.defaultValue = nil
        }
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
    var checkKeyWord: String?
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
    var wordCount: String?

    enum CodingKeys: String, CodingKey {
        case initRule = "init"
        case name, author, intro, kind, lastChapter, coverUrl, tocUrl, wordCount
    }
}

struct LegadoRuleToc: Codable, Sendable, Hashable {
    var chapterList: String?
    var chapterName: String?
    var chapterUrl: String?
    var nextTocUrl: String?
    var updateTime: String?
    var isVolume: String? = nil
    var isVip: String? = nil
    var isPay: String? = nil
}

struct LegadoRuleContent: Codable, Sendable, Hashable {
    var content: String?
    var nextContentUrl: String?
    var replaceRegex: String?
    var imageStyle: String?
    var webView: Bool?
    var sourceRegex: String?
    var webJs: String?
    var callBackJs: String?
    var payAction: String?
    var subContent: String?

    enum CodingKeys: String, CodingKey {
        case content, nextContentUrl, replaceRegex, imageStyle, webView, sourceRegex, webJs
        case callBackJs, payAction, subContent
    }

    init(content: String? = nil, nextContentUrl: String? = nil, replaceRegex: String? = nil,
         imageStyle: String? = nil, webView: Bool? = nil, sourceRegex: String? = nil, webJs: String? = nil,
         callBackJs: String? = nil, payAction: String? = nil, subContent: String? = nil) {
        self.content = content
        self.nextContentUrl = nextContentUrl
        self.replaceRegex = replaceRegex
        self.imageStyle = imageStyle
        self.webView = webView
        self.sourceRegex = sourceRegex
        self.webJs = webJs
        self.callBackJs = callBackJs
        self.payAction = payAction
        self.subContent = subContent
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        content = try? c.decode(String.self, forKey: .content)
        nextContentUrl = try? c.decode(String.self, forKey: .nextContentUrl)
        replaceRegex = try? c.decode(String.self, forKey: .replaceRegex)
        imageStyle = try? c.decode(String.self, forKey: .imageStyle)
        webView = LegadoBookSource.decodeLenientBool(c, forKey: .webView)
        sourceRegex = try? c.decode(String.self, forKey: .sourceRegex)
        webJs = try? c.decode(String.self, forKey: .webJs)
        callBackJs = try? c.decode(String.self, forKey: .callBackJs)
        payAction = try? c.decode(String.self, forKey: .payAction)
        subContent = try? c.decode(String.self, forKey: .subContent)
    }
}
