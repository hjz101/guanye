import Foundation
import SwiftData
import SwiftUI

struct SeriesSharedCharacter: Identifiable, Equatable, Sendable {
    let id: UUID
    let name: String
    let aliases: String
    let summary: String
    let sourceBookID: UUID
    let sourceBookTitle: String
    let firstSeenChapterIndex: Int
}

struct SeriesSharedWorldbuilding: Identifiable, Equatable, Sendable {
    let id: UUID
    let category: WorldbuildingCategory
    let name: String
    let summary: String
    let sourceBookID: UUID
    let sourceBookTitle: String
}

struct SeriesSharedClue: Identifiable, Equatable, Sendable {
    var id: UUID { clue.id }
    let clue: ForeshadowingClue
    let sourceBookTitle: String
}

struct SeriesUniverseSnapshot: Sendable {
    let collectionNames: [String]
    let siblingBookTitles: [String]
    let characters: [SeriesSharedCharacter]
    let worldbuilding: [SeriesSharedWorldbuilding]
    let pendingClues: [SeriesSharedClue]

    var isEmpty: Bool {
        characters.isEmpty && worldbuilding.isEmpty && pendingClues.isEmpty
    }
}

/// Aggregates spoiler-safe characters, worldbuilding codex, and pending foreshadowings
/// across sibling books belonging to the same shared-universe `BookCollectionItem`
/// or explicitly linked via `AICompanionMemoryStore.linkedPrequelBookIDs`.
@MainActor
enum SeriesUniverseKnowledgeService {
    static func sharedSiblingBookIDs(
        for bookID: UUID,
        collectionStore: BookCollectionStore = .shared,
        memoryStore: AICompanionMemoryStore = .shared
    ) -> [UUID] {
        var ordered: [UUID] = []
        var seen: Set<UUID> = [bookID]
        for id in collectionStore.sharedUniverseBookIDs(for: bookID) where !seen.contains(id) {
            seen.insert(id)
            ordered.append(id)
        }
        for id in memoryStore.linkedPrequelBookIDs(for: bookID) where !seen.contains(id) {
            seen.insert(id)
            ordered.append(id)
        }
        return ordered
    }

    static func loadSnapshot(
        for bookID: UUID,
        books: [Book],
        modelContext: ModelContext,
        collectionStore: BookCollectionStore = .shared,
        codexStore: WorldbuildingCodexStore = .shared,
        clueStore: ForeshadowingStore = .shared,
        memoryStore: AICompanionMemoryStore = .shared
    ) -> SeriesUniverseSnapshot {
        let collectionNames = collectionStore.collections(containing: bookID)
            .filter(\.sharesCompanionKnowledge)
            .map(\.name)
        let siblingIDs = sharedSiblingBookIDs(
            for: bookID,
            collectionStore: collectionStore,
            memoryStore: memoryStore
        )
        guard !siblingIDs.isEmpty else {
            return SeriesUniverseSnapshot(
                collectionNames: collectionNames,
                siblingBookTitles: [],
                characters: [],
                worldbuilding: [],
                pendingClues: []
            )
        }

        let booksByID = Dictionary(books.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var siblingTitles: [String] = []
        var sharedChars: [SeriesSharedCharacter] = []
        var sharedCodex: [SeriesSharedWorldbuilding] = []
        var sharedClues: [SeriesSharedClue] = []

        for siblingID in siblingIDs where !PrivateBookshelfStore.shared.isPrivate(siblingID) {
            guard let sibling = booksByID[siblingID], sibling.isInBookshelf else { continue }
            siblingTitles.append(sibling.title)
            let ceiling = max(0, sibling.currentChapterIndex)

            let chars = BookCharacterStore.entries(
                bookID: siblingID,
                throughChapterIndex: ceiling,
                in: modelContext
            )
            for c in chars {
                sharedChars.append(
                    SeriesSharedCharacter(
                        id: c.id,
                        name: c.name,
                        aliases: c.aliasList.joined(separator: "、"),
                        summary: c.summary,
                        sourceBookID: siblingID,
                        sourceBookTitle: sibling.title,
                        firstSeenChapterIndex: c.firstSeenChapterIndex
                    )
                )
            }

            let lore = codexStore.entries(for: siblingID)
            for entry in lore {
                sharedCodex.append(
                    SeriesSharedWorldbuilding(
                        id: entry.id,
                        category: entry.category,
                        name: entry.name,
                        summary: entry.summary,
                        sourceBookID: siblingID,
                        sourceBookTitle: sibling.title
                    )
                )
            }

            let clues = clueStore.clues(for: siblingID)
                .filter { $0.status == .pending && $0.chapterIndex <= ceiling }
            for clue in clues {
                sharedClues.append(SeriesSharedClue(clue: clue, sourceBookTitle: sibling.title))
            }
        }

        return SeriesUniverseSnapshot(
            collectionNames: collectionNames,
            siblingBookTitles: siblingTitles,
            characters: sharedChars,
            worldbuilding: sharedCodex,
            pendingClues: sharedClues
        )
    }

    /// Matches pending foreshadowing clues both from earlier chapters of the current book AND
    /// from read chapters of shared-universe sibling books (zero spoilers).
    static func matchingPendingCluesAcrossUniverse(
        for bookID: UUID,
        inChapterText chapterText: String,
        currentChapterIndex: Int,
        booksByID: [UUID: Book],
        collectionStore: BookCollectionStore = .shared,
        clueStore: ForeshadowingStore = .shared,
        memoryStore: AICompanionMemoryStore = .shared
    ) -> [SeriesSharedClue] {
        guard !chapterText.isEmpty else { return [] }
        var hits: [SeriesSharedClue] = []
        let localHits = clueStore.matchingPendingClues(
            for: bookID,
            inChapterText: chapterText,
            currentChapterIndex: currentChapterIndex
        )
        let currentTitle = booksByID[bookID]?.title ?? ""
        hits.append(contentsOf: localHits.map { SeriesSharedClue(clue: $0, sourceBookTitle: currentTitle) })

        let siblingIDs = sharedSiblingBookIDs(
            for: bookID,
            collectionStore: collectionStore,
            memoryStore: memoryStore
        )
        for siblingID in siblingIDs where !PrivateBookshelfStore.shared.isPrivate(siblingID) {
            guard let sibling = booksByID[siblingID], sibling.isInBookshelf else { continue }
            let ceiling = max(0, sibling.currentChapterIndex)
            let readSiblingClues = clueStore.clues(for: siblingID)
                .filter { $0.status == .pending && $0.chapterIndex <= ceiling }
            guard !readSiblingClues.isEmpty else { continue }
            let matched = ForeshadowingStore.matchingPendingClues(
                in: readSiblingClues,
                chapterText: chapterText,
                currentChapterIndex: Int.max
            )
            hits.append(contentsOf: matched.map { SeriesSharedClue(clue: $0, sourceBookTitle: sibling.title) })
        }
        return hits
    }
}

/// Self-contained collapsible card shown inside `BookAIArchiveDetailView` when the active book
/// shares an AI universe with sibling volumes via `BookCollectionStore`.
struct SeriesUniverseSharedArchiveCard: View {
    @Environment(\.modelContext) private var modelContext

    let book: Book
    let palette: AppSkinPalette

    @State private var isExpanded = false
    @State private var snapshot: SeriesUniverseSnapshot = SeriesUniverseSnapshot(
        collectionNames: [],
        siblingBookTitles: [],
        characters: [],
        worldbuilding: [],
        pendingClues: []
    )

    var body: some View {
        Group {
            if !snapshot.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Button {
                        withAnimation(AppMotion.snappy) {
                            isExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "sparkles.rectangle.stack.fill")
                                .font(.subheadline)
                                .foregroundStyle(palette.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(headerTitle)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.inkPrimary)
                                    .lineLimit(1)
                                Text("跨部共享：\(snapshot.characters.count) 人物 · \(snapshot.worldbuilding.count) 设定 · \(snapshot.pendingClues.count) 待回收伏笔")
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkSecondary)
                            }
                            Spacer()
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkMuted)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if isExpanded {
                        Divider().opacity(0.3)
                        if !snapshot.characters.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("关联作品人物")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(palette.inkMuted)
                                ForEach(snapshot.characters.prefix(8)) { ch in
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(ch.name)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(palette.inkPrimary)
                                            Text("源自《\(ch.sourceBookTitle)》")
                                                .font(.system(size: 10, weight: .medium))
                                                .foregroundStyle(palette.accent)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 1.5)
                                                .background(palette.accent.opacity(0.12), in: Capsule())
                                        }
                                        if !ch.summary.isEmpty {
                                            Text(ch.summary)
                                                .font(.caption2)
                                                .foregroundStyle(palette.inkSecondary)
                                                .lineLimit(2)
                                        }
                                    }
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                            }
                        }

                        if !snapshot.worldbuilding.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("关联世界观设定")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(palette.inkMuted)
                                ForEach(snapshot.worldbuilding.prefix(6)) { item in
                                    HStack(alignment: .top, spacing: 6) {
                                        Text(item.name)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(palette.inkPrimary)
                                        Text(item.summary)
                                            .font(.caption2)
                                            .foregroundStyle(palette.inkSecondary)
                                            .lineLimit(2)
                                        Spacer(minLength: 4)
                                        Text("《\(item.sourceBookTitle)》")
                                            .font(.system(size: 10))
                                            .foregroundStyle(palette.inkMuted)
                                    }
                                }
                            }
                        }

                        if !snapshot.pendingClues.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("跨部未回收伏笔")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(palette.inkMuted)
                                ForEach(snapshot.pendingClues.prefix(5)) { item in
                                    HStack(alignment: .top, spacing: 6) {
                                        Image(systemName: "sparkle.magnifyingglass")
                                            .font(.caption2)
                                            .foregroundStyle(palette.accent)
                                        Text(item.clue.note.isEmpty ? item.clue.excerpt : item.clue.note)
                                            .font(.caption2)
                                            .foregroundStyle(palette.inkSecondary)
                                            .lineLimit(2)
                                        Spacer(minLength: 4)
                                        Text("《\(item.sourceBookTitle)》")
                                            .font(.system(size: 10))
                                            .foregroundStyle(palette.inkMuted)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(14)
                .studyCard(palette, cornerRadius: 16)
            }
        }
        .onAppear { reload() }
    }

    private var headerTitle: String {
        if let first = snapshot.collectionNames.first {
            return "系列宇宙共享档案 · \(first)"
        }
        return "关联前作共享档案"
    }

    private func reload() {
        let siblingIDs = SeriesUniverseKnowledgeService.sharedSiblingBookIDs(for: book.id)
        guard !siblingIDs.isEmpty else {
            snapshot = SeriesUniverseSnapshot(
                collectionNames: [],
                siblingBookTitles: [],
                characters: [],
                worldbuilding: [],
                pendingClues: []
            )
            return
        }
        let allBooks = ((try? modelContext.fetch(FetchDescriptor<Book>())) ?? [])
            .filter { $0.isInBookshelf && !PrivateBookshelfStore.shared.isPrivate($0.id) }
        snapshot = SeriesUniverseKnowledgeService.loadSnapshot(
            for: book.id,
            books: allBooks,
            modelContext: modelContext
        )
    }
}
