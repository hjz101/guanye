import Foundation
import SwiftData

/// One character/sect in a book's "人物志", remembered from what the reader has actually read.
///
/// Queries project chapter-scoped history so later summaries and aliases stay behind the reader's
/// current chapter ceiling. The top-level fields retain the latest version for persistence.
@Model
final class BookCharacterEntry {
    #Index<BookCharacterEntry>([\.bookID], [\.bookID, \.firstSeenChapterIndex])

    @Attribute(.unique) var id: UUID
    var bookID: UUID
    var bookTitle: String
    /// Source `Chapter.index` — the same coordinate `Book.lastFinishedChapterIndex` uses.
    var firstSeenChapterIndex: Int
    /// Most recent chapter that mentioned them; always >= `firstSeenChapterIndex`.
    var lastSeenChapterIndex: Int
    var name: String
    /// Identity/affiliation, faction, and relations as one short paragraph — models already write prose.
    var summary: String
    /// Aliases separated by `、`, so one entry can absorb 本名/外号/道号.
    var aliases: String
    var updatedAt: Date
    /// Optional for lightweight migration from archives that only kept the latest information.
    var historyJSON: String? = nil

    init(
        id: UUID = UUID(),
        bookID: UUID,
        bookTitle: String = "",
        firstSeenChapterIndex: Int,
        lastSeenChapterIndex: Int? = nil,
        name: String,
        summary: String = "",
        aliases: String = "",
        updatedAt: Date = .now
    ) {
        self.id = id
        self.bookID = bookID
        self.bookTitle = bookTitle
        self.firstSeenChapterIndex = firstSeenChapterIndex
        self.lastSeenChapterIndex = max(firstSeenChapterIndex, lastSeenChapterIndex ?? firstSeenChapterIndex)
        self.name = name
        self.summary = summary
        self.aliases = aliases
        self.updatedAt = updatedAt
    }

    var aliasList: [String] {
        aliases.split(whereSeparator: { "、,，/|".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}

/// One character extracted by the AI, before it is merged into the store.
struct AICharacterDraft: Equatable, Sendable {
    var name: String
    var summary: String
    var aliases: [String]

    /// Parses the model's line format: `姓名｜身份/关系：说明｜别名: a、b`.
    ///
    /// Deliberately tolerant: models prepend list markers, wrap names in brackets, swap the full-width
    /// `｜` for `|`, and answer in "未提及" prose. Unparseable lines are skipped instead of aborting.
    static func parse(_ raw: String) -> [AICharacterDraft] {
        var drafts: [AICharacterDraft] = []
        // The prompt asks for full-width `｜`, but models answer with either form.
        let normalized = raw.replacingOccurrences(of: "｜", with: "|")
        for rawLine in normalized.split(separator: "\n") {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            while let first = line.first, "-*•·0123456789.、)）# ".contains(first) {
                line.removeFirst()
            }
            line = line.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            let parts = line.split(separator: "|", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count > 1, let rawName = parts.first else { continue }
            let name = rawName.trimmingCharacters(in: CharacterSet(charactersIn: "《》「」【】\"' *"))
            // Require a plausible name: a stray sentence must not become a character entry.
            guard (1...12).contains(name.count), !name.contains("："), !name.contains(":") else { continue }
            guard !name.contains("人物") else { continue }

            var summaryParts: [String] = []
            var aliases: [String] = []
            for part in parts.dropFirst() where !part.isEmpty {
                if part.hasPrefix("别名") || part.hasPrefix("又称") || part.lowercased().hasPrefix("alias") {
                    let value = part.split(separator: ":", maxSplits: 1).count > 1
                        ? String(part.split(separator: ":", maxSplits: 1)[1])
                        : String(part.split(separator: "：", maxSplits: 1).last ?? Substring(part))
                    aliases = value.split(whereSeparator: { "、,，/ ".contains($0) })
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty && $0 != name && $0 != "无" && $0 != "未知" }
                } else {
                    summaryParts.append(part)
                }
            }
            let summary = summaryParts.joined(separator: "；")
            guard !summary.isEmpty || !aliases.isEmpty else { continue }
            drafts.append(AICharacterDraft(name: name, summary: summary, aliases: aliases))
        }
        return drafts
    }
}
