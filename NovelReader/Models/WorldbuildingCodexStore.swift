import Foundation
import Observation

/// Coarse book genre used to adapt codex category terminology & extraction prompts
/// so historical/modern/sci-fi books never display xianxia labels like 「宗门势力」「功法道具」.
enum BookWorldbuildingGenre: String, CaseIterable, Sendable {
    case historical
    case fantasy
    case modern
    case scifi
    case general

    nonisolated static func detect(
        bookTitle: String,
        bookIntro: String = "",
        sampleText: String = "",
        entries: [WorldbuildingEntry] = []
    ) -> BookWorldbuildingGenre {
        let entrySample = entries.prefix(24).map { "\($0.name) \($0.summary)" }.joined(separator: " ")
        let corpus = "\(bookTitle) \(bookIntro) \(sampleText.prefix(2_000)) \(entrySample)".lowercased()
        let lowerTitle = bookTitle.lowercased()

        let historicalKeywords = [
            "历史", "架空历史", "绍宋", "大宋", "南宋", "北宋", "大明", "明朝", "大唐", "汉朝", "三国", "魏晋", "隋唐", "清朝",
            "官家", "皇帝", "朝堂", "宰相", "枢密", "户部", "御营", "北伐", "密札", "奏折", "女真", "金军", "西夏",
            "科举", "士大夫", "将军", "禁军", "侯府", "王爷", "世子", "锦衣卫", "东厂", "内阁", "藩王", "节度使"
        ]
        let fantasyKeywords = [
            "修仙", "仙侠", "修真", "玄幻", "奇幻", "灵气", "灵根", "筑基", "金丹", "元婴", "化神", "渡劫", "飞升",
            "宗门", "功法", "法宝", "丹药", "秘境", "斗气", "魂环", "武魂", "道侣", "仙尊", "剑仙", "魔法", "法师", "魔教"
        ]
        let scifiKeywords = [
            "科幻", "星际", "太空", "机甲", "赛博", "末世", "丧尸", "废土", "序列", "克苏鲁", "诡秘", "非凡特性",
            "基因", "殖民", "舰队", "光年", "异能", "病毒", "人工智能", "量子"
        ]
        let modernKeywords = [
            "都市", "现代", "刑侦", "推理", "侦探", "悬疑", "职场", "商战", "金融", "医生", "律师", "警察",
            "刑警", "黑客", "校园", "娱乐圈", "财阀", "公司", "总裁", "谍战", "年代文"
        ]

        func score(_ keywords: [String]) -> Int {
            var total = 0
            for kw in keywords {
                if lowerTitle.contains(kw) {
                    total += 4
                } else if corpus.contains(kw) {
                    total += 1
                }
            }
            return total
        }

        let ranked: [(BookWorldbuildingGenre, Int)] = [
            (.historical, score(historicalKeywords)),
            (.fantasy, score(fantasyKeywords)),
            (.scifi, score(scifiKeywords)),
            (.modern, score(modernKeywords))
        ]
        if let best = ranked.max(by: { $0.1 < $1.1 }), best.1 > 0 {
            return best.0
        }
        return .general
    }

    nonisolated var codexEmptySubtitle: String {
        switch self {
        case .historical:
            return "官职爵阶、军政势力、典章器物与地理城池会自动归类在此。"
        case .fantasy:
            return "境界阶梯、宗门势力、功法法宝与地图秘境会自动归类在此。"
        case .modern:
            return "职级体系、机构阵营、规则物件与地点场景会自动归类在此。"
        case .scifi:
            return "序列等级、势力组织、科技造物与星域地标会自动归类在此。"
        case .general:
            return "等级体系、势力组织、制度器物与地名疆域会自动归类在此。"
        }
    }

    nonisolated var extractionCategoryHint: String {
        let names = WorldbuildingCategory.allCases.map { $0.displayName(for: self) }.joined(separator: "、")
        switch self {
        case .historical:
            return "类别仅从以下四项中选择：\(names)（分别对应：官品爵位军阶 / 朝堂军队与各方政权势力 / 兵制法令典章器物 / 州府城池关隘宫苑地名）。"
        case .fantasy:
            return "类别仅从以下四项中选择：\(names)（分别对应：修为战力等级 / 宗门世家与各方势力 / 功法丹药法宝阵法 / 城池山脉秘境疆域）。"
        case .modern:
            return "类别仅从以下四项中选择：\(names)（分别对应：职级头衔阶层 / 公司部门机构阵营 / 关键规则物件证物 / 城市建筑地点场景）。"
        case .scifi:
            return "类别仅从以下四项中选择：\(names)（分别对应：序列途径或能力等级 / 阵营组织舰队公司 / 科技装备造物法则 / 星域基地地标区域）。"
        case .general:
            return "类别仅从以下四项中选择：\(names)。"
        }
    }
}

enum WorldbuildingCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case realm
    case faction
    case artifact
    case location

    var id: String { rawValue }

    /// Genre-neutral default label used when book context is unavailable.
    var displayName: String {
        displayName(for: .general)
    }

    nonisolated func displayName(for genre: BookWorldbuildingGenre) -> String {
        switch (genre, self) {
        case (.historical, .realm): return "官职爵阶"
        case (.historical, .faction): return "军政势力"
        case (.historical, .artifact): return "典章器物"
        case (.historical, .location): return "地理城池"
        case (.fantasy, .realm): return "境界阶梯"
        case (.fantasy, .faction): return "宗门势力"
        case (.fantasy, .artifact): return "功法法宝"
        case (.fantasy, .location): return "地图秘境"
        case (.modern, .realm): return "职级体系"
        case (.modern, .faction): return "机构阵营"
        case (.modern, .artifact): return "规则物件"
        case (.modern, .location): return "地点场景"
        case (.scifi, .realm): return "序列等级"
        case (.scifi, .faction): return "势力组织"
        case (.scifi, .artifact): return "科技造物"
        case (.scifi, .location): return "星域地标"
        case (.general, .realm): return "等级体系"
        case (.general, .faction): return "势力组织"
        case (.general, .artifact): return "制度器物"
        case (.general, .location): return "地名疆域"
        }
    }

    var systemImage: String {
        systemImage(for: .general)
    }

    nonisolated func systemImage(for genre: BookWorldbuildingGenre) -> String {
        switch (genre, self) {
        case (.historical, .realm): return "crown"
        case (.historical, .faction): return "building.columns"
        case (.historical, .artifact): return "scroll"
        case (.historical, .location): return "map"
        case (_, .realm): return "stairs"
        case (_, .faction): return "flag.2.crossed"
        case (_, .artifact): return "sparkles"
        case (_, .location): return "map"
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
    var firstSeenChapterIndex: Int?
    var createdAt: Date

    init(
        id: UUID = UUID(),
        bookID: UUID,
        category: WorldbuildingCategory,
        name: String,
        summary: String,
        tierRank: Int? = nil,
        firstSeenChapterIndex: Int? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.bookID = bookID
        self.category = category
        self.name = name
        self.summary = summary
        self.tierRank = tierRank
        self.firstSeenChapterIndex = firstSeenChapterIndex
        self.createdAt = createdAt
    }
}

struct WorldbuildingStarterTemplate: Identifiable, Sendable {
    let id: String
    let genre: BookWorldbuildingGenre
    let title: String
    let subtitle: String
    let entries: [(category: WorldbuildingCategory, name: String, summary: String, rank: Int?)]

    static func presets(for genre: BookWorldbuildingGenre) -> [WorldbuildingStarterTemplate] {
        presets.sorted { lhs, rhs in
            (lhs.genre == genre ? 0 : 1) < (rhs.genre == genre ? 0 : 1)
        }
    }

    static let presets: [WorldbuildingStarterTemplate] = [
        WorldbuildingStarterTemplate(
            id: "historical_song_ming",
            genre: .historical,
            title: "古代官品与爵阶参考",
            subtitle: "九品至一品 · 县/州/路/中枢 · 男/子/伯/侯/公/王",
            entries: [
                (.realm, "九品至七品（基层官）", "县尉、县令、主簿、通判等地方亲民与佐贰官", 1),
                (.realm, "六品至五品（州郡官）", "知州、知府、郎中、御史等州郡主官与京堂属官", 2),
                (.realm, "四品至三品（监司侍从）", "转运使、侍郎、翰林学士、节度观察留后等", 3),
                (.realm, "二品至一品（宰执重臣）", "参知政事、枢密使、左右仆射、同中书门下平章事", 4),
                (.realm, "爵位体系（男至亲王）", "开国男 → 子 → 伯 → 侯 → 国公 → 郡王 → 亲王", 5)
            ]
        ),
        WorldbuildingStarterTemplate(
            id: "xianxia_classic",
            genre: .fantasy,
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
            genre: .fantasy,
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
            genre: .scifi,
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

    func entries(
        for bookID: UUID,
        category: WorldbuildingCategory? = nil,
        throughChapterIndex: Int? = nil
    ) -> [WorldbuildingEntry] {
        let filtered = allEntries.filter { entry in
            guard entry.bookID == bookID,
                  (category == nil || entry.category == category) else {
                return false
            }
            if let ceiling = throughChapterIndex {
                return (entry.firstSeenChapterIndex ?? 0) <= ceiling
            }
            return true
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

    func matchingEntries(
        in text: String,
        bookID: UUID,
        throughChapterIndex: Int? = nil
    ) -> [WorldbuildingEntry] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        return entries(for: bookID, throughChapterIndex: throughChapterIndex).filter { entry in
            trimmed.contains(entry.name) || entry.name.contains(trimmed)
        }
    }

    func add(_ entry: WorldbuildingEntry) {
        let normalized = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return }
        if let idx = allEntries.firstIndex(where: { $0.bookID == entry.bookID && $0.name == normalized && $0.category == entry.category }) {
            if let incomingFirst = entry.firstSeenChapterIndex,
               let existingFirst = allEntries[idx].firstSeenChapterIndex,
               incomingFirst < existingFirst {
                allEntries[idx].firstSeenChapterIndex = incomingFirst
                persist()
            }
        } else {
            var normalizedEntry = entry
            normalizedEntry.name = normalized
            allEntries.append(normalizedEntry)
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

    /// Lightweight offline scanner for recurring factions, institutions/artifacts, and locations in chapter text.
    @discardableResult
    func scanAndImport(
        from text: String,
        bookID: UUID,
        genre: BookWorldbuildingGenre = .general,
        chapterIndex: Int? = nil
    ) -> Int {
        guard !text.isEmpty else { return 0 }
        let patterns: [(WorldbuildingCategory, String)] = genre == .historical
            ? [
                (.faction, #"[\u{4E00}-\u{9FFF}]{2,4}(?:司|院|府|卫|军|营|部|阁|台|朝|国)"#),
                (.artifact, #"[\u{4E00}-\u{9FFF}]{2,4}(?:制|法|令|律|印|符|诏|策)"#),
                (.location, #"[\u{4E00}-\u{9FFF}]{2,4}(?:城|州|郡|府|县|关|亭|桥|山|江|河|渡)"#)
            ]
            : [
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
                            summary: "离线扫描自正文（本章出现 \(cnt) 次）",
                            firstSeenChapterIndex: chapterIndex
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
                if let incomingFirst = item.firstSeenChapterIndex,
                   let existingFirst = allEntries[idx].firstSeenChapterIndex,
                   incomingFirst < existingFirst {
                    allEntries[idx].firstSeenChapterIndex = incomingFirst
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
