import AVFoundation
import Foundation
import MediaPlayer
import Observation
import SwiftData

struct TTSVoiceOption: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let language: String
    let qualityLabel: String
}

enum TTSSleepTimerMode: Equatable, Sendable {
    case off
    case countdown(Int) // remaining seconds
    case endOfChapter
}

/// App-wide native iOS audiobook controller supporting 4 pluggable engines:
/// - System offline `AVSpeechSynthesizer`
/// - Microsoft Edge TTS neural WebSocket engine (v2 DRM)
/// - OpenAI-compatible AI TTS (`/v1/audio/speech`: OpenAI, SiliconFlow CosyVoice/FishSpeech, etc.)
/// - Legado-compatible Custom HTTP audio API (`httpTTS` templates)
///
/// Features next-paragraph background prefetching, LRU audio cache, cross-tab persistence,
/// paragraph scrubbing & tap-to-jump, autonomous chapter auto-advance, and Lock Screen controls.
@Observable
@MainActor
final class TTSPlayer: NSObject {
    enum Keys {
        static let rateMultiplier = "tts.rateMultiplier"
        static let legacyRate = "tts.speechRate"
        static let voiceID = "tts.voiceIdentifier"
        static let voiceBoost = "audio.voiceBoostEnabled"
        static func skipIntro(_ bookID: UUID) -> String { "audio.skipIntro.\(bookID.uuidString)" }
        static func skipOutro(_ bookID: UUID) -> String { "audio.skipOutro.\(bookID.uuidString)" }
    }

    let engineConfig: TTSEngineConfigStore

    let environment: TTSPlaybackEnvironment
    private var synthesizer: any TTSSpeechOutput { environment.speech }
    var audioPlayer: (any TTSAudioClip)?
    private var previewAudioPlayer: (any TTSAudioClip)?
    var previewToken: UUID?
    private var previewContinuation: CheckedContinuation<Void, any Error>?
    var resumeTask: Task<Void, Never>?
    var audioSessionEpoch: Int = 0
    var streamPlayer: AVPlayer?
    var cachedAudioFile: AudioEpisodeCache.PlaybackFile?
    var streamTimeObserver: Any?
    var streamEndObserver: NSObjectProtocol?
    var streamStatusObservation: NSKeyValueObservation?
    var streamPlaybackObservation: NSKeyValueObservation?
    var isPreparingStream = false
    var currentChapterBaseOffset: Double = 0
    /// 分段声明的本段时长（本地音频 `byteLength`，单位秒）；整文件播放为 0。
    var currentChapterDeclaredSeconds: Double = 0
    var currentChapterEndOffset: Double? = nil
    var lastPersistedAudioSecond: Int = -1
    var pausedAt: Date? = nil
    var interruptedPlaybackEpoch: Int?
    var interruptionInProgress = false
    var listeningRecorder = ReadingIntervalRecorder()
    var cachedArtworkBookID: UUID? = nil
    var cachedNowPlayingArtwork: MPMediaItemArtwork? = nil
    var nextEpisodePrefetchTask: Task<Void, Never>? = nil
    var batchEpisodeCacheTask: Task<Void, Never>? = nil
    nonisolated(unsafe) var interruptionObserver: NSObjectProtocol?
    nonisolated(unsafe) var routeChangeObserver: NSObjectProtocol?
    nonisolated(unsafe) private var episodeCacheObserver: NSObjectProtocol?
    let defaults: UserDefaults

    // MARK: - Playback State

    var isActive: Bool = false
    var isPlaying: Bool = false
    var isPaused: Bool = false
    /// User intent survives loading, synthesis, seek and temporary preview suspension.
    var wantsPlayback: Bool = false
    private(set) var isPrivacyLocked = false
    private(set) var privacyGeneration: UInt64 = 0
    var isLoadingChapter: Bool = false
    var isSynthesizingAudio: Bool = false
    var errorMessage: String? = nil
    var statusNotice: String? = nil

    /// True when playing a real recorded audio stream (Legado `bookSourceType == 1` or local MP3/M4B)
    /// rather than synthesized TTS prose.
    var isAudioStreamMode: Bool = false
    var audioCurrentTime: Double = 0
    var audioDuration: Double = 0
    var isCurrentEpisodeCached: Bool = false

    /// Per-book intro/outro skip seconds (`0...90`).
    var currentBookSkipIntro: Int = 0 {
        didSet {
            let clamped = min(max(0, currentBookSkipIntro), 90)
            if clamped != currentBookSkipIntro { currentBookSkipIntro = clamped; return }
            if let id = activeBook?.id {
                defaults.set(clamped, forKey: Keys.skipIntro(id))
            }
        }
    }

    var currentBookSkipOutro: Int = 0 {
        didSet {
            let clamped = min(max(0, currentBookSkipOutro), 90)
            if clamped != currentBookSkipOutro { currentBookSkipOutro = clamped; return }
            if let id = activeBook?.id {
                defaults.set(clamped, forKey: Keys.skipOutro(id))
            }
        }
    }

    /// Vocal clarity & soft-limiting loudness boost (`+7 dB`) for quiet audiobook recordings.
    var voiceBoostEnabled: Bool {
        didSet {
            defaults.set(voiceBoostEnabled, forKey: Keys.voiceBoost)
            applyVoiceBoostToActiveStream()
        }
    }

    /// Offline episode caching progress & cached chapter index set for the active online audiobook.
    var isCachingEpisodes: Bool = false
    var episodeCacheCompleted: Int = 0
    var episodeCacheTotal: Int = 0
    var cachedEpisodeIndices: Set<Int> = []

    /// Incremented whenever timestamped audio notes are added/deleted so SwiftUI lists refresh immediately.
    var audioNotesRevision: UUID = UUID()

    var currentBookAudioNotes: [Bookmark] {
        _ = audioNotesRevision
        return activeBook?.sortedBookmarks.filter { $0.positionKind != .textUTF16 } ?? []
    }

    var formattedAudioCurrentTime: String {
        LocalAudioProvider.formatDuration(audioCurrentTime)
    }

    var formattedAudioDuration: String {
        LocalAudioProvider.formatDuration(audioDuration)
    }

    var activeBook: Book? = nil
    var chapters: [Chapter] = []
    var currentChapterIndex: Int = 0
    var currentBookTitle: String = ""
    var currentChapterTitle: String = ""
    var paragraphs: [String] = []

    var currentParagraphIndex: Int = 0
    var currentExcerpt: String = ""
    var sleepTimerMode: TTSSleepTimerMode = .off

    /// User-facing speed multiplier in `[0.5, 2.0]`.
    var rateMultiplier: Double {
        didSet {
            let clamped = min(max(rateMultiplier, 0.5), 2.0)
            if clamped != rateMultiplier {
                rateMultiplier = clamped
                return
            }
            defaults.set(clamped, forKey: Keys.rateMultiplier)
            if isPlaying {
                if isAudioStreamMode {
                    streamPlayer?.rate = Float(clamped)
                    updateNowPlayingInfo()
                } else {
                    restartCurrentParagraph()
                }
            }
        }
    }

    /// Legacy raw `AVSpeechUtterance.rate` bridge for backward compatibility.
    var speechRate: Double {
        get { Self.utteranceRate(forMultiplier: rateMultiplier) }
        set {
            let defaultRate = Double(AVSpeechUtteranceDefaultSpeechRate)
            rateMultiplier = min(max(newValue / max(0.1, defaultRate), 0.5), 2.0)
        }
    }

    var selectedVoiceIdentifier: String {
        didSet {
            defaults.set(selectedVoiceIdentifier, forKey: Keys.voiceID)
            if isPlaying && engineConfig.activeEngine == .system {
                restartCurrentParagraph()
            }
        }
    }

    /// Optional callback invoked when the player autonomously advances/jumps to another chapter
    /// while a ReaderView for the same book is alive on screen.
    var onChapterSynced: ((UUID, Int) -> Void)?
    @ObservationIgnored private var chapterSyncOwner: UUID?

    func setChapterSyncHandler(owner: UUID, handler: @escaping (UUID, Int) -> Void) {
        chapterSyncOwner = owner
        onChapterSynced = handler
    }

    func clearChapterSyncHandler(owner: UUID) {
        guard chapterSyncOwner == owner else { return }
        chapterSyncOwner = nil
        onChapterSynced = nil
    }

    /// Legacy callbacks for standalone usage without a bound SwiftData `Book`.
    var onChapterCompleted: (() -> Void)?
    var onRequestNextChapter: (() -> Void)?
    var onRequestPreviousChapter: (() -> Void)?

    var sleepTimerTask: Task<Void, Never>?
    var chapterLoadTask: Task<Void, Never>?
    private var synthesisTask: Task<Void, Never>?
    private var prefetchTask: Task<Void, Never>?
    var playbackEpoch: Int = 0
    var chapterLoadEpoch: Int = 0

    /// Ordered pieces of the current paragraph. Single-voice playback is one `.narration` piece, so
    /// the pipeline has exactly one shape and progress stays anchored to `currentParagraphIndex`.
    private var currentSegments: [TTSDialogueSegment] = []
    private var currentSegmentIndex: Int = 0

    // Lightweight in-memory LRU cache for recently synthesized remote audio chunks
    private var audioCache: [String: Data] = [:]
    private var audioCacheOrder: [String] = []
    private let maxCachedClips = 12

    weak var boundModelContext: ModelContext?
    weak var boundSettings: ReaderSettingsStore?
    var boundAPIConfig: CustomAPISettingsSnapshot?

    // MARK: - Derived UI Helpers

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

    var selectedSystemVoiceName: String {
        if selectedVoiceIdentifier.isEmpty {
            return "系统默认"
        }
        if let match = availableVoices.first(where: { $0.id == selectedVoiceIdentifier }) {
            return match.name
        }
        return "系统默认"
    }

    var selectedVoiceDisplayName: String {
        switch engineConfig.activeEngine {
        case .system:
            return selectedSystemVoiceName
        case .edgeTTS, .openAICompat, .customHTTP:
            return engineConfig.activeVoiceShortLabel
        }
    }

    var formattedRate: String {
        String(format: "%.1fx", rateMultiplier)
    }

    var sleepSecondsRemaining: Int? {
        if case .countdown(let sec) = sleepTimerMode, sec > 0 {
            return sec
        }
        return nil
    }

    var formattedSleepRemaining: String? {
        switch sleepTimerMode {
        case .off:
            return nil
        case .endOfChapter:
            return "播完本章"
        case .countdown(let sec):
            guard sec > 0 else { return nil }
            let mins = (sec + 59) / 60
            return "\(mins)分"
        }
    }

    var canGoPreviousChapter: Bool {
        if !chapters.isEmpty {
            return currentChapterIndex > 0
        }
        return onRequestPreviousChapter != nil
    }

    var canGoNextChapter: Bool {
        if !chapters.isEmpty {
            return currentChapterIndex + 1 < chapters.count
        }
        return onRequestNextChapter != nil
    }

    var chapterProgressPercent: Int {
        guard !paragraphs.isEmpty else { return 0 }
        return Int((Double(currentParagraphIndex + 1) / Double(paragraphs.count) * 100.0).rounded())
    }

    // MARK: - Init

    init(engineConfig: TTSEngineConfigStore = TTSEngineConfigStore(), environment: TTSPlaybackEnvironment = .init()) {
        self.engineConfig = engineConfig
        self.environment = environment
        self.defaults = .standard
        let savedMult = UserDefaults.standard.double(forKey: Keys.rateMultiplier)
        if savedMult >= 0.5 && savedMult <= 2.0 {
            self.rateMultiplier = savedMult
        } else {
            let legacy = UserDefaults.standard.double(forKey: Keys.legacyRate)
            if legacy > 0 {
                let defaultRate = Double(AVSpeechUtteranceDefaultSpeechRate)
                self.rateMultiplier = min(max(legacy / max(0.1, defaultRate), 0.5), 2.0)
            } else {
                self.rateMultiplier = 1.0
            }
        }
        self.selectedVoiceIdentifier = UserDefaults.standard.string(forKey: Keys.voiceID) ?? ""
        self.voiceBoostEnabled = UserDefaults.standard.bool(forKey: Keys.voiceBoost)
        super.init()
        engineConfig.onDualVoiceChange = { [weak self] in self?.applyDualVoiceChange() }
        installAudioSessionObservers()
        episodeCacheObserver = NotificationCenter.default.addObserver(forName: AudioEpisodeCache.didChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.refreshCachedEpisodeIndices() }
        }
    }

    deinit {
        if let obs = interruptionObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        if let obs = routeChangeObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        if let obs = episodeCacheObserver {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    /// Call after changing engine/voice settings so active playback seamlessly picks up the new voice.
    func applyEngineSettingsChange() {
        audioCache.removeAll()
        audioCacheOrder.removeAll()
        statusNotice = nil
        errorMessage = nil
        if isPlaying {
            restartCurrentParagraph()
        }
    }

    /// A voice/rate change only alters the split segments, so the current paragraph is re-spoken from
    /// its beginning — same contract as switching engine. Cache keys include the voice, so the
    /// narration clips of the other voice are still reused.
    private func applyDualVoiceChange() {
        audioCache.removeAll()
        audioCacheOrder.removeAll()
        statusNotice = nil
        errorMessage = nil
        if isPlaying {
            restartCurrentParagraph()
        }
    }

    /// Uses its own synthesizer and waits for preview completion so cancellation owns
    /// the entire preview lifetime, including already-buffered remote audio.
    func previewActiveEngine(sampleText: String = "你好，这是观页书房的语音试听效果，祝你阅读愉快。") async throws -> String {
        guard !isPrivacyLocked else { throw CancellationError() }
        finishPreview(result: .failure(CancellationError()), restorePlayback: false)
        let token = UUID()
        previewToken = token
        suspendMainOutput()
        let startTime = environment.now()
        let snapshot = engineConfig.snapshot
        do {
            return try await withTaskCancellationHandler {
                try Task.checkCancellation()
                try await environment.audioSession.activate()
                try checkPreview(token)
                let message: String
                if snapshot.activeEngine == .system {
                    let utterance = makeSystemUtterance(text: sampleText)
                    message = "已使用系统离线语音试听（\(selectedSystemVoiceName)）"
                    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                        previewContinuation = continuation
                        environment.previewSpeech.speak(utterance, onStart: {}, onFinish: { [weak self] success in
                            self?.finishPreview(token: token, result: success ? .success(()) : .failure(CancellationError()))
                        })
                    }
                } else {
                    let data = try await environment.synthesize(sampleText, rateMultiplier, snapshot)
                    try checkPreview(token)
                    let player = try environment.makeClip(data)
                    previewAudioPlayer = player
                    message = String(format: "试听成功 · %d KB · %.2fs", max(1, data.count / 1024), environment.now().timeIntervalSince(startTime))
                    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                        previewContinuation = continuation
                        player.onFinish = { [weak self] success in
                            self?.finishPreview(token: token, result: success ? .success(()) : .failure(TTSSynthesisError.protocolError("试听音频播放失败")))
                        }
                        if !player.play() {
                            finishPreview(token: token, result: .failure(TTSSynthesisError.protocolError("试听音频无法开始播放")))
                        }
                    }
                }
                try Task.checkCancellation()
                return message
            } onCancel: {
                Task { @MainActor [weak self] in
                    self?.finishPreview(token: token, result: .failure(CancellationError()))
                }
            }
        } catch {
            finishPreview(token: token, result: .failure(error))
            // A cancelled activation may finish after the cancellation handler has
            // already cleared this preview's token. Release that late activation too.
            releaseAudioSessionIfIdle()
            throw error
        }
    }

    private func checkPreview(_ token: UUID) throws {
        try Task.checkCancellation()
        guard previewToken == token, !isPrivacyLocked else { throw CancellationError() }
    }

    func finishPreview(token: UUID? = nil, result: Result<Void, any Error>, restorePlayback: Bool = true) {
        guard let current = previewToken, token == nil || token == current else { return }
        previewToken = nil
        environment.previewSpeech.stop()
        previewAudioPlayer?.stop()
        previewAudioPlayer = nil
        let continuation = previewContinuation
        previewContinuation = nil
        continuation?.resume(with: result)
        if restorePlayback && wantsPlayback && isActive {
            resumeMainPlayback()
        } else if restorePlayback {
            releaseAudioSessionIfIdle()
        }
    }

    // MARK: - Start Playback

    func startBookPlayback(
        book: Book,
        chapters: [Chapter],
        chapterIndex: Int,
        chapterTitle: String,
        text: String,
        modelContext: ModelContext,
        settings: ReaderSettingsStore,
        apiConfigSnapshot: CustomAPISettingsSnapshot,
        startingAt paragraphIndex: Int = 0
    ) {
        guard !isPrivacyLocked else { return }
        flushListeningSession()
        chapterLoadTask?.cancel()
        errorMessage = nil
        statusNotice = nil
        isLoadingChapter = false

        book.migrateLegacyAudioProgressIfNeeded()
        self.activeBook = book
        self.chapters = chapters
        self.currentChapterIndex = min(max(0, chapterIndex), max(0, chapters.count - 1))
        self.boundModelContext = modelContext
        self.boundSettings = settings
        self.boundAPIConfig = apiConfigSnapshot

        startTextPlayback(
            bookTitle: book.title,
            chapterTitle: chapterTitle,
            text: text,
            startingAt: paragraphIndex
        )
    }

    func start(bookTitle: String, chapterTitle: String, text: String, startingAt paragraphIndex: Int = 0) {
        guard !isPrivacyLocked else { return }
        flushListeningSession()
        activeBook = nil
        chapters = []
        currentChapterIndex = 0
        boundModelContext = nil
        boundSettings = nil
        boundAPIConfig = nil
        startTextPlayback(bookTitle: bookTitle, chapterTitle: chapterTitle, text: text, startingAt: paragraphIndex)
    }

    private func startTextPlayback(bookTitle: String, chapterTitle: String, text: String, startingAt paragraphIndex: Int) {
        flushListeningSession()
        wantsPlayback = false
        finishPreview(result: .failure(CancellationError()), restorePlayback: false)
        chapterLoadTask?.cancel()
        chapterLoadEpoch &+= 1
        interruptedPlaybackEpoch = nil
        cancelActiveSpeechOutputs()
        teardownAudioStream()
        isAudioStreamMode = false
        audioCurrentTime = 0
        audioDuration = 0
        isCurrentEpisodeCached = false

        currentBookTitle = bookTitle
        currentChapterTitle = chapterTitle
        isActive = false
        isPaused = false
        isLoadingChapter = false
        currentParagraphIndex = 0
        currentExcerpt = ""
        errorMessage = nil
        statusNotice = nil
        paragraphs = Self.splitSpeakableChunks(title: chapterTitle, text: text)
        guard !paragraphs.isEmpty else { releaseAudioSessionIfIdle(); return }

        setupRemoteCommands()

        isActive = true
        wantsPlayback = true
        isPaused = false
        currentParagraphIndex = min(max(0, paragraphIndex), paragraphs.count - 1)
        speakParagraph(at: currentParagraphIndex)
    }

    func syncExternalChapter(chapterIndex: Int, chapterTitle: String, text: String) {
        guard isActive else { return }
        chapterLoadTask?.cancel()
        chapterLoadEpoch &+= 1
        cancelActiveSpeechOutputs()
        currentChapterIndex = chapterIndex
        currentChapterTitle = chapterTitle
        errorMessage = nil
        paragraphs = Self.splitSpeakableChunks(title: chapterTitle, text: text)
        guard !paragraphs.isEmpty else { return }
        currentParagraphIndex = 0
        if wantsPlayback && previewToken == nil {
            speakParagraph(at: 0)
        } else {
            currentExcerpt = paragraphs[0]
            updateNowPlayingInfo()
        }
    }

    // MARK: - Transport Controls

    /// Unlocking never recreates old intent; the next explicit Play request owns it.
    func setPrivacyLocked(_ locked: Bool) {
        guard isPrivacyLocked != locked else { return }
        isPrivacyLocked = locked
        guard locked else { return }
        privacyGeneration &+= 1
        interruptedPlaybackEpoch = nil
        wantsPlayback = false
        finishPreview(result: .failure(CancellationError()), restorePlayback: false)
        chapterLoadEpoch &+= 1
        chapterLoadTask?.cancel()
        chapterLoadTask = nil
        if isLoadingChapter && !isAudioStreamMode {
            // The old chapter body must not be spoken for the newly selected chapter.
            paragraphs = []
            currentParagraphIndex = 0
        }
        isLoadingChapter = false
        cancelActiveSpeechOutputs()
        if isAudioStreamMode { teardownAudioStream() }
        isPaused = isActive
        pausedAt = environment.now()
        flushListeningSession()
        if isAudioStreamMode { persistAudioProgress(force: true) }
        releaseAudioSessionIfIdle()
    }

    func togglePlayPause() {
        guard isActive, !isPrivacyLocked else { return }
        interruptedPlaybackEpoch = nil
        if wantsPlayback {
            wantsPlayback = false
            suspendMainOutput()
            pausedAt = environment.now()
            flushListeningSession()
            if isAudioStreamMode { persistAudioProgress(force: true) }
        } else {
            wantsPlayback = true
            isPaused = false
            resumeMainPlayback()
        }
        updateNowPlayingInfo()
    }

    func suspendMainOutput() {
        resumeTask?.cancel()
        resumeTask = nil
        synthesisTask?.cancel()
        synthesisTask = nil
        synthesizer.pause()
        audioPlayer?.pause()
        streamPlayer?.pause()
        listeningRecorder.suspend(at: environment.now())
        isPlaying = false
        isPaused = isActive
        isSynthesizingAudio = false
        updateNowPlayingInfo()
    }

    func resumeMainPlayback() {
        guard isActive, wantsPlayback, previewToken == nil, !isPrivacyLocked else { return }
        if isAudioStreamMode && isPreparingStream { return }
        if isAudioStreamMode, streamPlayer == nil {
            if !isLoadingChapter, chapters.indices.contains(currentChapterIndex) {
                loadAndPlayAudioChapter(at: currentChapterIndex, resumeSeconds: audioCurrentTime)
            }
            return
        }
        if !isAudioStreamMode, audioPlayer == nil {
            // Nothing to speak for this chapter (its load failed, or it was cleared): reload the
            // target chapter instead of leaving play with no effect. This must run even while the
            // synthesizer is paused, because a failed load pauses it.
            if !isLoadingChapter, paragraphs.isEmpty, chapters.indices.contains(currentChapterIndex) {
                jumpToChapter(at: currentChapterIndex)
                return
            }
            if !synthesizer.isPaused {
                if !isLoadingChapter, paragraphs.indices.contains(currentParagraphIndex) {
                    speakParagraph(at: currentParagraphIndex)
                }
                return
            }
        }
        let epoch = playbackEpoch
        resumeTask?.cancel()
        resumeTask = Task { [weak self] in
            guard let self, await self.activateMainAudioSession(epoch: epoch) else { return }
            self.restorePlaybackVolume()
            if self.isAudioStreamMode, let stream = self.streamPlayer {
                if let pausedAt = self.pausedAt, self.environment.now().timeIntervalSince(pausedAt) >= 30, self.audioCurrentTime > 3 {
                    let rewind = max(Double(self.currentBookSkipIntro), self.audioCurrentTime - 3)
                    self.audioCurrentTime = rewind
                    await stream.seek(to: CMTime(seconds: self.currentChapterBaseOffset + rewind, preferredTimescale: 600),
                                      toleranceBefore: .zero, toleranceAfter: .zero)
                    guard self.canOutput(epoch: epoch), !Task.isCancelled else { return }
                }
                self.pausedAt = nil
                stream.playImmediately(atRate: Float(self.rateMultiplier))
                // timeControlStatus, rather than a play request, begins the listening window.
            } else if let clip = self.audioPlayer {
                if clip.play() { self.markOutputStarted(epoch: epoch) }
                else { self.failPlayback("音频无法开始播放") }
            } else if !self.synthesizer.resume() {
                // Resume the exact segment that was paused, not the paragraph's first one.
                if self.currentSegments.isEmpty { self.speakParagraph(at: self.currentParagraphIndex) }
                else { self.speakCurrentSegment() }
            }
            self.updateNowPlayingInfo()
        }
    }

    func canOutput(epoch: Int) -> Bool {
        isActive && wantsPlayback && previewToken == nil && playbackEpoch == epoch && !isPrivacyLocked
    }

    func markOutputStarted(epoch: Int) {
        guard canOutput(epoch: epoch) else { return }
        isPlaying = true
        isPaused = false
        isSynthesizingAudio = false
        beginListeningSessionIfNeeded()
        updateNowPlayingInfo()
    }

    func failPlayback(_ message: String) {
        wantsPlayback = false
        suspendMainOutput()
        isLoadingChapter = false
        flushListeningSession()
        errorMessage = message
        releaseAudioSessionIfIdle()
    }

    func previousParagraph() {
        guard isActive else { return }
        if currentParagraphIndex > 0 {
            speakParagraph(at: currentParagraphIndex - 1)
        } else if canGoPreviousChapter {
            previousChapter()
        }
    }

    func nextParagraph() {
        guard isActive else { return }
        if currentParagraphIndex + 1 < paragraphs.count {
            speakParagraph(at: currentParagraphIndex + 1)
        } else if canGoNextChapter {
            nextChapter()
        }
    }

    func jumpToParagraph(_ index: Int) {
        guard isActive, paragraphs.indices.contains(index) else { return }
        speakParagraph(at: index)
    }

    func previousChapter() {
        if !chapters.isEmpty && activeBook != nil {
            guard currentChapterIndex > 0 else { return }
            jumpToChapter(at: currentChapterIndex - 1)
        } else {
            onRequestPreviousChapter?()
        }
    }

    func nextChapter() {
        if !chapters.isEmpty && activeBook != nil {
            guard currentChapterIndex + 1 < chapters.count else { return }
            jumpToChapter(at: currentChapterIndex + 1)
        } else {
            onRequestNextChapter?()
        }
    }

    func jumpToChapter(at targetIndex: Int, paragraphIndex: Int = 0) {
        guard !isPrivacyLocked, let book = activeBook,
              chapters.indices.contains(targetIndex) else { return }

        if isAudioStreamMode || book.isAudioBook {
            isAudioStreamMode = true
            loadAndPlayAudioChapter(at: targetIndex, resumeSeconds: 0)
            return
        }

        chapterLoadTask?.cancel()
        chapterLoadEpoch &+= 1
        let loadEpoch = chapterLoadEpoch
        let loadPrivacyGeneration = privacyGeneration
        finishPreview(result: .failure(CancellationError()), restorePlayback: false)
        cancelActiveSpeechOutputs()

        isPlaying = false
        isPaused = !wantsPlayback
        isSynthesizingAudio = false
        isLoadingChapter = true
        errorMessage = nil

        let targetChapter = chapters[targetIndex]
        // 章节身份与本段正文必须始终同一章：先清空旧正文再提交新身份，
        // 加载成功后才写入新正文；失败时身份对应空正文，播放重试的是目标章而不是续读旧章。
        currentChapterIndex = targetIndex
        let displayTitle = boundSettings?.chineseScriptMode.convert(targetChapter.title) ?? targetChapter.title
        currentChapterTitle = displayTitle
        paragraphs = []
        currentParagraphIndex = 0
        currentExcerpt = "正在加载「\(displayTitle)」..."

        let modelContext = boundModelContext
        let settings = boundSettings
        let apiConfig = boundAPIConfig ?? CustomAPISettingsSnapshot(baseURL: "", bearerToken: "", useMockMode: true, isEnabled: true)

        chapterLoadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let rawText = try await self.resolveChapterPlainText(
                    book: book,
                    chapter: targetChapter,
                    modelContext: modelContext,
                    apiConfigSnapshot: apiConfig,
                    requestEpoch: loadEpoch,
                    requestPrivacyGeneration: loadPrivacyGeneration
                )
                guard !Task.isCancelled, self.chapterLoadEpoch == loadEpoch, self.activeBook?.id == book.id else { return }

                let replaced = self.applyReplaceRules(to: rawText, bookTitle: book.title, modelContext: modelContext)
                let finalText = settings?.chineseScriptMode.convert(replaced) ?? replaced

                book.currentChapterIndex = targetIndex
                book.currentCharOffset = 0
                book.lastReadAt = .now
                try? modelContext?.save()

                self.isLoadingChapter = false
                self.paragraphs = Self.splitSpeakableChunks(title: displayTitle, text: finalText)
                if self.paragraphs.isEmpty {
                    self.failPlayback("该章节暂无可朗读的正文内容")
                    return
                }
                let startParagraph = min(max(0, paragraphIndex), self.paragraphs.count - 1)
                self.currentParagraphIndex = startParagraph
                self.onChapterSynced?(book.id, targetIndex)
                if self.isActive && self.wantsPlayback && self.previewToken == nil {
                    self.speakParagraph(at: startParagraph)
                } else {
                    self.currentExcerpt = self.paragraphs[startParagraph]
                }
            } catch {
                guard !Task.isCancelled, self.chapterLoadEpoch == loadEpoch, self.activeBook?.id == book.id else { return }
                self.isLoadingChapter = false
                self.currentExcerpt = ""
                self.failPlayback("章节加载失败：\(error.localizedDescription)")
            }
        }
    }

    func stop() {
        flushListeningSession()
        wantsPlayback = false
        interruptedPlaybackEpoch = nil
        chapterLoadEpoch &+= 1
        chapterLoadTask?.cancel()
        chapterLoadTask = nil
        nextEpisodePrefetchTask?.cancel()
        nextEpisodePrefetchTask = nil
        cancelBatchCacheEpisodes()
        if isAudioStreamMode {
            persistAudioProgress(force: true)
            teardownAudioStream()
        }
        cancelActiveSpeechOutputs()
        finishPreview(result: .failure(CancellationError()), restorePlayback: false)

        isActive = false
        isPlaying = false
        isPaused = false
        isLoadingChapter = false
        isSynthesizingAudio = false
        isAudioStreamMode = false
        isCurrentEpisodeCached = false
        audioCurrentTime = 0
        audioDuration = 0
        pausedAt = nil
        errorMessage = nil
        statusNotice = nil
        currentExcerpt = ""
        cancelSleepTimer()
        AudiobookLiveActivityController.endAll()
        teardownRemoteCommands()
        releaseAudioSessionIfIdle()
    }

    // MARK: - Text Chunking & Rate Mapping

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

    static func utteranceRate(forMultiplier multiplier: Double) -> Double {
        let m = min(max(multiplier, 0.5), 2.0)
        let defaultRate = Double(AVSpeechUtteranceDefaultSpeechRate)
        let mapped: Double
        if m <= 1.0 {
            mapped = defaultRate * (0.5 + 0.5 * m)
        } else {
            mapped = defaultRate + (m - 1.0) * 0.16
        }
        return min(
            max(mapped, Double(AVSpeechUtteranceMinimumSpeechRate)),
            Double(AVSpeechUtteranceMaximumSpeechRate)
        )
    }

    // MARK: - Internal Multi-Engine Speech Pipeline

    func cancelActiveSpeechOutputs() {
        listeningRecorder.suspend(at: environment.now())
        playbackEpoch &+= 1
        resumeTask?.cancel()
        resumeTask = nil
        synthesisTask?.cancel()
        synthesisTask = nil
        prefetchTask?.cancel()
        prefetchTask = nil
        synthesizer.stop()
        audioPlayer?.stop()
        audioPlayer = nil
        isPlaying = false
        isSynthesizingAudio = false
    }

    private func speakParagraph(at index: Int) {
        guard paragraphs.indices.contains(index) else { return }
        currentParagraphIndex = index
        let text = paragraphs[index]
        currentExcerpt = text
        // Re-splitting on every paragraph is what keeps a voice change mid-chapter consistent.
        let snapshot = engineConfig.snapshot
        if snapshot.canSplitVoices, let segments = TTSDialogueSplitter.segments(in: text) {
            currentSegments = segments
        } else {
            currentSegments = [TTSDialogueSegment(role: .narration, text: text)]
        }
        currentSegmentIndex = 0
        speakCurrentSegment()
    }

    /// Speaks `currentSegments[currentSegmentIndex]`. Paragraph progress moved in `speakParagraph`,
    /// so nothing here touches `currentParagraphIndex`/progress.
    private func speakCurrentSegment() {
        guard currentSegments.indices.contains(currentSegmentIndex) else { return }
        cancelActiveSpeechOutputs()
        let epoch = playbackEpoch
        let segment = currentSegments[currentSegmentIndex]
        let text = segment.text
        errorMessage = nil
        isPaused = !wantsPlayback || previewToken != nil
        guard wantsPlayback, previewToken == nil else { updateNowPlayingInfo(); return }

        let base = engineConfig.snapshot
        let snapshot = base.voice(for: segment.role)
        let segmentRate = base.rate(for: segment.role, base: rateMultiplier)
        let key = cacheKey(for: text, rate: segmentRate, config: snapshot)
        isSynthesizingAudio = snapshot.activeEngine != .system
        updateNowPlayingInfo()
        synthesisTask = Task { [weak self] in
            guard let self, await self.activateMainAudioSession(epoch: epoch) else { return }
            if snapshot.activeEngine == .system {
                self.speakWithSystemVoice(text: text, role: segment.role, rate: segmentRate)
                return
            }
            do {
                let data: Data
                if let cached = self.audioCache[key] { data = cached }
                else { data = try await self.environment.synthesize(text, segmentRate, snapshot) }
                guard !Task.isCancelled, self.canOutput(epoch: epoch) else { return }
                self.storeInAudioCache(key: key, data: data)
                self.isSynthesizingAudio = false
                self.statusNotice = nil
                self.playSynthesizedAudio(data, at: self.currentSegmentIndex, snapshot: snapshot)
            } catch {
                guard !Task.isCancelled, self.canOutput(epoch: epoch) else { return }
                self.isSynthesizingAudio = false
                if Self.isCancellation(error) {
                    self.wantsPlayback = false
                    self.suspendMainOutput()
                    self.flushListeningSession()
                } else if snapshot.autoFallbackToSystem {
                    self.statusNotice = "\(snapshot.activeEngine.shortName) 合成失败（\(error.localizedDescription)），已临时回退系统离线语音"
                    self.speakWithSystemVoice(text: text, role: segment.role, rate: segmentRate)
                } else {
                    self.failPlayback(error.localizedDescription)
                }
            }
        }
    }

    private static func isCancellation(_ error: any Error) -> Bool {
        let native = error as NSError
        return error is CancellationError || (native.domain == NSURLErrorDomain && native.code == NSURLErrorCancelled)
    }

    private func makeSystemUtterance(text: String, role: TTSDialogueRole = .narration, rate: Double? = nil) -> AVSpeechUtterance {
        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = Float(Self.utteranceRate(forMultiplier: rate ?? rateMultiplier))
        utterance.pitchMultiplier = 1
        utterance.postUtteranceDelay = 0.12
        let identifier = role == .dialogue ? systemDialogueVoiceIdentifier : selectedVoiceIdentifier
        utterance.voice = identifier.isEmpty ? nil : AVSpeechSynthesisVoice(identifier: identifier)
        if utterance.voice == nil { utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN") }
        return utterance
    }

    /// The system voice a dialogue segment speaks with; empty falls back to the narration voice.
    private var systemDialogueVoiceIdentifier: String {
        let snapshot = engineConfig.snapshot
        guard snapshot.canSplitVoices else { return selectedVoiceIdentifier }
        return snapshot.systemDialogueVoiceID.isEmpty ? selectedVoiceIdentifier : snapshot.systemDialogueVoiceID
    }

    private func speakWithSystemVoice(text: String, role: TTSDialogueRole = .narration, rate: Double? = nil) {
        let epoch = playbackEpoch
        guard canOutput(epoch: epoch) else { return }
        isSynthesizingAudio = false
        synthesizer.speak(makeSystemUtterance(text: text, role: role, rate: rate), onStart: { [weak self] in
            self?.markOutputStarted(epoch: epoch)
        }, onFinish: { [weak self] success in
            guard let self, self.canOutput(epoch: epoch) else { return }
            self.listeningRecorder.suspend(at: self.environment.now())
            self.isPlaying = false
            if success { self.handleCurrentSegmentFinished() }
            else { self.failPlayback("系统语音播放中断") }
        })
    }

    private func playSynthesizedAudio(_ data: Data, at segmentIndex: Int, snapshot: TTSEngineConfigSnapshot) {
        do {
            let player = try environment.makeClip(data)
            if snapshot.activeEngine == .customHTTP {
                let usesSpeed = snapshot.customHTTP.urlTemplate.contains("Speed")
                    || snapshot.customHTTP.urlTemplate.contains("ratePercent")
                    || snapshot.customHTTP.bodyTemplate.contains("Speed")
                    || snapshot.customHTTP.bodyTemplate.contains("ratePercent")
                if !usesSpeed { player.rate = Float(min(max(rateMultiplier, 0.5), 2.0)) }
            }
            let epoch = playbackEpoch
            let clipID = ObjectIdentifier(player)
            player.onFinish = { [weak self] success in
                guard let self, self.canOutput(epoch: epoch), let current = self.audioPlayer,
                      ObjectIdentifier(current) == clipID else { return }
                self.listeningRecorder.suspend(at: self.environment.now())
                self.isPlaying = false
                if success { self.handleCurrentSegmentFinished() }
                else { self.failPlayback("音频播放失败") }
            }
            audioPlayer = player
            guard player.play() else { throw TTSSynthesisError.protocolError("音频无法开始播放") }
            markOutputStarted(epoch: epoch)
            scheduleNextParagraphPrefetch(after: segmentIndex, snapshot: snapshot)
        } catch {
            audioPlayer?.stop()
            audioPlayer = nil
            if snapshot.autoFallbackToSystem {
                statusNotice = "音频解码失败，已临时回退系统离线语音"
                let fallbackText = currentSegments.indices.contains(segmentIndex)
                    ? currentSegments[segmentIndex].text
                    : (paragraphs.indices.contains(currentParagraphIndex) ? paragraphs[currentParagraphIndex] : "")
                let fallbackRole = currentSegments.indices.contains(segmentIndex) ? currentSegments[segmentIndex].role : .narration
                speakWithSystemVoice(text: fallbackText, role: fallbackRole)
            } else {
                failPlayback("音频解码失败：\(error.localizedDescription)")
            }
        }
    }

    /// Prefetches the next segment of this paragraph, or the first one of the next paragraph, so the
    /// voice switch never waits on a round trip it could have avoided.
    private func scheduleNextParagraphPrefetch(after segmentIndex: Int, snapshot: TTSEngineConfigSnapshot) {
        let base = engineConfig.snapshot
        let next: (text: String, role: TTSDialogueRole, rate: Double, config: TTSEngineConfigSnapshot)?
        let nextSegment = segmentIndex + 1
        if currentSegments.indices.contains(nextSegment) {
            let segment = currentSegments[nextSegment]
            let voice = base.voice(for: segment.role)
            next = (segment.text, segment.role, base.rate(for: segment.role, base: rateMultiplier), voice)
        } else {
            let nextParagraph = currentParagraphIndex + 1
            guard paragraphs.indices.contains(nextParagraph),
                  let segments = segments(ofParagraphAt: nextParagraph, snapshot: base),
                  let first = segments.first else { return }
            let voice = base.voice(for: first.role)
            next = (first.text, first.role, base.rate(for: first.role, base: rateMultiplier), voice)
        }
        guard let next, next.config.activeEngine != .system else { return }

        let rate = next.rate
        let key = cacheKey(for: next.text, rate: rate, config: next.config)
        guard audioCache[key] == nil else { return }

        let epoch = playbackEpoch
        prefetchTask?.cancel()
        prefetchTask = Task { [weak self] in
            guard let self else { return }
            if let data = try? await self.environment.synthesize(next.text, rate, next.config), !Task.isCancelled, self.playbackEpoch == epoch {
                self.storeInAudioCache(key: key, data: data)
            }
        }
    }

    private func segments(ofParagraphAt index: Int, snapshot: TTSEngineConfigSnapshot) -> [TTSDialogueSegment]? {
        guard paragraphs.indices.contains(index) else { return nil }
        let text = paragraphs[index]
        if snapshot.canSplitVoices, let segments = TTSDialogueSplitter.segments(in: text) { return segments }
        return [TTSDialogueSegment(role: .narration, text: text)]
    }

    private func cacheKey(for text: String, rate: Double, config: TTSEngineConfigSnapshot) -> String {
        let voiceSig: String
        switch config.activeEngine {
        case .system: voiceSig = selectedVoiceIdentifier
        case .edgeTTS: voiceSig = config.edgeVoiceID
        case .openAICompat: voiceSig = "\(config.openAIBaseURL)|\(config.openAIModel)|\(config.openAIVoice)"
        case .customHTTP: voiceSig = "\(config.customHTTP.urlTemplate)|\(config.customHTTP.voiceName)"
        }
        return "\(config.activeEngine.rawValue)|\(voiceSig)|\(String(format: "%.1f", rate))|\(text)"
    }

    private func storeInAudioCache(key: String, data: Data) {
        if audioCache[key] == nil {
            audioCacheOrder.append(key)
        }
        audioCache[key] = data
        while audioCacheOrder.count > maxCachedClips {
            let evicted = audioCacheOrder.removeFirst()
            audioCache.removeValue(forKey: evicted)
        }
    }

    private func restartCurrentParagraph() {
        guard isActive, paragraphs.indices.contains(currentParagraphIndex) else { return }
        speakParagraph(at: currentParagraphIndex)
    }
    private func handleCurrentSegmentFinished() {
        let nextSegment = currentSegmentIndex + 1
        if currentSegments.indices.contains(nextSegment) {
            currentSegmentIndex = nextSegment
            speakCurrentSegment()
        } else {
            handleCurrentParagraphFinished()
        }
    }

    private func handleCurrentParagraphFinished() {
        guard isActive, wantsPlayback, previewToken == nil else { return }
        let nextIndex = currentParagraphIndex + 1
        if paragraphs.indices.contains(nextIndex) {
            speakParagraph(at: nextIndex)
        } else {
            if sleepTimerMode == .endOfChapter {
                stop()
                return
            }
            if !chapters.isEmpty && activeBook != nil {
                if currentChapterIndex + 1 < chapters.count {
                    jumpToChapter(at: currentChapterIndex + 1)
                } else {
                    wantsPlayback = false
                    isPlaying = false
                    isPaused = false
                    flushListeningSession()
                    updateNowPlayingInfo()
                }
            } else {
                wantsPlayback = false
                isPlaying = false
                flushListeningSession()
                updateNowPlayingInfo()
                onChapterCompleted?()
            }
        }
    }

    // MARK: - Chapter Content Resolution

    private func resolveChapterPlainText(
        book: Book,
        chapter: Chapter,
        modelContext: ModelContext?,
        apiConfigSnapshot: CustomAPISettingsSnapshot,
        requestEpoch: Int,
        requestPrivacyGeneration: UInt64
    ) async throws -> String {
        guard !Task.isCancelled, chapterLoadEpoch == requestEpoch,
              privacyGeneration == requestPrivacyGeneration, !isPrivacyLocked,
              activeBook?.id == book.id else { throw CancellationError() }
        if environment.loadChapterText == nil, let cached = chapter.cachedContent, !cached.isEmpty {
            return cached
        }

        let descriptor = BookDescriptor(book: book)
        let meta = ChapterMeta(
            index: chapter.index,
            title: chapter.title,
            url: chapter.url,
            byteOffset: chapter.byteOffset,
            byteLength: chapter.byteLength
        )

        let sourceType = book.sourceType
        let content: String
        if let loadChapterText = environment.loadChapterText {
            content = try await loadChapterText(book, chapter)
        } else {
            switch sourceType {
            case .localTXT:
                content = try await LocalTXTProvider().fetchContent(for: descriptor, chapter: meta)
            case .localEPUB:
                content = try await LocalEPUBProvider().fetchContent(for: descriptor, chapter: meta)
            case .localAudio:
                throw BookProviderError.parseError("本地音频文件请直接通过有声播放器收听")
            case .localPDF, .localCBZ:
                throw BookProviderError.parseError("该类型不支持文字朗读")
            case .customAPI:
                content = try await CustomAPIProvider(config: apiConfigSnapshot).fetchContent(for: descriptor, chapter: meta)
            case .legadoSource, .legadoAudio, .legadoManga, .legadoVideo:
                let sourceURL = book.sourceIdentifier
                let query = FetchDescriptor<BookSourceRecord>(
                    predicate: #Predicate { $0.sourceURL == sourceURL }
                )
                guard let record = try? modelContext?.fetch(query).first,
                      let source = record.parsedSource else {
                    throw BookProviderError.notConfigured("未找到该书对应的书源 3.0 配置")
                }
                let parsed = try await LegadoProvider(source: source).fetchStructuredContent(for: descriptor, chapter: meta)
                content = parsed.plainText
            }
        }

        // Providers can finish after cancellation. Validate the original request before
        // any SwiftData mutation, including a transient lock that has already unlocked.
        guard !Task.isCancelled, chapterLoadEpoch == requestEpoch,
              privacyGeneration == requestPrivacyGeneration, !isPrivacyLocked,
              activeBook?.id == book.id else { throw CancellationError() }
        switch sourceType {
        case .customAPI, .legadoSource, .legadoAudio, .legadoManga, .legadoVideo:
            chapter.cachedContent = content
            try? modelContext?.save()
        default:
            break
        }
        return content
    }

    private func applyReplaceRules(to raw: String, bookTitle: String, modelContext: ModelContext?) -> String {
        guard let modelContext else { return raw }
        let descriptor = FetchDescriptor<ReplaceRule>(predicate: #Predicate { $0.isEnabled })
        guard let activeRules = try? modelContext.fetch(descriptor), !activeRules.isEmpty else {
            return raw
        }
        return ReplaceRuleEngine.apply(rules: activeRules.map(\.snapshot), to: raw, bookTitle: bookTitle)
    }
}
