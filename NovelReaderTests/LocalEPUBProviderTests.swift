import Foundation
import XCTest
import ZIPFoundation
@testable import NovelReader

final class LocalEPUBProviderTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("EPUBTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempRoot)
    }

    func testImportAndReadMinimalEPUB() async throws {
        let epubSourceDir = tempRoot.appendingPathComponent("raw_epub", isDirectory: true)
        try FileManager.default.createDirectory(at: epubSourceDir.appendingPathComponent("META-INF"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: epubSourceDir.appendingPathComponent("OEBPS"), withIntermediateDirectories: true)

        let containerXML = """
        <?xml version="1.0"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
          <rootfiles>
            <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
          </rootfiles>
        </container>
        """
        try containerXML.write(to: epubSourceDir.appendingPathComponent("META-INF/container.xml"), atomically: true, encoding: .utf8)

        let opfXML = """
        <?xml version="1.0" encoding="utf-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="2.0">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:title>星海纪元</dc:title>
            <dc:creator>测试作者</dc:creator>
            <dc:description>一部用于验证 EPUB 解析的科幻短篇。</dc:description>
          </metadata>
          <manifest>
            <item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>
            <item id="ch1" href="ch1.xhtml" media-type="application/xhtml+xml"/>
            <item id="ch2" href="ch2.xhtml" media-type="application/xhtml+xml"/>
          </manifest>
          <spine toc="ncx">
            <itemref idref="ch1"/>
            <itemref idref="ch2"/>
          </spine>
        </package>
        """
        try opfXML.write(to: epubSourceDir.appendingPathComponent("OEBPS/content.opf"), atomically: true, encoding: .utf8)

        let ncxXML = """
        <?xml version="1.0" encoding="utf-8"?>
        <ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
          <navMap>
            <navPoint id="p1" playOrder="1">
              <navLabel><text>第一章 跃迁</text></navLabel>
              <content src="ch1.xhtml"/>
            </navPoint>
            <navPoint id="p2" playOrder="2">
              <navLabel><text>第二章 信号</text></navLabel>
              <content src="ch2.xhtml"/>
            </navPoint>
          </navMap>
        </ncx>
        """
        try ncxXML.write(to: epubSourceDir.appendingPathComponent("OEBPS/toc.ncx"), atomically: true, encoding: .utf8)

        let ch1HTML = "<html><body><h1>第一章 跃迁</h1><p>引擎低鸣，飞船驶离轨道。</p><p>窗外星尘流转。</p></body></html>"
        let ch2HTML = "<html><body><h1>第二章 信号</h1><p>深空阵列捕捉到一段规律脉冲。</p></body></html>"
        try ch1HTML.write(to: epubSourceDir.appendingPathComponent("OEBPS/ch1.xhtml"), atomically: true, encoding: .utf8)
        try ch2HTML.write(to: epubSourceDir.appendingPathComponent("OEBPS/ch2.xhtml"), atomically: true, encoding: .utf8)

        let epubArchiveURL = tempRoot.appendingPathComponent("star_era.epub")
        try FileManager.default.zipItem(at: epubSourceDir, to: epubArchiveURL, shouldKeepParent: false)

        let provider = LocalEPUBProvider(storageRoot: tempRoot)
        let imported = try provider.importFile(from: epubArchiveURL)

        XCTAssertEqual(imported.title, "星海纪元")
        XCTAssertEqual(imported.author, "测试作者")
        XCTAssertEqual(imported.chapters.count, 2)
        XCTAssertEqual(imported.chapters[0].title, "第一章 跃迁")
        XCTAssertEqual(imported.chapters[1].title, "第二章 信号")

        let descriptor = BookDescriptor(
            id: imported.bookID,
            title: imported.title,
            sourceType: .localEPUB,
            sourceIdentifier: imported.bookID.uuidString
        )
        let content = try await provider.fetchContent(for: descriptor, chapter: imported.chapters[0])
        XCTAssertTrue(content.contains("引擎低鸣"))
        XCTAssertTrue(content.contains("窗外星尘流转"))
    }
}
