import CoreGraphics
import Foundation
import Testing
@testable import NovelReader

@Suite("PDFSmartReflowEngine")
struct PDFSmartReflowEngineTests {
    @Test("Detects non-white bounding box with 3% safety padding and guards blank pages")
    func contentBoundingBoxDetection() {
        // Content centered in [20..80, 20..80] of a 100x100 page
        let box = PDFSmartReflowEngine.computeContentBoundingBox(width: 100, height: 100) { x, y in
            (x >= 20 && x < 80 && y >= 20 && y < 80) ? 40 : 255
        }
        #expect(abs(box.minX - 0.17) < 0.02)
        #expect(abs(box.minY - 0.17) < 0.02)
        #expect(abs(box.width - 0.66) < 0.02)
        #expect(abs(box.height - 0.66) < 0.02)

        // Pure white blank page falls back to full rect
        let blank = PDFSmartReflowEngine.computeContentBoundingBox(width: 100, height: 100) { _, _ in 255 }
        #expect(blank == CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    @Test("Splits two-column page into four overlapping reading quadrants in column-major order")
    func twoColumnQuadrantRects() {
        let content = CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
        let tl = PDFSmartReflowEngine.quadrantRect(in: content, quadrant: .topLeft)
        let bl = PDFSmartReflowEngine.quadrantRect(in: content, quadrant: .bottomLeft)
        let tr = PDFSmartReflowEngine.quadrantRect(in: content, quadrant: .topRight)
        let br = PDFSmartReflowEngine.quadrantRect(in: content, quadrant: .bottomRight)

        #expect(tl.minX == content.minX)
        #expect(bl.minX == content.minX)
        #expect(bl.minY < tl.maxY) // overlap prevents clipped lines
        #expect(tr.minX < tl.maxX)
        #expect(br.maxX == content.maxX)
        #expect(br.maxY == content.maxY)
        #expect(PDFSmartReflowEngine.TwoColumnQuadrant.topLeft.next == .bottomLeft)
        #expect(PDFSmartReflowEngine.TwoColumnQuadrant.bottomLeft.next == .topRight)
        #expect(PDFSmartReflowEngine.TwoColumnQuadrant.topRight.next == .bottomRight)
    }

    @Test("Reflows PDF hard line breaks and de-hyphenates wrapped English words")
    func reflowTextCleanup() {
        let raw = """
        这是一个被强制换行的
        中文段落，应该合并为一行。

        This is an aca-
        demic paper sentence
        that wraps across lines.
        """
        let paragraphs = PDFSmartReflowEngine.reflowExtractedText(raw)
        #expect(paragraphs.count == 2)
        #expect(paragraphs[0] == "这是一个被强制换行的中文段落，应该合并为一行。")
        #expect(paragraphs[1].contains("academic paper sentence that wraps across lines."))
    }
}
