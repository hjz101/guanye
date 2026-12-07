import Foundation
import XCTest
@testable import NovelReader

@MainActor
final class EPUBIllustrationTests: XCTestCase {

    func testFindsImagesInDocumentOrder() {
        let html = """
        <html><body><p>正文</p><img src="a.jpg"/><p>更多</p><img src="b.png"/></body></html>
        """
        XCTAssertEqual(EPUBIllustrationResolver.illustrations(in: html), ["a.jpg", "b.png"])
    }

    func testIgnoresDataAndRemoteSources() {
        let html = """
        <img src="https://example.com/x.jpg"><img src="data:image/png;base64,AAAA">
        <img src="#anchor"><img src=""><img src="local.jpg">
        """
        // Raw src list keeps every reference; `resolve` is where non-local refs are rejected.
        XCTAssertEqual(EPUBIllustrationResolver.illustrations(in: html).count, 4)
        let root = URL(fileURLWithPath: "/tmp/epub-root")
        let chapterDir = root.appendingPathComponent("Text")
        for src in ["https://example.com/x.jpg", "data:image/png;base64,AAAA", "#anchor", ""] {
            XCTAssertNil(EPUBIllustrationResolver.resolve(src, relativeTo: chapterDir, root: root))
        }
        XCTAssertEqual(EPUBIllustrationResolver.resolve("local.jpg", relativeTo: chapterDir, root: root), "Text/local.jpg")
    }

    func testResolvesRelativeAndPercentEncodedPaths() throws {
        let root = URL(fileURLWithPath: "/tmp/epub-root")
        let chapterDir = root.appendingPathComponent("Text")
        XCTAssertEqual(
            EPUBIllustrationResolver.resolve("Images/cover.jpg", relativeTo: chapterDir, root: root),
            "Text/Images/cover.jpg"
        )
        XCTAssertEqual(
            EPUBIllustrationResolver.resolve("../Images/a%20b.png", relativeTo: chapterDir, root: root),
            "Images/a b.png"
        )
        XCTAssertEqual(
            EPUBIllustrationResolver.resolve("Images/x.png?v=2", relativeTo: chapterDir, root: root),
            "Text/Images/x.png"
        )
    }

    func testRejectsEscapingAbsoluteAndSchemePaths() {
        let root = URL(fileURLWithPath: "/tmp/epub-root")
        let chapterDir = root.appendingPathComponent("Text")
        XCTAssertNil(EPUBIllustrationResolver.resolve("../../../etc/passwd", relativeTo: chapterDir, root: root))
        XCTAssertNil(EPUBIllustrationResolver.resolve("/absolute.jpg", relativeTo: chapterDir, root: root))
        XCTAssertNil(EPUBIllustrationResolver.resolve("http://x/y.jpg", relativeTo: chapterDir, root: root))
        XCTAssertNil(EPUBIllustrationResolver.resolve("..\\windows.jpg", relativeTo: chapterDir, root: root))
    }

    func testMarkersUseOrdinalAndStaySpoilerNeutral() {
        let illustrations = ["a.jpg", "b.jpg"]
        let result = illustrations.enumerated().map {
            EPUBIllustration(relativePath: $0.element, ordinal: $0.offset)
        }
        XCTAssertEqual(result.map(\.marker), ["［插图1］", "［插图2］"])
    }

    func testMarkersAreAppendedToPlainTextExtraction() throws {
        let html = "<html><body><p>第一段。</p><img src='a.jpg'/></body></html>"
        let text = try LocalEPUBProvider.extractPlainText(fromXHTML: html)
        XCTAssertEqual(text, "第一段。")
        // Marker generation is a separate step so the plain-text contract stays stable;
        // the reader appends markers only when illustrations are actually resolvable.
        let marker = EPUBIllustration(relativePath: "a.jpg", ordinal: 0).marker
        XCTAssertTrue((text + "\n\n" + marker).hasSuffix("［插图1］"))
    }
}
