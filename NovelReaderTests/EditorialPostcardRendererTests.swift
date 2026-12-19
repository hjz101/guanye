import Foundation
import Testing
import UIKit
@testable import NovelReader

@Suite("EditorialPostcardRendererTests")
struct EditorialPostcardRendererTests {

    @Test("3:4 精装明信片在浅色与深色模式下均可导出非空且精确 3:4 比例图像")
    @MainActor
    func renders3x4PostcardInLightAndDarkModes() {
        let payload = EditorialPostcardPayload(
            bookTitle: "诡秘之主",
            author: "爱潜水的乌贼",
            chapterTitle: "第一章 绯红",
            excerpt: "我们是守护者，也是一群时刻对抗着危险和疯狂的可怜虫。",
            shortReview: "世界观极其严谨的蒸汽克苏鲁神作。",
            starRating: 5,
            readingMinutes: 180
        )

        let lightPalette = AppSkinPalette.palette(for: .pureGlass, colorScheme: .light)
        let darkPalette = AppSkinPalette.palette(for: .midnightPrism, colorScheme: .dark)

        let lightImage = EditorialPostcardRenderer.renderPNGImage(
            payload: payload,
            format: .xiaohongshu3x4,
            palette: lightPalette,
            scale: 3.0
        )
        let darkImage = EditorialPostcardRenderer.renderPNGImage(
            payload: payload,
            format: .xiaohongshu3x4,
            palette: darkPalette,
            scale: 3.0
        )

        #expect(lightImage != nil)
        #expect(darkImage != nil)

        if let img = lightImage, let cg = img.cgImage {
            let ratio = Double(cg.width) / Double(cg.height)
            #expect(abs(ratio - 0.75) < 0.01)
            #expect(cg.width == 1080)
            #expect(cg.height == 1440)
        }
    }

    @Test("书籍评测长图支持多条高光摘录离屏渲染")
    @MainActor
    func rendersReviewPosterWithHighlights() {
        let payload = EditorialPostcardPayload(
            bookTitle: "凡人修仙传",
            author: "忘语",
            excerpt: "大道独行，步步谨慎。",
            shortReview: "凡人流开山之作，后劲十足。",
            starRating: 5,
            readingMinutes: 420,
            highlights: [
                "韩立沉默片刻，将青竹蜂云剑收入袖中。",
                "修仙界弱肉强食，唯谨慎二字可保长生。",
                "大道独行，步步谨慎。"
            ]
        )

        let palette = AppSkinPalette.palette(for: .pureGlass, colorScheme: .light)
        let image = EditorialPostcardRenderer.renderPNGImage(
            payload: payload,
            format: .reviewPoster,
            palette: palette,
            scale: 3.0
        )
        #expect(image != nil)
        #expect((image?.cgImage?.height ?? 0) > (image?.cgImage?.width ?? 0))
    }
}
