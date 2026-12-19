import Foundation
import Testing
@testable import NovelReader

@Suite("TTSShadowingController")
struct TTSShadowingControllerTests {
    @Test("Estimates bounded repeat pause duration for CJK and English prose")
    func pauseDurationBounds() {
        let shortPause = TTSShadowingPlanner.estimateRepeatPauseSeconds(text: "Hi", rateMultiplier: 1.0, factor: 1.0)
        #expect(shortPause == TTSShadowingPlanner.minPauseSeconds)

        let longText = String(repeating: "这是一段用来测试双语影子跟读留白时长的长句。", count: 15)
        let longPause = TTSShadowingPlanner.estimateRepeatPauseSeconds(text: longText, rateMultiplier: 1.0, factor: 2.0)
        #expect(longPause == TTSShadowingPlanner.maxPauseSeconds)

        let normalPause = TTSShadowingPlanner.estimateRepeatPauseSeconds(text: "The rain in Spain stays mainly in the plain.", rateMultiplier: 1.0, factor: 1.2)
        #expect(normalPause > 2.0 && normalPause < 8.0)
    }

    @Test("Builds bilingual echo segments when translation is available")
    func bilingualEchoSegments() {
        let segments = TTSShadowingPlanner.buildShadowingSegments(
            originalText: "To be, or not to be.",
            translation: "生存还是毁灭。",
            mode: .bilingualEcho
        )
        #expect(segments.count == 2)
        #expect(segments[0].role == .narration)
        #expect(segments[1].role == .dialogue)
        #expect(segments[1].text == "生存还是毁灭。")

        let fallback = TTSShadowingPlanner.buildShadowingSegments(
            originalText: "To be, or not to be.",
            translation: nil,
            mode: .bilingualEcho
        )
        #expect(fallback.count == 1)
    }

    @Test("Tracks per-paragraph repeat count cleanly")
    @MainActor
    func repeatCounter() {
        let suite = UserDefaults(suiteName: "TTSShadowingTests-\(UUID().uuidString)")!
        let store = TTSShadowingStore(defaults: suite)
        store.mode = .pauseForRepeat
        store.repeatCount = 2

        #expect(store.shouldReplayParagraph(0) == true)
        #expect(store.shouldReplayParagraph(0) == false)
        #expect(store.shouldReplayParagraph(1) == true)
    }
}
