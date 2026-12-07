import Foundation
import SwiftData

/// Persists a book's 人物志 and enforces the spoiler ceiling on every read.
@MainActor
enum BookCharacterStore {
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
                // New information replaces the old summary; an empty answer never wipes a good one.
                if !draft.summary.isEmpty { entry.summary = draft.summary }
                let aliases = Set(entry.aliasList + draft.aliases + [draft.name]).subtracting([entry.name])
                entry.aliases = aliases.sorted().joined(separator: "、")
                entry.lastSeenChapterIndex = max(entry.lastSeenChapterIndex, chapterIndex)
                entry.firstSeenChapterIndex = min(entry.firstSeenChapterIndex, chapterIndex)
                entry.updatedAt = .now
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
