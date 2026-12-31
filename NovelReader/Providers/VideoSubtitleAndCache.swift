import Foundation
import Observation

// MARK: - External Subtitle Parser (SRT / WebVTT / ASS / SSA)

struct VideoSubtitleCue: Equatable, Sendable {
    let startTime: Double
    let endTime: Double
    let text: String
}

enum VideoSubtitleParser {
    /// Parses `.srt`, `.vtt`, `.ass`, or `.ssa` subtitle text into time-sorted cues.
    nonisolated static func parse(_ rawText: String) -> [VideoSubtitleCue] {
        let normalized = rawText
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        if normalized.contains("[Events]") || normalized.contains("Dialogue:") {
            return parseASS(normalized)
        }
        return parseSRTOrVTT(normalized)
    }

    nonisolated static func decodeText(from data: Data) -> String {
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        if let utf16 = String(data: data, encoding: .utf16) { return utf16 }
        let gb18030 = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        if let gb = String(data: data, encoding: String.Encoding(rawValue: gb18030)) { return gb }
        return String(decoding: data, as: UTF8.self)
    }

    /// Binary search lookup for the active subtitle cue at `playbackTime + offsetSeconds`.
    nonisolated static func activeCue(in cues: [VideoSubtitleCue], at playbackTime: Double, offsetSeconds: Double = 0) -> VideoSubtitleCue? {
        guard !cues.isEmpty else { return nil }
        let t = playbackTime + offsetSeconds
        var lo = 0
        var hi = cues.count - 1
        var candidate = -1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if cues[mid].startTime <= t {
                candidate = mid
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }
        guard candidate >= 0 else { return nil }
        // Walk back briefly in case overlapping cues exist
        var idx = candidate
        while idx >= 0 && candidate - idx < 4 {
            let cue = cues[idx]
            if t >= cue.startTime && t <= cue.endTime {
                return cue
            }
            idx -= 1
        }
        return nil
    }

    private nonisolated static func parseSRTOrVTT(_ text: String) -> [VideoSubtitleCue] {
        let blocks = text.components(separatedBy: "\n\n")
        var cues: [VideoSubtitleCue] = []
        cues.reserveCapacity(blocks.count)

        for block in blocks {
            let lines = block
                .split(separator: "\n", omittingEmptySubsequences: true)
                .map { String($0).trimmingCharacters(in: .whitespaces) }
            guard let timingIdx = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let timingLine = lines[timingIdx]
            let parts = timingLine.components(separatedBy: "-->")
            guard parts.count >= 2,
                  let start = parseTimestamp(parts[0]),
                  let end = parseTimestamp(parts[1].split(separator: " ").first.map(String.init) ?? parts[1]),
                  end > start else { continue }

            let bodyLines = lines[(timingIdx + 1)...].map { stripMarkup($0) }.filter { !$0.isEmpty }
            guard !bodyLines.isEmpty else { continue }
            cues.append(VideoSubtitleCue(startTime: start, endTime: end, text: bodyLines.joined(separator: "\n")))
        }
        return cues.sorted { $0.startTime < $1.startTime }
    }

    private nonisolated static func parseASS(_ text: String) -> [VideoSubtitleCue] {
        var cues: [VideoSubtitleCue] = []
        for rawLine in text.split(separator: "\n") {
            let line = String(rawLine).trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("Dialogue:") else { continue }
            let payload = String(line.dropFirst("Dialogue:".count))
            // Standard ASS Dialogue format has 9 comma-separated header fields before Text:
            // Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
            var fields: [String] = []
            var cursor = payload.startIndex
            for _ in 0..<9 {
                guard let comma = payload[cursor...].firstIndex(of: ",") else { break }
                fields.append(String(payload[cursor..<comma]).trimmingCharacters(in: .whitespaces))
                cursor = payload.index(after: comma)
            }
            guard fields.count == 9,
                  let start = parseTimestamp(fields[1]),
                  let end = parseTimestamp(fields[2]),
                  end > start else { continue }
            let rawDialogue = String(payload[cursor...])
                .replacingOccurrences(of: "\\N", with: "\n")
                .replacingOccurrences(of: "\\n", with: "\n")
                .replacingOccurrences(of: "\\h", with: " ")
            let cleaned = stripMarkup(rawDialogue).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { continue }
            cues.append(VideoSubtitleCue(startTime: start, endTime: end, text: cleaned))
        }
        return cues.sorted { $0.startTime < $1.startTime }
    }

    private nonisolated static func parseTimestamp(_ raw: String) -> Double? {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        let parts = clean.split(separator: ":").compactMap { Double($0) }
        switch parts.count {
        case 3:
            return parts[0] * 3600.0 + parts[1] * 60.0 + parts[2]
        case 2:
            return parts[0] * 60.0 + parts[1]
        default:
            return nil
        }
    }

    private nonisolated static func stripMarkup(_ s: String) -> String {
        var out = s
        // Strip ASS override tags `{...}`
        while let open = out.firstIndex(of: "{"), let close = out[open...].firstIndex(of: "}") {
            out.removeSubrange(open...close)
        }
        // Strip basic HTML formatting tags (`<i>`, `<b>`, `<font ...>`)
        while let open = out.firstIndex(of: "<"), let close = out[open...].firstIndex(of: ">") {
            out.removeSubrange(open...close)
        }
        return out.trimmingCharacters(in: .whitespaces)
    }
}

// MARK: - Subtitle Track Store (Per Book + Episode)

@Observable
@MainActor
final class VideoSubtitleStore {
    static let shared = VideoSubtitleStore()

    private enum Keys {
        static let enabled = "video.subtitle.enabled.v1"
        static let fontSize = "video.subtitle.fontSize.v1"
        static let offset = "video.subtitle.offset.v1"
    }

    var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: Keys.enabled) }
    }
    var fontSize: Double {
        didSet { UserDefaults.standard.set(fontSize, forKey: Keys.fontSize) }
    }
    var timeOffsetSeconds: Double {
        didSet { UserDefaults.standard.set(timeOffsetSeconds, forKey: Keys.offset) }
    }

    private(set) var loadedTrackNameByKey: [String: String] = [:]
    private var cuesByKey: [String: [VideoSubtitleCue]] = [:]

    private init() {
        self.isEnabled = UserDefaults.standard.object(forKey: Keys.enabled) as? Bool ?? true
        let storedFont = UserDefaults.standard.object(forKey: Keys.fontSize) as? Double ?? 16.0
        self.fontSize = min(max(storedFont, 12), 26)
        self.timeOffsetSeconds = UserDefaults.standard.object(forKey: Keys.offset) as? Double ?? 0.0
    }

    func trackKey(bookID: UUID, episodeIndex: Int) -> String {
        "\(bookID.uuidString)#\(episodeIndex)"
    }

    func cues(bookID: UUID, episodeIndex: Int) -> [VideoSubtitleCue] {
        cuesByKey[trackKey(bookID: bookID, episodeIndex: episodeIndex)] ?? []
    }

    func trackName(bookID: UUID, episodeIndex: Int) -> String? {
        loadedTrackNameByKey[trackKey(bookID: bookID, episodeIndex: episodeIndex)]
    }

    @discardableResult
    func loadSubtitle(from data: Data, fileName: String, bookID: UUID, episodeIndex: Int) -> Int {
        let text = VideoSubtitleParser.decodeText(from: data)
        let parsed = VideoSubtitleParser.parse(text)
        let key = trackKey(bookID: bookID, episodeIndex: episodeIndex)
        guard !parsed.isEmpty else { return 0 }
        cuesByKey[key] = parsed
        loadedTrackNameByKey[key] = fileName
        isEnabled = true
        return parsed.count
    }

    func clearSubtitle(bookID: UUID, episodeIndex: Int) {
        let key = trackKey(bookID: bookID, episodeIndex: episodeIndex)
        cuesByKey.removeValue(forKey: key)
        loadedTrackNameByKey.removeValue(forKey: key)
    }
}

// MARK: - Offline Video Episode Cache (Direct MP4/MOV/M4V/WEBM Streams)

@Observable
@MainActor
final class VideoOfflineCacheService {
    static let shared = VideoOfflineCacheService()
    static let defaultMaxTotalBytes: Int64 = 2 * 1024 * 1024 * 1024 // 2 GB

    struct CachedEpisodeMeta: Identifiable, Codable, Equatable, Sendable {
        var id: String { "\(bookID.uuidString)#\(episodeIndex)" }
        let bookID: UUID
        let episodeIndex: Int
        let episodeTitle: String
        let relativePath: String
        let byteSize: Int64
        let cachedAt: Date
    }

    enum CacheError: LocalizedError, Equatable {
        case hlsNotDirectDownloadable
        case unsafeURL
        case httpFailed(Int)
        case emptyPayload
        case oversizedPayload

        var errorDescription: String? {
            switch self {
            case .hlsNotDirectDownloadable:
                return "当前分集为 HLS（.m3u8）流媒体切片，暂仅支持直链 MP4 / MOV 视频离线缓存"
            case .unsafeURL:
                return "视频下载地址或重定向目标不安全，已拦截"
            case .httpFailed(let code):
                return "视频下载失败（HTTP \(code)）"
            case .emptyPayload:
                return "下载到的视频数据为空"
            case .oversizedPayload:
                return "单集视频体积超出离线缓存上限"
            }
        }
    }

    private(set) var cachedEpisodes: [String: CachedEpisodeMeta] = [:]
    private(set) var activeDownloadKeys: Set<String> = []
    private let rootDirectory: URL
    private let manifestURL: URL
    private let maxTotalBytes: Int64
    private let session: URLSession

    init(
        rootDirectory: URL? = nil,
        maxTotalBytes: Int64 = VideoOfflineCacheService.defaultMaxTotalBytes,
        session: URLSession = .shared
    ) {
        let dir = rootDirectory ?? {
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            return caches.appendingPathComponent("VideoOfflineCache", isDirectory: true)
        }()
        self.rootDirectory = dir
        self.manifestURL = dir.appendingPathComponent("manifest.json")
        self.maxTotalBytes = maxTotalBytes
        self.session = session
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        if let data = try? Data(contentsOf: manifestURL),
           let decoded = try? JSONDecoder().decode([String: CachedEpisodeMeta].self, from: data) {
            self.cachedEpisodes = decoded
        }
    }

    func key(bookID: UUID, episodeIndex: Int) -> String {
        "\(bookID.uuidString)#\(episodeIndex)"
    }

    func cachedFileURL(bookID: UUID, episodeIndex: Int) -> URL? {
        let k = key(bookID: bookID, episodeIndex: episodeIndex)
        guard let meta = cachedEpisodes[k] else { return nil }
        let fileURL = rootDirectory.appendingPathComponent(meta.relativePath)
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            cachedEpisodes.removeValue(forKey: k)
            persistManifest()
            return nil
        }
        return fileURL
    }

    func cachedEpisodes(for bookID: UUID) -> [CachedEpisodeMeta] {
        cachedEpisodes.values
            .filter { $0.bookID == bookID }
            .sorted { $0.episodeIndex < $1.episodeIndex }
    }

    func totalCachedBytes(for bookID: UUID) -> Int64 {
        cachedEpisodes(for: bookID).reduce(0) { $0 + $1.byteSize }
    }

    var totalCachedBytesAllBooks: Int64 {
        cachedEpisodes.values.reduce(0) { $0 + $1.byteSize }
    }

    func isDownloading(bookID: UUID, episodeIndex: Int) -> Bool {
        activeDownloadKeys.contains(key(bookID: bookID, episodeIndex: episodeIndex))
    }

    func cacheEpisode(
        bookID: UUID,
        episodeIndex: Int,
        episodeTitle: String,
        stream: LegadoProvider.ResolvedVideoStream,
        sourceBaseURL: String? = nil
    ) async throws -> URL {
        let effectiveBase = sourceBaseURL ?? stream.sourceURL
        guard let scheme = stream.url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              WebArticleImporter.isAllowedBookSourceURL(stream.url, sourceBaseURL: effectiveBase) else {
            throw CacheError.unsafeURL
        }
        let lowerPath = stream.url.path.lowercased()
        let lowerAbs = stream.url.absoluteString.lowercased()
        if lowerPath.hasSuffix(".m3u8") || lowerAbs.contains(".m3u8") {
            throw CacheError.hlsNotDirectDownloadable
        }

        let k = key(bookID: bookID, episodeIndex: episodeIndex)
        activeDownloadKeys.insert(k)
        defer { activeDownloadKeys.remove(k) }

        var request = URLRequest(url: stream.url)
        request.timeoutInterval = 120
        for (hKey, hVal) in stream.headers {
            request.setValue(hVal, forHTTPHeaderField: hKey)
        }

        let redirectDelegate = WebArticleImporter.SafeRedirectDelegate(sourceBaseURL: effectiveBase)
        let (tempURL, response) = try await session.download(for: request, delegate: redirectDelegate)
        if redirectDelegate.didBlockRedirect {
            try? FileManager.default.removeItem(at: tempURL)
            throw CacheError.unsafeURL
        }
        guard let http = response as? HTTPURLResponse else {
            try? FileManager.default.removeItem(at: tempURL)
            throw CacheError.unsafeURL
        }
        if !(200...299).contains(http.statusCode) {
            try? FileManager.default.removeItem(at: tempURL)
            throw CacheError.httpFailed(http.statusCode)
        }

        let tempAttrs = try? FileManager.default.attributesOfItem(atPath: tempURL.path)
        let tempSize = (tempAttrs?[.size] as? NSNumber)?.int64Value ?? 0
        if maxTotalBytes > 0 && tempSize > maxTotalBytes {
            try? FileManager.default.removeItem(at: tempURL)
            throw CacheError.oversizedPayload
        }

        let ext = stream.url.pathExtension.isEmpty ? "mp4" : stream.url.pathExtension.lowercased()
        let safeExt = ["mp4", "mov", "m4v", "mkv", "webm"].contains(ext) ? ext : "mp4"
        let bookDir = rootDirectory.appendingPathComponent(bookID.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: bookDir, withIntermediateDirectories: true)
        let relPath = "\(bookID.uuidString)/ep_\(episodeIndex).\(safeExt)"
        let destURL = rootDirectory.appendingPathComponent(relPath)

        try? FileManager.default.removeItem(at: destURL)
        try FileManager.default.moveItem(at: tempURL, to: destURL)
        let attrs = try? FileManager.default.attributesOfItem(atPath: destURL.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0 else {
            try? FileManager.default.removeItem(at: destURL)
            throw CacheError.emptyPayload
        }
        if maxTotalBytes > 0 && size > maxTotalBytes {
            try? FileManager.default.removeItem(at: destURL)
            throw CacheError.oversizedPayload
        }

        let meta = CachedEpisodeMeta(
            bookID: bookID,
            episodeIndex: episodeIndex,
            episodeTitle: episodeTitle,
            relativePath: relPath,
            byteSize: size,
            cachedAt: .now
        )
        cachedEpisodes[k] = meta
        pruneToQuotaIfNeeded(protectingKey: k)
        persistManifest()
        return destURL
    }

    private func pruneToQuotaIfNeeded(protectingKey: String?) {
        guard maxTotalBytes > 0 else { return }
        var total = totalCachedBytesAllBooks
        guard total > maxTotalBytes else { return }

        let evictionOrder = cachedEpisodes
            .filter { $0.key != protectingKey }
            .sorted { lhs, rhs in
                if lhs.value.cachedAt != rhs.value.cachedAt {
                    return lhs.value.cachedAt < rhs.value.cachedAt
                }
                return lhs.key < rhs.key
            }

        for (evictKey, meta) in evictionOrder {
            guard total > maxTotalBytes else { break }
            cachedEpisodes.removeValue(forKey: evictKey)
            let fileURL = rootDirectory.appendingPathComponent(meta.relativePath)
            try? FileManager.default.removeItem(at: fileURL)
            total -= meta.byteSize
        }
    }

    func removeCachedEpisode(bookID: UUID, episodeIndex: Int) {
        let k = key(bookID: bookID, episodeIndex: episodeIndex)
        if let meta = cachedEpisodes.removeValue(forKey: k) {
            let fileURL = rootDirectory.appendingPathComponent(meta.relativePath)
            try? FileManager.default.removeItem(at: fileURL)
            persistManifest()
        }
    }

    func clearCache(for bookID: UUID) {
        let matchingKeys = cachedEpisodes.filter { $0.value.bookID == bookID }.map(\.key)
        for k in matchingKeys {
            cachedEpisodes.removeValue(forKey: k)
        }
        let bookDir = rootDirectory.appendingPathComponent(bookID.uuidString, isDirectory: true)
        try? FileManager.default.removeItem(at: bookDir)
        if !matchingKeys.isEmpty {
            persistManifest()
        }
    }

    private func persistManifest() {
        if let data = try? JSONEncoder().encode(cachedEpisodes) {
            try? data.write(to: manifestURL, options: .atomic)
        }
    }
}
