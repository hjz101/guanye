import Foundation
import SwiftData

/// Result summary returned after local or AI-assisted archive deduplication & cleanup.
struct ArchiveCleanupReport: Equatable, Sendable {
    var mergedCharacters: Int = 0
    var removedDuplicateClues: Int = 0
    var removedDuplicateCodex: Int = 0

    var totalCleaned: Int {
        mergedCharacters + removedDuplicateClues + removedDuplicateCodex
    }

    var summaryText: String {
        guard totalCleaned > 0 else {
            return "档案已很整洁，未发现可合并的重复项"
        }
        var parts: [String] = []
        if mergedCharacters > 0 { parts.append("合并 \(mergedCharacters) 个重复人物") }
        if removedDuplicateClues > 0 { parts.append("清理 \(removedDuplicateClues) 条重复伏笔") }
        if removedDuplicateCodex > 0 { parts.append("合并 \(removedDuplicateCodex) 条重复设定") }
        return "清洗完成：" + parts.joined(separator: " · ")
    }
}

/// One node along a book's zero-token visual story timeline assembled from existing digests, characters & clues.
struct BookStoryTimelineStage: Identifiable {
    let id: String
    let startChapterIndex: Int
    let endChapterIndex: Int
    let rangeLabel: String
    let summary: String
    let introducedCharacters: [BookCharacterEntry]
    let plantedClues: [ForeshadowingClue]
    let resolvedClues: [ForeshadowingClue]
}

@MainActor
enum AICompanionArchiveMaintenance {

    // MARK: - 1. Zero-Token Local Deduplication

    /// Deduplicates overlapping characters (same name or overlapping aliases), duplicate clues,
    /// and duplicate worldbuilding entries for a single book without making any network call.
    @discardableResult
    static func runLocalCleanup(
        bookID: UUID,
        modelContext: ModelContext,
        clueStore: ForeshadowingStore = .shared,
        codexStore: WorldbuildingCodexStore = .shared,
        avatarStore: CharacterAvatarStore = .shared
    ) -> ArchiveCleanupReport {
        var report = ArchiveCleanupReport()

        // A. Merge duplicate BookCharacterEntry rows sharing normalized name or mutual alias
        let allChars = (try? modelContext.fetch(
            FetchDescriptor<BookCharacterEntry>(
                predicate: #Predicate { $0.bookID == bookID },
                sortBy: [SortDescriptor(\.firstSeenChapterIndex), SortDescriptor(\.updatedAt, order: .reverse)]
            )
        )) ?? []

        var kept: [BookCharacterEntry] = []
        for candidate in allChars {
            let candidateKeys = normalizedIdentityKeys(name: candidate.name, aliases: candidate.aliasList)
            if let existing = kept.first(where: { existingEntry in
                let existingKeys = normalizedIdentityKeys(name: existingEntry.name, aliases: existingEntry.aliasList)
                return !candidateKeys.isDisjoint(with: existingKeys)
            }) {
                mergeCharacter(source: candidate, into: existing, avatarStore: avatarStore)
                modelContext.delete(candidate)
                report.mergedCharacters += 1
            } else {
                kept.append(candidate)
            }
        }
        if report.mergedCharacters > 0 {
            try? modelContext.save()
        }

        // B. Deduplicate near-identical foreshadowing clues (keep resolved or richer excerpt)
        let clues = clueStore.clues(for: bookID)
        var keptClues: [ForeshadowingClue] = []
        var clueIDsToDelete: [UUID] = []
        for clue in clues {
            let norm = normalizedTextKey(clue.note)
            guard !norm.isEmpty else { continue }
            if let idx = keptClues.firstIndex(where: { existing in
                let old = normalizedTextKey(existing.note)
                return old == norm
                    || (min(old.count, norm.count) >= 8 && (old.contains(norm) || norm.contains(old)))
            }) {
                let existing = keptClues[idx]
                // Prefer resolved status or richer content
                let candidateIsBetter = (clue.status == .resolved && existing.status != .resolved)
                    || (clue.status == existing.status && (clue.note.count + clue.excerpt.count) > (existing.note.count + existing.excerpt.count))
                if candidateIsBetter {
                    clueIDsToDelete.append(existing.id)
                    keptClues[idx] = clue
                } else {
                    clueIDsToDelete.append(clue.id)
                }
            } else {
                keptClues.append(clue)
            }
        }
        for id in clueIDsToDelete {
            clueStore.deleteClue(id: id)
            report.removedDuplicateClues += 1
        }

        // C. Deduplicate worldbuilding codex entries sharing normalized name (across categories too)
        let codex = codexStore.entries(for: bookID)
        var keptCodexByName: [String: WorldbuildingEntry] = [:]
        var codexIDsToDelete: [UUID] = []
        for entry in codex {
            let key = normalizedTextKey(entry.name)
            guard !key.isEmpty else { continue }
            if let existing = keptCodexByName[key] {
                if entry.summary.count > existing.summary.count {
                    codexIDsToDelete.append(existing.id)
                    keptCodexByName[key] = entry
                } else {
                    codexIDsToDelete.append(entry.id)
                }
            } else {
                keptCodexByName[key] = entry
            }
        }
        for id in codexIDsToDelete {
            codexStore.delete(id: id)
            report.removedDuplicateCodex += 1
        }

        return report
    }

    // MARK: - 2. AI Semantic Character Alias Consolidation

    /// Parses AI merge directives of format `主名｜分身名1、分身名2` (one group per line).
    nonisolated static func parseAIMergeGroups(_ raw: String) -> [(canonical: String, duplicates: [String])] {
        var groups: [(String, [String])] = []
        for rawLine in raw.components(separatedBy: .newlines) {
            var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            while let first = line.first, "-*•·0123456789.、)）# ".contains(first) {
                line.removeFirst()
            }
            line = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            let parts = line
                .replacingOccurrences(of: "|", with: "｜")
                .components(separatedBy: "｜")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard parts.count >= 2 else { continue }
            let canonical = parts[0].trimmingCharacters(in: CharacterSet(charactersIn: "《》「」【】\"' *"))
            guard !canonical.isEmpty, canonical.count <= 14 else { continue }
            let dupes = parts[1]
                .split(whereSeparator: { "、,，/ ".contains($0) })
                .map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "《》「」【】\"' *")) }
                .filter { !$0.isEmpty && $0 != canonical }
            if !dupes.isEmpty {
                groups.append((canonical, dupes))
            }
        }
        return groups
    }

    /// Runs local cleanup first, then asks the `.fast` model to spot same-person aliases (e.g. "官家" == "赵玖")
    /// and merges confirmed duplicates safely while preserving earliest appearance & portraits.
    static func runAISemanticCleanup(
        book: Book,
        throughChapterIndex: Int,
        modelContext: ModelContext
    ) async throws -> ArchiveCleanupReport {
        var report = runLocalCleanup(bookID: book.id, modelContext: modelContext)
        let bookID = book.id
        let rows = (try? modelContext.fetch(
            FetchDescriptor<BookCharacterEntry>(
                predicate: #Predicate { $0.bookID == bookID },
                sortBy: [SortDescriptor(\.lastSeenChapterIndex, order: .reverse)]
            )
        )) ?? []
        let visible = rows.filter { $0.firstSeenChapterIndex <= throughChapterIndex }
        guard visible.count >= 2 else { return report }

        let rosterLines = visible.prefix(80).map { entry in
            let aliasPart = entry.aliases.isEmpty ? "" : "（别名：\(entry.aliases)）"
            return "- \(entry.name)\(aliasPart)：\(String(entry.summary.prefix(60)))"
        }.joined(separator: "\n")

        let system = """
        你是「观页」书房的人物志去重助手。请严格只依据给定名单，找出**确定是同一人物**的不同称谓/尊称/错别字条目（例如「赵玖」和「官家」）。
        绝不要合并父子、同族、或不确定是否同一人的角色。
        输出格式（每行一组，没有可合并项则只回复「无」）：
        主名｜重复条目名1、重复条目名2
        """
        let user = """
        书名：《\(book.title)》
        当前人物列表（共 \(min(visible.count, 80)) 位）：
        \(rosterLines)
        """

        let reply = try await AIReadingCompanionStore.shared.askWithPrompt(
            systemPrompt: system,
            userPrompt: user,
            maxTokens: 700,
            tier: .fast,
            usageContext: AICompanionUsageContext(bookID: book.id, bookTitle: book.title, taskTag: "档案去重")
        )
        let groups = Self.parseAIMergeGroups(reply)
        guard !groups.isEmpty else { return report }

        var byName: [String: BookCharacterEntry] = [:]
        for row in visible {
            byName[normalizedTextKey(row.name)] = row
        }
        var deletedIDs = Set<UUID>()
        for group in groups {
            guard let target = byName[normalizedTextKey(group.canonical)], !deletedIDs.contains(target.id) else {
                continue
            }
            for dupName in group.duplicates {
                guard let dup = byName[normalizedTextKey(dupName)],
                      dup.id != target.id,
                      !deletedIDs.contains(dup.id) else { continue }
                mergeCharacter(source: dup, into: target, avatarStore: .shared)
                modelContext.delete(dup)
                deletedIDs.insert(dup.id)
                report.mergedCharacters += 1
            }
        }
        if !deletedIDs.isEmpty {
            try? modelContext.save()
        }
        return report
    }

    // MARK: - 3. Zero-Token Story Timeline Builder

    static func buildStoryTimeline(
        digests: [AICompanionPlotDigest],
        characters: [BookCharacterEntry],
        clues: [ForeshadowingClue]
    ) -> [BookStoryTimelineStage] {
        if !digests.isEmpty {
            let ordered = digests.sorted {
                if $0.startChapterIndex != $1.startChapterIndex { return $0.startChapterIndex < $1.startChapterIndex }
                return $0.endChapterIndex < $1.endChapterIndex
            }
            return ordered.map { digest in
                let range = digest.startChapterIndex...digest.endChapterIndex
                let introChars = characters
                    .filter { range.contains($0.firstSeenChapterIndex) }
                    .sorted { $0.firstSeenChapterIndex < $1.firstSeenChapterIndex }
                let planted = clues.filter { range.contains($0.chapterIndex) }
                let resolved = clues.filter { clue in
                    clue.status == .resolved && clue.resolvedChapterIndex.map { range.contains($0) } == true
                }
                return BookStoryTimelineStage(
                    id: digest.id.uuidString,
                    startChapterIndex: digest.startChapterIndex,
                    endChapterIndex: digest.endChapterIndex,
                    rangeLabel: digest.rangeLabel,
                    summary: digest.summary,
                    introducedCharacters: Array(introChars.prefix(8)),
                    plantedClues: planted,
                    resolvedClues: resolved
                )
            }
        }

        // Fallback when user has characters/clues but no plot digests yet: bucket every 15 chapters.
        let allIndices = characters.map(\.firstSeenChapterIndex) + clues.map(\.chapterIndex)
        guard let maxIdx = allIndices.max() else { return [] }
        let bucketSize = 15
        var stages: [BookStoryTimelineStage] = []
        var start = 0
        while start <= maxIdx {
            let end = min(maxIdx, start + bucketSize - 1)
            let range = start...end
            let introChars = characters.filter { range.contains($0.firstSeenChapterIndex) }
            let planted = clues.filter { range.contains($0.chapterIndex) }
            let resolved = clues.filter { c in
                c.status == .resolved && c.resolvedChapterIndex.map { range.contains($0) } == true
            }
            if !introChars.isEmpty || !planted.isEmpty || !resolved.isEmpty {
                let label = start == end ? "第 \(start + 1) 章" : "第 \(start + 1)–\(end + 1) 章"
                stages.append(
                    BookStoryTimelineStage(
                        id: "bucket-\(start)-\(end)",
                        startChapterIndex: start,
                        endChapterIndex: end,
                        rangeLabel: label,
                        summary: "",
                        introducedCharacters: Array(introChars.prefix(8)),
                        plantedClues: planted,
                        resolvedClues: resolved
                    )
                )
            }
            start += bucketSize
        }
        return stages
    }

    // MARK: - Internal Merge Helpers

    private static func mergeCharacter(
        source: BookCharacterEntry,
        into target: BookCharacterEntry,
        avatarStore: CharacterAvatarStore
    ) {
        target.firstSeenChapterIndex = min(target.firstSeenChapterIndex, source.firstSeenChapterIndex)
        target.lastSeenChapterIndex = max(target.lastSeenChapterIndex, source.lastSeenChapterIndex)
        if source.summary.count > target.summary.count {
            target.summary = source.summary
        } else if !source.summary.isEmpty && !target.summary.contains(source.summary) && target.summary.count < 140 {
            target.summary = "\(target.summary)；\(source.summary)"
        }
        var aliasSet = Set(target.aliasList + source.aliasList + [source.name])
        aliasSet.remove(target.name)
        target.aliases = aliasSet.sorted().joined(separator: "、")
        target.updatedAt = max(target.updatedAt, source.updatedAt)

        // Preserve portrait if the merged duplicate already had a generated avatar.
        if !avatarStore.hasAvatar(for: target.id), let srcImg = avatarStore.avatarImage(for: source.id) {
            _ = avatarStore.saveAvatar(srcImg, for: target.id)
        }
        avatarStore.deleteAvatar(for: source.id)
    }

    private nonisolated static func normalizedIdentityKeys(name: String, aliases: [String]) -> Set<String> {
        var keys = Set<String>()
        let n = normalizedTextKey(name)
        if !n.isEmpty { keys.insert(n) }
        for a in aliases {
            let k = normalizedTextKey(a)
            if k.count >= 2 { keys.insert(k) }
        }
        return keys
    }

    private nonisolated static func normalizedTextKey(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "·", with: "")
            .replacingOccurrences(of: "，", with: "")
            .replacingOccurrences(of: "。", with: "")
            .lowercased()
    }
}
