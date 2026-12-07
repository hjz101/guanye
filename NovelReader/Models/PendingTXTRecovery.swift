import CryptoKit
import Foundation
import SwiftData

struct TXTDirectoryIdentity: Codable, Equatable, Sendable {
    let rule: TXTChapterRule
    let fileSHA256: String
    let directorySHA256: String

    @MainActor static func current(for book: Book) -> TXTDirectoryIdentity? {
        guard book.sourceType == .localTXT, !book.chapters.isEmpty,
              let data = try? Data(contentsOf: LocalFileStorage.normalizedTXTURL(for: book.id)) else { return nil }
        let directory = book.sortedChapters.map { ChapterMeta(index: $0.index, title: $0.title, byteOffset: $0.byteOffset, byteLength: $0.byteLength) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let bytes = try? encoder.encode(directory) else { return nil }
        return TXTDirectoryIdentity(rule: book.txtChapterConfiguration?.rule ?? .automatic,
            fileSHA256: digest(data), directorySHA256: digest(bytes))
    }

    static func digest(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
}

struct PendingTXTRecoveryPayload: Codable, Sendable {
    let book: BookBackupDTO
    let notes: [ReaderNoteBackupDTO]
    let reason: String

    var key: String {
        struct Identity: Encodable { let book: BookBackupDTO; let notes: [ReaderNoteBackupDTO] }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        // The entire payload is retained, so distinct historical recovery points
        // remain distinct. Repeating exactly the same restore is idempotent.
        return TXTDirectoryIdentity.digest((try? encoder.encode(Identity(book: book, notes: notes.sorted { $0.id.uuidString < $1.id.uuidString }))) ?? Data())
    }
}

/// A small independent queue, not an active bookmark/note with an unsafe index.
/// Source IDs, content, ink and dates remain intact inside the portable payload.
@Model final class PendingTXTRecovery {
    @Attribute(.unique) var key: String
    var bookID: UUID
    var bookTitle: String
    var reason: String
    var payloadData: Data
    var createdAt: Date

    init(_ payload: PendingTXTRecoveryPayload) throws {
        key = payload.key
        bookID = payload.book.id
        bookTitle = payload.book.title
        reason = payload.reason
        payloadData = try JSONEncoder().encode(payload)
        createdAt = .now
    }
}
