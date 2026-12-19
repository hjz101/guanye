import CoreText
import Foundation
import Testing
import UIKit
@testable import NovelReader

@Suite("M4 真·古籍竖排模式测试")
struct VerticalTextPaginatorTests {

    @Test("竖排标点映射覆盖书名号、括号、引号、省略号与破折号")
    func verticalPunctuationNormalization() {
        let input = "《太虚剑典》（上卷）「引气入体」……——一剑光寒！"
        let normalized = VerticalTextPaginator.normalizePunctuationForVertical(input)
        #expect(normalized.contains("︽太虚剑典︾"))
        #expect(normalized.contains("︵上卷︶"))
        #expect(normalized.contains("﹁引气入体﹂"))
        #expect(normalized.contains("︙"))
        #expect(normalized.contains("︱"))
    }

    @Test("竖排属性字符串包含 kCTVerticalFormsAttributeName 且跳过行内段评气泡")
    func verticalAttributedChapterSetsVerticalFormsAndSkipsParagraphBubbles() {
        let config = ReaderTypographyConfig(
            fontFamily: .songti,
            fontSize: 19,
            lineSpacing: 10,
            paragraphSpacing: 14,
            horizontalMargin: 22,
            verticalInsetTop: 48,
            verticalInsetBottom: 42,
            theme: .paper,
            verticalWritingEnabled: true
        )
        let paraAnchor = CommentAnchor(
            id: "p0",
            paragraphIndex: 0,
            kind: .paragraph,
            count: 25,
            previewText: "热评",
            remoteURL: nil,
            title: "段评",
            nativeComments: []
        )
        let chapterAnchor = CommentAnchor(
            id: "ch",
            paragraphIndex: -1,
            kind: .chapter,
            count: 9,
            previewText: "章评",
            remoteURL: nil,
            title: "章评",
            nativeComments: []
        )
        let bundle = ChapterCommentsBundle(anchors: [paraAnchor, chapterAnchor])
        let attr = TextPaginator.buildAttributedChapter(
            title: "第一章 问道",
            content: "青云山巅，云雾缭绕。\n少年负剑而立，望向苍穹。",
            config: config,
            comments: bundle,
            showComments: true
        )

        #expect(attr.length > 0)
        let verticalKey = NSAttributedString.Key(rawValue: kCTVerticalFormsAttributeName as String)
        let isVertical = attr.attribute(verticalKey, at: 0, effectiveRange: nil) as? Bool
        #expect(isVertical == true)
        #expect(!attr.string.contains("25"))
        #expect(attr.string.contains("本章热评"))
    }

    @Test("竖排分页能完整切分多页且覆盖全部 UTF-16 字符")
    func verticalPaginationCoversFullChapter() {
        let config = ReaderTypographyConfig(
            fontFamily: .songti,
            fontSize: 20,
            lineSpacing: 10,
            paragraphSpacing: 14,
            horizontalMargin: 22,
            verticalInsetTop: 48,
            verticalInsetBottom: 42,
            theme: .paper,
            verticalWritingEnabled: true
        )
        let body = Array(repeating: "青山隐隐水迢迢，秋尽江南草未凋。二十四桥明月夜，玉人何处教吹箫。", count: 24).joined(separator: "\n")
        let attr = TextPaginator.buildAttributedChapter(title: "卷一 烟雨", content: body, config: config)
        let slices = TextPaginator.paginate(attributedText: attr, pageSize: CGSize(width: 390, height: 760), config: config)

        #expect(slices.count >= 2)
        #expect(slices.first?.range.location == 0)
        #expect(NSMaxRange(slices.last!.range) == attr.length)
    }

    @Test("古籍竖排热区镜像反转：左翻下一页、右翻上一页")
    func tapZoneHorizontalMirroring() {
        let classic = TapZonePreset.classic.configuration
        let rtl = classic.mirroredHorizontally
        #expect(classic[1, 0] == .previousPage)
        #expect(classic[1, 2] == .nextPage)
        #expect(rtl[1, 0] == .nextPage)
        #expect(rtl[1, 2] == .previousPage)
        #expect(rtl[1, 1] == .toggleHUD)
    }
}
