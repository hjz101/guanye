import AVFoundation
import Foundation
import Testing
@testable import NovelReader

@Suite("TTSPlayer Global Engine Tests")
@MainActor
struct TTSPlayerTests {
    @Test func splitSpeakableChunksIncludesTitleAndFiltersBlankLines() {
        let chunks = TTSPlayer.splitSpeakableChunks(
            title: "  第 1 章  初遇  ",
            text: "\r\n第一段。\r\n\r\n   \n第二段。\n"
        )
        #expect(chunks == ["第 1 章  初遇", "第一段。", "第二段。"])
    }

    @Test func utteranceRateMappingIsMonotonicAndBounded() {
        let slow = TTSPlayer.utteranceRate(forMultiplier: 0.5)
        let normal = TTSPlayer.utteranceRate(forMultiplier: 1.0)
        let fast = TTSPlayer.utteranceRate(forMultiplier: 2.0)

        #expect(slow < normal)
        #expect(normal < fast)
        #expect(abs(normal - Double(AVSpeechUtteranceDefaultSpeechRate)) < 0.001)
        #expect(slow >= Double(AVSpeechUtteranceMinimumSpeechRate))
        #expect(fast <= Double(AVSpeechUtteranceMaximumSpeechRate))
    }

    @Test func sleepTimerSupportsCountdownAndEndOfChapterModes() {
        let player = TTSPlayer()
        defer { player.stop() }

        player.setSleepAfterCurrentChapter()
        #expect(player.sleepTimerMode == .endOfChapter)
        #expect(player.formattedSleepRemaining == "播完本章")

        player.setSleepTimer(minutes: 30)
        #expect(player.formattedSleepRemaining == "30分")

        player.cancelSleepTimer()
        #expect(player.sleepTimerMode == .off)
        #expect(player.formattedSleepRemaining == nil)
    }

    @Test func paragraphNavigationAndScrubbingStayWithinBounds() {
        let player = TTSPlayer()
        defer { player.stop() }

        player.start(
            bookTitle: "测试书",
            chapterTitle: "第 1 章",
            text: "第一段\n第二段\n第三段"
        )

        #expect(player.isActive)
        #expect(player.paragraphs.count == 4)
        #expect(player.currentParagraphIndex == 0)

        player.nextParagraph()
        #expect(player.currentParagraphIndex == 1)

        player.jumpToParagraph(3)
        #expect(player.currentParagraphIndex == 3)
        #expect(player.currentExcerpt == "第三段")

        player.previousParagraph()
        #expect(player.currentParagraphIndex == 2)
    }
}
