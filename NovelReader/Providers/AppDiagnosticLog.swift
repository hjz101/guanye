import Foundation
import OSLog

/// Thread-safe, privacy-aware rolling diagnostic log store persisted under `Caches/Logs/`.
/// Standard mode persists INFO/WARN/ERROR events; enabling `isDetailedLoggingEnabled` continuously
/// records fine-grained DEBUG traces across launches until explicitly turned off.
final class AppDiagnosticLog: @unchecked Sendable {
    static let shared = AppDiagnosticLog()

    enum Level: String, CaseIterable, Sendable {
        case debug = "DEBUG"
        case info = "INFO"
        case warn = "WARN"
        case error = "ERROR"
    }

    enum Category: String, CaseIterable, Sendable {
        case app = "应用"
        case legado = "书源"
        case audio = "听书"
        case reader = "阅读"
        case download = "下载"
        case sync = "同步"
    }

    struct Entry: Identifiable, Equatable, Sendable {
        let id = UUID()
        let timestamp: Date
        let level: Level
        let category: Category
        let message: String

        var formattedLine: String {
            "\(AppDiagnosticLog.formatTimestamp(timestamp)) [\(level.rawValue)] [\(category.rawValue)] \(message)"
        }
    }

    private enum Keys {
        static let detailedEnabled = "diagnostics.detailedLoggingEnabled"
    }

    private static let systemLogger = Logger(subsystem: "com.novelreader.app", category: "diagnostics")

    private let lock = NSLock()
    private let ioQueue = DispatchQueue(label: "com.novelreader.diagnosticlog.io", qos: .utility)
    private let defaults: UserDefaults
    private let directory: URL
    private let maxFileBytes: Int
    private let maxArchivedFiles: Int
    private let maxMemoryLines: Int

    private var _isDetailedLoggingEnabled: Bool
    private var _isPrivacyLocked = false
    private var memoryLines: [String] = []

    init(
        directory: URL? = nil,
        defaults: UserDefaults = .standard,
        maxFileBytes: Int = 2_000_000,
        maxArchivedFiles: Int = 2,
        maxMemoryLines: Int = 400
    ) {
        self.defaults = defaults
        let baseDir = directory ?? FileManager.default
            .urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs", isDirectory: true)
        self.directory = baseDir
        self.maxFileBytes = max(1024, maxFileBytes)
        self.maxArchivedFiles = max(0, maxArchivedFiles)
        self.maxMemoryLines = max(20, maxMemoryLines)
        self._isDetailedLoggingEnabled = defaults.object(forKey: Keys.detailedEnabled) as? Bool ?? false
    }

    var isDetailedLoggingEnabled: Bool {
        get { lock.withLock { _isDetailedLoggingEnabled } }
        set {
            let previous = lock.withLock { () -> Bool in
                let old = _isDetailedLoggingEnabled
                _isDetailedLoggingEnabled = newValue
                defaults.set(newValue, forKey: Keys.detailedEnabled)
                return old
            }
            if previous != newValue {
                log(
                    level: .info,
                    category: .app,
                    newValue ? "已开启持续保存详细日志（重启后保持生效）" : "已关闭详细日志（仅记录关键事件与错误）"
                )
            }
        }
    }

    var isPrivacyLocked: Bool {
        lock.withLock { _isPrivacyLocked }
    }

    func setPrivacyLocked(_ locked: Bool) {
        lock.withLock { _isPrivacyLocked = locked }
    }

    var activeLogURL: URL {
        directory.appendingPathComponent("novelreader.log")
    }

    private func archiveURL(index: Int) -> URL {
        directory.appendingPathComponent("novelreader.\(index).log")
    }

    private var allLogURLsNewestFirst: [URL] {
        [activeLogURL] + (1...max(1, maxArchivedFiles)).prefix(maxArchivedFiles).map { archiveURL(index: $0) }
    }

    func log(level: Level, category: Category, _ message: @autoclosure () -> String) {
        let (detailed, locked) = lock.withLock { (_isDetailedLoggingEnabled, _isPrivacyLocked) }
        if level == .debug && !detailed { return }
        if locked && level == .debug { return }

        let raw = locked ? "[隐私锁已锁定：细节已隐藏]" : message()
        let cleaned = Self.sanitize(raw)
        guard !cleaned.isEmpty else { return }

        let line = "\(Self.formatTimestamp(Date())) [\(level.rawValue)] [\(category.rawValue)] \(cleaned)"

        switch level {
        case .debug: Self.systemLogger.debug("\(line, privacy: .public)")
        case .info: Self.systemLogger.info("\(line, privacy: .public)")
        case .warn: Self.systemLogger.warning("\(line, privacy: .public)")
        case .error: Self.systemLogger.error("\(line, privacy: .public)")
        }

        lock.withLock {
            memoryLines.append(line)
            if memoryLines.count > maxMemoryLines {
                memoryLines.removeFirst(memoryLines.count - maxMemoryLines)
            }
        }

        ioQueue.async { [self] in
            appendLineToDisk(line)
        }
    }

    func info(_ category: Category, _ message: @autoclosure () -> String) {
        log(level: .info, category: category, message())
    }

    func warn(_ category: Category, _ message: @autoclosure () -> String) {
        log(level: .warn, category: category, message())
    }

    func error(_ category: Category, _ message: @autoclosure () -> String) {
        log(level: .error, category: category, message())
    }

    func debug(_ category: Category, _ message: @autoclosure () -> String) {
        log(level: .debug, category: category, message())
    }

    /// Blocks until pending async disk writes finish (used by export and tests).
    func flush() {
        ioQueue.sync {}
    }

    func totalLogBytes() -> Int64 {
        flush()
        return allLogURLsNewestFirst.reduce(0) { sum, url in
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
            return sum + size
        }
    }

    func readStoredLines(maxLines: Int = 1500) -> [String] {
        flush()
        var combined: [String] = []
        for url in allLogURLsNewestFirst.reversed() {
            guard let data = try? Data(contentsOf: url),
                  let text = String(data: data, encoding: .utf8) else { continue }
            let lines = text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            combined.append(contentsOf: lines)
        }
        if combined.isEmpty {
            return lock.withLock { memoryLines }
        }
        if combined.count > maxLines {
            return Array(combined.suffix(maxLines))
        }
        return combined
    }

    func clearLogs() {
        lock.withLock { memoryLines.removeAll() }
        ioQueue.sync {
            for url in allLogURLsNewestFirst {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    // MARK: - Sanitization

    private static let queryStripRegex = try? NSRegularExpression(pattern: #"https?://[^\s"'<>]+"#, options: [.caseInsensitive])
    private static let secretPairRegex = try? NSRegularExpression(
        pattern: #"(?i)\b(qttoken|sessionid|ssionid|access_token|refresh_token|token|password|passwd|secret|api_key|apikey|authorization|cookie)\s*([=:])\s*((?:(?:Bearer|Basic)\s+)?[^\s,;}"'&]+)"#
    )
    private static let jsonSecretRegex = try? NSRegularExpression(
        pattern: #"(?i)"([^"]*(?:token|sessionid|ssionid|password|secret|cookie|authorization|密钥|密码)[^"]*)"\s*:\s*"([^"]*)""#
    )

    static func sanitize(_ raw: String) -> String {
        // Bound oversized strings (e.g. raw HTML logged by scripts) before regex passes on caller's thread.
        let bounded = raw.count > 2400 ? String(raw.prefix(2400)) : raw
        var text = bounded.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ↵ ")
        guard !text.isEmpty else { return "" }

        if let urlRegex = queryStripRegex {
            let ns = text as NSString
            let matches = urlRegex.matches(in: text, range: NSRange(location: 0, length: ns.length))
            for match in matches.reversed() {
                let rawURL = ns.substring(with: match.range)
                if let sanitizedURL = sanitizeURLString(rawURL) {
                    text = (text as NSString).replacingCharacters(in: match.range, with: sanitizedURL)
                }
            }
        }

        if let jsonRegex = jsonSecretRegex {
            text = jsonRegex.stringByReplacingMatches(
                in: text,
                range: NSRange(text.startIndex..., in: text),
                withTemplate: #""$1":"[REDACTED]""#
            )
        }
        if let pairRegex = secretPairRegex {
            text = pairRegex.stringByReplacingMatches(
                in: text,
                range: NSRange(text.startIndex..., in: text),
                withTemplate: "$1$2[REDACTED]"
            )
        }

        if text.count > 600 {
            text = String(text.prefix(597)) + "..."
        }
        return text
    }

    private static func sanitizeURLString(_ rawURL: String) -> String? {
        guard var components = URLComponents(string: rawURL),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }
        let hadQuery = components.query != nil
        components.user = nil
        components.password = nil
        components.query = nil
        components.fragment = nil
        guard let clean = components.string else { return nil }
        return hadQuery ? clean + "?<redacted>" : clean
    }

    // MARK: - Disk Persistence & Rotation

    private func appendLineToDisk(_ line: String) {
        let fm = FileManager.default
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)

        let payload = Data((line + "\n").utf8)
        let active = activeLogURL
        let currentSize = (try? fm.attributesOfItem(atPath: active.path)[.size] as? NSNumber)?.intValue ?? 0

        if currentSize + payload.count > maxFileBytes, fm.fileExists(atPath: active.path) {
            rotateLogsLocked(fileManager: fm)
        }

        if !fm.fileExists(atPath: active.path) {
            try? payload.write(to: active, options: .atomic)
            return
        }

        guard let handle = try? FileHandle(forWritingTo: active) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: payload)
    }

    private func rotateLogsLocked(fileManager fm: FileManager) {
        if maxArchivedFiles == 0 {
            try? fm.removeItem(at: activeLogURL)
            return
        }
        let oldest = archiveURL(index: maxArchivedFiles)
        try? fm.removeItem(at: oldest)
        if maxArchivedFiles > 1 {
            for index in stride(from: maxArchivedFiles - 1, through: 1, by: -1) {
                let src = archiveURL(index: index)
                let dst = archiveURL(index: index + 1)
                if fm.fileExists(atPath: src.path) {
                    try? fm.moveItem(at: src, to: dst)
                }
            }
        }
        if fm.fileExists(atPath: activeLogURL.path) {
            try? fm.moveItem(at: activeLogURL, to: archiveURL(index: 1))
        }
    }

    private static func formatTimestamp(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.timeZone = .current
        f.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime, .withFractionalSeconds]
        return f.string(from: date)
    }

    func buildDiagnosticExport(
        sourceCount: Int,
        enabledSourceCount: Int,
        bookCount: Int,
        downloadTaskCount: Int,
        webDAVSummary: String
    ) -> String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.2.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        let osVersion = ProcessInfo.processInfo.operatingSystemVersionString
        let sizeStr = ByteCountFormatter.string(fromByteCount: totalLogBytes(), countStyle: .file)
        let modeStr = isDetailedLoggingEnabled ? "持续详细日志（开启）" : "标准日志（关闭详细）"
        let lines = readStoredLines()

        let header = """
        === 观页 (NovelReader) 诊断日志 ===
        导出时间: \(Self.formatTimestamp(Date()))
        应用版本: \(version) (\(build))
        系统环境: \(osVersion)
        日志模式: \(modeStr)
        日志体积: \(sizeStr) · \(lines.count) 行
        书架书籍: \(bookCount) · 书源: \(enabledSourceCount)/\(sourceCount) 启用 · 离线队列: \(downloadTaskCount) · WebDAV: \(webDAVSummary)
        =====================================
        """
        return ([header] + lines).joined(separator: "\n")
    }
}
