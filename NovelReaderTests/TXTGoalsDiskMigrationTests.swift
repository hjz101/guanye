import XCTest
import SwiftData
@testable import NovelReader

@MainActor final class TXTGoalsDiskMigrationTests: XCTestCase {
    func testRealBaselineDiskStoreUpgradesRetainsLegacyAndReopensNewOptionalFields() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("migration-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let bundled = Bundle(for: Self.self).url(forResource: "TXTGoalsLegacy", withExtension: "store")
            ?? Bundle(for: Self.self).url(forResource: "TXTGoalsLegacy", withExtension: "store", subdirectory: "Fixtures")
        let source = try XCTUnwrap(bundled, "The disk fixture generated with exact baseline models must be bundled")
        let store = directory.appendingPathComponent("legacy.store")
        try FileManager.default.copyItem(at: source, to: store)
        try autoreleasepool {
            let container = try open(store)
            let context = container.mainContext
            let book = try XCTUnwrap(context.fetch(FetchDescriptor<Book>()).first)
            XCTAssertEqual(book.title, "旧库的书😀")
            XCTAssertEqual(book.id.uuidString.lowercased(), "11111111-1111-1111-1111-111111111111")
            XCTAssertEqual(book.sortedChapters.count, 2)
            XCTAssertNil(book.txtChapterConfigurationData)
            let mark = try XCTUnwrap(book.bookmarks.first)
            XCTAssertEqual(mark.note, "不能丢")
            XCTAssertEqual(mark.createdAt, Date(timeIntervalSince1970: 1700000000))
            XCTAssertNil(mark.positionKind)
            let session = try XCTUnwrap(context.fetch(FetchDescriptor<ReadingSession>()).first)
            XCTAssertEqual(session.dayKey, "2024-02-29")
            XCTAssertEqual(session.durationSeconds, 61)
            XCTAssertNil(session.activityKind)
            let note = try XCTUnwrap(context.fetch(FetchDescriptor<LocalReaderNote>()).first)
            XCTAssertEqual(note.highlightColorHex, "#B83D2B")
            XCTAssertEqual(note.content, "保留内容")
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<ReplaceRule>()), 1)
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<BookSourceRecord>()), 1)
            book.txtChapterConfigurationData = try JSONEncoder().encode(TXTChapterConfiguration(rule: .english, revision: UUID()))
            mark.positionKind = .ttsParagraph
            context.insert(ReadingSession(bookID: book.id, bookTitle: book.title, dayKey: "2026-12-06", durationSeconds: 30, activityKind: .reading))
            try context.save()
        }
        try autoreleasepool {
            let container = try open(store)
            let book = try XCTUnwrap(container.mainContext.fetch(FetchDescriptor<Book>()).first)
            XCTAssertEqual(book.txtChapterConfiguration?.rule, .english)
            XCTAssertEqual(book.bookmarks.first?.positionKind, .ttsParagraph)
            let sessions = try container.mainContext.fetch(FetchDescriptor<ReadingSession>())
            XCTAssertEqual(sessions.count, 2)
            XCTAssertEqual(sessions.first(where: { $0.dayKey == "2024-02-29" })?.activityKind, nil)
            XCTAssertEqual(sessions.first(where: { $0.dayKey == "2026-12-06" })?.activityKind, .reading)
        }
        print("Real disk migration passed from e4ea348d43d557e6ac8e8a01b559b50d2aae14d6 fixture; upgraded and reopened optional fields without losing old rows")
    }

    private func open(_ url: URL) throws -> ModelContainer {
        let schema = Schema([Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self, ReplaceRule.self, ReadingSession.self, LocalReaderNote.self, PendingTXTRecovery.self])
        return try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none))
    }
}
