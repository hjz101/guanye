import Foundation
import OSLog
import UIKit

/// Thread-safe, privacy-aware rolling diagnostic log store persisted under `Caches/Logs/`.
/// Standard mode persists INFO/WARN/ERROR events; enabling `isDetailedLoggingEnabled` continuously
/// records fine-grained DEBUG traces across launches until explicitly turned off.
final class AppDiagnosticLog: @unchecked Sendable {
    static let shared = AppDiagnosticLog()

    /// Posted on the main queue (throttled) when new diagnostic entries are appended or cleared.
    static let didUpdateNotification = Notification.Name("AppDiagnosticLog.didUpdate")

    enum Level: String, CaseIterable, Codable, Sendable {
        case debug = "DEBUG"
        case info = "INFO"
        case warn = "WARN"
        case error = "ERROR"

        var shortLabel: String {
            switch self {
            case .debug: return "DBG"
            case .info: return "INF"
            case .warn: return "WRN"
            case .error: return "ERR"
            }
        }

        var displayName: String {
            switch self {
            case .debug: return "调试"
            case .info: return "信息"
            case .warn: return "警告"
            case .error: return "错误"
            }
        }
    }

    enum Category: String, CaseIterable, Codable, Sendable {
        case app = "应用"
        case legado = "书源"
        case audio = "听书"
        case reader = "阅读"
        case download = "下载"
        case sync = "同步"
        case theme = "主题"
        case storage = "存储"
        case crash = "异常"
    }

    struct Entry: Identifiable, Equatable, Codable, Sendable {
        let id: UUID
        let timestamp: Date
        let timestampString: String
        let level: Level
        let category: Category
        let message: String
        let rawLine: String

        init(
            id: UUID = UUID(),
            timestamp: Date,
            timestampString: String? = nil,
            level: Level,
            category: Category,
            message: String,
            rawLine: String? = nil
        ) {
            self.id = id
            self.timestamp = timestamp
            let tsStr = timestampString ?? AppDiagnosticLog.formatTimestamp(timestamp)
            self.timestampString = tsStr
            self.level = level
            self.category = category
            self.message = message
            self.rawLine = rawLine ?? "\(tsStr) [\(level.rawValue)] [\(category.rawValue)] \(message)"
        }

        var formattedLine: String { rawLine }

        /// Compact `HH:mm:ss.SSS` time slice for list display.
        var displayTime: String {
            if let tIdx = timestampString.firstIndex(of: "T") {
                let afterT = timestampString[timestampString.index(after: tIdx)...]
                if let plusIdx = afterT.firstIndex(where: { $0 == "+" || $0 == "-" || $0 == "Z" }) {
                    return String(afterT[..<plusIdx])
                }
                return String(afterT.prefix(12))
            }
            return Self.compactTimeFormatter.string(from: timestamp)
        }

        private static let compactTimeFormatter: DateFormatter = {
            let f = DateFormatter()
            f.dateFormat = "HH:mm:ss.SSS"
            return f
        }()
    }

    struct LevelCounts: Equatable, Sendable {
        let total: Int
        let error: Int
        let warn: Int
        let info: Int
        let debug: Int
    }

    private enum Keys {
        static let detailedEnabled = "diagnostics.detailedLoggingEnabled"
        static let sessionActiveMarker = "diagnostics.sessionActiveInForeground"
        static let lastLaunchTimestamp = "diagnostics.lastLaunchTimestamp"
        static let abnormalExitNote = "diagnostics.abnormalExitNote"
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
    private var monitorsInstalled = false
    private var pendingUpdateNotification = false
    private var observerTokens: [NSObjectProtocol] = []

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

    var lastCrashReportURL: URL {
        directory.appendingPathComponent("last_crash.txt")
    }

    private func archiveURL(index: Int) -> URL {
        directory.appendingPathComponent("novelreader.\(index).log")
    }

    private var allLogURLsNewestFirst: [URL] {
        [activeLogURL] + (1...max(1, maxArchivedFiles)).prefix(maxArchivedFiles).map { archiveURL(index: $0) }
    }

    // MARK: - Runtime Monitors & Crash Breadcrumb

    /// Installs uncaught ObjC exception capture, memory warning / thermal observers,
    /// and previous-session abnormal termination detection. Safe to call multiple times.
    func installRuntimeMonitors() {
        let shouldInstall = lock.withLock { () -> Bool in
            if monitorsInstalled { return false }
            monitorsInstalled = true
            return true
        }
        guard shouldInstall else { return }

        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.3.5"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"

        // Detect whether previous foreground session terminated without entering background cleanly.
        let wasActive = defaults.bool(forKey: Keys.sessionActiveMarker)
        let prevLaunchTS = defaults.double(forKey: Keys.lastLaunchTimestamp)
        if wasActive && prevLaunchTS > 0 {
            let prevDate = Date(timeIntervalSince1970: prevLaunchTS)
            let note = "检测到上次运行未正常退出（上次启动：\(Self.formatTimestamp(prevDate))），可能是闪退、OOM 内存回收或强制划掉。"
            defaults.set(note, forKey: Keys.abnormalExitNote)
            warn(.crash, note)
        }

        defaults.set(Date().timeIntervalSince1970, forKey: Keys.lastLaunchTimestamp)
        defaults.set(true, forKey: Keys.sessionActiveMarker)
        info(.app, "应用启动 v\(version) (\(build)) · 日志模式：\(isDetailedLoggingEnabled ? "详细" : "标准")")

        // Install ObjC uncaught exception handler (preserving any existing handler).
        let previousHandler = NSGetUncaughtExceptionHandler()
        Self.previousUncaughtExceptionHandler = previousHandler
        NSSetUncaughtExceptionHandler { exception in
            AppDiagnosticLog.shared.recordUncaughtException(exception)
            AppDiagnosticLog.previousUncaughtExceptionHandler?(exception)
        }

        // Observe memory warnings.
        let memToken = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            let mb = SystemDiagnosticsService.currentMemoryFootprintMB()
            self?.warn(.crash, String(format: "收到系统内存警告（当前内存占用 %.1f MB）", mb))
        }

        // Observe thermal state escalations.
        let thermalToken = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            let state = ProcessInfo.processInfo.thermalState
            if state == .serious || state == .critical {
                let label = state == .critical ? "严重过热" : "过热"
                self?.warn(.app, "设备进入\(label)状态，系统可能会限制性能或后台任务")
            }
        }

        // Observe clean app termination.
        let termToken = NotificationCenter.default.addObserver(
            forName: UIApplication.willTerminateNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.defaults.set(false, forKey: Keys.sessionActiveMarker)
            self?.info(.app, "应用即将正常退出")
            self?.flush()
        }

        lock.withLock {
            observerTokens.append(contentsOf: [memToken, thermalToken, termToken])
        }
    }

    private nonisolated(unsafe) static var previousUncaughtExceptionHandler: (@convention(c) (NSException) -> Void)?

    /// Records scene phase transitions to keep the abnormal-exit detector accurate.
    func recordScenePhase(_ phaseLabel: String, isActive: Bool, isBackground: Bool) {
        if isBackground {
            defaults.set(false, forKey: Keys.sessionActiveMarker)
            debug(.app, "进入后台（scenePhase=\(phaseLabel)）")
        } else if isActive {
            defaults.set(true, forKey: Keys.sessionActiveMarker)
            debug(.app, "回到前台（scenePhase=\(phaseLabel)）")
        }
    }

    private func recordUncaughtException(_ exception: NSException) {
        let timestamp = Self.formatTimestamp(Date())
        let stack = exception.callStackSymbols.prefix(24).joined(separator: "\n")
        let safeReason = Self.sanitize(exception.reason ?? "未知")
        let report = """
        时间: \(timestamp)
        异常类型: \(exception.name.rawValue)
        原因: \(safeReason)
        调用栈:
        \(stack)
        """
        let fm = FileManager.default
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        try? Data(report.utf8).write(to: lastCrashReportURL, options: .atomic)
        let line = "\(timestamp) [ERROR] [异常] 未捕获异常 \(exception.name.rawValue): \(safeReason)"
        appendLineToDisk(line)
    }

    var abnormalExitNote: String? {
        defaults.string(forKey: Keys.abnormalExitNote)
    }

    func readLastCrashReport() -> String? {
        guard let data = try? Data(contentsOf: lastCrashReportURL),
              let text = String(data: data, encoding: .utf8),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return text
    }

    var hasUnresolvedCrashOrAbnormalExit: Bool {
        readLastCrashReport() != nil || abnormalExitNote != nil
    }

    func clearCrashAndAbnormalExitMarkers() {
        defaults.removeObject(forKey: Keys.abnormalExitNote)
        try? FileManager.default.removeItem(at: lastCrashReportURL)
        notifyDidUpdate()
    }

    /// Drops a manual timestamped marker to help pinpoint bug reproduction windows.
    func writeManualMarker(note: String = "") {
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            info(.app, "🔖 手动诊断标记（用于定位复现时间点）")
        } else {
            info(.app, "🔖 手动诊断标记：\(trimmed)")
        }
    }

    // MARK: - Core Logging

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
        notifyDidUpdate()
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

    func readStoredEntries(maxLines: Int = 1500) -> [Entry] {
        readStoredLines(maxLines: maxLines).map(Self.parseLine)
    }

    static func parseLine(_ line: String) -> Entry {
        // Expected format: "<ISO8601> [<LEVEL>] [<CATEGORY>] <message>"
        let parts = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: false)
        if parts.count == 4 {
            let tsStr = String(parts[0])
            let lvlToken = String(parts[1]).trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            let catToken = String(parts[2]).trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            let msg = String(parts[3])
            if let level = Level(rawValue: lvlToken) {
                let category = Category(rawValue: catToken) ?? .app
                let date = parseTimestamp(tsStr) ?? Date()
                return Entry(
                    timestamp: date,
                    timestampString: tsStr,
                    level: level,
                    category: category,
                    message: msg,
                    rawLine: line
                )
            }
        }
        return Entry(
            timestamp: Date(),
            timestampString: "",
            level: line.contains("[ERROR]") ? .error : (line.contains("[WARN]") ? .warn : .info),
            category: .app,
            message: line,
            rawLine: line
        )
    }

    static func summarizeCounts(_ entries: [Entry]) -> LevelCounts {
        var err = 0
        var warn = 0
        var info = 0
        var debug = 0
        for e in entries {
            switch e.level {
            case .error: err += 1
            case .warn: warn += 1
            case .info: info += 1
            case .debug: debug += 1
            }
        }
        return LevelCounts(total: entries.count, error: err, warn: warn, info: info, debug: debug)
    }

    func clearLogs() {
        lock.withLock { memoryLines.removeAll() }
        ioQueue.sync {
            for url in allLogURLsNewestFirst {
                try? FileManager.default.removeItem(at: url)
            }
        }
        notifyDidUpdate()
    }

    private func notifyDidUpdate() {
        let shouldSchedule = lock.withLock { () -> Bool in
            if pendingUpdateNotification { return false }
            pendingUpdateNotification = true
            return true
        }
        guard shouldSchedule else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self else { return }
            self.lock.withLock { self.pendingUpdateNotification = false }
            NotificationCenter.default.post(name: Self.didUpdateNotification, object: self)
        }
    }

    // MARK: - Sanitization

    private static let queryStripRegex = try? NSRegularExpression(pattern: #"https?://[^\s"'<>]+"#, options: [.caseInsensitive])
    private static let cookieHeaderRegex = try? NSRegularExpression(
        pattern: #"(?i)\b((?:set-)?cookie)\s*:\s*[^\r\n"'}\]]+"#
    )
    private static let secretPairRegex = try? NSRegularExpression(
        pattern: #"(?i)\b(qttoken|sessionid|ssionid|access_token|refresh_token|token|password|passwd|secret|api_key|apikey|x-api-key|authorization|cookie)\s*([=:])\s*((?:(?:Bearer|Basic)\s+)?[^\s,;}"'&]+)"#
    )
    private static let jsonSecretRegex = try? NSRegularExpression(
        pattern: #"(?i)"([^"]*(?:token|sessionid|ssionid|password|secret|cookie|authorization|apikey|api_key|密钥|密码)[^"]*)"\s*:\s*"([^"]*)""#
    )
    private static let standaloneKeyRegex = try? NSRegularExpression(
        pattern: #"\b(sk-[A-Za-z0-9_-]{16,}|AIza[0-9A-Za-z_-]{30,}|Bearer\s+[A-Za-z0-9._-]{16,}|Basic\s+[A-Za-z0-9+/=]{12,})"#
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
        if let cookieRegex = cookieHeaderRegex {
            text = cookieRegex.stringByReplacingMatches(
                in: text,
                range: NSRange(text.startIndex..., in: text),
                withTemplate: "$1:[REDACTED]"
            )
        }
        if let pairRegex = secretPairRegex {
            text = pairRegex.stringByReplacingMatches(
                in: text,
                range: NSRange(text.startIndex..., in: text),
                withTemplate: "$1$2[REDACTED]"
            )
        }
        if let keyRegex = standaloneKeyRegex {
            text = keyRegex.stringByReplacingMatches(
                in: text,
                range: NSRange(text.startIndex..., in: text),
                withTemplate: "[REDACTED_KEY]"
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

    static func formatTimestamp(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.timeZone = .current
        f.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime, .withFractionalSeconds]
        return f.string(from: date)
    }

    private static func parseTimestamp(_ text: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime, .withFractionalSeconds]
        if let d = f.date(from: text) { return d }
        f.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime]
        return f.date(from: text)
    }

    // MARK: - Diagnostic Export (Text & Structured JSON)

    func buildDiagnosticExport(
        sourceCount: Int,
        enabledSourceCount: Int,
        bookCount: Int,
        downloadTaskCount: Int,
        webDAVSummary: String,
        telemetry: SystemDiagnosticSnapshot? = nil,
        healthChecks: [DiagnosticHealthCheckItem] = [],
        customLines: [String]? = nil
    ) -> String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.3.5"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        let osVersion = ProcessInfo.processInfo.operatingSystemVersionString
        let sizeStr = ByteCountFormatter.string(fromByteCount: totalLogBytes(), countStyle: .file)
        let modeStr = isDetailedLoggingEnabled ? "持续详细日志（开启）" : "标准日志（关闭详细）"
        let lines = customLines ?? readStoredLines()
        let entries = lines.map(Self.parseLine)
        let counts = Self.summarizeCounts(entries)

        var headerLines: [String] = [
            "=== 观页 (NovelReader) 诊断报告 ===",
            "导出时间: \(Self.formatTimestamp(Date()))",
            "应用版本: \(version) (\(build))",
            "系统环境: \(osVersion)",
            "日志模式: \(modeStr)",
            "日志统计: 共 \(lines.count) 行（ERROR \(counts.error) · WARN \(counts.warn) · INFO \(counts.info) · DEBUG \(counts.debug)）· 占用 \(sizeStr)",
            "书架书籍: \(bookCount) · 书源: \(enabledSourceCount)/\(sourceCount) 启用 · 离线队列: \(downloadTaskCount) · WebDAV: \(webDAVSummary)"
        ]

        if let t = telemetry {
            headerLines.append(
                String(
                    format: "设备与性能: %@ · 内存 %.1f MB / %.1f GB · 热状态: %@ · 低电量: %@ · 网络: %@",
                    t.deviceModel,
                    t.memoryFootprintMB,
                    t.physicalMemoryGB,
                    t.thermalStateLabel,
                    t.isLowPowerMode ? "开" : "关",
                    t.networkSummary
                )
            )
            let freeStr = ByteCountFormatter.string(fromByteCount: t.freeDiskBytes, countStyle: .file)
            let dbStr = ByteCountFormatter.string(fromByteCount: t.swiftDataStoreBytes, countStyle: .file)
            let localStr = ByteCountFormatter.string(fromByteCount: t.localBooksBytes, countStyle: .file)
            let coverStr = ByteCountFormatter.string(fromByteCount: t.coverCacheBytes, countStyle: .file)
            let audioStr = ByteCountFormatter.string(fromByteCount: t.audioCacheBytes, countStyle: .file)
            headerLines.append("存储分布: 设备剩余 \(freeStr) · 数据库 \(dbStr) · 本地藏书 \(localStr) · 封面缓存 \(coverStr) · 音频缓存 \(audioStr)")
        }

        if !healthChecks.isEmpty {
            headerLines.append("--- 环境自检结果 ---")
            for item in healthChecks {
                headerLines.append("[\(item.status.exportTag)] \(item.title): \(item.summary)")
            }
        }

        if let crash = readLastCrashReport() {
            headerLines.append("--- 最近一次未捕获异常记录 ---")
            headerLines.append(crash)
        } else if let note = abnormalExitNote {
            headerLines.append("--- 上次运行异常提示 ---")
            headerLines.append(note)
        }

        headerLines.append("=====================================")
        return (headerLines + lines).joined(separator: "\n")
    }

    struct DiagnosticJSONBundle: Codable, Sendable {
        let exportedAt: String
        let appVersion: String
        let buildNumber: String
        let osVersion: String
        let detailedLoggingEnabled: Bool
        let bookCount: Int
        let sourceCount: Int
        let enabledSourceCount: Int
        let downloadTaskCount: Int
        let webDAVSummary: String
        let telemetry: SystemDiagnosticSnapshot?
        let healthChecks: [DiagnosticHealthCheckItem]
        let lastCrashReport: String?
        let abnormalExitNote: String?
        let entries: [Entry]
    }

    func buildJSONExport(
        sourceCount: Int,
        enabledSourceCount: Int,
        bookCount: Int,
        downloadTaskCount: Int,
        webDAVSummary: String,
        telemetry: SystemDiagnosticSnapshot? = nil,
        healthChecks: [DiagnosticHealthCheckItem] = [],
        entries: [Entry]? = nil
    ) -> String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.3.5"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        let bundle = DiagnosticJSONBundle(
            exportedAt: Self.formatTimestamp(Date()),
            appVersion: version,
            buildNumber: build,
            osVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            detailedLoggingEnabled: isDetailedLoggingEnabled,
            bookCount: bookCount,
            sourceCount: sourceCount,
            enabledSourceCount: enabledSourceCount,
            downloadTaskCount: downloadTaskCount,
            webDAVSummary: webDAVSummary,
            telemetry: telemetry,
            healthChecks: healthChecks,
            lastCrashReport: readLastCrashReport(),
            abnormalExitNote: abnormalExitNote,
            entries: entries ?? readStoredEntries()
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(bundle),
              let json = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return json
    }
}
