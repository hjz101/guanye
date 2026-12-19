import CoreGraphics
import Foundation
import Testing
import UIKit
@testable import NovelReader

@Suite("MangaImageEnhancer")
struct MangaImageEnhancerTests {
    @Test("Detects wide spreads using 1.15 aspect ratio threshold")
    func wideSpreadDetection() {
        #expect(MangaSpreadLayoutEngine.isWideSpread(size: CGSize(width: 1600, height: 1000)) == true)
        #expect(MangaSpreadLayoutEngine.isWideSpread(size: CGSize(width: 800, height: 1200)) == false)
        #expect(MangaSpreadLayoutEngine.isWideSpread(size: CGSize(width: 1100, height: 1000)) == false)
    }

    @Test("Smart spread pairing preserves solo cover and solo wide spreads in RTL and LTR")
    func smartSpreadRows() {
        let portrait = CGSize(width: 800, height: 1200)
        let wide = CGSize(width: 1800, height: 1200)
        let sizes = [portrait, portrait, portrait, wide, portrait, portrait]

        let rtl = MangaSpreadLayoutEngine.smartSpreadRows(pageSizes: sizes, doublePage: true, rightToLeft: true, preserveCoverSingle: true)
        #expect(rtl == [[0], [2, 1], [3], [5, 4]])

        let ltr = MangaSpreadLayoutEngine.smartSpreadRows(pageSizes: sizes, doublePage: true, rightToLeft: false, preserveCoverSingle: true)
        #expect(ltr == [[0], [1, 2], [3], [4, 5]])

        let single = MangaSpreadLayoutEngine.smartSpreadRows(pageSizes: sizes, doublePage: false, rightToLeft: true)
        #expect(single.count == 6)
    }

    @Test("CoreImage crispInk and warmPaper filters produce valid output images")
    func filterPipeline() {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32))
        let sample = renderer.image { ctx in
            UIColor.lightGray.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
            UIColor.darkGray.setFill()
            ctx.fill(CGRect(x: 8, y: 8, width: 16, height: 16))
        }
        let crisp = MangaImageEnhancer.shared.enhance(sample, mode: .crispInk, cacheKey: "test-crisp")
        let warm = MangaImageEnhancer.shared.enhance(sample, mode: .warmPaper, cacheKey: "test-warm")
        #expect(crisp.cgImage != nil)
        #expect(warm.cgImage != nil)
    }
}
