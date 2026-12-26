import AVFoundation
import Foundation
import Observation

enum PodcastHostSlot: String, Codable, Equatable, Sendable {
    case hostA
    case hostB

    nonisolated var defaultName: String {
        switch self {
        case .hostA: return "林晓"
        case .hostB: return "陈墨"
        }
    }

    nonisolated var defaultEdgeVoice: String {
        switch self {
        case .hostA: return "zh-CN-XiaoxiaoNeural"
        case .hostB: return "zh-CN-YunxiNeural"
        }
    }

    nonisolated var defaultOpenAIVoice: String {
        switch self {
        case .hostA: return "nova"
        case .hostB: return "onyx"
        }
    }
}

struct PodcastScriptTurn: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let host: PodcastHostSlot
    let speakerName: String
    let text: String

    init(id: UUID = UUID(), host: PodcastHostSlot, speakerName: String, text: String) {
        self.id = id
        self.host = host
        self.speakerName = speakerName
        self.text = text
    }
}

struct AIPodcastEpisode: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let bookID: UUID
    let bookTitle: String
    let title: String
    let chapterRangeLabel: String
    let turns: [PodcastScriptTurn]
    let audioFilename: String?
    let durationSeconds: Double
    let createdAt: Date

    var formattedDuration: String {
        let secs = max(1, Int(durationSeconds.rounded()))
        return String(format: "%d:%02d", secs / 60, secs % 60)
    }
}

/// NotebookLM-style Dual-Host AI Podcast generator, `.m4a` stitcher, and background player.
/// Strictly spoiler-bounded to the reader's current chapter progress.
@Observable
@MainActor
final class AIDualHostPodcastEngine: NSObject {
    static let shared = AIDualHostPodcastEngine()

    private(set) var episodes: [AIPodcastEpisode] = []
    var isGenerating = false
    var completedTurns = 0
    var totalTurns = 0
    var statusMessage = ""
    var errorMessage: String?

    private(set) var playingEpisodeID: UUID?
    private(set) var isPlaying = false
    var currentTime: Double = 0
    var duration: Double = 0
    var playbackRate: Float = 1.0 {
        didSet {
            activePlayer?.rate = playbackRate
        }
    }

    @ObservationIgnored private let directoryURL: URL
    @ObservationIgnored private var activePlayer: AVAudioPlayer?
    @ObservationIgnored private var progressTimer: Timer?

    init(directoryURL: URL? = nil) {
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.directoryURL = base
                .appendingPathComponent("NovelReader", isDirectory: true)
                .appendingPathComponent("AIPodcasts", isDirectory: true)
        }
        super.init()
        loadIndex()
    }

    private var indexURL: URL {
        directoryURL.appendingPathComponent("episodes.json")
    }

    func episodes(for bookID: UUID) -> [AIPodcastEpisode] {
        episodes.filter { $0.bookID == bookID }.sorted { $0.createdAt > $1.createdAt }
    }

    func audioFileURL(for episode: AIPodcastEpisode) -> URL? {
        guard let name = episode.audioFilename, !name.isEmpty else { return nil }
        return directoryURL.appendingPathComponent(name)
    }

    func deleteEpisode(_ episode: AIPodcastEpisode) {
        if playingEpisodeID == episode.id {
            stopPlayback()
        }
        if let url = audioFileURL(for: episode) {
            try? FileManager.default.removeItem(at: url)
        }
        episodes.removeAll { $0.id == episode.id }
        persistIndex()
    }

    // MARK: - Pure Nonisolated Script Prompting, Parsing & Offline Fallback (Testable)

    nonisolated static func buildPodcastPrompt(
        bookTitle: String,
        author: String,
        chapterRangeLabel: String,
        contextSummary: String,
        hostAName: String = PodcastHostSlot.hostA.defaultName,
        hostBName: String = PodcastHostSlot.hostB.defaultName
    ) -> (system: String, user: String) {
        let system = """
        你是「观页书房电台」的播客制片人。请把用户提供的已读小说剧情整理成一段自然松弛、像真人聊天一样的双人播客对谈稿（严禁剧透未提供的后续内容）。
        主播设定：
        - A（\(hostAName)）：好奇活泼的主持人，善于抓剧情高潮、抛悬念与提问。
        - B（\(hostBName)）：沉稳敏锐的书评嘉宾，善于梳理人物动机、草蛇灰线和伏笔呼应。
        格式铁律（严格遵守，不要输出任何额外说明或 Markdown）：
        每行一条，格式为 `A|台词` 或 `B|台词`，共 10 到 16 轮对话，每句 25-70 字，适合直接语音播报，不要带舞台动作括号。
        """

        let user = """
        书名：《\(bookTitle)》（作者：\(author.isEmpty ? "未知" : author)）
        讨论范围：\(chapterRangeLabel)（严格止步于此，不可剧透后续）

        --- 已读剧情与档案素材 ---
        \(String(contextSummary.prefix(8000)))
        """
        return (system, user)
    }

    private nonisolated static func isHostBLabel(_ rawLabel: String, hostAName: String, hostBName: String) -> Bool {
        let trimmed = rawLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let upper = trimmed.uppercased()
        let hostAUpper = hostAName.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let hostBUpper = hostBName.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !hostAUpper.isEmpty && (upper == hostAUpper || upper == "A" || upper == "HOSTA" || upper == "HOST A" || upper == "主持A") {
            return false
        }
        if upper == "B" || upper == "HOSTB" || upper == "HOST B" || upper == "主持B" || upper == "嘉宾" {
            return true
        }
        if !hostBUpper.isEmpty && (upper == hostBUpper || upper.contains(hostBUpper)) {
            return true
        }
        return upper.contains("嘉宾")
    }

    nonisolated static func parsePodcastTurns(
        _ reply: String,
        hostAName: String = PodcastHostSlot.hostA.defaultName,
        hostBName: String = PodcastHostSlot.hostB.defaultName
    ) -> [PodcastScriptTurn] {
        var turns: [PodcastScriptTurn] = []
        for rawLine in reply.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            let parts = line.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            if parts.count == 2 {
                let tag = String(parts[0])
                let body = cleanSpokenLine(String(parts[1]))
                guard !body.isEmpty else { continue }
                let isB = isHostBLabel(tag, hostAName: hostAName, hostBName: hostBName)
                let slot: PodcastHostSlot = isB ? .hostB : .hostA
                turns.append(PodcastScriptTurn(
                    host: slot,
                    speakerName: slot == .hostA ? hostAName : hostBName,
                    text: body
                ))
            } else if let colon = line.firstIndex(where: { $0 == "：" || $0 == ":" }) {
                let prefix = String(line[..<colon])
                let body = cleanSpokenLine(String(line[line.index(after: colon)...]))
                guard !body.isEmpty else { continue }
                let isB = isHostBLabel(prefix, hostAName: hostAName, hostBName: hostBName)
                let slot: PodcastHostSlot = isB ? .hostB : .hostA
                turns.append(PodcastScriptTurn(
                    host: slot,
                    speakerName: slot == .hostA ? hostAName : hostBName,
                    text: body
                ))
            }
        }
        return turns
    }

    nonisolated static func buildOfflineFallbackTurns(
        bookTitle: String,
        chapterRangeLabel: String,
        digests: [String],
        characters: [String],
        clues: [String]
    ) -> [PodcastScriptTurn] {
        var turns: [PodcastScriptTurn] = [
            PodcastScriptTurn(host: .hostA, speakerName: "林晓", text: "欢迎回到观页书房电台！今天咱们来聊聊《\(bookTitle)》\(chapterRangeLabel)这一段的精彩剧情，放心，全程严格防剧透。"),
            PodcastScriptTurn(host: .hostB, speakerName: "陈墨", text: "没错，这一阶段的节奏铺陈很扎实，咱们先把几条主线和核心人物串一遍，帮你通勤路上三分钟接回手感。")
        ]
        if let firstDigest = digests.first, !firstDigest.isEmpty {
            turns.append(PodcastScriptTurn(host: .hostA, speakerName: "林晓", text: "先看最核心的剧情推进：\(String(firstDigest.prefix(110)))"))
        }
        if digests.count > 1 {
            turns.append(PodcastScriptTurn(host: .hostB, speakerName: "陈墨", text: "而且紧接着后面的转折也很关键：\(String(digests[1].prefix(110)))"))
        }
        if !characters.isEmpty {
            let names = characters.prefix(4).joined(separator: "、")
            turns.append(PodcastScriptTurn(host: .hostA, speakerName: "林晓", text: "这一段出彩的人物不少，像\(names)各自的立场碰撞特别有看头。"))
        }
        if let firstClue = clues.first, !firstClue.isEmpty {
            turns.append(PodcastScriptTurn(host: .hostB, speakerName: "陈墨", text: "另外别忘了前文埋下的一条待回收伏笔：\(String(firstClue.prefix(100)))，后续阅读时可以重点留意。"))
        }
        turns.append(PodcastScriptTurn(host: .hostA, speakerName: "林晓", text: "好啦，这一期的防剧透导读就聊到这里，祝你翻开下一章读得尽兴，我们下期书房电台再见！"))
        return turns
    }

    private nonisolated static func cleanSpokenLine(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip bracketed stage directions like （笑） or [停顿]
        if let regex = try? NSRegularExpression(pattern: #"[（(\[][^）)\]]{1,12}[）)\]]"#) {
            let ns = s as NSString
            s = regex.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: ns.length), withTemplate: "")
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - End-to-End Episode Generation & M4A Stitching

    @discardableResult
    func generateEpisode(
        bookID: UUID,
        bookTitle: String,
        author: String,
        chapterRangeLabel: String,
        contextSummary: String,
        fallbackDigests: [String],
        fallbackCharacters: [String],
        fallbackClues: [String],
        useLLM: Bool,
        ttsBaseConfig: TTSEngineConfigSnapshot,
        savedCustomProfiles: [CustomHTTPTTSConfig] = []
    ) async throws -> AIPodcastEpisode {
        guard !isGenerating else {
            throw NSError(domain: "AIPodcast", code: 409, userInfo: [NSLocalizedDescriptionKey: "正在生成另一期双人播客，请稍候"])
        }
        isGenerating = true
        completedTurns = 0
        totalTurns = 0
        errorMessage = nil
        statusMessage = useLLM ? "AI 制片人正在撰写双人播客对谈稿…" : "正在整理本地离线播客对谈稿…"
        defer { isGenerating = false }

        do {
            let turns: [PodcastScriptTurn]
            if useLLM {
                let prompt = Self.buildPodcastPrompt(
                    bookTitle: bookTitle,
                    author: author,
                    chapterRangeLabel: chapterRangeLabel,
                    contextSummary: contextSummary
                )
                let reply = try await AIReadingCompanionStore.shared.askWithPrompt(
                    systemPrompt: prompt.system,
                    userPrompt: prompt.user,
                    maxTokens: 1_800,
                    tier: .strong,
                    usageContext: AICompanionUsageContext(bookID: bookID, bookTitle: bookTitle, taskTag: "双人播客导读")
                )
                let parsed = Self.parsePodcastTurns(reply)
                turns = parsed.isEmpty
                    ? Self.buildOfflineFallbackTurns(
                        bookTitle: bookTitle,
                        chapterRangeLabel: chapterRangeLabel,
                        digests: fallbackDigests,
                        characters: fallbackCharacters,
                        clues: fallbackClues
                    )
                    : parsed
            } else {
                turns = Self.buildOfflineFallbackTurns(
                    bookTitle: bookTitle,
                    chapterRangeLabel: chapterRangeLabel,
                    digests: fallbackDigests,
                    characters: fallbackCharacters,
                    clues: fallbackClues
                )
            }

            totalTurns = turns.count
            statusMessage = "正在用双主播音色合成 \(turns.count) 轮音频…"

            let tempDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("guanye-podcast-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            var clipURLs: [URL] = []
            for (idx, turn) in turns.enumerated() {
                if Task.isCancelled { throw CancellationError() }
                let audioData = try await synthesizeTurnAudio(
                    turn: turn,
                    base: ttsBaseConfig,
                    savedCustomProfiles: savedCustomProfiles
                )
                let ext = AudioExcerptClipStore.sniffFileExtension(for: audioData)
                let clipURL = tempDir.appendingPathComponent(String(format: "turn_%03d.%@", idx, ext))
                try audioData.write(to: clipURL, options: .atomic)
                clipURLs.append(clipURL)
                completedTurns = idx + 1
                statusMessage = "正在合成播客音频（\(completedTurns)/\(turns.count)）…"
            }

            statusMessage = "正在封装双人播客 .m4a 节目…"
            let episodeID = UUID()
            let fileName = "podcast_\(episodeID.uuidString).m4a"
            try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            let destURL = directoryURL.appendingPathComponent(fileName)
            let durationSec = try await Self.stitchAudioClips(clipURLs, outputURL: destURL)

            let episode = AIPodcastEpisode(
                id: episodeID,
                bookID: bookID,
                bookTitle: bookTitle,
                title: "《\(bookTitle)》双人导读 · \(chapterRangeLabel)",
                chapterRangeLabel: chapterRangeLabel,
                turns: turns,
                audioFilename: fileName,
                durationSeconds: durationSec,
                createdAt: .now
            )
            episodes.insert(episode, at: 0)
            persistIndex()
            statusMessage = "播客制作完成（时长 \(episode.formattedDuration)），点击即可后台收听或导出"
            return episode
        } catch {
            errorMessage = error.localizedDescription
            throw error
        }
    }

    private func synthesizeTurnAudio(
        turn: PodcastScriptTurn,
        base: TTSEngineConfigSnapshot,
        savedCustomProfiles: [CustomHTTPTTSConfig]
    ) async throws -> Data {
        switch base.activeEngine {
        case .system, .edgeTTS:
            return try await TTSRemoteSynthesizer.synthesizeEdgeTTS(
                text: turn.text,
                voice: turn.host.defaultEdgeVoice,
                rateMultiplier: 1.04
            )
        case .openAICompat:
            var cfg = base
            cfg.openAIVoice = turn.host.defaultOpenAIVoice
            return try await TTSRemoteSynthesizer.synthesize(text: turn.text, rateMultiplier: 1.04, config: cfg)
        case .customHTTP:
            var cfg = base
            if turn.host == .hostB, savedCustomProfiles.count >= 2 {
                cfg.customHTTP = savedCustomProfiles[1]
            } else if let first = savedCustomProfiles.first {
                cfg.customHTTP = first
            }
            return try await TTSRemoteSynthesizer.synthesize(text: turn.text, rateMultiplier: 1.04, config: cfg)
        }
    }

    /// Stitches ordered turn clips with a natural 0.25s host-turn pause into a playable `.m4a` file.
    static func stitchAudioClips(_ clipURLs: [URL], outputURL: URL) async throws -> Double {
        let composition = AVMutableComposition()
        guard let track = composition.addMutableTrack(
            withMediaType: .audio,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw NSError(domain: "AIPodcast", code: 10, userInfo: [NSLocalizedDescriptionKey: "无法创建音频合成轨"])
        }

        var cursor = CMTime.zero
        var insertedCount = 0
        let pauseGap = CMTime(seconds: 0.25, preferredTimescale: 600)
        for url in clipURLs {
            let asset = AVURLAsset(url: url)
            let tracks = try await asset.loadTracks(withMediaType: .audio)
            guard let srcTrack = tracks.first else { continue }
            let dur = try await asset.load(.duration)
            guard dur.isValid, dur.seconds > 0.05 else { continue }
            try track.insertTimeRange(CMTimeRange(start: .zero, duration: dur), of: srcTrack, at: cursor)
            cursor = CMTimeAdd(CMTimeAdd(cursor, dur), pauseGap)
            insertedCount += 1
        }
        guard insertedCount > 0, cursor.seconds > 0.05 else {
            throw NSError(domain: "AIPodcast", code: 12, userInfo: [NSLocalizedDescriptionKey: "未合成出有效播客音轨，请检查当前语音引擎设置"])
        }

        if FileManager.default.fileExists(atPath: outputURL.path) {
            try? FileManager.default.removeItem(at: outputURL)
        }
        guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetAppleM4A) else {
            throw NSError(domain: "AIPodcast", code: 11, userInfo: [NSLocalizedDescriptionKey: "设备不支持 M4A 音频导出"])
        }
        try await exporter.export(to: outputURL, as: .m4a)
        return max(1.0, cursor.seconds)
    }

    // MARK: - Playback Controls

    func togglePlayback(for episode: AIPodcastEpisode) {
        if playingEpisodeID == episode.id {
            if isPlaying {
                activePlayer?.pause()
                isPlaying = false
                stopProgressTimer()
            } else {
                activePlayer?.play()
                isPlaying = true
                startProgressTimer()
            }
            return
        }
        playEpisode(episode)
    }

    func playEpisode(_ episode: AIPodcastEpisode) {
        stopPlayback()
        NotificationCenter.default.post(name: TTSPlayer.externalAudioWillPlayNotification, object: nil)
        guard let url = audioFileURL(for: episode),
              FileManager.default.fileExists(atPath: url.path) else {
            errorMessage = "播客音频文件不存在，请重新生成"
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playback, mode: .spokenAudio)
            try? session.setActive(true)
            let player = try AVAudioPlayer(contentsOf: url)
            player.enableRate = true
            player.rate = playbackRate
            player.delegate = self
            player.prepareToPlay()
            if player.play() {
                activePlayer = player
                playingEpisodeID = episode.id
                duration = player.duration
                currentTime = 0
                isPlaying = true
                startProgressTimer()
            }
        } catch {
            errorMessage = "播放失败：\(error.localizedDescription)"
        }
    }

    func seek(to seconds: Double) {
        guard let player = activePlayer else { return }
        let clamped = min(max(0, seconds), max(0, player.duration))
        player.currentTime = clamped
        currentTime = clamped
    }

    func stopPlayback() {
        stopProgressTimer()
        activePlayer?.stop()
        activePlayer = nil
        playingEpisodeID = nil
        isPlaying = false
        currentTime = 0
        duration = 0
    }

    private func startProgressTimer() {
        stopProgressTimer()
        progressTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let player = self.activePlayer else {
                    self?.stopProgressTimer()
                    return
                }
                self.currentTime = player.currentTime
                self.duration = player.duration
                self.isPlaying = player.isPlaying
                if !player.isPlaying {
                    self.stopProgressTimer()
                }
            }
        }
    }

    private func stopProgressTimer() {
        progressTimer?.invalidate()
        progressTimer = nil
    }

    private func loadIndex() {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode([AIPodcastEpisode].self, from: data) else {
            episodes = []
            return
        }
        episodes = decoded
    }

    private func persistIndex() {
        try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(episodes) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }
}

extension AIDualHostPodcastEngine: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            self?.stopPlayback()
        }
    }
}
