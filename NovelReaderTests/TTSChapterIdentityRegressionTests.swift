import AVFoundation
import Foundation
import SwiftData
import XCTest
@testable import NovelReader

/// Audit-only regression probes. No real speech or audio-session activation.
@MainActor
final class TTSChapterIdentityRegressionTests: XCTestCase {
    func testFailedTextChapterMustNotResumePreviousBodyUnderNewChapterIdentity() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        let book = Book(title: "审计文本切章", sourceType: .customAPI)
        let first = Chapter(index: 0, title: "第一章", url: "0", cachedContent: "第一章正文", book: book)
        let second = Chapter(index: 1, title: "第二章", url: "1", book: book)
        context.insert(book); context.insert(first); context.insert(second)
        try context.save()

        let speech = AuditSilentSpeech()
        var environment = TTSPlaybackEnvironment()
        environment.speech = speech
        environment.previewSpeech = AuditSilentSpeech()
        environment.audioSession = TTSAudioSession(activate: {}, deactivate: {})
        // First load (the jump) fails; the retry after tapping play succeeds, so the assertion can
        // tell "reloaded chapter 2" from "resumed chapter 1's retained body".
        var textLoadAttempts = 0
        environment.loadChapterText = { _, _ in
            textLoadAttempts += 1
            if textLoadAttempts >= 2 { return "第二章正文" }
            throw URLError(.notConnectedToInternet)
        }
        let suite = "TTSChapterIdentityRegressionTests.text.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let config = TTSEngineConfigStore(defaults: defaults)
        config.activeEngine = .system
        let player = TTSPlayer(engineConfig: config, environment: environment)
        defer { player.stop(); defaults.removePersistentDomain(forName: suite) }

        player.startBookPlayback(book: book, chapters: [first, second], chapterIndex: 0,
            chapterTitle: first.title, text: first.cachedContent!, modelContext: context,
            settings: ReaderSettingsStore(), apiConfigSnapshot: api, startingAt: 1)
        try await waitUntil { player.isPlaying && speech.texts.last == "第一章正文" }

        player.jumpToChapter(at: 1)
        try await waitUntil { !player.isLoadingChapter && player.errorMessage != nil }
        let beforeResume = speech.texts.count
        player.togglePlayPause()
        // The retry reloads the target chapter; its body must come from chapter 2, never chapter 1.
        try await waitUntil { player.paragraphs.contains("第二章正文") }

        XCTAssertFalse(player.paragraphs.contains("第一章正文"),
            "Retry after a failed chapter 2 load resumed chapter 1's text under chapter 2's identity")
        XCTAssertFalse(speech.texts.dropFirst(beforeResume).contains("第一章正文"),
            "Retry must not read chapter 1 as chapter 2")
    }

    func testZeroOffsetEmbeddedAudioChapterRetainsItsOwnDuration() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        let book = Book(title: "审计嵌入章节", sourceType: .localAudio)
        let first = Chapter(index: 0, title: "第一节", url: "audit-fixture.wav", byteOffset: 0, byteLength: 6, book: book)
        let second = Chapter(index: 1, title: "第二节", url: "audit-fixture.wav", byteOffset: 6, byteLength: 6, book: book)
        context.insert(book); context.insert(first); context.insert(second)
        try context.save()

        // Same ChapterMeta representation produced for a two-part M4B. A silent WAV
        // keeps AVFoundation readiness deterministic without external media assets.
        let fileURL = LocalAudioProvider.audioFileURL(for: book.id, relativePath: first.url)
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try silentWAV(seconds: 12).write(to: fileURL)
        defer { try? FileManager.default.removeItem(at: fileURL.deletingLastPathComponent()) }

        var streams: [AuditSilentAVPlayer] = []
        var environment = TTSPlaybackEnvironment()
        environment.speech = AuditSilentSpeech()
        environment.previewSpeech = AuditSilentSpeech()
        environment.audioSession = TTSAudioSession(activate: {}, deactivate: {})
        environment.makeStream = { item in
            let stream = AuditSilentAVPlayer(playerItem: item)
            streams.append(stream)
            return stream
        }
        let suite = "TTSChapterIdentityRegressionTests.embedded.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let player = TTSPlayer(engineConfig: TTSEngineConfigStore(defaults: defaults), environment: environment)
        let oldBoost = UserDefaults.standard.object(forKey: "audio.voiceBoostEnabled")
        player.voiceBoostEnabled = false
        defer {
            player.stop()
            defaults.removePersistentDomain(forName: suite)
            if let oldBoost { UserDefaults.standard.set(oldBoost, forKey: "audio.voiceBoostEnabled") }
            else { UserDefaults.standard.removeObject(forKey: "audio.voiceBoostEnabled") }
        }

        player.startAudioBook(book: book, modelContext: context, settings: ReaderSettingsStore(), apiConfig: api)
        try await waitUntil { streams.first?.currentItem?.status == .readyToPlay && !player.isLoadingChapter }
        for _ in 0..<12 { await Task.yield() }
        XCTAssertEqual(player.audioDuration, 6, accuracy: 0.05,
            "The zero-offset chapter must end at 6s; the full 12s asset is not this chapter")
    }

    private var api: CustomAPISettingsSnapshot {
        CustomAPISettingsSnapshot(baseURL: "", bearerToken: "", useMockMode: true, isEnabled: true)
    }

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self,
                             ReplaceRule.self, ReadingSession.self, LocalReaderNote.self])
        return try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
    }

    private func waitUntil(_ predicate: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<300 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Audit prerequisite was not reached within 3 seconds", file: file, line: line)
        throw AuditProbeError.timeout
    }

    private func silentWAV(seconds: Int) -> Data {
        let samples = seconds * 8000
        var data = Data("RIFF".utf8)
        func u32(_ value: Int) { var n = UInt32(value).littleEndian; withUnsafeBytes(of: &n) { data.append(contentsOf: $0) } }
        func u16(_ value: Int) { var n = UInt16(value).littleEndian; withUnsafeBytes(of: &n) { data.append(contentsOf: $0) } }
        u32(36 + samples * 2); data.append(Data("WAVEfmt ".utf8)); u32(16)
        u16(1); u16(1); u32(8000); u32(16000); u16(2); u16(16)
        data.append(Data("data".utf8)); u32(samples * 2); data.append(Data(repeating: 0, count: samples * 2))
        return data
    }
}

private enum AuditProbeError: Error { case timeout }

@MainActor
private final class AuditSilentSpeech: TTSSpeechOutput {
    var isPaused = false
    var texts: [String] = []
    func speak(_ utterance: AVSpeechUtterance, onStart: @escaping () -> Void, onFinish: @escaping (Bool) -> Void) {
        texts.append(utterance.speechString)
        isPaused = false
        onStart()
    }
    func pause() { isPaused = true }
    func resume() -> Bool { isPaused = false; return false }
    func stop() { isPaused = false }
}

/// Real item readiness/KVO, but never emits audio or consumes media time.
private final class AuditSilentAVPlayer: AVPlayer {
    override func playImmediately(atRate rate: Float) {}
}
