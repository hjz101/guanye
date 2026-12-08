import Foundation
import SwiftData
import XCTest
@testable import NovelReader

@MainActor
final class BookCharacterHistoryDiskMigrationTests: XCTestCase {
    func testBaselineDiskStoreMigratesSafelyAndReopensChapterHistory() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("character-history-migration-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let bundled = Bundle(for: Self.self).url(forResource: "CharacterHistoryLegacy", withExtension: "store")
            ?? Bundle(for: Self.self).url(forResource: "CharacterHistoryLegacy", withExtension: "store", subdirectory: "Fixtures")
        let source = try XCTUnwrap(bundled, "The disk fixture generated with the exact baseline character model must be bundled")
        let store = directory.appendingPathComponent("legacy.store")
        try FileManager.default.copyItem(at: source, to: store)
        let entryID = try XCTUnwrap(UUID(uuidString: "11111111-1111-1111-1111-111111111139"))
        let bookID = try XCTUnwrap(UUID(uuidString: "22222222-2222-2222-2222-222222222239"))
        var savedHistoryJSON = ""

        try autoreleasepool {
            let container = try open(store)
            let context = container.mainContext
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<BookCharacterEntry>()), 1)
            let legacy = try XCTUnwrap(context.fetch(FetchDescriptor<BookCharacterEntry>()).first)
            XCTAssertEqual(legacy.id, entryID)
            XCTAssertEqual(legacy.bookID, bookID)
            XCTAssertEqual(legacy.bookTitle, "人物志旧库")
            XCTAssertEqual(legacy.firstSeenChapterIndex, 1)
            XCTAssertEqual(legacy.lastSeenChapterIndex, 39)
            XCTAssertEqual(legacy.name, "后期真名")
            XCTAssertEqual(legacy.summary, "后期身份")
            XCTAssertEqual(legacy.aliasList, ["早期化名"])
            XCTAssertEqual(legacy.updatedAt, Date(timeIntervalSince1970: 1700000039))
            XCTAssertNil(legacy.historyJSON, "The new optional field must migrate without inventing earlier knowledge")
            XCTAssertTrue(BookCharacterStore.entries(bookID: bookID, throughChapterIndex: 2, in: context).isEmpty)
            let late = try XCTUnwrap(BookCharacterStore.entries(bookID: bookID, throughChapterIndex: 39, in: context).first)
            XCTAssertEqual(late.name, "后期真名")
            XCTAssertEqual(late.summary, "后期身份")
            XCTAssertEqual(late.aliasList, ["早期化名"])

            let inserted = try BookCharacterStore.merge([.init(name: "早期化名", summary: "早期资料", aliases: [])],
                bookID: bookID, bookTitle: legacy.bookTitle, chapterIndex: 2, into: context)
            XCTAssertEqual(inserted, 0, "The early alias must update the migrated row instead of duplicating it")
            try context.save()
            savedHistoryJSON = try XCTUnwrap(legacy.historyJSON)
            XCTAssertFalse(savedHistoryJSON.isEmpty)
        }

        try autoreleasepool {
            let container = try open(store)
            let context = container.mainContext
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<BookCharacterEntry>()), 1)
            let persisted = try XCTUnwrap(context.fetch(FetchDescriptor<BookCharacterEntry>()).first)
            XCTAssertEqual(persisted.id, entryID)
            XCTAssertEqual(persisted.bookID, bookID)
            XCTAssertEqual(persisted.historyJSON, savedHistoryJSON, "Chapter history must survive closing and reopening the disk store")
            XCTAssertEqual(persisted.firstSeenChapterIndex, 1)
            XCTAssertEqual(persisted.lastSeenChapterIndex, 39)
            XCTAssertEqual(persisted.summary, "后期身份")
            XCTAssertTrue(BookCharacterStore.entries(bookID: bookID, throughChapterIndex: 1, in: context).isEmpty)

            let early = try XCTUnwrap(BookCharacterStore.entries(bookID: bookID, throughChapterIndex: 2, in: context).first)
            XCTAssertEqual(early.id, entryID)
            XCTAssertEqual(early.name, "早期化名")
            XCTAssertEqual(early.summary, "早期资料")
            XCTAssertTrue(early.aliasList.isEmpty, "The later true name must stay out of the early projection")
            XCTAssertEqual(early.lastSeenChapterIndex, 2)

            let late = try XCTUnwrap(BookCharacterStore.entries(bookID: bookID, throughChapterIndex: 39, in: context).first)
            XCTAssertEqual(late.summary, "后期身份")
            XCTAssertEqual(Set([late.name] + late.aliasList), ["早期化名", "后期真名"])
            XCTAssertEqual(late.lastSeenChapterIndex, 39)
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<BookCharacterEntry>()), 1, "Historical projections must not create persistent rows")
            XCTAssertEqual(persisted.summary, "后期身份", "Reading an early projection must preserve the latest persisted identity")
        }
        print("Real character history disk migration passed from f74efbf216f4fff7fd2548607dfd88246f7fa4d6 fixture; legacy information retained and chapter history reopened")
    }

    private func open(_ url: URL) throws -> ModelContainer {
        let schema = Schema([BookCharacterEntry.self])
        return try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none))
    }
}
