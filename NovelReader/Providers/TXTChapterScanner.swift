import Foundation

enum TXTChapterRule: Codable, Hashable, Sendable {
    case automatic
    case chinese
    case english
    case custom(String)

    var label: String {
        switch self {
        case .automatic: "自动识别"
        case .chinese: "中文章节"
        case .english: "英文 Chapter"
        case .custom: "自定义正则"
        }
    }

    var pattern: String {
        switch self {
        case .automatic: LocalTXTProvider.defaultHeadingPattern
        case .chinese: #"^[\t \u3000]*(第[零〇一二两三四五六七八九十百千万0-9]{1,8}[章回节卷部篇集](?:[\t \u3000：:、.\-—]+[^\n]{0,40})?|(?:序[章言幕]?|楔子|引子|尾声|番外|后记)[\t \u3000：:、.\-—]*[^\n]{0,30})$"#
        case .english: #"^[\t ]*Chapter[\t ]+\d+[^\n]{0,80}$"#
        case .custom(let expression): expression
        }
    }
}

enum TXTRepairError: LocalizedError {
    case invalidRule(String)
    case noMatches
    case tooManyChapters(Int)
    case timedOut
    case stalePreview
    case unresolved
    case invalidDirectory

    var errorDescription: String? {
        switch self {
        case .invalidRule(let message): "正则表达式无效：\(message)"
        case .noMatches: "没有匹配的标题行，原目录已保留。请更换模板或规则。"
        case .tooManyChapters(let count): "匹配到 \(count) 个标题行，超出 \(TXTChapterScanner.maximumChapters) 章上限。请收紧表达式（例如锚定行首 `^第...章$`），原目录已保留。"
        case .timedOut: "扫描超过 10 秒，已停止并保留原目录。请简化表达式后重试。"
        case .stalePreview: "文件、目录、标记或阅读设置已变化，请重新预览。"
        case .unresolved: "请先明确所有疑难项的位置。"
        case .invalidDirectory: "目录与原文件不一致，无法安全定位。"
        }
    }
}

/// Shared with ICU progress callbacks, including while a single match is backtracking.
final class TXTScanCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    func cancel() { lock.withLock { cancelled = true } }
    var isCancelled: Bool { lock.withLock { cancelled } }
}

enum TXTChapterScanner {
    /// Upper bound on heading matches. A custom expression such as `.+` matches every line and
    /// would otherwise materialize millions of `@Model` rows on the MainActor (OOM / hang).
    static let maximumChapters = 10_000

    /// Patterns and candidate lines are bounded. ICU reportProgress supplies stop
    /// callbacks during a difficult match; no abandoned timeout-race task is used.
    static func scan(_ text: String, rule: TXTChapterRule, cancellation: TXTScanCancellation = TXTScanCancellation(), timeout: TimeInterval = 10) throws -> [ChapterMeta] {
        let deadline = ProcessInfo.processInfo.systemUptime + min(10, timeout)
        func check() throws {
            if cancellation.isCancelled { throw CancellationError() }
            if ProcessInfo.processInfo.systemUptime >= deadline { throw TXTRepairError.timedOut }
        }
        try check()
        let pattern = rule.pattern
        guard !pattern.isEmpty, pattern.utf16.count <= 512, pattern.rangeOfCharacter(from: .newlines) == nil else {
            throw TXTRepairError.invalidRule("请填写一行、最多 512 个字符的表达式")
        }
        let regex: NSRegularExpression
        do { regex = try NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) }
        catch { throw TXTRepairError.invalidRule(error.localizedDescription) }
        try check()
        var points: [(String, Int)] = []
        var byteOffset = 0
        var overflowCount = 0
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: [.byLines, .substringNotRequired]) { _, range, enclosing, stop in
            if cancellation.isCancelled || ProcessInfo.processInfo.systemUptime >= deadline { stop = true; return }
            let line = String(text[range])
            let title = line.trimmingCharacters(in: .whitespaces)
            // Bound heading input as well as the expression. Long prose is never
            // fed into an advanced expression as a candidate heading.
            if line.utf16.count <= 1024, !title.isEmpty {
                var matched = false
                regex.enumerateMatches(in: line, options: [.reportProgress, .reportCompletion], range: NSRange(location: 0, length: line.utf16.count)) { hit, _, regexStop in
                    if cancellation.isCancelled || ProcessInfo.processInfo.systemUptime >= deadline { regexStop.pointee = true; return }
                    if let hit, hit.range.length > 0 { matched = true; regexStop.pointee = true }
                }
                if matched, rule != .automatic || title.count <= 60 {
                    // Counting past the cap (instead of stopping) keeps the message accurate
                    // while bounding memory: only `maximumChapters` titles are ever retained.
                    if points.count < Self.maximumChapters { points.append((title, byteOffset)) }
                    else { overflowCount += 1 }
                }
            }
            byteOffset += text[enclosing].utf8.count
        }
        try check()
        guard overflowCount == 0 else { throw TXTRepairError.tooManyChapters(points.count + overflowCount) }
        if points.isEmpty {
            guard rule == .automatic else { throw TXTRepairError.noMatches }
            if text.isEmpty { return [ChapterMeta(index: 0, title: "正文", byteOffset: 0, byteLength: 0)] }
            return try LocalTXTProvider.splitByChunks(utf8Text: text, maxChunkBytes: 24_000, check: check)
        }
        var chapters: [ChapterMeta] = []
        let utf8 = text.utf8
        let totalBytes = utf8.count
        if let first = points.first, first.1 > 0,
           !String(decoding: utf8.prefix(first.1), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            chapters.append(ChapterMeta(index: 0, title: "序言", byteOffset: 0, byteLength: first.1))
        }
        for (index, point) in points.enumerated() {
            try check()
            let end = index + 1 < points.count ? points[index + 1].1 : totalBytes
            chapters.append(ChapterMeta(index: chapters.count, title: point.0, byteOffset: Int64(point.1), byteLength: end - point.1))
        }
        return chapters
    }
}
