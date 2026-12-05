import Foundation
import SwiftData
import Testing
@testable import NovelReader

@MainActor
struct LegacyProseCacheMigrationTests {
    @Test func migrationDoesNotCompleteWhenCacheSaveFails() throws {
        let suiteName = "test.prose-migration.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let container = try makeContainerWithLegadoCache()
        NovelReaderApp.invalidateLegacyProseCache(
            in: container,
            defaults: defaults,
            saveContext: { _ in throw NSError(domain: "migration-test", code: 1) }
        )

        #expect(!defaults.bool(forKey: "migration.proseSanitizer.v2"))

        let context = ModelContext(container)
        let legado = try #require(try context.fetch(FetchDescriptor<Chapter>()).first(where: { $0.book?.sourceType == .legadoSource }))
        #expect(legado.cachedContent == "legacy prose")
        #expect(legado.cachedCommentsJSON == "legacy comments")
    }

    @Test func migrationClearsOnlyLegadoCacheAfterSuccessfulSave() throws {
        let suiteName = "test.prose-migration.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let container = try makeContainerWithLegadoCache()
        NovelReaderApp.invalidateLegacyProseCache(in: container, defaults: defaults)

        let context = ModelContext(container)
        let chapters = try context.fetch(FetchDescriptor<Chapter>())
        let legado = try #require(chapters.first(where: { $0.book?.sourceType == .legadoSource }))
        let local = try #require(chapters.first(where: { $0.book?.sourceType == .localTXT }))
        let customAPI = try #require(chapters.first(where: { $0.book?.sourceType == .customAPI }))

        #expect(legado.cachedContent == nil)
        #expect(legado.cachedCommentsJSON == nil)
        #expect(local.cachedContent == "local prose")
        #expect(local.cachedCommentsJSON == "local comments")
        #expect(customAPI.cachedContent == "api prose")
        #expect(customAPI.cachedCommentsJSON == "api comments")
        #expect(defaults.bool(forKey: "migration.proseSanitizer.v2"))
    }

    private func makeContainerWithLegadoCache() throws -> ModelContainer {
        let schema = Schema([Book.self, Chapter.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = ModelContext(container)

        for (type, prose, comments) in [
            (BookSourceType.legadoSource, "legacy prose", "legacy comments"),
            (.localTXT, "local prose", "local comments"),
            (.customAPI, "api prose", "api comments")
        ] {
            let book = Book(title: type.displayName, sourceType: type)
            let chapter = Chapter(
                index: 0,
                title: "第一章",
                cachedContent: prose,
                book: book
            )
            chapter.cachedCommentsJSON = comments
            context.insert(book)
            context.insert(chapter)
        }
        try context.save()
        return container
    }
}
