import Foundation
import Testing
@testable import NovelReader

@Suite("M3 高亮扫描器与多角色有声书联动测试")
struct MultiCharacterCastingIntegrationTests {

    @Test("性别线索推断：支持称谓与上下文代词")
    func genderHintAndContextInference() {
        #expect(TTSMultiCharacterCastStore.detectGenderHint(in: "云韵仙子") == .female)
        #expect(TTSMultiCharacterCastStore.detectGenderHint(in: "药老长老") == .male)
        #expect(TTSMultiCharacterCastStore.detectGenderHint(in: "林动") == .unknown)

        let context = "林清竹轻轻拂过长袖，她微微颔首道：\"此事便由我来处理。\" 旁边的陈平安负手而立，他笑道：\"如此甚好。\""
        #expect(TTSMultiCharacterCastStore.inferCharacterGender(name: "林清竹", in: context) == .female)
        #expect(TTSMultiCharacterCastStore.inferCharacterGender(name: "陈平安", in: context) == .male)
    }

    @Test("批量自动配音：按性别池分配、避开旁白且幂等")
    @MainActor
    func autoCastGenderAwareAndIdempotent() {
        let suiteName = "test.m3.cast.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = TTSMultiCharacterCastStore(defaults: defaults)
        let bookID = UUID()
        let context = "苏晴姑娘她轻声说道。萧炎少年他沉声道。"

        let first = store.autoCastCharacters(
            ["苏晴", "萧炎"],
            contextText: context,
            for: bookID,
            engine: .edgeTTS,
            narrationVoice: "zh-CN-YunxiNeural"
        )
        #expect(first.count == 2)
        #expect(first[0].gender == .female)
        #expect(first[1].gender == .male)
        #expect(first[1].voiceID != "zh-CN-YunxiNeural")

        // Second run preserves existing assignments without overwriting
        store.setVoice("zh-CN-XiaoxiaoNeural", forCharacter: "苏晴", bookID: bookID)
        let second = store.autoCastCharacters(
            ["苏晴", "萧炎"],
            contextText: context,
            for: bookID,
            engine: .edgeTTS,
            narrationVoice: "zh-CN-YunxiNeural"
        )
        #expect(second[0].voiceID == "zh-CN-XiaoxiaoNeural")
    }

    @Test("融合已知角色列表：合并配音表、高亮规则与人物志并去重")
    @MainActor
    func resolvedKnownCharactersMergesSources() {
        let suiteName = "test.m3.merge.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let castStore = TTSMultiCharacterCastStore(defaults: defaults)
        let hlStore = HighlightRuleStore(defaults: defaults)
        let codexStore = WorldbuildingCodexStore(defaults: defaults)
        let bookID = UUID()

        castStore.setVoice("zh-CN-YunxiNeural", forCharacter: "萧炎", bookID: bookID)
        hlStore.add(HighlightRule(
            name: "人物 · 纳兰嫣然",
            pattern: "纳兰嫣然、熏儿",
            isRegex: false,
            colorHex: "#C93B2B",
            style: .liquidGlassPill,
            isEnabled: true,
            scope: "斗破苍穹"
        ))

        let merged = castStore.resolvedKnownCharacters(
            for: bookID,
            bookTitle: "斗破苍穹",
            archivedCharacters: ["萧炎", "药老"],
            highlightStore: hlStore,
            codexStore: codexStore
        )

        #expect(merged.contains("萧炎"))
        #expect(merged.contains("药老"))
        #expect(merged.contains("纳兰嫣然"))
        #expect(merged.contains("熏儿"))
        #expect(Set(merged).count == merged.count)
    }

    @Test("对话切分优先匹配融合后的已知角色名")
    func dialogueSplitterUsesKnownCharacters() {
        let para = "纳兰嫣然冷冷一笑：“三年之约，我如期而至。”"
        let segments = TTSDialogueSplitter.attributedSegments(in: para, knownCharacters: ["纳兰嫣然", "萧炎"])
        #expect(segments != nil)
        let dialogue = segments?.first(where: { $0.role == .dialogue })
        #expect(dialogue?.speakerName == "纳兰嫣然")
    }
}
