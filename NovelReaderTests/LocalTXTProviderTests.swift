import Foundation
import XCTest
@testable import NovelReader

final class LocalTXTProviderTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("NovelReaderTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempRoot)
    }

    func testDecodeGB18030AndUTF8() throws {
        let sample = "第一章 初入江湖\n风雨骤起，少年提剑出门。"
        let gbEncoding = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        )
        let gbData = try XCTUnwrap(sample.data(using: gbEncoding))
        let decodedGB = try LocalTXTProvider.decodeText(from: gbData)
        XCTAssertEqual(decodedGB, sample)

        var bomUTF8 = Data([0xEF, 0xBB, 0xBF])
        bomUTF8.append(try XCTUnwrap(sample.data(using: .utf8)))
        let decodedBOM = try LocalTXTProvider.decodeText(from: bomUTF8)
        XCTAssertEqual(decodedBOM, sample)
    }

    func testBig5SystemDetectionAndUTF16BOM() throws {
        let traditional = "第一章 臺灣風景\n繁體中文小說，龍飛鳳舞，學習閱讀與夢想。"
        let big5 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.big5.rawValue)))
        XCTAssertEqual(try LocalTXTProvider.decodeText(from: XCTUnwrap(traditional.data(using: big5))), traditional)
        for (bom, encoding) in [(Data([0xFF, 0xFE]), String.Encoding.utf16LittleEndian), (Data([0xFE, 0xFF]), .utf16BigEndian)] {
            var bytes = bom
            bytes.append(try XCTUnwrap(traditional.data(using: encoding)))
            XCTAssertEqual(try LocalTXTProvider.decodeText(from: bytes), traditional)
        }
    }

    func testDecodeBOMLessUTF16LEAndBEForASCIIAndCJK() throws {
        let samples = [
            "Chapter 1: Dawn\nThe wind rose quietly over the valley.\nChapter 2: Dusk\nStars appeared.",
            "第一章 初入江湖\n风雨骤起，少年提剑出门。",
            "第一章 臺灣風景\n繁體中文小說，龍飛鳳舞，學習閱讀與夢想。",
            "天地玄黄，宇宙洪荒。日月盈昃，辰宿列张。"
        ]
        for sample in samples {
            let leData = try XCTUnwrap(sample.data(using: .utf16LittleEndian))
            XCTAssertFalse(leData.starts(with: [0xFF, 0xFE]))
            XCTAssertEqual(try LocalTXTProvider.decodeText(from: leData), sample)

            let beData = try XCTUnwrap(sample.data(using: .utf16BigEndian))
            XCTAssertFalse(beData.starts(with: [0xFE, 0xFF]))
            XCTAssertEqual(try LocalTXTProvider.decodeText(from: beData), sample)
        }
    }

    func testHeadingsRequireLineLocalDelimiterAndKeepBlankLinesInPreviousChapter() {
        let text = "第一章 启程\n正文\n\n第五章高校联赛即将开始\n这是一句正文。\n\n第五章 决赛\n结束"
        let chapters = LocalTXTProvider.splitChapters(utf8Text: text)
        XCTAssertEqual(chapters.map(\.title), ["第一章 启程", "第五章 决赛"])
        XCTAssertEqual(chapters.last?.byteOffset, Int64("第一章 启程\n正文\n\n第五章高校联赛即将开始\n这是一句正文。\n\n".utf8.count))
        XCTAssertEqual(LocalTXTProvider.splitChapters(utf8Text: "第一章\n正文\n第二章\n结束").map(\.title), ["第一章", "第二章"])
    }

    func testSplitChaptersAndByteOffsetLazyRead() async throws {
        let novelText = """
        这是一段序言文字。

        第一章 启程
        清晨的薄雾还未散去。
        少年背起行囊。

        第二章 客栈风波
        酒馆里人声鼎沸。
        角落里坐着一位老者。
        """

        let sourceFile = tempRoot.appendingPathComponent("测试武侠.txt")
        try novelText.write(to: sourceFile, atomically: true, encoding: .utf8)

        let provider = LocalTXTProvider(storageRoot: tempRoot)
        let imported = try provider.importFile(from: sourceFile)

        XCTAssertEqual(imported.title, "测试武侠")
        XCTAssertEqual(imported.chapters.count, 3) // 序言 + 第一章 + 第二章
        XCTAssertEqual(imported.chapters[0].title, "序言")
        XCTAssertEqual(imported.chapters[1].title, "第一章 启程")
        XCTAssertEqual(imported.chapters[2].title, "第二章 客栈风波")

        let descriptor = BookDescriptor(
            id: imported.bookID,
            title: imported.title,
            sourceType: .localTXT,
            sourceIdentifier: imported.bookID.uuidString
        )

        let ch2Content = try await provider.fetchContent(for: descriptor, chapter: imported.chapters[2])
        XCTAssertTrue(ch2Content.contains("酒馆里人声鼎沸"))
        XCTAssertFalse(ch2Content.contains("第一章"))
    }

    func testFallbackChunkSplittingWhenNoHeadings() {
        let longText = Array(repeating: "这是一段没有章节标题的长文本内容，用于验证自动分节机制不会把多字节字符截断。", count: 40).joined(separator: "\n")
        let chapters = LocalTXTProvider.splitChapters(utf8Text: longText, fallbackChunkBytes: 400)
        XCTAssertGreaterThan(chapters.count, 3)
        let totalLength = chapters.reduce(0) { $0 + $1.byteLength }
        XCTAssertEqual(totalLength, longText.utf8.count)
    }

    func testTieredDetectionHandlesDecoratedCompactNumericAndRejectsProseAndTOCBlocks() {
        // 1. Decorated web-novel headings + prose false-positive rejection
        let decorated = """
        正文 第一章 初遇
        尾声还没落下，众人就散了。
        “第一章写得真好。”
        ☆、第二章 离别
        风雪漫天。
        【第三章 重逢】
        故人归来。
        第一卷 潜龙 第四章 决战
        剑光如虹。
        终章 归途
        一切尘埃落定。
        """
        let decoratedChapters = LocalTXTProvider.splitChapters(utf8Text: decorated)
        XCTAssertEqual(
            decoratedChapters.map(\.title),
            ["正文 第一章 初遇", "☆、第二章 离别", "【第三章 重逢】", "第一卷 潜龙 第四章 决战", "终章 归途"]
        )

        // 2. Pasted empty-body TOC listing at the top should not create empty chapters
        let withTOCBlock = """
        目录
        第一章 初遇
        第二章 离别
        第三章 重逢
        第四章 决战

        第一章 初遇
        少年提剑出门，山风正烈。

        第二章 离别
        渡口灯火微明。
        """
        let deduped = LocalTXTProvider.splitChapters(utf8Text: withTOCBlock)
        XCTAssertEqual(deduped.map(\.title), ["序言", "第一章 初遇", "第二章 离别"])

        // 3. Tier-2 compact Chinese headings without space when Tier 1 finds nothing
        let compact = "第一章初入江湖\n风雨骤起。\n第二章破阵\n刀光剑影。"
        XCTAssertEqual(
            LocalTXTProvider.splitChapters(utf8Text: compact).map(\.title),
            ["第一章初入江湖", "第二章破阵"]
        )

        // 4. Tier-3 numeric headings with substantial chapter bodies vs short prose list
        let body = String(repeating: "这是一段足够长的正文内容，用来模拟真实章节篇幅。", count: 5)
        let numeric = "001 初遇\n\(body)\n002 离别\n\(body)\n003 重逢\n\(body)"
        XCTAssertEqual(
            LocalTXTProvider.splitChapters(utf8Text: numeric).map(\.title),
            ["001 初遇", "002 离别", "003 重逢"]
        )

        let shortList = "购物清单：\n1. 苹果\n2. 香蕉\n3. 橘子\n买完回家。"
        let shortListChapters = LocalTXTProvider.splitChapters(utf8Text: shortList)
        XCTAssertEqual(shortListChapters.map(\.title), ["正文"])

        // 5. Volume headers must not shadow Tier 2 compact chapters, and bare "前言：" labels must be rejected
        let volumesWithCompactChapters = """
        第一部
        前言：
        作者寄语。
        第八卷
        第一章母上出场
        正文内容一。
        前言：
        作者注。
        第二章送上门的依依
        正文内容二。
        第九卷
        第三章坑爹的李总
        正文内容三。
        """
        XCTAssertEqual(
            LocalTXTProvider.splitChapters(utf8Text: volumesWithCompactChapters).map(\.title),
            ["第一部", "第八卷", "第一章母上出场", "第二章送上门的依依", "第九卷", "第三章坑爹的李总"]
        )

        // 6. NBSP indentation, opening brackets after 章, and spaces inside 第 X 章
        let epubConverted = "\u{00A0}\u{00A0}第一章 母上出场\n正文一。\n\u{00A0}\u{00A0}第二章（送上门的依依）\n正文二。\n第 3 章 坑爹的李总\n正文三。"
        XCTAssertEqual(
            LocalTXTProvider.splitChapters(utf8Text: epubConverted).map(\.title),
            ["第一章 母上出场", "第二章（送上门的依依）", "第 3 章 坑爹的李总"]
        )
    }
}
