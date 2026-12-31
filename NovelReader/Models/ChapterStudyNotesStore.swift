import Foundation
import Observation

struct ChapterStudyNoteRecord: Codable, Equatable, Sendable {
    let chapterIndex: Int
    var chapterTitle: String
    var markdown: String
    var updatedAt: Date
}

/// Side-table Markdown study notes store persisted per book at `Application Support/StudyNotes/<bookID>.json`.
@Observable
@MainActor
final class ChapterStudyNotesStore {
    static let shared = ChapterStudyNotesStore()
    static let didAppendExcerptNotification = Notification.Name("NovelReader.ChapterStudyNotesStore.didAppendExcerpt")

    private let baseDirectory: URL
    private var cache: [UUID: [Int: ChapterStudyNoteRecord]] = [:]

    init(baseDirectory: URL? = nil, legacyDirectory: URL? = nil) {
        let fm = FileManager.default
        if let baseDirectory {
            self.baseDirectory = baseDirectory
            if let legacyDirectory {
                Self.migrateLegacyDirectoryIfNeeded(from: legacyDirectory, to: baseDirectory, fileManager: fm)
            }
        } else {
            let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fm.temporaryDirectory
            let targetDir = appSupport.appendingPathComponent("StudyNotes", isDirectory: true)
            self.baseDirectory = targetDir
            if let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first {
                let legacyDir = legacyDirectory ?? docs.appendingPathComponent("StudyNotes", isDirectory: true)
                Self.migrateLegacyDirectoryIfNeeded(from: legacyDir, to: targetDir, fileManager: fm)
            }
        }
    }

    private static func migrateLegacyDirectoryIfNeeded(
        from legacyDir: URL,
        to targetDir: URL,
        fileManager fm: FileManager
    ) {
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: legacyDir.path, isDirectory: &isDir), isDir.boolValue,
              legacyDir.standardizedFileURL.path != targetDir.standardizedFileURL.path else {
            return
        }
        if !fm.fileExists(atPath: targetDir.path) {
            try? fm.createDirectory(at: targetDir.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? fm.moveItem(at: legacyDir, to: targetDir)) != nil {
                return
            }
        }
        try? fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
        guard let entries = try? fm.contentsOfDirectory(at: legacyDir, includingPropertiesForKeys: nil) else {
            return
        }
        var allMigrated = true
        for legacyFile in entries {
            let destFile = targetDir.appendingPathComponent(legacyFile.lastPathComponent)
            if !fm.fileExists(atPath: destFile.path) {
                if (try? fm.moveItem(at: legacyFile, to: destFile)) == nil {
                    if (try? fm.copyItem(at: legacyFile, to: destFile)) != nil {
                        try? fm.removeItem(at: legacyFile)
                    } else {
                        allMigrated = false
                    }
                }
            } else if legacyFile.pathExtension.lowercased() == "json",
                      let legacyData = try? Data(contentsOf: legacyFile),
                      let legacyRecords = try? JSONDecoder().decode([ChapterStudyNoteRecord].self, from: legacyData) {
                let currentRecords = (try? Data(contentsOf: destFile))
                    .flatMap { try? JSONDecoder().decode([ChapterStudyNoteRecord].self, from: $0) } ?? []
                var merged = Dictionary(uniqueKeysWithValues: currentRecords.map { ($0.chapterIndex, $0) })
                for rec in legacyRecords {
                    if let cur = merged[rec.chapterIndex], cur.updatedAt >= rec.updatedAt {
                        continue
                    }
                    merged[rec.chapterIndex] = rec
                }
                let sorted = merged.values.sorted { $0.chapterIndex < $1.chapterIndex }
                if let encoded = try? JSONEncoder().encode(sorted),
                   (try? encoded.write(to: destFile, options: .atomic)) != nil {
                    try? fm.removeItem(at: legacyFile)
                } else {
                    allMigrated = false
                }
            } else {
                try? fm.removeItem(at: legacyFile)
            }
        }
        if allMigrated {
            try? fm.removeItem(at: legacyDir)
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

    func restoreFromBackupBundleData(_ data: Data, bookIDMapping: [UUID: UUID] = [:]) {
        guard let bundle = try? JSONDecoder().decode([String: [ChapterStudyNoteRecord]].self, from: data) else {
            return
        }
        for bookKey in bundle.keys.sorted() {
            guard let oldBookID = UUID(uuidString: bookKey),
                  let records = bundle[bookKey] else { continue }
            let targetBookID = bookIDMapping[oldBookID] ?? oldBookID
            var map = loadBookNotesIfNeeded(targetBookID)
            for rec in records where !rec.markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if let existing = map[rec.chapterIndex], existing.updatedAt > rec.updatedAt {
                    continue
                }
                map[rec.chapterIndex] = rec
            }
            cache[targetBookID] = map
            persist(map, for: targetBookID)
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
