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
}
