import Foundation
import Testing
@testable import NovelReader

@Suite("AI 广播剧 2.0 章节剧本导演")
struct AIAudioDramaScriptTests {

    @Test("本地极速剧本化识别说话人、情绪与雨夜场景并保持原文零篡改")
    func localScriptPreservesTextAndDetectsScene() {
        let bookID = UUID()
        let paragraphs = [
            "窗外暴雨倾盆，雷声滚滚，烛火在案头摇曳。",
            "林砚怒喝道：“谁敢动这枚青玉佩！”",
            "苏婉轻声道：“别冲动，先听他说完。”"
        ]
        let script = AIAudioDramaScriptEngine.composeLocalScript(
            bookID: bookID,
            chapterIndex: 5,
            chapterTitle: "第六章 雨夜惊变",
            paragraphs: paragraphs,
            knownCharacters: ["林砚", "苏婉"]
        )

        #expect(script.dominantAmbient == .nightRain)
        #expect(script.castNames.contains("林砚"))
        #expect(script.castNames.contains("苏婉"))
        let p1 = script.segments(forParagraphIndex: 1)
        #expect(p1 != nil)
        #expect(p1?.contains(where: { $0.role == .dialogue && $0.speakerName == "林砚" && $0.emotion == .angry }) == true)
        let reconstructed = p1?.map(\.text).joined() ?? ""
        #expect(reconstructed.contains("谁敢动这枚青玉佩"))
    }

    @Test("AI 导演指令合并只更新说话人/情绪/场景，绝不修改小说正文")
    func aiDirectiveMergeNeverAltersText() {
        let bookID = UUID()
        let paragraphs = [
            "竹林里寒风呼啸。",
            "“你终于来了。”"
        ]
        let baseline = AIAudioDramaScriptEngine.composeLocalScript(
            bookID: bookID,
            chapterIndex: 2,
            chapterTitle: "第三章",
            paragraphs: paragraphs,
            knownCharacters: []
        )

        let aiReply = """
        0|旁白|neutral|breezeLeaves
        1|谢青|whisper|breezeLeaves
        """
        let merged = AIAudioDramaScriptEngine.mergeAIDirectives(aiReply, into: baseline)

        #expect(merged.mode == "ai")
        #expect(merged.dominantAmbient == .breezeLeaves)
        #expect(merged.castNames.contains("谢青"))
        let segs = merged.segments(forParagraphIndex: 1) ?? []
        #expect(segs.first?.speakerName == "谢青")
        #expect(segs.first?.emotion == .whisper)
        #expect(segs.first?.text == baseline.segments(forParagraphIndex: 1)?.first?.text)
    }

    @Test("章节剧本持久化到磁盘后可正确读回并清除")
    @MainActor
    func scriptDiskPersistenceRoundTrip() {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AudioDramaTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let engine = AIAudioDramaScriptEngine(directoryURL: dir)
        let bookID = UUID()
        let saved = engine.buildLocalScript(
            bookID: bookID,
            chapterIndex: 1,
            chapterTitle: "第二章 围炉夜话",
            paragraphs: ["客栈炉火微燃，林砚笑道：“来，满饮此杯！”"],
            knownCharacters: ["林砚"]
        )

        let reloaded = AIAudioDramaScriptEngine(directoryURL: dir)
            .cachedScript(bookID: bookID, chapterIndex: 1)
        #expect(reloaded?.chapterTitle == saved.chapterTitle)
        #expect(reloaded?.dominantAmbient == .fireplace)
        #expect(reloaded?.castNames == ["林砚"])

        engine.clearScript(bookID: bookID, chapterIndex: 1)
        #expect(AIAudioDramaScriptEngine(directoryURL: dir).cachedScript(bookID: bookID, chapterIndex: 1) == nil)
    }
}
