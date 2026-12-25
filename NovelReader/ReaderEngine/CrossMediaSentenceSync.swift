import AVFoundation
import Foundation
import Observation
import os
import Speech
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Sentence-Level Audio <-> Text Sync Models

struct AudioTextSyncCue: Codable, Equatable, Identifiable, Sendable {
    var id: String { "\(Int((startTime * 1000).rounded()))_\(charOffset)" }
    let startTime: TimeInterval
    let text: String
    /// UTF-16 character offset inside the chapter plain text (`-1` if unmatched).
    let charOffset: Int
    let confidence: Double
}

struct SentenceMatchResult: Equatable, Sendable {
    let charOffset: Int
    let confidence: Double
    let matchedExcerpt: String
}

// MARK: - LRC / SRT / VTT Subtitle & Transcript Parser

enum SubtitleCueParser {
    nonisolated static func parse(_ rawText: String, fileExtension: String = "") -> [(startTime: TimeInterval, text: String)] {
        let normalized = rawText
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let ext = fileExtension.lowercased()
        if ext == "srt" || (ext.isEmpty && normalized.contains("-->") && !normalized.hasPrefix("WEBVTT")) {
            return parseSRTOrVTT(normalized)
        }
        if ext == "vtt" || normalized.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("WEBVTT") {
            return parseSRTOrVTT(normalized)
        }
        let lrc = parseLRC(normalized)
        if !lrc.isEmpty { return lrc }
        return parseSRTOrVTT(normalized)
    }

    nonisolated static func parseLRC(_ text: String) -> [(startTime: TimeInterval, text: String)] {
        guard let regex = try? NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]"#) else {
            return []
        }
        var result: [(startTime: TimeInterval, text: String)] = []
        for rawLine in text.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            let ns = line as NSString
            let matches = regex.matches(in: line, range: NSRange(location: 0, length: ns.length))
            guard !matches.isEmpty else { continue }
            let lastEnd = matches.last.map { NSMaxRange($0.range) } ?? 0
            let lyric = ns.substring(from: lastEnd).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !lyric.isEmpty else { continue }

            for m in matches {
                guard let mins = Double(ns.substring(with: m.range(at: 1))),
                      let secs = Double(ns.substring(with: m.range(at: 2))) else { continue }
                var frac: Double = 0
                if m.range(at: 3).location != NSNotFound {
                    let fracStr = ns.substring(with: m.range(at: 3))
                    if let val = Double(fracStr) {
                        frac = fracStr.count == 2 ? (val / 100.0) : (fracStr.count == 3 ? val / 1000.0 : val / 10.0)
                    }
                }
                result.append((mins * 60.0 + secs + frac, lyric))
            }
        }
        return result.sorted { $0.startTime < $1.startTime }
    }

    nonisolated static func parseSRTOrVTT(_ text: String) -> [(startTime: TimeInterval, text: String)] {
        guard let timeRegex = try? NSRegularExpression(
            pattern: #"(?:(\d{1,2}):)?(\d{2}):(\d{2})[.,](\d{2,3})\s*-->\s*(?:(\d{1,2}):)?(\d{2}):(\d{2})[.,](\d{2,3})"#
        ) else {
            return []
        }
        var result: [(startTime: TimeInterval, text: String)] = []
        let blocks = text.components(separatedBy: "\n\n")
        for block in blocks {
            let lines = block
                .components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard let timeIdx = lines.firstIndex(where: { line in
                let ns = line as NSString
                return timeRegex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) != nil
            }) else { continue }
            let timeLine = lines[timeIdx]
            let ns = timeLine as NSString
            guard let match = timeRegex.firstMatch(in: timeLine, range: NSRange(location: 0, length: ns.length)) else {
                continue
            }
            let hours: Double = match.range(at: 1).location != NSNotFound ? (Double(ns.substring(with: match.range(at: 1))) ?? 0) : 0
            let mins = Double(ns.substring(with: match.range(at: 2))) ?? 0
            let secs = Double(ns.substring(with: match.range(at: 3))) ?? 0
            let msStr = ns.substring(with: match.range(at: 4))
            let ms = (Double(msStr) ?? 0) / (msStr.count == 2 ? 100.0 : 1000.0)
            let startTime = hours * 3600.0 + mins * 60.0 + secs + ms

            let cueText = lines.dropFirst(timeIdx + 1)
                .joined(separator: " ")
                .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cueText.isEmpty else { continue }
            result.append((startTime, cueText))
        }
        return result.sorted { $0.startTime < $1.startTime }
    }
}

// MARK: - N-Gram Sliding Window Fuzzy Sentence Matcher

enum SentenceTextMatcher {
    nonisolated static func normalizeForMatching(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics
        var scalars: [UnicodeScalar] = []
        scalars.reserveCapacity(raw.unicodeScalars.count)
        for scalar in raw.lowercased().unicodeScalars {
            if allowed.contains(scalar) || (0x4E00...0x9FFF).contains(scalar.value) {
                scalars.append(scalar)
            }
        }
        return String(String.UnicodeScalarView(scalars))
    }

    nonisolated static func ngrams(of normalized: String, n: Int = 2) -> Set<String> {
        let chars = Array(normalized)
        guard !chars.isEmpty else { return [] }
        if chars.count < n { return [normalized] }
        var set = Set<String>()
        set.reserveCapacity(chars.count - n + 1)
        for i in 0...(chars.count - n) {
            set.insert(String(chars[i..<(i + n)]))
        }
        return set
    }

    /// Computes combined bigram Jaccard + character overlap similarity in `[0, 1]`.
    nonisolated static func similarity(_ a: String, _ b: String) -> Double {
        let na = normalizeForMatching(a)
        let nb = normalizeForMatching(b)
        guard !na.isEmpty, !nb.isEmpty else { return 0 }
        if na == nb || nb.contains(na) || na.contains(nb) {
            let ratio = Double(min(na.count, nb.count)) / Double(max(na.count, nb.count))
            return max(0.85, ratio)
        }
        let bgA = ngrams(of: na, n: 2)
        let bgB = ngrams(of: nb, n: 2)
        let bgInter = bgA.intersection(bgB).count
        let bgUnion = bgA.union(bgB).count
        let bigramScore = bgUnion > 0 ? Double(bgInter) / Double(bgUnion) : 0

        let chA = Set(na)
        let chB = Set(nb)
        let chInter = chA.intersection(chB).count
        let chUnion = chA.union(chB).count
        let charScore = chUnion > 0 ? Double(chInter) / Double(chUnion) : 0

        return bigramScore * 0.65 + charScore * 0.35
    }

    /// Locates the best matching UTF-16 `charOffset` in `chapterText` for `spokenQuery` using a
    /// sentence-segmented + sliding-window search. Returns `nil` when best confidence `< minConfidence`.
    nonisolated static func matchOffset(
        for spokenQuery: String,
        in chapterText: String,
        minConfidence: Double = 0.65
    ) -> SentenceMatchResult? {
        let normalizedQuery = normalizeForMatching(spokenQuery)
        guard normalizedQuery.count >= 2, !chapterText.isEmpty else { return nil }

        let nsText = chapterText as NSString
        // Fast path: exact substring hit
        let exactRange = nsText.range(of: spokenQuery.trimmingCharacters(in: .whitespacesAndNewlines))
        if exactRange.location != NSNotFound {
            let excerpt = nsText.substring(with: exactRange)
            return SentenceMatchResult(charOffset: exactRange.location, confidence: 1.0, matchedExcerpt: excerpt)
        }

        // Split chapter into candidate sentence spans while tracking exact UTF-16 offsets.
        let delimiters = CharacterSet(charactersIn: "。！？；\n!?;\r")
        var candidates: [(offset: Int, text: String)] = []
        var cursor = 0
        let totalLen = nsText.length
        while cursor < totalLen {
            let searchRange = NSRange(location: cursor, length: totalLen - cursor)
            let sep = nsText.rangeOfCharacter(from: delimiters, options: [], range: searchRange)
            let end = sep.location == NSNotFound ? totalLen : NSMaxRange(sep)
            let rawSpan = nsText.substring(with: NSRange(location: cursor, length: end - cursor))
            let trimmed = rawSpan.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.count >= 2 {
                candidates.append((cursor, trimmed))
            }
            cursor = max(end, cursor + 1)
        }
        if candidates.isEmpty {
            candidates = [(0, chapterText)]
        }

        var best: SentenceMatchResult? = nil
        for i in candidates.indices {
            let single = candidates[i]
            let s1 = similarity(normalizedQuery, single.text)
            if best == nil || s1 > best!.confidence {
                best = SentenceMatchResult(charOffset: single.offset, confidence: s1, matchedExcerpt: single.text)
            }
            // Also test 2-sentence combined window for cues spanning a punctuation break
            if i + 1 < candidates.count {
                let combined = single.text + candidates[i + 1].text
                let s2 = similarity(normalizedQuery, combined)
                if best == nil || s2 > best!.confidence {
                    best = SentenceMatchResult(charOffset: single.offset, confidence: s2, matchedExcerpt: combined)
                }
            }
        }
        guard let winner = best, winner.confidence >= minConfidence else { return nil }
        return winner
    }

    nonisolated static func alignCues(
        _ rawCues: [(startTime: TimeInterval, text: String)],
        to chapterText: String,
        minConfidence: Double = 0.55
    ) -> [AudioTextSyncCue] {
        rawCues.map { item in
            if let hit = matchOffset(for: item.text, in: chapterText, minConfidence: minConfidence) {
                return AudioTextSyncCue(
                    startTime: item.startTime,
                    text: item.text,
                    charOffset: hit.charOffset,
                    confidence: hit.confidence
                )
            }
            return AudioTextSyncCue(startTime: item.startTime, text: item.text, charOffset: -1, confidence: 0)
        }
    }

    nonisolated static func cue(at playbackTime: TimeInterval, in cues: [AudioTextSyncCue]) -> AudioTextSyncCue? {
        guard !cues.isEmpty else { return nil }
        var low = 0
        var high = cues.count - 1
        var answer: AudioTextSyncCue? = nil
        while low <= high {
            let mid = (low + high) / 2
            if cues[mid].startTime <= playbackTime {
                answer = cues[mid]
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return answer
    }

    nonisolated static func timestamp(forCharOffset charOffset: Int, in cues: [AudioTextSyncCue]) -> TimeInterval? {
        let matched = cues.filter { $0.charOffset >= 0 }.sorted { $0.charOffset < $1.charOffset }
        guard !matched.isEmpty else { return nil }
        var closest = matched[0]
        var bestDist = abs(matched[0].charOffset - charOffset)
        for item in matched.dropFirst() {
            let dist = abs(item.charOffset - charOffset)
            if dist < bestDist {
                bestDist = dist
                closest = item
            }
        }
        return closest.startTime
    }

    /// Maps a UTF-16 `charOffset` within `chapterText` to its 0-based non-empty paragraph index.
    nonisolated static func paragraphIndex(forCharOffset charOffset: Int, in chapterText: String) -> Int? {
        guard charOffset >= 0, !chapterText.isEmpty else { return nil }
        let paragraphs = ChapterBodyText.paragraphs(in: chapterText)
        guard !paragraphs.isEmpty else { return nil }
        for (idx, para) in paragraphs.enumerated() {
            let start = para.range.location
            let end = start + para.range.length
            if charOffset >= start && charOffset <= end {
                return idx
            }
            if charOffset < start {
                return idx
            }
        }
        return paragraphs.count - 1
    }
}

// MARK: - On-Demand Offline Speech Recognition Locator (SFSpeechRecognizer)

enum OnDeviceAudioSentenceLocator {
    enum LocatorError: LocalizedError {
        case permissionDenied
        case recognizerUnavailable
        case onDeviceUnsupported
        case noMatchFound

        var errorDescription: String? {
            switch self {
            case .permissionDenied: return "未授予语音识别权限，请在系统设置中允许观页使用离线语音识别。"
            case .recognizerUnavailable: return "当前设备暂不支持中文离线语音识别。"
            case .onDeviceUnsupported: return "当前设备未下载离线中文语音识别模型。"
            case .noMatchFound: return "未在当前章正文中匹配到置信度足够高的句子。"
            }
        }
    }

    /// Exports a short audio clip centered around `centerSeconds` (default 15s window) so on-device
    /// `SFSpeechRecognizer` stays fast and accurate on long audiobook episodes.
    static func exportWindowClip(
        from audioFileURL: URL,
        aroundSeconds centerSeconds: Double,
        windowSeconds: Double = 15.0
    ) async -> (url: URL, isTemporary: Bool) {
        let asset = AVURLAsset(url: audioFileURL)
        guard let duration = try? await asset.load(.duration) else {
            return (audioFileURL, false)
        }
        let total = CMTimeGetSeconds(duration)
        guard total.isFinite, total > windowSeconds + 3 else {
            return (audioFileURL, false)
        }
        let half = windowSeconds / 2.0
        let startSec = max(0, min(centerSeconds - half, total - windowSeconds))
        let endSec = min(total, startSec + windowSeconds)
        guard endSec > startSec + 1.0,
              let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            return (audioFileURL, false)
        }
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("guanye_speech_clip_\(UUID().uuidString).m4a")
        exporter.timeRange = CMTimeRange(
            start: CMTime(seconds: startSec, preferredTimescale: 600),
            duration: CMTime(seconds: endSec - startSec, preferredTimescale: 600)
        )
        do {
            try await exporter.export(to: tempURL, as: .m4a)
            return (tempURL, true)
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            return (audioFileURL, false)
        }
    }

    /// Runs on-demand on-device `SFSpeechRecognizer` against a local audio file URL and maps
    /// the recognized transcript onto `chapterText` with `minConfidence >= 0.65`.
    static func locateSentence(
        audioFileURL: URL,
        in chapterText: String,
        localeIdentifier: String = "zh-CN",
        minConfidence: Double = 0.65
    ) async throws -> SentenceMatchResult {
        let authStatus = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
        guard authStatus == .authorized else { throw LocatorError.permissionDenied }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeIdentifier)),
              recognizer.isAvailable else {
            throw LocatorError.recognizerUnavailable
        }
        guard recognizer.supportsOnDeviceRecognition else {
            throw LocatorError.onDeviceUnsupported
        }

        final class RecognitionTaskHolder: @unchecked Sendable {
            private struct Box: @unchecked Sendable {
                var task: SFSpeechRecognitionTask?
            }
            private let lock = OSAllocatedUnfairLock<Box>(initialState: Box())
            func set(_ task: SFSpeechRecognitionTask?) {
                let boxed = Box(task: task)
                lock.withLock { $0.task = boxed.task }
            }
            func cancel() {
                let current = lock.withLock { $0 }
                current.task?.cancel()
            }
        }

        let taskHolder = RecognitionTaskHolder()
        let resumeGuard = OSAllocatedUnfairLock<Bool>(initialState: false)
        let transcript: String = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let request = SFSpeechURLRecognitionRequest(url: audioFileURL)
                request.requiresOnDeviceRecognition = true
                request.shouldReportPartialResults = false

                let resumeOnce: @Sendable (Result<String, Error>) -> Void = { outcome in
                    let shouldResume = resumeGuard.withLock { already in
                        guard !already else { return false }
                        already = true
                        return true
                    }
                    guard shouldResume else { return }
                    switch outcome {
                    case .success(let text): continuation.resume(returning: text)
                    case .failure(let err): continuation.resume(throwing: err)
                    }
                }

                let task = recognizer.recognitionTask(with: request) { result, error in
                    if let error {
                        resumeOnce(.failure(error))
                        return
                    }
                    if let result, result.isFinal {
                        resumeOnce(.success(result.bestTranscription.formattedString))
                    } else if result == nil {
                        resumeOnce(.failure(LocatorError.noMatchFound))
                    }
                }
                taskHolder.set(task)
            }
        } onCancel: {
            taskHolder.cancel()
        }

        guard let match = SentenceTextMatcher.matchOffset(
            for: transcript,
            in: chapterText,
            minConfidence: minConfidence
        ) else {
            throw LocatorError.noMatchFound
        }
        return match
    }
}

// MARK: - Sentence Sync Persistence Store

@Observable
@MainActor
final class CrossMediaSentenceSyncStore {
    static let shared = CrossMediaSentenceSyncStore()

    private enum Keys {
        static let cuesByKey = "crossMedia.sentenceSync.cues.v1"
    }

    private let defaults: UserDefaults
    private let fileDirectoryURL: URL?
    /// Keyed by `"<bookID>_<chapterIndex>"`.
    private(set) var cuesByChapterKey: [String: [AudioTextSyncCue]] = [:]

    init(defaults: UserDefaults = .standard, directoryURL: URL? = nil) {
        self.defaults = defaults
        if let directoryURL {
            self.fileDirectoryURL = directoryURL
        } else if defaults === UserDefaults.standard {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.fileDirectoryURL = base.appendingPathComponent("NovelReader/CrossMediaSync", isDirectory: true)
        } else {
            self.fileDirectoryURL = nil
        }

        if let dir = self.fileDirectoryURL {
            // Migrate legacy UserDefaults blob to per-book files so UserDefaults never hits the 4 MB plist ceiling.
            if let legacyData = defaults.data(forKey: Keys.cuesByKey),
               let legacyDecoded = try? JSONDecoder().decode([String: [AudioTextSyncCue]].self, from: legacyData) {
                self.cuesByChapterKey = legacyDecoded
                persistAllBooksToDisk(in: dir)
                defaults.removeObject(forKey: Keys.cuesByKey)
            } else {
                loadAllBooksFromDisk(in: dir)
            }
        } else if let data = defaults.data(forKey: Keys.cuesByKey),
                  let decoded = try? JSONDecoder().decode([String: [AudioTextSyncCue]].self, from: data) {
            self.cuesByChapterKey = decoded
        }
    }

    func storageKey(bookID: UUID, chapterIndex: Int) -> String {
        "\(bookID.uuidString)_\(chapterIndex)"
    }

    func cues(for bookID: UUID, chapterIndex: Int) -> [AudioTextSyncCue] {
        cuesByChapterKey[storageKey(bookID: bookID, chapterIndex: chapterIndex)] ?? []
    }

    @discardableResult
    func importSubtitles(
        rawText: String,
        fileExtension: String = "",
        chapterText: String,
        bookID: UUID,
        chapterIndex: Int
    ) -> [AudioTextSyncCue] {
        let parsed = SubtitleCueParser.parse(rawText, fileExtension: fileExtension)
        let aligned = SentenceTextMatcher.alignCues(parsed, to: chapterText)
        cuesByChapterKey[storageKey(bookID: bookID, chapterIndex: chapterIndex)] = aligned
        persist(bookID: bookID)
        return aligned
    }

    func clearCues(for bookID: UUID, chapterIndex: Int) {
        cuesByChapterKey.removeValue(forKey: storageKey(bookID: bookID, chapterIndex: chapterIndex))
        persist(bookID: bookID)
    }

    func clearBook(_ bookID: UUID) {
        let prefix = "\(bookID.uuidString)_"
        cuesByChapterKey = cuesByChapterKey.filter { !$0.key.hasPrefix(prefix) }
        if let dir = fileDirectoryURL {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent("\(bookID.uuidString).json"))
        } else {
            persistDefaults()
        }
    }

    private func persist(bookID: UUID) {
        guard let dir = fileDirectoryURL else {
            persistDefaults()
            return
        }
        let prefix = "\(bookID.uuidString)_"
        let subset = cuesByChapterKey.filter { $0.key.hasPrefix(prefix) }
        let fileURL = dir.appendingPathComponent("\(bookID.uuidString).json")
        if subset.isEmpty {
            try? FileManager.default.removeItem(at: fileURL)
            return
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(subset) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    private func persistAllBooksToDisk(in dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var byBook: [String: [String: [AudioTextSyncCue]]] = [:]
        for (k, v) in cuesByChapterKey {
            if let sep = k.firstIndex(of: "_") {
                let bookKey = String(k[..<sep])
                byBook[bookKey, default: [:]][k] = v
            }
        }
        for (bookKey, dict) in byBook {
            let fileURL = dir.appendingPathComponent("\(bookKey).json")
            if let data = try? JSONEncoder().encode(dict) {
                try? data.write(to: fileURL, options: .atomic)
            }
        }
    }

    private func loadAllBooksFromDisk(in dir: URL) {
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return
        }
        var loaded: [String: [AudioTextSyncCue]] = [:]
        for url in files where url.pathExtension.lowercased() == "json" {
            if let data = try? Data(contentsOf: url),
               let dict = try? JSONDecoder().decode([String: [AudioTextSyncCue]].self, from: data) {
                for (k, v) in dict { loaded[k] = v }
            }
        }
        self.cuesByChapterKey = loaded
    }

    private func persistDefaults() {
        if let data = try? JSONEncoder().encode(cuesByChapterKey) {
            defaults.set(data, forKey: Keys.cuesByKey)
        }
    }
}

// MARK: - Standalone Sentence Sync Card for CrossMediaLinkSheet

struct CrossMediaSentenceSyncCard: View {
    @Environment(\.modelContext) private var modelContext

    let sourceBook: Book
    let partnerBook: Book?
    let palette: AppSkinPalette

    @State private var syncStore = CrossMediaSentenceSyncStore.shared
    @State private var statusMessage: String?
    @State private var isLocatingSpeech = false

    private var textBook: Book {
        sourceBook.isAudioBook ? (partnerBook ?? sourceBook) : sourceBook
    }

    private var audioBook: Book? {
        if sourceBook.isAudioBook { return sourceBook }
        return partnerBook?.isAudioBook == true ? partnerBook : nil
    }

    private var existingCues: [AudioTextSyncCue] {
        syncStore.cues(for: textBook.id, chapterIndex: textBook.currentChapterIndex)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "captions.bubble")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                Text("精准句级同步（LRC / SRT / VTT）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                Spacer()
                if let audio = audioBook, audio.sourceType == .localAudio {
                    Button {
                        locateViaOnDeviceSpeech(audioBook: audio)
                    } label: {
                        HStack(spacing: 4) {
                            if isLocatingSpeech {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "waveform.and.magnifyingglass")
                            }
                            Text(isLocatingSpeech ? "定位中…" : "语音定位")
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 40)
                        .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(isLocatingSpeech)
                }

                if !existingCues.isEmpty {
                    let matched = existingCues.filter { $0.charOffset >= 0 }.count
                    Text("已对齐 \(matched)/\(existingCues.count) 句")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(palette.accent)
                }
            }

            Text("导入章节字幕或歌词时间轴后，看听切换将自动定位至精确字符偏移与播放秒数。")
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)

            HStack(spacing: 8) {
                Button {
                    SystemFilePicker.present(contentTypes: [.plainText, .text, .item], allowsMultipleSelection: false) { urls in
                        guard let url = urls.first else { return }
                        importSubtitleFile(url)
                    }
                } label: {
                    Label("导入字幕/LRC", systemImage: "doc.badge.plus")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(palette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .buttonStyle(.plain)

                if let audio = audioBook, audio.sourceType == .localAudio {
                    Button {
                        locateViaOnDeviceSpeech(audioBook: audio)
                    } label: {
                        HStack(spacing: 4) {
                            if isLocatingSpeech {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "waveform.and.magnifyingglass")
                            }
                            Text(isLocatingSpeech ? "定位中…" : "语音定位")
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 40)
                        .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(isLocatingSpeech)
                }

                if !existingCues.isEmpty {
                    Button {
                        syncStore.clearCues(for: textBook.id, chapterIndex: textBook.currentChapterIndex)
                        statusMessage = "已清除本章句级时间轴"
                    } label: {
                        Text("清除")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.inkSecondary)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 40)
                            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }

            if let statusMessage {
                Text(statusMessage)
                    .font(.caption2)
                    .foregroundStyle(palette.accent)
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }

    private func importSubtitleFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let raw = try? String(contentsOf: url, encoding: .utf8) else {
            statusMessage = "无法读取字幕文件（请确认 UTF-8 编码）"
            return
        }
        let chapterText = textBook.chapters
            .first(where: { $0.index == textBook.currentChapterIndex })?
            .cachedContent ?? ""
        let aligned = syncStore.importSubtitles(
            rawText: raw,
            fileExtension: url.pathExtension,
            chapterText: chapterText,
            bookID: textBook.id,
            chapterIndex: textBook.currentChapterIndex
        )
        let matched = aligned.filter { $0.charOffset >= 0 }.count
        statusMessage = aligned.isEmpty
            ? "未识别到有效的 LRC/SRT/VTT 时间轴条目"
            : "已导入 \(aligned.count) 条时间轴，成功对齐 \(matched) 句正文"
    }

    private func locateViaOnDeviceSpeech(audioBook: Book) {
        guard !isLocatingSpeech else { return }
        let sortedAudio = audioBook.sortedChapters
        guard sortedAudio.indices.contains(audioBook.currentChapterIndex) else {
            statusMessage = "未找到当前有声书分集文件"
            return
        }
        let track = sortedAudio[audioBook.currentChapterIndex]
        let audioURL = LocalAudioProvider.audioFileURL(for: audioBook.id, relativePath: track.url)
        guard FileManager.default.fileExists(atPath: audioURL.path) else {
            statusMessage = "当前分集本地音频文件不存在"
            return
        }
        let chapterText = textBook.chapters
            .first(where: { $0.index == textBook.currentChapterIndex })?
            .cachedContent ?? ""
        guard !chapterText.isEmpty else {
            statusMessage = "请先打开文字书加载当前章正文后再定位"
            return
        }

        let centerSec = Double(audioBook.audioResumeSeconds)
        isLocatingSpeech = true
        statusMessage = "正在离线截取 ±7.5 秒音频并匹配正文…"
        Task {
            let clip = await OnDeviceAudioSentenceLocator.exportWindowClip(
                from: audioURL,
                aroundSeconds: centerSec
            )
            defer {
                if clip.isTemporary { try? FileManager.default.removeItem(at: clip.url) }
            }
            do {
                let match = try await OnDeviceAudioSentenceLocator.locateSentence(
                    audioFileURL: clip.url,
                    in: chapterText
                )
                await MainActor.run {
                    textBook.currentCharOffset = match.charOffset
                    try? modelContext.save()
                    isLocatingSpeech = false
                    statusMessage = "已离线定位至第 \(match.charOffset) 字（匹配度 \(Int(match.confidence * 100))%）"
                }
            } catch {
                await MainActor.run {
                    isLocatingSpeech = false
                    statusMessage = error.localizedDescription
                }
            }
        }
    }
}
