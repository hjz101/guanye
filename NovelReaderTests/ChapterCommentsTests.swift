import Foundation
import Testing
@testable import NovelReader

struct ChapterCommentsTests {
    @Test func parserExtractsLegadoParagraphGodAndChapterComments() {
        let svg = #"<svg xmlns="http://www.w3.org/2000/svg"><text>神评论</text><text>这一段伏笔埋得太深了</text></svg>"#
        let svgB64 = Data(svg.utf8).base64EncodedString()
        let godMeta = #"{"js":"showCmt('https://comment.example.com/god/1','番茄','段评')"}"#
        let chapterMeta = #"{"click":"showFanqieComment(\"https://comment.example.com/chapter/101\",\"本章说\")"}"#

        let rawHTML = """
        <div rs-native>第一段正文落雪无声。<comment count="42" onPress="java.showReadingBrowser('https://comment.example.com/para/0','番茄段评')"></comment></div>
        <img src="data:image/svg+xml;base64,\(svgB64),\(godMeta)">
        <div rs-native>第二段正文剑光如昼。<comment count="7" onPress="java.showReadingBrowser('https://comment.example.com/para/1','七猫段评')"></comment></div>
        <img src="https://img.example.com/shuqi_god_card_svg?text=%E8%BF%99%E4%B8%80%E5%89%91%E5%A4%AA%E5%B8%85%E4%BA%86&v=4">
        <img src="data:image/svg+xml;base64,PHN2Zz48L3N2Zz4=,\(chapterMeta)">
        """

        let parsed = ChapterCommentParser.parse(rawHTML)

        #expect(parsed.plainText == "第一段正文落雪无声。\n第二段正文剑光如昼。")

        let paraMap = parsed.comments.paragraphAnchorsByIndex
        #expect(paraMap.count == 2)
        #expect(paraMap[0]?.count == 42)
        #expect(paraMap[0]?.remoteURL == "https://comment.example.com/para/0")
        #expect(paraMap[0]?.title == "番茄段评")
        #expect(paraMap[1]?.count == 7)
        #expect(paraMap[1]?.title == "七猫段评")

        let godMap = parsed.comments.godCommentsByParagraphIndex
        #expect(godMap[0]?.first?.previewText == "这一段伏笔埋得太深了")
        #expect(godMap[0]?.first?.remoteURL == "https://comment.example.com/god/1")
        #expect(godMap[1]?.first?.previewText == "这一剑太帅了")

        let chapterAnchor = parsed.comments.chapterAnchor
        #expect(chapterAnchor != nil)
        #expect(chapterAnchor?.paragraphIndex == -1)
        #expect(chapterAnchor?.remoteURL == "https://comment.example.com/chapter/101")
    }

    @Test func paginatorEmbedsCommentAnchorAttributesOnlyWhenEnabled() {
        let config = ReaderTypographyConfig(
            fontFamily: .songti,
            fontSize: 18,
            lineSpacing: 8,
            paragraphSpacing: 12,
            horizontalMargin: 20,
            verticalInsetTop: 40,
            verticalInsetBottom: 40,
            theme: .paper
        )
        let bundle = MockCustomAPIProvider.comments(bookID: "mock-changan", chapterIndex: 0)
        #expect(!bundle.paragraphAnchorsByIndex.isEmpty)
        #expect(!bundle.godCommentsByParagraphIndex.isEmpty)
        #expect(bundle.chapterAnchor != nil)

        let text = "第一段正文。\n第二段正文。\n第三段正文。\n第四段正文。"

        let withComments = TextPaginator.buildAttributedChapter(
            title: "第一章",
            content: text,
            config: config,
            comments: bundle,
            showComments: true
        )
        var foundAnchorIDs = Set<String>()
        withComments.enumerateAttribute(
            .novelCommentAnchorID,
            in: NSRange(location: 0, length: withComments.length)
        ) { value, _, _ in
            if let id = value as? String {
                foundAnchorIDs.insert(id)
            }
        }
        #expect(!foundAnchorIDs.isEmpty)
        #expect(withComments.string.contains("神评｜"))
        #expect(withComments.string.contains("本章说"))

        let withoutComments = TextPaginator.buildAttributedChapter(
            title: "第一章",
            content: text,
            config: config,
            comments: bundle,
            showComments: false
        )
        var hiddenAnchorIDs = Set<String>()
        withoutComments.enumerateAttribute(
            .novelCommentAnchorID,
            in: NSRange(location: 0, length: withoutComments.length)
        ) { value, _, _ in
            if let id = value as? String {
                hiddenAnchorIDs.insert(id)
            }
        }
        #expect(hiddenAnchorIDs.isEmpty)
        #expect(!withoutComments.string.contains("神评｜"))
    }
}
