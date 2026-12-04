import Foundation
import SwiftData

@Model
final class ReplaceRule {
    @Attribute(.unique) var id: UUID
    var name: String
    var pattern: String
    var replacement: String
    var isRegex: Bool
    var isEnabled: Bool
    /// Empty means global; otherwise comma-separated book titles.
    var scope: String
    var createdAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        pattern: String,
        replacement: String = "",
        isRegex: Bool = true,
        isEnabled: Bool = true,
        scope: String = "",
        createdAt: Date = .now
    ) {
        self.id = id
        self.name = name
        self.pattern = pattern
        self.replacement = replacement
        self.isRegex = isRegex
        self.isEnabled = isEnabled
        self.scope = scope
        self.createdAt = createdAt
    }

    var snapshot: ReplaceRuleSnapshot {
        ReplaceRuleSnapshot(
            name: name,
            pattern: pattern,
            replacement: replacement,
            isRegex: isRegex,
            isEnabled: isEnabled,
            scope: scope
        )
    }
}

struct ReplaceRuleSnapshot: Sendable, Hashable {
    let name: String
    let pattern: String
    let replacement: String
    let isRegex: Bool
    let isEnabled: Bool
    let scope: String
}

/// Applies text purification/replacement rules and imports standard Legado 3.0 replace-rule JSON files.
enum ReplaceRuleEngine {
    struct LegadoReplaceRuleDTO: Codable, Sendable {
        let name: String?
        let pattern: String
        let replacement: String?
        let isRegex: Bool?
        let isEnabled: Bool?
        let scope: String?
    }

    static func apply(rules: [ReplaceRuleSnapshot], to text: String, bookTitle: String) -> String {
        var result = text
        for rule in rules {
            guard rule.isEnabled, !rule.pattern.isEmpty else { continue }
            if !matchesScope(rule.scope, bookTitle: bookTitle) { continue }

            if rule.isRegex {
                if let regex = try? NSRegularExpression(pattern: rule.pattern, options: [.anchorsMatchLines]) {
                    let range = NSRange(location: 0, length: (result as NSString).length)
                    result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: rule.replacement)
                }
            } else {
                result = result.replacingOccurrences(of: rule.pattern, with: rule.replacement)
            }
        }
        return result
    }

    static func decodeLegadoRules(from data: Data) throws -> [ReplaceRuleSnapshot] {
        let decoder = JSONDecoder()
        if let single = try? decoder.decode(LegadoReplaceRuleDTO.self, from: data) {
            return [toSnapshot(single)]
        }
        let array = try decoder.decode([LegadoReplaceRuleDTO].self, from: data)
        let valid = array.filter { !$0.pattern.isEmpty }.map(toSnapshot)
        if valid.isEmpty {
            throw BookProviderError.parseError("未解析到有效的替换净化规则")
        }
        return valid
    }

    private static func toSnapshot(_ dto: LegadoReplaceRuleDTO) -> ReplaceRuleSnapshot {
        ReplaceRuleSnapshot(
            name: (dto.name?.isEmpty == false) ? dto.name! : dto.pattern,
            pattern: dto.pattern,
            replacement: dto.replacement ?? "",
            isRegex: dto.isRegex ?? true,
            isEnabled: dto.isEnabled ?? true,
            scope: dto.scope ?? ""
        )
    }

    private static func matchesScope(_ scope: String, bookTitle: String) -> Bool {
        let trimmed = scope.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let tokens = trimmed.components(separatedBy: CharacterSet(charactersIn: ",，\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return true }
        return tokens.contains { bookTitle.localizedCaseInsensitiveContains($0) }
    }
}
