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
    case chaptersRemaining(Int) // stop after N chapters/episodes finish
}

struct TTSSeekUndoAnchor: Equatable, Sendable {
    let chapterIndex: Int
    let seconds: Double
    let paragraphIndex: Int
    let isAudioStream: Bool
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
    nonisolated static let externalAudioWillPlayNotification = Notification.Name("NovelReader.ExternalAudioWillPlay")
    @ObservationIgnored nonisolated(unsafe) private var externalAudioObserver: NSObjectProtocol?

    enum Keys {
        static let rateMultiplier = "tts.rateMultiplier"
        static let legacyRate = "tts.speechRate"
        static let voiceID = "tts.voiceIdentifier"
        static let voiceBoost = "audio.voiceBoostEnabled"
        static let tonePreset = "audio.tonePreset"
        static let skipStepSeconds = "audio.skipStepSeconds"
        static let perBookRateEnabled = "tts.perBookRateEnabled"
        static let skipAuthorNotes = "tts.skipAuthorNotes.v1"
        static let prefetchLookaheadCount = "tts.prefetchLookaheadCount"
        static let offlinePreloadChapterCount = "tts.offlinePreloadChapterCount"
        static func bookRate(_ bookID: UUID) -> String { "tts.bookRate.\(bookID.uuidString)" }
        static func skipIntro(_ bookID: UUID) -> String { "audio.skipIntro.\(bookID.uuidString)" }
        static func skipOutro(_ bookID: UUID) -> String { "audio.skipOutro.\(bookID.uuidString)" }
    }

    let engineConfig: TTSEngineConfigStore

    let environment: TTSPlaybackEnvironment
    var synthesizer: any TTSSpeechOutput { environment.speech }
    @ObservationIgnored var audioPlayer: (any TTSAudioClip)?
    @ObservationIgnored var previewAudioPlayer: (any TTSAudioClip)?
    @ObservationIgnored var previewToken: UUID?
    @ObservationIgnored var previewContinuation: CheckedContinuation<Void, any Error>?
    @ObservationIgnored var resumeTask: Task<Void, Never>?
    @ObservationIgnored var audioSessionEpoch: Int = 0
    @ObservationIgnored var streamPlayer: AVPlayer?
    @ObservationIgnored var cachedAudioFile: AudioEpisodeCache.PlaybackFile?
    @ObservationIgnored var streamTimeObserver: Any?
    @ObservationIgnored var streamEndObserver: NSObjectProtocol?
    @ObservationIgnored var streamStatusObservation: NSKeyValueObservation?
    @ObservationIgnored var streamPlaybackObservation: NSKeyValueObservation?
    @ObservationIgnored var isPreparingStream = false
    @ObservationIgnored var currentChapterBaseOffset: Double = 0
    /// 分段声明的本段时长（本地音频 `byteLength`，单位秒）；整文件播放为 0。
    @ObservationIgnored var currentChapterDeclaredSeconds: Double = 0
    @ObservationIgnored var currentChapterEndOffset: Double? = nil
    @ObservationIgnored var lastPersistedAudioSecond: Int = -1
    @ObservationIgnored var pausedAt: Date? = nil
    @ObservationIgnored var interruptedPlaybackEpoch: Int?
    @ObservationIgnored var interruptionInProgress = false
    @ObservationIgnored var listeningRecorder = ReadingIntervalRecorder()
    @ObservationIgnored var previewAutoAdd = PreviewAutoAddTimer()
    @ObservationIgnored var cachedArtworkBookID: UUID? = nil
    @ObservationIgnored var cachedNowPlayingArtwork: MPMediaItemArtwork? = nil
    @ObservationIgnored var nextEpisodePrefetchTask: Task<Void, Never>? = nil
    @ObservationIgnored var batchEpisodeCacheTask: Task<Void, Never>? = nil
    @ObservationIgnored nonisolated(unsafe) var interruptionObserver: NSObjectProtocol?
    @ObservationIgnored nonisolated(unsafe) var routeChangeObserver: NSObjectProtocol?
    @ObservationIgnored nonisolated(unsafe) private var episodeCacheObserver: NSObjectProtocol?
    @ObservationIgnored nonisolated(unsafe) private var memoryWarningObserver: NSObjectProtocol?
    let defaults: UserDefaults

    // MARK: - Playback State

    var isActive: Bool = false {
        didSet { syncAmbientPlaybackState() }
    }
    var isPlaying: Bool = false {
        didSet { syncAmbientPlaybackState() }
    }
    var isPaused: Bool = false {
        didSet { syncAmbientPlaybackState() }
    }
    /// User intent survives loading, synthesis, seek and temporary preview suspension.
    var wantsPlayback: Bool = false {
        didSet { syncAmbientPlaybackState() }
    }

    private func syncAmbientPlaybackState() {
        // Mirror both overall TTS session ownership (survives pause) and active playback state.
        AmbientSoundPlayer.shared.setTTSSessionActive(isActive)
        AmbientSoundPlayer.shared.setTTSPlaybackActive(isActive && wantsPlayback && !isPaused)
    }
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

    /// Per-book intro/outro skip seconds (`0...180`).
    var currentBookSkipIntro: Int = 0 {
        didSet {
            let clamped = min(max(0, currentBookSkipIntro), AudioSmartSpeedAnalyzer.maxSkipSeconds)
            if clamped != currentBookSkipIntro { currentBookSkipIntro = clamped; return }
            if let id = activeBook?.id {
                defaults.set(clamped, forKey: Keys.skipIntro(id))
            }
        }
    }

    var currentBookSkipOutro: Int = 0 {
        didSet {
            let clamped = min(max(0, currentBookSkipOutro), AudioSmartSpeedAnalyzer.maxSkipSeconds)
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
            let desiredPreset: AudioTonePreset = voiceBoostEnabled ? .voiceBoost : (audioTonePreset == .voiceBoost ? .standard : audioTonePreset)
            if audioTonePreset != desiredPreset {
                audioTonePreset = desiredPreset
                return
            }
            applyVoiceBoostToActiveStream()
        }
    }

    var audioTonePreset: AudioTonePreset {
        didSet {
            defaults.set(audioTonePreset.rawValue, forKey: Keys.tonePreset)
            let boostFlag = (audioTonePreset == .voiceBoost)
            if voiceBoostEnabled != boostFlag {
                voiceBoostEnabled = boostFlag
            }
            applyVoiceBoostToActiveStream()
        }
    }

    /// Quick skip forward/backward step in seconds (`10`, `15`, or `30`).
    var audioSkipStepSeconds: Int {
        didSet {
            let valid = [10, 15, 30].contains(audioSkipStepSeconds) ? audioSkipStepSeconds : 15
            if valid != audioSkipStepSeconds { audioSkipStepSeconds = valid; return }
            defaults.set(valid, forKey: Keys.skipStepSeconds)
        }
    }

    /// Remembers playback speed separately per book when enabled.
    var perBookRateEnabled: Bool {
        didSet { defaults.set(perBookRateEnabled, forKey: Keys.perBookRateEnabled) }
    }

    /// Skips web-novel author PS / vote-begging / promo lines during TTS playback & `.m4b` export
    /// without altering the visible prose in `ReaderView`.
    var skipAuthorNotesEnabled: Bool {
        didSet { defaults.set(skipAuthorNotesEnabled, forKey: Keys.skipAuthorNotes) }
    }

    /// Most recent position before a scrub/chapter jump so accidental drags can be undone in 1 tap.
    var lastSeekAnchor: TTSSeekUndoAnchor? = nil

    /// Offline episode caching progress & cached chapter index set for the active online audiobook.
    var isCachingEpisodes: Bool = false
    var episodeCacheCompleted: Int = 0
    var episodeCacheTotal: Int = 0
    var cachedEpisodeIndices: Set<Int> = []

    /// Incremented whenever timestamped audio notes are added/deleted so SwiftUI lists refresh immediately.
    var audioNotesRevision: UUID = UUID()

    /// Most recently played synthesized TTS audio segment (used for 1-tap Audio Excerpt capture).
    @ObservationIgnored var lastSynthesizedAudioData: Data? = nil
    @ObservationIgnored var lastSynthesizedAudioText: String = ""
    @ObservationIgnored var lastSynthesizedVoiceLabel: String = ""

    /// Captures the currently speaking paragraph + synthesized audio segment into a `LocalReaderNote`
    /// with an attached playable clip in `AudioExcerptClipStore`.
    @discardableResult
    func captureAudioExcerpt(into modelContext: ModelContext) -> (note: LocalReaderNote, hasAudioClip: Bool)? {
        guard let book = activeBook else { return nil }
        let paraIdx = max(0, currentParagraphIndex)
        let excerpt: String = {
            if paragraphs.indices.contains(paraIdx) {
                let p = paragraphs[paraIdx].trimmingCharacters(in: .whitespacesAndNewlines)
                if !p.isEmpty { return p }
            }
            return lastSynthesizedAudioText.trimmingCharacters(in: .whitespacesAndNewlines)
        }()
        guard !excerpt.isEmpty else { return nil }

        let voiceLabel = lastSynthesizedVoiceLabel.isEmpty ? selectedVoiceDisplayName : lastSynthesizedVoiceLabel
        let hasAudioData = (lastSynthesizedAudioData?.isEmpty == false)
        let note = LocalReaderNote(
            bookID: book.id,
            chapterIndex: currentChapterIndex,
            paragraphIndex: paraIdx,
            paragraphExcerpt: excerpt,
            content: hasAudioData ? "🎙️ 有声摘录 · \(voiceLabel)" : "🎙️ 听书摘录",
            highlightColorHex: "#C95B4A",
            bookTitle: book.title,
            chapterTitle: currentChapterTitle
        )
        modelContext.insert(note)
        try? modelContext.save()

        var savedClip = false
        if let audioData = lastSynthesizedAudioData, !audioData.isEmpty {
            if (try? AudioExcerptClipStore.shared.saveClip(data: audioData, for: note.id, voiceLabel: voiceLabel)) != nil {
                savedClip = true
            }
        }
        statusNotice = savedClip
            ? "已保存有声摘录（原声 + 原文），可在「手帐 → 摘录」直接回放"
            : "已保存听书文字摘录（切换 Edge / OpenAI / 自定义 TTS 引擎时可同时保存原声）"
        return (note, savedClip)
    }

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
    @ObservationIgnored var currentRawChapterText: String = ""
    @ObservationIgnored var shadowingPauseTask: Task<Void, Never>?
    @ObservationIgnored var lastSmartSpeedRampUptime: TimeInterval = 0
    @ObservationIgnored var audioSubtitleTimings: [Double] = []
    @ObservationIgnored var subtitleLoadTask: Task<Void, Never>?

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
            if perBookRateEnabled, let id = activeBook?.id {
                defaults.set(clamped, forKey: Keys.bookRate(id))
            }
            applyRateMultiplierChange(clamped)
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

    @ObservationIgnored var sleepTimerTask: Task<Void, Never>?
    @ObservationIgnored var chapterLoadTask: Task<Void, Never>?
    @ObservationIgnored var synthesisTask: Task<Void, Never>?
    @ObservationIgnored var inFlightPrefetches: [String: Task<Data, any Error>] = [:]
    @ObservationIgnored var activeSynthesisKey: String? = nil
    /// Pre-decoded next `TTSAudioClip` (prepared while current clip plays) for near-0ms gapless handoff.
    @ObservationIgnored var preparedNextClipKey: String? = nil
    @ObservationIgnored var preparedNextClip: (any TTSAudioClip)? = nil
    /// Low-priority background chapter warm-up task writing upcoming multi-character segments to disk cache.
    @ObservationIgnored var chapterWarmupTask: Task<Void, Never>? = nil
    @ObservationIgnored var playbackEpoch: Int = 0
    @ObservationIgnored var chapterLoadEpoch: Int = 0

    /// Ordered pieces of the current paragraph. Single-voice playback is one `.narration` piece, so
    /// the pipeline has exactly one shape and progress stays anchored to `currentParagraphIndex`.
    @ObservationIgnored var currentSegments: [TTSDialogueSegment] = []
    @ObservationIgnored var currentSegmentIndex: Int = 0
    /// Synthesis speed baked into the currently playing `audioPlayer` clip (1.0 if server didn't scale speed).
    @ObservationIgnored var activeClipSynthesizedRate: Double = 1.0
    /// Set when the user changes `rateMultiplier` while paused on `AVSpeechSynthesizer` so resume speaks at the new rate.
    @ObservationIgnored var needsRestartForRateOnResume: Bool = false

    // Lightweight in-memory LRU cache for recently synthesized remote audio chunks
    @ObservationIgnored var audioCache: [String: Data] = [:]
    @ObservationIgnored var audioCacheOrder: [String] = []
    var maxCachedClips: Int { max(24, prefetchLookaheadCount * 3) }
    /// User-configurable rolling segment lookahead count (2 / 4 / 6 / 8 / 12 segments).
    var prefetchLookaheadCount: Int {
        didSet {
            let clamped = min(max(prefetchLookaheadCount, 1), 12)
            if clamped != prefetchLookaheadCount { prefetchLookaheadCount = clamped; return }
            defaults.set(clamped, forKey: Keys.prefetchLookaheadCount)
            if isActive && wantsPlayback && !isAudioStreamMode {
                scheduleUpcomingPrefetches()
            }
        }
    }
    /// User-configurable chapter count for multi-chapter offline TTS pre-synthesis (1 / 3 / 5 / 10 chapters).
    var offlinePreloadChapterCount: Int {
        didSet {
            let clamped = min(max(offlinePreloadChapterCount, 1), 10)
            if clamped != offlinePreloadChapterCount { offlinePreloadChapterCount = clamped; return }
            defaults.set(clamped, forKey: Keys.offlinePreloadChapterCount)
        }
    }
    var effectiveMaxConcurrentPrefetches: Int {
        TTSMultiCharacterCastStore.shared.isEnabled ? 3 : 2
    }

    weak var boundModelContext: ModelContext?
    weak var boundSettings: ReaderSettingsStore?
    var boundAPIConfig: CustomAPISettingsSnapshot?

    // MARK: - Derived UI Helpers

    private static let cachedSystemVoices: [TTSVoiceOption] = {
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
    }()

    var availableVoices: [TTSVoiceOption] {
        Self.cachedSystemVoices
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
        let rounded = (rateMultiplier * 20).rounded() / 20
        return abs(rounded * 10 - (rounded * 10).rounded()) < 0.01
            ? String(format: "%.1fx", rounded)
            : String(format: "%.2fx", rounded)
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
        case .chaptersRemaining(let count):
            return count <= 1 ? "播完本章" : "剩 \(count) 章"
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
        let savedBoost = UserDefaults.standard.bool(forKey: Keys.voiceBoost)
        let savedPreset = AudioTonePreset(rawValue: UserDefaults.standard.string(forKey: Keys.tonePreset) ?? "")
            ?? (savedBoost ? .voiceBoost : .standard)
        self.audioTonePreset = savedPreset
        self.voiceBoostEnabled = savedPreset == .voiceBoost
        let savedStep = UserDefaults.standard.integer(forKey: Keys.skipStepSeconds)
        self.audioSkipStepSeconds = [10, 15, 30].contains(savedStep) ? savedStep : 15
        self.perBookRateEnabled = UserDefaults.standard.object(forKey: Keys.perBookRateEnabled) as? Bool ?? true
        self.skipAuthorNotesEnabled = UserDefaults.standard.bool(forKey: Keys.skipAuthorNotes)
        let savedLookahead = UserDefaults.standard.object(forKey: Keys.prefetchLookaheadCount) as? Int ?? 4
        self.prefetchLookaheadCount = min(max(savedLookahead, 1), 12)
        let savedOfflineChapters = UserDefaults.standard.object(forKey: Keys.offlinePreloadChapterCount) as? Int ?? 3
        self.offlinePreloadChapterCount = min(max(savedOfflineChapters, 1), 10)
        super.init()
        engineConfig.onDualVoiceChange = { [weak self] in self?.applyDualVoiceChange() }
        installAudioSessionObservers()
        episodeCacheObserver = NotificationCenter.default.addObserver(forName: AudioEpisodeCache.didChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.refreshCachedEpisodeIndices() }
        }
        memoryWarningObserver = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.audioCache.removeAll()
                self.audioCacheOrder.removeAll()
                self.preparedNextClipKey = nil
                self.preparedNextClip = nil
            }
        }
        externalAudioObserver = NotificationCenter.default.addObserver(forName: Self.externalAudioWillPlayNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isActive, self.isPlaying else { return }
                self.togglePlayPause()
            }
        }
    }

    deinit {
        if let obs = externalAudioObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        if let obs = memoryWarningObserver {
            NotificationCenter.default.removeObserver(obs)
        }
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
        cancelAllPrefetches()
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
        cancelAllPrefetches()
        audioCache.removeAll()
        audioCacheOrder.removeAll()
        statusNotice = nil
        errorMessage = nil
        if isPlaying {
            restartCurrentParagraph()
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
        self.lastSeekAnchor = nil
        applyPerBookRateIfAvailable(for: book.id)
        TTSMultiCharacterCastStore.shared.syncIfEnabled(
            bookID: book.id,
            modelContext: modelContext,
            engineConfig: engineConfig
        )
        let sceneAuto = SceneAutomationStore.shared
        if sceneAuto.isEnabled,
           sceneAuto.currentPeriod() == .night,
           sceneAuto.nightSleepTimerMinutes > 0,
           sleepTimerMode == .off {
            setSleepTimer(minutes: sceneAuto.nightSleepTimerMinutes)
        }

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
        currentRawChapterText = text
        TTSShadowingStore.shared.resetRuntimeState()
        paragraphs = Self.splitSpeakableChunks(title: chapterTitle, text: text)
        guard !paragraphs.isEmpty else { releaseAudioSessionIfIdle(); return }

        setupRemoteCommands()

        isActive = true
        wantsPlayback = true
        isPaused = false
        currentParagraphIndex = min(max(0, paragraphIndex), paragraphs.count - 1)
        speakParagraph(at: currentParagraphIndex)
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
        if isAudioStreamMode {
            persistAudioProgress(force: true)
        } else {
            persistProseProgressIfNeeded()
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        AudiobookLiveActivityController.endAll()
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
            if isAudioStreamMode {
                persistAudioProgress(force: true)
            } else {
                persistProseProgressIfNeeded()
            }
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
                let sleepRewind = Double(TTSSleepFadeStore.shared.consumePendingSmartRewind(for: self.activeBook?.id))
                if sleepRewind > 0, self.audioCurrentTime > 3 {
                    let rewind = max(Double(self.currentBookSkipIntro), self.audioCurrentTime - sleepRewind)
                    self.audioCurrentTime = rewind
                    self.statusNotice = "防睡过头已自动回退 \(Int(sleepRewind)) 秒"
                    await stream.seek(to: CMTime(seconds: self.currentChapterBaseOffset + rewind, preferredTimescale: 600),
                                      toleranceBefore: .zero, toleranceAfter: .zero)
                    guard self.canOutput(epoch: epoch), !Task.isCancelled else { return }
                } else if let pausedAt = self.pausedAt, self.environment.now().timeIntervalSince(pausedAt) >= 30, self.audioCurrentTime > 3 {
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
                clip.rate = Float(min(max(self.rateMultiplier / max(0.25, self.activeClipSynthesizedRate), 0.5), 2.0))
                if clip.play() {
                    self.markOutputStarted(epoch: epoch)
                    self.scheduleUpcomingPrefetches()
                }
                else { self.failPlayback("音频无法开始播放") }
            } else if self.needsRestartForRateOnResume {
                self.needsRestartForRateOnResume = false
                self.speakCurrentSegment()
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
        AppDiagnosticLog.shared.error(.audio, message)
        wantsPlayback = false
        suspendMainOutput()
        isLoadingChapter = false
        flushListeningSession()
        errorMessage = message
        releaseAudioSessionIfIdle()
    }

    /// Retries the current chapter/episode after an error, restoring playback intent and resume position.
    func retryCurrentChapter() {
        guard !isPrivacyLocked, let book = activeBook else { return }
        wantsPlayback = true
        isPaused = false
        errorMessage = nil

        if isAudioStreamMode || book.isAudioBook {
            isAudioStreamMode = true
            if chapters.isEmpty,
               let ctx = boundModelContext,
               let settings = boundSettings,
               let api = boundAPIConfig {
                startAudioBook(
                    book: book,
                    chapterIndex: currentChapterIndex,
                    resumeSeconds: max(0, audioCurrentTime),
                    modelContext: ctx,
                    settings: settings,
                    apiConfig: api
                )
                return
            }
            if chapters.indices.contains(currentChapterIndex) {
                loadAndPlayAudioChapter(at: currentChapterIndex, resumeSeconds: max(0, audioCurrentTime))
            }
            return
        }

        if chapters.indices.contains(currentChapterIndex) {
            jumpToChapter(at: currentChapterIndex, paragraphIndex: currentParagraphIndex)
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
        if isAudioStreamMode {
            if audioSubtitleTimings.indices.contains(index), audioSubtitleTimings[index] >= 0 {
                currentParagraphIndex = index
                currentExcerpt = paragraphs[index]
                seekAudio(to: audioSubtitleTimings[index])
            }
            return
        }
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
        let scriptMode = boundSettings?.chineseScriptMode(for: book.id) ?? .original
        let displayTitle = scriptMode.convert(targetChapter.title)
        currentChapterTitle = displayTitle
        paragraphs = []
        currentParagraphIndex = 0
        currentExcerpt = "正在加载「\(displayTitle)」..."

        let modelContext = boundModelContext
        let settings = boundSettings
        let apiConfig = boundAPIConfig ?? CustomAPISettingsSnapshot(baseURL: "", bearerToken: "", isEnabled: true)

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

                let strippedText = TextPaginator.stripDuplicateLeadingTitle(chapterTitle: targetChapter.title, content: rawText)
                let shouldReplace = settings?.replaceRulesEnabled(for: book.id) ?? true
                let replaced = shouldReplace
                    ? self.applyReplaceRules(to: strippedText, bookTitle: book.title, modelContext: modelContext)
                    : strippedText
                let activeScriptMode = settings?.chineseScriptMode(for: book.id) ?? .original
                let finalText = activeScriptMode.convert(replaced)

                book.currentChapterIndex = targetIndex
                book.currentCharOffset = 0
                book.updateUnreadProgress(position: targetIndex, finishedChapter: false)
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
        } else {
            persistProseProgressIfNeeded()
        }
        cancelActiveSpeechOutputs()
        TTSShadowingStore.shared.resetRuntimeState()
        AudiobookSkipAndSpeedStore.shared.resetLiveState(baseRate: Float(rateMultiplier))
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
}
