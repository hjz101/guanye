import Foundation
import SwiftData

@main
struct GenerateLegacyCharacterFixture {
    @MainActor
    static func main() throws {
        let store = URL(fileURLWithPath: CommandLine.arguments[1])
        try autoreleasepool {
            let schema = Schema([BookCharacterEntry.self])
            let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: store, cloudKitDatabase: .none))
            let context = container.mainContext
            context.insert(BookCharacterEntry(
                id: UUID(uuidString: "11111111-1111-1111-1111-111111111139")!,
                bookID: UUID(uuidString: "22222222-2222-2222-2222-222222222239")!,
                bookTitle: "人物志旧库",
                firstSeenChapterIndex: 1,
                lastSeenChapterIndex: 39,
                name: "后期真名",
                summary: "后期身份",
                aliases: "早期化名",
                updatedAt: Date(timeIntervalSince1970: 1700000039)
            ))
            try context.save()
            print("legacy rows:", try context.fetchCount(FetchDescriptor<BookCharacterEntry>()))
        }
    }
}
