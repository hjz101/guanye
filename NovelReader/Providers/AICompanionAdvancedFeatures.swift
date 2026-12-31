import Foundation

/// Structured draft parsed from AI foreshadowing extraction output.
/// Expected line format: `1. 伏笔线索｜线索描述｜原文关键词（可选）`
struct AIForeshadowingDraft: Equatable, Sendable {
    let category: ForeshadowingCategory
    let note: String
    let excerpt: String

    nonisolated static func parse(_ reply: String) -> [AIForeshadowingDraft] {
        var drafts: [AIForeshadowingDraft] = []
        var seen = Set<String>()
        for rawLine in reply.components(separatedBy: .newlines) {
            let line = cleanListLine(rawLine)
            guard !line.isEmpty else { continue }
            let parts = line
                .replacingOccurrences(of: "|", with: "｜")
                .components(separatedBy: "｜")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard parts.count >= 2 else { continue }

            let category = parseCategory(parts[0])
            let note = stripLeadingLabel(parts[1], prefixes: ["线索：", "描述：", "伏笔：", "内容："])
            let excerpt = parts.count >= 3
                ? stripLeadingLabel(parts[2], prefixes: ["原文：", "摘录：", "关键词：", "出处："])
                : ""
            guard note.count >= 4 else { continue }
            let key = note.lowercased()
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            drafts.append(AIForeshadowingDraft(category: category, note: String(note.prefix(240)), excerpt: String(excerpt.prefix(120))))
        }
        return drafts
    }

    private nonisolated static func parseCategory(_ raw: String) -> ForeshadowingCategory {
        if raw.contains("设定") || raw.contains("规则") || raw.contains("世界") { return .worldRule }
        if raw.contains("疑点") || raw.contains("谜") || raw.contains("悬念") { return .mystery }
        if raw.contains("人物") || raw.contains("隐情") || raw.contains("身世") { return .characterSecret }
        return .foreshadowing
    }
}

/// Structured match parsed from AI foreshadowing resolution audit output.
/// Expected line format: `已回收｜<序号或伏笔关键词>｜<回收说明>`
struct AIForeshadowingResolutionMatch: Equatable, Sendable {
    let clueIndex: Int?
    let clueHint: String
    let resolutionNote: String

    nonisolated static func parse(_ reply: String) -> [AIForeshadowingResolutionMatch] {
        var matches: [AIForeshadowingResolutionMatch] = []
        for rawLine in reply.components(separatedBy: .newlines) {
            let line = cleanListLine(rawLine)
            guard line.contains("已回收") else { continue }
            let parts = line
                .replacingOccurrences(of: "|", with: "｜")
                .components(separatedBy: "｜")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard parts.count >= 3 else { continue }

            let hint = parts[1]
            let digits = hint.filter(\.isNumber)
            let idx = Int(digits).map { max(0, $0 - 1) }
            let resolution = stripLeadingLabel(parts[2], prefixes: ["说明：", "回收：", "原因："])
            guard !resolution.isEmpty else { continue }
            matches.append(AIForeshadowingResolutionMatch(clueIndex: idx, clueHint: hint, resolutionNote: String(resolution.prefix(200))))
        }
        return matches
    }
}

/// Structured worldbuilding entry parsed from AI codex extraction output.
/// Expected line format: `1. 名称｜类别｜简介`
struct AIWorldbuildingDraft: Equatable, Sendable {
    let name: String
    let category: WorldbuildingCategory
    let summary: String
    let tierRank: Int?

    nonisolated static func parse(_ reply: String) -> [AIWorldbuildingDraft] {
        var drafts: [AIWorldbuildingDraft] = []
        var seen = Set<String>()
        var realmOrder = 1

        for rawLine in reply.components(separatedBy: .newlines) {
            let line = cleanListLine(rawLine)
            guard !line.isEmpty else { continue }
            let parts = line
                .replacingOccurrences(of: "|", with: "｜")
                .components(separatedBy: "｜")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard parts.count >= 3 else { continue }

            let name = parts[0]
                .replacingOccurrences(of: "**", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard name.count >= 2, name.count <= 20 else { continue }
            let category = parseCategory(parts[1])
            let summary = stripLeadingLabel(parts[2], prefixes: ["简介：", "说明：", "解释："])
            guard !summary.isEmpty else { continue }

            let key = "\(category.rawValue)|\(name)"
            guard !seen.contains(key) else { continue }
            seen.insert(key)

            let rank: Int? = category == .realm ? realmOrder : nil
            if category == .realm { realmOrder += 1 }
            drafts.append(AIWorldbuildingDraft(name: name, category: category, summary: String(summary.prefix(220)), tierRank: rank))
        }
        return drafts
    }

    private nonisolated static func parseCategory(_ raw: String) -> WorldbuildingCategory {
        if raw.contains("境界") || raw.contains("阶梯") || raw.contains("品阶") || raw.contains("序列")
            || raw.contains("官阶") || raw.contains("官职") || raw.contains("爵阶") || raw.contains("职级")
            || raw.contains("等级") || raw.contains("体系") {
            return .realm
        }
        if raw.contains("宗门") || raw.contains("势力") || raw.contains("组织") || raw.contains("门派")
            || raw.contains("朝廷") || raw.contains("军政") || raw.contains("机构") || raw.contains("阵营")
            || raw.contains("军队") || raw.contains("兵马") {
            return .faction
        }
        if raw.contains("地名") || raw.contains("地图") || raw.contains("城池") || raw.contains("地理")
            || raw.contains("秘境") || raw.contains("疆域") || raw.contains("星域") || raw.contains("地标")
            || raw.contains("地点") || raw.contains("场景") || raw.contains("城") {
            return .location
        }
        return .artifact
    }
}

/// Zero-latency local entity lookup result combining local character archive, worldbuilding codex, and clues.
struct AICompanionLocalLookupResult: Equatable, Sendable {
    struct CharacterHit: Identifiable, Equatable, Sendable {
        let id: UUID
        let name: String
        let aliases: String
        let summary: String
        let chapterSpan: String
    }

    let characters: [CharacterHit]
    let worldbuilding: [WorldbuildingEntry]
    let clues: [ForeshadowingClue]

    var isEmpty: Bool {
        characters.isEmpty && worldbuilding.isEmpty && clues.isEmpty
    }

    var totalCount: Int {
        characters.count + worldbuilding.count + clues.count
    }

    nonisolated static func match(
        queryText: String,
        characters: [BookCharacterEntry],
        worldbuilding: [WorldbuildingEntry],
        clues: [ForeshadowingClue],
        maxChapterIndex: Int
    ) -> AICompanionLocalLookupResult {
        let trimmed = queryText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return AICompanionLocalLookupResult(characters: [], worldbuilding: [], clues: [])
        }

        let matchedChars: [CharacterHit] = characters
            .filter { entry in
                guard entry.firstSeenChapterIndex <= maxChapterIndex else { return false }
                let terms = [entry.name] + entry.aliasList
                return terms.contains { term in
                    let clean = term.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard clean.count >= 2 else { return false }
                    return trimmed.contains(clean) || (trimmed.count >= 2 && clean.contains(trimmed))
                }
            }
            .prefix(3)
            .map { entry in
                CharacterHit(
                    id: entry.id,
                    name: entry.name,
                    aliases: entry.aliases,
                    summary: entry.summary,
                    chapterSpan: "第 \(entry.firstSeenChapterIndex + 1)–\(min(entry.lastSeenChapterIndex, maxChapterIndex) + 1) 章"
                )
            }

        let matchedLore = worldbuilding
            .filter { entry in
                guard (entry.firstSeenChapterIndex ?? 0) <= maxChapterIndex else { return false }
                let name = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard name.count >= 2 else { return false }
                return trimmed.contains(name) || (trimmed.count >= 2 && name.contains(trimmed))
            }
            .prefix(4)

        let matchedClues = clues
            .filter { clue in
                guard clue.chapterIndex <= maxChapterIndex else { return false }
                let cleanExcerpt = clue.excerpt.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.count >= 2 && (clue.note.contains(trimmed) || cleanExcerpt.contains(trimmed)) {
                    return true
                }
                if cleanExcerpt.count >= 2 && trimmed.contains(cleanExcerpt) {
                    return true
                }
                if matchedChars.contains(where: { clue.note.contains($0.name) || cleanExcerpt.contains($0.name) }) {
                    return true
                }
                return matchedLore.contains(where: { clue.note.contains($0.name) || cleanExcerpt.contains($0.name) })
            }
            .prefix(2)

        return AICompanionLocalLookupResult(
            characters: Array(matchedChars),
            worldbuilding: Array(matchedLore),
            clues: Array(matchedClues)
        )
    }
}

private nonisolated func cleanListLine(_ raw: String) -> String {
    var line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !line.isEmpty else { return "" }
    line = line.replacingOccurrences(of: #"^(?:[-•*]\s+|\d+[\.、)]\s*)"#, with: "", options: .regularExpression)
    return line.trimmingCharacters(in: .whitespacesAndNewlines)
}

private nonisolated func stripLeadingLabel(_ raw: String, prefixes: [String]) -> String {
    var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    for prefix in prefixes {
        if s.hasPrefix(prefix) {
            s = String(s.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
    return s
}
