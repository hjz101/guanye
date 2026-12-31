import Foundation
import SwiftData

/// Copyright-safe shareable AI Companion archive package (`.guanyearchive`).
/// Contains ONLY reader-generated / AI-structured knowledge (characters, portraits, clues, worldbuilding, digests)
/// with chapter-index spoiler ceilings intact — NEVER any copyrighted book body text.
struct GuanyeBookArchivePackage: Codable, Sendable {
    static let currentSchemaVersion = 1

    var schemaVersion: Int = GuanyeBookArchivePackage.currentSchemaVersion
    var formatMarker: String = "guanye.book.archive.v1"
    var bookTitle: String
    var bookAuthor: String
    var exportedThroughChapterIndex: Int
    var exportedAt: Date
    var characters: [BookCharacterBackupDTO]
    var characterAvatarsBase64: [String: String]
    var clues: [ForeshadowingClue]
    var worldbuilding: [WorldbuildingEntry]
    var digests: [AICompanionPlotDigest]
}

struct GuanyeBookArchiveImportOutcome: Sendable, Equatable {
    let bookTitle: String
    let matchedBookID: UUID
    let importedCharacters: Int
    let importedAvatars: Int
    let importedClues: Int
    let importedWorldbuilding: Int
    let importedDigests: Int

    var summaryMessage: String {
        var parts: [String] = []
        if importedCharacters > 0 { parts.append("\(importedCharacters) 人物") }
        if importedAvatars > 0 { parts.append("\(importedAvatars) 头像") }
        if importedClues > 0 { parts.append("\(importedClues) 伏笔") }
        if importedWorldbuilding > 0 { parts.append("\(importedWorldbuilding) 设定") }
        if importedDigests > 0 { parts.append("\(importedDigests) 摘要") }
        let detail = parts.isEmpty ? "已是最新" : parts.joined(separator: " · ")
        return "已导入《\(bookTitle)》防剧透伴读档案（\(detail)），自动按你的当前进度锁定防剧透"
    }
}

enum GuanyeBookArchiveError: LocalizedError {
    case invalidPackage
    case emptyArchive
    case matchingBookNotFound(String)

    var errorDescription: String? {
        switch self {
        case .invalidPackage: return "无法识别该伴读档案包格式"
        case .emptyArchive: return "本书暂无可导出的 AI 伴读档案数据"
        case .matchingBookNotFound(let title):
            return "书架中尚未找到《\(title)》，请先将该书加入书架后再导入其伴读档案"
        }
    }
}

@MainActor
enum AICompanionArchivePackageService {

    /// Exports a self-contained, spoiler-indexed `.guanyearchive` file for sharing with friends.
    static func exportPackage(
        for book: Book,
        throughChapterIndex: Int,
        modelContext: ModelContext,
        memoryStore: AICompanionMemoryStore = .shared,
        clueStore: ForeshadowingStore = .shared,
        codexStore: WorldbuildingCodexStore = .shared,
        avatarStore: CharacterAvatarStore = .shared
    ) throws -> URL {
        let bookID = book.id
        let chars = BookCharacterStore.entries(
            bookID: bookID,
            throughChapterIndex: max(0, throughChapterIndex),
            in: modelContext
        )
        let charDTOs = chars.map {
            BookCharacterBackupDTO(
                id: $0.id,
                bookID: $0.bookID,
                bookTitle: $0.bookTitle,
                firstSeenChapterIndex: $0.firstSeenChapterIndex,
                lastSeenChapterIndex: $0.lastSeenChapterIndex,
                name: $0.name,
                summary: $0.summary,
                aliases: $0.aliases,
                updatedAt: $0.updatedAt,
                historyJSON: $0.historyJSON
            )
        }

        // Export portraits only for the exported characters (capped at 4 MB for fast AirDrop/WeChat sharing)
        var avatarsBase64: [String: String] = [:]
        var totalAvatarBytes = 0
        for entry in chars {
            guard let img = avatarStore.avatarImage(for: entry.id),
                  let data = img.jpegData(compressionQuality: 0.82),
                  totalAvatarBytes + data.count <= 4 * 1024 * 1024 else { continue }
            avatarsBase64[entry.id.uuidString] = data.base64EncodedString()
            totalAvatarBytes += data.count
        }

        let clues = clueStore.clues(for: bookID).filter { $0.chapterIndex <= throughChapterIndex }
        let codex = codexStore.entries(for: bookID, throughChapterIndex: max(0, throughChapterIndex))
        let digests = memoryStore.digests(for: bookID, throughChapterIndex: max(0, throughChapterIndex))

        guard !charDTOs.isEmpty || !clues.isEmpty || !codex.isEmpty || !digests.isEmpty else {
            throw GuanyeBookArchiveError.emptyArchive
        }

        let package = GuanyeBookArchivePackage(
            bookTitle: book.title,
            bookAuthor: book.author,
            exportedThroughChapterIndex: max(0, throughChapterIndex),
            exportedAt: Date(),
            characters: charDTOs,
            characterAvatarsBase64: avatarsBase64,
            clues: clues,
            worldbuilding: codex,
            digests: digests
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(package)

        let safeTitle = book.title
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        let filename = "\(safeTitle.isEmpty ? "观页" : safeTitle)-AI伴读档案.guanyearchive"
        let outURL = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
        try data.write(to: outURL, options: [.atomic])
        return outURL
    }

    static func decodePackage(from data: Data) throws -> GuanyeBookArchivePackage {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let pkg = try? decoder.decode(GuanyeBookArchivePackage.self, from: data),
              pkg.formatMarker == "guanye.book.archive.v1" else {
            throw GuanyeBookArchiveError.invalidPackage
        }
        return pkg
    }

    /// Imports a `.guanyearchive` package and merges all knowledge onto the matching local bookshelf book
    /// while preserving every item's chapter index so the recipient's own reading progress strictly blocks spoilers.
    @discardableResult
    static func importPackage(
        from data: Data,
        modelContext: ModelContext,
        targetBookID: UUID? = nil,
        memoryStore: AICompanionMemoryStore = .shared,
        clueStore: ForeshadowingStore = .shared,
        codexStore: WorldbuildingCodexStore = .shared,
        avatarStore: CharacterAvatarStore = .shared
    ) throws -> GuanyeBookArchiveImportOutcome {
        let pkg = try decodePackage(from: data)
        let books = (try? modelContext.fetch(FetchDescriptor<Book>())) ?? []

        let matchedBook: Book?
        if let targetBookID {
            matchedBook = books.first(where: { $0.id == targetBookID })
        } else {
            let normTitle = normalizeTitle(pkg.bookTitle)
            matchedBook = books.first(where: { normalizeTitle($0.title) == normTitle })
                ?? books.first(where: {
                    let t = normalizeTitle($0.title)
                    return !t.isEmpty && (t.contains(normTitle) || normTitle.contains(t))
                })
        }
        guard let book = matchedBook else {
            throw GuanyeBookArchiveError.matchingBookNotFound(pkg.bookTitle)
        }
        let localBookID = book.id

        // 1. Merge characters (map old character IDs -> local character IDs so portraits attach cleanly)
        let existingChars = (try? modelContext.fetch(
            FetchDescriptor<BookCharacterEntry>(predicate: #Predicate { $0.bookID == localBookID })
        )) ?? []
        var importedChars = 0
        var charIDMap: [String: UUID] = [:]
        for dto in pkg.characters {
            if let existing = existingChars.first(where: { $0.name == dto.name || $0.id == dto.id }) {
                charIDMap[dto.id.uuidString] = existing.id
                if dto.summary.count > existing.summary.count {
                    existing.summary = dto.summary
                }
                existing.firstSeenChapterIndex = min(existing.firstSeenChapterIndex, dto.firstSeenChapterIndex)
                existing.lastSeenChapterIndex = max(existing.lastSeenChapterIndex, dto.lastSeenChapterIndex)
                if existing.historyJSON == nil, let h = dto.historyJSON {
                    existing.historyJSON = h
                }
            } else {
                let newID = UUID()
                charIDMap[dto.id.uuidString] = newID
                let row = BookCharacterEntry(
                    id: newID,
                    bookID: localBookID,
                    bookTitle: book.title,
                    firstSeenChapterIndex: dto.firstSeenChapterIndex,
                    lastSeenChapterIndex: dto.lastSeenChapterIndex,
                    name: dto.name,
                    summary: dto.summary,
                    aliases: dto.aliases,
                    updatedAt: dto.updatedAt
                )
                row.historyJSON = dto.historyJSON
                modelContext.insert(row)
                importedChars += 1
            }
        }
        try? modelContext.save()

        // 2. Merge portraits mapped to local character IDs
        var remappedAvatars: [String: String] = [:]
        for (oldCharID, b64) in pkg.characterAvatarsBase64 {
            if let localCharID = charIDMap[oldCharID] {
                remappedAvatars[localCharID.uuidString] = b64
            }
        }
        let beforeAvatarCount = charIDMap.values.filter { avatarStore.hasAvatar(for: $0) }.count
        avatarStore.mergeAvatarsFromBackup(remappedAvatars)
        let afterAvatarCount = charIDMap.values.filter { avatarStore.hasAvatar(for: $0) }.count
        let importedAvatars = max(0, afterAvatarCount - beforeAvatarCount)

        // 3. Merge clues (remapped to localBookID)
        let beforeClues = clueStore.clues(for: localBookID).count
        let remappedClues = pkg.clues.map { c in
            ForeshadowingClue(
                id: c.id,
                bookID: localBookID,
                bookTitle: book.title,
                chapterIndex: c.chapterIndex,
                chapterTitle: c.chapterTitle,
                excerpt: c.excerpt,
                note: c.note,
                category: c.category,
                status: c.status,
                resolvedChapterIndex: c.resolvedChapterIndex,
                resolvedChapterTitle: c.resolvedChapterTitle,
                resolvedNote: c.resolvedNote,
                createdAt: c.createdAt,
                updatedAt: c.updatedAt
            )
        }
        clueStore.mergeFromBackup(remappedClues)
        let importedClues = max(0, clueStore.clues(for: localBookID).count - beforeClues)

        // 4. Merge worldbuilding codex
        let beforeCodex = codexStore.entries(for: localBookID).count
        let remappedCodex = pkg.worldbuilding.map { e in
            WorldbuildingEntry(
                id: e.id,
                bookID: localBookID,
                category: e.category,
                name: e.name,
                summary: e.summary,
                tierRank: e.tierRank,
                firstSeenChapterIndex: e.firstSeenChapterIndex,
                createdAt: e.createdAt
            )
        }
        codexStore.mergeFromBackup(remappedCodex)
        let importedCodex = max(0, codexStore.entries(for: localBookID).count - beforeCodex)

        // 5. Merge plot digests (preserve original chapter ranges so spoiler ceiling stays enforced)
        let beforeDigests = memoryStore.memory(for: localBookID).digests.count
        for d in pkg.digests {
            _ = memoryStore.upsertPlotDigest(
                bookID: localBookID,
                startChapterIndex: d.startChapterIndex,
                endChapterIndex: d.endChapterIndex,
                summary: d.summary
            )
        }
        let importedDigests = max(0, memoryStore.memory(for: localBookID).digests.count - beforeDigests)

        return GuanyeBookArchiveImportOutcome(
            bookTitle: book.title,
            matchedBookID: localBookID,
            importedCharacters: importedChars,
            importedAvatars: importedAvatars,
            importedClues: importedClues,
            importedWorldbuilding: importedCodex,
            importedDigests: importedDigests
        )
    }

    private nonisolated static func normalizeTitle(_ raw: String) -> String {
        raw.trimmingCharacters(in: CharacterSet(charactersIn: "《》「」【】 \t\n"))
            .replacingOccurrences(of: " ", with: "")
            .lowercased()
    }
}
