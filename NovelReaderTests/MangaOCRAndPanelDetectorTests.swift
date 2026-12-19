import CoreGraphics
import Foundation
import Testing
import UIKit
@testable import NovelReader

@Suite("M5 漫画生肉 OCR 气泡翻译与智能分镜测试")
struct MangaOCRAndPanelDetectorTests {

    @Test("气泡空间聚类：合并同一气泡相邻文本行并分离远处气泡")
    func bubbleClusterMergesAdjacentAndSeparatesDistant() {
        let lines: [MangaOCRTextLine] = [
            MangaOCRTextLine(text: "お前", normalizedRect: CGRect(x: 0.72, y: 0.10, width: 0.04, height: 0.14)),
            MangaOCRTextLine(text: "誰だ！", normalizedRect: CGRect(x: 0.67, y: 0.11, width: 0.04, height: 0.15)),
            MangaOCRTextLine(text: "逃げろ", normalizedRect: CGRect(x: 0.12, y: 0.65, width: 0.05, height: 0.14))
        ]
        let bubbles = MangaBubbleClusterer.cluster(lines: lines)
        #expect(bubbles.count == 2)
        // Top-right bubble first (RTL manga order)
        #expect(bubbles[0].text.contains("お前"))
        #expect(bubbles[0].text.contains("誰だ"))
        #expect(bubbles[1].text == "逃げろ")
    }

    @Test("漫画 OCR 译文磁盘缓存读写与清空")
    func mangaBubbleDiskCacheRoundTrip() {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("manga_ocr_test_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let key = "manga_chapter_01_page_01"
        let bubbles = [
            MangaTranslatedBubble(
                id: "b0",
                normalizedRect: CGRect(x: 0.6, y: 0.1, width: 0.25, height: 0.2),
                sourceText: "行くぞ！",
                translatedText: "出发吧！"
            )
        ]
        MangaBubbleDiskCache.save(bubbles, imageKey: key, targetLanguage: .simplifiedChinese, baseDir: tempDir)
        let loaded = MangaBubbleDiskCache.load(imageKey: key, targetLanguage: .simplifiedChinese, baseDir: tempDir)
        #expect(loaded == bubbles)
        #expect(MangaBubbleDiskCache.totalBytes(baseDir: tempDir) > 0)

        MangaBubbleDiskCache.clearAll(baseDir: tempDir)
        #expect(MangaBubbleDiskCache.load(imageKey: key, targetLanguage: .simplifiedChinese, baseDir: tempDir) == nil)
    }

    @Test("智能分镜检测：识别四格白边分镜并按 RTL/LTR 正确排序")
    func panelDetectorSplitsFourGridPanelsInOrder() {
        let size = CGSize(width: 400, height: 600)
        let renderer = UIGraphicsImageRenderer(size: size)
        let syntheticPage = renderer.image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            UIColor.black.setFill()
            // 2x2 dark panels separated by wide white gutters
            ctx.fill(CGRect(x: 20, y: 20, width: 160, height: 260))
            ctx.fill(CGRect(x: 220, y: 20, width: 160, height: 260))
            ctx.fill(CGRect(x: 20, y: 320, width: 160, height: 260))
            ctx.fill(CGRect(x: 220, y: 320, width: 160, height: 260))
        }

        let rtlPanels = MangaGuidedViewDetector.detectPanels(in: syntheticPage, rightToLeft: true)
        let ltrPanels = MangaGuidedViewDetector.detectPanels(in: syntheticPage, rightToLeft: false)

        #expect(rtlPanels.count == 4)
        #expect(ltrPanels.count == 4)
        // RTL: top-right panel comes before top-left panel
        #expect(rtlPanels[0].midX > rtlPanels[1].midX)
        // LTR: top-left panel comes before top-right panel
        #expect(ltrPanels[0].midX < ltrPanels[1].midX)
    }
}
