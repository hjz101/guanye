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

    private func archive(_ entries: [(String, Data)], name: String = UUID().uuidString) throws -> URL {
        let url = tempRoot.appendingPathComponent(name + ".epub")
        let zip = try Archive(url: url, accessMode: .create)
        for (path, data) in entries {
            try zip.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count), compressionMethod: .deflate) { position, size in
                data.subdata(in: Int(position)..<min(data.count, Int(position) + size))
            }
        }
        return url
    }

    func testNestedNavigationAndPercentEncodedPackagePaths() async throws {
        for navIsNCX in [false, true] {
            let container = "<container><rootfiles><rootfile full-path='OPS/My%20Book.opf'/></rootfiles></container>"
            let opf = "<package><metadata><title>测试</title></metadata><manifest><item id='nav' href='Nav/toc.\(navIsNCX ? "ncx" : "xhtml")' media-type='\(navIsNCX ? "application/x-dtbncx+xml" : "application/xhtml+xml")' properties='\(navIsNCX ? "" : "nav")'/><item id='ch' href='Text/ch%201.xhtml' media-type='application/xhtml+xml'/></manifest><spine toc='nav'><itemref idref='ch'/></spine></package>"
            let nav = navIsNCX ? "<ncx><navMap><navPoint><navLabel><text>目录中的章节名</text></navLabel><content src='../Text/ch%201.xhtml#body'/></navPoint></navMap></ncx>" : "<html><body><nav><a href='../Text/ch%201.xhtml#body'>目录中的章节名</a></nav></body></html>"
            let url = try archive([("META-INF/container.xml", Data(container.utf8)), ("OPS/My Book.opf", Data(opf.utf8)), ("OPS/Nav/toc.\(navIsNCX ? "ncx" : "xhtml")", Data(nav.utf8)), ("OPS/Text/ch 1.xhtml", Data("<html><body><p>可读正文</p></body></html>".utf8))])
            let provider = LocalEPUBProvider(storageRoot: tempRoot)
            let imported = try provider.importFile(from: url)
            XCTAssertEqual(imported.chapters.first?.title, "目录中的章节名")
            XCTAssertEqual(imported.chapters.first?.url, "OPS/Text/ch 1.xhtml")
            let book = BookDescriptor(id: imported.bookID, title: imported.title, sourceType: .localEPUB, sourceIdentifier: imported.bookID.uuidString)
            let content = try await provider.fetchContent(for: book, chapter: XCTUnwrap(imported.chapters.first))
            XCTAssertEqual(content, "可读正文")
        }
    }

    func testFailedExtractionAndCompressionBombLeaveNoExtractedFiles() throws {
        for entries in [[("early.txt", Data("partial".utf8))], [("bomb.txt", Data(repeating: 65, count: 2 * 1024 * 1024))]] {
            let bookID = UUID()
            let url = try archive(entries)
            XCTAssertThrowsError(try LocalEPUBProvider(storageRoot: tempRoot).importFile(from: url, bookID: bookID))
            XCTAssertFalse(FileManager.default.fileExists(atPath: LocalFileStorage.epubExtractDirectory(for: bookID, root: tempRoot).path))
        }
    }

    func testChecksumFailureAfterEarlierEntryRemovesPartialExtraction() throws {
        let url = try archive([("early.txt", Data("already extracted".utf8)), ("bad.txt", Data("checksum mismatch".utf8))])
        var bytes = try Data(contentsOf: url)
        let signature = Data([0x50, 0x4b, 0x01, 0x02])
        let first = try XCTUnwrap(bytes.range(of: signature))
        let second = try XCTUnwrap(bytes.range(of: signature, in: first.upperBound..<bytes.count))
        bytes.replaceSubrange((second.lowerBound + 16)..<(second.lowerBound + 20), with: [0, 0, 0, 0])
        try bytes.write(to: url)
        let bookID = UUID()
        XCTAssertThrowsError(try LocalEPUBProvider(storageRoot: tempRoot).importFile(from: url, bookID: bookID))
        XCTAssertFalse(FileManager.default.fileExists(atPath: LocalFileStorage.epubExtractDirectory(for: bookID, root: tempRoot).path))
    }

    func testValidEPUBWithExcessiveCompressionOrEntryCountIsRejected() throws {
        let valid: [(String, Data)] = [
            ("META-INF/container.xml", Data("<container><rootfiles><rootfile full-path='book.opf'/></rootfiles></container>".utf8)),
            ("book.opf", Data("<package><manifest><item id='ch' href='ch.xhtml'/></manifest><spine><itemref idref='ch'/></spine></package>".utf8)),
            ("ch.xhtml", Data("<p>正常正文</p>".utf8))
        ]
        for extra in [[("bomb.txt", Data(repeating: 65, count: 2 * 1024 * 1024))], (0..<10_000).map { ("small/\($0).txt", Data()) }] {
            let url = try archive(valid + extra)
            let bookID = UUID()
            XCTAssertThrowsError(try LocalEPUBProvider(storageRoot: tempRoot).importFile(from: url, bookID: bookID))
            XCTAssertFalse(FileManager.default.fileExists(atPath: LocalFileStorage.epubExtractDirectory(for: bookID, root: tempRoot).path))
        }
        XCTAssertEqual(try LocalEPUBProvider(storageRoot: tempRoot).importFile(from: archive(valid)).chapters.count, 1)
    }

    func testDeclaredSingleFileAndTotalUncompressedBudgetsArePreflighted() throws {
        for sizes: [UInt32] in [[65 * 1024 * 1024], Array(repeating: 64 * 1024 * 1024, count: 5)] {
            let package: [(String, Data)] = [
                ("META-INF/container.xml", Data("<container><rootfiles><rootfile full-path='book.opf'/></rootfiles></container>".utf8)),
                ("book.opf", Data("<package><manifest><item id='ch' href='ch.xhtml'/></manifest><spine><itemref idref='ch'/></spine></package>".utf8)),
                ("ch.xhtml", Data("<p>正常正文</p>".utf8))
            ]
            let url = try archive(sizes.indices.map { ("file\($0).bin", Data([65])) } + package)
            var bytes = try Data(contentsOf: url)
            var cursor = 0
            for size in sizes {
                let signature = Data([0x50, 0x4b, 0x01, 0x02])
                let range = try XCTUnwrap(bytes.range(of: signature, in: cursor..<bytes.count))
                // Hand-crafted central-directory sizes make preflight testable without allocating hundreds of MB.
                var compressed = UInt32(1024 * 1024).littleEndian
                var uncompressed = size.littleEndian
                withUnsafeBytes(of: &compressed) { bytes.replaceSubrange((range.lowerBound + 20)..<(range.lowerBound + 24), with: $0) }
                withUnsafeBytes(of: &uncompressed) { bytes.replaceSubrange((range.lowerBound + 24)..<(range.lowerBound + 28), with: $0) }
                cursor = range.upperBound
            }
            try bytes.write(to: url)
            XCTAssertThrowsError(try LocalEPUBProvider(storageRoot: tempRoot).importFile(from: url)) { error in
                guard case BookProviderError.invalidEPUB = error else { return XCTFail("Budget was not checked before extraction: \(error)") }
            }
        }
    }

    func testLyingUncompressedSizeCannotBypassZIPBudgets() throws {
        let url = try archive([
            ("bomb.txt", Data(repeating: 65, count: 2 * 1024 * 1024)),
            ("META-INF/container.xml", Data("<container><rootfiles><rootfile full-path='book.opf'/></rootfiles></container>".utf8)),
            ("book.opf", Data("<package><manifest><item id='ch' href='ch.xhtml'/></manifest><spine><itemref idref='ch'/></spine></package>".utf8)),
            ("ch.xhtml", Data("<p>正常正文</p>".utf8))
        ])
        var bytes = try Data(contentsOf: url)
        let central = try XCTUnwrap(bytes.range(of: Data([0x50, 0x4b, 0x01, 0x02])))
        bytes.replaceSubrange((central.lowerBound + 24)..<(central.lowerBound + 28), with: [1, 0, 0, 0])
        try bytes.write(to: url)
        let bookID = UUID()
        XCTAssertThrowsError(try LocalEPUBProvider(storageRoot: tempRoot).importFile(from: url, bookID: bookID))
        XCTAssertFalse(FileManager.default.fileExists(atPath: LocalFileStorage.epubExtractDirectory(for: bookID, root: tempRoot).path))
    }

    func testEncodedContainerAndManifestTraversalAreRejectedAndCleaned() throws {
        for (containerPath, chapterPath) in [("%2e%2e/outside.opf", "ch.xhtml"), ("book.opf", "%2e%2e/outside.xhtml")] {
            let url = try archive([
                ("META-INF/container.xml", Data("<container><rootfiles><rootfile full-path='\(containerPath)'/></rootfiles></container>".utf8)),
                ("book.opf", Data("<package><manifest><item id='ch' href='\(chapterPath)'/></manifest><spine><itemref idref='ch'/></spine></package>".utf8))
            ])
            let bookID = UUID()
            XCTAssertThrowsError(try LocalEPUBProvider(storageRoot: tempRoot).importFile(from: url, bookID: bookID))
            XCTAssertFalse(FileManager.default.fileExists(atPath: LocalFileStorage.epubExtractDirectory(for: bookID, root: tempRoot).path))
        }
    }

    func testChapterCannotEscapeIntoSiblingDirectoryOrSymlink() async throws {
        let bookID = UUID()
        let root = LocalFileStorage.epubExtractDirectory(for: bookID, root: tempRoot)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let sibling = root.deletingLastPathComponent().appendingPathComponent("epub-secret", isDirectory: true)
        try FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: true)
        try Data("<p>secret</p>".utf8).write(to: sibling.appendingPathComponent("secret.xhtml"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link"), withDestinationURL: sibling)
        let book = BookDescriptor(id: bookID, title: "test", sourceType: .localEPUB, sourceIdentifier: bookID.uuidString)
        for path in ["../epub-secret/secret.xhtml", "link/secret.xhtml"] {
            do {
                _ = try await LocalEPUBProvider(storageRoot: tempRoot).fetchContent(for: book, chapter: ChapterMeta(index: 0, title: "bad", url: path))
                XCTFail("Read outside EPUB sandbox: \(path)")
            } catch { }
        }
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

    func testEPUB3LandmarksSkippedUnencodedChinesePathsAndNestedVolumeTitles() throws {
        let container = "<container><rootfiles><rootfile full-path='OEBPS/content.opf'/></rootfiles></container>"
        let opf = """
        <package>
          <metadata><dc:title>山河录</dc:title></metadata>
          <manifest>
            <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
            <item id="c1" href="Text/第一章.xhtml" media-type="application/xhtml+xml"/>
            <item id="c2" href="Text/第二章.xhtml" media-type="application/xhtml+xml"/>
          </manifest>
          <spine>
            <itemref idref="nav"/>
            <itemref idref="c1"/>
            <itemref idref="c2"/>
          </spine>
        </package>
        """
        let nav = """
        <html xmlns:epub="http://www.idpf.org/2007/ops"><body>
          <nav epub:type="landmarks"><ol><li><a href="Text/第一章.xhtml">Start Reading</a></li></ol></nav>
          <nav epub:type="toc">
            <ol>
              <li>
                <a href="Text/第一章.xhtml">第一卷 潜龙</a>
                <ol>
                  <li><a href="Text/第一章.xhtml">第一章 启程</a></li>
                  <li><a href="Text/第二章.xhtml">第二章 渡河</a></li>
                </ol>
              </li>
            </ol>
          </nav>
        </body></html>
        """
        let url = try archive([
            ("META-INF/container.xml", Data(container.utf8)),
            ("OEBPS/content.opf", Data(opf.utf8)),
            ("OEBPS/nav.xhtml", Data(nav.utf8)),
            ("OEBPS/Text/第一章.xhtml", Data("<html><head><title>Unknown</title></head><body><p>正文一</p></body></html>".utf8)),
            ("OEBPS/Text/第二章.xhtml", Data("<html><head><title>山河录</title></head><body><p>正文二</p></body></html>".utf8))
        ])
        let imported = try LocalEPUBProvider(storageRoot: tempRoot).importFile(from: url)
        XCTAssertEqual(imported.chapters.map(\.title), ["第一章 启程", "第二章 渡河"])
    }

    func testMultiChapterSingleXHTMLFileSplitsByFragmentAnchors() async throws {
        let container = "<container><rootfiles><rootfile full-path='OEBPS/content.opf'/></rootfiles></container>"
        let opf = """
        <package>
          <metadata><dc:title>合集</dc:title></metadata>
          <manifest>
            <item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>
            <item id="part1" href="Text/part1.xhtml" media-type="application/xhtml+xml"/>
          </manifest>
          <spine toc="ncx"><itemref idref="part1"/></spine>
        </package>
        """
        let ncx = """
        <ncx><navMap>
          <navPoint id="v1">
            <navLabel><text>第一卷</text></navLabel>
            <content src="Text/part1.xhtml"/>
            <navPoint id="n1"><navLabel><text>第一章 初遇</text></navLabel><content src="Text/part1.xhtml#c1"/></navPoint>
            <navPoint id="n2"><navLabel><text>第二章 离别</text></navLabel><content src="Text/part1.xhtml#c2"/></navPoint>
            <navPoint id="n3"><navLabel><text>第三章 重逢</text></navLabel><content src="Text/part1.xhtml#c3"/></navPoint>
          </navPoint>
        </navMap></ncx>
        """
        let part1 = """
        <html><body>
          <h2 id="c1">第一章 初遇</h2><p>甲正文独有内容</p>
          <h2 id="c2">第二章 离别</h2><p>乙正文独有内容</p>
          <h2 id="c3">第三章 重逢</h2><p>丙正文独有内容</p>
        </body></html>
        """
        let url = try archive([
            ("META-INF/container.xml", Data(container.utf8)),
            ("OEBPS/content.opf", Data(opf.utf8)),
            ("OEBPS/toc.ncx", Data(ncx.utf8)),
            ("OEBPS/Text/part1.xhtml", Data(part1.utf8))
        ])
        let provider = LocalEPUBProvider(storageRoot: tempRoot)
        let imported = try provider.importFile(from: url)
        XCTAssertEqual(imported.chapters.map(\.title), ["第一章 初遇", "第二章 离别", "第三章 重逢"])

        let book = BookDescriptor(id: imported.bookID, title: imported.title, sourceType: .localEPUB, sourceIdentifier: imported.bookID.uuidString)
        let c1 = try await provider.fetchContent(for: book, chapter: imported.chapters[0])
        let c2 = try await provider.fetchContent(for: book, chapter: imported.chapters[1])
        let c3 = try await provider.fetchContent(for: book, chapter: imported.chapters[2])
        XCTAssertTrue(c1.contains("甲正文独有内容"))
        XCTAssertFalse(c1.contains("乙正文独有内容"))
        XCTAssertTrue(c2.contains("乙正文独有内容"))
        XCTAssertFalse(c2.contains("甲正文独有内容"))
        XCTAssertFalse(c2.contains("丙正文独有内容"))
        XCTAssertTrue(c3.contains("丙正文独有内容"))
    }

    func testGenericHeadTitleFallsBackToClassedChapterHeading() throws {
        let container = "<container><rootfiles><rootfile full-path='content.opf'/></rootfiles></container>"
        let opf = """
        <package>
          <metadata><dc:title>长安暮色</dc:title></metadata>
          <manifest><item id="ch1" href="ch1.xhtml" media-type="application/xhtml+xml"/></manifest>
          <spine><itemref idref="ch1"/></spine>
        </package>
        """
        let ch1 = "<html><head><title>Unknown</title></head><body><p class=\"chapter-title\">第十二章 暮色</p><p>正文内容。</p></body></html>"
        let url = try archive([
            ("META-INF/container.xml", Data(container.utf8)),
            ("content.opf", Data(opf.utf8)),
            ("ch1.xhtml", Data(ch1.utf8))
        ])
        let imported = try LocalEPUBProvider(storageRoot: tempRoot).importFile(from: url)
        XCTAssertEqual(imported.chapters.map(\.title), ["第十二章 暮色"])
    }
}
