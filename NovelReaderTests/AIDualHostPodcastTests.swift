import Foundation
import Testing
@testable import NovelReader

@Suite("双人 AI 播客导读引擎")
struct AIDualHostPodcastTests {

    @Test("双人播客台本解析正确区分 A/B 主播并去除括号舞台提示")
    func parsePodcastTurnsAndCleanStageDirections() {
        let reply = """
        A|（笑）欢迎回到观页书房电台，今天咱们聊聊绍宋前二十章！
        B|这一段开局直接把主角抛进靖康危局，节奏非常抓人。
        林晓：你觉得最绝的伏笔是哪一处？
        嘉宾陈墨：[停顿] 一定是赵玖对东京军政体系的暗中重构。
        """
        let turns = AIDualHostPodcastEngine.parsePodcastTurns(reply)
        #expect(turns.count == 4)
        #expect(turns[0].host == .hostA)
        #expect(!turns[0].text.contains("（笑）"))
        #expect(turns[1].host == .hostB)
        #expect(turns[2].host == .hostA)
        #expect(turns[3].host == .hostB)
        #expect(!turns[3].text.contains("[停顿]"))
    }

    @Test("离线兜底播客脚本包含防剧透提示、摘要、人物与伏笔")
    func offlineFallbackTurnsContainMaterial() {
        let turns = AIDualHostPodcastEngine.buildOfflineFallbackTurns(
            bookTitle: "青云问道录",
            chapterRangeLabel: "第 1 – 20 章",
            digests: ["林砚入门青云宗并在寒潭获得裂纹玉佩。"],
            characters: ["林砚", "苏婉"],
            clues: ["裂纹玉佩背后的古剑阵尚未揭晓"]
        )
        #expect(turns.count >= 5)
        #expect(turns.contains(where: { $0.text.contains("防剧透") }))
        #expect(turns.contains(where: { $0.text.contains("林砚") }))
        #expect(turns.contains(where: { $0.text.contains("古剑阵") }))
    }
}
