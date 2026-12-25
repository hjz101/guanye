import Foundation
import SwiftData
import Testing
@testable import NovelReader

struct SeriesUniverseKnowledgeTests {
    @Test @MainActor func collectionSharedKnowledgeRoundTripAndCrossBookAggregationRespectsSpoilerCeiling() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("SeriesUniverseTest-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Book.self, Chapter.self, BookCharacterEntry.self, Bookmark.self, configurations: config)
        let context = container.mainContext

        let prequel = Book(title: "诡秘之主", author: "爱潜水的乌贼", sourceType: .localTXT, sourceIdentifier: "p1", bookURL: "p1")
        prequel.currentChapterIndex = 50
        let sequel = Book(title: "宿命之环", author: "爱潜水的乌贼", sourceType: .localTXT, sourceIdentifier: "p2", bookURL: "p2")
        sequel.currentChapterIndex = 10
        context.insert(prequel)
        context.insert(sequel)

        let readChar = BookCharacterEntry(
            bookID: prequel.id,
            bookTitle: prequel.title,
            firstSeenChapterIndex: 5,
            lastSeenChapterIndex: 40,
            name: "克莱恩",
            summary: "值夜者成员，灰雾之上的愚者"
        )
        let futureSpoilerChar = BookCharacterEntry(
            bookID: prequel.id,
            bookTitle: prequel.title,
            firstSeenChapterIndex: 120,
            lastSeenChapterIndex: 120,
            name: "阿蒙",
            summary: "未来章节剧透角色"
        )
        context.insert(readChar)
        context.insert(futureSpoilerChar)
        try context.save()

        let colStore = BookCollectionStore(storageDirectory: dir.appendingPathComponent("cols"))
        _ = colStore.createCollection(
            name: "诡秘宇宙",
            tagline: "两部曲时间线",
            memberBookIDs: [prequel.id, sequel.id],
            sharesCompanionKnowledge: true
        )

        let codexSuite = "series.codex.\(UUID().uuidString)"
        let codexDefaults = UserDefaults(suiteName: codexSuite)!
        defer { codexDefaults.removePersistentDomain(forName: codexSuite) }
        let codexStore = WorldbuildingCodexStore(defaults: codexDefaults)
        codexStore.add(WorldbuildingEntry(bookID: prequel.id, category: .realm, name: "占卜家途径", summary: "序列九至序列零"))

        let clueStore = ForeshadowingStore(storageDirectory: dir.appendingPathComponent("clues"))
        _ = clueStore.addClue(
            bookID: prequel.id,
            bookTitle: prequel.title,
            chapterIndex: 12,
            chapterTitle: "第十二章",
            excerpt: "「源堡」之门微微震动",
            note: "「源堡」真实来历未明"
        )
        _ = clueStore.addClue(
            bookID: prequel.id,
            bookTitle: prequel.title,
            chapterIndex: 99, // beyond prequel.currentChapterIndex = 50 -> must stay hidden
            chapterTitle: "第九十九章",
            excerpt: "「红祭司」秘辛",
            note: "「红祭司」剧透伏笔"
        )

        let memoryStore = AICompanionMemoryStore(directoryURL: dir.appendingPathComponent("mem"))

        let snapshot = SeriesUniverseKnowledgeService.loadSnapshot(
            for: sequel.id,
            books: [prequel, sequel],
            modelContext: context,
            collectionStore: colStore,
            codexStore: codexStore,
            clueStore: clueStore,
            memoryStore: memoryStore
        )

        #expect(snapshot.collectionNames == ["诡秘宇宙"])
        #expect(snapshot.characters.map(\.name) == ["克莱恩"]) // futureSpoilerChar excluded
        #expect(snapshot.worldbuilding.map(\.name) == ["占卜家途径"])
        #expect(snapshot.pendingClues.count == 1)
        #expect(snapshot.pendingClues.first?.sourceBookTitle == "诡秘之主")

        // Cross-book foreshadowing payoff detection in sequel chapter
        let hits = SeriesUniverseKnowledgeService.matchingPendingCluesAcrossUniverse(
            for: sequel.id,
            inChapterText: "卢米安在梦境尽头望见了神秘的源堡大门。",
            currentChapterIndex: 10,
            booksByID: [prequel.id: prequel, sequel.id: sequel],
            collectionStore: colStore,
            clueStore: clueStore,
            memoryStore: memoryStore
        )
        #expect(hits.count == 1)
        #expect(hits.first?.sourceBookTitle == "诡秘之主")

        // Legacy JSON without `sharesCompanionKnowledge` decodes as true
        let legacyJSON = """
        {"id":"\(UUID().uuidString)","name":"旧合集","tagline":"","memberBookIDs":[],"createdAt":0,"updatedAt":0}
        """
        let decoded = try JSONDecoder().decode(BookCollectionItem.self, from: Data(legacyJSON.utf8))
        #expect(decoded.sharesCompanionKnowledge == true)
    }
}
