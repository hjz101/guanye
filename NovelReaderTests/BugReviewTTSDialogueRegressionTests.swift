import AVFoundation
import Foundation
import XCTest
@testable import NovelReader

@MainActor
final class BugReviewTTSDialogueRegressionTests: XCTestCase {
    func testStandaloneQuotedParagraphUsesTheDialogueVoice() async throws {
        let suite = "review2.tts.quote.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let config = TTSEngineConfigStore(defaults: defaults)
        config.activeEngine = .edgeTTS
        config.dualVoiceEnabled = true
        config.edgeVoiceID = "narration-voice"
        config.edgeDialogueVoiceID = "dialogue-voice"
        var environment = TTSPlaybackEnvironment()
        environment.speech = Review2SilentSpeech()
        environment.previewSpeech = Review2SilentSpeech()
        environment.audioSession = TTSAudioSession(activate: {}, deactivate: {})
        environment.makeClip = { _ in Review2SilentClip() }
        var calls: [(text: String, voice: String)] = []
        environment.synthesize = { text, _, snapshot in
            calls.append((text, snapshot.edgeVoiceID))
            return Data([1])
        }
        let player = TTSPlayer(engineConfig: config, environment: environment)
        defer { player.stop(); defaults.removePersistentDomain(forName: suite) }
        player.start(bookTitle: "测试书", chapterTitle: "第一章", text: "「整段都是对白。」", startingAt: 1)
        try await waitUntil { player.isPlaying && !calls.isEmpty }
        XCTAssertEqual(player.currentParagraphIndex, 1, "前置：确实播放正文，未拿章节标题作样本")
        XCTAssertEqual(calls.first?.text, "「整段都是对白。」")
        XCTAssertEqual(calls.first?.voice, "dialogue-voice",
            "单独成段的引号对白也必须选择已配置的对白声线")
    }

    private func waitUntil(_ predicate: () -> Bool) async throws {
        for _ in 0..<300 {
            if predicate() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("前置条件未在3秒内到达")
        throw URLError(.timedOut)
    }

}
@MainActor
private final class Review2SilentSpeech: TTSSpeechOutput {
    var isPaused = false
    func speak(_ utterance: AVSpeechUtterance, onStart: @escaping () -> Void, onFinish: @escaping (Bool) -> Void) { onStart() }
    func pause() { isPaused = true }
    func resume() -> Bool { isPaused = false; return true }
    func stop() { isPaused = false }
}

@MainActor
private final class Review2SilentClip: TTSAudioClip {
    var rate: Float = 1
    var volume: Float = 1
    var onFinish: ((Bool) -> Void)?
    func play() -> Bool { true }
    func pause() {}
    func stop() { onFinish = nil }
}
