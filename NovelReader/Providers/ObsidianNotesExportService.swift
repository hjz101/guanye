import Foundation

struct ObsidianExportOptions: Equatable, Sendable {
    var includeYAMLFrontmatter: Bool = true
    var includeHighlightsAndNotes: Bool = true
    var includeForeshadowing: Bool = true
    var includeVocabulary: Bool = true
    var includeCharacters: Bool = true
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

    var totalItemCount: Int {
        notes.count + clues.count + vocabEntries.count + characters.count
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

    /// Packages multiple books as individual `.md` files inside a standard uncompressed ZIP archive
    /// ready to drop directly into an Obsidian Vault.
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

        let zipData = buildStoredZip(entries: entries)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("GuanyeObsidianExports", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmm"
        let url = dir.appendingPathComponent("观页书房笔记-Obsidian-\(formatter.string(from: Date())).zip")
        try zipData.write(to: url, options: .atomic)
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

    // MARK: - Minimal RFC-1952 / PKZIP Stored Archive Writer (Zero External Dependencies)

    nonisolated private static func buildStoredZip(entries: [(name: String, data: Data)]) -> Data {
        var archive = Data()
        var centralDirectory = Data()

        for entry in entries {
            let nameData = Data(entry.name.utf8)
            let content = entry.data
            let crc = crc32(content)
            let localHeaderOffset = UInt32(archive.count)

            // Local file header
            archive.appendLE(UInt32(0x04034B50))
            archive.appendLE(UInt16(20)) // version needed
            archive.appendLE(UInt16(0x0800)) // UTF-8 flag
            archive.appendLE(UInt16(0)) // method: store
            archive.appendLE(UInt16(0)) // mod time
            archive.appendLE(UInt16(0)) // mod date
            archive.appendLE(crc)
            archive.appendLE(UInt32(content.count))
            archive.appendLE(UInt32(content.count))
            archive.appendLE(UInt16(nameData.count))
            archive.appendLE(UInt16(0)) // extra length
            archive.append(nameData)
            archive.append(content)

            // Central directory header
            centralDirectory.appendLE(UInt32(0x02014B50))
            centralDirectory.appendLE(UInt16(20)) // version made by
            centralDirectory.appendLE(UInt16(20)) // version needed
            centralDirectory.appendLE(UInt16(0x0800)) // UTF-8 flag
            centralDirectory.appendLE(UInt16(0)) // method: store
            centralDirectory.appendLE(UInt16(0))
            centralDirectory.appendLE(UInt16(0))
            centralDirectory.appendLE(crc)
            centralDirectory.appendLE(UInt32(content.count))
            centralDirectory.appendLE(UInt32(content.count))
            centralDirectory.appendLE(UInt16(nameData.count))
            centralDirectory.appendLE(UInt16(0))
            centralDirectory.appendLE(UInt16(0))
            centralDirectory.appendLE(UInt16(0))
            centralDirectory.appendLE(UInt16(0))
            centralDirectory.appendLE(UInt32(0))
            centralDirectory.appendLE(localHeaderOffset)
            centralDirectory.append(nameData)
        }

        let cdOffset = UInt32(archive.count)
        let cdSize = UInt32(centralDirectory.count)
        archive.append(centralDirectory)

        // End of central directory record
        archive.appendLE(UInt32(0x06054B50))
        archive.appendLE(UInt16(0))
        archive.appendLE(UInt16(0))
        archive.appendLE(UInt16(entries.count))
        archive.appendLE(UInt16(entries.count))
        archive.appendLE(cdSize)
        archive.appendLE(cdOffset)
        archive.appendLE(UInt16(0))
        return archive
    }

    nonisolated private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                if (crc & 1) != 0 {
                    crc = (crc >> 1) ^ 0xEDB88320
                } else {
                    crc >>= 1
                }
            }
        }
        return ~crc
    }
}

private extension Data {
    nonisolated mutating func appendLE(_ value: UInt16) {
        var v = value.littleEndian
        Swift.withUnsafeBytes(of: &v) { append(contentsOf: $0) }
    }

    nonisolated mutating func appendLE(_ value: UInt32) {
        var v = value.littleEndian
        Swift.withUnsafeBytes(of: &v) { append(contentsOf: $0) }
    }
}
