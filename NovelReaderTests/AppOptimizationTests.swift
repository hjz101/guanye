import Foundation
import Testing
@testable import NovelReader

struct AppOptimizationTests {
    @Test func coverRequestParsesLegadoInlineHeadersAndProtocolRelativeURLs() {
        let legadoURL = #"https://img.example.com/book/42.jpg,{"headers":{"Referer":"https://book.example.com/detail","User-Agent":"CustomUA/1.0"}}"#
        let parsed = CoverImageCache.parseCoverRequest(legadoURL)
        #expect(parsed != nil)
        #expect(parsed?.url.absoluteString == "https://img.example.com/book/42.jpg")
        #expect(parsed?.headers["Referer"] == "https://book.example.com/detail")
        #expect(parsed?.headers["User-Agent"] == "CustomUA/1.0")

        let protoRelative = CoverImageCache.parseCoverRequest("//cdn.qidian.com/cover/1.jpg")
        #expect(protoRelative?.url.absoluteString == "https://cdn.qidian.com/cover/1.jpg")
        #expect(protoRelative?.headers["Referer"] == "https://cdn.qidian.com/")
        #expect(!(protoRelative?.headers["User-Agent"]?.isEmpty ?? true))

        #expect(CoverImageCache.parseCoverRequest("javascript:void(0)") == nil)
    }

    @Test func coverImageDiskCacheTracksAndClearsSize() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CoverCacheTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let cache = CoverImageCache(directory: tempDir)
        #expect(cache.diskCacheSizeBytes() == 0)

        let payload = Data(repeating: 0xAB, count: 4096)
        try payload.write(to: cache.diskURL(for: "https://example.com/cover.jpg"))
        #expect(cache.diskCacheSizeBytes() == 4096)

        cache.clearCache()
        #expect(cache.diskCacheSizeBytes() == 0)
    }

    @Test func aggregatedSearchMergesDuplicateBooksAndRanksExactTitleFirst() {
        let items: [SearchBookResult] = [
            SearchBookResult(
                id: "1",
                title: "绍宋：穿越大宋",
                author: "路人甲",
                intro: "番外同人",
                coverURL: nil,
                bookURL: "https://src-a.test/book/1",
                tocURL: "",
                latestChapter: "第10章",
                sourceName: "书源 A",
                sourceIdentifier: "https://src-a.test",
                sourceType: .legadoSource
            ),
            SearchBookResult(
                id: "2",
                title: "绍宋",
                author: "作者：榴弹怕水",
                intro: "短简介",
                coverURL: nil,
                bookURL: "https://src-a.test/book/2",
                tocURL: "",
                latestChapter: "第100章",
                sourceName: "书源 A",
                sourceIdentifier: "https://src-a.test",
                sourceType: .legadoSource
            ),
            SearchBookResult(
                id: "3",
                title: "《绍宋》",
                author: "榴弹怕水",
                intro: "绍者，一曰继；二曰导。公元1127年，北宋灭亡后的全新历史画卷。",
                coverURL: "https://img.src-b.test/shaosong.jpg",
                bookURL: "https://src-b.test/book/99",
                tocURL: "",
                latestChapter: "第560章 终章",
                sourceName: "书源 B",
                sourceIdentifier: "https://src-b.test",
                sourceType: .legadoSource
            ),
            // Exact duplicate of source B entry should be deduplicated
            SearchBookResult(
                id: "4",
                title: "绍宋",
                author: "榴弹怕水",
                intro: "重复条目",
                coverURL: "https://img.src-b.test/shaosong.jpg",
                bookURL: "https://src-b.test/book/99",
                tocURL: "",
                latestChapter: nil,
                sourceName: "书源 B",
                sourceIdentifier: "https://src-b.test",
                sourceType: .legadoSource
            )
        ]

        let aggregated = AggregatedSearchBook.aggregate(items, keyword: "绍宋")
        #expect(aggregated.count == 2)

        // Exact title match "绍宋" must come first and merge both sources
        #expect(aggregated[0].sourceCount == 2)
        #expect(aggregated[0].primary.sourceIdentifier == "https://src-b.test")
        #expect(aggregated[0].coverURL == "https://img.src-b.test/shaosong.jpg")
        #expect(aggregated[0].intro.contains("1127"))
        #expect(aggregated[1].title == "绍宋：穿越大宋")
    }
}
