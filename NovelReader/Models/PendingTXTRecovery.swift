import CryptoKit
import Foundation
import SwiftData

private final class TXTFileDigestCache: @unchecked Sendable {
    static let shared = TXTFileDigestCache()

    private struct Entry {
        let fileSize: UInt64
        let modificationDate: Date
        let sha256: String
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]

    func cachedSHA256(for path: String, fileSize: UInt64, modificationDate: Date) -> String? {
        lock.withLock {
            guard let entry = entries[path],
                  entry.fileSize == fileSize,
                  entry.modificationDate == modificationDate else { return nil }
            return entry.sha256
        }
    }

    func store(_ sha256: String, for path: String, fileSize: UInt64, modificationDate: Date) {
        lock.withLock {
            if entries.count > 256 {
                entries.removeAll(keepingCapacity: true)
            }
            entries[path] = Entry(fileSize: fileSize, modificationDate: modificationDate, sha256: sha256)
        }
    }

    func clear() {
        lock.withLock { entries.removeAll() }
    }
}

struct TXTDirectoryIdentity: Codable, Equatable, Sendable {
    let rule: TXTChapterRule
    let fileSHA256: String
    let directorySHA256: String

    private struct BookSnapshot: Sendable {
        let id: UUID
        let fileURL: URL
        let rule: TXTChapterRule
        let directory: [ChapterMeta]
    }

    @MainActor static func current(for book: Book) -> TXTDirectoryIdentity? {
        guard book.sourceType == .localTXT, !book.chapters.isEmpty else { return nil }
        let snapshot = BookSnapshot(
            id: book.id,
            fileURL: LocalFileStorage.normalizedTXTURL(for: book.id),
            rule: book.txtChapterConfiguration?.rule ?? .automatic,
            directory: book.sortedChapters.map {
                ChapterMeta(index: $0.index, title: $0.title, byteOffset: $0.byteOffset, byteLength: $0.byteLength)
            }
        )
        return compute(from: snapshot)
    }

    /// Precomputes local TXT identities off the main actor in one background pass.
    @MainActor static func precomputeMap(for books: [Book]) async -> [UUID: TXTDirectoryIdentity] {
        let snapshots: [BookSnapshot] = books.compactMap { book in
            guard book.sourceType == .localTXT, !book.chapters.isEmpty else { return nil }
            return BookSnapshot(
                id: book.id,
                fileURL: LocalFileStorage.normalizedTXTURL(for: book.id),
                rule: book.txtChapterConfiguration?.rule ?? .automatic,
                directory: book.sortedChapters.map {
                    ChapterMeta(index: $0.index, title: $0.title, byteOffset: $0.byteOffset, byteLength: $0.byteLength)
                }
            )
        }
        guard !snapshots.isEmpty else { return [:] }
        return await Task.detached(priority: .userInitiated) {
            var map: [UUID: TXTDirectoryIdentity] = [:]
            map.reserveCapacity(snapshots.count)
            for snapshot in snapshots {
                if let identity = Self.compute(from: snapshot) {
                    map[snapshot.id] = identity
                }
            }
            return map
        }.value
    }

    nonisolated static func fileSHA256(at url: URL) -> String? {
        let path = url.path
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        let fileSize = (attrs?[.size] as? NSNumber)?.uint64Value
        let modDate = attrs?[.modificationDate] as? Date
        if let fileSize, let modDate,
           let cached = TXTFileDigestCache.shared.cachedSHA256(for: path, fileSize: fileSize, modificationDate: modDate) {
            return cached
        }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        let chunkSize = 256 * 1024
        while true {
            let chunk: Data?
            do {
                chunk = try handle.read(upToCount: chunkSize)
            } catch {
                return nil
            }
            guard let chunk, !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        let hex = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        if let fileSize, let modDate {
            TXTFileDigestCache.shared.store(hex, for: path, fileSize: fileSize, modificationDate: modDate)
        }
        return hex
    }

    nonisolated static func cachedFileSHA256IfPresent(at url: URL) -> String? {
        let path = url.path
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let fileSize = (attrs[.size] as? NSNumber)?.uint64Value,
              let modDate = attrs[.modificationDate] as? Date else { return nil }
        return TXTFileDigestCache.shared.cachedSHA256(for: path, fileSize: fileSize, modificationDate: modDate)
    }

    nonisolated static func clearFileDigestCache() {
        TXTFileDigestCache.shared.clear()
    }

    nonisolated private static func compute(from snapshot: BookSnapshot) -> TXTDirectoryIdentity? {
        guard let fileHash = fileSHA256(at: snapshot.fileURL) else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let bytes = try? encoder.encode(snapshot.directory) else { return nil }
        return TXTDirectoryIdentity(
            rule: snapshot.rule,
            fileSHA256: fileHash,
            directorySHA256: digest(bytes)
        )
    }

    nonisolated static func digest(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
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
    #Index<PendingTXTRecovery>([\.bookID], [\.createdAt])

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
