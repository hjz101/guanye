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

    private let synthesizer = AVSpeechSynthesizer()
    private var audioPlayer: AVAudioPlayer?
    private var previewAudioPlayer: AVAudioPlayer?
    private var previewSpeechDelegate: PreviewSpeechDelegate?
    private var streamPlayer: AVPlayer?
    private var cachedAudioFile: AudioEpisodeCache.PlaybackFile?
    private var streamTimeObserver: Any?
    private var streamEndObserver: NSObjectProtocol?
    private var streamStatusObservation: NSKeyValueObservation?
    private var currentChapterBaseOffset: Double = 0
    private var currentChapterEndOffset: Double? = nil
    private var lastPersistedAudioSecond: Int = -1
    private var pausedAt: Date? = nil
    private var wasPlayingBeforeInterruption = false
    private var listeningSessionStart: Date? = nil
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
        return activeBook?.sortedBookmarks ?? []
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

    /// Legacy callbacks for standalone usage without a bound SwiftData `Book`.
    var onChapterCompleted: (() -> Void)?
    var onRequestNextChapter: (() -> Void)?
    var onRequestPreviousChapter: (() -> Void)?

    private var sleepTimerTask: Task<Void, Never>?
    private var chapterLoadTask: Task<Void, Never>?
    private var synthesisTask: Task<Void, Never>?
    private var prefetchTask: Task<Void, Never>?
    private var isStoppingIntentionally = false
    private var playbackEpoch: Int = 0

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

    init(engineConfig: TTSEngineConfigStore = TTSEngineConfigStore()) {
        self.engineConfig = engineConfig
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
        synthesizer.delegate = self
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

    /// Synthesizes and plays a short Chinese sample sentence using the currently configured engine.
    func previewActiveEngine(sampleText: String = "你好，这是观页书房的语音试听效果，祝你阅读愉快。") async throws -> String {
        let startTime = Date()
        configureAudioSession()

        let snapshot = engineConfig.snapshot
        if snapshot.activeEngine == .system {
            let utt = AVSpeechUtterance(string: sampleText)
            utt.rate = Float(Self.utteranceRate(forMultiplier: rateMultiplier))
            if !selectedVoiceIdentifier.isEmpty,
               let voice = AVSpeechSynthesisVoice(identifier: selectedVoiceIdentifier) {
                utt.voice = voice
            } else {
                utt.voice = AVSpeechSynthesisVoice(language: "zh-CN")
            }
            let previewDelegate = PreviewSpeechDelegate { [weak self] in
                Task { @MainActor in self?.previewAudioPlayer = nil }
            }
            previewSpeechDelegate = previewDelegate
            isStoppingIntentionally = true
            synthesizer.stopSpeaking(at: .immediate)
            isStoppingIntentionally = false
            synthesizer.delegate = previewDelegate
            synthesizer.speak(utt)
            return "已使用系统离线语音试听（\(selectedSystemVoiceName)）"
        }

        let data = try await TTSRemoteSynthesizer.synthesize(
            text: sampleText,
            rateMultiplier: rateMultiplier,
            config: snapshot
        )
        let elapsed = Date().timeIntervalSince(startTime)

        previewAudioPlayer?.stop()
        let player = try AVAudioPlayer(data: data)
        player.enableRate = true
        player.prepareToPlay()
        player.play()
        previewAudioPlayer = player

        let kb = max(1, data.count / 1024)
        return String(format: "试听成功 · %d KB · %.2fs", kb, elapsed)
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
        chapterLoadTask?.cancel()
        errorMessage = nil
        statusNotice = nil
        isLoadingChapter = false

        self.activeBook = book
        self.chapters = chapters
        self.currentChapterIndex = min(max(0, chapterIndex), max(0, chapters.count - 1))
        self.boundModelContext = modelContext
        self.boundSettings = settings
        self.boundAPIConfig = apiConfigSnapshot

        start(
            bookTitle: book.title,
            chapterTitle: chapterTitle,
            text: text,
            startingAt: paragraphIndex
        )
    }

    func start(bookTitle: String, chapterTitle: String, text: String, startingAt paragraphIndex: Int = 0) {
        flushListeningSession()
        teardownAudioStream()
        isAudioStreamMode = false
        audioCurrentTime = 0
        audioDuration = 0
        isCurrentEpisodeCached = false

        currentBookTitle = bookTitle
        currentChapterTitle = chapterTitle
        errorMessage = nil
        statusNotice = nil
        paragraphs = Self.splitSpeakableChunks(title: chapterTitle, text: text)
        guard !paragraphs.isEmpty else { return }

        configureAudioSession()
        setupRemoteCommands()

        isActive = true
        beginListeningSessionIfNeeded()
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
        flushListeningSession()
        chapterLoadTask?.cancel()
        nextEpisodePrefetchTask?.cancel()
        cancelBatchCacheEpisodes()
        cancelActiveSpeechOutputs()
        teardownAudioStream()

        boundModelContext = modelContext
        boundSettings = settings
        boundAPIConfig = apiConfig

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
        pausedAt = nil

        currentBookSkipIntro = defaults.integer(forKey: Keys.skipIntro(book.id))
        currentBookSkipOutro = defaults.integer(forKey: Keys.skipOutro(book.id))
        cachedEpisodeIndices = AudioEpisodeCache.shared.cachedIndices(for: book.id)
        cachedArtworkBookID = nil
        cachedNowPlayingArtwork = nil
        audioNotesRevision = UUID()

        configureAudioSession()
        setupRemoteCommands()
        beginListeningSessionIfNeeded()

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
                    if Task.isCancelled { return }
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
                    if Task.isCancelled { return }
                    self.isLoadingChapter = false
                    self.errorMessage = "剧集目录加载失败：\(error.localizedDescription)"
                }
            }
            return
        }

        guard !sorted.isEmpty else {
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
        currentChapterIndex = chapterIndex
        currentChapterTitle = chapterTitle
        errorMessage = nil
        paragraphs = Self.splitSpeakableChunks(title: chapterTitle, text: text)
        guard !paragraphs.isEmpty else { return }
        currentParagraphIndex = 0
        if isPlaying {
            speakParagraph(at: 0)
        } else {
            currentExcerpt = paragraphs[0]
            updateNowPlayingInfo()
        }
    }

    // MARK: - Transport Controls

    func togglePlayPause() {
        if isAudioStreamMode {
            if isPlaying {
                streamPlayer?.pause()
                isPlaying = false
                isPaused = true
                pausedAt = .now
                flushListeningSession()
                persistAudioProgress(force: true)
                updateNowPlayingInfo()
            } else if let sp = streamPlayer {
                // Smart Resume: rewind 3 seconds when resuming after >30s pause for natural context continuity
                if let pausedAt, Date().timeIntervalSince(pausedAt) >= 30, audioCurrentTime > 3 {
                    let rewindTarget = max(Double(currentBookSkipIntro), audioCurrentTime - 3)
                    let absoluteTarget = currentChapterBaseOffset + rewindTarget
                    audioCurrentTime = rewindTarget
                    sp.seek(to: CMTime(seconds: absoluteTarget, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
                }
                pausedAt = nil
                restorePlaybackVolume()
                sp.playImmediately(atRate: Float(rateMultiplier))
                isPlaying = true
                isPaused = false
                beginListeningSessionIfNeeded()
                updateNowPlayingInfo()
            } else if isActive && chapters.indices.contains(currentChapterIndex) {
                loadAndPlayAudioChapter(at: currentChapterIndex, resumeSeconds: audioCurrentTime)
            }
            return
        }

        if isPlaying {
            if let ap = audioPlayer, ap.isPlaying {
                ap.pause()
            } else {
                synthesisTask?.cancel()
                synthesizer.pauseSpeaking(at: .word)
            }
            isSynthesizingAudio = false
            isPlaying = false
            isPaused = true
            pausedAt = .now
            flushListeningSession()
            updateNowPlayingInfo()
        } else if isPaused {
            pausedAt = nil
            restorePlaybackVolume()
            if let ap = audioPlayer {
                ap.play()
                isPlaying = true
                isPaused = false
                beginListeningSessionIfNeeded()
                updateNowPlayingInfo()
            } else if synthesizer.isPaused {
                synthesizer.continueSpeaking()
                isPlaying = true
                isPaused = false
                beginListeningSessionIfNeeded()
                updateNowPlayingInfo()
            } else if isActive && !paragraphs.isEmpty {
                beginListeningSessionIfNeeded()
                speakParagraph(at: currentParagraphIndex)
            }
        } else if isActive && !paragraphs.isEmpty {
            beginListeningSessionIfNeeded()
            speakParagraph(at: currentParagraphIndex)
        }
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

    func jumpToChapter(at targetIndex: Int) {
        guard let book = activeBook,
              chapters.indices.contains(targetIndex) else { return }

        if isAudioStreamMode || book.isAudioBook {
            isAudioStreamMode = true
            loadAndPlayAudioChapter(at: targetIndex, resumeSeconds: 0)
            return
        }

        chapterLoadTask?.cancel()
        cancelActiveSpeechOutputs()

        isPlaying = false
        isPaused = false
        isSynthesizingAudio = false
        isLoadingChapter = true
        errorMessage = nil

        let targetChapter = chapters[targetIndex]
        currentChapterIndex = targetIndex
        let displayTitle = boundSettings?.chineseScriptMode.convert(targetChapter.title) ?? targetChapter.title
        currentChapterTitle = displayTitle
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
                    apiConfigSnapshot: apiConfig
                )
                if Task.isCancelled { return }

                let replaced = self.applyReplaceRules(to: rawText, bookTitle: book.title, modelContext: modelContext)
                let finalText = settings?.chineseScriptMode.convert(replaced) ?? replaced

                book.currentChapterIndex = targetIndex
                book.audioResumeSeconds = 0
                book.lastReadAt = .now
                try? modelContext?.save()

                self.isLoadingChapter = false
                self.paragraphs = Self.splitSpeakableChunks(title: displayTitle, text: finalText)
                if self.paragraphs.isEmpty {
                    self.errorMessage = "该章节暂无可朗读的正文内容"
                    return
                }
                self.currentParagraphIndex = 0
                self.onChapterSynced?(book.id, targetIndex)
                if self.isActive && !self.isPaused {
                    self.speakParagraph(at: 0)
                }
            } catch {
                if Task.isCancelled { return }
                self.isLoadingChapter = false
                self.errorMessage = "章节加载失败：\(error.localizedDescription)"
            }
        }
    }

    func stop() {
        flushListeningSession()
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
        previewAudioPlayer?.stop()
        previewAudioPlayer = nil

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
        Self.audioSessionQueue.async {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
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
        playbackEpoch &+= 1
        synthesisTask?.cancel()
        synthesisTask = nil
        prefetchTask?.cancel()
        prefetchTask = nil

        isStoppingIntentionally = true
        synthesizer.stopSpeaking(at: .immediate)
        audioPlayer?.delegate = nil
        audioPlayer?.stop()
        audioPlayer = nil
        isStoppingIntentionally = false
    }

    private func speakParagraph(at index: Int) {
        guard paragraphs.indices.contains(index) else { return }
        cancelActiveSpeechOutputs()

        let epoch = playbackEpoch
        let text = paragraphs[index]
        currentParagraphIndex = index
        currentExcerpt = text
        errorMessage = nil

        let snapshot = engineConfig.snapshot
        if snapshot.activeEngine == .system {
            speakWithSystemVoice(text: text)
            return
        }

        // Check in-memory LRU cache first for instant 0ms playback!
        let key = cacheKey(for: text, rate: rateMultiplier, config: snapshot)
        if let cachedAudio = audioCache[key] {
            playSynthesizedAudio(cachedAudio, at: index, snapshot: snapshot)
            return
        }

        isPlaying = true
        isPaused = false
        isSynthesizingAudio = true
        updateNowPlayingInfo()

        let rate = rateMultiplier
        synthesisTask = Task { [weak self] in
            guard let self else { return }
            do {
                let data = try await TTSRemoteSynthesizer.synthesize(
                    text: text,
                    rateMultiplier: rate,
                    config: snapshot
                )
                guard !Task.isCancelled, self.isActive, self.playbackEpoch == epoch else { return }
                self.storeInAudioCache(key: key, data: data)
                self.isSynthesizingAudio = false
                self.statusNotice = nil
                self.playSynthesizedAudio(data, at: index, snapshot: snapshot)
            } catch {
                guard !Task.isCancelled, self.isActive, self.playbackEpoch == epoch else { return }
                self.isSynthesizingAudio = false
                if snapshot.autoFallbackToSystem {
                    self.statusNotice = "\(snapshot.activeEngine.shortName) 合成失败（\(error.localizedDescription)），已临时回退系统离线语音"
                    self.speakWithSystemVoice(text: text)
                } else {
                    self.isPlaying = false
                    self.isPaused = false
                    self.errorMessage = error.localizedDescription
                    self.updateNowPlayingInfo()
                }
            }
        }
    }

    private func speakWithSystemVoice(text: String) {
        // A preview may have temporarily replaced the delegate; main playback always owns it.
        previewSpeechDelegate = nil
        synthesizer.delegate = self
        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = Float(Self.utteranceRate(forMultiplier: rateMultiplier))
        utterance.pitchMultiplier = 1.0
        utterance.postUtteranceDelay = 0.12

        if !selectedVoiceIdentifier.isEmpty,
           let voice = AVSpeechSynthesisVoice(identifier: selectedVoiceIdentifier) {
            utterance.voice = voice
        } else {
            utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        }

        isPlaying = true
        isPaused = false
        isSynthesizingAudio = false
        updateNowPlayingInfo()
        synthesizer.speak(utterance)
    }

    private func playSynthesizedAudio(_ data: Data, at index: Int, snapshot: TTSEngineConfigSnapshot) {
        do {
            let player = try AVAudioPlayer(data: data)
            player.delegate = self
            player.enableRate = true
            // For custom HTTP APIs that don't embed `{{speakSpeed}}` in URL/body, apply client-side rate cleanly
            if snapshot.activeEngine == .customHTTP {
                let usesSpeedPlaceholder = snapshot.customHTTP.urlTemplate.contains("Speed")
                    || snapshot.customHTTP.urlTemplate.contains("ratePercent")
                    || snapshot.customHTTP.bodyTemplate.contains("Speed")
                    || snapshot.customHTTP.bodyTemplate.contains("ratePercent")
                if !usesSpeedPlaceholder {
                    player.rate = Float(min(max(rateMultiplier, 0.5), 2.0))
                }
            }
            player.prepareToPlay()
            player.play()
            audioPlayer = player
            isPlaying = true
            isPaused = false
            isSynthesizingAudio = false
            updateNowPlayingInfo()

            // Quietly prefetch next paragraph for 0ms gapless transition!
            scheduleNextParagraphPrefetch(after: index, snapshot: snapshot)
        } catch {
            if snapshot.autoFallbackToSystem {
                statusNotice = "音频解码失败，已临时回退系统离线语音"
                speakWithSystemVoice(text: paragraphs[index])
            } else {
                isPlaying = false
                isPaused = false
                errorMessage = "音频解码失败：\(error.localizedDescription)"
            }
        }
    }

    private func scheduleNextParagraphPrefetch(after index: Int, snapshot: TTSEngineConfigSnapshot) {
        let nextIdx = index + 1
        guard snapshot.activeEngine != .system,
              paragraphs.indices.contains(nextIdx) else { return }

        let nextText = paragraphs[nextIdx]
        let rate = rateMultiplier
        let key = cacheKey(for: nextText, rate: rate, config: snapshot)
        guard audioCache[key] == nil else { return }

        let epoch = playbackEpoch
        prefetchTask?.cancel()
        prefetchTask = Task { [weak self] in
            guard let self else { return }
            if let data = try? await TTSRemoteSynthesizer.synthesize(
                text: nextText,
                rateMultiplier: rate,
                config: snapshot
            ), !Task.isCancelled, self.playbackEpoch == epoch {
                self.storeInAudioCache(key: key, data: data)
            }
        }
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

    private func handleCurrentParagraphFinished() {
        guard isActive, !isStoppingIntentionally else { return }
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
                    isPlaying = false
                    isPaused = false
                    updateNowPlayingInfo()
                }
            } else {
                isPlaying = false
                onChapterCompleted?()
            }
        }
    }

    // MARK: - Chapter Content Resolution

    private func resolveChapterPlainText(
        book: Book,
        chapter: Chapter,
        modelContext: ModelContext?,
        apiConfigSnapshot: CustomAPISettingsSnapshot
    ) async throws -> String {
        if let cached = chapter.cachedContent, !cached.isEmpty {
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

        switch book.sourceType {
        case .localTXT:
            return try await LocalTXTProvider().fetchContent(for: descriptor, chapter: meta)
        case .localEPUB:
            return try await LocalEPUBProvider().fetchContent(for: descriptor, chapter: meta)
        case .localAudio:
            throw BookProviderError.parseError("本地音频文件请直接通过有声播放器收听")
        case .customAPI:
            let content = try await CustomAPIProvider(config: apiConfigSnapshot).fetchContent(for: descriptor, chapter: meta)
            chapter.cachedContent = content
            try? modelContext?.save()
            return content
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
            chapter.cachedContent = parsed.plainText
            try? modelContext?.save()
            return parsed.plainText
        }
    }

    // MARK: - AVPlayer Real Audio Stream Pipeline

    private func loadAndPlayAudioChapter(
        at targetIndex: Int,
        resumeSeconds: Double,
        preResolvedStream: LegadoProvider.ResolvedAudioStream? = nil
    ) {
        guard let book = activeBook, chapters.indices.contains(targetIndex) else { return }

        chapterLoadTask?.cancel()
        teardownAudioStream()
        cancelActiveSpeechOutputs()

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
        isPaused = false
        errorMessage = nil
        audioCurrentTime = max(0, effectiveStartSec)
        audioDuration = chapter.byteLength > 0 ? Double(chapter.byteLength) : 0
        currentChapterBaseOffset = book.sourceType == .localAudio ? Double(max(0, chapter.byteOffset)) : 0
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
                        if Task.isCancelled { return }
                        asset = AVURLAsset(
                            url: resolved.url,
                            options: ["AVURLAssetHTTPHeaderFieldsKey": resolved.headers]
                        )
                    }

                default:
                    throw BookProviderError.notConfigured("当前书籍不是有声书")
                }

                if Task.isCancelled { return }

                let item = AVPlayerItem(asset: asset)
                item.audioTimePitchAlgorithm = .timeDomain
                if self.voiceBoostEnabled {
                    item.audioMix = await AudioVoiceBoostProcessor.buildAudioMix(for: asset)
                }
                if Task.isCancelled { return }

                let sp = AVPlayer(playerItem: item)
                sp.automaticallyWaitsToMinimizeStalling = true
                self.streamPlayer = sp

                self.streamStatusObservation = Self.observePlayerItemStatus(item: item, player: self)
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

                sp.playImmediately(atRate: Float(self.rateMultiplier))
                self.isPlaying = true
                self.isPaused = false
                self.beginListeningSessionIfNeeded()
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
                if Task.isCancelled { return }
                self.cachedAudioFile = nil
                self.isLoadingChapter = false
                self.isPlaying = false
                self.errorMessage = "音频加载失败：\(error.localizedDescription)"
            }
        }
    }

    private func handleAudioEpisodeFinished() {
        guard isAudioStreamMode else { return }
        if sleepTimerMode == .endOfChapter {
            stop()
            return
        }
        if canGoNextChapter {
            loadAndPlayAudioChapter(at: currentChapterIndex + 1, resumeSeconds: 0)
        } else {
            isPlaying = false
            isPaused = true
            audioCurrentTime = audioDuration
            persistAudioProgress(force: true)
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
        streamPlayer?.pause()
        streamPlayer?.replaceCurrentItem(with: nil)
        streamPlayer = nil
        cachedAudioFile = nil
        currentChapterBaseOffset = 0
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

    private static let audioSessionQueue = DispatchQueue(label: "com.novelreader.tts.audiosession", qos: .userInitiated)

    private func configureAudioSession() {
        Self.audioSessionQueue.async {
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playback, mode: .spokenAudio, options: [.allowBluetoothA2DP])
            do {
                try session.setActive(true)
            } catch {
                Task { @MainActor [weak self] in
                    self?.errorMessage = "音频会话激活失败：\(error.localizedDescription)"
                }
            }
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
                if let stream = try? await provider.fetchAudioStream(for: descriptor, chapter: meta),
                   let saved = try? await AudioEpisodeCache.shared.downloadEpisode(
                       bookID: bookID,
                       chapterIndex: meta.index,
                       stream: stream
                   ), saved.isFileURL {
                    if self.activeBook?.id == bookID { self.refreshCachedEpisodeIndices() }
                }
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
            book: book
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
        if isAudioStreamMode || book.isAudioBook {
            if note.chapterIndex == currentChapterIndex && streamPlayer != nil {
                seekAudio(to: Double(max(0, note.charOffset)))
                if !isPlaying { togglePlayPause() }
            } else {
                loadAndPlayAudioChapter(at: note.chapterIndex, resumeSeconds: Double(max(0, note.charOffset)))
            }
        } else {
            if note.chapterIndex == currentChapterIndex {
                jumpToParagraph(note.charOffset)
            } else {
                jumpToChapter(at: note.chapterIndex)
            }
        }
    }

    // MARK: - Listening Stats (ReadingSession)

    private func beginListeningSessionIfNeeded() {
        if listeningSessionStart == nil {
            listeningSessionStart = .now
        }
    }

    private func flushListeningSession() {
        guard let start = listeningSessionStart else { return }
        listeningSessionStart = nil
        let elapsed = Int(Date().timeIntervalSince(start))
        guard elapsed >= 15, let book = activeBook, let modelContext = boundModelContext else { return }
        let clamped = min(elapsed, 6 * 3600)
        let session = ReadingSession(
            bookID: book.id, bookTitle: book.title, durationSeconds: clamped, startedAt: start
        )
        modelContext.insert(session)
        try? modelContext.save()
    }

    // MARK: - Nonisolated Callback Bridges (Swift 6 Safe)
    // ObjC/MediaPlayer/AVFoundation callbacks may execute on background XPC or audio threads;
    // creating closures inside `nonisolated static` helpers prevents Swift 6 from injecting
    // `@MainActor` executor assertions (`_dispatch_assert_queue_fail`) on callback entry.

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
                audioDuration = durationSeconds
            }
            isLoadingChapter = false
            let cacheTag = isCurrentEpisodeCached ? " · 已缓存" : ""
            currentExcerpt = "\(currentChapterTitle) · \(formattedAudioDuration)\(cacheTag)"
            updateNowPlayingInfo()
        case .failed:
            isLoadingChapter = false
            isPlaying = false
            errorMessage = "音频播放失败：\(errorDescription ?? "无法解码该音频流")"
        default:
            break
        }
    }

    private nonisolated static func observePlayerItemDidPlayToEnd(
        item: AVPlayerItem,
        player: TTSPlayer
    ) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak player] _ in
            Task { @MainActor [weak player] in
                player?.handleAudioEpisodeFinished()
            }
        }
    }

    private nonisolated static func observePeriodicTime(
        on avPlayer: AVPlayer,
        player: TTSPlayer
    ) -> Any {
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        return avPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak player] time in
            let rawSec = CMTimeGetSeconds(time)
            guard rawSec.isFinite else { return }
            Task { @MainActor [weak player] in
                player?.handleStreamTimeTick(rawSeconds: rawSec)
            }
        }
    }

    private func handleStreamTimeTick(rawSeconds rawSec: Double) {
        guard isAudioStreamMode else { return }

        if let endSec = currentChapterEndOffset, rawSec >= endSec - 0.15 {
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
        if currentBookSkipOutro > 0,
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

    private func handleAudioInterruption(
        type: AVAudioSession.InterruptionType,
        options opts: AVAudioSession.InterruptionOptions
    ) {
        switch type {
        case .began:
            wasPlayingBeforeInterruption = isPlaying
            if isPlaying {
                togglePlayPause()
            }
        case .ended:
            if wasPlayingBeforeInterruption && opts.contains(.shouldResume) && isActive && !isPlaying {
                wasPlayingBeforeInterruption = false
                configureAudioSession()
                Self.audioSessionQueue.async { [weak self] in
                    Task { @MainActor in
                        guard let self, self.isActive, !self.isPlaying else { return }
                        self.togglePlayPause()
                    }
                }
            }
        @unknown default:
            break
        }
    }

    private func handleHeadphoneDisconnected() {
        guard isPlaying else { return }
        // Headphones/Bluetooth disconnected -> immediately pause to prevent speaker blast
        togglePlayPause()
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
                if player?.isPlaying == false { player?.togglePlayPause() }
            }
            return .success
        }
        center.pauseCommand.addTarget { [weak player] _ in
            Task { @MainActor [weak player] in
                if player?.isPlaying == true { player?.togglePlayPause() }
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

private final class PreviewSpeechDelegate: NSObject, AVSpeechSynthesizerDelegate {
    let onFinish: () -> Void
    init(onFinish: @escaping () -> Void) { self.onFinish = onFinish }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        onFinish()
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        onFinish()
    }
}

extension TTSPlayer: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.handleCurrentParagraphFinished()
        }
    }
}

extension TTSPlayer: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            guard self.audioPlayer === player else { return }
            self.handleCurrentParagraphFinished()
        }
    }
}
