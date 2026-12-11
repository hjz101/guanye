import Foundation

/// Value-type snapshot of a reader highlight/note for deterministic Markdown, HTML, and long-image export.
struct NotesExportEntry: Identifiable, Hashable, Sendable {
    let id: UUID
    let bookID: UUID
    let bookTitle: String
    let author: String
    let chapterIndex: Int
    let chapterTitle: String
    let paragraphIndex: Int
    let excerpt: String
    let note: String
    let highlightColorHex: String
    let createdAt: Date

    var highlightColorLabel: String? {
        guard !highlightColorHex.isEmpty else { return nil }
        return HighlightInkColor.allCases.first(where: { $0.hex.caseInsensitiveCompare(highlightColorHex) == .orderedSame })?.displayName
    }
}

/// Exports book highlights and personal notes as Obsidian/Notion-ready Markdown files (`.md`)
/// or styled self-contained offline archives (`.html`).
enum NotesExportService {
    private static var exportTempRoot: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("NovelReaderNotesExports", isDirectory: true)
    }

    static func makeEntries(from notes: [LocalReaderNote], booksByID: [UUID: Book]) -> [NotesExportEntry] {
        notes.map { note in
            let book = booksByID[note.bookID]
            let title = note.bookTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedTitle = title.isEmpty ? (book?.title ?? "未命名书籍") : title
            return NotesExportEntry(
                id: note.id,
                bookID: note.bookID,
                bookTitle: resolvedTitle,
                author: book?.author ?? "",
                chapterIndex: note.chapterIndex,
                chapterTitle: note.chapterTitle.trimmingCharacters(in: .whitespacesAndNewlines),
                paragraphIndex: note.paragraphIndex,
                excerpt: note.paragraphExcerpt.trimmingCharacters(in: .whitespacesAndNewlines),
                note: note.content.trimmingCharacters(in: .whitespacesAndNewlines),
                highlightColorHex: note.highlightColorHex.trimmingCharacters(in: .whitespacesAndNewlines),
                createdAt: note.createdAt
            )
        }
    }

    static func renderObsidianMarkdown(entries: [NotesExportEntry], generatedAt: Date = .now) -> String {
        guard !entries.isEmpty else { return "" }
        let grouped = Dictionary(grouping: entries, by: \.bookTitle)
        let sortedTitles = grouped.keys.sorted()

        let isoFormatter = DateFormatter()
        isoFormatter.dateFormat = "yyyy-MM-dd HH:mm"
        let dateStamp = isoFormatter.string(from: generatedAt)

        var lines: [String] = [
            "---",
            "title: \"\(yamlEscaped(sortedTitles.count == 1 ? "\(sortedTitles[0]) · 读书笔记" : "观页书房读书笔记"))\"",
            "source: \"观页 NovelReader\"",
            "exported: \"\(dateStamp)\"",
            "notes_count: \(entries.count)",
            "tags:",
            "  - reading-notes",
            "  - guanye",
            "---",
            "",
            sortedTitles.count == 1 ? "# 《\(sortedTitles[0])》读书笔记" : "# 观页书房摘录与批注",
            ""
        ]

        for bookTitle in sortedTitles {
            let bookEntries = sortedInReadingOrder(grouped[bookTitle] ?? [])
            let author = bookEntries.first(where: { !$0.author.isEmpty })?.author ?? ""
            if sortedTitles.count > 1 {
                lines.append(author.isEmpty ? "## 《\(bookTitle)》" : "## 《\(bookTitle)》 · \(author)")
                lines.append("")
            } else if !author.isEmpty {
                lines.append("> 作者：\(author) · 共 \(bookEntries.count) 条摘录与批注")
                lines.append("")
            }

            var lastChapterHeading: String?
            for entry in bookEntries {
                let chapterHeading = entry.chapterTitle.isEmpty ? "第 \(max(1, entry.chapterIndex + 1)) 章" : entry.chapterTitle
                if chapterHeading != lastChapterHeading {
                    lines.append("### \(chapterHeading)")
                    lines.append("")
                    lastChapterHeading = chapterHeading
                }

                var metaParts: [String] = []
                if let ink = entry.highlightColorLabel {
                    metaParts.append("【\(ink)】")
                }
                metaParts.append(isoFormatter.string(from: entry.createdAt))
                lines.append("*\(metaParts.joined(separator: " · "))*")

                if !entry.excerpt.isEmpty {
                    let quoted = entry.excerpt
                        .components(separatedBy: .newlines)
                        .map { "> \($0)" }
                        .joined(separator: "\n")
                    lines.append(quoted)
                }
                if !entry.note.isEmpty {
                    lines.append("")
                    lines.append("- **批注**：\(entry.note)")
                }
                lines.append("")
            }
        }

        return lines.joined(separator: "\n")
    }

    static func renderStandaloneHTML(entries: [NotesExportEntry], generatedAt: Date = .now) -> String {
        guard !entries.isEmpty else { return "" }
        let grouped = Dictionary(grouping: entries, by: \.bookTitle)
        let sortedTitles = grouped.keys.sorted()

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        let exportedStr = formatter.string(from: generatedAt)
        let pageTitle = sortedTitles.count == 1 ? "《\(sortedTitles[0])》读书笔记" : "观页书房摘录与批注"

        var bodyHTML = """
        <header class="hero">
          <div class="badge">观页书房 · 读书笔记归档</div>
          <h1>\(htmlEscaped(pageTitle))</h1>
          <p class="meta">共 \(entries.count) 条摘录与批注 · 导出于 \(htmlEscaped(exportedStr))</p>
        </header>
        """

        for bookTitle in sortedTitles {
            let bookEntries = sortedInReadingOrder(grouped[bookTitle] ?? [])
            let author = bookEntries.first(where: { !$0.author.isEmpty })?.author ?? ""
            bodyHTML += "<section class=\"book\">"
            bodyHTML += "<h2>《\(htmlEscaped(bookTitle))》"
            if !author.isEmpty {
                bodyHTML += " <span class=\"author\">\(htmlEscaped(author))</span>"
            }
            bodyHTML += "</h2>"

            for entry in bookEntries {
                let accent = sanitizedHexColor(entry.highlightColorHex) ?? "#B83D2B"
                let chapterLabel = entry.chapterTitle.isEmpty ? "第 \(max(1, entry.chapterIndex + 1)) 章" : entry.chapterTitle
                bodyHTML += "<article class=\"card\" style=\"--ink-accent:\(accent)\">"
                bodyHTML += "<div class=\"card-meta\">\(htmlEscaped(chapterLabel)) · \(htmlEscaped(formatter.string(from: entry.createdAt)))"
                if let ink = entry.highlightColorLabel {
                    bodyHTML += " · <span class=\"tag\">\(htmlEscaped(ink))</span>"
                }
                bodyHTML += "</div>"
                if !entry.excerpt.isEmpty {
                    bodyHTML += "<blockquote>\(htmlEscaped(entry.excerpt).replacingOccurrences(of: "\n", with: "<br>"))</blockquote>"
                }
                if !entry.note.isEmpty {
                    bodyHTML += "<div class=\"note\"><strong>批注：</strong>\(htmlEscaped(entry.note).replacingOccurrences(of: "\n", with: "<br>"))</div>"
                }
                bodyHTML += "</article>"
            }
            bodyHTML += "</section>"
        }

        return """
        <!doctype html>
        <html lang="zh-Hans">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <title>\(htmlEscaped(pageTitle))</title>
        <style>
          :root { --bg:#f8f5ee; --card:#ffffff; --ink:#221c15; --muted:#75695b; --border:rgba(34,28,21,.08); }
          @media (prefers-color-scheme:dark) {
            :root { --bg:#121316; --card:#1b1d22; --ink:#eceae4; --muted:#9a968e; --border:rgba(255,255,255,.08); }
          }
          body { margin:0; padding:32px 18px 64px; background:var(--bg); color:var(--ink); font-family:"Songti SC","Noto Serif SC",Georgia,serif; line-height:1.75; }
          main { max-width:740px; margin:0 auto; }
          .hero { margin-bottom:28px; padding-bottom:18px; border-bottom:1px solid var(--border); }
          .badge { font:600 12px/1 -apple-system,BlinkMacSystemFont,sans-serif; letter-spacing:.08em; color:#b83d2b; margin-bottom:10px; }
          h1 { margin:0 0 8px; font-size:26px; line-height:1.3; }
          h2 { margin:28px 0 14px; font-size:20px; }
          .author { font-size:14px; font-weight:400; color:var(--muted); margin-left:6px; }
          .meta { margin:0; font:400 13px/1.4 -apple-system,BlinkMacSystemFont,sans-serif; color:var(--muted); }
          .card { background:var(--card); border:1px solid var(--border); border-radius:16px; padding:16px 18px; margin-bottom:14px; }
          .card-meta { font:500 12px/1.4 -apple-system,BlinkMacSystemFont,sans-serif; color:var(--muted); margin-bottom:10px; }
          .tag { color:var(--ink-accent); font-weight:600; }
          blockquote { margin:0; padding-left:12px; border-left:3px solid var(--ink-accent); font-size:15.5px; }
          .note { margin-top:12px; padding:10px 12px; border-radius:10px; background:rgba(128,128,128,.09); font:400 13.5px/1.6 -apple-system,BlinkMacSystemFont,sans-serif; }
        </style>
        </head>
        <body><main>\(bodyHTML)</main></body>
        </html>
        """
    }

    static func writeExportFile(
        content: String,
        filenameBase: String,
        fileExtension: String,
        directory: URL? = nil
    ) throws -> URL {
        let fm = FileManager.default
        let safeBase = sanitizeFilename(filenameBase)
        let folder: URL
        if let directory {
            folder = directory
        } else {
            folder = exportTempRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let dest = folder.appendingPathComponent("\(safeBase).\(fileExtension)")
        try Data(content.utf8).write(to: dest, options: .atomic)
        return dest
    }

    private static func sortedInReadingOrder(_ entries: [NotesExportEntry]) -> [NotesExportEntry] {
        entries.sorted { lhs, rhs in
            if lhs.chapterIndex != rhs.chapterIndex { return lhs.chapterIndex < rhs.chapterIndex }
            if lhs.paragraphIndex != rhs.paragraphIndex { return lhs.paragraphIndex < rhs.paragraphIndex }
            return lhs.createdAt < rhs.createdAt
        }
    }

    private static func sanitizeFilename(_ raw: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let cleaned = raw.components(separatedBy: invalid).joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "观页读书笔记" : String(cleaned.prefix(64))
    }

    private static func yamlEscaped(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")
    }

    private static func htmlEscaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    private static func sanitizedHexColor(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("#"), trimmed.count == 7 else { return nil }
        let hexChars = CharacterSet(charactersIn: "0123456789abcdefABCDEF")
        guard trimmed.dropFirst().unicodeScalars.allSatisfy({ hexChars.contains($0) }) else { return nil }
        return trimmed
    }
}
