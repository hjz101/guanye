import Foundation
import Observation

struct ChapterStudyNoteRecord: Codable, Equatable, Sendable {
    let chapterIndex: Int
    var chapterTitle: String
    var markdown: String
    var updatedAt: Date
}

/// Side-table Markdown study notes store persisted per book at `Documents/StudyNotes/<bookID>.json`.
@Observable
@MainActor
final class ChapterStudyNotesStore {
    static let shared = ChapterStudyNotesStore()
    static let didAppendExcerptNotification = Notification.Name("NovelReader.ChapterStudyNotesStore.didAppendExcerpt")

    private let baseDirectory: URL
    private var cache: [UUID: [Int: ChapterStudyNoteRecord]] = [:]

    init(baseDirectory: URL? = nil) {
        if let baseDirectory {
            self.baseDirectory = baseDirectory
        } else {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.baseDirectory = docs.appendingPathComponent("StudyNotes", isDirectory: true)
        }
    }

    func markdown(for bookID: UUID, chapterIndex: Int) -> String {
        loadBookNotesIfNeeded(bookID)[chapterIndex]?.markdown ?? ""
    }

    func allNotes(for bookID: UUID) -> [ChapterStudyNoteRecord] {
        loadBookNotesIfNeeded(bookID).values
            .filter { !$0.markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { $0.chapterIndex < $1.chapterIndex }
    }

    func saveMarkdown(
        _ markdown: String,
        for bookID: UUID,
        chapterIndex: Int,
        chapterTitle: String
    ) {
        var map = loadBookNotesIfNeeded(bookID)
        let trimmed = markdown.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            map.removeValue(forKey: chapterIndex)
        } else {
            map[chapterIndex] = ChapterStudyNoteRecord(
                chapterIndex: chapterIndex,
                chapterTitle: chapterTitle.isEmpty ? "第 \(chapterIndex + 1) 章" : chapterTitle,
                markdown: markdown,
                updatedAt: .now
            )
        }
        cache[bookID] = map
        persist(map, for: bookID)
    }

    /// Appends a Markdown blockquote excerpt to the chapter study note and notifies open companion panes.
    func appendQuotedExcerpt(
        _ excerpt: String,
        for bookID: UUID,
        chapterIndex: Int,
        chapterTitle: String
    ) {
        let cleaned = excerpt
            .replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        let quotedLines = cleaned
            .components(separatedBy: "\n")
            .map { "> \($0)" }
            .joined(separator: "\n")
        let existing = markdown(for: bookID, chapterIndex: chapterIndex)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let combined = existing.isEmpty ? "\(quotedLines)\n\n" : "\(existing)\n\n\(quotedLines)\n\n"
        saveMarkdown(combined, for: bookID, chapterIndex: chapterIndex, chapterTitle: chapterTitle)
        NotificationCenter.default.post(
            name: Self.didAppendExcerptNotification,
            object: nil,
            userInfo: ["bookID": bookID, "chapterIndex": chapterIndex]
        )
    }

    func exportAllMarkdown(for bookID: UUID, bookTitle: String) -> String {
        let notes = allNotes(for: bookID)
        guard !notes.isEmpty else { return "" }
        var lines: [String] = ["# 《\(bookTitle)》研读笔记", ""]
        for record in notes {
            lines.append("## \(record.chapterTitle)")
            lines.append("")
            lines.append(record.markdown.trimmingCharacters(in: .whitespacesAndNewlines))
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    func removeBook(_ bookID: UUID) {
        cache.removeValue(forKey: bookID)
        try? FileManager.default.removeItem(at: fileURL(for: bookID))
    }

    func exportAllBooksBundleData() -> Data {
        var bundle: [String: [ChapterStudyNoteRecord]] = [:]
        if let files = try? FileManager.default.contentsOfDirectory(at: baseDirectory, includingPropertiesForKeys: nil) {
            for file in files where file.pathExtension == "json" {
                let key = file.deletingPathExtension().lastPathComponent
                if let data = try? Data(contentsOf: file),
                   let records = try? JSONDecoder().decode([ChapterStudyNoteRecord].self, from: data),
                   !records.isEmpty {
                    bundle[key] = records
                }
            }
        }
        for (bookID, map) in cache where !map.isEmpty {
            bundle[bookID.uuidString] = map.values.sorted { $0.chapterIndex < $1.chapterIndex }
        }
        return (try? JSONEncoder().encode(bundle)) ?? Data("{}".utf8)
    }

    func restoreFromBackupBundleData(_ data: Data) {
        guard let bundle = try? JSONDecoder().decode([String: [ChapterStudyNoteRecord]].self, from: data) else {
            return
        }
        for (bookKey, records) in bundle {
            guard let bookID = UUID(uuidString: bookKey) else { continue }
            var map = loadBookNotesIfNeeded(bookID)
            for rec in records where !rec.markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if let existing = map[rec.chapterIndex], existing.updatedAt > rec.updatedAt {
                    continue
                }
                map[rec.chapterIndex] = rec
            }
            cache[bookID] = map
            persist(map, for: bookID)
        }
    }

    private func loadBookNotesIfNeeded(_ bookID: UUID) -> [Int: ChapterStudyNoteRecord] {
        if let existing = cache[bookID] {
            return existing
        }
        let url = fileURL(for: bookID)
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([ChapterStudyNoteRecord].self, from: data) else {
            cache[bookID] = [:]
            return [:]
        }
        let map = Dictionary(uniqueKeysWithValues: decoded.map { ($0.chapterIndex, $0) })
        cache[bookID] = map
        return map
    }

    private func persist(_ map: [Int: ChapterStudyNoteRecord], for bookID: UUID) {
        let url = fileURL(for: bookID)
        do {
            try FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
            let sorted = map.values.sorted { $0.chapterIndex < $1.chapterIndex }
            let data = try JSONEncoder().encode(sorted)
            try data.write(to: url, options: .atomic)
        } catch {
            // Non-fatal persistence failure; keep in-memory cache intact
        }
    }

    private func fileURL(for bookID: UUID) -> URL {
        baseDirectory.appendingPathComponent("\(bookID.uuidString).json")
    }
}
