import Foundation
import Observation
import SwiftUI
import UIKit

// MARK: - Widget Size & Engine Types

enum JournalWidgetSize: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case small
    case medium
    case large

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .small: return "小"
        case .medium: return "中"
        case .large: return "大"
        }
    }

    var badgeLabel: String {
        switch self {
        case .small: return "小 1×1"
        case .medium: return "中 2×1"
        case .large: return "大 2×2"
        }
    }

    var shortGridLabel: String {
        switch self {
        case .small: return "1×1"
        case .medium: return "2×1"
        case .large: return "2×2"
        }
    }

    var isHalfWidth: Bool { self == .small }

    var preferredHeight: CGFloat {
        switch self {
        case .small: return 168
        case .medium: return 164
        case .large: return 316
        }
    }
}

enum JournalWidgetEngineKind: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case declarative
    case html

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .declarative: return "原生积木 (JSON)"
        case .html: return "离线网页 (HTML/CSS)"
        }
    }

    var shortName: String {
        switch self {
        case .declarative: return "原生积木"
        case .html: return "HTML/CSS"
        }
    }
}

// MARK: - Live Metric Fields & Declarative Blocks

enum JournalMetricField: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case todayMinutes
    case goalMinutes
    case goalProgress
    case streakDays
    case longestStreakDays
    case totalMinutes
    case totalHours
    case weekTotalMinutes
    case booksCount
    case notesCount
    case recentBookTitle
    case latestQuote
    case topMediaLabel
    case topMediaPercent

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .todayMinutes: return "今日阅读"
        case .goalMinutes: return "每日目标"
        case .goalProgress: return "目标完成率"
        case .streakDays: return "连续打卡"
        case .longestStreakDays: return "最长连续"
        case .totalMinutes: return "累计分钟"
        case .totalHours: return "累计小时"
        case .weekTotalMinutes: return "近七日合计"
        case .booksCount: return "书架藏书"
        case .notesCount: return "摘录笔记"
        case .recentBookTitle: return "最近在读"
        case .latestQuote: return "最新金句"
        case .topMediaLabel: return "主力类型"
        case .topMediaPercent: return "主力占比"
        }
    }

    var unit: String {
        switch self {
        case .todayMinutes, .goalMinutes, .totalMinutes, .weekTotalMinutes: return "分钟"
        case .goalProgress, .topMediaPercent: return "%"
        case .streakDays, .longestStreakDays: return "天"
        case .totalHours: return "小时"
        case .booksCount: return "本"
        case .notesCount: return "条"
        case .recentBookTitle, .latestQuote, .topMediaLabel: return ""
        }
    }

    var defaultIcon: String {
        switch self {
        case .todayMinutes: return "book.fill"
        case .goalMinutes: return "target"
        case .goalProgress: return "chart.pie.fill"
        case .streakDays: return "flame.fill"
        case .longestStreakDays: return "trophy.fill"
        case .totalMinutes, .totalHours: return "clock.fill"
        case .weekTotalMinutes: return "calendar.badge.clock"
        case .booksCount: return "books.vertical.fill"
        case .notesCount: return "quote.bubble.fill"
        case .recentBookTitle: return "bookmark.fill"
        case .latestQuote: return "quote.opening"
        case .topMediaLabel, .topMediaPercent: return "sparkles"
        }
    }

    var placeholderToken: String { "{{\(rawValue)}}" }
}

enum JournalDeclarativeBlockKind: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case metric
    case progressRing
    case progressBar
    case sparkline
    case miniHeatmap
    case bookCovers
    case quote
    case text

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .metric: return "数据指标"
        case .progressRing: return "目标进度环"
        case .progressBar: return "目标进度条"
        case .sparkline: return "近七日柱图"
        case .miniHeatmap: return "迷你热力格"
        case .bookCovers: return "最近书封"
        case .quote: return "书房金句"
        case .text: return "自定义文本"
        }
    }

    var systemImage: String {
        switch self {
        case .metric: return "number.square"
        case .progressRing: return "circle.dashed"
        case .progressBar: return "chart.bar.xaxis"
        case .sparkline: return "chart.bar.fill"
        case .miniHeatmap: return "square.grid.3x3.fill"
        case .bookCovers: return "books.vertical"
        case .quote: return "quote.opening"
        case .text: return "text.alignleft"
        }
    }
}

struct JournalDeclarativeBlock: Identifiable, Codable, Equatable, Sendable {
    var id: String
    var kind: JournalDeclarativeBlockKind
    var field: JournalMetricField?
    var title: String?
    var subtitle: String?
    var text: String?
    var icon: String?

    init(
        id: String = UUID().uuidString,
        kind: JournalDeclarativeBlockKind,
        field: JournalMetricField? = nil,
        title: String? = nil,
        subtitle: String? = nil,
        text: String? = nil,
        icon: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.field = field
        self.title = title
        self.subtitle = subtitle
        self.text = text
        self.icon = icon
    }
}

// MARK: - Portable Third-Party Widget Package Format (.guanyewidget.json)

struct JournalWidgetDefinition: Identifiable, Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1
    static let maxTemplateCharacters = 256 * 1024

    var schemaVersion: Int
    var id: String
    var name: String
    var author: String
    var version: String
    var summary: String
    var engine: JournalWidgetEngineKind
    var supportedSizes: [JournalWidgetSize]
    var defaultSize: JournalWidgetSize
    var accentHex: String?
    var backgroundHex: String?
    var useLiquidGlass: Bool
    var blocks: [JournalDeclarativeBlock]
    var htmlTemplate: String?
    var cssTemplate: String?
    var isBuiltInTemplate: Bool

    init(
        schemaVersion: Int = JournalWidgetDefinition.currentSchemaVersion,
        id: String = "widget.\(UUID().uuidString.lowercased())",
        name: String,
        author: String = "我",
        version: String = "1.0",
        summary: String = "",
        engine: JournalWidgetEngineKind,
        supportedSizes: [JournalWidgetSize] = [.small, .medium, .large],
        defaultSize: JournalWidgetSize = .medium,
        accentHex: String? = nil,
        backgroundHex: String? = nil,
        useLiquidGlass: Bool = true,
        blocks: [JournalDeclarativeBlock] = [],
        htmlTemplate: String? = nil,
        cssTemplate: String? = nil,
        isBuiltInTemplate: Bool = false
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.name = name
        self.author = author
        self.version = version
        self.summary = summary
        self.engine = engine
        self.supportedSizes = supportedSizes.isEmpty ? [.medium] : supportedSizes
        self.defaultSize = self.supportedSizes.contains(defaultSize) ? defaultSize : self.supportedSizes[0]
        self.accentHex = accentHex
        self.backgroundHex = backgroundHex
        self.useLiquidGlass = useLiquidGlass
        self.blocks = blocks
        self.htmlTemplate = htmlTemplate
        self.cssTemplate = cssTemplate
        self.isBuiltInTemplate = isBuiltInTemplate
    }

    enum CodingKeys: String, CodingKey {
        case schemaVersion, id, name, author, version, summary, engine
        case supportedSizes, defaultSize, accentHex, backgroundHex, useLiquidGlass
        case blocks, htmlTemplate, cssTemplate, isBuiltInTemplate
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        self.id = (try c.decodeIfPresent(String.self, forKey: .id))?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
            ?? "widget.\(UUID().uuidString.lowercased())"
        self.name = (try c.decodeIfPresent(String.self, forKey: .name))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.author = (try c.decodeIfPresent(String.self, forKey: .author))?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty ?? "第三方作者"
        self.version = (try c.decodeIfPresent(String.self, forKey: .version))?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty ?? "1.0"
        self.summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        self.engine = try c.decodeIfPresent(JournalWidgetEngineKind.self, forKey: .engine) ?? .declarative
        let decodedSizes = try c.decodeIfPresent([JournalWidgetSize].self, forKey: .supportedSizes) ?? [.small, .medium, .large]
        self.supportedSizes = decodedSizes.isEmpty ? [.medium] : decodedSizes
        let decodedDefault = try c.decodeIfPresent(JournalWidgetSize.self, forKey: .defaultSize) ?? self.supportedSizes[0]
        self.defaultSize = self.supportedSizes.contains(decodedDefault) ? decodedDefault : self.supportedSizes[0]
        self.accentHex = try c.decodeIfPresent(String.self, forKey: .accentHex)?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
        self.backgroundHex = try c.decodeIfPresent(String.self, forKey: .backgroundHex)?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
        self.useLiquidGlass = try c.decodeIfPresent(Bool.self, forKey: .useLiquidGlass) ?? true
        self.blocks = try c.decodeIfPresent([JournalDeclarativeBlock].self, forKey: .blocks) ?? []
        self.htmlTemplate = try c.decodeIfPresent(String.self, forKey: .htmlTemplate)
        self.cssTemplate = try c.decodeIfPresent(String.self, forKey: .cssTemplate)
        self.isBuiltInTemplate = try c.decodeIfPresent(Bool.self, forKey: .isBuiltInTemplate) ?? false
    }

    func normalizedSize(_ requested: JournalWidgetSize) -> JournalWidgetSize {
        supportedSizes.contains(requested) ? requested : defaultSize
    }
}

enum JournalWidgetImportError: LocalizedError {
    case invalidJSON(String)
    case missingName
    case emptyContent
    case templateTooLarge

    var errorDescription: String? {
        switch self {
        case .invalidJSON(let detail): return "小组件 JSON 解析失败：\(detail)"
        case .missingName: return "小组件缺少名称（name）"
        case .emptyContent: return "小组件内容为空：原生积木需至少 1 个 block，网页模板需填写 htmlTemplate"
        case .templateTooLarge: return "小组件模板超出 256 KB 体积限制"
        }
    }
}

// MARK: - Unified Board Entry (Built-In Modules + Custom/Third-Party Widgets)

struct JournalBoardEntry: Identifiable, Codable, Equatable, Sendable {
    var id: String
    var builtinModule: ReadingJournalModule?
    var customWidgetID: String?
    var size: JournalWidgetSize
    var customTitle: String?
    var visibleFields: [JournalMetricField]?

    init(
        id: String = UUID().uuidString,
        builtinModule: ReadingJournalModule,
        size: JournalWidgetSize? = nil,
        customTitle: String? = nil,
        visibleFields: [JournalMetricField]? = nil
    ) {
        self.id = id
        self.builtinModule = builtinModule
        self.customWidgetID = nil
        self.size = size ?? builtinModule.defaultWidgetSize
        self.customTitle = customTitle
        self.visibleFields = visibleFields
    }

    init(
        id: String = UUID().uuidString,
        customWidgetID: String,
        size: JournalWidgetSize,
        customTitle: String? = nil
    ) {
        self.id = id
        self.builtinModule = nil
        self.customWidgetID = customWidgetID
        self.size = size
        self.customTitle = customTitle
        self.visibleFields = nil
    }
}

extension ReadingJournalModule {
    var supportedWidgetSizes: [JournalWidgetSize] {
        switch self {
        case .kpiSummary, .mediaBreakdown, .recentBooks, .quoteHighlight:
            return [.small, .medium, .large]
        case .unifiedHeatmap, .bookLeaderboard, .monthlyReport,
             .calendarHeatmap, .timeSlotHeatmap, .weeklyStreakBands, .sevenDayChart, .goalsJournal:
            return [.medium, .large]
        case .calendarDiary:
            return [.large]
        }
    }

    var defaultWidgetSize: JournalWidgetSize {
        switch self {
        case .mediaBreakdown, .recentBooks: return .small
        case .kpiSummary, .quoteHighlight, .monthlyReport, .sevenDayChart: return .medium
        case .calendarDiary, .unifiedHeatmap, .bookLeaderboard,
             .calendarHeatmap, .timeSlotHeatmap, .weeklyStreakBands, .goalsJournal:
            return .large
        }
    }

    func normalizedWidgetSize(_ requested: JournalWidgetSize) -> JournalWidgetSize {
        supportedWidgetSizes.contains(requested) ? requested : defaultWidgetSize
    }
}

// MARK: - Live Data Context for Widget Rendering & Template Interpolation

struct JournalStatsSnapshot: Equatable, Sendable {
    let todayMinutes: Int
    let goalMinutes: Int
    let streakDays: Int
    let longestStreakDays: Int
    let totalMinutes: Int
    let weekDays: [Int]
    let heatmapLevels: [Int]
    let booksCount: Int
    let notesCount: Int
    let recentBookTitle: String
    let latestQuote: String
    let topMediaLabel: String
    let topMediaPercent: Int
    let todayDateText: String
    let monthLabel: String

    var goalProgressRatio: Double {
        guard goalMinutes > 0 else { return 0 }
        return min(1.0, Double(todayMinutes) / Double(goalMinutes))
    }

    var goalProgressPercent: Int {
        Int((goalProgressRatio * 100).rounded())
    }

    var totalHoursText: String {
        String(format: "%.1f", Double(totalMinutes) / 60.0)
    }

    var weekTotalMinutes: Int {
        weekDays.reduce(0, +)
    }

    var dataHash: String {
        "\(todayMinutes)-\(goalMinutes)-\(streakDays)-\(totalMinutes)-\(booksCount)-\(notesCount)-\(recentBookTitle.hashValue)-\(latestQuote.hashValue)-\(weekDays)-\(heatmapLevels.prefix(28))"
    }

    func valueString(for field: JournalMetricField) -> String {
        switch field {
        case .todayMinutes: return "\(todayMinutes)"
        case .goalMinutes: return "\(goalMinutes)"
        case .goalProgress: return "\(goalProgressPercent)"
        case .streakDays: return "\(streakDays)"
        case .longestStreakDays: return "\(longestStreakDays)"
        case .totalMinutes: return "\(totalMinutes)"
        case .totalHours: return totalHoursText
        case .weekTotalMinutes: return "\(weekTotalMinutes)"
        case .booksCount: return "\(booksCount)"
        case .notesCount: return "\(notesCount)"
        case .recentBookTitle: return recentBookTitle.isEmpty ? "暂无在读" : recentBookTitle
        case .latestQuote: return latestQuote.isEmpty ? "翻开书页，记下今天的心动一行。" : latestQuote
        case .topMediaLabel: return topMediaLabel.isEmpty ? "小说" : topMediaLabel
        case .topMediaPercent: return "\(topMediaPercent)"
        }
    }

    func valueWithUnit(for field: JournalMetricField) -> String {
        let value = valueString(for: field)
        return field.unit.isEmpty ? value : "\(value) \(field.unit)"
    }

    /// Plain-text template substitution for native SwiftUI blocks.
    func interpolatePlain(_ template: String) -> String {
        var result = template
        for (token, value) in tokenMap(escapeForHTML: false) {
            result = result.replacingOccurrences(of: "{{\(token)}}", with: value)
        }
        return result
    }

    /// HTML-safe substitution for sandboxed HTML/CSS widgets. User-controlled text fields are
    /// strictly HTML-escaped; trusted prebuilt SVG/bar fragments are inserted via dedicated tokens.
    func interpolateHTML(_ template: String) -> String {
        var result = template
        for (token, value) in tokenMap(escapeForHTML: true) {
            result = result.replacingOccurrences(of: "{{\(token)}}", with: value)
        }
        result = result.replacingOccurrences(of: "{{progressRingSVG}}", with: buildProgressRingSVG())
        result = result.replacingOccurrences(of: "{{weekSparklineSVG}}", with: buildWeekSparklineSVG())
        result = result.replacingOccurrences(of: "{{miniHeatmapHTML}}", with: buildMiniHeatmapHTML())
        return result
    }

    private func tokenMap(escapeForHTML: Bool) -> [String: String] {
        func safe(_ raw: String) -> String {
            escapeForHTML ? Self.htmlEscape(raw) : raw
        }
        return [
            "todayMinutes": "\(todayMinutes)",
            "goalMinutes": "\(goalMinutes)",
            "goalProgress": "\(goalProgressPercent)",
            "streakDays": "\(streakDays)",
            "longestStreakDays": "\(longestStreakDays)",
            "totalMinutes": "\(totalMinutes)",
            "totalHours": totalHoursText,
            "weekTotalMinutes": "\(weekTotalMinutes)",
            "booksCount": "\(booksCount)",
            "notesCount": "\(notesCount)",
            "recentBookTitle": safe(recentBookTitle.isEmpty ? "暂无在读" : recentBookTitle),
            "latestQuote": safe(latestQuote.isEmpty ? "翻开书页，记下今天的心动一行。" : latestQuote),
            "topMediaLabel": safe(topMediaLabel.isEmpty ? "小说" : topMediaLabel),
            "topMediaPercent": "\(topMediaPercent)",
            "todayDate": safe(todayDateText),
            "monthLabel": safe(monthLabel)
        ]
    }

    static func htmlEscape(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    private func buildProgressRingSVG() -> String {
        let radius = 26.0
        let circumference = 2.0 * Double.pi * radius
        let offset = circumference * (1.0 - goalProgressRatio)
        return """
        <svg viewBox="0 0 64 64" width="64" height="64" class="gy-ring" aria-hidden="true">
          <circle cx="32" cy="32" r="26" fill="none" stroke="var(--ring-track)" stroke-width="6"/>
          <circle cx="32" cy="32" r="26" fill="none" stroke="var(--accent)" stroke-width="6"
                  stroke-linecap="round" stroke-dasharray="\(String(format: "%.2f", circumference))"
                  stroke-dashoffset="\(String(format: "%.2f", offset))"
                  transform="rotate(-90 32 32)"/>
        </svg>
        """
    }

    private func buildWeekSparklineSVG() -> String {
        let values = weekDays.isEmpty ? [0, 0, 0, 0, 0, 0, 0] : Array(weekDays.suffix(7))
        let maxVal = max(1, values.max() ?? 1)
        let bars = values.enumerated().map { idx, mins -> String in
            let x = 4 + idx * 20
            let barHeight = max(4, Int((Double(mins) / Double(maxVal)) * 34.0))
            let y = 40 - barHeight
            let fill = (idx == values.count - 1) ? "var(--accent)" : "var(--bar-muted)"
            return "<rect x=\"\(x)\" y=\"\(y)\" width=\"12\" height=\"\(barHeight)\" rx=\"4\" fill=\"\(fill)\"/>"
        }.joined()
        return "<svg viewBox=\"0 0 144 44\" width=\"100%\" height=\"44\" preserveAspectRatio=\"none\" class=\"gy-spark\">\(bars)</svg>"
    }

    private func buildMiniHeatmapHTML() -> String {
        let levels = heatmapLevels.isEmpty ? Array(repeating: 0, count: 28) : Array(heatmapLevels.suffix(28))
        let cells = levels.map { level in
            let clamped = min(max(level, 0), 4)
            return "<span class=\"gy-cell lv-\(clamped)\"></span>"
        }.joined()
        return "<div class=\"gy-heatmap\">\(cells)</div>"
    }
}

// MARK: - Widget Store (Board Layout + Custom / Third-Party Widget Library)

@Observable
@MainActor
final class JournalWidgetStore {
    static let shared = JournalWidgetStore()

    private let defaults: UserDefaults
    private let boardKey = "journal.widgetBoard.v1"
    private let storageDirectory: URL

    var customWidgets: [JournalWidgetDefinition] {
        didSet { persistCustomWidgets() }
    }

    var boardEntries: [JournalBoardEntry] {
        didSet { persistBoardEntries() }
    }

    init(
        defaults: UserDefaults = .standard,
        storageDirectory: URL? = nil,
        legacyLayoutStore: ReadingJournalLayoutStore = .shared
    ) {
        self.defaults = defaults
        if let storageDirectory {
            self.storageDirectory = storageDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            self.storageDirectory = appSupport.appendingPathComponent("JournalWidgets", isDirectory: true)
        }

        // Load custom / third-party widgets + merge starter templates
        let persistedCustom = Self.loadCustomWidgets(from: self.storageDirectory)
        let persistedIDs = Set(persistedCustom.map(\.id))
        let missingStarters = Self.starterWidgets.filter { !persistedIDs.contains($0.id) }
        self.customWidgets = persistedCustom + missingStarters

        // Load board entries or seed from legacy ReadingJournalLayoutStore
        if let data = defaults.data(forKey: boardKey),
           let decoded = try? JSONDecoder().decode([JournalBoardEntry].self, from: data),
           !decoded.isEmpty {
            self.boardEntries = decoded
        } else {
            self.boardEntries = Self.entries(from: legacyLayoutStore)
        }
    }

    var allWidgets: [JournalWidgetDefinition] {
        customWidgets
    }

    func widget(for id: String) -> JournalWidgetDefinition? {
        customWidgets.first(where: { $0.id == id })
    }

    func isBuiltInOnBoard(_ module: ReadingJournalModule) -> Bool {
        boardEntries.contains(where: { $0.builtinModule == module })
    }

    func toggleBuiltIn(_ module: ReadingJournalModule) {
        if let idx = boardEntries.firstIndex(where: { $0.builtinModule == module }) {
            boardEntries.remove(at: idx)
        } else {
            boardEntries.append(JournalBoardEntry(builtinModule: module))
        }
    }

    func addBuiltIn(_ module: ReadingJournalModule, size: JournalWidgetSize? = nil) {
        if let idx = boardEntries.firstIndex(where: { $0.builtinModule == module }) {
            if let size {
                boardEntries[idx].size = module.normalizedWidgetSize(size)
            }
            return
        }
        let resolvedSize = size.map { module.normalizedWidgetSize($0) } ?? module.defaultWidgetSize
        boardEntries.append(JournalBoardEntry(builtinModule: module, size: resolvedSize))
    }

    func addCustomWidgetToBoard(_ widgetID: String, size: JournalWidgetSize? = nil) {
        guard let widget = widget(for: widgetID) else { return }
        let resolved = size.map { widget.normalizedSize($0) } ?? widget.defaultSize
        boardEntries.append(JournalBoardEntry(customWidgetID: widget.id, size: resolved))
    }

    func removeEntry(id: String) {
        boardEntries.removeAll(where: { $0.id == id })
    }

    func setSize(entryID: String, size: JournalWidgetSize) {
        guard let idx = boardEntries.firstIndex(where: { $0.id == entryID }) else { return }
        let allowed = supportedSizes(for: boardEntries[idx])
        guard allowed.contains(size) else { return }
        boardEntries[idx].size = size
    }

    func cycleSize(entryID: String) {
        guard let idx = boardEntries.firstIndex(where: { $0.id == entryID }) else { return }
        let allowed = supportedSizes(for: boardEntries[idx])
        guard allowed.count > 1 else { return }
        let currentIndex = allowed.firstIndex(of: boardEntries[idx].size) ?? 0
        boardEntries[idx].size = allowed[(currentIndex + 1) % allowed.count]
    }

    func supportedSizes(for entry: JournalBoardEntry) -> [JournalWidgetSize] {
        if let builtin = entry.builtinModule {
            return builtin.supportedWidgetSizes
        }
        if let wid = entry.customWidgetID, let def = widget(for: wid) {
            return def.supportedSizes
        }
        return [.small, .medium, .large]
    }

    func moveEntryUp(id: String) {
        guard let idx = boardEntries.firstIndex(where: { $0.id == id }), idx > 0 else { return }
        var copy = boardEntries
        copy.swapAt(idx, idx - 1)
        boardEntries = copy
    }

    func moveEntryDown(id: String) {
        guard let idx = boardEntries.firstIndex(where: { $0.id == id }), idx + 1 < boardEntries.count else { return }
        var copy = boardEntries
        copy.swapAt(idx, idx + 1)
        boardEntries = copy
    }

    func moveEntries(from source: IndexSet, to destination: Int) {
        var copy = boardEntries
        copy.move(fromOffsets: source, toOffset: destination)
        boardEntries = copy
    }

    func updateEntryConfig(id: String, customTitle: String?, visibleFields: [JournalMetricField]?) {
        guard let idx = boardEntries.firstIndex(where: { $0.id == id }) else { return }
        boardEntries[idx].customTitle = customTitle?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
        boardEntries[idx].visibleFields = visibleFields
    }

    func rebindCustomWidget(entryID: String, widgetID: String) {
        guard let idx = boardEntries.firstIndex(where: { $0.id == entryID }),
              let def = widget(for: widgetID) else { return }
        boardEntries[idx].customWidgetID = def.id
        boardEntries[idx].builtinModule = nil
        boardEntries[idx].size = def.normalizedSize(boardEntries[idx].size)
    }

    func resetBoardToDefault() {
        boardEntries = ReadingJournalLayoutStore.defaultItems
            .filter(\.isEnabled)
            .map { JournalBoardEntry(builtinModule: $0.id) }
    }

    // MARK: - Save / Duplicate / Delete / Import / Export Custom Widgets

    func saveCustomWidget(_ definition: JournalWidgetDefinition) throws {
        let validated = try Self.validateAndSanitize(definition)
        if let idx = customWidgets.firstIndex(where: { $0.id == validated.id }) {
            customWidgets[idx] = validated
        } else {
            customWidgets.insert(validated, at: 0)
        }
        // Keep existing board entries referencing this widget within its supported sizes
        for idx in boardEntries.indices where boardEntries[idx].customWidgetID == validated.id {
            boardEntries[idx].size = validated.normalizedSize(boardEntries[idx].size)
        }
    }

    func makeEditableCopy(of definition: JournalWidgetDefinition) -> JournalWidgetDefinition {
        var copy = definition
        copy.id = "widget.\(UUID().uuidString.lowercased())"
        copy.name = "\(definition.name) · 副本"
        copy.isBuiltInTemplate = false
        return copy
    }

    @discardableResult
    func duplicateWidget(_ definition: JournalWidgetDefinition) -> JournalWidgetDefinition {
        let copy = makeEditableCopy(of: definition)
        customWidgets.insert(copy, at: 0)
        return copy
    }

    func deleteCustomWidget(id: String) {
        customWidgets.removeAll(where: { $0.id == id && !$0.isBuiltInTemplate })
        boardEntries.removeAll(where: { $0.customWidgetID == id })
    }

    @discardableResult
    func importWidget(from data: Data, addToBoard: Bool = false) throws -> JournalWidgetDefinition {
        let decoder = JSONDecoder()
        let decoded: JournalWidgetDefinition
        do {
            decoded = try decoder.decode(JournalWidgetDefinition.self, from: data)
        } catch {
            throw JournalWidgetImportError.invalidJSON(error.localizedDescription)
        }
        var sanitized = try Self.validateAndSanitize(decoded)
        sanitized.isBuiltInTemplate = false
        if customWidgets.contains(where: { $0.id == sanitized.id && $0.isBuiltInTemplate }) {
            sanitized.id = "widget.imported.\(UUID().uuidString.lowercased())"
        }
        try saveCustomWidget(sanitized)
        if addToBoard {
            addCustomWidgetToBoard(sanitized.id, size: sanitized.defaultSize)
        }
        return sanitized
    }

    func exportWidgetData(_ definition: JournalWidgetDefinition) throws -> Data {
        var exportable = definition
        exportable.isBuiltInTemplate = false
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(exportable)
    }

    func exportWidgetFile(_ definition: JournalWidgetDefinition) throws -> URL {
        let data = try exportWidgetData(definition)
        let safeName = definition.name
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .nonEmpty ?? "journal-widget"
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(safeName).guanyewidget.json")
        try data.write(to: url, options: .atomic)
        return url
    }

    static func validateAndSanitize(_ definition: JournalWidgetDefinition) throws -> JournalWidgetDefinition {
        var copy = definition
        copy.name = copy.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !copy.name.isEmpty else { throw JournalWidgetImportError.missingName }

        let totalChars = (copy.htmlTemplate?.count ?? 0) + (copy.cssTemplate?.count ?? 0)
        guard totalChars <= JournalWidgetDefinition.maxTemplateCharacters else {
            throw JournalWidgetImportError.templateTooLarge
        }

        switch copy.engine {
        case .declarative:
            guard !copy.blocks.isEmpty else { throw JournalWidgetImportError.emptyContent }
        case .html:
            let html = copy.htmlTemplate?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !html.isEmpty else { throw JournalWidgetImportError.emptyContent }
            // Strip <script> blocks defensively even though WKWebView disables JavaScript
            copy.htmlTemplate = stripScriptTags(from: html)
        }
        if copy.supportedSizes.isEmpty {
            copy.supportedSizes = [.medium]
        }
        if !copy.supportedSizes.contains(copy.defaultSize) {
            copy.defaultSize = copy.supportedSizes[0]
        }
        return copy
    }

    static func stripScriptTags(from html: String) -> String {
        guard let regex = try? NSRegularExpression(
            pattern: "<script\\b[^>]*>[\\s\\S]*?</script>|<script\\b[^>]*/?>",
            options: [.caseInsensitive]
        ) else { return html }
        let range = NSRange(html.startIndex..<html.endIndex, in: html)
        return regex.stringByReplacingMatches(in: html, range: range, withTemplate: "")
    }

    // MARK: - Persistence Helpers

    private var customWidgetsFileURL: URL {
        storageDirectory.appendingPathComponent("widgets.json")
    }

    private func persistCustomWidgets() {
        do {
            try FileManager.default.createDirectory(at: storageDirectory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted]
            let data = try encoder.encode(customWidgets)
            try data.write(to: customWidgetsFileURL, options: .atomic)
        } catch {
            AppDiagnosticLog.shared.error(.app, "保存自定义小组件失败：\(error.localizedDescription)")
        }
    }

    private static func loadCustomWidgets(from directory: URL) -> [JournalWidgetDefinition] {
        let url = directory.appendingPathComponent("widgets.json")
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([JournalWidgetDefinition].self, from: data) else {
            return []
        }
        return decoded
    }

    private func persistBoardEntries() {
        if let data = try? JSONEncoder().encode(boardEntries) {
            defaults.set(data, forKey: boardKey)
        }
    }

    private static func entries(from legacy: ReadingJournalLayoutStore) -> [JournalBoardEntry] {
        legacy.enabledConfigs.map { config in
            let size: JournalWidgetSize = (config.resolvedSize == .half) ? .small : config.id.defaultWidgetSize
            return JournalBoardEntry(builtinModule: config.id, size: size)
        }
    }

    // MARK: - Curated Starter Templates (2 Native Declarative + 2 Offline HTML/CSS)

    static let starterWidgets: [JournalWidgetDefinition] = [
        JournalWidgetDefinition(
            id: "starter.native.daily-focus",
            name: "今日阅读仪表盘",
            author: "观页官方",
            version: "1.0",
            summary: "原生液态玻璃组件：今日目标环 + 连续打卡 + 七日趋势，三尺寸自适应。",
            engine: .declarative,
            supportedSizes: [.small, .medium, .large],
            defaultSize: .medium,
            useLiquidGlass: true,
            blocks: [
                JournalDeclarativeBlock(kind: .progressRing, field: .goalProgress, title: "今日目标"),
                JournalDeclarativeBlock(kind: .metric, field: .todayMinutes, title: "今日阅读", icon: "book.fill"),
                JournalDeclarativeBlock(kind: .metric, field: .streakDays, title: "连续打卡", icon: "flame.fill"),
                JournalDeclarativeBlock(kind: .sparkline, title: "近七日节奏")
            ],
            isBuiltInTemplate: true
        ),
        JournalWidgetDefinition(
            id: "starter.native.quote-shelf",
            name: "书房灵感签",
            author: "观页官方",
            version: "1.0",
            summary: "展示最新书房金句与正在读的书封，适合做极简情绪卡片。",
            engine: .declarative,
            supportedSizes: [.small, .medium, .large],
            defaultSize: .small,
            useLiquidGlass: true,
            blocks: [
                JournalDeclarativeBlock(kind: .quote, field: .latestQuote, title: "今日书摘"),
                JournalDeclarativeBlock(kind: .bookCovers, title: "在读书目"),
                JournalDeclarativeBlock(kind: .text, text: "已读 {{totalHours}} 小时 · 藏书 {{booksCount}} 本")
            ],
            isBuiltInTemplate: true
        ),
        JournalWidgetDefinition(
            id: "starter.html.ticket-stub",
            name: "手帐阅读车票（HTML）",
            author: "观页官方示例",
            version: "1.0",
            summary: "离线 HTML+CSS 第三方小组件范例：复古纸质车票风格，展示实时阅读数据与进度条。",
            engine: .html,
            supportedSizes: [.medium, .large],
            defaultSize: .medium,
            useLiquidGlass: true,
            htmlTemplate: """
            <div class="ticket">
              <div class="ticket-head">
                <span class="tag">GUANYE PASS · {{monthLabel}}</span>
                <span class="date">{{todayDate}}</span>
              </div>
              <div class="ticket-main">
                <div class="big-num">{{todayMinutes}}<small>min</small></div>
                <div class="meta">
                  <div class="book">在读 · {{recentBookTitle}}</div>
                  <div class="sub">连续 {{streakDays}} 天 · 累计 {{totalHours}} 小时 · 目标 {{goalProgress}}%</div>
                </div>
              </div>
              <div class="bar-track"><div class="bar-fill" style="width: {{goalProgress}}%"></div></div>
            </div>
            """,
            cssTemplate: """
            .ticket {
              height: 100%; box-sizing: border-box; padding: 14px 16px;
              display: flex; flex-direction: column; justify-content: space-between;
              color: var(--ink); font-family: -apple-system, "PingFang SC", sans-serif;
            }
            .ticket-head {
              display: flex; justify-content: space-between; align-items: center;
              font-size: 10px; letter-spacing: 0.08em; color: var(--ink-secondary);
              border-bottom: 1px dashed var(--border); padding-bottom: 8px;
            }
            .tag { font-weight: 700; color: var(--accent); }
            .ticket-main { display: flex; align-items: baseline; gap: 14px; }
            .big-num { font-size: 38px; font-weight: 800; line-height: 1; font-variant-numeric: tabular-nums; }
            .big-num small { font-size: 13px; font-weight: 600; margin-left: 3px; color: var(--ink-secondary); }
            .meta { flex: 1; min-width: 0; }
            .book { font-size: 13px; font-weight: 600; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
            .sub { font-size: 11px; color: var(--ink-secondary); margin-top: 3px; }
            .bar-track { height: 6px; border-radius: 99px; background: var(--ring-track); overflow: hidden; }
            .bar-fill { height: 100%; border-radius: 99px; background: var(--accent); }
            """,
            isBuiltInTemplate: true
        ),
        JournalWidgetDefinition(
            id: "starter.html.editorial-poster",
            name: "极简日签卡片（HTML）",
            author: "观页官方示例",
            version: "1.0",
            summary: "离线 HTML+CSS 范例：杂志排版风，支持小/中/大三种尺寸，含迷你热力格与进度环。",
            engine: .html,
            supportedSizes: [.small, .medium, .large],
            defaultSize: .small,
            useLiquidGlass: true,
            htmlTemplate: """
            <div class="card">
              <div class="top">
                <div>
                  <div class="eyebrow">TODAY</div>
                  <div class="mins">{{todayMinutes}}<span>分钟</span></div>
                </div>
                {{progressRingSVG}}
              </div>
              <div class="quote">“{{latestQuote}}”</div>
              <div class="foot">
                <span>连读 {{streakDays}} 天</span>
                <span>{{topMediaLabel}} {{topMediaPercent}}%</span>
              </div>
            </div>
            """,
            cssTemplate: """
            .card {
              height: 100%; box-sizing: border-box; padding: 14px;
              display: flex; flex-direction: column; justify-content: space-between;
              color: var(--ink); font-family: -apple-system, "PingFang SC", sans-serif;
            }
            .top { display: flex; justify-content: space-between; align-items: center; gap: 8px; }
            .eyebrow { font-size: 9px; font-weight: 700; letter-spacing: 0.14em; color: var(--accent); }
            .mins { font-size: 26px; font-weight: 800; line-height: 1.1; font-variant-numeric: tabular-nums; }
            .mins span { font-size: 11px; font-weight: 500; margin-left: 2px; color: var(--ink-secondary); }
            .gy-ring { width: 42px; height: 42px; flex-shrink: 0; }
            .quote {
              font-size: 11.5px; line-height: 1.45; color: var(--ink-secondary);
              display: -webkit-box; -webkit-line-clamp: 2; -webkit-box-orient: vertical; overflow: hidden;
            }
            .foot {
              display: flex; justify-content: space-between; font-size: 10px;
              color: var(--ink-secondary); border-top: 1px solid var(--border); padding-top: 6px;
            }
            """,
            isBuiltInTemplate: true
        )
    ]

    /// Authoring guide text that third-party authors (or AI assistants) can copy directly.
    static let thirdPartyAuthoringSpec: String = """
    # 观页阅读手帐小组件规范 (.guanyewidget.json)

    支持两种引擎：
    1. `"engine": "declarative"`（原生 SwiftUI 液态玻璃积木，推荐通用小组件）
    2. `"engine": "html"`（离线 HTML + CSS 模板，禁用外网与 JS，安全渲染为透明玻璃卡）

    ## 支持尺寸 (`supportedSizes` / `defaultSize`)
    - `"small"` (1×1 半宽正方形)
    - `"medium"` (2×1 通栏中卡)
    - `"large"` (2×2 通栏大卡)

    ## 可用实时数据变量（HTML 与文本块通用）
    - `{{todayMinutes}}` 今日阅读分钟
    - `{{goalMinutes}}` 每日目标分钟
    - `{{goalProgress}}` 目标完成百分比 (0-100)
    - `{{streakDays}}` 当前连续打卡天数
    - `{{longestStreakDays}}` 最长连续天数
    - `{{totalMinutes}}` / `{{totalHours}}` 累计时长
    - `{{weekTotalMinutes}}` 近 7 日总分钟
    - `{{booksCount}}` 书架藏书数 / `{{notesCount}}` 摘录条数
    - `{{recentBookTitle}}` 最近在读书名 / `{{latestQuote}}` 最新书摘金句
    - `{{topMediaLabel}}` / `{{topMediaPercent}}` 主力阅读类型及占比
    - `{{todayDate}}` / `{{monthLabel}}` 当前日期与月份
    - HTML 专属预渲染图形：`{{progressRingSVG}}`、`{{weekSparklineSVG}}`、`{{miniHeatmapHTML}}`

    ## HTML/CSS 自动注入的主题 CSS 变量
    `--accent`、`--ink`、`--ink-secondary`、`--border`、`--ring-track`、`--bar-muted`
    """
}

private extension String {
    var nonEmpty: String? {
        isEmpty ? nil : self
    }
}
