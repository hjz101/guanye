import Foundation
import Observation

enum HighlightRuleStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case textColor
    case backgroundTint
    case underline
    case liquidGlassPill
    case highlighterStroke
    case boldEmphasis

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .textColor: return "改变字色"
        case .backgroundTint: return "柔光底块"
        case .underline: return "彩色下划线"
        case .liquidGlassPill: return "液态微胶囊"
        case .highlighterStroke: return "荧光划痕"
        case .boldEmphasis: return "加粗着重"
        }
    }

    var systemImage: String {
        switch self {
        case .textColor: return "textformat"
        case .backgroundTint: return "highlighter"
        case .underline: return "underline"
        case .liquidGlassPill: return "capsule.inset.filled"
        case .highlighterStroke: return "scribble.variable"
        case .boldEmphasis: return "bold"
        }
    }
}

/// User-defined automatic text highlight rule for reader prose (keywords, character names, dialogue, or regex).
struct HighlightRule: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var name: String
    var pattern: String
    var isRegex: Bool
    var colorHex: String
    var style: HighlightRuleStyle
    var isEnabled: Bool
    /// Empty string = global across all books; non-empty = applies only to books whose title matches/contains `scope`.
    var scope: String

    init(
        id: UUID = UUID(),
        name: String,
        pattern: String,
        isRegex: Bool = false,
        colorHex: String = HighlightInkColor.cinnabar.hex,
        style: HighlightRuleStyle = .textColor,
        isEnabled: Bool = true,
        scope: String = ""
    ) {
        self.id = id
        self.name = name
        self.pattern = pattern
        self.isRegex = isRegex
        self.colorHex = colorHex
        self.style = style
        self.isEnabled = isEnabled
        self.scope = scope
    }

    func applies(toBookTitle bookTitle: String) -> Bool {
        let trimmedScope = scope.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedScope.isEmpty else { return true }
        guard !bookTitle.isEmpty else { return false }
        return bookTitle.localizedCaseInsensitiveContains(trimmedScope)
    }

    /// Returns UTF-16 `NSRange` matches inside `text` for both regex and multi-keyword (`|` / `,` / `、` / newline) patterns.
    func matchRanges(in text: String) -> [NSRange] {
        guard !text.isEmpty, let regex = compiledExpression() else { return [] }
        return regex.matches(in: text, options: [], range: NSRange(location: 0, length: text.utf16.count))
            .map(\.range)
            .filter { $0.length > 0 }
    }

    /// Shared literal/regex semantics; chapter renderers may compile once and reuse it for each paragraph.
    func compiledExpression() -> NSRegularExpression? {
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isEnabled, !trimmed.isEmpty else { return nil }

        if isRegex {
            return CompiledRegexCache.regex(pattern: trimmed, options: [])
        }

        // Plain keyword mode: allow separating multiple keywords via `|`, `,`, `，`, `、`, or newline
        let separators = CharacterSet(charactersIn: "|,，、\n")
        let tokens = trimmed
            .components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return nil }

        let escaped = tokens
            .sorted { $0.count > $1.count }
            .map { NSRegularExpression.escapedPattern(for: $0) }
            .joined(separator: "|")
        return CompiledRegexCache.regex(pattern: escaped, options: [])
    }

    static let starterTemplates: [HighlightRule] = [
        HighlightRule(
            name: "中文对话染色",
            pattern: #"[“「『][^”」』\n]+[”」』]"#,
            isRegex: true,
            colorHex: "#B85D34",
            style: .textColor,
            isEnabled: true
        ),
        HighlightRule(
            name: "系统提示【】底块",
            pattern: #"【[^】\n]+】"#,
            isRegex: true,
            colorHex: HighlightInkColor.celadon.hex,
            style: .backgroundTint,
            isEnabled: true
        ),
        HighlightRule(
            name: "括号旁白/心理",
            pattern: #"[（(][^）)\n]+[）)]"#,
            isRegex: true,
            colorHex: HighlightInkColor.indigo.hex,
            style: .textColor,
            isEnabled: true
        ),
        HighlightRule(
            name: "群像人名微光胶囊",
            pattern: "岳飞、张浚、马伸",
            isRegex: false,
            colorHex: HighlightInkColor.indigo.hex,
            style: .liquidGlassPill,
            isEnabled: true
        ),
        HighlightRule(
            name: "多关键词高亮示例",
            pattern: "主角、铜鱼符、秘境",
            isRegex: false,
            colorHex: HighlightInkColor.amber.hex,
            style: .underline,
            isEnabled: true
        ),
        HighlightRule(
            name: "书名/功法《》",
            pattern: #"《[^》\n]+》"#,
            isRegex: true,
            colorHex: HighlightInkColor.cinnabar.hex,
            style: .underline,
            isEnabled: true
        ),
        HighlightRule(
            name: "技能/面板［］[]",
            pattern: #"[\[［][^\]］\n]+[\]］]"#,
            isRegex: true,
            colorHex: HighlightInkColor.celadon.hex,
            style: .liquidGlassPill,
            isEnabled: true
        ),
        HighlightRule(
            name: "数值/属性增减",
            pattern: #"[+＋\-－]\s*\d+(?:\.\d+)?[%％点级层阶万亿]?"#,
            isRegex: true,
            colorHex: HighlightInkColor.amber.hex,
            style: .liquidGlassPill,
            isEnabled: true
        ),
        HighlightRule(
            name: "修仙/境界等级",
            pattern: #"(?:炼气|筑基|金丹|元婴|化神|炼虚|合体|大乘|渡劫|飞升|先天|宗师|大宗师|半圣|圣人|天仙|金仙|大罗|准圣)(?:[一二三四五六七八九十\d]+[层重阶品境]|初期|中期|后期|巅峰|圆满)?"#,
            isRegex: true,
            colorHex: "#7A4E9D",
            style: .highlighterStroke,
            isEnabled: true
        ),
        HighlightRule(
            name: "时间/纪年节点",
            pattern: #"(?:次日|翌日|三日后|数日后|半月后|数月后|一年后|三年后|十年后|子时|丑时|寅时|卯时|辰时|巳时|午时|未时|申时|酉时|戌时|亥时|黎明|破晓|黄昏|深夜|子夜|午夜|公元前?\d+年)"#,
            isRegex: true,
            colorHex: HighlightInkColor.indigo.hex,
            style: .underline,
            isEnabled: true
        ),
        HighlightRule(
            name: "金钱/灵石/货币",
            pattern: #"\d+(?:[.,]\d+)?\s*(?:亿|千万|百万|万|千|百)?(?:元|块钱|美元|英镑|金币|银币|铜板|两白银|两黄金|两银子|贯|文钱|下品灵石|中品灵石|上品灵石|极品灵石|仙玉|灵石|贡献点|积分)"#,
            isRegex: true,
            colorHex: HighlightInkColor.amber.hex,
            style: .textColor,
            isEnabled: true
        ),
        HighlightRule(
            name: "拟声/动作特效",
            pattern: #"(?:轰隆隆?|咔嚓|砰的一声|哐当|嗡的一声|叮咚|嘀嗒|哗啦啦?|刷的一声|唰的一声|嗤的一声|轰然|铮的一声)"#,
            isRegex: true,
            colorHex: HighlightInkColor.cinnabar.hex,
            style: .boldEmphasis,
            isEnabled: true
        ),
        HighlightRule(
            name: "强情绪惊叹句",
            pattern: #"[^。！？!?\n“”「」]{2,24}[！!][？?！!]+"#,
            isRegex: true,
            colorHex: HighlightInkColor.cinnabar.hex,
            style: .boldEmphasis,
            isEnabled: true
        ),
        HighlightRule(
            name: "英文/代码专名",
            pattern: #"\b[A-Z][A-Za-z0-9\-']{2,}(?:\s+[A-Z][A-Za-z0-9\-']{2,})*\b"#,
            isRegex: true,
            colorHex: HighlightInkColor.indigo.hex,
            style: .underline,
            isEnabled: true
        ),
        HighlightRule(
            name: "古籍/特殊标记〈〉〔〕",
            pattern: #"[〈〔][^〉〕\n]+[〉〕]"#,
            isRegex: true,
            colorHex: "#8A6343",
            style: .backgroundTint,
            isEnabled: true
        )
    ]
}

@Observable
@MainActor
final class HighlightRuleStore {
    static let shared = HighlightRuleStore()

    private enum Keys {
        static let rulesJSON = "reader.highlightRules.v1"
    }

    private let defaults: UserDefaults
    private var isLoadingFromDefaults = false
    var rules: [HighlightRule] = [] {
        didSet {
            if !isLoadingFromDefaults {
                persist()
            }
        }
    }

    func reloadFromDefaults() {
        load()
    }

    var enabledCount: Int {
        rules.filter(\.isEnabled).count
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    func enabledRules(forBookTitle bookTitle: String) -> [HighlightRule] {
        rules.filter { $0.isEnabled && $0.applies(toBookTitle: bookTitle) }
    }

    func add(_ rule: HighlightRule) {
        rules.insert(rule, at: 0)
        persist()
    }

    func update(_ rule: HighlightRule) {
        if let idx = rules.firstIndex(where: { $0.id == rule.id }) {
            rules[idx] = rule
        } else {
            rules.insert(rule, at: 0)
        }
        persist()
    }

    func toggle(_ id: UUID) {
        guard let idx = rules.firstIndex(where: { $0.id == id }) else { return }
        rules[idx].isEnabled.toggle()
        persist()
    }

    func delete(_ id: UUID) {
        rules.removeAll { $0.id == id }
        persist()
    }

    /// Generates deduplicated, color-coded book-scoped highlight rules directly from AI companion
    /// character & worldbuilding archives (returns the number of new/updated rules applied).
    @discardableResult
    func importFromAIArchive(
        characterNames: [String],
        codexNames: [String],
        bookTitle: String
    ) -> Int {
        let trimmedBook = bookTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBook.isEmpty else { return 0 }

        func cleanUnique(_ raw: [String], maxCount: Int) -> [String] {
            var seen: Set<String> = []
            var out: [String] = []
            for item in raw {
                let t = item.trimmingCharacters(in: .whitespacesAndNewlines)
                guard t.count >= 2, t.count <= 12, !seen.contains(t) else { continue }
                seen.insert(t)
                out.append(t)
                if out.count >= maxCount { break }
            }
            return out
        }

        let chars = cleanUnique(characterNames, maxCount: 24)
        let coreChars = Array(chars.prefix(6))
        let sideChars = Array(chars.dropFirst(6))
        let codex = cleanUnique(codexNames, maxCount: 20)

        let buckets: [(name: String, terms: [String], color: HighlightInkColor, style: HighlightRuleStyle)] = [
            ("AI 人物 · 核心", coreChars, .cinnabar, .textColor),
            ("AI 人物 · 配角", sideChars, .indigo, .textColor),
            ("AI 设定 · 世界观", codex, .celadon, .underline)
        ]

        var touched = 0
        for bucket in buckets where !bucket.terms.isEmpty {
            let pattern = bucket.terms.joined(separator: ",")
            if let idx = rules.firstIndex(where: { $0.name == bucket.name && $0.scope == trimmedBook }) {
                if rules[idx].pattern != pattern {
                    rules[idx].pattern = pattern
                    rules[idx].isEnabled = true
                    touched += 1
                }
            } else {
                rules.insert(
                    HighlightRule(
                        name: bucket.name,
                        pattern: pattern,
                        isRegex: false,
                        colorHex: bucket.color.hex,
                        style: bucket.style,
                        isEnabled: true,
                        scope: trimmedBook
                    ),
                    at: 0
                )
                touched += 1
            }
        }
        if touched > 0 {
            persist()
        }
        return touched
    }

    private func load() {
        isLoadingFromDefaults = true
        defer { isLoadingFromDefaults = false }
        guard let data = defaults.data(forKey: Keys.rulesJSON),
              let decoded = try? JSONDecoder().decode([HighlightRule].self, from: data) else {
            rules = []
            return
        }
        rules = decoded
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(rules) {
            defaults.set(data, forKey: Keys.rulesJSON)
        }
    }
}
