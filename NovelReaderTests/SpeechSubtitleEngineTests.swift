import Foundation
import Testing
@testable import NovelReader

@Suite("端侧语音转字幕引擎（有声书 + 短剧共享）")
struct SpeechSubtitleEngineTests {

    @Test("语音词段按停顿、字数与句末标点准确切分为 SRT 字幕并无损往返解析")
    func segmentChunkingAndSRTRoundTrip() {
        let segments: [SpeechWordSegment] = [
            .init(text: "暴雨", timestamp: 0.2, duration: 0.4),
            .init(text: "倾盆而下。", timestamp: 0.65, duration: 0.8),
            .init(text: "谁在", timestamp: 2.4, duration: 0.3),
            .init(text: "门外？", timestamp: 2.75, duration: 0.45),
            .init(text: "Hello", timestamp: 4.1, duration: 0.3),
            .init(text: "world", timestamp: 4.45, duration: 0.4)
        ]

        let cues = OnDeviceSpeechSubtitleEngine.buildCues(from: segments, maxCharsPerCue: 20, maxPauseGap: 0.7)
        #expect(cues.count == 3)
        #expect(cues[0].text == "暴雨倾盆而下。")
        #expect(cues[1].text == "谁在门外？")
        #expect(cues[2].text == "Hello world")

        let srt = OnDeviceSpeechSubtitleEngine.formatSRT(cues)
        let reparsed = VideoSubtitleParser.parse(srt)
        #expect(reparsed.count == 3)
        #expect(reparsed[2].text == "Hello world")
    }

    @Test("双语字幕解析与合并保留原台词并叠加中文译文")
    func bilingualMergePreservesOriginal() {
        let original = [
            VideoSubtitleCue(startTime: 0.0, endTime: 2.5, text: "The night is dark."),
            VideoSubtitleCue(startTime: 2.6, endTime: 5.0, text: "Stay close to me.")
        ]
        let reply = """
        0|夜色深沉。
        1|紧跟着我。
        """
        let map = OnDeviceSpeechSubtitleEngine.parseNumberedTranslations(reply)
        let merged = OnDeviceSpeechSubtitleEngine.mergeBilingualCues(original: original, translations: map)

        #expect(merged.count == 2)
        #expect(merged[0].text == "The night is dark.\n夜色深沉。")
        #expect(merged[1].text == "Stay close to me.\n紧跟着我。")
    }

    @Test("字幕缓存磁盘持久化写入与读取正常")
    @MainActor
    func subtitleDiskCacheRoundTrip() {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SpeechSubtitleTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let engine = OnDeviceSpeechSubtitleEngine(cacheDirectory: dir)
        let cues = [VideoSubtitleCue(startTime: 1.0, endTime: 3.5, text: "第一句字幕")]
        engine.saveCachedCues(cues, forKey: "test_ep_1")

        let loaded = engine.loadCachedCues(forKey: "test_ep_1")
        #expect(loaded?.count == 1)
        #expect(loaded?.first?.text == "第一句字幕")
    }
}
