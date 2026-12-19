import Foundation
import Testing
@testable import NovelReader

@Suite("EPUBRichContentParser")
struct EPUBRichContentTests {
    @Test("Extracts EPUB 3 footnotes and replaces inline anchors cleanly")
    func epub3Footnotes() throws {
        let xhtml = """
        <html><body>
        <p>正文提及一个典故<a epub:type="noteref" href="#fn1">1</a>，此处继续叙述。</p>
        <aside epub:type="footnote" id="fn1">出自《世说新语·雅量》。</aside>
        </body></html>
        """
        let result = try EPUBRichContentParser.extractRichContent(fromXHTML: xhtml)
        #expect(result.footnotes.count == 1)
        #expect(result.footnotes.first?.label == "1")
        #expect(result.footnotes.first?.body.contains("世说新语") == true)
        #expect(result.plainText.contains("[注1]"))
        #expect(!result.plainText.contains("出自《世说新语"))
    }

    @Test("Extracts structured tables and preserves headers and rows")
    func tableExtractionAndMarkerRoundTrip() throws {
        let xhtml = """
        <html><body>
        <table>
          <tr><th>名称</th><th>年代</th></tr>
          <tr><td>史记</td><td>西汉</td></tr>
          <tr><td>汉书</td><td>东汉</td></tr>
        </table>
        </body></html>
        """
        let result = try EPUBRichContentParser.extractRichContent(fromXHTML: xhtml)
        #expect(result.tables.count == 1)
        #expect(result.tables[0].headers == ["名称", "年代"])
        #expect(result.tables[0].rows.count == 2)
        let encoded = try #require(EPUBRichContentParser.encodeTableMarker(result.tables[0]))
        let decoded = try #require(EPUBRichContentParser.decodeTableMarker(encoded))
        #expect(decoded == result.tables[0])
    }

    @Test("Extracts code blocks with language metadata and preserves code text")
    func codeBlockExtraction() throws {
        let xhtml = """
        <html><body>
        <pre><code class="language-swift">let x = 42
        print(x)</code></pre>
        </body></html>
        """
        let result = try EPUBRichContentParser.extractRichContent(fromXHTML: xhtml)
        #expect(result.codeBlocks.count == 1)
        #expect(result.codeBlocks[0].language == "swift")
        #expect(result.codeBlocks[0].code.contains("let x = 42"))
        let encoded = try #require(EPUBRichContentParser.encodeCodeMarker(result.codeBlocks[0]))
        let decoded = try #require(EPUBRichContentParser.decodeCodeMarker(encoded))
        #expect(decoded == result.codeBlocks[0])
    }
}
