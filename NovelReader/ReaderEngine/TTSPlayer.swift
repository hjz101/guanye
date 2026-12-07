import AVFoundation
import Foundation
import MediaPlayer
import Observation
import SwiftData
import UIKit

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
    private enum Keys {
        static let rateMultiplier = "tts.rateMultiplier"
        static let legacyRate = "tts.speechRate"
        static let voiceID = "tts.voiceIdentifier"
        static let voiceBoost = "audio.voiceBoostEnabled"
        static func skipIntro(_ bookID: UUID) -> String { "audio.skipIntro.\(bookID.uuidString)" }
        static func skipOutro(_ bookID: UUID) -> String { "audio.skipOutro.\(bookID.uuidString)" }
    }

    let engineConfig: TTSEngineConfigStore

    private let environment: TTSPlaybackEnvironment
    private var synthesizer: any TTSSpeechOutput { environment.speech }
    private var audioPlayer: (any TTSAudioClip)?
    private var previewAudioPlayer: (any TTSAudioClip)?
    private var previewToken: UUID?
    private var previewContinuation: CheckedContinuation<Void, any Error>?
    private var resumeTask: Task<Void, Never>?
    private var audioSessionEpoch: Int = 0
    private var streamPlayer: AVPlayer?
    private var cachedAudioFile: AudioEpisodeCache.PlaybackFile?
    private var streamTimeObserver: Any?
    private var streamEndObserver: NSObjectProtocol?
    private var streamStatusObservation: NSKeyValueObservation?
    private var streamPlaybackObservation: NSKeyValueObservation?
    private var isPreparingStream = false
    private var currentChapterBaseOffset: Double = 0
    /// 分段声明的本段时长（本地音频 `byteLength`，单位秒）；整文件播放为 0。
    private var currentChapterDeclaredSeconds: Double = 0
    private var currentChapterEndOffset: Double? = nil
    private var lastPersistedAudioSecond: Int = -1
    private var pausedAt: Date? = nil
    private var interruptedPlaybackEpoch: Int?
    private var interruptionInProgress = false
    private var listeningRecorder = ReadingIntervalRecorder()
    private var cachedArtworkBookID: UUID? = nil
    private var cachedNowPlayingArtwork: MPMediaItemArtwork? = nil
    private var nextEpisodePrefetchTask: Task<Void, Never>? = nil
    private var batchEpisodeCacheTask: Task<Void, Never>? = nil
    nonisolated(unsafe) private var interruptionObserver: NSObjectProtocol?
    nonisolated(unsafe) private var routeChangeObserver: NSObjectProtocol?
    nonisolated(unsafe) private var episodeCacheObserver: NSObjectProtocol?
    private let defaults: UserDefaults

    // MARK: - Playback State

    var isActive: Bool = false
    var isPlaying: Bool = false
    var isPaused: Bool = false
    /// User intent survives loading, synthesis, seek and temporary preview suspension.
    private(set) var wantsPlayback: Bool = false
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

    private(set) var activeBook: Book? = nil
    private(set) var chapters: [Chapter] = []
    private(set) var currentChapterIndex: Int = 0
    private(set) var currentBookTitle: String = ""
    private(set) var currentChapterTitle: String = ""
    private(set) var paragraphs: [String] = []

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

    private var sleepTimerTask: Task<Void, Never>?
    private var chapterLoadTask: Task<Void, Never>?
    private var synthesisTask: Task<Void, Never>?
    private var prefetchTask: Task<Void, Never>?
    private var playbackEpoch: Int = 0
    private var chapterLoadEpoch: Int = 0

    /// Ordered pieces of the current paragraph. Single-voice playback is one `.narration` piece, so
    /// the pipeline has exactly one shape and progress stays anchored to `currentParagraphIndex`.
    private var currentSegments: [TTSDialogueSegment] = []
    private var currentSegmentIndex: Int = 0

    // Lightweight in-memory LRU cache for recently synthesized remote audio chunks
    private var audioCache: [String: Data] = [:]
    private var audioCacheOrder: [String] = []
    private let maxCachedClips = 12

    private weak var boundModelContext: ModelContext?
    private weak var boundSettings: ReaderSettingsStore?
    private var boundAPIConfig: CustomAPISettingsSnapshot?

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

    private func finishPreview(token: UUID? = nil, result: Result<Void, any Error>, restorePlayback: Bool = true) {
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

    /// Starts real recorded audiobook playback for Legado `bookSourceType == 1` streams or local MP3/M4B files.
    func startAudioBook(
        book: Book,
        chapterIndex: Int? = nil,
        resumeSeconds: Double? = nil,
        preResolvedStream: LegadoProvider.ResolvedAudioStream? = nil,
        modelContext: ModelContext,
        settings: ReaderSettingsStore,
        apiConfig: CustomAPISettingsSnapshot
    ) {
        guard !isPrivacyLocked else { return }
        flushListeningSession()
        wantsPlayback = false
        finishPreview(result: .failure(CancellationError()), restorePlayback: false)
        chapterLoadEpoch &+= 1
        let loadEpoch = chapterLoadEpoch
        interruptedPlaybackEpoch = nil
        chapterLoadTask?.cancel()
        nextEpisodePrefetchTask?.cancel()
        cancelBatchCacheEpisodes()
        cancelActiveSpeechOutputs()
        teardownAudioStream()

        boundModelContext = modelContext
        boundSettings = settings
        boundAPIConfig = apiConfig

        book.migrateLegacyAudioProgressIfNeeded()
        activeBook = book
        currentBookTitle = book.title
        isAudioStreamMode = true
        paragraphs = []
        currentParagraphIndex = 0
        audioCurrentTime = 0
        audioDuration = 0
        isCurrentEpisodeCached = false
        errorMessage = nil
        statusNotice = nil
        isActive = true
        wantsPlayback = true
        isPaused = false
        isPlaying = false
        isLoadingChapter = false
        pausedAt = nil

        currentBookSkipIntro = defaults.integer(forKey: Keys.skipIntro(book.id))
        currentBookSkipOutro = defaults.integer(forKey: Keys.skipOutro(book.id))
        cachedEpisodeIndices = AudioEpisodeCache.shared.cachedIndices(for: book.id)
        cachedArtworkBookID = nil
        cachedNowPlayingArtwork = nil
        audioNotesRevision = UUID()

        setupRemoteCommands()

        let sorted = book.sortedChapters
        chapters = sorted

        let targetIdx = chapterIndex ?? book.currentChapterIndex
        let startSec = resumeSeconds ?? (chapterIndex == nil ? Double(max(0, book.audioResumeSeconds)) : 0)

        if sorted.isEmpty && book.sourceType == .legadoAudio {
            isLoadingChapter = true
            currentChapterTitle = "正在拉取剧集目录..."
            currentExcerpt = "正在连接有声书源..."
            chapterLoadTask = Task { [weak self] in
                guard let self else { return }
                do {
                    let sourceURL = book.sourceIdentifier
                    let query = FetchDescriptor<BookSourceRecord>(predicate: #Predicate { $0.sourceURL == sourceURL })
                    guard let record = try? modelContext.fetch(query).first,
                          let source = record.parsedSource else {
                        throw BookProviderError.notConfigured("未找到对应的有声书源配置")
                    }
                    let fetched = try await LegadoProvider(source: source).fetchChapters(for: BookDescriptor(book: book))
                    guard !Task.isCancelled, self.chapterLoadEpoch == loadEpoch, self.activeBook?.id == book.id else { return }
                    guard !fetched.isEmpty else {
                        throw BookProviderError.parseError("该有声书暂无可播放剧集")
                    }
                    var created: [Chapter] = []
                    created.reserveCapacity(fetched.count)
                    for meta in fetched {
                        let ch = Chapter(
                            index: meta.index,
                            title: meta.title,
                            url: meta.url,
                            byteOffset: meta.byteOffset,
                            byteLength: meta.byteLength,
                            book: book
                        )
                        modelContext.insert(ch)
                        created.append(ch)
                    }
                    book.totalChapters = created.count
                    try? modelContext.save()
                    self.chapters = created
                    let safeIdx = min(max(0, targetIdx), created.count - 1)
                    self.loadAndPlayAudioChapter(at: safeIdx, resumeSeconds: startSec)
                } catch {
                    guard !Task.isCancelled, self.chapterLoadEpoch == loadEpoch, self.activeBook?.id == book.id else { return }
                    self.isLoadingChapter = false
                    self.wantsPlayback = false
                    self.isPaused = true
                    self.errorMessage = "剧集目录加载失败：\(error.localizedDescription)"
                }
            }
            return
        }

        guard !sorted.isEmpty else {
            wantsPlayback = false
            isPaused = true
            errorMessage = "该有声书暂无可播放章节"
            return
        }

        let safeIdx = min(max(0, targetIdx), sorted.count - 1)
        loadAndPlayAudioChapter(at: safeIdx, resumeSeconds: startSec, preResolvedStream: preResolvedStream)
    }

    func seekAudio(to seconds: Double) {
        guard isAudioStreamMode, let sp = streamPlayer else { return }
        let upper = audioDuration > 0 ? audioDuration : max(seconds, 0)
        let clamped = min(max(0, seconds), upper)
        let absoluteTarget = currentChapterBaseOffset + clamped
        audioCurrentTime = clamped
        sp.seek(to: CMTime(seconds: absoluteTarget, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        persistAudioProgress(force: true)
        updateNowPlayingInfo()
    }

    func skipAudio(by deltaSeconds: Double) {
        guard isAudioStreamMode else { return }
        seekAudio(to: audioCurrentTime + deltaSeconds)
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

    private func suspendMainOutput() {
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

    private func resumeMainPlayback() {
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

    private func canOutput(epoch: Int) -> Bool {
        isActive && wantsPlayback && previewToken == nil && playbackEpoch == epoch && !isPrivacyLocked
    }

    private func markOutputStarted(epoch: Int) {
        guard canOutput(epoch: epoch) else { return }
        isPlaying = true
        isPaused = false
        isSynthesizingAudio = false
        beginListeningSessionIfNeeded()
        updateNowPlayingInfo()
    }

    private func failPlayback(_ message: String) {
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

    // MARK: - Sleep Timer (with Smooth 10s Volume Fade-Out)

    func setSleepTimer(minutes: Int?) {
        cancelSleepTimer()
        guard let minutes, minutes > 0 else { return }
        sleepTimerMode = .countdown(minutes * 60)
        sleepTimerTask = Task { [weak self] in
            while let self, case .countdown(let remaining) = self.sleepTimerMode, remaining > 0 {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                let nextRemaining = remaining - 1
                self.sleepTimerMode = .countdown(nextRemaining)
                // Smooth 10-second fade-out before stopping so sleep isn't startled
                if nextRemaining <= 10 {
                    let level = max(0.05, Float(nextRemaining) / 10.0)
                    self.streamPlayer?.volume = level
                    self.audioPlayer?.volume = level
                }
            }
            if !Task.isCancelled, case .countdown(let remaining) = self?.sleepTimerMode, remaining <= 0 {
                self?.restorePlaybackVolume()
                self?.stop()
            }
        }
    }

    func setSleepAfterCurrentChapter() {
        cancelSleepTimer()
        sleepTimerMode = .endOfChapter
    }

    func cancelSleepTimer() {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        sleepTimerMode = .off
        restorePlaybackVolume()
    }

    private func restorePlaybackVolume() {
        streamPlayer?.volume = 1.0
        audioPlayer?.volume = 1.0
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

    private func cancelActiveSpeechOutputs() {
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

    // MARK: - AVPlayer Real Audio Stream Pipeline

    private func loadAndPlayAudioChapter(
        at targetIndex: Int,
        resumeSeconds: Double,
        preResolvedStream: LegadoProvider.ResolvedAudioStream? = nil
    ) {
        guard !isPrivacyLocked, let book = activeBook, chapters.indices.contains(targetIndex) else { return }

        chapterLoadTask?.cancel()
        chapterLoadEpoch &+= 1
        let loadEpoch = chapterLoadEpoch
        finishPreview(result: .failure(CancellationError()), restorePlayback: false)
        teardownAudioStream()
        cancelActiveSpeechOutputs()
        let outputEpoch = playbackEpoch
        isPreparingStream = true

        let chapter = chapters[targetIndex]
        let effectiveStartSec: Double = {
            if resumeSeconds > 0 { return resumeSeconds }
            return Double(currentBookSkipIntro)
        }()

        currentChapterIndex = targetIndex
        currentChapterTitle = chapter.title
        cachedAudioFile = (book.sourceType == .legadoAudio)
            ? AudioEpisodeCache.shared.playbackFile(bookID: book.id, chapterIndex: chapter.index)
            : nil
        let localCachedURL = cachedAudioFile?.url
        isCurrentEpisodeCached = (book.sourceType == .localAudio || localCachedURL != nil)
        currentExcerpt = isCurrentEpisodeCached ? "正在加载已缓存音频..." : "正在解析音频流..."
        isLoadingChapter = true
        isPlaying = false
        isPaused = !wantsPlayback
        errorMessage = nil
        audioCurrentTime = max(0, effectiveStartSec)
        // 分段声明的时长（byteLength）独立保存，避免整段 asset 时长在上面覆盖分段时长。
        currentChapterDeclaredSeconds = (book.sourceType == .localAudio && chapter.byteLength > 0)
            ? Double(chapter.byteLength) : 0
        audioDuration = chapter.byteLength > 0 ? Double(chapter.byteLength) : 0
        currentChapterBaseOffset = book.sourceType == .localAudio ? Double(max(0, chapter.byteOffset)) : 0
        // byteOffset == 0 也可能是「从 0 开始但有明确结束边界」的分段，此时还无法与整文件区分，
        // 交给 handleStreamStatusChange 拿到真实 asset 时长后补齐终点。
        currentChapterEndOffset = (book.sourceType == .localAudio && chapter.byteOffset > 0 && chapter.byteLength > 0)
            ? Double(chapter.byteOffset) + Double(chapter.byteLength)
            : nil
        lastPersistedAudioSecond = -1

        book.currentChapterIndex = targetIndex
        book.audioResumeSeconds = Int(max(0, effectiveStartSec))
        book.lastReadAt = .now
        try? boundModelContext?.save()

        let modelContext = boundModelContext
        let descriptor = BookDescriptor(book: book)
        let meta = ChapterMeta(
            index: chapter.index,
            title: chapter.title,
            url: chapter.url,
            byteOffset: chapter.byteOffset,
            byteLength: chapter.byteLength
        )

        chapterLoadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let asset: AVURLAsset
                switch book.sourceType {
                case .localAudio:
                    let fileURL = LocalAudioProvider.audioFileURL(for: book.id, relativePath: chapter.url)
                    guard FileManager.default.fileExists(atPath: fileURL.path) else {
                        throw BookProviderError.fileNotFound(chapter.url)
                    }
                    asset = AVURLAsset(url: fileURL)

                case .legadoAudio, .legadoSource, .legadoManga, .legadoVideo:
                    if let cachedURL = localCachedURL {
                        asset = AVURLAsset(url: cachedURL)
                    } else if let preResolvedStream {
                        asset = AVURLAsset(
                            url: preResolvedStream.url,
                            options: ["AVURLAssetHTTPHeaderFieldsKey": preResolvedStream.headers]
                        )
                    } else {
                        let sourceURL = book.sourceIdentifier
                        let query = FetchDescriptor<BookSourceRecord>(predicate: #Predicate { $0.sourceURL == sourceURL })
                        guard let record = try? modelContext?.fetch(query).first,
                              let source = record.parsedSource else {
                            throw BookProviderError.notConfigured("未找到对应的有声书源配置")
                        }
                        let resolved = try await LegadoProvider(source: source).fetchAudioStream(for: descriptor, chapter: meta)
                        guard !Task.isCancelled, self.chapterLoadEpoch == loadEpoch, self.activeBook?.id == book.id else { return }
                        asset = AVURLAsset(
                            url: resolved.url,
                            options: ["AVURLAssetHTTPHeaderFieldsKey": resolved.headers]
                        )
                    }

                default:
                    throw BookProviderError.notConfigured("当前书籍不是有声书")
                }

                guard !Task.isCancelled, self.chapterLoadEpoch == loadEpoch, self.activeBook?.id == book.id else { return }

                let item = AVPlayerItem(asset: asset)
                item.audioTimePitchAlgorithm = .timeDomain
                if self.voiceBoostEnabled {
                    item.audioMix = await AudioVoiceBoostProcessor.buildAudioMix(for: asset)
                }
                guard !Task.isCancelled, self.chapterLoadEpoch == loadEpoch, self.activeBook?.id == book.id else { return }

                let sp = self.environment.makeStream(item)
                sp.automaticallyWaitsToMinimizeStalling = true
                self.streamPlayer = sp

                self.streamStatusObservation = Self.observePlayerItemStatus(item: item, player: self)
                self.streamPlaybackObservation = Self.observeStreamPlayback(on: sp, player: self)
                self.streamEndObserver = Self.observePlayerItemDidPlayToEnd(item: item, player: self)
                self.streamTimeObserver = Self.observePeriodicTime(on: sp, player: self)

                // Respect skip-intro only when duration is unknown or clearly longer than intro+5s
                let safeIntroStart: Double = {
                    if self.audioDuration > 0 && effectiveStartSec >= self.audioDuration - 5 {
                        return 0
                    }
                    return max(0, effectiveStartSec)
                }()
                let initialAbsolute = self.currentChapterBaseOffset + safeIntroStart
                if initialAbsolute > 0.5 {
                    await sp.seek(to: CMTime(seconds: initialAbsolute, preferredTimescale: 600))
                }

                guard !Task.isCancelled, self.chapterLoadEpoch == loadEpoch, self.streamPlayer === sp else { return }
                self.isPreparingStream = false
                if self.wantsPlayback && self.previewToken == nil {
                    guard await self.activateMainAudioSession(epoch: outputEpoch), self.streamPlayer === sp else { return }
                    sp.playImmediately(atRate: Float(self.rateMultiplier))
                } else {
                    self.isPaused = true
                }
                if self.isCurrentEpisodeCached {
                    self.isLoadingChapter = false
                }
                self.currentExcerpt = chapter.title
                self.updateNowPlayingInfo()

                // Quietly pre-cache the next episode in the background for online audiobooks
                if book.sourceType == .legadoAudio {
                    self.scheduleNextEpisodePrefetch(for: book, afterIndex: targetIndex)
                }
            } catch {
                guard !Task.isCancelled, self.chapterLoadEpoch == loadEpoch, self.activeBook?.id == book.id else { return }
                self.isPreparingStream = false
                self.cachedAudioFile = nil
                self.isLoadingChapter = false
                self.isPlaying = false
                self.failPlayback("音频加载失败：\(error.localizedDescription)")
            }
        }
    }

    private func handleAudioEpisodeFinished() {
        guard isAudioStreamMode, wantsPlayback, previewToken == nil else { return }
        listeningRecorder.suspend(at: environment.now())
        if sleepTimerMode == .endOfChapter {
            stop()
            return
        }
        if canGoNextChapter {
            loadAndPlayAudioChapter(at: currentChapterIndex + 1, resumeSeconds: 0)
        } else {
            // 先停掉真实输出再写完成状态；否则界面已结束、声音仍在播。
            // 这里用与手动暂停相同的收口，不 teardown，避免在周期观察者回调里摘掉观察者。
            suspendMainOutput()
            wantsPlayback = false
            audioCurrentTime = audioDuration
            persistAudioProgress(force: true)
            flushListeningSession()
            updateNowPlayingInfo()
        }
    }

    private func persistAudioProgress(force: Bool) {
        guard let book = activeBook else { return }
        let sec = Int(max(0, audioCurrentTime))
        if !force && abs(sec - lastPersistedAudioSecond) < 5 {
            return
        }
        lastPersistedAudioSecond = sec
        book.currentChapterIndex = currentChapterIndex
        book.audioResumeSeconds = sec
        book.lastReadAt = .now
        try? boundModelContext?.save()
    }

    private func teardownAudioStream() {
        listeningRecorder.suspend(at: environment.now())
        isPreparingStream = false
        if let obs = streamTimeObserver, let sp = streamPlayer {
            sp.removeTimeObserver(obs)
        }
        streamTimeObserver = nil
        if let endObs = streamEndObserver {
            NotificationCenter.default.removeObserver(endObs)
        }
        streamEndObserver = nil
        streamStatusObservation?.invalidate()
        streamStatusObservation = nil
        streamPlaybackObservation?.invalidate()
        streamPlaybackObservation = nil
        streamPlayer?.pause()
        streamPlayer?.replaceCurrentItem(with: nil)
        streamPlayer = nil
        cachedAudioFile = nil
        currentChapterBaseOffset = 0
        currentChapterDeclaredSeconds = 0
        currentChapterEndOffset = nil
    }

    private func applyReplaceRules(to raw: String, bookTitle: String, modelContext: ModelContext?) -> String {
        guard let modelContext else { return raw }
        let descriptor = FetchDescriptor<ReplaceRule>(predicate: #Predicate { $0.isEnabled })
        guard let activeRules = try? modelContext.fetch(descriptor), !activeRules.isEmpty else {
            return raw
        }
        return ReplaceRuleEngine.apply(rules: activeRules.map(\.snapshot), to: raw, bookTitle: bookTitle)
    }

    private func activateMainAudioSession(epoch: Int) async -> Bool {
        guard canOutput(epoch: epoch), !Task.isCancelled else { return false }
        audioSessionEpoch &+= 1
        do {
            try await environment.audioSession.activate()
        } catch {
            guard canOutput(epoch: epoch), !Task.isCancelled else { return false }
            failPlayback("音频会话激活失败：\(error.localizedDescription)")
            return false
        }
        guard canOutput(epoch: epoch), !Task.isCancelled else {
            // Activation may ignore task cancellation; release a late successful
            // activation only if no newer main/preview output needs the session.
            releaseAudioSessionIfIdle()
            return false
        }
        return true
    }

    private func releaseAudioSessionIfIdle() {
        guard !wantsPlayback, previewToken == nil else { return }
        audioSessionEpoch &+= 1
        let epoch = audioSessionEpoch
        Task { [weak self] in
            guard let self, self.audioSessionEpoch == epoch,
                  !self.wantsPlayback, self.previewToken == nil else { return }
            await self.environment.audioSession.deactivate()
        }
    }

    // MARK: - Voice Boost, Episode Offline Caching & Timestamped Audio Notes

    private func refreshCachedEpisodeIndices() {
        guard let book = activeBook, book.sourceType == .legadoAudio else { return }
        cachedEpisodeIndices = AudioEpisodeCache.shared.cachedIndices(for: book.id)
        if chapters.indices.contains(currentChapterIndex) {
            isCurrentEpisodeCached = cachedEpisodeIndices.contains(chapters[currentChapterIndex].index)
        }
    }

    private func applyVoiceBoostToActiveStream() {
        guard let item = streamPlayer?.currentItem else { return }
        if !voiceBoostEnabled {
            item.audioMix = nil
            return
        }
        let asset = item.asset
        Task { [weak self, weak item] in
            let mix = await AudioVoiceBoostProcessor.buildAudioMix(for: asset)
            guard let self, self.voiceBoostEnabled, let item, self.streamPlayer?.currentItem === item else { return }
            item.audioMix = mix
        }
    }

    private func scheduleNextEpisodePrefetch(for book: Book, afterIndex index: Int) {
        nextEpisodePrefetchTask?.cancel()
        let nextIdx = index + 1
        guard chapters.indices.contains(nextIdx) else { return }
        let nextChapter = chapters[nextIdx]
        if AudioEpisodeCache.shared.cachedFileURL(bookID: book.id, chapterIndex: nextChapter.index) != nil {
            refreshCachedEpisodeIndices()
            return
        }

        let sourceURL = book.sourceIdentifier
        let query = FetchDescriptor<BookSourceRecord>(predicate: #Predicate { $0.sourceURL == sourceURL })
        guard let source = (try? boundModelContext?.fetch(query).first)?.parsedSource else { return }

        let bookID = book.id
        let descriptor = BookDescriptor(book: book)
        let meta = ChapterMeta(
            index: nextChapter.index,
            title: nextChapter.title,
            url: nextChapter.url,
            byteOffset: nextChapter.byteOffset,
            byteLength: nextChapter.byteLength
        )

        nextEpisodePrefetchTask = Task { [weak self] in
            do {
                let resolved = try await LegadoProvider(source: source).fetchAudioStream(for: descriptor, chapter: meta)
                if Task.isCancelled { return }
                if let savedURL = try await AudioEpisodeCache.shared.downloadEpisode(
                    bookID: bookID,
                    chapterIndex: meta.index,
                    stream: resolved
                ), savedURL.isFileURL {
                    guard self?.activeBook?.id == bookID, !Task.isCancelled else { return }
                    self?.refreshCachedEpisodeIndices()
                }
            } catch {
                // Silent background prefetch failure
            }
        }
    }

    func startBatchCacheEpisodes(limit: Int?) {
        cancelBatchCacheEpisodes()
        guard let book = activeBook, book.sourceType == .legadoAudio, !chapters.isEmpty else { return }

        let sourceURL = book.sourceIdentifier
        let query = FetchDescriptor<BookSourceRecord>(predicate: #Predicate { $0.sourceURL == sourceURL })
        guard let source = (try? boundModelContext?.fetch(query).first)?.parsedSource else {
            statusNotice = "未找到对应的有声书源配置"
            return
        }

        let start = max(0, currentChapterIndex)
        let end = limit.map { min(chapters.count, start + $0) } ?? chapters.count
        let pending: [ChapterMeta] = (start..<end).compactMap { idx in
            let ch = chapters[idx]
            guard AudioEpisodeCache.shared.cachedFileURL(bookID: book.id, chapterIndex: ch.index) == nil else {
                return nil
            }
            return ChapterMeta(index: ch.index, title: ch.title, url: ch.url, byteOffset: ch.byteOffset, byteLength: ch.byteLength)
        }
        guard !pending.isEmpty else {
            statusNotice = "所选剧集均已离线缓存"
            return
        }

        let bookID = book.id
        let descriptor = BookDescriptor(book: book)
        isCachingEpisodes = true
        episodeCacheCompleted = 0
        episodeCacheTotal = pending.count

        batchEpisodeCacheTask = Task { [weak self] in
            guard let self else { return }
            defer { self.isCachingEpisodes = false }
            let provider = LegadoProvider(source: source)
            for meta in pending {
                if Task.isCancelled { break }
                let downloadID = OfflineDownloadManager.shared.beginMirrored(
                    kind: .audioEpisode, bookID: bookID, bookTitle: book.title, title: meta.title
                )
                var downloadedBytes: Int64 = 0
                var failure: String?
                if let stream = try? await provider.fetchAudioStream(for: descriptor, chapter: meta),
                   let saved = try? await AudioEpisodeCache.shared.downloadEpisode(
                       bookID: bookID,
                       chapterIndex: meta.index,
                       stream: stream
                   ), saved.isFileURL {
                    downloadedBytes = (try? saved.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
                    if self.activeBook?.id == bookID { self.refreshCachedEpisodeIndices() }
                } else {
                    failure = "有声剧集下载失败"
                }
                OfflineDownloadManager.shared.finishMirrored(id: downloadID, bytes: downloadedBytes, error: failure)
                self.episodeCacheCompleted += 1
            }
        }
    }

    func cancelBatchCacheEpisodes() {
        batchEpisodeCacheTask?.cancel()
        batchEpisodeCacheTask = nil
        isCachingEpisodes = false
    }

    func addAudioNote(noteText: String) {
        guard let book = activeBook, let modelContext = boundModelContext else { return }
        let trimmed = noteText.trimmingCharacters(in: .whitespacesAndNewlines)
        let stamp = isAudioStreamMode ? formattedAudioCurrentTime : "第 \(currentParagraphIndex + 1) 段"
        let excerpt = trimmed.isEmpty ? "声音标记 · \(stamp)" : trimmed
        let offsetValue = isAudioStreamMode ? Int(max(0, audioCurrentTime)) : currentParagraphIndex
        let bookmark = Bookmark(
            chapterIndex: currentChapterIndex,
            chapterTitle: currentChapterTitle,
            charOffset: offsetValue,
            excerpt: excerpt,
            book: book,
            positionKind: isAudioStreamMode ? .audioSeconds : .ttsParagraph
        )
        modelContext.insert(bookmark)
        try? modelContext.save()
        audioNotesRevision = UUID()
        statusNotice = "已标记声音笔记（\(stamp)）"
    }

    func deleteAudioNote(_ note: Bookmark) {
        guard let modelContext = boundModelContext else { return }
        modelContext.delete(note)
        try? modelContext.save()
        audioNotesRevision = UUID()
    }

    func jumpToAudioNote(_ note: Bookmark) {
        guard let book = activeBook, chapters.indices.contains(note.chapterIndex) else { return }
        if note.positionKind == .textUTF16 || (book.sourceType == .localTXT && note.positionKind == nil) {
            statusNotice = "该标记的位置含义尚未确认为朗读段落，请先在修复目录中确认。"
            return
        }
        if !book.isAudioBook && note.positionKind == .audioSeconds { return }
        if book.isAudioBook && note.positionKind == .ttsParagraph { return }
        if isAudioStreamMode || book.isAudioBook {
            if note.chapterIndex == currentChapterIndex && streamPlayer != nil {
                seekAudio(to: Double(max(0, note.charOffset)))
            } else {
                loadAndPlayAudioChapter(at: note.chapterIndex, resumeSeconds: Double(max(0, note.charOffset)))
            }
        } else {
            if note.chapterIndex == currentChapterIndex {
                jumpToParagraph(note.charOffset)
            } else {
                jumpToChapter(at: note.chapterIndex, paragraphIndex: note.charOffset)
            }
        }
    }

    // MARK: - Listening Stats (ReadingSession)

    private func beginListeningSessionIfNeeded() {
        guard let book = activeBook, isPlaying else { return }
        listeningRecorder.begin(bookID: book.id, bookTitle: book.title, at: environment.now())
    }

    private func flushListeningSession() {
        let now = environment.now()
        let records = listeningRecorder.finish(at: now, minimumSeconds: 15)
        guard let modelContext = boundModelContext, !records.isEmpty else { return }
        for record in records {
            modelContext.insert(ReadingSession(bookID: record.bookID, bookTitle: record.bookTitle,
                dayKey: record.dayKey, durationSeconds: record.durationSeconds,
                recordedAt: now, startedAt: record.startedAt, activityKind: .listening))
        }
        try? modelContext.save()
    }

    // MARK: - Nonisolated Callback Bridges (Swift 6 Safe)
    // ObjC/MediaPlayer/AVFoundation callbacks may execute on background XPC or audio threads;
    // creating closures inside `nonisolated static` helpers prevents Swift 6 from injecting
    // `@MainActor` executor assertions (`_dispatch_assert_queue_fail`) on callback entry.

    private nonisolated static func observeStreamPlayback(on stream: AVPlayer, player: TTSPlayer) -> NSKeyValueObservation {
        let streamID = ObjectIdentifier(stream)
        return stream.observe(\.timeControlStatus, options: [.new]) { [weak player] observed, _ in
            let status = observed.timeControlStatus
            Task { @MainActor [weak player] in
                guard let player, let current = player.streamPlayer,
                      ObjectIdentifier(current) == streamID, current.timeControlStatus == status else { return }
                if status == .playing {
                    player.markOutputStarted(epoch: player.playbackEpoch)
                } else {
                    player.isPlaying = false
                    player.listeningRecorder.suspend(at: player.environment.now())
                    player.updateNowPlayingInfo()
                }
            }
        }
    }

    private nonisolated static func observePlayerItemStatus(
        item: AVPlayerItem,
        player: TTSPlayer
    ) -> NSKeyValueObservation {
        item.observe(\.status, options: [.new]) { [weak player] observedItem, _ in
            let status = observedItem.status
            let durationSec = CMTimeGetSeconds(observedItem.duration)
            let errDesc = observedItem.error?.localizedDescription
            let itemID = ObjectIdentifier(observedItem)
            Task { @MainActor [weak player] in
                player?.handleStreamStatusChange(
                    itemID: itemID,
                    status: status,
                    durationSeconds: durationSec,
                    errorDescription: errDesc
                )
            }
        }
    }

    private func handleStreamStatusChange(
        itemID: ObjectIdentifier,
        status: AVPlayerItem.Status,
        durationSeconds: Double,
        errorDescription: String?
    ) {
        guard let currentItem = streamPlayer?.currentItem, ObjectIdentifier(currentItem) == itemID else { return }
        switch status {
        case .readyToPlay:
            if currentChapterEndOffset == nil, durationSeconds.isFinite, durationSeconds > 0 {
                if currentChapterDeclaredSeconds > 0, durationSeconds > currentChapterDeclaredSeconds + 1 {
                    // byteLength 明显短于整段 asset：这是从 0 开始的分段，而非整文件播放。
                    currentChapterEndOffset = currentChapterBaseOffset + currentChapterDeclaredSeconds
                } else {
                    audioDuration = durationSeconds
                }
            }
            isLoadingChapter = false
            let cacheTag = isCurrentEpisodeCached ? " · 已缓存" : ""
            currentExcerpt = "\(currentChapterTitle) · \(formattedAudioDuration)\(cacheTag)"
            updateNowPlayingInfo()
        case .failed:
            isLoadingChapter = false
            failPlayback("音频播放失败：\(errorDescription ?? "无法解码该音频流")")
        default:
            break
        }
    }

    private nonisolated static func observePlayerItemDidPlayToEnd(
        item: AVPlayerItem,
        player: TTSPlayer
    ) -> NSObjectProtocol {
        let itemID = ObjectIdentifier(item)
        return NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak player] _ in
            Task { @MainActor [weak player] in
                guard let player, let current = player.streamPlayer?.currentItem,
                      ObjectIdentifier(current) == itemID else { return }
                player.handleAudioEpisodeFinished()
            }
        }
    }

    private nonisolated static func observePeriodicTime(
        on avPlayer: AVPlayer,
        player: TTSPlayer
    ) -> Any {
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        let playerID = ObjectIdentifier(avPlayer)
        return avPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak player] time in
            let rawSec = CMTimeGetSeconds(time)
            guard rawSec.isFinite else { return }
            Task { @MainActor [weak player] in
                guard let player, let current = player.streamPlayer, ObjectIdentifier(current) == playerID else { return }
                player.handleStreamTimeTick(rawSeconds: rawSec)
            }
        }
    }

    private func handleStreamTimeTick(rawSeconds rawSec: Double) {
        guard isAudioStreamMode else { return }

        if wantsPlayback, isPlaying, let endSec = currentChapterEndOffset, rawSec >= endSec - 0.15 {
            handleAudioEpisodeFinished()
            return
        }

        let relativeSec = max(0, rawSec - currentChapterBaseOffset)
        audioCurrentTime = relativeSec

        if audioDuration <= 0, let dur = streamPlayer?.currentItem?.duration {
            let dSec = CMTimeGetSeconds(dur)
            if dSec.isFinite && dSec > 0 {
                audioDuration = dSec
            }
        }

        // Skip Outro: advance cleanly before episode end when episode is long enough
        if wantsPlayback, isPlaying, currentBookSkipOutro > 0,
           audioDuration > Double(currentBookSkipIntro + currentBookSkipOutro + 8),
           audioDuration - relativeSec <= Double(currentBookSkipOutro) {
            handleAudioEpisodeFinished()
            return
        }

        persistAudioProgress(force: false)
    }

    // MARK: - Audio Session Interruptions & Headphone Route Protection

    private func installAudioSessionObservers() {
        let (interruption, routeChange) = Self.registerAudioSessionObservers(player: self)
        interruptionObserver = interruption
        routeChangeObserver = routeChange
    }

    private nonisolated static func registerAudioSessionObservers(
        player: TTSPlayer
    ) -> (NSObjectProtocol, NSObjectProtocol) {
        let nc = NotificationCenter.default
        let interruption = nc.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak player] notification in
            guard let info = notification.userInfo,
                  let rawType = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: rawType) else {
                return
            }
            let rawOpts = (info[AVAudioSessionInterruptionOptionKey] as? UInt) ?? 0
            let opts = AVAudioSession.InterruptionOptions(rawValue: rawOpts)
            Task { @MainActor [weak player] in
                player?.handleAudioInterruption(type: type, options: opts)
            }
        }

        let routeChange = nc.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak player] notification in
            guard let info = notification.userInfo,
                  let rawReason = info[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason),
                  reason == .oldDeviceUnavailable else {
                return
            }
            Task { @MainActor [weak player] in
                player?.handleHeadphoneDisconnected()
            }
        }

        return (interruption, routeChange)
    }

    func handleAudioInterruption(
        type: AVAudioSession.InterruptionType,
        options opts: AVAudioSession.InterruptionOptions
    ) {
        switch type {
        case .began:
            guard !interruptionInProgress else { return }
            interruptionInProgress = true
            interruptedPlaybackEpoch = wantsPlayback ? playbackEpoch : nil
            wantsPlayback = false
            suspendMainOutput()
            flushListeningSession()
        case .ended:
            // Every ended notification consumes intent, even when shouldResume is absent.
            let epoch = interruptedPlaybackEpoch
            interruptedPlaybackEpoch = nil
            interruptionInProgress = false
            guard let epoch, epoch == playbackEpoch, opts.contains(.shouldResume), isActive, !isPrivacyLocked else { return }
            wantsPlayback = true
            isPaused = false
            resumeMainPlayback()
        @unknown default:
            break
        }
    }

    private func handleHeadphoneDisconnected() {
        guard wantsPlayback || isPlaying else { return }
        interruptedPlaybackEpoch = nil
        wantsPlayback = false
        suspendMainOutput()
        flushListeningSession()
        statusNotice = "耳机已断开，已自动暂停播放"
    }

    // MARK: - Lock Screen & Dynamic Island Artwork

    private nonisolated static func makeMediaArtwork(image: UIImage) -> MPMediaItemArtwork? {
        guard image.size.width > 0 && image.size.height > 0 else { return nil }
        return MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    private func resolveNowPlayingArtwork() -> MPMediaItemArtwork? {
        guard let book = activeBook else { return nil }
        if cachedArtworkBookID == book.id, let cachedNowPlayingArtwork {
            return cachedNowPlayingArtwork
        }

        var sourceImage: UIImage? = nil
        if let rel = book.coverLocalPath {
            let localURL = LocalFileStorage.booksRootDirectory
                .appendingPathComponent(book.id.uuidString, isDirectory: true)
                .appendingPathComponent(rel)
            sourceImage = UIImage(contentsOfFile: localURL.path)
        }
        if sourceImage == nil, let remote = book.coverRemoteURL, !remote.isEmpty {
            sourceImage = CoverImageCache.shared.memoryImage(for: remote, referer: book.sourceIdentifier)
            if sourceImage == nil, let parsed = CoverImageCache.parseCoverRequest(remote, fallbackReferer: book.sourceIdentifier) {
                let diskURL = CoverImageCache.shared.diskURL(for: parsed.cacheKey)
                if let data = try? Data(contentsOf: diskURL) {
                    sourceImage = UIImage(data: data)
                }
            }
        }
        if sourceImage == nil {
            sourceImage = Self.synthesizeLockScreenCover(title: book.title)
        }

        guard let img = sourceImage, let artwork = Self.makeMediaArtwork(image: img) else { return nil }
        cachedArtworkBookID = book.id
        cachedNowPlayingArtwork = artwork
        return artwork
    }

    private static func synthesizeLockScreenCover(title: String) -> UIImage {
        let size = CGSize(width: 320, height: 320)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            let colors = [
                UIColor(red: 0.22, green: 0.17, blue: 0.13, alpha: 1).cgColor,
                UIColor(red: 0.12, green: 0.09, blue: 0.07, alpha: 1).cgColor
            ] as CFArray
            if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                cg.drawLinearGradient(grad, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            }
            let glyph = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1))
            let text = glyph.isEmpty ? "观" : glyph
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont(name: "Songti SC", size: 120) ?? UIFont.systemFont(ofSize: 112, weight: .bold),
                .foregroundColor: UIColor(red: 0.95, green: 0.91, blue: 0.84, alpha: 0.94)
            ]
            let attrStr = NSAttributedString(string: text, attributes: attrs)
            let textSize = attrStr.size()
            attrStr.draw(at: CGPoint(x: (size.width - textSize.width) * 0.5, y: (size.height - textSize.height) * 0.5))
        }
    }

    private func updateNowPlayingInfo() {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: currentChapterTitle,
            MPMediaItemPropertyAlbumTitle: currentBookTitle,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? rateMultiplier : 0.0
        ]
        if let artwork = resolveNowPlayingArtwork() {
            info[MPMediaItemPropertyArtwork] = artwork
        }
        if isAudioStreamMode {
            if audioDuration > 0 {
                info[MPMediaItemPropertyPlaybackDuration] = audioDuration
                info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = audioCurrentTime
            }
        } else if !paragraphs.isEmpty {
            info[MPMediaItemPropertyPlaybackDuration] = Double(paragraphs.count)
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = Double(currentParagraphIndex)
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info

        if let book = activeBook, isActive {
            let progressValue: Double = {
                if isAudioStreamMode && audioDuration > 0 {
                    return min(max(audioCurrentTime / audioDuration, 0), 1)
                }
                if !paragraphs.isEmpty {
                    return min(max(Double(currentParagraphIndex + 1) / Double(paragraphs.count), 0), 1)
                }
                return book.readingProgress
            }()
            let timerLabel: String = {
                switch sleepTimerMode {
                case .off: return ""
                case .endOfChapter: return "本章停"
                case .countdown(let secs):
                    let m = max(0, secs) / 60
                    let s = max(0, secs) % 60
                    return String(format: "%d:%02d", m, s)
                }
            }()
            AudiobookLiveActivityController.startOrUpdate(
                bookID: book.id.uuidString,
                bookTitle: currentBookTitle.isEmpty ? book.title : currentBookTitle,
                author: book.author,
                chapterTitle: currentChapterTitle,
                isPlaying: isPlaying,
                progress: progressValue,
                sleepTimerLabel: timerLabel
            )
        }
    }

    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.nextTrackCommand.isEnabled = true
        center.previousTrackCommand.isEnabled = true
        center.changePlaybackPositionCommand.isEnabled = isAudioStreamMode
        center.skipForwardCommand.isEnabled = isAudioStreamMode
        center.skipBackwardCommand.isEnabled = isAudioStreamMode
        center.skipForwardCommand.preferredIntervals = [15]
        center.skipBackwardCommand.preferredIntervals = [15]

        center.playCommand.removeTarget(nil)
        center.pauseCommand.removeTarget(nil)
        center.togglePlayPauseCommand.removeTarget(nil)
        center.nextTrackCommand.removeTarget(nil)
        center.previousTrackCommand.removeTarget(nil)
        center.changePlaybackPositionCommand.removeTarget(nil)
        center.skipForwardCommand.removeTarget(nil)
        center.skipBackwardCommand.removeTarget(nil)

        Self.registerRemoteCommandTargets(player: self, center: center)
    }

    private nonisolated static func registerRemoteCommandTargets(
        player: TTSPlayer,
        center: MPRemoteCommandCenter
    ) {
        center.playCommand.addTarget { [weak player] _ in
            Task { @MainActor [weak player] in
                if player?.wantsPlayback == false { player?.togglePlayPause() }
            }
            return .success
        }
        center.pauseCommand.addTarget { [weak player] _ in
            Task { @MainActor [weak player] in
                if player?.wantsPlayback == true { player?.togglePlayPause() }
            }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak player] _ in
            Task { @MainActor [weak player] in player?.togglePlayPause() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak player] _ in
            Task { @MainActor [weak player] in player?.nextChapter() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak player] _ in
            Task { @MainActor [weak player] in player?.previousChapter() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak player] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let targetTime = posEvent.positionTime
            Task { @MainActor [weak player] in
                player?.seekAudio(to: targetTime)
            }
            return .success
        }
        center.skipForwardCommand.addTarget { [weak player] _ in
            Task { @MainActor [weak player] in player?.skipAudio(by: 15) }
            return .success
        }
        center.skipBackwardCommand.addTarget { [weak player] _ in
            Task { @MainActor [weak player] in player?.skipAudio(by: -15) }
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
        center.changePlaybackPositionCommand.removeTarget(nil)
        center.skipForwardCommand.removeTarget(nil)
        center.skipBackwardCommand.removeTarget(nil)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }
}
