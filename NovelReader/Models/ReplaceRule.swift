import Foundation
import SwiftData

@Model
final class ReplaceRule {
    #Index<ReplaceRule>([\.isEnabled, \.createdAt])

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
/// Thread-safe cache of compiled ICU regular expressions shared by replace & highlight rules
/// so chapter loads, prefetches, and typography changes never recompile unchanged regexes.
enum CompiledRegexCache {
    nonisolated(unsafe) private static let cache: NSCache<NSString, NSRegularExpression> = {
        let c = NSCache<NSString, NSRegularExpression>()
        c.countLimit = 256
        return c
    }()

    static func regex(pattern: String, options: NSRegularExpression.Options = []) -> NSRegularExpression? {
        let key = "\(options.rawValue)|\(pattern)" as NSString
        if let hit = cache.object(forKey: key) {
            return hit
        }
        guard let compiled = try? NSRegularExpression(pattern: pattern, options: options) else {
            return nil
        }
        cache.setObject(compiled, forKey: key)
        return compiled
    }
}

enum ReplaceRuleEngine {
    static let defaultRegexTimeout: TimeInterval = 1.5

    struct LegadoReplaceRuleDTO: Codable, Sendable {
        let name: String?
        let pattern: String
        let replacement: String?
        let isRegex: Bool?
        let isEnabled: Bool?
        let scope: String?
    }

    static func apply(
        rules: [ReplaceRuleSnapshot],
        to text: String,
        bookTitle: String,
        regexTimeout: TimeInterval = defaultRegexTimeout
    ) -> String {
        apply(rules: rules, to: text, bookTitle: bookTitle, tracking: [], regexTimeout: regexTimeout).text
    }

    struct TrackedRange {
        var range: NSRange
        var wasReplaced = false

        mutating func apply(replacement match: NSRange, length: Int) {
            let end = NSMaxRange(range)
            let matchEnd = NSMaxRange(match)
            let delta = length - match.length
            if matchEnd <= range.location {
                range.location += delta
            } else if match.location < end {
                wasReplaced = true
                let start = min(range.location, match.location)
                let newEnd = end > matchEnd ? end + delta : match.location + length
                range = NSRange(location: start, length: newEnd - start)
            }
        }
    }

    struct TrackedResult {
        let text: String
        let ranges: [TrackedRange]
    }

    /// Tracks only the requested source spans; the chapter still uses the existing whole-string replacement semantics.
    static func apply(
        rules: [ReplaceRuleSnapshot],
        to text: String,
        bookTitle: String,
        tracking ranges: [NSRange],
        regexTimeout: TimeInterval = defaultRegexTimeout
    ) -> TrackedResult {
        var result = text
        var tracked = ranges.map { TrackedRange(range: $0) }
        let boundedTimeout = max(0.01, regexTimeout)

        for rule in rules {
            guard rule.isEnabled, !rule.pattern.isEmpty else { continue }
            if !matchesScope(rule.scope, bookTitle: bookTitle) { continue }

            if rule.isRegex {
                if let regex = CompiledRegexCache.regex(pattern: rule.pattern, options: [.anchorsMatchLines]) {
                    let string = result as NSString
                    let range = NSRange(location: 0, length: string.length)
                    let deadline = ProcessInfo.processInfo.systemUptime + boundedTimeout
                    var matches: [NSTextCheckingResult] = []
                    var timedOut = false

                    regex.enumerateMatches(in: result, options: [.reportProgress, .reportCompletion], range: range) { hit, _, regexStop in
                        if ProcessInfo.processInfo.systemUptime >= deadline {
                            timedOut = true
                            regexStop.pointee = true
                            return
                        }
                        if let hit {
                            matches.append(hit)
                        }
                    }

                    guard !timedOut, !matches.isEmpty else { continue }

                    let replacements: [(range: NSRange, text: String)] = matches.map { match in
                        (match.range, regex.replacementString(for: match, in: result, offset: 0, template: rule.replacement))
                    }

                    if !tracked.isEmpty {
                        for item in replacements.reversed() {
                            guard !item.text.utf16.elementsEqual(string.substring(with: item.range).utf16) else { continue }
                            for index in tracked.indices {
                                tracked[index].apply(replacement: item.range, length: item.text.utf16.count)
                            }
                        }
                    }

                    let out = NSMutableString(capacity: max(string.length, 16))
                    var cursor = 0
                    for item in replacements {
                        if item.range.location > cursor {
                            out.append(string.substring(with: NSRange(location: cursor, length: item.range.location - cursor)))
                        }
                        out.append(item.text)
                        cursor = NSMaxRange(item.range)
                    }
                    if cursor < string.length {
                        out.append(string.substring(from: cursor))
                    }
                    result = out as String
                }
            } else {
                if !tracked.isEmpty {
                    let string = result as NSString
                    var matches: [NSRange] = []
                    var start = 0
                    while start < string.length {
                        let match = string.range(of: rule.pattern, range: NSRange(location: start, length: string.length - start))
                        guard match.location != NSNotFound, match.length > 0 else { break }
                        matches.append(match)
                        start = NSMaxRange(match)
                    }
                    for match in matches.reversed() {
                        guard !rule.replacement.utf16.elementsEqual(string.substring(with: match).utf16) else { continue }
                        for index in tracked.indices { tracked[index].apply(replacement: match, length: rule.replacement.utf16.count) }
                    }
                }
                result = result.replacingOccurrences(of: rule.pattern, with: rule.replacement)
            }
        }
        return TrackedResult(text: result, ranges: tracked)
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

    static func matchesScope(_ scope: String, bookTitle: String) -> Bool {
        let trimmed = scope.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let tokens = trimmed.components(separatedBy: CharacterSet(charactersIn: ",，\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return true }
        return tokens.contains { bookTitle.localizedCaseInsensitiveContains($0) }
    }
}
