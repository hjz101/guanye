import AVFoundation
import Foundation
import MediaPlayer
import Observation

struct TTSVoiceOption: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let language: String
    let qualityLabel: String
}

/// Native iOS TTS audiobook controller backed by AVSpeechSynthesizer + MPNowPlayingInfoCenter.
/// Supports paragraph-by-paragraph playback, voice selection, speed adjustment, sleep timer, and Lock Screen controls.
@Observable
@MainActor
final class TTSPlayer: NSObject {
    private enum Keys {
        static let rate = "tts.speechRate"
        static let voiceID = "tts.voiceIdentifier"
    }

    private let synthesizer = AVSpeechSynthesizer()
    private let defaults: UserDefaults

    var isActive: Bool = false
    var isPlaying: Bool = false
    var isPaused: Bool = false
    var currentParagraphIndex: Int = 0
    var currentExcerpt: String = ""
    var sleepSecondsRemaining: Int? = nil

    var speechRate: Double {
        didSet {
            defaults.set(speechRate, forKey: Keys.rate)
            if isPlaying {
                restartCurrentParagraph()
            }
        }
    }

    var selectedVoiceIdentifier: String {
        didSet {
            defaults.set(selectedVoiceIdentifier, forKey: Keys.voiceID)
            if isPlaying {
                restartCurrentParagraph()
            }
        }
    }

    private var paragraphs: [String] = []
    private var currentBookTitle: String = ""
    private var currentChapterTitle: String = ""
    private var sleepTimerTask: Task<Void, Never>?
    private var isStoppingIntentionally = false

    var onChapterCompleted: (() -> Void)?
    var onRequestNextChapter: (() -> Void)?
    var onRequestPreviousChapter: (() -> Void)?

    var availableVoices: [TTSVoiceOption] {
        let all = AVSpeechSynthesisVoice.speechVoices()
        let chinese = all.filter { $0.language.lowercased().hasPrefix("zh") }
        let pool = chinese.isEmpty ? all : chinese
        return pool
            .sorted { lhs, rhs in
                if lhs.quality != rhs.quality { return lhs.quality.rawValue > rhs.quality.rawValue }
                return lhs.name < rhs.name
            }
            .map { voice in
                let qLabel: String
                switch voice.quality {
                case .premium: qLabel = "高级"
                case .enhanced: qLabel = "增强"
                default: qLabel = "标准"
                }
                return TTSVoiceOption(
                    id: voice.identifier,
                    name: voice.name,
                    language: voice.language,
                    qualityLabel: qLabel
                )
            }
    }

    var formattedRate: String {
        let multiplier = speechRate / Double(AVSpeechUtteranceDefaultSpeechRate)
        return String(format: "%.1fx", max(0.5, min(2.0, multiplier)))
    }

    var formattedSleepRemaining: String? {
        guard let sec = sleepSecondsRemaining, sec > 0 else { return nil }
        let mins = (sec + 59) / 60
        return "\(mins)分"
    }

    override init() {
        self.defaults = .standard
        let savedRate = UserDefaults.standard.double(forKey: Keys.rate)
        self.speechRate = savedRate > 0 ? savedRate : Double(AVSpeechUtteranceDefaultSpeechRate)
        self.selectedVoiceIdentifier = UserDefaults.standard.string(forKey: Keys.voiceID) ?? ""
        super.init()
        synthesizer.delegate = self
    }

    func start(bookTitle: String, chapterTitle: String, text: String, startingAt paragraphIndex: Int = 0) {
        currentBookTitle = bookTitle
        currentChapterTitle = chapterTitle
        paragraphs = Self.splitSpeakableChunks(title: chapterTitle, text: text)
        guard !paragraphs.isEmpty else { return }

        configureAudioSession()
        setupRemoteCommands()

        isActive = true
        currentParagraphIndex = min(max(0, paragraphIndex), paragraphs.count - 1)
        speakParagraph(at: currentParagraphIndex)
    }

    func togglePlayPause() {
        if isPlaying {
            synthesizer.pauseSpeaking(at: .word)
            isPlaying = false
            isPaused = true
            updateNowPlayingInfo()
        } else if isPaused {
            synthesizer.continueSpeaking()
            isPlaying = true
            isPaused = false
            updateNowPlayingInfo()
        } else if isActive && !paragraphs.isEmpty {
            speakParagraph(at: currentParagraphIndex)
        }
    }

    func stop() {
        isStoppingIntentionally = true
        synthesizer.stopSpeaking(at: .immediate)
        isStoppingIntentionally = false
        isActive = false
        isPlaying = false
        isPaused = false
        currentExcerpt = ""
        cancelSleepTimer()
        teardownRemoteCommands()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func setSleepTimer(minutes: Int?) {
        cancelSleepTimer()
        guard let minutes, minutes > 0 else { return }
        sleepSecondsRemaining = minutes * 60
        sleepTimerTask = Task { [weak self] in
            while let self, let remaining = self.sleepSecondsRemaining, remaining > 0 {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                self.sleepSecondsRemaining = remaining - 1
            }
            if !Task.isCancelled {
                self?.stop()
            }
        }
    }

    func cancelSleepTimer() {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        sleepSecondsRemaining = nil
    }

    static func splitSpeakableChunks(title: String, text: String) -> [String] {
        var chunks: [String] = []
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanTitle.isEmpty {
            chunks.append(cleanTitle)
        }
        let lines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        chunks.append(contentsOf: lines)
        return chunks
    }

    // MARK: - Internal Speech Pipeline

    private func speakParagraph(at index: Int) {
        guard paragraphs.indices.contains(index) else { return }
        isStoppingIntentionally = true
        synthesizer.stopSpeaking(at: .immediate)
        isStoppingIntentionally = false

        let text = paragraphs[index]
        currentParagraphIndex = index
        currentExcerpt = text

        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = Float(min(max(speechRate, Double(AVSpeechUtteranceMinimumSpeechRate)), Double(AVSpeechUtteranceMaximumSpeechRate)))
        utterance.pitchMultiplier = 1.0
        utterance.postUtteranceDelay = 0.15

        if !selectedVoiceIdentifier.isEmpty,
           let voice = AVSpeechSynthesisVoice(identifier: selectedVoiceIdentifier) {
            utterance.voice = voice
        } else {
            utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        }

        isPlaying = true
        isPaused = false
        updateNowPlayingInfo()
        synthesizer.speak(utterance)
    }

    private func restartCurrentParagraph() {
        guard isActive, paragraphs.indices.contains(currentParagraphIndex) else { return }
        speakParagraph(at: currentParagraphIndex)
    }

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [.allowBluetoothA2DP])
        try? session.setActive(true)
    }

    private func updateNowPlayingInfo() {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: currentChapterTitle,
            MPMediaItemPropertyAlbumTitle: currentBookTitle,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
        if !paragraphs.isEmpty {
            info[MPMediaItemPropertyPlaybackDuration] = Double(paragraphs.count)
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = Double(currentParagraphIndex)
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.nextTrackCommand.isEnabled = true
        center.previousTrackCommand.isEnabled = true

        center.playCommand.removeTarget(nil)
        center.pauseCommand.removeTarget(nil)
        center.togglePlayPauseCommand.removeTarget(nil)
        center.nextTrackCommand.removeTarget(nil)
        center.previousTrackCommand.removeTarget(nil)

        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                if self?.isPlaying == false { self?.togglePlayPause() }
            }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                if self?.isPlaying == true { self?.togglePlayPause() }
            }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.onRequestNextChapter?() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.onRequestPreviousChapter?() }
            return .success
        }
    }

    private func teardownRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.removeTarget(nil)
        center.pauseCommand.removeTarget(nil)
        center.togglePlayPauseCommand.removeTarget(nil)
        center.nextTrackCommand.removeTarget(nil)
        center.previousTrackCommand.removeTarget(nil)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }
}

extension TTSPlayer: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            guard self.isActive, !self.isStoppingIntentionally else { return }
            let nextIndex = self.currentParagraphIndex + 1
            if self.paragraphs.indices.contains(nextIndex) {
                self.speakParagraph(at: nextIndex)
            } else {
                self.isPlaying = false
                self.onChapterCompleted?()
            }
        }
    }
}
