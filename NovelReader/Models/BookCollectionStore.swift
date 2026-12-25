import Foundation
import Observation

/// A cross-media or multi-volume book collection ("作品合集 / 宇宙时间线")
/// uniting text, audiobook, manga, and video editions or sequential books in a series.
struct BookCollectionItem: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var name: String
    var tagline: String
    var memberBookIDs: [UUID]
    var sharesCompanionKnowledge: Bool
    var createdAt: Date
    var updatedAt: Date

    private enum CodingKeys: String, CodingKey {
        case id, name, tagline, memberBookIDs, sharesCompanionKnowledge, createdAt, updatedAt
    }

    init(
        id: UUID = UUID(),
        name: String,
        tagline: String = "",
        memberBookIDs: [UUID] = [],
        sharesCompanionKnowledge: Bool = true,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.name = name
        self.tagline = tagline
        self.memberBookIDs = memberBookIDs
        self.sharesCompanionKnowledge = sharesCompanionKnowledge
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        tagline = try c.decodeIfPresent(String.self, forKey: .tagline) ?? ""
        memberBookIDs = try c.decodeIfPresent([UUID].self, forKey: .memberBookIDs) ?? []
        sharesCompanionKnowledge = try c.decodeIfPresent(Bool.self, forKey: .sharesCompanionKnowledge) ?? true
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? .now
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? .now
    }
}

struct BookCollectionProgressSummary: Equatable, Sendable {
    let memberCount: Int
    let mediaCategories: [BookMediaCategory]
    let averageProgress: Double
    let totalReadingMinutes: Int
}

@Observable
@MainActor
final class BookCollectionStore {
    static let shared = BookCollectionStore()

    private(set) var collections: [BookCollectionItem] = []
    private let storageURL: URL

    init(storageDirectory: URL? = nil) {
        let dir = storageDirectory ?? {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            return appSupport.appendingPathComponent("BookCollections", isDirectory: true)
        }()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.storageURL = dir.appendingPathComponent("collections.json")

        if let data = try? Data(contentsOf: storageURL),
           let decoded = try? JSONDecoder().decode([BookCollectionItem].self, from: data) {
            self.collections = decoded
        }
    }

    @discardableResult
    func createCollection(
        name: String,
        tagline: String = "",
        memberBookIDs: [UUID],
        sharesCompanionKnowledge: Bool = true
    ) -> BookCollectionItem {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var deduped: [UUID] = []
        for id in memberBookIDs where !deduped.contains(id) {
            deduped.append(id)
        }
        let item = BookCollectionItem(
            name: cleanName.isEmpty ? "未命名作品合集" : cleanName,
            tagline: tagline.trimmingCharacters(in: .whitespacesAndNewlines),
            memberBookIDs: deduped,
            sharesCompanionKnowledge: sharesCompanionKnowledge
        )
        collections.insert(item, at: 0)
        persist()
        return item
    }

    func updateCollection(_ item: BookCollectionItem) {
        var updated = item
        updated.updatedAt = .now
        if let idx = collections.firstIndex(where: { $0.id == item.id }) {
            collections[idx] = updated
            persist()
        }
    }

    func deleteCollection(id: UUID) {
        collections.removeAll { $0.id == id }
        persist()
    }

    func addBook(_ bookID: UUID, to collectionID: UUID) {
        guard let idx = collections.firstIndex(where: { $0.id == collectionID }) else { return }
        if !collections[idx].memberBookIDs.contains(bookID) {
            collections[idx].memberBookIDs.append(bookID)
            collections[idx].updatedAt = .now
            persist()
        }
    }

    func removeBook(_ bookID: UUID, from collectionID: UUID) {
        guard let idx = collections.firstIndex(where: { $0.id == collectionID }) else { return }
        collections[idx].memberBookIDs.removeAll { $0 == bookID }
        collections[idx].updatedAt = .now
        persist()
    }

    func collections(containing bookID: UUID) -> [BookCollectionItem] {
        collections.filter { $0.memberBookIDs.contains(bookID) }
    }

    /// Returns deduplicated sibling book IDs in all shared-universe collections containing `bookID`.
    func sharedUniverseBookIDs(for bookID: UUID) -> [UUID] {
        var result: [UUID] = []
        var seen: Set<UUID> = [bookID]
        for col in collections where col.sharesCompanionKnowledge && col.memberBookIDs.contains(bookID) {
            for memberID in col.memberBookIDs where !seen.contains(memberID) {
                seen.insert(memberID)
                result.append(memberID)
            }
        }
        return result
    }

    /// Computes unified multi-media progress & combined reading minutes for a collection.
    static func summary(
        for collection: BookCollectionItem,
        booksByID: [UUID: Book],
        sessions: [ReadingSessionSnapshot]
    ) -> BookCollectionProgressSummary {
        let members = collection.memberBookIDs.compactMap { booksByID[$0] }
        let idSet = Set(members.map(\.id))

        var categories: [BookMediaCategory] = []
        var progressSum = 0.0
        for book in members {
            let cat = book.resolvedMediaCategory
            if !categories.contains(cat) {
                categories.append(cat)
            }
            let total = max(1, book.totalChapters)
            let p = min(1.0, max(0.0, Double(book.currentChapterIndex + 1) / Double(total)))
            progressSum += p
        }
        let avgProgress = members.isEmpty ? 0.0 : progressSum / Double(members.count)
        let totalSecs = sessions
            .filter { $0.bookID.map { idSet.contains($0) } ?? false }
            .reduce(0) { $0 + max(0, $1.durationSeconds) }

        return BookCollectionProgressSummary(
            memberCount: members.count,
            mediaCategories: categories,
            averageProgress: avgProgress,
            totalReadingMinutes: totalSecs / 60
        )
    }

    func mergeFromBackup(_ incoming: [BookCollectionItem]) {
        guard !incoming.isEmpty else { return }
        var changed = false
        for item in incoming {
            if let idx = collections.firstIndex(where: { $0.id == item.id }) {
                if item.updatedAt > collections[idx].updatedAt {
                    collections[idx] = item
                    changed = true
                }
            } else {
                collections.append(item)
                changed = true
            }
        }
        if changed { persist() }
    }

    private func persist() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(collections) {
            try? data.write(to: storageURL, options: .atomic)
        }
    }
}
