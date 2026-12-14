import Foundation
import Observation

enum HighlightRuleStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case textColor
    case backgroundTint
    case underline
    case liquidGlassPill

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .textColor: return "改变字色"
        case .backgroundTint: return "柔光底块"
        case .underline: return "彩色下划线"
        case .liquidGlassPill: return "液态微胶囊"
        }
    }

    var systemImage: String {
        switch self {
        case .textColor: return "textformat"
        case .backgroundTint: return "highlighter"
        case .underline: return "underline"
        case .liquidGlassPill: return "capsule.inset.filled"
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
    var rules: [HighlightRule] = []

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

    private func load() {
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
