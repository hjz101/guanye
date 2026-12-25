import Foundation
import Observation

enum WorldbuildingCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case realm
    case faction
    case artifact
    case location

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .realm: return "境界阶梯"
        case .faction: return "宗门势力"
        case .artifact: return "功法道具"
        case .location: return "地图地名"
        }
    }

    var systemImage: String {
        switch self {
        case .realm: return "stairs"
        case .faction: return "flag.2.crossed"
        case .artifact: return "sparkles"
        case .location: return "map"
        }
    }
}

struct WorldbuildingEntry: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let bookID: UUID
    var category: WorldbuildingCategory
    var name: String
    var summary: String
    /// Used for `.realm` entries to render power-level ladder order (1 = lowest, higher = stronger).
    var tierRank: Int?
    var createdAt: Date

    init(
        id: UUID = UUID(),
        bookID: UUID,
        category: WorldbuildingCategory,
        name: String,
        summary: String,
        tierRank: Int? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.bookID = bookID
        self.category = category
        self.name = name
        self.summary = summary
        self.tierRank = tierRank
        self.createdAt = createdAt
    }
}

struct WorldbuildingStarterTemplate: Identifiable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    let entries: [(category: WorldbuildingCategory, name: String, summary: String, rank: Int?)]

    static let presets: [WorldbuildingStarterTemplate] = [
        WorldbuildingStarterTemplate(
            id: "xianxia_classic",
            title: "经典修仙境界阶梯",
            subtitle: "炼气 → 筑基 → 金丹 → 元婴 → 化神 → 渡劫 → 大乘",
            entries: [
                (.realm, "炼气期", "引气入体，开启修仙之路，寿元约百余载", 1),
                (.realm, "筑基期", "灵气液化筑就道基，可御剑飞行，寿元二百载", 2),
                (.realm, "金丹期", "凝结金丹，宗门中坚战力，寿元五百载", 3),
                (.realm, "元婴期", "碎丹成婴，肉身毁而元婴不灭，寿元千载", 4),
                (.realm, "化神期", "感悟天地法则，神识覆万里，寿元两千载", 5),
                (.realm, "炼虚 / 合体", "炼化虚空，法力通玄，一界巨擘", 6),
                (.realm, "渡劫 / 大乘", "历经九重天劫，飞升在即", 7)
            ]
        ),
        WorldbuildingStarterTemplate(
            id: "xuanhuan_doulou",
            title: "玄幻斗气 / 灵力九阶",
            subtitle: "九品至一品 / 宗师 / 尊者 / 圣境 / 帝境",
            entries: [
                (.realm, "初境 / 后天", "淬炼筋骨，踏入武道门槛", 1),
                (.realm, "先天 / 宗师", "真气外放，开宗立派", 2),
                (.realm, "大宗师 / 王境", "领域雏形，镇压一域", 3),
                (.realm, "皇境 / 尊者", "掌控空间法则，雄踞大陆", 4),
                (.realm, "圣境", "滴血重生，半步不朽", 5),
                (.realm, "帝境", "镇压万古，独断一世", 6)
            ]
        ),
        WorldbuildingStarterTemplate(
            id: "mystery_cthulhu",
            title: "诡秘 / 序列途径模板",
            subtitle: "序列 9 → 序列 5 中序列 → 序列 4 半神 → 序列 0 真神",
            entries: [
                (.realm, "序列 9 – 8（低序列）", "初具非凡特性，需防失控", 1),
                (.realm, "序列 7 – 5（中序列）", "战力质变，掌握核心非凡能力", 2),
                (.realm, "序列 4 – 3（半神半人）", "质变神话生物形态，圣者位格", 3),
                (.realm, "序列 2 – 1（天使）", "完整神话生物，执掌权柄", 4),
                (.realm, "序列 0（真神）", "容纳唯一性，途径顶点", 5)
            ]
        )
    ]
}

@Observable
@MainActor
final class WorldbuildingCodexStore {
    static let shared = WorldbuildingCodexStore()

    private enum Keys {
        static let entries = "worldbuilding.codex.entries.v1"
    }

    private let defaults: UserDefaults
    private(set) var allEntries: [WorldbuildingEntry] = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    func reloadFromDefaults() {
        load()
    }

    func entries(for bookID: UUID, category: WorldbuildingCategory? = nil) -> [WorldbuildingEntry] {
        let filtered = allEntries.filter { entry in
            entry.bookID == bookID && (category == nil || entry.category == category)
        }
        return filtered.sorted { lhs, rhs in
            if lhs.category == .realm && rhs.category == .realm {
                let lr = lhs.tierRank ?? Int.max
                let rr = rhs.tierRank ?? Int.max
                if lr != rr { return lr < rr }
            }
            return lhs.createdAt > rhs.createdAt
        }
    }

    func matchingEntries(in text: String, bookID: UUID) -> [WorldbuildingEntry] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        return entries(for: bookID).filter { entry in
            trimmed.contains(entry.name) || entry.name.contains(trimmed)
        }
    }

    func add(_ entry: WorldbuildingEntry) {
        let normalized = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return }
        if !allEntries.contains(where: { $0.bookID == entry.bookID && $0.name == normalized && $0.category == entry.category }) {
            allEntries.append(entry)
            persist()
        }
    }

    func delete(id: UUID) {
        allEntries.removeAll { $0.id == id }
        persist()
    }

    @discardableResult
    func applyTemplate(_ template: WorldbuildingStarterTemplate, to bookID: UUID) -> Int {
        var added = 0
        for item in template.entries {
            if !allEntries.contains(where: { $0.bookID == bookID && $0.name == item.name }) {
                allEntries.append(
                    WorldbuildingEntry(
                        bookID: bookID,
                        category: item.category,
                        name: item.name,
                        summary: item.summary,
                        tierRank: item.rank
                    )
                )
                added += 1
            }
        }
        if added > 0 { persist() }
        return added
    }

    /// Lightweight offline scanner for common sects, artifacts, and locations in chapter text.
    @discardableResult
    func scanAndImport(from text: String, bookID: UUID) -> Int {
        guard !text.isEmpty else { return 0 }
        let patterns: [(WorldbuildingCategory, String)] = [
            (.faction, #"[\u{4E00}-\u{9FFF}]{2,4}(?:宗|派|教|阁|殿|盟|宫|谷|世家|皇朝|帝国)"#),
            (.artifact, #"[\u{4E00}-\u{9FFF}]{2,4}(?:剑|刀|诀|经|功|印|鼎|塔|符|丹|阵)"#),
            (.location, #"[\u{4E00}-\u{9FFF}]{2,4}(?:城|州|郡|山|谷|林|海|秘境|禁地|大陆)"#)
        ]
        var added = 0
        let nsRange = NSRange(location: 0, length: (text as NSString).length)
        for (category, pattern) in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            var counts: [String: Int] = [:]
            for m in regex.matches(in: text, range: nsRange) {
                if let r = Range(m.range, in: text) {
                    let word = String(text[r])
                    counts[word, default: 0] += 1
                }
            }
            for (word, cnt) in counts.sorted(by: { $0.value > $1.value }).prefix(6) where cnt >= 2 {
                if !allEntries.contains(where: { $0.bookID == bookID && $0.name == word }) {
                    allEntries.append(
                        WorldbuildingEntry(
                            bookID: bookID,
                            category: category,
                            name: word,
                            summary: "离线扫描自正文（本章出现 \(cnt) 次）"
                        )
                    )
                    added += 1
                }
            }
        }
        if added > 0 { persist() }
        return added
    }

    func mergeFromBackup(_ incoming: [WorldbuildingEntry]) {
        guard !incoming.isEmpty else { return }
        var changed = false
        for item in incoming {
            if let idx = allEntries.firstIndex(where: { $0.id == item.id || ($0.bookID == item.bookID && $0.category == item.category && $0.name == item.name) }) {
                if allEntries[idx].summary.isEmpty && !item.summary.isEmpty {
                    allEntries[idx].summary = item.summary
                    changed = true
                }
            } else {
                allEntries.append(item)
                changed = true
            }
        }
        if changed { persist() }
    }

    private func load() {
        guard let data = defaults.data(forKey: Keys.entries),
              let decoded = try? JSONDecoder().decode([WorldbuildingEntry].self, from: data) else {
            allEntries = []
            return
        }
        allEntries = decoded
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(allEntries) {
            defaults.set(data, forKey: Keys.entries)
        }
    }
}
