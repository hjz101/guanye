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
    private enum Keys {
        static let rateMultiplier = "tts.rateMultiplier"
        static let legacyRate = "tts.speechRate"
        static let voiceID = "tts.voiceIdentifier"
    }

    let engineConfig: TTSEngineConfigStore

    private let synthesizer = AVSpeechSynthesizer()
    private var audioPlayer: AVAudioPlayer?
    private var previewAudioPlayer: AVAudioPlayer?
    private let defaults: UserDefaults

    // MARK: - Playback State

    var isActive: Bool = false
    var isPlaying: Bool = false
    var isPaused: Bool = false
    var isLoadingChapter: Bool = false
    var isSynthesizingAudio: Bool = false
    var errorMessage: String? = nil
    var statusNotice: String? = nil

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
                restartCurrentParagraph()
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
        super.init()
        synthesizer.delegate = self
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
            isStoppingIntentionally = true
            synthesizer.stopSpeaking(at: .immediate)
            isStoppingIntentionally = false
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
        currentBookTitle = bookTitle
        currentChapterTitle = chapterTitle
        errorMessage = nil
        statusNotice = nil
        paragraphs = Self.splitSpeakableChunks(title: chapterTitle, text: text)
        guard !paragraphs.isEmpty else { return }

        configureAudioSession()
        setupRemoteCommands()

        isActive = true
        currentParagraphIndex = min(max(0, paragraphIndex), paragraphs.count - 1)
        speakParagraph(at: currentParagraphIndex)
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
            updateNowPlayingInfo()
        } else if isPaused {
            if let ap = audioPlayer {
                ap.play()
                isPlaying = true
                isPaused = false
                updateNowPlayingInfo()
            } else if synthesizer.isPaused {
                synthesizer.continueSpeaking()
                isPlaying = true
                isPaused = false
                updateNowPlayingInfo()
            } else if isActive && !paragraphs.isEmpty {
                speakParagraph(at: currentParagraphIndex)
            }
        } else if isActive && !paragraphs.isEmpty {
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
                book.currentCharOffset = 0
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
                self.speakParagraph(at: 0)
            } catch {
                if Task.isCancelled { return }
                self.isLoadingChapter = false
                self.errorMessage = "章节加载失败：\(error.localizedDescription)"
            }
        }
    }

    func stop() {
        chapterLoadTask?.cancel()
        chapterLoadTask = nil
        cancelActiveSpeechOutputs()
        previewAudioPlayer?.stop()
        previewAudioPlayer = nil

        isActive = false
        isPlaying = false
        isPaused = false
        isLoadingChapter = false
        isSynthesizingAudio = false
        errorMessage = nil
        statusNotice = nil
        currentExcerpt = ""
        cancelSleepTimer()
        teardownRemoteCommands()
        Self.audioSessionQueue.async {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    // MARK: - Sleep Timer

    func setSleepTimer(minutes: Int?) {
        cancelSleepTimer()
        guard let minutes, minutes > 0 else { return }
        sleepTimerMode = .countdown(minutes * 60)
        sleepTimerTask = Task { [weak self] in
            while let self, case .countdown(let remaining) = self.sleepTimerMode, remaining > 0 {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                self.sleepTimerMode = .countdown(remaining - 1)
            }
            if !Task.isCancelled, case .countdown(let remaining) = self?.sleepTimerMode, remaining <= 0 {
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
        case .customAPI:
            let content = try await CustomAPIProvider(config: apiConfigSnapshot).fetchContent(for: descriptor, chapter: meta)
            chapter.cachedContent = content
            try? modelContext?.save()
            return content
        case .legadoSource:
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
            try? session.setActive(true)
        }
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
            Task { @MainActor in self?.nextChapter() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previousChapter() }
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
