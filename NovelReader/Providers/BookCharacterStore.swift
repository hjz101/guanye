import Foundation
import SwiftData

/// Persists a book's 人物志 and enforces the spoiler ceiling on every read.
@MainActor
enum BookCharacterStore {
    private struct Version: Codable {
        let chapterIndex: Int
        let name: String
        var summary: String
        var aliases: [String]
        var updatedAt: Date
    }

    /// Merges AI-extracted characters into the store without ever moving `firstSeenChapterIndex` later.
    ///
    /// Matching is by name or by any alias, so "韩立" and "韩跑跑" update one row instead of two.
    /// Returns the number of rows inserted (updated rows are not counted).
    @discardableResult
    static func merge(
        _ drafts: [AICharacterDraft],
        bookID: UUID,
        bookTitle: String,
        chapterIndex: Int,
        into context: ModelContext
    ) throws -> Int {
        guard !drafts.isEmpty else { return 0 }
        let existing = (try? context.fetch(
            FetchDescriptor<BookCharacterEntry>(predicate: #Predicate { $0.bookID == bookID })
        )) ?? []

        // Index every known name and alias once; drafts arrive as a flat list, so this stays linear.
        var byKey: [String: BookCharacterEntry] = [:]
        for entry in existing {
            byKey[key(entry.name)] = entry
            for alias in entry.aliasList { byKey[key(alias)] = entry }
        }

        var inserted = 0
        for draft in drafts {
            let nameKey = key(draft.name)
            var match = byKey[nameKey]
            if match == nil {
                for alias in draft.aliases {
                    if let found = byKey[key(alias)] { match = found; break }
                }
            }

            if let entry = match {
                try record(draft, at: chapterIndex, for: entry)
                byKey[nameKey] = entry
                for alias in draft.aliases { byKey[key(alias)] = entry }
            } else {
                let entry = BookCharacterEntry(
                    bookID: bookID,
                    bookTitle: bookTitle,
                    firstSeenChapterIndex: chapterIndex,
                    lastSeenChapterIndex: chapterIndex,
                    name: draft.name,
                    summary: draft.summary,
                    aliases: draft.aliases.joined(separator: "、")
                )
                try record(draft, at: chapterIndex, for: entry)
                context.insert(entry)
                inserted += 1
                byKey[nameKey] = entry
                for alias in draft.aliases { byKey[key(alias)] = entry }
            }
        }
        return inserted
    }

    /// Entries the reader has actually reached at `chapterIndex`. Sorted by most recent appearance.
    static func entries(
        bookID: UUID,
        throughChapterIndex chapterIndex: Int,
        in context: ModelContext
    ) -> [BookCharacterEntry] {
        let all = (try? context.fetch(
            FetchDescriptor<BookCharacterEntry>(
                predicate: #Predicate { $0.bookID == bookID },
                sortBy: [SortDescriptor(\.lastSeenChapterIndex, order: .reverse), SortDescriptor(\.name)]
            )
        )) ?? []
        return all.filter { $0.firstSeenChapterIndex <= chapterIndex }
            .compactMap { projection(of: $0, through: chapterIndex) }
            .sorted { lhs, rhs in
                lhs.lastSeenChapterIndex == rhs.lastSeenChapterIndex
                    ? lhs.name < rhs.name : lhs.lastSeenChapterIndex > rhs.lastSeenChapterIndex
            }
    }

    private static func versions(for entry: BookCharacterEntry) -> [Version] {
        if let json = entry.historyJSON, let data = json.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([Version].self, from: data), !decoded.isEmpty {
            return decoded
        }
        // A legacy summary was only known to be valid at its last update. Inventing an earlier
        // version here would make a migration itself reveal later information.
        return [Version(chapterIndex: entry.lastSeenChapterIndex, name: entry.name,
            summary: entry.summary, aliases: entry.aliasList, updatedAt: entry.updatedAt)]
    }

    private static func record(_ draft: AICharacterDraft, at chapterIndex: Int, for entry: BookCharacterEntry) throws {
        var history = versions(for: entry)
        if let index = history.firstIndex(where: { $0.chapterIndex == chapterIndex }) {
            if !draft.summary.isEmpty { history[index].summary = draft.summary }
            history[index].aliases = Set(history[index].aliases + draft.aliases + [draft.name])
                .subtracting([history[index].name]).sorted()
            history[index].updatedAt = .now
        } else {
            let name = history.filter { $0.chapterIndex <= chapterIndex }
                .min { $0.chapterIndex < $1.chapterIndex }?.name ?? draft.name
            history.append(Version(chapterIndex: chapterIndex, name: name, summary: draft.summary,
                aliases: Set(draft.aliases + [draft.name]).subtracting([name]).sorted(), updatedAt: .now))
        }
        history.sort { $0.chapterIndex < $1.chapterIndex }
        entry.historyJSON = String(decoding: try JSONEncoder().encode(history), as: UTF8.self)
        entry.firstSeenChapterIndex = min(entry.firstSeenChapterIndex, chapterIndex)
        entry.lastSeenChapterIndex = max(entry.lastSeenChapterIndex, chapterIndex)
        if let latest = projection(of: entry, through: entry.lastSeenChapterIndex) {
            entry.name = latest.name
            entry.summary = latest.summary
            entry.aliases = latest.aliases
        }
        entry.updatedAt = .now
    }

    /// An uninserted projection keeps historical reads from mutating the persistent latest record.
    private static func projection(of entry: BookCharacterEntry, through chapterIndex: Int) -> BookCharacterEntry? {
        let history = versions(for: entry).filter { $0.chapterIndex <= chapterIndex }
            .sorted { $0.chapterIndex < $1.chapterIndex }
        guard let first = history.first, let last = history.last else { return nil }
        let name = first.name
        var summary = ""
        var aliases = Set<String>()
        for version in history {
            if !version.summary.isEmpty { summary = version.summary }
            aliases.formUnion(version.aliases + [version.name])
        }
        let projected = BookCharacterEntry(id: entry.id, bookID: entry.bookID, bookTitle: entry.bookTitle,
            firstSeenChapterIndex: entry.firstSeenChapterIndex,
            lastSeenChapterIndex: last.chapterIndex,
            name: name, summary: summary, aliases: aliases.subtracting([name]).sorted().joined(separator: "、"),
            updatedAt: last.updatedAt)
        projected.historyJSON = (try? JSONEncoder().encode(history)).flatMap { String(data: $0, encoding: .utf8) }
        return projected
    }

    /// Chronological spoiler-capped appearance timeline (`chapterIndex <= throughChapterIndex`).
    static func timeline(
        for entry: BookCharacterEntry,
        throughChapterIndex chapterIndex: Int
    ) -> [CharacterTimelineMilestone] {
        versions(for: entry)
            .filter { $0.chapterIndex <= chapterIndex }
            .sorted { $0.chapterIndex < $1.chapterIndex }
            .map { v in
                CharacterTimelineMilestone(
                    chapterIndex: v.chapterIndex,
                    name: v.name,
                    summary: v.summary,
                    aliases: v.aliases
                )
            }
    }

    static func deleteAll(bookID: UUID, in context: ModelContext) throws {
        let entries = (try? context.fetch(
            FetchDescriptor<BookCharacterEntry>(predicate: #Predicate { $0.bookID == bookID })
        )) ?? []
        for entry in entries { context.delete(entry) }
    }

    /// Name/alias matching key. Case- and whitespace-insensitive so "Abel" and "abel " merge.
    private static func key(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

extension BookCharacterStore {
    /// Prompt that asks for the line format `AICharacterDraft.parse` understands.
    static func extractionPrompt(
        bookTitle: String,
        throughChapterIndex chapterIndex: Int,
        contextExcerpt: String,
        existing: [BookCharacterEntry]
    ) -> (system: String, user: String) {
        let system = """
        你是「观页」书房的人物志整理助手。严格只依据提供的已读正文，不得编造或推断尚未读到的剧情与人物结局。
        输出格式：每行一个条目，字段用全角竖线「｜」分隔：
        姓名｜身份与关系：一句话说明（身份、阵营、与主角关系、近期动向）｜别名：别名1、别名2
        只要正文中有名有姓或明确指代的角色。别名未知时省略最后一栏。不确定的信息写「目前不详」。不要输出任何解释、标题或编号。
        """
        let existingList = existing.isEmpty
            ? "（暂无已知人物）"
            : existing.map { "\($0.name)：\($0.summary)" }.joined(separator: "\n")
        let user = """
        书名：《\(bookTitle)》
        已读范围：截至第 \(chapterIndex + 1) 章
        已有档案（请在理解的基础上补充或修正，不要重复新建）：
        \(existingList)

        --- 已读正文参考（已截断防剧透） ---
        \(String(contextExcerpt.prefix(10000)))
        """
        return (system, user)
    }
}
