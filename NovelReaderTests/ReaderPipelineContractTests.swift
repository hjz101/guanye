import CoreGraphics
import Testing
import UIKit
@testable import NovelReader

struct ReaderPipelineContractTests {
    private static func makeConfig(dualColumn: Bool = false) -> ReaderTypographyConfig {
        ReaderTypographyConfig(
            fontFamily: .system,
            fontSize: 18,
            lineSpacing: 10,
            paragraphSpacing: 14,
            horizontalMargin: 22,
            verticalInsetTop: 48,
            verticalInsetBottom: 42,
            theme: .paper,
            dualColumnInLandscape: dualColumn
        )
    }

    @Test("Paginated slices form exact contiguous partition preserving first and last chapter characters")
    func paginationPreservesFirstAndLastCharactersWithoutLoss() {
        let paragraphs = (1...24).map { idx in
            "第\(idx)段首字测试：长安城秋风骤起，檐下灯火明灭，少年收起折扇走向石阶尽头尾字\(idx)。"
        }
        let body = paragraphs.joined(separator: "\n")
        let config = Self.makeConfig()
        let attributed = TextPaginator.buildAttributedChapter(
            title: "第六十九章 倚河（续）",
            content: body,
            config: config
        )

        let pageSize = CGSize(width: 393, height: 760)
        let slices = TextPaginator.paginate(attributedText: attributed, pageSize: pageSize, config: config)
        #expect(slices.count >= 2)

        // Exact contiguous partition covering [0, attributed.length)
        #expect(slices.first?.range.location == 0)
        var cursor = 0
        for (idx, slice) in slices.enumerated() {
            #expect(slice.pageIndex == idx)
            #expect(slice.range.location == cursor)
            #expect(slice.range.length > 0)
            cursor += slice.range.length
        }
        #expect(cursor == attributed.length)

        // Reconstructed text across all slices preserves the very first and very last body words
        let reconstructed = slices.map {
            TextPaginator.pageAttributedSubstring(from: attributed, range: $0.range).string
        }.joined()
        #expect(reconstructed.contains("第1段首字测试"))
        #expect(reconstructed.contains("尾字24。"))
    }

    @Test("Dual-column landscape pagination also preserves exact contiguous partition")
    func dualColumnPaginationPreservesAllText() {
        let body = (1...20).map { "双栏测试段落\($0)：风起青萍之末，云卷长空万里。" }.joined(separator: "\n")
        let config = Self.makeConfig(dualColumn: true)
        let attributed = TextPaginator.buildAttributedChapter(title: "第一章 双栏", content: body, config: config)
        let landscapeSize = CGSize(width: 844, height: 390)
        #expect(TextPaginator.isDualColumnActive(in: landscapeSize, config: config))

        let slices = TextPaginator.paginate(attributedText: attributed, pageSize: landscapeSize, config: config)
        #expect(!slices.isEmpty)
        let total = slices.reduce(0) { $0 + $1.range.length }
        #expect(total == attributed.length)
        let lastSliceText = TextPaginator.pageAttributedSubstring(from: attributed, range: slices.last!.range).string
        #expect(lastSliceText.contains("双栏测试段落20"))
    }

    @Test("ReaderTypographyConfig.resolvedCSS supplies unified default and custom god-comment/bubble styles")
    func resolvedCSSContractIsUnified() {
        let defaultResolved = Self.makeConfig().resolvedCSS
        #expect(defaultResolved.godCommentTag.color != nil)
        #expect(defaultResolved.godComment.hasBoxDecoration)
        #expect(defaultResolved.commentBubble.before.text == "〔")
        #expect(defaultResolved.commentBubble.after.text == "〕")

        let customConfig = ReaderTypographyConfig(
            fontFamily: .system,
            fontSize: 18,
            lineSpacing: 10,
            paragraphSpacing: 14,
            horizontalMargin: 22,
            verticalInsetTop: 48,
            verticalInsetBottom: 42,
            theme: .paper,
            godCommentCSS: ".god-comment-tag { color: #FFFFFF; background-color: #A84538; border-radius: 4px; }"
        )
        let customResolved = customConfig.resolvedCSS
        #expect(customResolved.usesCustomGodCSS)
        #expect(customResolved.godCommentTag.backgroundColor != nil)
        #expect(customResolved.godCommentTag.color != nil)
    }
}
