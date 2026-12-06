import Foundation
import XCTest
@testable import NovelReader

final class InBookSearchTests: XCTestCase {
    func testOpeningSentenceSearchCoordinatesAgreeWithAnOptionalRepeatedHeading() {
        for heading in ["", "第一章 风雪夜归人\r\n"] {
            let raw = heading + "\r\n 风雪夜归人。 \r\n\r\n😀又见风雪夜归人。\r\n完整尾文。"
            let matches = ChapterBodyText.searchMatches(chapterIndex: 3, chapterTitle: "第一章 风雪夜归人", content: raw, needle: "风雪夜归人")
            XCTAssertEqual(matches.map(\.paragraphText), ["风雪夜归人。", "😀又见风雪夜归人。"])
            XCTAssertEqual(matches.map(\.bodyParagraphIndex), [0, 1])
            XCTAssertEqual(matches.map(\.localHitRange), [NSRange(location: 0, length: 5), NSRange(location: 4, length: 5)])
        }
    }

    func testSearchUsesStrippedBodyParagraphsAndLocalUTF16Occurrences() throws {
        let raw = "春天\r\n\r\n  😀春天与春天  \r\n 第二段春天 \n"
        let matches = ChapterBodyText.searchMatches(chapterIndex: 7, chapterTitle: "春天", content: raw, needle: "春天")
        XCTAssertEqual(matches.count, 3)
        XCTAssertEqual(matches.map(\.bodyParagraphIndex), [0, 0, 1])
        XCTAssertEqual(matches.map(\.paragraphOccurrence), [0, 1, 0])
        XCTAssertEqual(matches.map(\.chapterIndex), [7, 7, 7])
        XCTAssertEqual(matches[0].localHitRange, NSRange(location: 2, length: 2))
        XCTAssertEqual(matches[1].localHitRange, NSRange(location: 5, length: 2))
        let body = TextPaginator.stripDuplicateLeadingTitle(chapterTitle: "春天", content: raw)
        for paragraph in ChapterBodyText.paragraphs(in: body) {
            XCTAssertEqual((body as NSString).substring(with: paragraph.range), paragraph.text)
        }
    }

    func testSnippetBoundsNeverSplitAnEmojiOrComposedCharacter() throws {
        let paragraph = String(repeating: "👨‍👩‍👧‍👦e\u{301}", count: 12) + "目标" + String(repeating: "😀", count: 30)
        let match = try XCTUnwrap(ChapterBodyText.searchMatches(chapterIndex: 0, chapterTitle: "章节", content: paragraph, needle: "目标").first)
        XCTAssertTrue(match.snippet.contains("目标"))
        XCTAssertFalse(match.snippet.contains("\u{FFFD}"))
        let snippet = match.snippet.trimmingCharacters(in: CharacterSet(charactersIn: "…"))
        XCTAssertTrue(paragraph.contains(snippet))
    }

    func testEarlierOccurrenceDeletionPreservesTheSelectedSurvivor() throws {
        let raw = "目标 一 目标 二 目标 三"
        let prepared = try prepare(raw, hit: 1, rules: [rule("^目标 一 ")])
        XCTAssertEqual(prepared.displayText, "目标 二 目标 三")
        XCTAssertEqual(prepared.searchPosition, ChapterBodyPosition(paragraphIndex: 0, localUTF16Offset: 0))
    }

    func testIdentityRulesKeepTheExactSelectedOccurrence() throws {
        let prefix = String(repeating: "前文", count: 30)
        let raw = "首段目标\n" + prefix + "目标 TARGET 后文目标"
        let literal = ReplaceRuleSnapshot(name: "literal identity", pattern: "目标", replacement: "目标", isRegex: false, isEnabled: true, scope: "")
        for identity in [literal, rule("目标", replacement: "目标"), rule("(?<=目)(?=标)")] {
            let prepared = try prepare(raw, hit: 1, rules: [identity])
            XCTAssertEqual(prepared.cleanedText, raw)
            XCTAssertEqual(prepared.searchPosition, ChapterBodyPosition(paragraphIndex: 1, localUTF16Offset: prefix.utf16.count), identity.name)
        }
    }

    func testDeletedNeedleFallsBackWithinItsOwnParagraph() throws {
        let raw = "第一段\nprefix 目标 suffix\n后面仍有目标"
        let prepared = try prepare(raw, rules: [rule("(?<=prefix )目标")])
        XCTAssertEqual(prepared.displayText, "第一段\nprefix  suffix\n后面仍有目标")
        XCTAssertEqual(prepared.searchPosition, ChapterBodyPosition(paragraphIndex: 1, localUTF16Offset: 0))
    }

    func testDeletingAPreviousParagraphPreservesTheSelectedParagraph() throws {
        let prepared = try prepare("删除前段\n选中 目标\n尾段 目标", rules: [rule("^删除前段\n")])
        XCTAssertEqual(prepared.searchPosition, ChapterBodyPosition(paragraphIndex: 0, localUTF16Offset: 3))
        XCTAssertEqual(prepared.cleanedText, "选中 目标\n尾段 目标")
    }

    func testDeletingSelectedParagraphFallsForwardAndAtTheEndFallsBack() throws {
        let forward = try prepare("前段\n选中 目标\n尾段 目标", rules: [rule("^选中 目标\n")])
        XCTAssertEqual(forward.searchPosition, ChapterBodyPosition(paragraphIndex: 1, localUTF16Offset: 0))
        let backward = try prepare("前段\n选中 目标", rules: [rule("\n选中 目标$")])
        XCTAssertEqual(backward.searchPosition, ChapterBodyPosition(paragraphIndex: 0, localUTF16Offset: 0))
        let empty = try prepare("选中 目标", rules: [rule(".*")])
        XCTAssertNil(empty.searchPosition)
        XCTAssertEqual(empty.cleanedText, "")
    }

    func testCrossNewlineRegexMergesParagraphsWithoutChangingRuleSemantics() throws {
        let raw = "前段 keep\n选中 目标 后文\n尾段 目标"
        let prepared = try prepare(raw, rules: [rule("keep\n选中 ", replacement: "keep merged ")])
        XCTAssertEqual(prepared.cleanedText, "前段 keep merged 目标 后文\n尾段 目标")
        let expected = ("前段 keep merged 目标 后文" as NSString).range(of: "目标").location
        XCTAssertEqual(prepared.searchPosition, ChapterBodyPosition(paragraphIndex: 0, localUTF16Offset: expected))
    }

    func testReplacementCanInsertParagraphsBeforeTheSelectedHit() throws {
        let prepared = try prepare("前段\n选中 目标 后文\n尾段 目标", rules: [rule("选中 ", replacement: "选中\n插入\n")])
        XCTAssertEqual(prepared.cleanedText, "前段\n选中\n插入\n目标 后文\n尾段 目标")
        XCTAssertEqual(prepared.searchPosition, ChapterBodyPosition(paragraphIndex: 3, localUTF16Offset: 0))
    }

    func testChineseConversionKeepsEmojiAndSelectedParagraphCoordinates() throws {
        let prepared = try prepare("前段目標\n😀臺灣目標和目標", needle: "目標", hit: 2, script: .simplified)
        XCTAssertEqual(prepared.displayText, "前段目标\n😀台湾目标和目标")
        XCTAssertEqual(prepared.searchPosition, ChapterBodyPosition(paragraphIndex: 1, localUTF16Offset: 7))
        let traditional = try prepare("😀台湾目标", script: .traditional)
        XCTAssertEqual(traditional.displayText, "😀台灣目標")
        XCTAssertEqual(traditional.searchPosition, ChapterBodyPosition(paragraphIndex: 0, localUTF16Offset: 4))
    }

    func testRenderedCoordinatesExcludeTitleBadgesAndGodComments() throws {
        let body = "第一段目标\n😀正文目标 TARGET"
        let prepared = try prepare(body, hit: 1)
        let config = ReaderTypographyConfig(fontFamily: .system, fontSize: 18, lineSpacing: 8, paragraphSpacing: 12, horizontalMargin: 20, verticalInsetTop: 40, verticalInsetBottom: 40, theme: .paper)
        let attributed = TextPaginator.buildAttributedChapter(
            title: "目标章节", content: prepared.displayText, config: config,
            comments: ChapterCommentsBundle(anchors: [
                CommentAnchor(id: "badge", paragraphIndex: 0, kind: .paragraph, count: 3, previewText: "目标"),
                CommentAnchor(id: "god", paragraphIndex: 0, kind: .godComment, count: 1, previewText: "评论目标")
            ])
        )
        let position = try XCTUnwrap(prepared.searchPosition)
        let offset = try XCTUnwrap(ChapterBodyText.renderedOffset(for: position, in: attributed))
        XCTAssertEqual(offset, (attributed.string as NSString).range(of: "目标 TARGET").location)
        XCTAssertEqual(attributed.attribute(.novelParagraphIndex, at: offset, effectiveRange: nil) as? Int, 1)
        XCTAssertNil(attributed.attribute(.novelCommentAnchorID, at: offset, effectiveRange: nil))
        XCTAssertNil(attributed.attribute(.novelChapterTitleLine, at: offset, effectiveRange: nil))
    }

    private func prepare(_ body: String, needle: String = "目标", hit: Int = 0, rules: [ReplaceRuleSnapshot] = [], script: ChineseScriptMode = .original) throws -> ChapterBodyText.Prepared {
        let matches = ChapterBodyText.searchMatches(chapterIndex: 0, chapterTitle: "章节", content: body, needle: needle, limit: 20)
        XCTAssertTrue(matches.indices.contains(hit))
        let selected = try XCTUnwrap(matches.indices.contains(hit) ? matches[hit] : nil)
        return ChapterBodyText.prepare(body, rules: rules, bookTitle: "测试", scriptMode: script, searchMatch: selected)
    }

    private func rule(_ pattern: String, replacement: String = "") -> ReplaceRuleSnapshot {
        ReplaceRuleSnapshot(name: "test", pattern: pattern, replacement: replacement, isRegex: true, isEnabled: true, scope: "")
    }
}
