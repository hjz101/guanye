import Foundation
import Observation

/// A single TTS-only pronunciation override that rewrites text right before speech synthesis
/// without altering visible reader prose or exported EPUB content.
struct TTSPronunciationRule: Identifiable, Codable, Sendable, Equatable {
    let id: UUID
    var source: String
    var spoken: String
    /// `nil` applies to all books; a non-nil book ID scopes the rule to that book only.
    var bookID: UUID?
    var isEnabled: Bool
    var note: String

    init(
        id: UUID = UUID(),
        source: String,
        spoken: String,
        bookID: UUID? = nil,
        isEnabled: Bool = true,
        note: String = ""
    ) {
        self.id = id
        self.source = source
        self.spoken = spoken
        self.bookID = bookID
        self.isEnabled = isEnabled
        self.note = note
    }
}

struct TTSPronunciationBackupDTO: Codable, Sendable, Equatable {
    var isEnabled: Bool
    var rules: [TTSPronunciationRule]
}

/// Manages global and per-book TTS-only polyphone & proper-noun pronunciation overrides.
@MainActor
@Observable
final class TTSPronunciationStore {
    static let shared = TTSPronunciationStore()

    private enum Keys {
        static let enabled = "tts.pronunciation.enabled.v1"
        static let rules = "tts.pronunciation.rules.v1"
    }

    static let builtInClassicPresets: [(source: String, spoken: String, note: String)] = [
        ("单于", "蝉于", "匈奴君主称谓"),
        ("可汗", "克寒", "游牧君主称谓"),
        ("冒顿", "墨毒", "匈奴单于名"),
        ("龟兹", "秋慈", "西域古国"),
        ("大宛", "大渊", "西域古国"),
        ("吐蕃", "土波", "古代政权"),
        ("吐谷浑", "土玉魂", "古代政权"),
        ("月氏", "肉支", "西域古族"),
        ("阿房宫", "额旁宫", "秦代宫殿"),
        ("长孙", "掌孙", "复姓"),
        ("尉迟", "玉迟", "复姓"),
        ("万俟", "墨齐", "复姓"),
        ("澹台", "谈台", "复姓"),
        ("重瞳", "虫瞳", "双瞳孔"),
        ("秘色", "闭色", "秘色瓷"),
        ("六安", "陆安", "地名"),
        ("亳州", "博州", "地名"),
        ("歙县", "社县", "地名"),
        ("大夫", "代夫", "官职/医者"),
        ("说客", "睡客", "游说之士"),
    ]

    private let defaults: UserDefaults

    var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Keys.enabled)
            revision &+= 1
        }
    }

    private(set) var rules: [TTSPronunciationRule] {
        didSet {
            persistRules()
            revision &+= 1
        }
    }

    /// Monotonic counter bumped on every mutation so playback prefetches can invalidate stale keys.
    private(set) var revision: UInt64 = 0
    @ObservationIgnored private var compiledBucketCacheRevision: UInt64 = .max
    @ObservationIgnored private var compiledBucketCache: [String: [Character: [(source: String, spoken: String)]]] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.isEnabled = defaults.object(forKey: Keys.enabled) as? Bool ?? true
        if let data = defaults.data(forKey: Keys.rules),
           let decoded = try? JSONDecoder().decode([TTSPronunciationRule].self, from: data) {
            self.rules = decoded
        } else {
            self.rules = []
        }
    }

    func activeRuleCount(for bookID: UUID?) -> Int {
        guard isEnabled else { return 0 }
        return rules.count { $0.isEnabled && !$0.source.isEmpty && $0.source != $0.spoken && ($0.bookID == nil || $0.bookID == bookID) }
    }

    func rules(for bookID: UUID?, scopedOnly: Bool = false) -> [TTSPronunciationRule] {
        if scopedOnly {
            guard let bookID else { return [] }
            return rules.filter { $0.bookID == bookID }
        }
        return rules.filter { $0.bookID == nil || $0.bookID == bookID }
    }

    @discardableResult
    func upsertRule(
        source rawSource: String,
        spoken rawSpoken: String,
        bookID: UUID? = nil,
        note rawNote: String = ""
    ) -> Bool {
        let source = rawSource.trimmingCharacters(in: .whitespacesAndNewlines)
        let spoken = rawSpoken.trimmingCharacters(in: .whitespacesAndNewlines)
        let note = rawNote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty, !spoken.isEmpty, source != spoken else { return false }

        if let idx = rules.firstIndex(where: { $0.source == source && $0.bookID == bookID }) {
            rules[idx].spoken = spoken
            rules[idx].isEnabled = true
            if !note.isEmpty { rules[idx].note = note }
        } else {
            rules.insert(
                TTSPronunciationRule(source: source, spoken: spoken, bookID: bookID, isEnabled: true, note: note),
                at: 0
            )
        }
        return true
    }

    func toggleRule(id: UUID) {
        guard let idx = rules.firstIndex(where: { $0.id == id }) else { return }
        rules[idx].isEnabled.toggle()
    }

    func deleteRule(id: UUID) {
        rules.removeAll { $0.id == id }
    }

    /// Idempotently installs the built-in Chinese classic/historical polyphone presets (global scope).
    @discardableResult
    func installClassicPresets() -> Int {
        var added = 0
        for preset in Self.builtInClassicPresets {
            let exists = rules.contains { $0.bookID == nil && $0.source == preset.source }
            if !exists {
                rules.append(
                    TTSPronunciationRule(
                        source: preset.source,
                        spoken: preset.spoken,
                        bookID: nil,
                        isEnabled: true,
                        note: preset.note
                    )
                )
                added += 1
            }
        }
        return added
    }

    /// Applies active TTS pronunciation overrides to `text` without touching visible UI text.
    /// Uses a memoized single-pass longest-match table keyed by `(revision, bookID)` so hot TTS
    /// playback & prefetch loops do zero filtering/sorting per call.
    func apply(to text: String, bookID: UUID?) -> String {
        guard isEnabled, !text.isEmpty, !rules.isEmpty else { return text }
        if compiledBucketCacheRevision != revision {
            compiledBucketCache.removeAll(keepingCapacity: true)
            compiledBucketCacheRevision = revision
        }
        let cacheKey = bookID?.uuidString ?? "__global__"
        let buckets: [Character: [(source: String, spoken: String)]]
        if let hit = compiledBucketCache[cacheKey] {
            buckets = hit
        } else {
            buckets = Self.compileBuckets(rules: rules, bookID: bookID)
            if compiledBucketCache.count >= 16 {
                compiledBucketCache.removeAll(keepingCapacity: true)
            }
            compiledBucketCache[cacheKey] = buckets
        }
        guard !buckets.isEmpty else { return text }
        return Self.apply(buckets: buckets, to: text)
    }

    nonisolated static func apply(rules: [TTSPronunciationRule], to text: String, bookID: UUID?) -> String {
        guard !text.isEmpty, !rules.isEmpty else { return text }
        let buckets = compileBuckets(rules: rules, bookID: bookID)
        guard !buckets.isEmpty else { return text }
        return apply(buckets: buckets, to: text)
    }

    nonisolated private static func compileBuckets(
        rules: [TTSPronunciationRule],
        bookID: UUID?
    ) -> [Character: [(source: String, spoken: String)]] {
        // Deduplicate by source: per-book rule overrides global rule for identical source.
        var resolvedBySource: [String: TTSPronunciationRule] = [:]
        for rule in rules where rule.isEnabled && !rule.source.isEmpty && rule.source != rule.spoken {
            if let ruleBook = rule.bookID, ruleBook != bookID { continue }
            if let existing = resolvedBySource[rule.source] {
                if existing.bookID == nil && rule.bookID != nil {
                    resolvedBySource[rule.source] = rule
                }
            } else {
                resolvedBySource[rule.source] = rule
            }
        }
        guard !resolvedBySource.isEmpty else { return [:] }

        var buckets: [Character: [(source: String, spoken: String)]] = [:]
        for rule in resolvedBySource.values {
            guard let first = rule.source.first else { continue }
            buckets[first, default: []].append((rule.source, rule.spoken))
        }
        for key in buckets.keys {
            buckets[key]?.sort { $0.source.count > $1.source.count }
        }
        return buckets
    }

    nonisolated private static func apply(
        buckets: [Character: [(source: String, spoken: String)]],
        to text: String
    ) -> String {
        // Fast bail-out if no candidate first character appears in text.
        var hasPotentialHit = false
        for ch in text where buckets[ch] != nil {
            hasPotentialHit = true
            break
        }
        guard hasPotentialHit else { return text }

        var output = String()
        output.reserveCapacity(text.count)
        var cursor = text.startIndex
        let end = text.endIndex

        while cursor < end {
            let ch = text[cursor]
            if let candidates = buckets[ch] {
                var matched: (source: String, spoken: String)?
                for candidate in candidates {
                    if text[cursor...].hasPrefix(candidate.source) {
                        matched = candidate
                        break
                    }
                }
                if let matched {
                    output.append(matched.spoken)
                    cursor = text.index(cursor, offsetBy: matched.source.count)
                    continue
                }
            }
            output.append(ch)
            cursor = text.index(after: cursor)
        }
        return output
    }

    // MARK: - Backup & Restore

    func exportBackup() -> TTSPronunciationBackupDTO {
        TTSPronunciationBackupDTO(isEnabled: isEnabled, rules: rules)
    }

    func mergeBackup(_ backup: TTSPronunciationBackupDTO, bookIDMapping: [UUID: UUID] = [:]) {
        isEnabled = backup.isEnabled
        var merged = rules
        for incomingRaw in backup.rules {
            var incoming = incomingRaw
            if let oldBookID = incoming.bookID {
                incoming.bookID = bookIDMapping[oldBookID] ?? oldBookID
            }
            if let idx = merged.firstIndex(where: { $0.source == incoming.source && $0.bookID == incoming.bookID }) {
                merged[idx] = incoming
            } else {
                merged.append(incoming)
            }
        }
        rules = merged
    }

    private func persistRules() {
        if let data = try? JSONEncoder().encode(rules) {
            defaults.set(data, forKey: Keys.rules)
        }
    }
}
