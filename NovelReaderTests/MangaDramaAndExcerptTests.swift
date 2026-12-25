import CoreGraphics
import Foundation
import Testing
import UIKit
@testable import NovelReader

@Suite("漫画有声漫剧模式、分镜摘录与双页偏移")
struct MangaDramaAndExcerptTests {

    @Test("气泡按日漫右到左阅读顺序精准归属至目标分镜")
    func matchBubblesRespectsPanelAndRTLOrder() {
        let panel = CGRect(x: 0.0, y: 0.0, width: 1.0, height: 0.5)
        let bLeft = MangaTranslatedBubble(
            id: "b-left",
            normalizedRect: CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.15),
            sourceText: "左气泡",
            translatedText: "第二句"
        )
        let bRight = MangaTranslatedBubble(
            id: "b-right",
            normalizedRect: CGRect(x: 0.7, y: 0.1, width: 0.2, height: 0.15),
            sourceText: "右气泡",
            translatedText: "第一句"
        )
        let bOutside = MangaTranslatedBubble(
            id: "b-out",
            normalizedRect: CGRect(x: 0.3, y: 0.75, width: 0.2, height: 0.15),
            sourceText: "下格",
            translatedText: "不属于本格"
        )

        let rtl = MangaMotionDramaEngine.matchBubbles(in: panel, from: [bLeft, bRight, bOutside], rightToLeft: true)
        #expect(rtl.count == 2)
        #expect(rtl[0].translatedText == "第一句")
        #expect(rtl[1].translatedText == "第二句")

        let ltr = MangaMotionDramaEngine.matchBubbles(in: panel, from: [bLeft, bRight, bOutside], rightToLeft: false)
        #expect(ltr[0].translatedText == "第二句")
    }

    @Test("漫画分镜裁切、自动去白边与竖版多格长图拼接均输出有效图像")
    func cropTrimAndStitchPanels() {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 200, height: 300))
        let syntheticPage = renderer.image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 300))
            UIColor.black.setFill()
            ctx.fill(CGRect(x: 30, y: 40, width: 140, height: 100))
            ctx.fill(CGRect(x: 30, y: 160, width: 140, height: 100))
        }

        let topPanel = MangaPanelExcerptService.cropPanel(from: syntheticPage, normalizedRect: CGRect(x: 0, y: 0, width: 1, height: 0.5))
        let bottomPanel = MangaPanelExcerptService.cropPanel(from: syntheticPage, normalizedRect: CGRect(x: 0, y: 0.5, width: 1, height: 0.5))
        #expect(topPanel != nil)
        #expect(bottomPanel != nil)

        let trimmed = MangaPanelExcerptService.trimUniformMargins(from: syntheticPage)
        #expect(trimmed.size.width < syntheticPage.size.width || trimmed.size.height < syntheticPage.size.height)

        let stitched = MangaPanelExcerptService.stitchVertically([topPanel!, bottomPanel!])
        #expect(stitched != nil)
        #expect((stitched?.size.height ?? 0) > (topPanel?.size.height ?? 0))
    }

    @Test("双页跨页偏移 +1 页校正切换可正确配对封面与跨页")
    func doublePageSpreadOffsetAlignment() {
        let sizes = Array(repeating: CGSize(width: 800, height: 1200), count: 5)
        let withOffset = MangaSpreadLayoutEngine.smartSpreadRows(pageSizes: sizes, doublePage: true, rightToLeft: true, preserveCoverSingle: true)
        #expect(withOffset == [[0], [2, 1], [4, 3]])

        let withoutOffset = MangaSpreadLayoutEngine.smartSpreadRows(pageSizes: sizes, doublePage: true, rightToLeft: true, preserveCoverSingle: false)
        #expect(withoutOffset == [[1, 0], [3, 2], [4]])
    }
}
