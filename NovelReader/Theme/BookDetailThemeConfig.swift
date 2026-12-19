import Foundation
import os
import SwiftUI

// MARK: - Book Detail Theme Configuration (Plan 1 + Plan 3 + Native CSS + Optional Sandboxed HTML Card)

enum BookDetailLayoutStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case bento = "bento"
    case centered = "centered"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .bento: return "Bento 看板"
        case .centered: return "居中封帧"
        }
    }

    var shortDescription: String {
        switch self {
        case .bento: return "模块化拼图卡片，一屏总览核心信息"
        case .centered: return "大号居中硬壳书封，最大化留白与主题壁纸"
        }
    }

    var systemIcon: String {
        switch self {
        case .bento: return "square.grid.2x2"
        case .centered: return "rectangle.portrait.topthird.inset.filled"
        }
    }
}

enum BookDetailModuleID: String, Codable, CaseIterable, Identifiable, Sendable {
    case hero
    case customCard
    case metrics
    case tags
    case toc
    case comments
    case intro
    case characters
    case sources

    var id: String { rawValue }

    var cssSelector: String {
        switch self {
        case .hero: return ".bd-hero"
        case .customCard: return ".bd-custom-card"
        case .metrics: return ".bd-metrics"
        case .tags: return ".bd-tags"
        case .toc: return ".bd-toc"
        case .comments: return ".bd-comments"
        case .intro: return ".bd-intro"
        case .characters: return ".bd-characters"
        case .sources: return ".bd-sources"
        }
    }

    var displayName: String {
        switch self {
        case .hero: return "书籍头图"
        case .customCard: return "自定义 HTML 卡片"
        case .metrics: return "核心数据指标"
        case .tags: return "横滑标签胶囊"
        case .toc: return "目录模块"
        case .comments: return "书评与源站扩展"
        case .intro: return "作品简介"
        case .characters: return "AI 人物与看点"
        case .sources: return "多书源切换"
        }
    }
}

enum BookDetailMetricID: String, Codable, CaseIterable, Identifiable, Sendable {
    case words
    case chapters
    case sources
    case status

    var id: String { rawValue }

    var cssSelector: String {
        switch self {
        case .words: return ".bd-metric-words"
        case .chapters: return ".bd-metric-chapters"
        case .sources: return ".bd-metric-sources"
        case .status: return ".bd-metric-status"
        }
    }
}

/// Per-theme configuration for `BookDetailView`, persisted inside `ThemePack` (`.qtheme` compatible).
struct BookDetailThemeConfig: Codable, Hashable, Sendable {
    static let defaultIntroLineLimit = 4
    static let defaultTOCPreviewCount = 3
    static let defaultHTMLHeight: Double = 220

    var layoutStyle: BookDetailLayoutStyle
    var autoPreloadTOC: Bool
    var enableAICharacters: Bool
    var showWordCount: Bool
    var showChapterCount: Bool
    var showSourceCount: Bool
    var showStatus: Bool
    var showTags: Bool
    var showTOC: Bool
    var showComments: Bool
    var showIntro: Bool
    var showSources: Bool
    var introLineLimit: Int
    var tocPreviewCount: Int
    /// Optional native CSS controlling `.bd-page`, module `order` / `display: none`,
    /// `.bd-metric-*` visibility, `.bd-card`, `.bd-rank-badge`, and `.dark` overrides.
    var customCSS: String?
    /// Optional Route-B sandboxed HTML snippet rendered inside a JS-disabled `WKWebView` card.
    /// When empty/nil, zero `WKWebView` is allocated and the page stays 100% native SwiftUI.
    var htmlTemplate: String?
    /// Height in points for the optional sandboxed HTML card (clamped `96...520`).
    var htmlHeight: Double

    static let `default` = BookDetailThemeConfig()

    init(
        layoutStyle: BookDetailLayoutStyle = .bento,
        autoPreloadTOC: Bool = true,
        enableAICharacters: Bool = true,
        showWordCount: Bool = true,
        showChapterCount: Bool = true,
        showSourceCount: Bool = true,
        showStatus: Bool = true,
        showTags: Bool = true,
        showTOC: Bool = true,
        showComments: Bool = true,
        showIntro: Bool = true,
        showSources: Bool = true,
        introLineLimit: Int = BookDetailThemeConfig.defaultIntroLineLimit,
        tocPreviewCount: Int = BookDetailThemeConfig.defaultTOCPreviewCount,
        customCSS: String? = nil,
        htmlTemplate: String? = nil,
        htmlHeight: Double = BookDetailThemeConfig.defaultHTMLHeight
    ) {
        self.layoutStyle = layoutStyle
        self.autoPreloadTOC = autoPreloadTOC
        self.enableAICharacters = enableAICharacters
        self.showWordCount = showWordCount
        self.showChapterCount = showChapterCount
        self.showSourceCount = showSourceCount
        self.showStatus = showStatus
        self.showTags = showTags
        self.showTOC = showTOC
        self.showComments = showComments
        self.showIntro = showIntro
        self.showSources = showSources
        self.introLineLimit = min(max(2, introLineLimit), 12)
        self.tocPreviewCount = min(max(0, tocPreviewCount), 8)
        self.customCSS = customCSS
        self.htmlTemplate = htmlTemplate
        self.htmlHeight = min(max(96, htmlHeight.isFinite ? htmlHeight : Self.defaultHTMLHeight), 520)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawLayout = (try? c.decodeIfPresent(String.self, forKey: .layoutStyle)) ?? ""
        layoutStyle = BookDetailLayoutStyle(rawValue: rawLayout) ?? .bento
        autoPreloadTOC = (try? c.decodeIfPresent(Bool.self, forKey: .autoPreloadTOC)) ?? true
        enableAICharacters = (try? c.decodeIfPresent(Bool.self, forKey: .enableAICharacters)) ?? true
        showWordCount = (try? c.decodeIfPresent(Bool.self, forKey: .showWordCount)) ?? true
        showChapterCount = (try? c.decodeIfPresent(Bool.self, forKey: .showChapterCount)) ?? true
        showSourceCount = (try? c.decodeIfPresent(Bool.self, forKey: .showSourceCount)) ?? true
        showStatus = (try? c.decodeIfPresent(Bool.self, forKey: .showStatus)) ?? true
        showTags = (try? c.decodeIfPresent(Bool.self, forKey: .showTags)) ?? true
        showTOC = (try? c.decodeIfPresent(Bool.self, forKey: .showTOC)) ?? true
        showComments = (try? c.decodeIfPresent(Bool.self, forKey: .showComments)) ?? true
        showIntro = (try? c.decodeIfPresent(Bool.self, forKey: .showIntro)) ?? true
        showSources = (try? c.decodeIfPresent(Bool.self, forKey: .showSources)) ?? true
        let decodedLines = (try? c.decodeIfPresent(Int.self, forKey: .introLineLimit)) ?? Self.defaultIntroLineLimit
        introLineLimit = min(max(2, decodedLines), 12)
        let decodedTOC = (try? c.decodeIfPresent(Int.self, forKey: .tocPreviewCount)) ?? Self.defaultTOCPreviewCount
        tocPreviewCount = min(max(0, decodedTOC), 8)
        customCSS = try? c.decodeIfPresent(String.self, forKey: .customCSS)
        htmlTemplate = try? c.decodeIfPresent(String.self, forKey: .htmlTemplate)
        let decodedHeight = (try? c.decodeIfPresent(Double.self, forKey: .htmlHeight)) ?? Self.defaultHTMLHeight
        htmlHeight = min(max(96, decodedHeight.isFinite ? decodedHeight : Self.defaultHTMLHeight), 520)
    }

    var hasHTMLTemplate: Bool {
        !(htmlTemplate?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    var hasCustomCSS: Bool {
        !(customCSS?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    /// Starter CSS snippet shown in the editor & AI prompt guide.
    static let starterCSSExample = """
    .bd-page {
      --layout: bento;
      --intro-lines: 4;
      --toc-preview-count: 3;
    }
    .bd-hero { order: 1; }
    .bd-metrics { order: 2; }
    .bd-toc { order: 3; }
    .bd-comments { order: 4; }
    .bd-tags { order: 5; }
    .bd-intro { order: 6; }
    .bd-characters { order: 7; }
    .bd-card { border-radius: 20px; }
    """

    /// Starter Route-B sandboxed HTML poster card (JS-free, theme CSS vars injected automatically).
    static let starterHTMLPosterTemplate = """
    <div class="poster">
      <img class="cov" src="{{coverDataURL}}" alt="">
      <div class="meta">
        <div class="badge">{{rankBadge}}</div>
        <div class="title">{{title}}</div>
        <div class="sub">{{author}} · {{wordCount}} · {{status}}</div>
        <div class="tags">{{tagsHtml}}</div>
      </div>
    </div>
    """

    static let starterHTMLPosterCSS = """
    .poster { display: flex; gap: 14px; padding: 14px; border-radius: 20px; background: var(--card-bg); border: 1px solid var(--border); box-sizing: border-box; height: 100%; align-items: center; }
    .cov { width: 78px; height: 108px; object-fit: cover; border-radius: 10px; box-shadow: 0 6px 16px rgba(0,0,0,0.16); flex-shrink: 0; background: var(--border); }
    .meta { min-width: 0; flex: 1; display: flex; flex-direction: column; gap: 5px; }
    .badge { display: inline-block; align-self: flex-start; font-size: 11px; font-weight: 600; color: var(--accent); background: color-mix(in srgb, var(--accent) 14%, transparent); padding: 2px 8px; border-radius: 99px; }
    .badge:empty { display: none; }
    .title { font-size: 18px; font-weight: 700; color: var(--ink); line-height: 1.25; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
    .sub { font-size: 12px; color: var(--ink-secondary); }
    .tags { display: flex; flex-wrap: nowrap; gap: 6px; overflow: hidden; margin-top: 2px; }
    .bd-tag { font-size: 10.5px; color: var(--ink-secondary); background: color-mix(in srgb, var(--ink) 7%, transparent); padding: 2px 7px; border-radius: 99px; white-space: nowrap; }
    """
}

// MARK: - Native CSS Resolver for Book Detail

struct ResolvedBookDetailStyle: Equatable, Sendable {
    var layoutStyle: BookDetailLayoutStyle
    var introLineLimit: Int
    var tocPreviewCount: Int
    var orderedVisibleModules: [BookDetailModuleID]
    var visibleMetrics: Set<BookDetailMetricID>
    var cardCornerRadius: CGFloat?
    var cardBorderHex: String?
    var cardBorderWidth: CGFloat?
    var cardBackgroundHex: String?
    var rankBadgeBackgroundHex: String?
    var rankBadgeTextHex: String?
    var htmlHeight: CGFloat

    func isModuleVisible(_ id: BookDetailModuleID) -> Bool {
        orderedVisibleModules.contains(id)
    }

    func isMetricVisible(_ id: BookDetailMetricID) -> Bool {
        visibleMetrics.contains(id)
    }
}

enum BookDetailCSSResolver {
    private struct CacheKey: Hashable {
        let config: BookDetailThemeConfig
        let isDark: Bool
    }

    private static let cache = OSAllocatedUnfairLock(initialState: [CacheKey: ResolvedBookDetailStyle]())

    static func resolve(config: BookDetailThemeConfig, isDark: Bool) -> ResolvedBookDetailStyle {
        let key = CacheKey(config: config, isDark: isDark)
        if let hit = cache.withLock({ $0[key] }) {
            return hit
        }
        let resolved = resolveUncached(config: config, isDark: isDark)
        cache.withLock { map in
            if map.count >= 24 { map.removeAll(keepingCapacity: true) }
            map[key] = resolved
        }
        return resolved
    }

    private static func resolveUncached(config: BookDetailThemeConfig, isDark: Bool) -> ResolvedBookDetailStyle {
        var layout = config.layoutStyle
        var introLines = config.introLineLimit
        var tocPreview = config.tocPreviewCount
        var htmlHeight = CGFloat(config.htmlHeight)

        var visibility: [BookDetailModuleID: Bool] = [
            .hero: true,
            .customCard: config.hasHTMLTemplate,
            .metrics: config.showWordCount || config.showChapterCount || config.showSourceCount || config.showStatus,
            .tags: config.showTags,
            .toc: config.showTOC,
            .comments: config.showComments,
            .intro: config.showIntro,
            .characters: config.enableAICharacters,
            .sources: config.showSources
        ]
        var orders: [BookDetailModuleID: Int] = [:]
        for (idx, id) in BookDetailModuleID.allCases.enumerated() {
            orders[id] = idx * 10
        }

        var metricsVisible: Set<BookDetailMetricID> = []
        if config.showWordCount { metricsVisible.insert(.words) }
        if config.showChapterCount { metricsVisible.insert(.chapters) }
        if config.showSourceCount { metricsVisible.insert(.sources) }
        if config.showStatus { metricsVisible.insert(.status) }

        var cardCornerRadius: CGFloat?
        var cardBorderHex: String?
        var cardBorderWidth: CGFloat?
        var cardBackgroundHex: String?
        var rankBadgeBgHex: String?
        var rankBadgeTextHex: String?

        if let css = config.customCSS, !css.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let blocks = parseRules(from: css)
            for rule in blocks {
                let darkScoped = rule.isDark
                if darkScoped && !isDark { continue }
                let sel = rule.selector

                if sel == ".bd-page" || sel == ":root" {
                    if let rawLayout = rule.declarations["--layout"]?.lowercased() {
                        if let parsed = BookDetailLayoutStyle(rawValue: rawLayout) {
                            layout = parsed
                        }
                    }
                    if let rawLines = rule.declarations["--intro-lines"], let n = Int(rawLines.filter(\.isNumber)) {
                        introLines = min(max(2, n), 12)
                    }
                    if let rawToc = rule.declarations["--toc-preview-count"], let n = Int(rawToc.filter(\.isNumber)) {
                        tocPreview = min(max(0, n), 8)
                    }
                    if let rawH = rule.declarations["--html-height"], let h = parseNumber(rawH) {
                        htmlHeight = CGFloat(min(max(96, h), 520))
                    }
                }

                if let mod = BookDetailModuleID.allCases.first(where: { $0.cssSelector == sel }) {
                    if let disp = rule.declarations["display"]?.lowercased() {
                        if disp == "none" {
                            visibility[mod] = false
                        } else if mod != .customCard || config.hasHTMLTemplate {
                            visibility[mod] = true
                        }
                    }
                    if let rawOrder = rule.declarations["order"], let ord = Int(rawOrder.trimmingCharacters(in: .whitespaces)) {
                        orders[mod] = ord
                    }
                    if mod == .customCard, let rawH = rule.declarations["height"], let h = parseNumber(rawH) {
                        htmlHeight = CGFloat(min(max(96, h), 520))
                    }
                }

                if let metric = BookDetailMetricID.allCases.first(where: { $0.cssSelector == sel }) {
                    if let disp = rule.declarations["display"]?.lowercased() {
                        if disp == "none" {
                            metricsVisible.remove(metric)
                        } else {
                            metricsVisible.insert(metric)
                        }
                    }
                }

                if sel == ".bd-card" || sel == ".card" {
                    if let r = rule.declarations["border-radius"].flatMap(parseNumber) {
                        cardCornerRadius = CGFloat(min(max(4, r), 34))
                    }
                    if let bg = rule.declarations["background"] ?? rule.declarations["background-color"],
                       let hex = extractColorToken(bg) {
                        cardBackgroundHex = hex
                    }
                    if let border = rule.declarations["border"] {
                        let parsed = parseBorderShorthand(border)
                        if let w = parsed.width { cardBorderWidth = CGFloat(min(max(0, w), 4)) }
                        if let c = parsed.color { cardBorderHex = c }
                    }
                    if let bc = rule.declarations["border-color"], let hex = extractColorToken(bc) {
                        cardBorderHex = hex
                    }
                    if let bw = rule.declarations["border-width"].flatMap(parseNumber) {
                        cardBorderWidth = CGFloat(min(max(0, bw), 4))
                    }
                }

                if sel == ".bd-rank-badge" {
                    if let bg = rule.declarations["background"] ?? rule.declarations["background-color"],
                       let hex = extractColorToken(bg) {
                        rankBadgeBgHex = hex
                    }
                    if let fg = rule.declarations["color"], let hex = extractColorToken(fg) {
                        rankBadgeTextHex = hex
                    }
                }
            }
        }

        if metricsVisible.isEmpty {
            visibility[.metrics] = false
        }

        let ordered = BookDetailModuleID.allCases
            .filter { visibility[$0] == true }
            .sorted { lhs, rhs in
                let lo = orders[lhs] ?? 0
                let ro = orders[rhs] ?? 0
                if lo != ro { return lo < ro }
                return (BookDetailModuleID.allCases.firstIndex(of: lhs) ?? 0)
                    < (BookDetailModuleID.allCases.firstIndex(of: rhs) ?? 0)
            }

        return ResolvedBookDetailStyle(
            layoutStyle: layout,
            introLineLimit: introLines,
            tocPreviewCount: tocPreview,
            orderedVisibleModules: ordered,
            visibleMetrics: metricsVisible,
            cardCornerRadius: cardCornerRadius,
            cardBorderHex: cardBorderHex,
            cardBorderWidth: cardBorderWidth,
            cardBackgroundHex: cardBackgroundHex,
            rankBadgeBackgroundHex: rankBadgeBgHex,
            rankBadgeTextHex: rankBadgeTextHex,
            htmlHeight: htmlHeight
        )
    }

    private struct ParsedRule {
        let isDark: Bool
        let selector: String
        let declarations: [String: String]
    }

    private static func parseRules(from rawCSS: String) -> [ParsedRule] {
        // Strip /* ... */ comments safely.
        let cleaned = rawCSS.replacingOccurrences(
            of: #"/\*[\s\S]*?\*/"#,
            with: "",
            options: .regularExpression
        )
        var results: [ParsedRule] = []
        var cursor = cleaned.startIndex
        while let openBrace = cleaned[cursor...].firstIndex(of: "{"),
              let closeBrace = cleaned[openBrace...].firstIndex(of: "}") {
            let selectorPart = cleaned[cursor..<openBrace].trimmingCharacters(in: .whitespacesAndNewlines)
            let bodyStart = cleaned.index(after: openBrace)
            let bodyPart = String(cleaned[bodyStart..<closeBrace])
            cursor = cleaned.index(after: closeBrace)

            var decls: [String: String] = [:]
            for item in bodyPart.split(separator: ";") {
                guard let colon = item.firstIndex(of: ":") else { continue }
                let prop = item[..<colon].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let val = item[item.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
                if !prop.isEmpty && !val.isEmpty {
                    decls[prop] = val
                }
            }
            guard !decls.isEmpty else { continue }

            for rawSel in selectorPart.split(separator: ",") {
                let normalized = rawSel.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !normalized.isEmpty else { continue }
                if normalized.lowercased().hasPrefix(".dark ") {
                    let sub = normalized.dropFirst(6).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    results.append(ParsedRule(isDark: true, selector: sub, declarations: decls))
                } else {
                    results.append(ParsedRule(isDark: false, selector: normalized.lowercased(), declarations: decls))
                }
            }
        }
        return results
    }

    private static func parseNumber(_ raw: String) -> Double? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "px", with: "")
            .replacingOccurrences(of: "pt", with: "")
        return Double(trimmed)
    }

    private static func parseBorderShorthand(_ raw: String) -> (width: Double?, color: String?) {
        let parts = raw.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        var width: Double?
        for p in parts where width == nil {
            if let n = parseNumber(p) { width = n }
        }
        let color = extractColorToken(raw)
        return (width, color)
    }

    private static func extractColorToken(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = trimmed.range(of: #"#[0-9a-fA-F]{6,8}"#, options: .regularExpression) {
            return String(trimmed[range])
        }
        if let range = trimmed.range(of: #"rgba?\([^)]+\)"#, options: .regularExpression) {
            return String(trimmed[range])
        }
        return nil
    }

    /// Parses `#RRGGBB`, `#RRGGBBAA`, `rgb(...)`, or `rgba(...)` into a SwiftUI `Color`.
    static func color(from token: String?) -> Color? {
        guard let token else { return nil }
        let s = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") {
            let hex = String(s.dropFirst())
            guard hex.count == 6 || hex.count == 8, let val = UInt64(hex, radix: 16) else { return nil }
            if hex.count == 6 {
                return Color(
                    red: Double((val >> 16) & 0xFF) / 255.0,
                    green: Double((val >> 8) & 0xFF) / 255.0,
                    blue: Double(val & 0xFF) / 255.0
                )
            } else {
                return Color(
                    red: Double((val >> 24) & 0xFF) / 255.0,
                    green: Double((val >> 16) & 0xFF) / 255.0,
                    blue: Double((val >> 8) & 0xFF) / 255.0,
                    opacity: Double(val & 0xFF) / 255.0
                )
            }
        }
        if s.lowercased().hasPrefix("rgb"),
           let lp = s.firstIndex(of: "("),
           let rp = s.lastIndex(of: ")") {
            let inner = s[s.index(after: lp)..<rp]
            let nums = inner.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard nums.count >= 3 else { return nil }
            let alpha = nums.count >= 4 ? min(max(nums[3], 0), 1) : 1.0
            return Color(
                red: min(max(nums[0] / 255.0, 0), 1),
                green: min(max(nums[1] / 255.0, 0), 1),
                blue: min(max(nums[2] / 255.0, 0), 1),
                opacity: alpha
            )
        }
        return nil
    }
}

// MARK: - Route-B Sandboxed HTML Template Builder (JS-Disabled Offline Document)

struct BookDetailTemplateValues: Equatable, Sendable {
    var title: String
    var author: String
    var wordCount: String
    var status: String
    var chapterCount: String
    var latestChapter: String
    var sourceName: String
    var sourceCount: String
    var rankBadge: String
    var tags: [String]
    var intro: String
    var coverDataURL: String
}

enum BookDetailHTMLTemplateRenderer {
    static let availableTokens: [(token: String, label: String)] = [
        ("{{title}}", "书名"),
        ("{{author}}", "作者"),
        ("{{wordCount}}", "字数"),
        ("{{status}}", "状态"),
        ("{{chapterCount}}", "章数"),
        ("{{latestChapter}}", "最新章"),
        ("{{sourceName}}", "书源"),
        ("{{sourceCount}}", "多源数"),
        ("{{rankBadge}}", "榜单标"),
        ("{{tagsHtml}}", "标签组"),
        ("{{intro}}", "简介"),
        ("{{coverDataURL}}", "封面图")
    ]

    static func escapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    static func stripUnsafeMarkup(from html: String) -> String {
        var cleaned = html.replacingOccurrences(
            of: #"(?is)<(script|iframe|object|embed|meta|link|base)\b[^>]*>(?:.*?</\1>)?"#,
            with: "",
            options: .regularExpression
        )
        cleaned = cleaned.replacingOccurrences(
            of: #"(?is)</?(script|iframe|object|embed|meta|link|base)\b[^>]*>"#,
            with: "",
            options: .regularExpression
        )
        cleaned = cleaned.replacingOccurrences(
            of: #"(?i)\son[a-z]+\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+)"#,
            with: "",
            options: .regularExpression
        )
        return cleaned
    }

    static func buildSandboxedDocument(
        htmlTemplate: String,
        css: String,
        values: BookDetailTemplateValues,
        isDark: Bool,
        accentHex: String,
        inkHex: String,
        inkSecondaryHex: String,
        cardBgHex: String,
        borderHex: String
    ) -> String {
        let safeTagsHtml = values.tags.prefix(8)
            .map { "<span class=\"bd-tag\">\(escapeHTML($0))</span>" }
            .joined()
        let safeCover = values.coverDataURL.hasPrefix("data:image/") ? values.coverDataURL : ""

        var body = stripUnsafeMarkup(from: htmlTemplate)
        let replacements: [(String, String)] = [
            ("{{title}}", escapeHTML(values.title)),
            ("{{author}}", escapeHTML(values.author)),
            ("{{wordCount}}", escapeHTML(values.wordCount)),
            ("{{status}}", escapeHTML(values.status)),
            ("{{chapterCount}}", escapeHTML(values.chapterCount)),
            ("{{latestChapter}}", escapeHTML(values.latestChapter)),
            ("{{sourceName}}", escapeHTML(values.sourceName)),
            ("{{sourceCount}}", escapeHTML(values.sourceCount)),
            ("{{rankBadge}}", escapeHTML(values.rankBadge)),
            ("{{tagsHtml}}", safeTagsHtml),
            ("{{intro}}", escapeHTML(values.intro).replacingOccurrences(of: "\n", with: "<br>")),
            ("{{coverDataURL}}", escapeHTML(safeCover))
        ]
        for (token, value) in replacements {
            body = body.replacingOccurrences(of: token, with: value)
        }

        let safeCSS = stripUnsafeMarkup(from: css)
            .replacingOccurrences(of: "</style", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "<style", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "@import", with: "/*blocked*/", options: .caseInsensitive)
        let htmlClass = isDark ? " class=\"dark\"" : ""

        return """
        <!doctype html>
        <html lang="zh-CN"\(htmlClass)>
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:;">
        <style>
          :root {
            --accent: \(accentHex);
            --ink: \(inkHex);
            --ink-secondary: \(inkSecondaryHex);
            --card-bg: \(cardBgHex);
            --border: \(borderHex);
          }
          html, body {
            margin: 0; padding: 0; width: 100%; height: 100%;
            overflow: hidden; background: transparent;
            font-family: -apple-system, "PingFang SC", sans-serif;
            -webkit-font-smoothing: antialiased;
          }
          \(safeCSS)
        </style>
        </head>
        <body>\(body)</body>
        </html>
        """
    }
}
