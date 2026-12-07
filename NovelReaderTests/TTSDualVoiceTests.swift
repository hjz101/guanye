import Foundation
import Testing
@testable import NovelReader

@Suite("TTS Dual Voice Segmentation")
struct TTSDialogueSplitterTests {
    private func segments(_ text: String) -> [TTSDialogueSegment]? {
        TTSDialogueSplitter.segments(in: text)
    }

    @Test func splitsNarrationAndChineseQuotesInOrder() {
        let result = segments("他抬起头。「你来了。」雨还没停。")
        #expect(result == [
            TTSDialogueSegment(role: .narration, text: "他抬起头。"),
            TTSDialogueSegment(role: .dialogue, text: "「你来了。」"),
            TTSDialogueSegment(role: .narration, text: "雨还没停。")
        ])
    }

    @Test func handlesAllThreeQuoteStyles() {
        let result = segments("甲说“走”乙说『好』丙说「等等」")
        #expect(result?.filter { $0.role == .dialogue }.map(\.text) == ["“走”", "『好』", "「等等」"])
        #expect(result?.filter { $0.role == .narration }.map(\.text) == ["甲说", "乙说", "丙说"])
    }

    @Test func nestedQuotesCloseAtTheInnerQuoteBecauseTheSharedRegexDoesNotNest() {
        // 既有 `dialogueRanges` 正则不支持嵌套：内层 `」` 会提前闭合。这里记录真实行为，
        // 而不是修正则——同一份正则在正文高亮里复用，改它会改动已验收的渲染。
        let result = segments("He said, “I heard 「go」 from her.” Then silence.")
        #expect(result?.count == 3)
        #expect(result?[0] == TTSDialogueSegment(role: .narration, text: "He said,"))
        #expect(result?[1] == TTSDialogueSegment(role: .dialogue, text: "“I heard 「go」"))
        #expect(result?[2].role == .narration)
        #expect(result?[2] == TTSDialogueSegment(role: .narration, text: "from her.” Then silence."))
    }

    @Test func paragraphsWithoutDialogueReturnNilSoTheSingleVoicePathIsUntouched() {
        #expect(segments("普通的一句话，没有任何引号。") == nil)
        #expect(segments("") == nil)
        #expect(segments("第一段\n第二段") == nil)
    }

    @Test func dropsSilentPunctuationOnlyPiecesBetweenQuotes() {
        let result = segments("「一。」。「二。」")
        #expect(result?.map(\.text) == ["「一。」", "「二。」"], "纯标点片段不能开一次朗读")
        #expect(result?.allSatisfy { $0.role == .dialogue } == true)
    }

    @Test func unclosedQuoteFallsBackToSingleVoice() {
        // 未闭合引号 regex 不匹配，整段按旁白朗读，不会把后文全吞成对话。
        #expect(segments("他说「我要走了") == nil)
    }

    @Test func preservesMixedWidthPunctuationAndNumbers() {
        let result = segments("第3章。「12345。」完成。")
        #expect(result?[0].text == "第3章。")
        #expect(result?[1].text == "「12345。」")
        #expect(result?[2].text == "完成。")
    }

    @Test func longParagraphIsSplitWithoutLosingAnyReadableText() {
        let body = String(repeating: "描写。", count: 200)
        let text = body + "「一句话。」" + body
        let result = segments(text)
        #expect(result?.count == 3)
        let rejoined = result?.map(\.text).joined() ?? ""
        #expect(rejoined.count == text.count, "切分不能丢字")
        #expect(rejoined.replacingOccurrences(of: " ", with: "") == text.replacingOccurrences(of: " ", with: ""))
    }
}

@Suite("TTS Dual Voice Config")
@MainActor
struct TTSDualVoiceConfigTests {
    private func makeStore(_ name: String = UUID().uuidString) -> (TTSEngineConfigStore, UserDefaults, String) {
        let suite = "test.tts.dual." + name
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (TTSEngineConfigStore(defaults: defaults), defaults, suite)
    }

    @Test func narrationKeepsTheOriginalVoiceAndDialogueSwitchesOnlyWhenConfigured() {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        store.activeEngine = .edgeTTS
        store.edgeVoiceID = "narrator"
        store.edgeDialogueVoiceID = "dialogue"
        store.dualVoiceEnabled = true

        let snapshot = store.snapshot
        #expect(snapshot.voice(for: .narration).edgeVoiceID == "narrator")
        #expect(snapshot.voice(for: .dialogue).edgeVoiceID == "dialogue")
    }

    @Test func emptyDialogueVoiceFallsBackToTheNarrationVoiceInsteadOfGoingSilent() {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        store.activeEngine = .edgeTTS
        store.edgeVoiceID = "narrator"
        store.edgeDialogueVoiceID = ""
        store.dualVoiceEnabled = true

        #expect(store.snapshot.voice(for: .dialogue).edgeVoiceID == "narrator")
    }

    @Test func disabledSwitchLeavesEveryVoiceUntouched() {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        store.activeEngine = .openAICompat
        store.openAIVoice = "nova"
        store.openAIDialogueVoice = "onyx"
        store.dualVoiceEnabled = false

        let snapshot = store.snapshot
        #expect(snapshot.voice(for: .dialogue).openAIVoice == "nova")
        #expect(snapshot.canSplitVoices == false)
        #expect(snapshot.rate(for: .dialogue, base: 1.0) == 1.0, "关闭时对话语速系数不生效")
    }

    @Test func customHTTPCannotSplitBecauseOneTemplateHasOneVoice() {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        store.activeEngine = .customHTTP
        store.dualVoiceEnabled = true
        #expect(store.snapshot.canSplitVoices == false)
    }

    @Test func dialogueRateScaleAppliesOnlyToDialogueAndStaysBounded() {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        store.activeEngine = .system
        store.dualVoiceEnabled = true
        store.dialogueRateScale = 1.4

        let snapshot = store.snapshot
        #expect(snapshot.rate(for: .narration, base: 1.0) == 1.0)
        #expect(abs(snapshot.rate(for: .dialogue, base: 1.0) - 1.4) < 0.0001)

        store.dialogueRateScale = 5.0
        #expect(store.dialogueRateScale == 2.0, "超出范围的语速必须夹回 2.0")
        store.dialogueRateScale = 0.1
        #expect(store.dialogueRateScale == 0.5)
    }

    @Test func settingsSurviveAStoreRecreation() {
        let suite = "test.tts.dual.persist"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let first = TTSEngineConfigStore(defaults: defaults)
        first.activeEngine = .edgeTTS
        first.dualVoiceEnabled = true
        first.edgeDialogueVoiceID = "zh-CN-YunxiNeural"
        first.dialogueRateScale = 1.2

        let second = TTSEngineConfigStore(defaults: defaults)
        #expect(second.dualVoiceEnabled)
        #expect(second.edgeDialogueVoiceID == "zh-CN-YunxiNeural")
        #expect(abs(second.dialogueRateScale - 1.2) < 0.0001)
    }

    @Test func changingAVoiceNotifiesThePlayerSoLivePlaybackRestarts() {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        var notifications = 0
        store.onDualVoiceChange = { notifications += 1 }

        store.dualVoiceEnabled = true
        store.edgeDialogueVoiceID = "voice"
        store.dialogueRateScale = 1.1
        #expect(notifications == 3)

        // A clamped write re-enters `didSet` once and must still notify exactly once.
        store.dialogueRateScale = 9.9
        #expect(notifications == 4)
    }
}
