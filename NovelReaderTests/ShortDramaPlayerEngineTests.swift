import AVFoundation
import Foundation
import XCTest
@testable import NovelReader

@MainActor
final class ShortDramaPlayerEngineTests: XCTestCase {
    private func makeStream(_ index: Int, headers: [String: String] = ["Referer": "https://drama.example/ep"]) -> LegadoProvider.ResolvedVideoStream {
        LegadoProvider.ResolvedVideoStream(
            url: URL(string: "https://cdn.example.com/drama/ep\(index).m3u8")!,
            headers: headers,
            rawSpec: "https://cdn.example.com/drama/ep\(index).m3u8"
        )
    }

    func testThreeSlotWindowPreloadsNextAndEvictsOutOfWindowSlots() async throws {
        var resolvedCalls: [Int] = []
        var capturedHeaders: [URL: [String: String]] = [:]

        let engine = ShortDramaPlayerEngine(
            makePlayer: { AVPlayer() },
            makeAsset: { stream in
                capturedHeaders[stream.url] = stream.headers
                return AVURLAsset(url: stream.url)
            }
        )

        engine.configure(episodeCount: 6, initialIndex: 0) { index in
            resolvedCalls.append(index)
            return self.makeStream(index)
        }

        engine.activateEpisode(at: 0, autoPlay: true)
        try await Task.sleep(for: .milliseconds(120))

        // Active slot 0 + preloaded next slot 1 + lookahead URL 2
        XCTAssertEqual(engine.activeIndex, 0)
        XCTAssertNotNil(engine.player(forEpisode: 0))
        XCTAssertNotNil(engine.player(forEpisode: 1))
        XCTAssertNil(engine.player(forEpisode: 2), "Slot +2 only resolves URL without allocating AVPlayer")
        XCTAssertNotNil(engine.resolvedStreams[2])
        XCTAssertEqual(engine.player(forEpisode: 0)?.isMuted, false)
        XCTAssertEqual(engine.player(forEpisode: 1)?.isMuted, true)
        XCTAssertEqual(capturedHeaders[makeStream(0).url]?["Referer"], "https://drama.example/ep")

        // Swipe up sequentially to episode 3 -> window must only hold slots 2, 3, 4
        engine.activateEpisode(at: 1, autoPlay: true)
        try await Task.sleep(for: .milliseconds(80))
        engine.activateEpisode(at: 2, autoPlay: true)
        try await Task.sleep(for: .milliseconds(80))
        engine.activateEpisode(at: 3, autoPlay: true)
        try await Task.sleep(for: .milliseconds(120))

        XCTAssertEqual(Set(engine.slots.keys), Set([2, 3, 4]))
        XCTAssertNil(engine.player(forEpisode: 0), "Old slot 0 must be evicted")
        XCTAssertNil(engine.player(forEpisode: 1), "Old slot 1 must be evicted")
        XCTAssertEqual(engine.player(forEpisode: 3)?.isMuted, false)
        XCTAssertEqual(engine.player(forEpisode: 2)?.isMuted, true)
        XCTAssertEqual(engine.player(forEpisode: 4)?.isMuted, true)
        XCTAssertTrue(resolvedCalls.contains(4))

        engine.teardown()
        XCTAssertTrue(engine.slots.isEmpty)
        XCTAssertTrue(engine.resolvedStreams.isEmpty)
    }

    func testBoostSpeedAndPlaybackRateEffectiveValue() {
        let engine = ShortDramaPlayerEngine()
        XCTAssertEqual(engine.effectiveRate, 1.0, accuracy: 0.001)

        engine.playbackRate = 1.5
        XCTAssertEqual(engine.effectiveRate, 1.5, accuracy: 0.001)

        engine.isBoostSpeedActive = true
        XCTAssertEqual(engine.effectiveRate, 2.0, accuracy: 0.001)

        engine.isBoostSpeedActive = false
        XCTAssertEqual(engine.effectiveRate, 1.5, accuracy: 0.001)
    }

    func testPrivacyLockTearsDownSlotsAndResumeRestoresActiveEpisode() async throws {
        let engine = ShortDramaPlayerEngine(
            makePlayer: { AVPlayer() },
            makeAsset: { AVURLAsset(url: $0.url) }
        )

        let ep0 = makeStream(0)
        engine.configure(episodeCount: 3, initialIndex: 0, initialStream: ep0) { index in
            self.makeStream(index)
        }

        engine.activateEpisode(at: 0, autoPlay: true)
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(engine.activeStream, ep0)
        XCTAssertFalse(engine.slots.isEmpty)

        engine.pauseForPrivacyLock()
        XCTAssertNil(engine.activeStream)
        XCTAssertTrue(engine.slots.isEmpty)
        XCTAssertTrue(engine.resolvedStreams.isEmpty)
        XCTAssertFalse(engine.isPlaying)

        // While locked, activateEpisode must be ignored
        engine.activateEpisode(at: 1, autoPlay: true)
        XCTAssertTrue(engine.slots.isEmpty)

        // Explicit resume re-binds stream on active index
        engine.resumeFromPrivacyLock(with: ep0)
        XCTAssertEqual(engine.activeIndex, 0)
        XCTAssertEqual(engine.activeStream, ep0)
        XCTAssertNotNil(engine.player(forEpisode: 0))

        engine.teardown()
    }

    func testEmptyEpisodeListSetsFriendlyError() {
        let engine = ShortDramaPlayerEngine()
        engine.configure(episodeCount: 0, initialIndex: 0) { index in
            self.makeStream(index)
        }
        engine.activateEpisode(at: 0, autoPlay: true)

        XCTAssertEqual(engine.errorMessage, "当前作品暂无可播放剧集")
        XCTAssertFalse(engine.isPlaying)
        XCTAssertFalse(engine.isBuffering)
    }

    func testSkipIntroAndSkipOutroBoundsAndResumePrecedence() {
        // Skip intro applies when no resume position exists and video is long enough
        XCTAssertEqual(ShortDramaPlayerEngine.effectiveStartPosition(resumeSeconds: nil, skipIntroSeconds: 15, duration: 90), 15)
        // Resume position wins over skip intro
        XCTAssertEqual(ShortDramaPlayerEngine.effectiveStartPosition(resumeSeconds: 42, skipIntroSeconds: 15, duration: 90), 42)
        // Guard against skipping past short clips
        XCTAssertEqual(ShortDramaPlayerEngine.effectiveStartPosition(resumeSeconds: nil, skipIntroSeconds: 20, duration: 22), 0)

        // Skip outro triggers only once remaining duration <= skipOutroSeconds on sufficiently long episodes
        XCTAssertFalse(ShortDramaPlayerEngine.shouldTriggerSkipOutro(currentTime: 65, duration: 90, skipOutroSeconds: 15))
        XCTAssertTrue(ShortDramaPlayerEngine.shouldTriggerSkipOutro(currentTime: 75, duration: 90, skipOutroSeconds: 15))
        XCTAssertFalse(ShortDramaPlayerEngine.shouldTriggerSkipOutro(currentTime: 10, duration: 15, skipOutroSeconds: 15))
    }
}
