import Foundation
import Observation
import SwiftUI
import UIKit

// MARK: - Native Template, Paper Style, Module Toggles & Preferences

enum MonthlyReportNativeTemplate: String, Codable, CaseIterable, Identifiable, Sendable {
    case studyJournal = "native.studyJournal"
    case liquidBento = "native.liquidBento"
    case ticketStub = "native.ticketStub"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .studyJournal: return "书房月刊"
        case .liquidBento: return "液态 Bento"
        case .ticketStub: return "书签票根"
        }
    }

    var systemIcon: String {
        switch self {
        case .studyJournal: return "book.pages"
        case .liquidBento: return "square.grid.2x2"
        case .ticketStub: return "ticket"
        }
    }

    var shortDescription: String {
        switch self {
        case .studyJournal: return "温润典籍刊头、竖排印章与 31 天热力月历"
        case .liquidBento: return "双色环图、周节律柱状图与三书封领奖台"
        case .ticketStub: return "齿孔纪念票根、点阵足迹与极简条码落款"
        }
    }
}

enum MonthlyReportPaperStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case followTheme = "followTheme"
    case warmPaper = "warmPaper"
    case midnightInk = "midnightInk"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .followTheme: return "跟随主题"
        case .warmPaper: return "雅致宣纸"
        case .midnightInk: return "深夜墨蓝"
        }
    }
}

enum MonthlyReportModule: String, Codable, CaseIterable, Identifiable, Sendable {
    case splitBar = "splitBar"
    case calendarOrRhythm = "calendarOrRhythm"
    case metricsGrid = "metricsGrid"
    case topBooks = "topBooks"
    case excerpt = "excerpt"
    case tasteTags = "tasteTags"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .splitBar: return "阅读 / 听书分流"
        case .calendarOrRhythm: return "月历足迹 / 周节律"
        case .metricsGrid: return "核心数据指标"
        case .topBooks: return "本月常读书封榜"
        case .excerpt: return "本月最长摘录"
        case .tasteTags: return "阅读风味标签"
        }
    }
}

struct MonthlyReportPreferences: Codable, Equatable, Sendable {
    var selectedTemplateID: String = MonthlyReportNativeTemplate.studyJournal.rawValue
    var paperStyle: MonthlyReportPaperStyle = .followTheme
    var customSubtitle: String = ""
    var customSealText: String = ""
    var hideBookList: Bool = false
    var hiddenModules: [MonthlyReportModule] = []

    var selectedNativeTemplate: MonthlyReportNativeTemplate? {
        MonthlyReportNativeTemplate(rawValue: selectedTemplateID)
    }

    func isModuleVisible(_ module: MonthlyReportModule) -> Bool {
        if module == .topBooks && hideBookList { return false }
        return !hiddenModules.contains(module)
    }

    mutating func setModuleVisible(_ module: MonthlyReportModule, visible: Bool) {
        if visible {
            hiddenModules.removeAll { $0 == module }
        } else if !hiddenModules.contains(module) {
            hiddenModules.append(module)
        }
    }

    func resolvedSubtitle(for report: MonthlyReadingReport) -> String {
        let trimmed = customSubtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "一页一页，走过\(report.chineseMonthName)。" : trimmed
    }

    func resolvedSealText(for report: MonthlyReadingReport) -> String {
        let trimmed = customSealText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return report.suggestedSealText }
        return String(trimmed.prefix(4))
    }
}

// MARK: - Standalone Custom HTML/CSS Template Model (NOT embedded in ThemePack)

struct MonthlyReportHTMLTemplate: Identifiable, Codable, Equatable, Sendable {
    static let formatTag = "guanye.monthlyReportTemplate.v1"
    static let maxTemplateCharacters = 60_000

    let id: UUID
    var name: String
    var tagline: String
    var htmlTemplate: String
    var cssTemplate: String
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        tagline: String = "",
        htmlTemplate: String,
        cssTemplate: String,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.name = name
        self.tagline = tagline
        self.htmlTemplate = htmlTemplate
        self.cssTemplate = cssTemplate
        self.updatedAt = updatedAt
    }

    var selectionKey: String {
        "custom.\(id.uuidString)"
    }
}

struct MonthlyReportTemplateEnvelope: Codable, Sendable {
    var format: String = MonthlyReportHTMLTemplate.formatTag
    var name: String
    var tagline: String = ""
    var htmlTemplate: String
    var cssTemplate: String
}

// MARK: - Import Parser (Standalone JSON & File Auto-Import)

enum MonthlyReportTemplateImportParser {
    enum ImportError: LocalizedError {
        case invalidJSON
        case unrecognizedFormat
        case templateTooLarge

        var errorDescription: String? {
            switch self {
            case .invalidJSON:
                return "JSON 格式不正确，请检查引号或大括号是否完整"
            case .unrecognizedFormat:
                return "未识别到月报模板字段（需要包含 htmlTemplate 或 cssTemplate，且建议带 format: \"guanye.monthlyReportTemplate.v1\"）"
            case .templateTooLarge:
                return "模板体积超过上限（60,000 字符）"
            }
        }
    }

    static func looksLikeMonthlyReportTemplateJSON(_ parsed: Any) -> Bool {
        if let dict = parsed as? [String: Any] {
            if let format = dict["format"] as? String,
               format.lowercased().contains("monthlyreporttemplate") {
                return true
            }
            if dict["monthlyReportTemplates"] is [[String: Any]] {
                return true
            }
            if let list = dict["templates"] as? [[String: Any]],
               let first = list.first,
               looksLikeSingleTemplateDict(first) {
                return true
            }
            return looksLikeSingleTemplateDict(dict)
        }
        if let arr = parsed as? [[String: Any]],
           let first = arr.first {
            return looksLikeSingleTemplateDict(first)
        }
        return false
    }

    private static func looksLikeSingleTemplateDict(_ dict: [String: Any]) -> Bool {
        if let format = dict["format"] as? String,
           format.lowercased().contains("monthlyreporttemplate") {
            return true
        }
        // Distinguish from BookDetailTemplate (which uses `layoutStyle` / `tocPreviewCount` / `config`)
        if dict["layoutStyle"] != nil || dict["tocPreviewCount"] != nil || dict["bookDetail"] != nil {
            return false
        }
        // Distinguish from JournalWidgetDefinition (which uses `size` / `kind` / `schemaVersion`)
        if dict["schemaVersion"] != nil && dict["size"] != nil {
            return false
        }
        let html = (dict["htmlTemplate"] as? String) ?? (dict["html"] as? String) ?? ""
        let hasMonthlySignal = html.contains("{{totalMinutes}}")
            || html.contains("{{monthKey}}")
            || html.contains("{{calendarSVG}}")
            || html.contains("{{topBooksHTML}}")
            || html.contains("{{readingMinutes}}")
            || (dict["type"] as? String)?.lowercased() == "monthly_report"
        return hasMonthlySignal
    }

    static func parse(from data: Data, defaultName: String = "自定义月报模板") throws -> [MonthlyReportHTMLTemplate] {
        guard let parsed = try? JSONSerialization.jsonObject(with: data) else {
            throw ImportError.invalidJSON
        }

        var dicts: [[String: Any]] = []
        if let obj = parsed as? [String: Any] {
            if let list = (obj["monthlyReportTemplates"] as? [[String: Any]]) ?? (obj["templates"] as? [[String: Any]]) {
                dicts = list
            } else {
                dicts = [obj]
            }
        } else if let arr = parsed as? [[String: Any]] {
            dicts = arr
        } else {
            throw ImportError.unrecognizedFormat
        }

        var results: [MonthlyReportHTMLTemplate] = []
        for (idx, dict) in dicts.enumerated() {
            guard let html = ((dict["htmlTemplate"] as? String) ?? (dict["html"] as? String))?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !html.isEmpty else {
                continue
            }
            let css = ((dict["cssTemplate"] as? String) ?? (dict["css"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if html.count + css.count > MonthlyReportHTMLTemplate.maxTemplateCharacters {
                throw ImportError.templateTooLarge
            }
            let rawName = (dict["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let name = rawName.isEmpty ? (dicts.count > 1 ? "\(defaultName) \(idx + 1)" : defaultName) : rawName
            let tagline = (dict["tagline"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            results.append(MonthlyReportHTMLTemplate(
                name: name,
                tagline: tagline,
                htmlTemplate: html,
                cssTemplate: css
            ))
        }

        guard !results.isEmpty else {
            throw ImportError.unrecognizedFormat
        }
        return results
    }
}

// MARK: - Standalone Store (Independent from ThemePack)

@Observable
@MainActor
final class MonthlyReportTemplateStore {
    static let shared = MonthlyReportTemplateStore()

    private static let prefsKey = "guanye.monthlyReport.preferences.v1"

    var preferences: MonthlyReportPreferences {
        didSet { savePreferences() }
    }

    private(set) var userTemplates: [MonthlyReportHTMLTemplate] = []

    private let storageURL: URL
    private let userDefaults: UserDefaults

    init(storageDirectory: URL? = nil, userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        let baseDir = storageDirectory ?? {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            return appSupport.appendingPathComponent("MonthlyReportTemplates", isDirectory: true)
        }()
        try? FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
        self.storageURL = baseDir.appendingPathComponent("templates.json")

        if let raw = userDefaults.data(forKey: Self.prefsKey),
           let decoded = try? JSONDecoder().decode(MonthlyReportPreferences.self, from: raw) {
            self.preferences = decoded
        } else {
            self.preferences = MonthlyReportPreferences()
        }

        if let data = try? Data(contentsOf: storageURL),
           let decoded = try? JSONDecoder().decode([MonthlyReportHTMLTemplate].self, from: data) {
            self.userTemplates = decoded
        }
    }

    var builtInStarterHTMLTemplates: [MonthlyReportHTMLTemplate] {
        Self.starterTemplates
    }

    var allHTMLTemplates: [MonthlyReportHTMLTemplate] {
        userTemplates + builtInStarterHTMLTemplates
    }

    func activeCustomTemplate() -> MonthlyReportHTMLTemplate? {
        guard preferences.selectedNativeTemplate == nil else { return nil }
        return allHTMLTemplates.first { $0.selectionKey == preferences.selectedTemplateID }
    }

    func isStarterTemplate(_ template: MonthlyReportHTMLTemplate) -> Bool {
        builtInStarterHTMLTemplates.contains { $0.id == template.id }
    }

    func selectNative(_ native: MonthlyReportNativeTemplate) {
        preferences.selectedTemplateID = native.rawValue
    }

    func selectCustom(_ template: MonthlyReportHTMLTemplate) {
        preferences.selectedTemplateID = template.selectionKey
    }

    @discardableResult
    func saveNewTemplate(name: String, tagline: String = "", htmlTemplate: String, cssTemplate: String) -> MonthlyReportHTMLTemplate {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let tpl = MonthlyReportHTMLTemplate(
            name: cleanName.isEmpty ? "自定义月报" : cleanName,
            tagline: tagline.trimmingCharacters(in: .whitespacesAndNewlines),
            htmlTemplate: htmlTemplate,
            cssTemplate: cssTemplate,
            updatedAt: .now
        )
        userTemplates.insert(tpl, at: 0)
        persistTemplates()
        return tpl
    }

    func updateTemplate(_ template: MonthlyReportHTMLTemplate) {
        var updated = template
        updated.updatedAt = .now
        if let idx = userTemplates.firstIndex(where: { $0.id == template.id }) {
            userTemplates[idx] = updated
        } else {
            // Editing a built-in starter saves as a user copy and selects it
            let copy = MonthlyReportHTMLTemplate(
                name: updated.name.hasSuffix("（自定义）") ? updated.name : "\(updated.name)（自定义）",
                tagline: updated.tagline,
                htmlTemplate: updated.htmlTemplate,
                cssTemplate: updated.cssTemplate,
                updatedAt: .now
            )
            userTemplates.insert(copy, at: 0)
            preferences.selectedTemplateID = copy.selectionKey
        }
        persistTemplates()
    }

    @discardableResult
    func duplicateTemplate(_ template: MonthlyReportHTMLTemplate) -> MonthlyReportHTMLTemplate {
        saveNewTemplate(
            name: "\(template.name) 副本",
            tagline: template.tagline,
            htmlTemplate: template.htmlTemplate,
            cssTemplate: template.cssTemplate
        )
    }

    func deleteTemplate(id: UUID) {
        let removedKey = "custom.\(id.uuidString)"
        userTemplates.removeAll { $0.id == id }
        if preferences.selectedTemplateID == removedKey {
            preferences.selectedTemplateID = MonthlyReportNativeTemplate.studyJournal.rawValue
        }
        persistTemplates()
    }

    @discardableResult
    func importTemplates(from data: Data, defaultName: String = "导入的月报模板", selectFirst: Bool = false) throws -> [MonthlyReportHTMLTemplate] {
        let parsed = try MonthlyReportTemplateImportParser.parse(from: data, defaultName: defaultName)
        var saved: [MonthlyReportHTMLTemplate] = []
        for item in parsed {
            let created = saveNewTemplate(
                name: item.name,
                tagline: item.tagline,
                htmlTemplate: item.htmlTemplate,
                cssTemplate: item.cssTemplate
            )
            saved.append(created)
        }
        if selectFirst, let first = saved.first {
            selectCustom(first)
        }
        return saved
    }

    func exportJSONData(for template: MonthlyReportHTMLTemplate) throws -> Data {
        let envelope = MonthlyReportTemplateEnvelope(
            name: template.name,
            tagline: template.tagline,
            htmlTemplate: template.htmlTemplate,
            cssTemplate: template.cssTemplate
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(envelope)
    }

    func exportTempFile(for template: MonthlyReportHTMLTemplate) throws -> URL {
        let data = try exportJSONData(for: template)
        let safeFileName = template.name
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let fileName = (safeFileName.isEmpty ? "观页月报模板" : safeFileName) + ".guanyereport.json"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        try data.write(to: url, options: .atomic)
        return url
    }

    func resetVisualPreferences() {
        let currentTemplate = preferences.selectedTemplateID
        var fresh = MonthlyReportPreferences()
        fresh.selectedTemplateID = currentTemplate
        preferences = fresh
    }

    private func savePreferences() {
        if let data = try? JSONEncoder().encode(preferences) {
            userDefaults.set(data, forKey: Self.prefsKey)
        }
    }

    private func persistTemplates() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(userTemplates) {
            try? data.write(to: storageURL, options: .atomic)
        }
    }
}

// MARK: - Sandboxed HTML/CSS Poster Builder

enum MonthlyReportHTMLBuilder {
    struct ThemeTokens: Sendable {
        let isDark: Bool
        let bgHex: String
        let surfaceHex: String
        let elevatedHex: String
        let inkHex: String
        let inkSecondaryHex: String
        let inkMutedHex: String
        let accentHex: String
        let accentSecondaryHex: String
        let borderHex: String
    }

    struct ResolvedBookCoverData: Sendable {
        let bookKey: String
        let dataURL: String
    }

    static func sanitizeHTML(_ raw: String) -> String {
        var result = raw
        let dangerousTagPatterns = [
            #"(?is)<script\b[^>]*>.*?</script>"#,
            #"(?is)<script\b[^>]*/>"#,
            #"(?is)<iframe\b[^>]*>.*?</iframe>"#,
            #"(?is)<iframe\b[^>]*/>"#,
            #"(?is)<object\b[^>]*>.*?</object>"#,
            #"(?is)<embed\b[^>]*>"#,
            #"(?is)<link\b[^>]*>"#,
            #"(?is)<meta\b[^>]*>"#,
            #"(?is)<base\b[^>]*>"#
        ]
        for pattern in dangerousTagPatterns {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let range = NSRange(result.startIndex..<result.endIndex, in: result)
                result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "")
            }
        }
        // Strip inline event handlers like onclick="..." and javascript: URIs
        let attrPatterns = [
            #"(?i)\son[a-z]+\s*=\s*\"[^\"]*\""#,
            #"(?i)\son[a-z]+\s*=\s*'[^']*'"#,
            #"(?i)javascript\s*:"#
        ]
        for pattern in attrPatterns {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let range = NSRange(result.startIndex..<result.endIndex, in: result)
                result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "")
            }
        }
        return result
    }

    static func sanitizeCSS(_ raw: String) -> String {
        var result = raw
            .replacingOccurrences(of: "</style", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "@import", with: "/*blocked*/", options: .caseInsensitive)
        if let regex = try? NSRegularExpression(pattern: #"(?i)url\(\s*['"]?\s*https?://[^)]*\)"#) {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "none")
        }
        return result
    }

    static func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    static func buildDocument(
        template: MonthlyReportHTMLTemplate,
        report: MonthlyReadingReport,
        preferences: MonthlyReportPreferences,
        tokens: ThemeTokens,
        coverDataByBookKey: [String: String]
    ) -> String {
        let safeHTML = sanitizeHTML(template.htmlTemplate)
        let safeCSS = sanitizeCSS(template.cssTemplate)

        let subtitle = preferences.resolvedSubtitle(for: report)
        let sealText = preferences.resolvedSealText(for: report)
        let hideBooks = preferences.hideBookList

        let topBooks = hideBooks ? [] : report.topBooks
        let book1Title = topBooks.indices.contains(0) ? topBooks[0].displayTitle : ""
        let book2Title = topBooks.indices.contains(1) ? topBooks[1].displayTitle : ""
        let book3Title = topBooks.indices.contains(2) ? topBooks[2].displayTitle : ""

        let book1Minutes = topBooks.indices.contains(0) ? "\(topBooks[0].minutes)" : "0"
        let book2Minutes = topBooks.indices.contains(1) ? "\(topBooks[1].minutes)" : "0"
        let book3Minutes = topBooks.indices.contains(2) ? "\(topBooks[2].minutes)" : "0"

        let book1Cover = topBooks.indices.contains(0) ? (coverDataByBookKey[topBooks[0].id] ?? "") : ""
        let book2Cover = topBooks.indices.contains(1) ? (coverDataByBookKey[topBooks[1].id] ?? "") : ""
        let book3Cover = topBooks.indices.contains(2) ? (coverDataByBookKey[topBooks[2].id] ?? "") : ""

        let calendarSVG = buildCalendarSVG(report: report, tokens: tokens)
        let rhythmSVG = buildRhythmSVG(report: report, tokens: tokens)
        let topBooksHTML = buildTopBooksHTML(
            report: report,
            hideBooks: hideBooks,
            coverDataByBookKey: coverDataByBookKey
        )
        let tasteTagsHTML = report.tasteTags
            .map { "<span class=\"gy-tag\">\(escapeHTML($0))</span>" }
            .joined()
        let excerptBlockHTML: String = {
            guard preferences.isModuleVisible(.excerpt),
                  let excerpt = report.topExcerpt,
                  !excerpt.isEmpty else { return "" }
            return """
            <div class="gy-excerpt-box">
              <div class="gy-excerpt-label">本月摘录</div>
              <div class="gy-excerpt-text">「\(escapeHTML(excerpt))」</div>
            </div>
            """
        }()

        let replacements: [(String, String)] = [
            ("{{monthKey}}", escapeHTML(report.monthKey)),
            ("{{year}}", "\(report.year)"),
            ("{{month}}", "\(report.month)"),
            ("{{monthPadded}}", String(format: "%02d", report.month)),
            ("{{monthChinese}}", escapeHTML(report.chineseMonthName)),
            ("{{displayYearMonth}}", escapeHTML(report.displayYearMonthTitle)),
            ("{{subtitle}}", escapeHTML(subtitle)),
            ("{{sealText}}", escapeHTML(sealText)),
            ("{{totalMinutes}}", "\(report.totalMinutes)"),
            ("{{totalHours}}", escapeHTML(report.formattedTotalHours)),
            ("{{readingMinutes}}", "\(report.readingMinutes)"),
            ("{{listeningMinutes}}", "\(report.listeningMinutes)"),
            ("{{readingPercent}}", "\(report.readingPercent)"),
            ("{{listeningPercent}}", "\(report.listeningPercent)"),
            ("{{activeDays}}", "\(report.activeDays)"),
            ("{{daysInMonth}}", "\(report.daysInMonth)"),
            ("{{streakDays}}", "\(report.streakDays)"),
            ("{{dailyAvgMinutes}}", "\(report.dailyAverageMinutes)"),
            ("{{distinctBooksCount}}", "\(report.distinctBooksCount)"),
            ("{{excerptCount}}", "\(report.excerptCount)"),
            ("{{peakHour}}", escapeHTML(report.peakHourShortText)),
            ("{{peakHourLabel}}", escapeHTML(report.peakHourLabel)),
            ("{{peakWeekdayCaption}}", escapeHTML(report.peakWeekdayCaption)),
            ("{{deltaBadge}}", escapeHTML(report.monthOverMonthBadgeText ?? "")),
            ("{{topExcerpt}}", escapeHTML(report.topExcerpt ?? "")),
            ("{{topBook1Title}}", escapeHTML(book1Title)),
            ("{{topBook2Title}}", escapeHTML(book2Title)),
            ("{{topBook3Title}}", escapeHTML(book3Title)),
            ("{{topBook1Minutes}}", book1Minutes),
            ("{{topBook2Minutes}}", book2Minutes),
            ("{{topBook3Minutes}}", book3Minutes),
            ("{{topBook1Cover}}", book1Cover),
            ("{{topBook2Cover}}", book2Cover),
            ("{{topBook3Cover}}", book3Cover),
            ("{{calendarSVG}}", calendarSVG),
            ("{{rhythmSVG}}", rhythmSVG),
            ("{{topBooksHTML}}", topBooksHTML),
            ("{{tasteTagsHTML}}", tasteTagsHTML),
            ("{{excerptBlockHTML}}", excerptBlockHTML)
        ]

        var body = safeHTML
        for (token, value) in replacements {
            body = body.replacingOccurrences(of: token, with: value)
        }

        return """
        <!doctype html>
        <html lang="zh-CN">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no,viewport-fit=cover">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:;">
        <style>
          :root {
            --bg: \(tokens.bgHex);
            --surface: \(tokens.surfaceHex);
            --elevated: \(tokens.elevatedHex);
            --ink: \(tokens.inkHex);
            --ink-secondary: \(tokens.inkSecondaryHex);
            --ink-muted: \(tokens.inkMutedHex);
            --accent: \(tokens.accentHex);
            --accent-2: \(tokens.accentSecondaryHex);
            --border: \(tokens.borderHex);
          }
          * { box-sizing: border-box; }
          html, body {
            margin: 0;
            padding: 0;
            width: 390px;
            min-height: 480px;
            height: auto;
            background: var(--bg);
            color: var(--ink);
            font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", "Hiragino Sans GB", sans-serif;
            -webkit-font-smoothing: antialiased;
          }
          .gy-tag {
            display: inline-block;
            padding: 4px 10px;
            border-radius: 999px;
            font-size: 11px;
            background: var(--elevated);
            color: var(--ink-secondary);
            border: 1px solid var(--border);
            margin-right: 6px;
          }
          .gy-books-list { display: flex; flex-direction: column; gap: 10px; }
          .gy-book-row { display: flex; align-items: center; gap: 10px; }
          .gy-book-cover {
            width: 32px; height: 44px; border-radius: 5px; overflow: hidden; flex-shrink: 0;
            background: var(--elevated); border: 1px solid var(--border);
            display: flex; align-items: center; justify-content: center;
            font-size: 9px; font-weight: 600; color: var(--ink-secondary); text-align: center; padding: 2px;
          }
          .gy-book-cover img { width: 100%; height: 100%; object-fit: cover; display: block; }
          .gy-book-meta { flex: 1; min-width: 0; }
          .gy-book-top { display: flex; justify-content: space-between; align-items: baseline; gap: 8px; }
          .gy-book-title { font-size: 13px; font-weight: 600; color: var(--ink); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
          .gy-book-mins { font-size: 11px; color: var(--ink-muted); font-variant-numeric: tabular-nums; flex-shrink: 0; }
          .gy-book-bar { margin-top: 5px; height: 4px; border-radius: 999px; background: var(--elevated); overflow: hidden; }
          .gy-book-bar-fill { height: 100%; border-radius: 999px; background: var(--accent); }
          .gy-book-privacy {
            padding: 10px 12px; border-radius: 10px; background: var(--elevated);
            font-size: 12px; color: var(--ink-muted); text-align: center;
          }
          .gy-excerpt-box {
            padding: 12px 14px; border-radius: 10px; background: var(--elevated);
            border-left: 3px solid var(--accent);
          }
          .gy-excerpt-label { font-size: 10px; color: var(--ink-muted); margin-bottom: 4px; letter-spacing: 0.08em; }
          .gy-excerpt-text { font-size: 13px; line-height: 1.6; color: var(--ink); font-family: "Songti SC", "STSong", serif; }
          \(safeCSS)
        </style>
        </head>
        <body>\(body)</body>
        </html>
        """
    }

    private static func buildCalendarSVG(report: MonthlyReadingReport, tokens: ThemeTokens) -> String {
        let cellW = 42
        let cellH = 26
        let gapX = 6
        let gapY = 6
        let headerH = 20
        let totalSlots = report.firstWeekdayMondayBased + report.daysInMonth
        let rows = Int(ceil(Double(totalSlots) / 7.0))
        let width = 7 * cellW + 6 * gapX
        let height = headerH + rows * cellH + max(0, rows - 1) * gapY

        let weekdays = ["一", "二", "三", "四", "五", "六", "日"]
        var svg = "<svg viewBox=\"0 0 \(width) \(height)\" width=\"100%\" xmlns=\"http://www.w3.org/2000/svg\">"
        for (idx, label) in weekdays.enumerated() {
            let cx = idx * (cellW + gapX) + cellW / 2
            svg += "<text x=\"\(cx)\" y=\"12\" text-anchor=\"middle\" font-size=\"10\" fill=\"\(tokens.inkMutedHex)\">\(label)</text>"
        }

        for day in report.calendarDays {
            let slot = report.firstWeekdayMondayBased + day.day - 1
            let col = slot % 7
            let row = slot / 7
            let x = col * (cellW + gapX)
            let y = headerH + row * (cellH + gapY)
            let baseAccent = day.dominantListening ? tokens.accentSecondaryHex : tokens.accentHex
            let fillOpacity: Double
            let textFill: String
            switch day.level {
            case 0:
                fillOpacity = 0.0
                textFill = tokens.inkMutedHex
            case 1:
                fillOpacity = 0.22
                textFill = tokens.inkHex
            case 2:
                fillOpacity = 0.45
                textFill = tokens.inkHex
            case 3:
                fillOpacity = 0.72
                textFill = "#FFFFFF"
            default:
                fillOpacity = 0.96
                textFill = "#FFFFFF"
            }
            if day.level > 0 {
                svg += "<rect x=\"\(x)\" y=\"\(y)\" width=\"\(cellW)\" height=\"\(cellH)\" rx=\"6\" fill=\"\(baseAccent)\" fill-opacity=\"\(String(format: "%.2f", fillOpacity))\"/>"
            }
            svg += "<text x=\"\(x + cellW / 2)\" y=\"\(y + 17)\" text-anchor=\"middle\" font-size=\"11\" font-weight=\"\(day.level > 0 ? "600" : "400")\" fill=\"\(textFill)\">\(day.day)</text>"
        }
        svg += "</svg>"
        return svg
    }

    private static func buildRhythmSVG(report: MonthlyReadingReport, tokens: ThemeTokens) -> String {
        let width = 280
        let height = 96
        let barW = 22
        let gap = 18
        let maxBarH = 62.0
        var svg = "<svg viewBox=\"0 0 \(width) \(height)\" width=\"100%\" xmlns=\"http://www.w3.org/2000/svg\">"
        for (idx, item) in report.weekdayRhythm.enumerated() {
            let x = 8 + idx * (barW + gap)
            let barH = max(8.0, item.share * maxBarH)
            let y = 72.0 - barH
            let fill = item.isPeak ? tokens.accentHex : tokens.inkMutedHex
            let opacity = item.isPeak ? "1.0" : "0.24"
            svg += "<rect x=\"\(x)\" y=\"\(String(format: "%.1f", y))\" width=\"\(barW)\" height=\"\(String(format: "%.1f", barH))\" rx=\"6\" fill=\"\(fill)\" fill-opacity=\"\(opacity)\"/>"
            svg += "<text x=\"\(x + barW / 2)\" y=\"90\" text-anchor=\"middle\" font-size=\"11\" font-weight=\"\(item.isPeak ? "700" : "400")\" fill=\"\(item.isPeak ? tokens.accentHex : tokens.inkMutedHex)\">\(item.label)</text>"
        }
        svg += "</svg>"
        return svg
    }

    private static func buildTopBooksHTML(
        report: MonthlyReadingReport,
        hideBooks: Bool,
        coverDataByBookKey: [String: String]
    ) -> String {
        if hideBooks {
            return "<div class=\"gy-book-privacy\">已开启隐私模式 · 本月共涉猎 \(report.distinctBooksCount) 本作品</div>"
        }
        guard !report.topBooks.isEmpty else {
            return "<div class=\"gy-book-privacy\">本月暂无阅读书目记录</div>"
        }
        let rows = report.topBooks.map { book -> String in
            let title = escapeHTML(book.displayTitle)
            let shortTitle = escapeHTML(String(book.displayTitle.prefix(4)))
            let coverHTML: String
            if let dataURL = coverDataByBookKey[book.id], !dataURL.isEmpty {
                coverHTML = "<div class=\"gy-book-cover\"><img src=\"\(dataURL)\" alt=\"\"></div>"
            } else {
                coverHTML = "<div class=\"gy-book-cover\">\(shortTitle)</div>"
            }
            let pct = Int((book.shareOfTop * 100.0).rounded())
            return """
            <div class="gy-book-row">
              \(coverHTML)
              <div class="gy-book-meta">
                <div class="gy-book-top">
                  <span class="gy-book-title">\(title)</span>
                  <span class="gy-book-mins">\(book.minutes) 分</span>
                </div>
                <div class="gy-book-bar"><div class="gy-book-bar-fill" style="width:\(pct)%;"></div></div>
              </div>
            </div>
            """
        }
        return "<div class=\"gy-books-list\">\(rows.joined())</div>"
    }
}

// MARK: - Starter HTML/CSS Templates & Copyable AI Prompt Guide

extension MonthlyReportTemplateStore {
    static let starterTemplates: [MonthlyReportHTMLTemplate] = [
        MonthlyReportHTMLTemplate(
            id: UUID(uuidString: "A10E4B20-9F42-4B7C-9D01-110000000001")!,
            name: "复古报刊头版",
            tagline: "双栏排版、粗黑报头与木刻风分隔线",
            htmlTemplate: """
            <div class="news-sheet">
              <div class="news-mast">
                <div class="news-meta">
                  <span>GUANYE GAZETTE · NO.{{year}}{{monthPadded}}</span>
                  <span>{{peakWeekdayCaption}}</span>
                </div>
                <div class="news-title">观页书房月报</div>
                <div class="news-sub">{{displayYearMonth}}特刊 · {{subtitle}}</div>
              </div>
              <div class="news-hero">
                <div class="news-kpi">
                  <div class="news-big">{{totalMinutes}}<span class="news-unit">分钟</span></div>
                  <div class="news-hours">累计 {{totalHours}} 小时 · {{deltaBadge}}</div>
                </div>
                <div class="news-seal">{{sealText}}</div>
              </div>
              <div class="news-split">
                <div class="news-split-bar">
                  <div class="news-split-read" style="width:{{readingPercent}}%"></div>
                  <div class="news-split-listen" style="width:{{listeningPercent}}%"></div>
                </div>
                <div class="news-split-labels">
                  <span>纸墨阅读 {{readingMinutes}} 分 ({{readingPercent}}%)</span>
                  <span>有声伴读 {{listeningMinutes}} 分 ({{listeningPercent}}%)</span>
                </div>
              </div>
              <div class="news-grid">
                <div class="news-cell"><div class="k">读过</div><div class="v">{{activeDays}} 天</div></div>
                <div class="news-cell"><div class="k">连读</div><div class="v">{{streakDays}} 天</div></div>
                <div class="news-cell"><div class="k">日均</div><div class="v">{{dailyAvgMinutes}} 分</div></div>
                <div class="news-cell"><div class="k">峰值</div><div class="v">{{peakHour}}</div></div>
              </div>
              <div class="news-section">
                <div class="news-sec-title">本月阅读月历</div>
                {{calendarSVG}}
              </div>
              <div class="news-section">
                <div class="news-sec-title">头版常读榜单</div>
                {{topBooksHTML}}
              </div>
              {{excerptBlockHTML}}
              <div class="news-foot">观页 GUANYE · {{monthKey}} · 纸墨留痕</div>
            </div>
            """,
            cssTemplate: """
            .news-sheet { padding: 22px 20px; background: var(--bg); color: var(--ink); font-family: "Songti SC", "STSong", serif; }
            .news-mast { border-top: 3px solid var(--ink); border-bottom: 1px solid var(--ink); padding: 8px 0 10px; text-align: center; }
            .news-meta { display: flex; justify-content: space-between; font-size: 9px; letter-spacing: 0.1em; color: var(--ink-muted); font-family: -apple-system, sans-serif; }
            .news-title { font-size: 28px; font-weight: 800; letter-spacing: 0.18em; margin: 6px 0 4px; }
            .news-sub { font-size: 11px; color: var(--ink-secondary); }
            .news-hero { display: flex; justify-content: space-between; align-items: center; padding: 16px 0 12px; border-bottom: 1px dashed var(--border); }
            .news-big { font-size: 46px; font-weight: 700; line-height: 1; color: var(--accent); font-family: -apple-system, sans-serif; font-variant-numeric: tabular-nums; }
            .news-unit { font-size: 13px; color: var(--ink-secondary); margin-left: 4px; font-weight: 500; }
            .news-hours { margin-top: 6px; font-size: 11px; color: var(--ink-muted); font-family: -apple-system, sans-serif; }
            .news-seal { writing-mode: vertical-rl; border: 1.5px solid var(--accent); color: var(--accent); padding: 6px 4px; font-size: 13px; font-weight: 700; letter-spacing: 0.14em; border-radius: 4px; }
            .news-split { margin: 12px 0 14px; }
            .news-split-bar { display: flex; height: 7px; border-radius: 999px; overflow: hidden; background: var(--elevated); gap: 2px; }
            .news-split-read { background: var(--accent); }
            .news-split-listen { background: var(--accent-2); }
            .news-split-labels { display: flex; justify-content: space-between; margin-top: 5px; font-size: 10px; color: var(--ink-secondary); font-family: -apple-system, sans-serif; }
            .news-grid { display: grid; grid-template-columns: repeat(4, 1fr); gap: 8px; margin-bottom: 16px; }
            .news-cell { border: 1px solid var(--border); background: var(--surface); border-radius: 8px; padding: 8px 6px; text-align: center; }
            .news-cell .k { font-size: 10px; color: var(--ink-muted); font-family: -apple-system, sans-serif; }
            .news-cell .v { font-size: 14px; font-weight: 700; margin-top: 2px; font-family: -apple-system, sans-serif; }
            .news-section { margin-bottom: 16px; }
            .news-sec-title { font-size: 12px; font-weight: 700; letter-spacing: 0.12em; color: var(--ink-secondary); border-left: 3px solid var(--accent); padding-left: 8px; margin-bottom: 10px; }
            .news-foot { margin-top: 14px; padding-top: 10px; border-top: 1px solid var(--border); text-align: center; font-size: 10px; letter-spacing: 0.14em; color: var(--ink-muted); font-family: -apple-system, sans-serif; }
            """
        ),
        MonthlyReportHTMLTemplate(
            id: UUID(uuidString: "A10E4B20-9F42-4B7C-9D01-110000000002")!,
            name: "胶片拍立得月志",
            tagline: "相纸留白、胶片编号与周节律柱图",
            htmlTemplate: """
            <div class="film-wrap">
              <div class="film-frame">
                <div class="film-top">
                  <span class="film-code">ROLL {{year}}·{{monthPadded}}</span>
                  <span class="film-badge">{{sealText}}</span>
                </div>
                <div class="film-stat-card">
                  <div class="film-num">{{totalMinutes}}<span>MIN</span></div>
                  <div class="film-desc">{{displayYearMonth}} · 共 {{totalHours}} 小时 · 偏好 {{peakHourLabel}}</div>
                  <div class="film-pills">
                    <span>阅读 {{readingMinutes}}分</span>
                    <span>听书 {{listeningMinutes}}分</span>
                    <span>连读 {{streakDays}}天</span>
                  </div>
                </div>
                <div class="film-rhythm">
                  <div class="film-subhead">周节律 · {{peakWeekdayCaption}}</div>
                  {{rhythmSVG}}
                </div>
                <div class="film-books">
                  <div class="film-subhead">本月留影书目</div>
                  {{topBooksHTML}}
                </div>
                <div class="film-tags">{{tasteTagsHTML}}</div>
              </div>
              <div class="film-caption">
                <div class="film-motto">{{subtitle}}</div>
                <div class="film-sign">GUANYE STUDIO · {{monthKey}}</div>
              </div>
            </div>
            """,
            cssTemplate: """
            .film-wrap { padding: 18px; background: var(--elevated); color: var(--ink); }
            .film-frame { background: var(--surface); border-radius: 16px; padding: 18px 16px; border: 1px solid var(--border); }
            .film-top { display: flex; justify-content: space-between; align-items: center; margin-bottom: 14px; }
            .film-code { font-size: 11px; letter-spacing: 0.16em; color: var(--ink-muted); font-weight: 600; }
            .film-badge { font-size: 11px; font-weight: 700; padding: 3px 9px; border-radius: 999px; background: var(--accent); color: #fff; }
            .film-stat-card { text-align: center; padding: 14px 10px; border-radius: 12px; background: var(--bg); border: 1px solid var(--border); margin-bottom: 14px; }
            .film-num { font-size: 44px; font-weight: 800; letter-spacing: -0.02em; color: var(--ink); line-height: 1; }
            .film-num span { font-size: 13px; color: var(--accent); margin-left: 5px; letter-spacing: 0.12em; }
            .film-desc { margin-top: 8px; font-size: 11px; color: var(--ink-secondary); }
            .film-pills { display: flex; justify-content: center; gap: 6px; margin-top: 10px; flex-wrap: wrap; }
            .film-pills span { font-size: 10px; padding: 3px 8px; border-radius: 999px; background: var(--surface); border: 1px solid var(--border); color: var(--ink-secondary); }
            .film-rhythm, .film-books { margin-bottom: 14px; }
            .film-subhead { font-size: 11px; font-weight: 600; color: var(--ink-muted); margin-bottom: 8px; letter-spacing: 0.06em; }
            .film-tags { margin-top: 6px; }
            .film-caption { text-align: center; padding: 14px 6px 4px; }
            .film-motto { font-family: "Songti SC", "STSong", serif; font-size: 14px; color: var(--ink); }
            .film-sign { margin-top: 5px; font-size: 9px; letter-spacing: 0.18em; color: var(--ink-muted); }
            """
        )
    ]

    /// Copy-ready AI prompt guide embedded right inside the app so users can copy & paste to any LLM.
    static let aiPromptGuideMarkdown: String = """
    # 观页（NovelReader）自定义书房月报模板 · AI 生成提示词

    请帮我生成一套「观页 App 书房月报」的独立自定义模板 JSON（不绑定主题包，可在月报工坊直接导入）。

    ## 一、严格输出格式（只输出合法 JSON，不要多余注释）

    ```json
    {
      "format": "guanye.monthlyReportTemplate.v1",
      "name": "模板名称（如：青瓷宋韵月刊 / 赛博霓虹月报）",
      "tagline": "一句话风格简介",
      "htmlTemplate": "<div class=\"poster\">...</div>",
      "cssTemplate": ".poster { ... }"
    }
    ```

    ## 二、画布与安全红线（必须遵守）
    1. **画布宽度固定 390px**，高度自适应（建议总高 640px ~ 1050px），导出为 3x Retina 长图 PNG。
    2. **离线沙盒**：严禁 `<script>`、内联 `on*=` 事件、`<iframe>`、`@import`、任何外链图片/字体 `https://...`；图标与纹饰请用纯 CSS 或内联 `<svg>` 绘制。
    3. **主题色自适应**：严禁写死死黑/死白文字，请优先使用系统注入的 CSS 变量（自动适配当前主题及「雅致宣纸 / 深夜墨蓝」底纸）：
       - `--bg`：海报底色
       - `--surface`：卡片表面色
       - `--elevated`：次级块/胶囊底色
       - `--ink` / `--ink-secondary` / `--ink-muted`：主/次/弱文字色
       - `--accent` / `--accent-2`：主题主强调色 / 次强调色（听书对比色）
       - `--border`：细边框色

    ## 三、可用数据占位符（观页自动替换真实数据）

    | 分类 | 占位符 | 说明 / 示例 |
    | :--- | :--- | :--- |
    | 日期刊头 | `{{monthKey}}` / `{{displayYearMonth}}` / `{{monthChinese}}` | `2026-12` / `2026年12月` / `十二月` |
    | 日期数字 | `{{year}}` / `{{month}}` / `{{monthPadded}}` | `2026` / `12` / `12` |
    | 自定义文案 | `{{subtitle}}` / `{{sealText}}` | 副标题文案 / 2~4 字印章（如 `夜读`） |
    | 核心时长 | `{{totalMinutes}}` / `{{totalHours}}` / `{{deltaBadge}}` | `621` / `10.4` / `+18% 较上月` |
    | 阅读听书 | `{{readingMinutes}}` / `{{listeningMinutes}}` / `{{readingPercent}}` / `{{listeningPercent}}` | `305` / `316` / `49` / `51` |
    | 坚持指标 | `{{activeDays}}` / `{{daysInMonth}}` / `{{streakDays}}` / `{{dailyAvgMinutes}}` / `{{distinctBooksCount}}` | `9` / `31` / `9` / `69` / `3` |
    | 习惯画像 | `{{peakHour}}` / `{{peakHourLabel}}` / `{{peakWeekdayCaption}}` | `22:00` / `22:00 深夜` / `周六最专注` |
    | 图表组件 | `{{calendarSVG}}` / `{{rhythmSVG}}` | 内置 31 天热力月历 SVG / 7 天周节律柱图 SVG |
    | 书单与摘录 | `{{topBooksHTML}}` / `{{tasteTagsHTML}}` / `{{excerptBlockHTML}}` | 自动带封面进度条与隐私遮罩的书单 / 口味标签 / 摘录块 |
    | 单本字段 | `{{topBook1Title}}` ~ `{{topBook3Title}}`、`{{topBook1Minutes}}` ~ `{{topBook3Minutes}}`、`{{topBook1Cover}}` ~ `{{topBook3Cover}}` | 封面为离线 `data:image/jpeg;base64,...`（可能为空，请做好兜底样式） |

    ## 四、我的风格需求
    请按以下风格为我设计这套月报模板：（在这里填入你想要的风格，例如：民国书局铅字风 / 瑞士极简网格风 / 火车票根风 / 和风手账风 / 暗夜星图风）
    """
}
