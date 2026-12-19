import Foundation
import NaturalLanguage

/// A candidate character/entity name discovered offline from chapter prose.
struct DiscoveredCharacterCandidate: Identifiable, Hashable, Sendable {
    var id: String { name }
    let name: String
    let occurrences: Int
    let suggestedColorHex: String
}

/// Offline character name scanner combining Apple `NLTagger` (`.personalName`)
/// with Chinese dialogue attribution heuristics (`xxx道：`, `xxx笑道：`, etc.).
enum CharacterNameScanner {
    private static let paletteHexes: [String] = [
        HighlightInkColor.indigo.hex,
        HighlightInkColor.cinnabar.hex,
        HighlightInkColor.celadon.hex,
        HighlightInkColor.amber.hex,
        "#7A4E9D",
        "#8A6343"
    ]

    private static let stopWords: Set<String> = [
        "自己", "众人", "大家", "他们", "她们", "我们", "你们", "什么", "怎么", "为什么",
        "这里", "那里", "哪里", "一个", "两个", "几个", "突然", "忽然", "不过", "但是",
        "可是", "虽然", "因为", "所以", "如果", "要是", "而且", "并且", "然后", "接着",
        "随后", "这时", "此时", "此刻", "片刻", "良久", "半晌", "顿时", "立刻", "马上",
        "连忙", "赶紧", "缓缓", "慢慢", "轻轻", "微微", "冷冷", "淡淡", "默默", "静静",
        "先生", "姑娘", "大人", "公子", "小姐", "师父", "师傅", "师兄", "师姐", "师弟",
        "师妹", "前辈", "晚辈", "老者", "老人", "少年", "少女", "女子", "男子", "男人",
        "女人", "青年", "中年", "小孩", "孩子", "黑衣人", "白衣人", "来人", "那人", "此人",
        "对方", "旁人", "外人", "别人", "他人", "世人", "天下", "江湖", "朝廷", "皇上",
        "陛下", "殿下", "将军", "掌门", "长老", "宗主", "家主", "族长", "城主", "门主",
        "知道", "明白", "觉得", "以为", "看见", "听到", "说话", "开口", "转身", "抬头",
        "低头", "点头", "摇头", "皱眉", "笑了", "问道", "说道", "笑道", "叹道", "冷笑",
        "系统", "提示", "任务", "奖励", "经验", "技能", "属性", "等级", "境界", "灵石"
    ]

    private static let speakerAttributionRegex = try? NSRegularExpression(
        pattern: #"(?:^|[。！？!?\n“”「」\s])([\p{Han}]{2,4})(?:说道|笑道|冷笑道|沉声道|轻声道|叹道|问道|怒道|低声道|摇头道|点头道|淡淡道|冷声道|惊呼道|喃喃道|微笑道|缓声道|喝道|叫道|道)[：:“「]"#,
        options: []
    )

    static func scan(text: String, maxCount: Int = 24) -> [DiscoveredCharacterCandidate] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        // Cap scan window to 120k chars so scanning stays instant (< 40ms) on device.
        let sample = trimmed.count > 120_000 ? String(trimmed.prefix(120_000)) : trimmed
        var scores: [String: Int] = [:]

        // 1. Chinese dialogue attribution pass (high precision for fiction speakers)
        if let regex = speakerAttributionRegex {
            let ns = sample as NSString
            let full = NSRange(location: 0, length: ns.length)
            for match in regex.matches(in: sample, options: [], range: full) where match.numberOfRanges >= 2 {
                let candidate = ns.substring(with: match.range(at: 1))
                if isPlausibleName(candidate) {
                    scores[candidate, default: 0] += 3
                }
            }
        }

        // 2. Apple NaturalLanguage personal name pass
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = sample
        let options: NLTagger.Options = [.omitPunctuation, .omitWhitespace, .joinNames]
        tagger.enumerateTags(in: sample.startIndex..<sample.endIndex, unit: .word, scheme: .nameType, options: options) { tag, tokenRange in
            guard tag == .personalName else { return true }
            let token = String(sample[tokenRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            if isPlausibleName(token) {
                scores[token, default: 0] += 1
            }
            return true
        }

        // 3. Recount actual occurrences in sample for top candidates so badges show true frequency
        let rankedNames = scores
            .filter { $0.value >= 2 }
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                return lhs.key < rhs.key
            }
            .prefix(maxCount)
            .map(\.key)

        return rankedNames.enumerated().map { idx, name in
            let count = countOccurrences(of: name, in: sample)
            return DiscoveredCharacterCandidate(
                name: name,
                occurrences: max(1, count),
                suggestedColorHex: paletteHexes[idx % paletteHexes.count]
            )
        }
        .sorted { lhs, rhs in
            if lhs.occurrences != rhs.occurrences { return lhs.occurrences > rhs.occurrences }
            return lhs.name < rhs.name
        }
    }

    private static func isPlausibleName(_ raw: String) -> Bool {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !stopWords.contains(s) else { return false }
        let scalars = Array(s.unicodeScalars)
        let isAllHan = scalars.allSatisfy { (0x4E00...0x9FFF).contains($0.value) }
        if isAllHan {
            guard (2...4).contains(s.count) else { return false }
            if let last = s.last, "的了着过吗呢吧啊呀么哦哈".contains(last) {
                return false
            }
            return true
        }
        // Allow Latin proper names (e.g. "Holmes", "Arthur")
        guard (3...18).contains(s.count),
              let first = s.first, first.isLetter, first.isUppercase else { return false }
        return true
    }

    private static func countOccurrences(of needle: String, in haystack: String) -> Int {
        guard !needle.isEmpty else { return 0 }
        var count = 0
        var searchRange = haystack.startIndex..<haystack.endIndex
        while let found = haystack.range(of: needle, range: searchRange) {
            count += 1
            searchRange = found.upperBound..<haystack.endIndex
        }
        return count
    }
}

/// Curated genre highlight rule bundles & clipboard share-code codec (`guanye-hl://...`).
struct HighlightRulePack: Identifiable, Sendable {
    let id: String
    let name: String
    let subtitle: String
    let systemImage: String
    let accentHex: String
    let rules: [HighlightRule]

    static let sharePrefix = "guanye-hl://"

    static let curatedGenrePacks: [HighlightRulePack] = [
        HighlightRulePack(
            id: "xianxia",
            name: "修仙爽文套装",
            subtitle: "境界划痕 · 功法书名 · 灵石数额 · 拟声特效",
            systemImage: "sparkles",
            accentHex: "#7A4E9D",
            rules: templates(named: ["修仙/境界等级", "书名/功法《》", "金钱/灵石/货币", "拟声/动作特效"])
        ),
        HighlightRulePack(
            id: "system",
            name: "系统网游套装",
            subtitle: "系统提示【】 · 技能面板［］ · 属性数值 · 惊叹强调",
            systemImage: "cpu",
            accentHex: HighlightInkColor.celadon.hex,
            rules: templates(named: ["系统提示【】底块", "技能/面板［］[]", "数值/属性增减", "强情绪惊叹句"])
        ),
        HighlightRulePack(
            id: "history",
            name: "历史权谋套装",
            subtitle: "对话染色 · 纪年时间线 · 古籍夹注 · 典籍《》",
            systemImage: "scroll",
            accentHex: HighlightInkColor.cinnabar.hex,
            rules: templates(named: ["中文对话染色", "时间/纪年节点", "古籍/特殊标记〈〉〔〕", "书名/功法《》"])
        ),
        HighlightRulePack(
            id: "mystery",
            name: "悬疑推理套装",
            subtitle: "时间线索 · 心理旁白 · 英文代码 · 惊叹疑点",
            systemImage: "magnifyingglass",
            accentHex: HighlightInkColor.indigo.hex,
            rules: templates(named: ["时间/纪年节点", "括号旁白/心理", "英文/代码专名", "强情绪惊叹句"])
        )
    ]

    private static func templates(named names: [String]) -> [HighlightRule] {
        let map = Dictionary(uniqueKeysWithValues: HighlightRule.starterTemplates.map { ($0.name, $0) })
        return names.compactMap { map[$0] }
    }

    static func exportShareCode(from rules: [HighlightRule]) -> String? {
        guard !rules.isEmpty else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(rules) else { return nil }
        return sharePrefix + data.base64EncodedString()
    }

    static func importRules(from raw: String) -> [HighlightRule]? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let jsonData: Data?
        if trimmed.hasPrefix(sharePrefix) {
            let b64 = String(trimmed.dropFirst(sharePrefix.count))
                .replacingOccurrences(of: "\n", with: "")
                .replacingOccurrences(of: " ", with: "")
            jsonData = Data(base64Encoded: b64)
        } else {
            jsonData = trimmed.data(using: .utf8)
        }

        guard let data = jsonData,
              let decoded = try? JSONDecoder().decode([HighlightRule].self, from: data),
              !decoded.isEmpty else {
            return nil
        }

        return decoded.map { item in
            HighlightRule(
                id: UUID(),
                name: item.name,
                pattern: item.pattern,
                isRegex: item.isRegex,
                colorHex: item.colorHex,
                style: item.style,
                isEnabled: item.isEnabled,
                scope: item.scope
            )
        }
    }
}
