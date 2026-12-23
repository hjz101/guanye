import AVFoundation
import Foundation

/// AVFoundation stays behind two small output interfaces so lifecycle tests can control
/// start/finish callbacks without relying on a simulator's audio hardware.
@MainActor
protocol TTSSpeechOutput: AnyObject {
    var isPaused: Bool { get }
    func speak(_ utterance: AVSpeechUtterance, onStart: @escaping () -> Void, onFinish: @escaping (Bool) -> Void)
    func pause()
    func resume() -> Bool
    func stop()
}

@MainActor
protocol TTSAudioClip: AnyObject {
    var rate: Float { get set }
    var volume: Float { get set }
    var onFinish: ((Bool) -> Void)? { get set }
    func prepareToPlay()
    func play() -> Bool
    func pause()
    func stop()
}

extension TTSAudioClip {
    func prepareToPlay() {}
}

@MainActor
final class NativeTTSSpeechOutput: NSObject, TTSSpeechOutput, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var utteranceID: ObjectIdentifier?
    private var onStart: (() -> Void)?
    private var onFinish: ((Bool) -> Void)?
    var isPaused: Bool { synthesizer.isPaused }

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func speak(_ utterance: AVSpeechUtterance, onStart: @escaping () -> Void, onFinish: @escaping (Bool) -> Void) {
        stop()
        utteranceID = ObjectIdentifier(utterance)
        self.onStart = onStart
        self.onFinish = onFinish
        synthesizer.speak(utterance)
    }

    func pause() { synthesizer.pauseSpeaking(at: .immediate) }
    func resume() -> Bool { synthesizer.continueSpeaking() }
    func stop() {
        utteranceID = nil
        onStart = nil
        onFinish = nil
        synthesizer.stopSpeaking(at: .immediate)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in
            guard let self, self.utteranceID == id else { return }
            self.onStart?()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didContinue utterance: AVSpeechUtterance) {
        speechSynthesizer(synthesizer, didStart: utterance)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        finish(ObjectIdentifier(utterance), successfully: true)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        finish(ObjectIdentifier(utterance), successfully: false)
    }

    private nonisolated func finish(_ id: ObjectIdentifier, successfully: Bool) {
        Task { @MainActor [weak self] in
            guard let self, self.utteranceID == id else { return }
            let completion = self.onFinish
            self.utteranceID = nil
            self.onStart = nil
            self.onFinish = nil
            completion?(successfully)
        }
    }
}

@MainActor
final class NativeTTSAudioClip: NSObject, TTSAudioClip, AVAudioPlayerDelegate {
    private let player: AVAudioPlayer
    private var isPrepared = false
    var onFinish: ((Bool) -> Void)?
    var rate: Float { get { player.rate } set { player.rate = newValue } }
    var volume: Float { get { player.volume } set { player.volume = newValue } }

    init(data: Data) throws {
        player = try AVAudioPlayer(data: data)
        super.init()
        player.enableRate = true
        player.delegate = self
    }

    func prepareToPlay() {
        guard !isPrepared else { return }
        isPrepared = player.prepareToPlay()
    }

    func play() -> Bool {
        if !isPrepared {
            isPrepared = player.prepareToPlay()
        }
        return player.play()
    }
    func pause() { player.pause() }
    func stop() { onFinish = nil; isPrepared = false; player.stop() }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in self?.onFinish?(flag) }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: (any Error)?) {
        Task { @MainActor [weak self] in self?.onFinish?(false) }
    }
}

struct TTSAudioSession: Sendable {
    let activate: @Sendable () async throws -> Void
    let deactivate: @Sendable () async -> Void
    /// Shared with `VolumeKeyMonitor` so AVAudioSession category changes never interleave.
    static let sharedQueue = DispatchQueue(label: "com.novelreader.tts.audiosession", qos: .userInitiated)
    private static var queue: DispatchQueue { sharedQueue }

    static let live = TTSAudioSession(activate: {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            queue.async {
                do {
                    let session = AVAudioSession.sharedInstance()
                    try session.setCategory(.playback, mode: .spokenAudio)
                    try session.setActive(true)
                    continuation.resume()
                } catch { continuation.resume(throwing: error) }
            }
        }
    }, deactivate: {
        await withCheckedContinuation { continuation in
            queue.async {
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
                continuation.resume()
            }
        }
    })
}

@MainActor
struct TTSPlaybackEnvironment {
    var speech: any TTSSpeechOutput = NativeTTSSpeechOutput()
    var previewSpeech: any TTSSpeechOutput = NativeTTSSpeechOutput()
    var makeClip: (Data) throws -> any TTSAudioClip = { try NativeTTSAudioClip(data: $0) }
    var makeStream: (AVPlayerItem) -> AVPlayer = { AVPlayer(playerItem: $0) }
    /// Replaces the provider fetch while retaining the request checkpoint and cache commit path.
    var loadChapterText: (@MainActor (Book, Chapter) async throws -> String)?
    var synthesize: (String, Double, TTSEngineConfigSnapshot) async throws -> Data = {
        try await TTSRemoteSynthesizer.synthesize(text: $0, rateMultiplier: $1, config: $2)
    }
    var audioSession: TTSAudioSession = .live
    var now: () -> Date = { .now }
}
