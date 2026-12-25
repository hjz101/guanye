import AVFoundation
import Foundation
import Testing
@testable import NovelReader

struct TTSAudioDramaAndExportTests {
    @Test func dialogueEmotionInferenceAndQuantizedEffectiveRate() {
        let whisperSegs = TTSDialogueSplitter.attributedSegments(
            in: "林婉轻声说道：“今夜风大，切莫惊动守卫。”",
            knownCharacters: ["林婉"]
        )
        let whisperLine = whisperSegs?.first(where: { $0.role == .dialogue })
        #expect(whisperLine?.speakerName == "林婉")
        #expect(whisperLine?.emotion == .whisper)

        let angrySegs = TTSDialogueSplitter.attributedSegments(
            in: "赵玖拍案怒道：“尔等竟敢临阵脱逃，罪不容赦！”",
            knownCharacters: ["赵玖"]
        )
        let angryLine = angrySegs?.first(where: { $0.role == .dialogue })
        #expect(angryLine?.emotion == .angry)

        let sadSegs = TTSDialogueSplitter.segments(in: "老者长叹一声：“故人皆已不在了。”")
        #expect(sadSegs?.first(where: { $0.role == .dialogue })?.emotion == .sad)

        let neutralRate = TTSDialogueSplitter.effectiveRate(baseRate: 1.25, emotion: .angry, emotionEnabled: false)
        let angryRate = TTSDialogueSplitter.effectiveRate(baseRate: 1.25, emotion: .angry, emotionEnabled: true)
        let whisperRate = TTSDialogueSplitter.effectiveRate(baseRate: 1.25, emotion: .whisper, emotionEnabled: true)
        #expect(neutralRate == 1.25)
        #expect(angryRate > neutralRate)
        #expect(whisperRate < neutralRate)
    }

    @Test func audiobookExporterStitchesWavSegmentsIntoPlayableM4BWithMarkers() async throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("M4BExportTest-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        // Synthesize two tiny 0.35s 16-bit mono PCM WAV clips
        let clip1 = tempDir.appendingPathComponent("seg1.wav")
        let clip2 = tempDir.appendingPathComponent("seg2.wav")
        let wavData = Self.makeSilentWAV(durationSeconds: 0.35, sampleRate: 16_000)
        try wavData.write(to: clip1)
        try wavData.write(to: clip2)

        let result = try await TTSAudiobookExporter.exportM4B(
            bookTitle: "绍宋",
            author: "榴弹怕水",
            chapters: [
                TTSAudiobookChapterInput(chapterIndex: 0, title: "第一章 初醒", segmentURLs: [clip1]),
                TTSAudiobookChapterInput(chapterIndex: 1, title: "第二章 渡江", segmentURLs: [clip2])
            ],
            outputDirectory: tempDir
        )

        #expect(result.fileURL.pathExtension == "m4b")
        #expect(fm.fileExists(atPath: result.fileURL.path))
        #expect(result.includedSegments == 2)
        #expect(result.chapterMarkers.count == 2)
        #expect(result.chapterMarkers[0].title == "第一章 初醒")
        #expect(result.chapterMarkers[1].title == "第二章 渡江")
        #expect(result.chapterMarkers[1].startSeconds > 0.2)
        #expect(result.totalDurationSeconds >= 0.6)

        let attrs = try fm.attributesOfItem(atPath: result.fileURL.path)
        let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
        #expect(size > 1_000)
    }

    @Test @MainActor func splitSpeakableChunksSkipsAuthorPSAndVoteBoilerplateWhenEnabledWithoutTouchingStoryProse() {
        let chapter = """
        暮色渐浓，建康城头鼓角齐鸣，岳飞亲自巡视江防。
        城中百姓听说前线捷报，无不欢呼雀跃，纷纷拿出家藏米粮犒军，这番景象让人想起昔日开封旧事，足足热闹了大半宿。
        （本章完）
        PS：感谢各位大佬的打赏，明天继续加更！
        顺手求一波双倍月票和推荐票，谢谢大家！
        """

        let kept = TTSPlayer.splitSpeakableChunks(title: "第十章 捷报", text: chapter, skipAuthorNotes: false)
        #expect(kept.count == 6)

        let skipped = TTSPlayer.splitSpeakableChunks(title: "第十章 捷报", text: chapter, skipAuthorNotes: true)
        #expect(skipped.count == 3)
        #expect(skipped[0] == "第十章 捷报")
        #expect(skipped[1].contains("建康城头"))
        #expect(skipped[2].contains("开封旧事"))
        #expect(!skipped.joined().contains("求一波双倍月票"))
    }

    @Test @MainActor func pronunciationStoreRespectsLongestMatchPerBookOverrideAndPreventsDoubleRewrite() {
        let suiteName = "test.tts.pronunciation.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = TTSPronunciationStore(defaults: defaults)
        let bookA = UUID()
        let bookB = UUID()

        // Classic presets install idempotently
        let firstAdded = store.installClassicPresets()
        #expect(firstAdded == TTSPronunciationStore.builtInClassicPresets.count)
        #expect(store.installClassicPresets() == 0)

        // Single-pass scan avoids double-rewriting replacement output ("单于" -> "蝉于" must not then rewrite "于")
        #expect(store.upsertRule(source: "于", spoken: "余", bookID: nil))
        #expect(store.apply(to: "单于率军巡视阿房宫与龟兹。", bookID: bookA) == "蝉于率军巡视额旁宫与秋慈。")

        // Longest-match & per-book override take priority over global rules
        #expect(store.upsertRule(source: "长孙无忌", spoken: "掌孙无忌", bookID: nil))
        #expect(store.upsertRule(source: "单于", spoken: "善玉", bookID: bookA))
        #expect(store.apply(to: "单于会见长孙无忌", bookID: bookA) == "善玉会见掌孙无忌")
        #expect(store.apply(to: "单于会见长孙无忌", bookID: bookB) == "蝉于会见掌孙无忌")

        // Disabling master toggle returns raw text unchanged
        store.isEnabled = false
        #expect(store.apply(to: "单于率军", bookID: bookA) == "单于率军")
    }

    private static func makeSilentWAV(durationSeconds: Double, sampleRate: Int) -> Data {
        let sampleCount = Int(durationSeconds * Double(sampleRate))
        let dataBytes = UInt32(sampleCount * 2)
        var data = Data(capacity: 44 + Int(dataBytes))
        func appendLE<T: FixedWidthInteger>(_ v: T) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: "RIFF".utf8)
        appendLE(UInt32(36) + dataBytes)
        data.append(contentsOf: "WAVEfmt ".utf8)
        appendLE(UInt32(16))
        appendLE(UInt16(1))
        appendLE(UInt16(1))
        appendLE(UInt32(sampleRate))
        appendLE(UInt32(sampleRate * 2))
        appendLE(UInt16(2))
        appendLE(UInt16(16))
        data.append(contentsOf: "data".utf8)
        appendLE(dataBytes)
        // Generate subtle low-amplitude sine wave so AAC encoder encodes real frames
        for i in 0..<sampleCount {
            let sample = Int16(sin(2.0 * .pi * 440.0 * Double(i) / Double(sampleRate)) * 2000.0)
            appendLE(sample)
        }
        return data
    }
}
