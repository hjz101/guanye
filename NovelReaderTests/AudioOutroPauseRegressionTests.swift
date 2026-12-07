import AVFoundation
import Foundation
import SwiftData
import XCTest
@testable import NovelReader

@MainActor
final class AudioOutroPauseRegressionTests: XCTestCase {
    func testSkippingOutroOfFinalEpisodeMustPauseActualOutput() async throws {
        let schema = Schema([Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self,
                             ReplaceRule.self, ReadingSession.self, LocalReaderNote.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let context = container.mainContext
        let book = Book(title: "审计最后一集片尾", sourceType: .localAudio)
        let chapter = Chapter(index: 0, title: "最后一集", url: "audit-outro.wav", byteOffset: 0, byteLength: 120, book: book)
        context.insert(book); context.insert(chapter)
        try context.save()

        let fileURL = LocalAudioProvider.audioFileURL(for: book.id, relativePath: chapter.url)
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.silentWAV(seconds: 120).write(to: fileURL)
        defer { try? FileManager.default.removeItem(at: fileURL.deletingLastPathComponent()) }

        var stream: AuditManualAVPlayer?
        var environment = TTSPlaybackEnvironment()
        environment.audioSession = TTSAudioSession(activate: {}, deactivate: {})
        environment.makeStream = { item in
            let created = AuditManualAVPlayer(playerItem: item)
            stream = created
            return created
        }
        let suite = "AudioOutroPauseRegressionTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let player = TTSPlayer(engineConfig: TTSEngineConfigStore(defaults: defaults), environment: environment)
        let oldBoost = UserDefaults.standard.object(forKey: "audio.voiceBoostEnabled")
        player.voiceBoostEnabled = false
        defer {
            player.stop()
            defaults.removePersistentDomain(forName: suite)
            UserDefaults.standard.removeObject(forKey: "audio.skipOutro.\(book.id.uuidString)")
            if let oldBoost { UserDefaults.standard.set(oldBoost, forKey: "audio.voiceBoostEnabled") }
            else { UserDefaults.standard.removeObject(forKey: "audio.voiceBoostEnabled") }
        }

        let settings = ReaderSettingsStore()
        player.startAudioBook(book: book, modelContext: context, settings: settings,
            apiConfig: CustomAPISettingsSnapshot(baseURL: "", bearerToken: "", useMockMode: true, isEnabled: true))
        try await waitUntil {
            stream?.currentItem?.status == .readyToPlay && !player.isLoadingChapter
                && player.isPlaying && stream?.outputRequested == true
        }
        let activeStream = try XCTUnwrap(stream)
        XCTAssertNotNil(activeStream.periodicTick, "The production time observer must be captured")
        player.currentBookSkipOutro = 30
        let pauseCountBefore = activeStream.pauseRequests

        // Calls the unmodified production observer closure -> handleStreamTimeTick ->
        // handleAudioEpisodeFinished. The fake never emits sound or waits for 90 seconds.
        activeStream.periodicTick?(CMTime(seconds: 90, preferredTimescale: 600))
        try await waitUntil { !player.wantsPlayback }

        XCTAssertFalse(player.isPlaying, "The controller reports completion")
        XCTAssertFalse(activeStream.outputRequested,
            "Skip-outro completed the final episode in UI state but never stopped its output")
        XCTAssertGreaterThan(activeStream.pauseRequests, pauseCountBefore,
            "The stream must receive a pause/teardown when skip-outro ends the final episode")
    }

    private func waitUntil(_ predicate: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<300 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Audit prerequisite not reached in 3 seconds", file: file, line: line)
        throw AuditExtraProbeError.timeout
    }

    private static func silentWAV(seconds: Int) -> Data {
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

private enum AuditExtraProbeError: Error { case timeout }

private final class AuditManualPlayerState: @unchecked Sendable {
    let lock = NSLock()
    var tick: (@Sendable (CMTime) -> Void)?
    var output = false
    var pauses = 0
}

/// Real currentItem/asset loading; playback and time are controlled without actual audio.
private final class AuditManualAVPlayer: AVPlayer, @unchecked Sendable {
    private nonisolated let auditState = AuditManualPlayerState()
    nonisolated var periodicTick: (@Sendable (CMTime) -> Void)? { auditState.lock.withLock { auditState.tick } }
    nonisolated var outputRequested: Bool { auditState.lock.withLock { auditState.output } }
    nonisolated var pauseRequests: Int { auditState.lock.withLock { auditState.pauses } }

    override var timeControlStatus: AVPlayer.TimeControlStatus {
        outputRequested ? .playing : .paused
    }
    override func playImmediately(atRate rate: Float) {
        willChangeValue(forKey: "timeControlStatus")
        auditState.lock.withLock { auditState.output = rate > 0 }
        didChangeValue(forKey: "timeControlStatus")
    }
    override func pause() {
        willChangeValue(forKey: "timeControlStatus")
        auditState.lock.withLock { auditState.pauses += 1; auditState.output = false }
        didChangeValue(forKey: "timeControlStatus")
    }
    override func addPeriodicTimeObserver(forInterval interval: CMTime, queue: DispatchQueue?, using block: @escaping @Sendable (CMTime) -> Void) -> Any {
        auditState.lock.withLock { auditState.tick = block }
        return NSObject()
    }
    override func removeTimeObserver(_ observer: Any) { auditState.lock.withLock { auditState.tick = nil } }
}
