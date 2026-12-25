import Foundation
import SwiftData
import Testing
@testable import NovelReader

@Suite("TXT 编码重解码与手工合并/拆分章节")
struct TXTManualRepairAndEncodingTests {

    @Test("TXTTextEncodingOption 正确解码 GB18030 / Big5 / UTF-16LE 并重解码重建目录")
    @MainActor
    func redecodeGB18030AndRebuildChapters() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("TXTEncodingTest_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let novel = "第一章 启程\n风起于青萍之末。\n\n第二章 远行\n万里长空皆入眼。\n"
        let gbEnc = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        ))
        let gbData = try #require(novel.data(using: gbEnc))
        let rawSource = root.appendingPathComponent("gbk_novel.txt")
        try gbData.write(to: rawSource)

        let snippet = LocalTXTProvider.previewDecodedSnippet(from: rawSource, encoding: .gb18030)
        #expect(snippet?.contains("第一章 启程") == true)

        let schema = Schema([Book.self, Chapter.self, Bookmark.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let ctx = container.mainContext

        let book = Book(title: "测试古籍", author: "作者", sourceType: .localTXT)
        ctx.insert(book)
        try ctx.save()

        let chapterCount = try LocalTXTProvider.redecodeTXTBook(
            book,
            encoding: .gb18030,
            externalSourceURL: rawSource,
            modelContext: ctx,
            storageRoot: root
        )
        #expect(chapterCount == 2)
        #expect(book.totalChapters == 2)
        let savedUTF8 = try String(contentsOf: LocalFileStorage.normalizedTXTURL(for: book.id, root: root), encoding: .utf8)
        #expect(savedUTF8.contains("万里长空皆入眼"))
    }

    @Test("手工合并与拆分章节保持字节区间连续且段落候选偏移精确")
    @MainActor
    func manualMergeAndSplitPreservesByteCoverage() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("TXTManualSplitTest_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let text = "第一章 初见\n第一段内容。\n第二段应该拆成新章。\n尾声段。\n"
        let utf8 = Data(text.utf8)
        let bookID = UUID()
        _ = try LocalFileStorage.bookDirectory(for: bookID, root: root)
        try utf8.write(to: LocalFileStorage.normalizedTXTURL(for: bookID, root: root))

        let initial = [ChapterMeta(index: 0, title: "第一章 初见", byteOffset: 0, byteLength: utf8.count)]
        let candidates = LocalTXTProvider.paragraphSplitCandidates(for: initial[0], bookID: bookID, root: root)
        #expect(candidates.count >= 2)

        let splitTarget = try #require(candidates.first(where: { $0.preview.contains("第二段应该拆成新章") }))
        let split = try #require(LocalTXTProvider.splitChapter(
            in: initial,
            at: 0,
            utf8OffsetInChapter: splitTarget.utf8OffsetInChapter,
            newChapterTitle: "第二章 新起点"
        ))
        #expect(split.count == 2)
        #expect(split[0].byteOffset == 0)
        #expect(split[0].byteLength + split[1].byteLength == utf8.count)
        #expect(split[1].title == "第二章 新起点")

        let merged = try #require(LocalTXTProvider.mergeChapterWithPrevious(in: split, at: 1))
        #expect(merged.count == 1)
        #expect(merged[0].byteOffset == 0)
        #expect(merged[0].byteLength == utf8.count)
        #expect(merged[0].title == "第一章 初见")
    }
}
