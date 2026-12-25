import Foundation
import Testing
@testable import NovelReader

@Suite("本地书库哈希查重与净化版 TXT 转 EPUB")
struct LocalBookHashDedupAndEPUBConvertTests {

    @Test("SHA-256 哈希查重识别不同书名但内容相同的本地书并准确计算可释放空间")
    func sha256HashDedupCatchesRenamedDuplicates() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("HashDedupTest_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let bookA = UUID()
        let bookB = UUID()
        let bookC = UUID()
        let identicalPayload = Data(repeating: 0x41, count: 4096)
        let distinctPayload = Data(repeating: 0x42, count: 4096)

        for (id, data) in [(bookA, identicalPayload), (bookB, identicalPayload), (bookC, distinctPayload)] {
            _ = try LocalFileStorage.bookDirectory(for: id, root: root)
            try data.write(to: LocalFileStorage.normalizedTXTURL(for: id, root: root))
        }

        let groups = LocalBookHashDeduplicator.findDuplicateGroups(
            candidates: [(bookA, .localTXT), (bookB, .localTXT), (bookC, .localTXT)],
            root: root
        )
        #expect(groups.count == 1)
        #expect(Set(groups[0].bookIDs) == [bookA, bookB])
        #expect(groups[0].singleCopyBytes == 4096)
        #expect(groups[0].reclaimableBytes == 4096)
    }

    @Test("净化版 TXT 转存标准 EPUB 后可被 LocalEPUBProvider 重新导入且水印已净化")
    func purifiedTXTConvertsToValidImportableEPUB() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("PurifiedEPUBTest_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let chapters = [
            BookExportService.ExportChapter(index: 0, title: "第一章 启程", content: "少年踏入山门。[盗版水印广告]前方云海翻涌。"),
            BookExportService.ExportChapter(index: 1, title: "第二章 试炼", content: "剑光如练，[盗版水印广告]斩破长空。")
        ]
        let rule = ReplaceRuleSnapshot(
            name: "去水印",
            pattern: "[盗版水印广告]",
            replacement: "",
            isRegex: false,
            isEnabled: true,
            scope: ""
        )
        let options = BookExportService.DeluxeEPUBOptions(
            typography: .classicSong,
            includeTitlePage: true,
            includeNotesAppendix: false,
            groupVolumesInTOC: true,
            replaceRules: [rule],
            notes: []
        )

        let epubURL = try BookExportService.exportEPUB(
            title: "测试仙侠",
            author: "无名",
            intro: "测试净化转存",
            chapters: chapters,
            coverJPEGData: nil,
            options: options
        )
        defer { try? fm.removeItem(at: epubURL) }

        let provider = LocalEPUBProvider(storageRoot: root)
        let imported = try provider.importFile(from: epubURL)
        #expect(imported.sourceType == BookSourceType.localEPUB)
        #expect(imported.chapters.count >= 2)

        let targetChapter = try #require(imported.chapters.first(where: { $0.title.contains("启程") }))
        let descriptor = BookDescriptor(
            id: imported.bookID,
            title: imported.title,
            sourceType: .localEPUB,
            sourceIdentifier: imported.bookID.uuidString,
            bookURL: epubURL.lastPathComponent,
            tocURL: ""
        )
        let body = try await provider.fetchContent(for: descriptor, chapter: targetChapter)
        #expect(body.contains("少年踏入山门"))
        #expect(!body.contains("盗版水印广告"))
    }
}
