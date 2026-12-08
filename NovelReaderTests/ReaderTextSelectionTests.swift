import Foundation
import XCTest
@testable import NovelReader

@MainActor
final class ReaderTextSelectionTests: XCTestCase {

    // MARK: - Word boundaries

    func testDoubleTapOnChineseTextSelectsTheContiguousRun() {
        let text = "他缓缓抬起头看向门外的江湖夜雨。"
        let range = ReaderTextSelectionResolver.wordRange(at: 2, in: text)
        let selected = ReaderTextSelectionResolver.selectedText(in: text, range: range)
        XCTAssertEqual(selected, "他缓缓抬起头看向门外的江湖夜雨")
    }

    func testDoubleTapOnLatinWordStopsAtWhitespace() {
        let text = "hello world again"
        let range = ReaderTextSelectionResolver.wordRange(at: 2, in: text)
        XCTAssertEqual(ReaderTextSelectionResolver.selectedText(in: text, range: range), "hello")
        let second = ReaderTextSelectionResolver.wordRange(at: 8, in: text)
        XCTAssertEqual(ReaderTextSelectionResolver.selectedText(in: text, range: second), "world")
    }

    func testPunctuationSplitsTheWord() {
        let text = "甲乙，丙丁。戊己"
        let range = ReaderTextSelectionResolver.wordRange(at: 3, in: text) // index of 丙
        XCTAssertEqual(ReaderTextSelectionResolver.selectedText(in: text, range: range), "丙丁")
    }

    func testOutOfBoundsIndexIsClampedInsteadOfTrapping() {
        let text = "短句"
        XCTAssertEqual(ReaderTextSelectionResolver.selectedText(
            in: text, range: ReaderTextSelectionResolver.wordRange(at: -100, in: text)), "短句")
        XCTAssertEqual(ReaderTextSelectionResolver.selectedText(
            in: text, range: ReaderTextSelectionResolver.wordRange(at: Int.max, in: text)), "短句")
        XCTAssertEqual(ReaderTextSelectionResolver.wordRange(at: 0, in: "").start, 0)
    }

    // MARK: - UTF-16 safety

    func testEitherUTF16UnitOfSupplementaryHanSelectsItsOwnWord() {
        let text = "A 𠮷野家"
        for index in [2, 3] {
            let range = ReaderTextSelectionResolver.wordRange(at: index, in: text)
            XCTAssertEqual(range, ReaderTextSelection(start: 2, end: 6))
            XCTAssertEqual(ReaderTextSelectionResolver.selectedText(in: text, range: range), "𠮷野家")
        }
    }

    func testSupplementaryScalarsBeforeTheTappedWordKeepUTF16Offsets() {
        let text = "𠮷 😀 𠀀林"
        for index in [6, 7, 8] {
            let range = ReaderTextSelectionResolver.wordRange(at: index, in: text)
            XCTAssertEqual(range, ReaderTextSelection(start: 6, end: 9))
            XCTAssertEqual(ReaderTextSelectionResolver.selectedText(in: text, range: range), "𠀀林")
        }
    }

    func testSupplementaryCharacterIsNeverCutInHalf() {
        // 😀 is 2 UTF-16 units. An index landing inside it must still produce a whole character.
        let text = "A😀B"
        XCTAssertEqual(Array(text.utf16).count, 4)
        for index in 0..<4 {
            let range = ReaderTextSelectionResolver.wordRange(at: index, in: text)
            let selected = ReaderTextSelectionResolver.selectedText(in: text, range: range)
            XCTAssertFalse(selected.unicodeScalars.contains { $0.value == 0xD83D || $0.value == 0xDE00 },
                           "不能返回半个代理对")
            XCTAssertFalse(selected.isEmpty)
        }
    }

    func testRangeEndingMidEmojiKeepsTheWholeCharacter() {
        let text = "甲😀乙"
        // UTF-16: 甲=0, high surrogate=1, low surrogate=2, 乙=3.
        let range = ReaderTextSelection(start: 0, end: 2) // ends inside the surrogate pair
        let selected = ReaderTextSelectionResolver.selectedText(in: text, range: range)
        XCTAssertEqual(selected, "甲", "不完整的代码点必须丢弃，而不是产出坏字符串")
    }

    func testSelectionRangeIsAlwaysNormalized() {
        let range = ReaderTextSelection(start: 9, end: 2)
        XCTAssertEqual(range.start, 2)
        XCTAssertEqual(range.end, 9)
    }

    func testClampedRangeSurvivesPageRerender() {
        let old = ReaderTextSelection(start: 50, end: 80)
        XCTAssertEqual(old.clamped(to: 60), ReaderTextSelection(start: 50, end: 60))
        XCTAssertEqual(old.clamped(to: 0), ReaderTextSelection(start: 0, end: 0))
        XCTAssertEqual(ReaderTextSelection(start: -5, end: 10).clamped(to: 20), ReaderTextSelection(start: 0, end: 10))
    }

    // MARK: - Context for AI explain

    func testContextWrapsSelectionAndTruncatesAtTheRequestedRadius() {
        let before = String(repeating: "前", count: 100)
        let after = String(repeating: "后", count: 100)
        let text = before + "目标词" + after
        let start = before.utf16.count
        let range = ReaderTextSelection(start: start, end: start + "目标词".utf16.count)
        let context = ReaderTextSelectionResolver.context(in: text, around: range, radius: 6)
        XCTAssertTrue(context.contains("【选中：目标词】"))
        XCTAssertEqual(context, String(repeating: "前", count: 6) + "【选中：目标词】" + String(repeating: "后", count: 6))
    }

    func testContextHandlesSelectionAtTheVeryStartAndEnd() {
        let text = "甲乙丙丁戊"
        let startContext = ReaderTextSelectionResolver.context(in: text, around: .init(start: 0, end: 1), radius: 3)
        XCTAssertEqual(startContext, "【选中：甲】乙丙丁")
        let endContext = ReaderTextSelectionResolver.context(
            in: text, around: .init(start: 4, end: 5), radius: 3
        )
        XCTAssertEqual(endContext, "乙丙丁【选中：戊】")
    }
}
