import Foundation
import Testing
@testable import NovelReader

@Suite("M6 听读精准句级同步测试")
struct CrossMediaSentenceSyncTests {

    @Test("解析 LRC / SRT / VTT 字幕时间轴")
    func subtitleParsersHandleAllThreeFormats() {
        let lrc = """
        [00:05.50]青云山巅，云雾缭绕。
        [00:12.25][01:02.00]少年负剑而立。
        """
        let lrcCues = SubtitleCueParser.parse(lrc, fileExtension: "lrc")
        #expect(lrcCues.count == 3)
        #expect(abs(lrcCues[0].startTime - 5.5) < 0.01)
        #expect(abs(lrcCues[1].startTime - 12.25) < 0.01)
        #expect(abs(lrcCues[2].startTime - 62.0) < 0.01)

        let srt = """
        1
        00:00:03,200 --> 00:00:06,500
        一剑光寒十九州。

        2
        00:01:05,000 --> 00:01:09,000
        江湖夜雨十年灯。
        """
        let srtCues = SubtitleCueParser.parse(srt, fileExtension: "srt")
        #expect(srtCues.count == 2)
        #expect(abs(srtCues[0].startTime - 3.2) < 0.01)
        #expect(abs(srtCues[1].startTime - 65.0) < 0.01)

        let vtt = """
        WEBVTT

        00:08.400 --> 00:11.000
        <i>长风破浪会有时</i>
        """
        let vttCues = SubtitleCueParser.parse(vtt, fileExtension: "vtt")
        #expect(vttCues.count == 1)
        #expect(vttCues[0].text == "长风破浪会有时")
    }

    @Test("N-gram 模糊匹配在轻微同音字噪声下仍可精准定位偏移")
    func fuzzySentenceMatcherLocatesWithNoiseAndRejectsUnrelated() {
        let chapter = "青云山巅，云雾缭绕。少年负剑而立，望向无尽苍穹。忽有一道剑光划破长空，直指北斗。"
        // Slight ASR typo: "无尽苍穹" -> "无尽苍穷"
        let hit = SentenceTextMatcher.matchOffset(for: "少年负剑而立望向无尽苍穷", in: chapter, minConfidence: 0.65)
        #expect(hit != nil)
        #expect(hit!.confidence >= 0.65)
        #expect(hit!.charOffset > 0)

        let unrelated = SentenceTextMatcher.matchOffset(for: "今天天气真不错我们去吃火锅吧", in: chapter, minConfidence: 0.65)
        #expect(unrelated == nil)
    }

    @Test("双向时间轴与字符偏移映射")
    func bidirectionalCueAndTimestampLookup() {
        let chapter = "第一句正文在这里。第二句正文紧随其后。第三句是结尾。"
        let raw: [(TimeInterval, String)] = [
            (0.0, "第一句正文在这里"),
            (10.0, "第二句正文紧随其后"),
            (22.5, "第三句是结尾")
        ]
        let aligned = SentenceTextMatcher.alignCues(raw, to: chapter)
        #expect(aligned.count == 3)
        #expect(aligned.allSatisfy { $0.charOffset >= 0 })

        let cueAt15 = SentenceTextMatcher.cue(at: 15.0, in: aligned)
        #expect(cueAt15?.text == "第二句正文紧随其后")

        let tsForThird = SentenceTextMatcher.timestamp(forCharOffset: aligned[2].charOffset, in: aligned)
        #expect(tsForThird == 22.5)

        let multiPara = "第一段开篇。\n\n第二段风起云涌。\n第三段落幕。"
        let hitSecond = SentenceTextMatcher.matchOffset(for: "第二段风起云涌", in: multiPara, minConfidence: 0.65)
        #expect(hitSecond != nil)
        #expect(SentenceTextMatcher.paragraphIndex(forCharOffset: hitSecond!.charOffset, in: multiPara) == 1)
    }
}
