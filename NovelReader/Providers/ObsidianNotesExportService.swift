import Foundation
import ZIPFoundation

struct ObsidianExportOptions: Equatable, Sendable {
    var includeYAMLFrontmatter: Bool = true
    var includeHighlightsAndNotes: Bool = true
    var includeForeshadowing: Bool = true
    var includeVocabulary: Bool = true
    var includeCharacters: Bool = true
    var includeAICompanionMemory: Bool = true
    var tagPrefix: String = "reading/guanye"
}

struct ObsidianBookExportPayload: Sendable {
    let bookID: UUID
    let title: String
    let author: String
    let statusLabel: String
    let progressPercent: Int
    let shelfGroup: String
    let notes: [NoteItem]
    let clues: [ForeshadowingClue]
    let vocabEntries: [VocabularyEntry]
    let characters: [CharacterItem]
    var plotDigests: [PlotDigestItem] = []
    var worldbuilding: [WorldbuildingItem] = []
    var aiHighlights: [AIHighlightItem] = []

    struct NoteItem: Sendable {
        let chapterTitle: String
        let excerpt: String
        let content: String
        let createdAt: Date
    }

    struct CharacterItem: Sendable {
        let name: String
        let aliases: String
        let summary: String
    }

    struct PlotDigestItem: Sendable {
        let rangeLabel: String
        let summary: String
    }

    struct WorldbuildingItem: Sendable {
        let categoryName: String
        let name: String
        let summary: String
    }

    struct AIHighlightItem: Sendable {
        let title: String
        let question: String
        let answer: String
    }

    var totalItemCount: Int {
        notes.count + clues.count + vocabEntries.count + characters.count + plotDigests.count + worldbuilding.count + aiHighlights.count
    }
}

enum ObsidianNotesExportService {
    nonisolated static func renderBookMarkdown(
        payload: ObsidianBookExportPayload,
        options: ObsidianExportOptions
    ) -> String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withFullDate]
        let dateStr = iso.string(from: Date())

        let noteFormatter = DateFormatter()
        noteFormatter.dateFormat = "yyyy-MM-dd HH:mm"

        var lines: [String] = []

        if options.includeYAMLFrontmatter {
            let cleanTag = options.tagPrefix
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
            var tags: [String] = []
            if !cleanTag.isEmpty { tags.append(cleanTag) }
            if !payload.shelfGroup.isEmpty { tags.append(payload.shelfGroup) }

            lines.append("---")
            lines.append("title: \"\(escapeYAML(payload.title))\"")
            lines.append("author: \"\(escapeYAML(payload.author.isEmpty ? "佚名" : payload.author))\"")
            lines.append("status: \"\(escapeYAML(payload.statusLabel))\"")
            lines.append("progress: \(payload.progressPercent)%")
            lines.append("updated: \(dateStr)")
            lines.append("source: \"观页 Guanye\"")
            if !tags.isEmpty {
                lines.append("tags:")
                for t in tags {
                    lines.append("  - \(t)")
                }
            }
            lines.append("---")
            lines.append("")
        }

        lines.append("# 《\(payload.title)》读书笔记")
        lines.append("")
        lines.append("> 作者：\(payload.author.isEmpty ? "佚名" : payload.author) ｜ 状态：\(payload.statusLabel) ｜ 进度：\(payload.progressPercent)%")
        lines.append("")

        if options.includeHighlightsAndNotes && !payload.notes.isEmpty {
            lines.append("## 划线摘录与批注（\(payload.notes.count)）")
            lines.append("")
            for note in payload.notes {
                let meta = [note.chapterTitle, noteFormatter.string(from: note.createdAt)]
                    .filter { !$0.isEmpty }
                    .joined(separator: " · ")
                if !meta.isEmpty {
                    lines.append("### \(meta)")
                }
                if !note.excerpt.isEmpty {
                    lines.append("> \(note.excerpt)")
                }
                if !note.content.isEmpty {
                    lines.append("- **批注**：\(note.content)")
                }
                lines.append("")
            }
        }

        if options.includeForeshadowing && !payload.clues.isEmpty {
            lines.append("## 伏笔与线索追踪（\(payload.clues.count)）")
            lines.append("")
            for clue in payload.clues {
                let box = clue.status == .resolved ? "[x]" : "[ ]"
                lines.append("- \(box) **[\(clue.category.displayName)]** \(clue.chapterTitle)：\(clue.note)")
                if !clue.excerpt.isEmpty {
                    lines.append("  > \(clue.excerpt)")
                }
                if clue.status == .resolved, let resolvedTitle = clue.resolvedChapterTitle {
                    let extra = clue.resolvedNote.isEmpty ? "" : "（\(clue.resolvedNote)）"
                    lines.append("  - 回收节点：\(resolvedTitle)\(extra)")
                }
            }
            lines.append("")
        }

        if options.includeCharacters && !payload.characters.isEmpty {
            lines.append("## 人物志（\(payload.characters.count)）")
            lines.append("")
            for ch in payload.characters {
                let aliasText = ch.aliases.isEmpty ? "" : "（别名：\(ch.aliases)）"
                lines.append("- **\(ch.name)**\(aliasText)：\(ch.summary)")
            }
            lines.append("")
        }

        if options.includeVocabulary && !payload.vocabEntries.isEmpty {
            lines.append("## 生词本（\(payload.vocabEntries.count)）")
            lines.append("")
            for entry in payload.vocabEntries {
                let box = entry.isMastered ? "[x]" : "[ ]"
                lines.append("- \(box) **\(entry.word)** — \(entry.translation.isEmpty ? "待补充释义" : entry.translation)")
                if !entry.contextSentence.isEmpty {
                    lines.append("  > \(entry.contextSentence)")
                }
            }
            lines.append("")
        }

        if options.includeAICompanionMemory {
            if !payload.plotDigests.isEmpty {
                lines.append("## AI 阶段剧情脉络（\(payload.plotDigests.count)）")
                lines.append("")
                for digest in payload.plotDigests {
                    lines.append("- **\(digest.rangeLabel)**：\(digest.summary)")
                }
                lines.append("")
            }
            if !payload.worldbuilding.isEmpty {
                lines.append("## 世界观设定集（\(payload.worldbuilding.count)）")
                lines.append("")
                for entry in payload.worldbuilding {
                    lines.append("- **[\(entry.categoryName)] \(entry.name)**：\(entry.summary)")
                }
                lines.append("")
            }
            if !payload.aiHighlights.isEmpty {
                lines.append("## AI 伴读精选问答（\(payload.aiHighlights.count)）")
                lines.append("")
                for qa in payload.aiHighlights {
                    lines.append("### \(qa.title)")
                    if !qa.question.isEmpty {
                        lines.append("> 问：\(qa.question)")
                    }
                    lines.append("")
                    lines.append(qa.answer)
                    lines.append("")
                }
            }
        }

        return lines.joined(separator: "\n")
    }

    nonisolated static func writeSingleMarkdownFile(
        content: String,
        filenameBase: String
    ) throws -> URL {
        let safeBase = sanitizeFilename(filenameBase)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("GuanyeObsidianExports", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("\(safeBase).md")
        try Data(content.utf8).write(to: url, options: .atomic)
        return url
    }

    /// Packages multiple books as individual `.md` files inside a standard ZIP archive
    /// using `ZIPFoundation.Archive`, ready to drop directly into an Obsidian Vault.
    nonisolated static func writeVaultZipArchive(
        payloads: [ObsidianBookExportPayload],
        options: ObsidianExportOptions
    ) throws -> URL {
        var entries: [(name: String, data: Data)] = []
        var usedNames = Set<String>()
        for payload in payloads {
            let md = renderBookMarkdown(payload: payload, options: options)
            var base = sanitizeFilename(payload.title)
            if usedNames.contains(base) {
                base += "-\(payload.bookID.uuidString.prefix(4))"
            }
            usedNames.insert(base)
            entries.append((name: "GuanyeNotes/\(base).md", data: Data(md.utf8)))
        }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("GuanyeObsidianExports", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmm"
        let url = dir.appendingPathComponent("观页书房笔记-Obsidian-\(formatter.string(from: Date())).zip")
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }

        let archive = try Archive(url: url, accessMode: .create)
        for entry in entries {
            try archive.addEntry(
                with: entry.name,
                type: .file,
                uncompressedSize: Int64(entry.data.count),
                compressionMethod: .deflate
            ) { position, size in
                let start = Int(position)
                let end = min(entry.data.count, start + size)
                return entry.data.subdata(in: start..<end)
            }
        }
        return url
    }

    nonisolated private static func sanitizeFilename(_ raw: String) -> String {
        let cleaned = raw
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "\\", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "观页读书笔记" : cleaned
    }

    nonisolated private static func escapeYAML(_ text: String) -> String {
        text.replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")
    }
}
