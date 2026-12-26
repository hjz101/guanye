import AVFoundation
import Foundation
import Observation
import Speech
import SwiftData
import SwiftUI

enum SpeechSubtitleLocale: String, CaseIterable, Identifiable, Sendable {
    case zhCN = "zh-CN"
    case enUS = "en-US"
    case jaJP = "ja-JP"
    case koKR = "ko-KR"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .zhCN: return "中文"
        case .enUS: return "英语"
        case .jaJP: return "日语"
        case .koKR: return "韩语"
        }
    }
}

struct SpeechWordSegment: Equatable, Sendable {
    let text: String
    let timestamp: Double
    let duration: Double
}

/// Shared on-device Speech-to-Subtitle engine (`SFSpeechRecognizer` + `AVAssetExportSession`)
/// powering BOTH Audiobook real-time synced transcripts (#2) and Short Drama auto-subtitles + bilingual translation (#5).
@Observable
@MainActor
final class OnDeviceSpeechSubtitleEngine {
    static let shared = OnDeviceSpeechSubtitleEngine()

    var isProcessing = false
    var statusMessage = ""
    var errorMessage: String? = nil

    private let cacheDirectory: URL

    init(cacheDirectory: URL? = nil) {
        if let cacheDirectory {
            self.cacheDirectory = cacheDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.cacheDirectory = appSupport
                .appendingPathComponent("NovelReader", isDirectory: true)
                .appendingPathComponent("SpeechSubtitles", isDirectory: true)
        }
    }

    // MARK: - SRT Cache Persistence

    func cacheURL(forKey key: String) -> URL {
        let safe = key.map { ($0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-")) ? $0 : "_" }
        return cacheDirectory.appendingPathComponent("\(String(safe)).srt")
    }

    func loadCachedCues(forKey key: String) -> [VideoSubtitleCue]? {
        let url = cacheURL(forKey: key)
        guard let data = try? Data(contentsOf: url),
              let raw = String(data: data, encoding: .utf8) else { return nil }
        let cues = VideoSubtitleParser.parse(raw)
        return cues.isEmpty ? nil : cues
    }

    func saveCachedCues(_ cues: [VideoSubtitleCue], forKey key: String) {
        guard !cues.isEmpty else { return }
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        let srt = Self.formatSRT(cues)
        try? srt.data(using: .utf8)?.write(to: cacheURL(forKey: key), options: .atomic)
    }

    // MARK: - Pure Nonisolated Formatting, Chunking & Bilingual Merge (Testable)

    nonisolated static func formatSRT(_ cues: [VideoSubtitleCue]) -> String {
        cues.enumerated().map { idx, cue in
            "\(idx + 1)\n\(formatSRTTimestamp(cue.startTime)) --> \(formatSRTTimestamp(max(cue.startTime + 0.1, cue.endTime)))\n\(cue.text)"
        }.joined(separator: "\n\n")
    }

    nonisolated static func formatSRTTimestamp(_ seconds: Double) -> String {
        let clamped = max(0, seconds)
        let totalMillis = Int((clamped * 1000.0).rounded())
        let ms = totalMillis % 1000
        let totalSec = totalMillis / 1000
        let s = totalSec % 60
        let m = (totalSec / 60) % 60
        let h = totalSec / 3600
        return String(format: "%02d:%02d:%02d,%03d", h, m, s, ms)
    }

    /// Groups raw word/character speech recognition segments into readable subtitle cues.
    nonisolated static func buildCues(
        from segments: [SpeechWordSegment],
        maxCharsPerCue: Int = 24,
        maxPauseGap: Double = 0.75,
        maxCueDuration: Double = 5.0
    ) -> [VideoSubtitleCue] {
        let cleaned = segments.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !cleaned.isEmpty else { return [] }

        var cues: [VideoSubtitleCue] = []
        var bufText = ""
        var startT = cleaned[0].timestamp
        var endT = cleaned[0].timestamp + max(0.2, cleaned[0].duration)

        func flush() {
            let trimmed = bufText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                cues.append(VideoSubtitleCue(
                    startTime: max(0, startT),
                    endTime: max(startT + 0.3, endT),
                    text: trimmed
                ))
            }
            bufText = ""
        }

        for (i, seg) in cleaned.enumerated() {
            let segEnd = seg.timestamp + max(0.15, seg.duration)
            if i == 0 {
                bufText = seg.text
                startT = seg.timestamp
                endT = segEnd
                continue
            }

            let gap = seg.timestamp - endT
            let candidate = joinSpeechToken(bufText, seg.text)
            let span = segEnd - startT
            let endsSentence = bufText.hasSuffix("。") || bufText.hasSuffix("！") || bufText.hasSuffix("？")
                || bufText.hasSuffix(".") || bufText.hasSuffix("!") || bufText.hasSuffix("?")

            if gap >= maxPauseGap || candidate.count > maxCharsPerCue || span > maxCueDuration || endsSentence {
                flush()
                bufText = seg.text
                startT = seg.timestamp
                endT = segEnd
            } else {
                bufText = candidate
                endT = max(endT, segEnd)
            }
        }
        flush()
        return cues
    }

    private nonisolated static func joinSpeechToken(_ lhs: String, _ rhs: String) -> String {
        guard !lhs.isEmpty else { return rhs }
        guard !rhs.isEmpty else { return lhs }
        let lastASCII = lhs.last.map { $0.isASCII && ($0.isLetter || $0.isNumber) } ?? false
        let firstASCII = rhs.first.map { $0.isASCII && ($0.isLetter || $0.isNumber) } ?? false
        return (lastASCII && firstASCII) ? "\(lhs) \(rhs)" : "\(lhs)\(rhs)"
    }

    nonisolated static func mergeBilingualCues(
        original: [VideoSubtitleCue],
        translations: [Int: String]
    ) -> [VideoSubtitleCue] {
        original.enumerated().map { idx, cue in
            guard let zh = translations[idx]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !zh.isEmpty,
                  !cue.text.contains(zh) else {
                return cue
            }
            return VideoSubtitleCue(
                startTime: cue.startTime,
                endTime: cue.endTime,
                text: "\(cue.text)\n\(zh)"
            )
        }
    }

    nonisolated static func parseNumberedTranslations(_ reply: String) -> [Int: String] {
        var map: [Int: String] = [:]
        for rawLine in reply.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let sep = line.firstIndex(of: "|") else { continue }
            let left = String(line[..<sep]).filter(\.isNumber)
            let right = String(line[line.index(after: sep)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if let idx = Int(left), !right.isEmpty {
                map[idx] = right
            }
        }
        return map
    }

    // MARK: - On-Device Speech Recognition Pipeline

    func generateSubtitles(
        from mediaURL: URL,
        headers: [String: String] = [:],
        locale: SpeechSubtitleLocale = .zhCN,
        cacheKey: String
    ) async throws -> [VideoSubtitleCue] {
        guard !isProcessing else {
            throw NSError(
                domain: "SpeechSubtitle",
                code: 409,
                userInfo: [NSLocalizedDescriptionKey: "正在执行另一项离线字幕转写任务，请稍候"]
            )
        }
        isProcessing = true
        errorMessage = nil
        statusMessage = "正在检查本地语音识别权限…"
        defer { isProcessing = false }

        do {
            if let cached = loadCachedCues(forKey: cacheKey), !cached.isEmpty {
                statusMessage = "已加载本地缓存字幕（\(cached.count) 条）"
                return cached
            }

            let authorized = await requestSpeechAuthorization()
            guard authorized else {
                throw NSError(
                    domain: "SpeechSubtitle",
                    code: 403,
                    userInfo: [NSLocalizedDescriptionKey: "未开启系统「语音识别」权限，请在 iOS 设置中允许观页使用语音识别"]
                )
            }

            statusMessage = "正在提取音轨（本地处理，不上传音频）…"
            let windows = try await prepareLocalAudioWindows(from: mediaURL, headers: headers)
            defer {
                let tmpRoot = FileManager.default.temporaryDirectory.path
                for w in windows where w.url.path.contains(tmpRoot) {
                    try? FileManager.default.removeItem(at: w.url)
                }
            }

            var allSegments: [SpeechWordSegment] = []
            for (idx, window) in windows.enumerated() {
                try Task.checkCancellation()
                statusMessage = windows.count > 1
                    ? "正在端侧离线识别语音（第 \(idx + 1)/\(windows.count) 段，不上传音频）…"
                    : "正在端侧离线识别语音生成时间轴字幕…"
                let chunkSegs = try await recognizeSpeech(at: window.url, locale: locale)
                for seg in chunkSegs {
                    allSegments.append(SpeechWordSegment(
                        text: seg.text,
                        timestamp: seg.timestamp + window.startOffset,
                        duration: seg.duration
                    ))
                }
            }
            let cues = Self.buildCues(from: allSegments)
            guard !cues.isEmpty else {
                throw NSError(
                    domain: "SpeechSubtitle",
                    code: 2,
                    userInfo: [NSLocalizedDescriptionKey: "未识别到清晰人声对话，请确认语种选择或先离线缓存该集后重试"]
                )
            }

            saveCachedCues(cues, forKey: cacheKey)
            statusMessage = "字幕生成完成（共 \(cues.count) 条时间轴）"
            return cues
        } catch {
            errorMessage = error.localizedDescription
            throw error
        }
    }

    /// Translates subtitle cues into bilingual lines (original + target language) using configured AI companion model.
    func translateToBilingual(
        cues: [VideoSubtitleCue],
        targetLanguage: String = "简体中文",
        cacheKey: String
    ) async throws -> [VideoSubtitleCue] {
        guard !cues.isEmpty else { return [] }
        isProcessing = true
        errorMessage = nil
        statusMessage = "正在用 AI 生成双语对照字幕…"
        defer { isProcessing = false }

        do {
            var allTranslations: [Int: String] = [:]
            let batchSize = 35
            var offset = 0
            while offset < cues.count {
                let end = min(cues.count, offset + batchSize)
                let slice = cues[offset..<end]
                let numbered = slice.enumerated().map { localIdx, cue in
                    "\(offset + localIdx)|\(cue.text.replacingOccurrences(of: "\n", with: " "))"
                }.joined(separator: "\n")

                let system = """
                你是影视与有声书字幕译者。请把下面带编号的台词翻译成自然流畅的\(targetLanguage)。
                严格按原编号输出每行一条，格式：编号|译文（不要附加解释）。
                """
                let reply = try await AIReadingCompanionStore.shared.askWithPrompt(
                    systemPrompt: system,
                    userPrompt: numbered,
                    maxTokens: 1_800,
                    tier: .fast,
                    usageContext: AICompanionUsageContext(bookTitle: "双语字幕翻译", taskTag: "字幕翻译")
                )
                for (k, v) in Self.parseNumberedTranslations(reply) {
                    allTranslations[k] = v
                }
                offset = end
            }

            let merged = Self.mergeBilingualCues(original: cues, translations: allTranslations)
            saveCachedCues(merged, forKey: cacheKey)
            statusMessage = "已叠加双语字幕（共 \(merged.count) 条）"
            return merged
        } catch {
            errorMessage = error.localizedDescription
            throw error
        }
    }

    /// Extracts a short `.m4a` excerpt clip around `startTime` from a local/cached audio or video file
    /// so Audiobook 声文摘录 stores the genuine original narrator voice in `AudioExcerptClipStore`.
    func extractAudioClip(
        from sourceURL: URL,
        startTime: Double,
        duration: Double
    ) async -> Data? {
        let asset = AVURLAsset(url: sourceURL)
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            return nil
        }
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("guanye-clip-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let safeStart = max(0, startTime)
        let safeDur = min(max(3.0, duration), 35.0)
        exporter.timeRange = CMTimeRange(
            start: CMTime(seconds: safeStart, preferredTimescale: 600),
            duration: CMTime(seconds: safeDur, preferredTimescale: 600)
        )
        do {
            try await exporter.export(to: tempURL, as: .m4a)
            return try? Data(contentsOf: tempURL)
        } catch {
            return nil
        }
    }

    // MARK: - Private Speech & Asset Helpers

    private func requestSpeechAuthorization() async -> Bool {
        let current = SFSpeechRecognizer.authorizationStatus()
        if current == .authorized { return true }
        if current == .denied || current == .restricted { return false }
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
    }

    private struct AudioRecognitionWindow {
        let url: URL
        let startOffset: Double
    }

    private func prepareLocalAudioWindows(from url: URL, headers: [String: String]) async throws -> [AudioRecognitionWindow] {
        if !url.isFileURL && (url.pathExtension.lowercased() == "m3u8" || url.absoluteString.lowercased().contains(".m3u8")) {
            throw NSError(
                domain: "SpeechSubtitle",
                code: 415,
                userInfo: [NSLocalizedDescriptionKey: "当前为 HLS (.m3u8) 在线切片流，无法直接端侧离线转写；请切换直链 MP4/MP3 源或先离线缓存后再生成字幕"]
            )
        }

        var options: [String: Any] = [:]
        if !url.isFileURL && !headers.isEmpty {
            options["AVURLAssetHTTPHeaderFieldsKey"] = headers
        }
        let asset = AVURLAsset(url: url, options: options.isEmpty ? nil : options)
        let rawDuration = (try? await asset.load(.duration).seconds) ?? 0
        let directAudioExts: Set<String> = ["mp3", "m4a", "wav", "caf", "aac"]
        if url.isFileURL,
           directAudioExts.contains(url.pathExtension.lowercased()),
           rawDuration > 0,
           rawDuration <= 150 {
            return [AudioRecognitionWindow(url: url, startOffset: 0)]
        }
        return try await exportAudioWindows(from: asset, totalDuration: rawDuration)
    }

    private func exportAudioWindows(from asset: AVURLAsset, totalDuration: Double) async throws -> [AudioRecognitionWindow] {
        let chunkSec: Double = 120
        // Cap single-episode offline transcription at 60 minutes (30 x 120s chunks) to bound temp I/O
        let effectiveTotal = (totalDuration.isFinite && totalDuration > 0) ? min(totalDuration, 3600) : chunkSec
        var windows: [AudioRecognitionWindow] = []
        var cursor: Double = 0
        while cursor < effectiveTotal - 0.25 {
            try Task.checkCancellation()
            guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
                throw NSError(
                    domain: "SpeechSubtitle",
                    code: 3,
                    userInfo: [NSLocalizedDescriptionKey: "当前媒体格式不支持音轨提取"]
                )
            }
            let span = min(chunkSec, effectiveTotal - cursor)
            exporter.timeRange = CMTimeRange(
                start: CMTime(seconds: cursor, preferredTimescale: 600),
                duration: CMTime(seconds: span, preferredTimescale: 600)
            )
            let outURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("guanye-asr-\(UUID().uuidString).m4a")
            try await exporter.export(to: outURL, as: .m4a)
            windows.append(AudioRecognitionWindow(url: outURL, startOffset: cursor))
            cursor += span
        }
        return windows
    }

    private final class RecognitionContinuationBox: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<[SpeechWordSegment], Error>?
        var task: SFSpeechRecognitionTask?

        init(_ continuation: CheckedContinuation<[SpeechWordSegment], Error>) {
            self.continuation = continuation
        }

        func finish(_ result: Result<[SpeechWordSegment], Error>) {
            lock.lock()
            let cont = continuation
            continuation = nil
            lock.unlock()
            cont?.resume(with: result)
        }

        func cancel() {
            task?.cancel()
            finish(.failure(CancellationError()))
        }
    }

    private func recognizeSpeech(at audioURL: URL, locale: SpeechSubtitleLocale) async throws -> [SpeechWordSegment] {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: locale.rawValue)),
              recognizer.isAvailable else {
            throw NSError(
                domain: "SpeechSubtitle",
                code: 4,
                userInfo: [NSLocalizedDescriptionKey: "当前设备暂不支持「\(locale.displayName)」语音识别，请在系统设置下载对应离线听写语音包"]
            )
        }
        guard recognizer.supportsOnDeviceRecognition else {
            throw NSError(
                domain: "SpeechSubtitle",
                code: 5,
                userInfo: [NSLocalizedDescriptionKey: "为保护隐私不上传音频，请先在系统「设置 → 通用 → 键盘 → 听写语言」下载「\(locale.displayName)」离线语音包"]
            )
        }
        let request = SFSpeechURLRecognitionRequest(url: audioURL)
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        request.requiresOnDeviceRecognition = true

        let holder = LockBox<RecognitionContinuationBox?>(nil)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let box = RecognitionContinuationBox(continuation)
                holder.set(box)
                if Task.isCancelled {
                    box.cancel()
                    return
                }
                box.task = recognizer.recognitionTask(with: request) { result, error in
                    if let error {
                        // Empty/silent 120s chunks may report "No speech detected" — treat as empty segment list rather than failing whole episode
                        let ns = error as NSError
                        if ns.domain == "kAFAssistantErrorDomain" && (ns.code == 1110 || ns.code == 203) {
                            box.finish(.success([]))
                        } else {
                            box.finish(.failure(error))
                        }
                        return
                    }
                    if let result {
                        if result.isFinal {
                            let segs = result.bestTranscription.segments.map {
                                SpeechWordSegment(text: $0.substring, timestamp: $0.timestamp, duration: $0.duration)
                            }
                            box.finish(.success(segs))
                        }
                    } else {
                        box.finish(.success([]))
                    }
                }
            }
        } onCancel: {
            holder.get()?.cancel()
        }
    }

    private final class LockBox<Value>: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Value
        init(_ value: Value) { self.value = value }
        func set(_ newValue: Value) { lock.lock(); value = newValue; lock.unlock() }
        func get() -> Value { lock.lock(); defer { lock.unlock() }; return value }
    }
}

// MARK: - Short Drama AI Speech Subtitle Controls (Embedded in VideoSubtitleAndCacheSheet)

struct VideoAISpeechSubtitleControlsView: View {
    @Environment(\.modelContext) private var modelContext

    let bookID: UUID
    let episodeIndex: Int
    let episodeTitle: String
    let activeStream: LegadoProvider.ResolvedVideoStream?
    let palette: AppSkinPalette
    let onToast: (String) -> Void

    @State private var speechEngine = OnDeviceSpeechSubtitleEngine.shared
    @State private var subtitleStore = VideoSubtitleStore.shared
    @State private var selectedLocale: SpeechSubtitleLocale = .zhCN

    private var cacheKey: String {
        "video_\(bookID.uuidString)_ep\(episodeIndex)_\(selectedLocale.rawValue)"
    }

    private var currentCues: [VideoSubtitleCue] {
        subtitleStore.cues(bookID: bookID, episodeIndex: episodeIndex)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("端侧语音自动字幕与双语翻译", systemImage: "waveform.badge.magnifyingglass")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Picker("识别语种", selection: $selectedLocale) {
                    ForEach(SpeechSubtitleLocale.allCases) { loc in
                        Text(loc.displayName).tag(loc)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .tint(palette.accent)
            }

            HStack(spacing: 8) {
                Button {
                    runAutoSubtitles()
                } label: {
                    Label(speechEngine.isProcessing ? "识别中…" : "语音自动出字幕", systemImage: "captions.bubble.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(palette.accent, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(speechEngine.isProcessing)

                Button {
                    runBilingualTranslate()
                } label: {
                    Label("叠加双语翻译", systemImage: "globe")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(palette.cardElevated, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(speechEngine.isProcessing || currentCues.isEmpty)
            }

            if !speechEngine.statusMessage.isEmpty {
                Text(speechEngine.statusMessage)
                    .font(.caption2)
                    .foregroundStyle(palette.accent)
            }
            if let err = speechEngine.errorMessage {
                Text(err)
                    .font(.caption2)
                    .foregroundStyle(palette.inkSecondary)
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18)
    }

    private func runAutoSubtitles() {
        let cachedURL = VideoOfflineCacheService.shared.cachedFileURL(bookID: bookID, episodeIndex: episodeIndex)
        guard let targetURL = cachedURL ?? activeStream?.url else {
            speechEngine.errorMessage = "当前分集暂无可用视频源，请先等待起播或离线缓存"
            return
        }
        let headers = cachedURL == nil ? (activeStream?.headers ?? [:]) : [:]
        Task {
            do {
                let cues = try await speechEngine.generateSubtitles(
                    from: targetURL,
                    headers: headers,
                    locale: selectedLocale,
                    cacheKey: cacheKey
                )
                let srt = OnDeviceSpeechSubtitleEngine.formatSRT(cues)
                if let data = srt.data(using: .utf8) {
                    subtitleStore.loadSubtitle(
                        from: data,
                        fileName: "AI语音字幕（\(selectedLocale.displayName)）",
                        bookID: bookID,
                        episodeIndex: episodeIndex
                    )
                    onToast("已自动生成并挂载 \(cues.count) 条字幕")
                }
            } catch {
                // errorMessage already updated
            }
        }
    }

    private func runBilingualTranslate() {
        let cues = currentCues
        guard !cues.isEmpty else { return }
        Task {
            do {
                let bilingual = try await speechEngine.translateToBilingual(
                    cues: cues,
                    targetLanguage: "简体中文",
                    cacheKey: cacheKey + "_bi"
                )
                let srt = OnDeviceSpeechSubtitleEngine.formatSRT(bilingual)
                if let data = srt.data(using: .utf8) {
                    subtitleStore.loadSubtitle(
                        from: data,
                        fileName: "双语对照字幕",
                        bookID: bookID,
                        episodeIndex: episodeIndex
                    )
                    onToast("已叠加中英双语字幕")
                }
            } catch {
                // errorMessage already updated
            }
        }
    }
}

// MARK: - Audiobook Speech Subtitle & Audio-Text Excerpt Card (Embedded in AudiobookPlayerView)

struct AudiobookSpeechSubtitleCard: View {
    @Environment(\.modelContext) private var modelContext

    let player: TTSPlayer
    let palette: AppSkinPalette

    @State private var speechEngine = OnDeviceSpeechSubtitleEngine.shared
    @State private var selectedLocale: SpeechSubtitleLocale = .zhCN
    @State private var localFeedback: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("端侧语音转写字幕与声文摘录", systemImage: "text.bubble.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Picker("语种", selection: $selectedLocale) {
                    ForEach(SpeechSubtitleLocale.allCases) { loc in
                        Text(loc.displayName).tag(loc)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .tint(palette.accent)
            }

            Text("为本地 MP3/M4B 或已缓存有声书自动生成可点击跳转的时间轴文稿，并一键保存原声片段 + 文字到书房手帐。")
                .font(.caption2)
                .foregroundStyle(palette.inkSecondary)

            HStack(spacing: 8) {
                Button {
                    transcribeCurrentEpisode()
                } label: {
                    Label(speechEngine.isProcessing ? "转写中…" : "生成同步文稿", systemImage: "waveform.and.mic")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(palette.accent, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(speechEngine.isProcessing)

                Button {
                    captureAudioTextExcerpt()
                } label: {
                    Label("声文摘录当前句", systemImage: "highlighter")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(palette.cardElevated, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(speechEngine.isProcessing)
            }

            if let localFeedback {
                Text(localFeedback)
                    .font(.caption2)
                    .foregroundStyle(palette.accent)
            } else if !speechEngine.statusMessage.isEmpty {
                Text(speechEngine.statusMessage)
                    .font(.caption2)
                    .foregroundStyle(palette.accent)
            }
            if let err = speechEngine.errorMessage {
                Text(err)
                    .font(.caption2)
                    .foregroundStyle(palette.inkSecondary)
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }

    private func transcribeCurrentEpisode() {
        guard let book = player.activeBook else { return }
        let targetBookID = book.id
        let targetChapterIndex = player.currentChapterIndex
        let cachedURL = AudioEpisodeCache.shared.cachedFileURL(bookID: targetBookID, chapterIndex: targetChapterIndex)
        guard let mediaURL = cachedURL ?? player.activeAudioAssetURL else {
            speechEngine.errorMessage = "请先离线缓存当前集，或播放本地 MP3/M4B 有声书"
            return
        }
        let key = "audio_\(targetBookID.uuidString)_ch\(targetChapterIndex)_\(selectedLocale.rawValue)"
        Task {
            do {
                let cues = try await speechEngine.generateSubtitles(
                    from: mediaURL,
                    locale: selectedLocale,
                    cacheKey: key
                )
                guard player.activeBook?.id == targetBookID,
                      player.currentChapterIndex == targetChapterIndex else { return }
                player.applyGeneratedSubtitles(cues)
                localFeedback = "已同步 \(cues.count) 句时间轴文稿，可切至「文稿」点句跳转"
            } catch {
                // errorMessage already updated
            }
        }
    }

    private func captureAudioTextExcerpt() {
        guard let book = player.activeBook else { return }
        let excerpt = player.currentExcerpt.trimmingCharacters(in: .whitespacesAndNewlines)
        let timestamp = Int(max(0, player.audioCurrentTime))
        let note = LocalReaderNote(
            bookID: book.id,
            chapterIndex: player.currentChapterIndex,
            paragraphIndex: max(0, player.currentParagraphIndex),
            paragraphExcerpt: excerpt.isEmpty ? "有声书第 \(player.currentChapterIndex + 1) 集 \(timestamp) 秒处高光摘录" : String(excerpt.prefix(360)),
            content: "有声书声文摘录（\(timestamp / 60):\(String(format: "%02d", timestamp % 60))）",
            bookTitle: book.title,
            chapterTitle: player.currentChapterTitle
        )
        modelContext.insert(note)
        try? modelContext.save()

        if let url = AudioEpisodeCache.shared.cachedFileURL(bookID: book.id, chapterIndex: player.currentChapterIndex) ?? player.activeAudioAssetURL,
           url.isFileURL {
            let clipStart = max(0, player.audioCurrentTime - 2.0)
            Task {
                if let clipData = await speechEngine.extractAudioClip(from: url, startTime: clipStart, duration: 12.0) {
                    _ = try? AudioExcerptClipStore.shared.saveClip(
                        data: clipData,
                        for: note.id,
                        voiceLabel: "原声摘录",
                        durationHint: 12.0
                    )
                    localFeedback = "已保存原声片段 + 文字摘录到书房手帐"
                } else {
                    localFeedback = "已保存文字摘录到书房手帐"
                }
            }
        } else {
            localFeedback = "已保存文字摘录到书房手帐（缓存本集后可附带原声切片）"
        }
    }
}
