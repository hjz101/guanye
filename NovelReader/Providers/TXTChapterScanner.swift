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
        case .chinese: #"^[\t \u3000]*(?:(?:正文(?:卷)?|VIP卷?)[\t \u3000：:]+)?(?:[☆★◆◇※=#*\-—]+[\t \u3000、.]*)?[【〔\[（(]?(?:第[零〇一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟萬廿卅0-9０-９]{1,9}[章回节卷部篇集](?:[\t \u3000：:、.\-—·•】〕\]）)]+[^\n]{0,45}|[】〕\]）)]*)?|(?:序[章言幕]?|前言|楔子|引子|尾声|终章|大结局|番外(?:[零〇一二两三四五六七八九十百千0-9０-９]{1,4})?|后记)(?:[\t \u3000：:、.\-—·•】〕\]）)]+[^\n]{0,35}|[】〕\]）)]*)?)$"#
        case .english: #"^[\t ]*(?:Chapter|Part|Volume|Book|Section)[\t ]+(?:\d+|[IVXLCDM]+)(?:[\t :.\-—]+[^\n]{0,80})?$|^(?:[\t ]*(?:Prologue|Epilogue)(?:[\t :.\-—]+[^\n]{0,60})?)$"#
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
        if rule == .automatic {
            return try scanAutomatic(text, fallbackChunkBytes: 24_000, cancellation: cancellation, timeout: timeout)
        }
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
                if matched {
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
            throw TXTRepairError.noMatches
        }
        return try materializeChapters(from: points, in: text, check: check)
    }

    /// Single-pass tiered automatic TXT chapter detector shared by import and TOC repair.
    /// Priority:
    /// 1. Standard delimited Chinese/English headings (with prose-line rejection)
    /// 2. Compact Chinese headings (`第一章重生` without space) when Tier 1 finds < 2 chapters
    /// 3. Numeric / Chinese-numeral list headings (`001 xxx`, `一、xxx`) when Tier 1 & 2 fail and median body >= 120 bytes
    /// Drops pasted empty-body TOC blocks (>= 3 consecutive headings with no body text between them).
    static func scanAutomatic(
        _ text: String,
        fallbackChunkBytes: Int = 24_000,
        cancellation: TXTScanCancellation = TXTScanCancellation(),
        timeout: TimeInterval = 10
    ) throws -> [ChapterMeta] {
        let deadline = ProcessInfo.processInfo.systemUptime + min(10, timeout)
        func check() throws {
            if cancellation.isCancelled { throw CancellationError() }
            if ProcessInfo.processInfo.systemUptime >= deadline { throw TXTRepairError.timedOut }
        }
        try check()
        if text.isEmpty {
            return [ChapterMeta(index: 0, title: "正文", byteOffset: 0, byteLength: 0)]
        }

        struct Candidate {
            let title: String
            let byteOffset: Int
            let lineEndByteOffset: Int
        }

        let tier1Regex = LocalTXTProvider.defaultHeadingRegex
        let tier2Regex = LocalTXTProvider.compactChineseHeadingRegex
        let tier3Regex = LocalTXTProvider.numericHeadingRegex

        var tier1: [Candidate] = []
        var tier2: [Candidate] = []
        var tier3: [Candidate] = []
        var byteOffset = 0
        var overflowCount = 0

        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: [.byLines, .substringNotRequired]) { _, range, enclosing, stop in
            if cancellation.isCancelled || ProcessInfo.processInfo.systemUptime >= deadline { stop = true; return }
            let enclosingBytes = text[enclosing].utf8.count
            let lineBytes = text[range].utf8.count
            defer { byteOffset += enclosingBytes }

            guard lineBytes > 0, lineBytes <= 240 else { return }
            let line = String(text[range])
            let title = line.trimmingCharacters(in: .whitespaces)
            guard !title.isEmpty, title.count <= 60, !isLikelyProseSentence(title) else { return }

            let nsRange = NSRange(location: 0, length: line.utf16.count)
            let lineEnd = byteOffset + lineBytes

            if let tier1Regex, tier1Regex.firstMatch(in: line, range: nsRange) != nil {
                if tier1.count < Self.maximumChapters {
                    tier1.append(Candidate(title: title, byteOffset: byteOffset, lineEndByteOffset: lineEnd))
                } else {
                    overflowCount += 1
                }
                return
            }

            if tier1.count < 2, title.count <= 32, let tier2Regex, tier2Regex.firstMatch(in: line, range: nsRange) != nil {
                if tier2.count < Self.maximumChapters {
                    tier2.append(Candidate(title: title, byteOffset: byteOffset, lineEndByteOffset: lineEnd))
                }
                return
            }

            if tier1.count < 2, tier2.count < 2, title.count <= 40, let tier3Regex, tier3Regex.firstMatch(in: line, range: nsRange) != nil {
                if tier3.count < Self.maximumChapters {
                    tier3.append(Candidate(title: title, byteOffset: byteOffset, lineEndByteOffset: lineEnd))
                }
            }
        }
        try check()
        guard overflowCount == 0 else { throw TXTRepairError.tooManyChapters(tier1.count + overflowCount) }

        func stripEmptyTOCBlocks(_ candidates: [Candidate]) -> [Candidate] {
            guard candidates.count >= 4 else { return candidates }
            let utf8 = text.utf8
            var isEmptyBeforeNext = [Bool](repeating: false, count: candidates.count)
            for i in 0..<(candidates.count - 1) {
                let bodyStart = candidates[i].lineEndByteOffset
                let nextStart = candidates[i + 1].byteOffset
                guard nextStart >= bodyStart else { continue }
                let sIdx = utf8.index(utf8.startIndex, offsetBy: bodyStart)
                let eIdx = utf8.index(utf8.startIndex, offsetBy: nextStart)
                let gap = utf8[sIdx..<eIdx]
                // Check if gap contains only ASCII/UTF-8 whitespace (spaces, tabs, CR, LF, full-width space \u3000)
                let hasNonWhitespace = String(decoding: gap, as: UTF8.self)
                    .contains { !$0.isWhitespace && !$0.isNewline }
                isEmptyBeforeNext[i] = !hasNonWhitespace
            }

            var filtered: [Candidate] = []
            filtered.reserveCapacity(candidates.count)
            var i = 0
            while i < candidates.count {
                if isEmptyBeforeNext[i] {
                    var runEnd = i
                    while runEnd < candidates.count, isEmptyBeforeNext[runEnd] {
                        runEnd += 1
                    }
                    let runLength = runEnd - i
                    if runLength >= 3 {
                        // Drop pasted empty-body TOC run; keep `runEnd` (first heading that has body content)
                        i = runEnd
                        continue
                    }
                }
                filtered.append(candidates[i])
                i += 1
            }
            return filtered.isEmpty ? candidates : filtered
        }

        let cleanedTier1 = stripEmptyTOCBlocks(tier1)
        let chosen: [Candidate]
        if cleanedTier1.count >= 2 {
            chosen = cleanedTier1
        } else {
            let cleanedTier2 = stripEmptyTOCBlocks(tier2)
            if cleanedTier2.count >= 2 {
                chosen = cleanedTier2
            } else if !cleanedTier1.isEmpty {
                chosen = cleanedTier1
            } else {
                let cleanedTier3 = stripEmptyTOCBlocks(tier3)
                if cleanedTier3.count >= 3, hasSubstantialChapterBodies(cleanedTier3.map { ($0.byteOffset, $0.lineEndByteOffset) }, totalBytes: text.utf8.count) {
                    chosen = cleanedTier3
                } else {
                    chosen = []
                }
            }
        }

        if chosen.isEmpty {
            return try LocalTXTProvider.splitByChunks(utf8Text: text, maxChunkBytes: fallbackChunkBytes, check: check)
        }

        let points = chosen.map { ($0.title, $0.byteOffset) }
        return try materializeChapters(from: points, in: text, check: check)
    }

    private static func isLikelyProseSentence(_ title: String) -> Bool {
        guard let first = title.first, let last = title.last else { return true }
        // Dialogue lines starting with opening quotes are prose, not headings
        if "“「『\"‘".contains(first) { return true }
        // Lines ending with Chinese period / comma / semicolon are sentences, not headings
        if "。，；".contains(last) { return true }
        // Multi-clause sentences containing both comma and sentence-ending punctuation are prose
        if title.contains("，") && (title.contains("。") || title.contains("；")) { return true }
        return false
    }

    private static func hasSubstantialChapterBodies(_ ranges: [(start: Int, lineEnd: Int)], totalBytes: Int) -> Bool {
        guard ranges.count >= 3 else { return false }
        var bodySizes: [Int] = []
        bodySizes.reserveCapacity(ranges.count)
        for i in 0..<ranges.count {
            let nextStart = i + 1 < ranges.count ? ranges[i + 1].start : totalBytes
            bodySizes.append(max(0, nextStart - ranges[i].lineEnd))
        }
        bodySizes.sort()
        let median = bodySizes[bodySizes.count / 2]
        return median >= 120
    }

    private static func materializeChapters(
        from points: [(String, Int)],
        in text: String,
        check: () throws -> Void
    ) throws -> [ChapterMeta] {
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
