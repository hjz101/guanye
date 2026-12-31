import Foundation
import SwiftData

enum TXTTextEncodingOption: String, CaseIterable, Identifiable, Sendable {
    case auto
    case utf8
    case gb18030
    case big5
    case utf16LE
    case utf16BE
    case shiftJIS

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return "自动识别"
        case .utf8: return "UTF-8"
        case .gb18030: return "GB18030 / GBK（简体）"
        case .big5: return "Big5（繁体）"
        case .utf16LE: return "UTF-16 LE"
        case .utf16BE: return "UTF-16 BE"
        case .shiftJIS: return "Shift-JIS（日文）"
        }
    }

    func decode(_ data: Data) throws -> String {
        if data.isEmpty { return "" }
        switch self {
        case .auto:
            return try LocalTXTProvider.decodeText(from: data)
        case .utf8:
            let body = (data.count >= 3 && data[0] == 0xEF && data[1] == 0xBB && data[2] == 0xBF) ? data.dropFirst(3) : data[...]
            if let s = String(data: body, encoding: .utf8) { return s }
            return String(decoding: body, as: UTF8.self)
        case .gb18030:
            let enc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
            if let s = String(data: data, encoding: String.Encoding(rawValue: enc)) { return s }
            throw BookProviderError.unsupportedEncoding
        case .big5:
            let enc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.big5.rawValue))
            if let s = String(data: data, encoding: String.Encoding(rawValue: enc)) { return s }
            throw BookProviderError.unsupportedEncoding
        case .utf16LE:
            let body = (data.count >= 2 && data[0] == 0xFF && data[1] == 0xFE) ? data.dropFirst(2) : data[...]
            if let s = String(data: body, encoding: .utf16LittleEndian) { return s }
            throw BookProviderError.unsupportedEncoding
        case .utf16BE:
            let body = (data.count >= 2 && data[0] == 0xFE && data[1] == 0xFF) ? data.dropFirst(2) : data[...]
            if let s = String(data: body, encoding: .utf16BigEndian) { return s }
            throw BookProviderError.unsupportedEncoding
        case .shiftJIS:
            if let s = String(data: data, encoding: .shiftJIS) { return s }
            throw BookProviderError.unsupportedEncoding
        }
    }
}

struct TXTChapterSplitCandidate: Identifiable, Sendable, Equatable {
    let id: Int
    let paragraphIndex: Int
    let utf8OffsetInChapter: Int
    let preview: String
}

struct ImportedLocalBook: Sendable {
    let bookID: UUID
    let title: String
    let author: String
    let intro: String
    let sourceType: BookSourceType
    let coverLocalPath: String?
    let chapters: [ChapterMeta]
}

/// Handles local TXT import (encoding detection, UTF-8 normalization, chapter splitting)
/// and O(1) byte-offset lazy reading for large novels.
struct LocalTXTProvider: BookContentProvider, Sendable {
    let storageRoot: URL?

    init(storageRoot: URL? = nil) {
        self.storageRoot = storageRoot
    }

    // MARK: - Encoding Detection

    static func decodeText(from data: Data) throws -> String {
        if data.isEmpty { return "" }

        // 1. BOM checks
        if data.count >= 3 {
            let b0 = data[data.startIndex]
            let b1 = data[data.index(data.startIndex, offsetBy: 1)]
            let b2 = data[data.index(data.startIndex, offsetBy: 2)]
            if b0 == 0xEF, b1 == 0xBB, b2 == 0xBF,
               let str = String(data: data.dropFirst(3), encoding: .utf8) {
                return str
            }
        }
        if data.count >= 2 {
            let b0 = data[data.startIndex]
            let b1 = data[data.index(data.startIndex, offsetBy: 1)]
            if b0 == 0xFF, b1 == 0xFE, let str = String(data: data.dropFirst(2), encoding: .utf16LittleEndian) {
                return str
            }
            if b0 == 0xFE, b1 == 0xFF, let str = String(data: data.dropFirst(2), encoding: .utf16BigEndian) {
                return str
            }
        }

        // 2. BOM-less UTF-16 zero-byte parity detection (runs before UTF-8 because ASCII UTF-16 bytes 0x00..0x7F are valid UTF-8)
        if let zeroRatioUTF16 = detectBOMLessZeroRatioUTF16Encoding(in: data),
           let decoded = String(data: data, encoding: zeroRatioUTF16) {
            return decoded
        }

        // 3. Strict UTF-8
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }

        // 4. BOM-less pure-CJK UTF-16LE/BE detection (runs before GB18030/Big5 so CJK UTF-16 isn't misdecoded as mojibake)
        if let cjkUTF16 = detectBOMLessCJKUTF16Encoding(in: data),
           let decoded = String(data: data, encoding: cjkUTF16) {
            return decoded
        }

        // Foundation's language-aware detector disambiguates Big5 from GB18030;
        // both decoders can otherwise accept the same bytes and produce mojibake.
        var detected: NSString?
        let encoding = NSString.stringEncoding(for: data, encodingOptions: [
            .suggestedEncodingsKey: [
                NSNumber(value: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))),
                NSNumber(value: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.big5.rawValue)))
            ],
            .useOnlySuggestedEncodingsKey: true,
            .allowLossyKey: false
        ], convertedString: &detected, usedLossyConversion: nil)
        if encoding != 0, let detected { return detected as String }

        // 5. GB18030 (superset of GBK & GB2312, covers mainstream Chinese TXT novels)
        let gb18030Encoding = CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        )
        if let gb = String(data: data, encoding: String.Encoding(rawValue: gb18030Encoding)) {
            return gb
        }

        // 6. Big5
        let big5Encoding = CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.big5.rawValue)
        )
        if let big5 = String(data: data, encoding: String.Encoding(rawValue: big5Encoding)) {
            return big5
        }

        // 7. Fallback UTF-16 / Latin1
        if let utf16 = String(data: data, encoding: .utf16) {
            return utf16
        }
        if let latin1 = String(data: data, encoding: .isoLatin1) {
            return latin1
        }

        throw BookProviderError.unsupportedEncoding
    }

    private static func detectBOMLessZeroRatioUTF16Encoding(in data: Data) -> String.Encoding? {
        guard data.count >= 4, data.count % 2 == 0 else { return nil }
        let sampleBytes = min(data.count, 4096) & ~1
        let pairs = sampleBytes / 2
        guard pairs >= 2 else { return nil }

        return data.withUnsafeBytes { rawBuf -> String.Encoding? in
            guard let ptr = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return nil }
            var evenZeros = 0
            var oddZeros = 0
            for i in 0..<pairs {
                if ptr[2 * i] == 0 { evenZeros += 1 }
                if ptr[2 * i + 1] == 0 { oddZeros += 1 }
            }
            let evenRatio = Double(evenZeros) / Double(pairs)
            let oddRatio = Double(oddZeros) / Double(pairs)
            if oddRatio >= 0.25 && evenRatio <= 0.02 {
                return .utf16LittleEndian
            }
            if evenRatio >= 0.25 && oddRatio <= 0.02 {
                return .utf16BigEndian
            }
            return nil
        }
    }

    private static func isLikelyBMPProseUnit(_ u: UInt16) -> Bool {
        if u == 0x0009 || u == 0x000A || u == 0x000D { return true }
        if (0x0020...0x007E).contains(u) { return true }
        if u == 0x00A0 || u == 0x00B7 { return true }
        if (0x2010...0x203F).contains(u) { return true }
        if (0x3000...0x30FF).contains(u) { return true }
        if (0x3400...0x4DBF).contains(u) { return true }
        if (0x4E00...0x9FFF).contains(u) { return true }
        if (0xF900...0xFAFF).contains(u) { return true }
        if (0xFE30...0xFE4F).contains(u) { return true }
        if (0xFF01...0xFF65).contains(u) { return true }
        return false
    }

    private static func detectBOMLessCJKUTF16Encoding(in data: Data) -> String.Encoding? {
        guard data.count >= 4, data.count % 2 == 0 else { return nil }
        let sampleBytes = min(data.count, 4096) & ~1
        let units = sampleBytes / 2
        guard units >= 2 else { return nil }

        return data.withUnsafeBytes { rawBuf -> String.Encoding? in
            guard let ptr = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return nil }
            var hasC0Byte = false
            for idx in 0..<sampleBytes {
                let b = ptr[idx]
                if b < 0x20 && b != 0x09 && b != 0x0A && b != 0x0D {
                    hasC0Byte = true
                    break
                }
            }

            func score(littleEndian: Bool) -> (ratio: Double, invalid: Int, hasUTF16Signal: Bool) {
                var valid = 0
                var invalid = 0
                var checked = 0
                var asciiPairCJK = 0
                var i = 0
                while i < units {
                    let b0 = ptr[2 * i]
                    let b1 = ptr[2 * i + 1]
                    let u: UInt16 = littleEndian
                        ? (UInt16(b0) | (UInt16(b1) << 8))
                        : ((UInt16(b0) << 8) | UInt16(b1))
                    if (0xD800...0xDBFF).contains(u) {
                        if i + 1 < units {
                            let c0 = ptr[2 * (i + 1)]
                            let c1 = ptr[2 * (i + 1) + 1]
                            let u2: UInt16 = littleEndian
                                ? (UInt16(c0) | (UInt16(c1) << 8))
                                : ((UInt16(c0) << 8) | UInt16(c1))
                            if (0xDC00...0xDFFF).contains(u2) {
                                valid += 2
                                checked += 2
                                i += 2
                                continue
                            } else {
                                invalid += 1
                                checked += 1
                                i += 1
                                continue
                            }
                        } else {
                            if sampleBytes == data.count {
                                invalid += 1
                                checked += 1
                            }
                            break
                        }
                    }
                    if (0xDC00...0xDFFF).contains(u)
                        || (u < 0x0020 && u != 0x0009 && u != 0x000A && u != 0x000D)
                        || (0x007F...0x009F).contains(u)
                        || u >= 0xFFFE {
                        invalid += 1
                        checked += 1
                        i += 1
                        continue
                    }
                    checked += 1
                    if isLikelyBMPProseUnit(u) {
                        valid += 1
                        if (0x3000...0x9FFF).contains(u) && b0 < 0x80 && b1 < 0x80 {
                            asciiPairCJK += 1
                        }
                    }
                    i += 1
                }
                let ratio = checked > 0 ? Double(valid) / Double(checked) : 0.0
                let signal = hasC0Byte || (checked >= 2 && asciiPairCJK * 4 >= checked)
                return (ratio, invalid, signal)
            }

            let le = score(littleEndian: true)
            let be = score(littleEndian: false)
            if le.invalid == 0 && le.hasUTF16Signal && le.ratio >= 0.85 && le.ratio > be.ratio + 0.20 {
                return .utf16LittleEndian
            }
            if be.invalid == 0 && be.hasUTF16Signal && be.ratio >= 0.85 && be.ratio > le.ratio + 0.20 {
                return .utf16BigEndian
            }
            return nil
        }
    }

    // MARK: - Import & Chapter Splitting

    func importFile(from sourceURL: URL, bookID: UUID = UUID()) throws -> ImportedLocalBook {
        let didAccess = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didAccess { sourceURL.stopAccessingSecurityScopedResource() }
        }

        var imported = false
        defer {
            if !imported {
                LocalFileStorage.deleteBookFiles(for: bookID, root: storageRoot)
            }
        }

        // Release rawData and intermediate strings promptly before chapter splitting to curb peak RAM.
        let normalized: String = try {
            let rawData = try Data(contentsOf: sourceURL, options: .mappedIfSafe)
            let decoded = try Self.decodeText(from: rawData)
            if decoded.contains("\r") {
                return decoded
                    .replacingOccurrences(of: "\r\n", with: "\n")
                    .replacingOccurrences(of: "\r", with: "\n")
            }
            return decoded
        }()

        _ = try LocalFileStorage.bookDirectory(for: bookID, root: storageRoot)
        // Preserve raw source bytes so users can switch GBK/Big5/UTF-16 encoding later without re-importing.
        let rawBackupURL = LocalFileStorage.originalTXTRawURL(for: bookID, root: storageRoot)
        if FileManager.default.fileExists(atPath: rawBackupURL.path) {
            try? FileManager.default.removeItem(at: rawBackupURL)
        }
        try? FileManager.default.copyItem(at: sourceURL, to: rawBackupURL)

        let targetURL = LocalFileStorage.normalizedTXTURL(for: bookID, root: storageRoot)
        let writtenByteCount: Int64 = try {
            guard let utf8Data = normalized.data(using: .utf8) else {
                throw BookProviderError.unsupportedEncoding
            }
            try utf8Data.write(to: targetURL, options: .atomic)
            return Int64(utf8Data.count)
        }()

        let chapters = Self.splitChapters(utf8Text: normalized)
        let fileNameTitle = sourceURL.deletingPathExtension().lastPathComponent
        let title = fileNameTitle.isEmpty ? "未命名小说" : fileNameTitle
        imported = true

        return ImportedLocalBook(
            bookID: bookID,
            title: title,
            author: "本地导入",
            intro: "共 \(chapters.count) 章 · \(ByteCountFormatter.string(fromByteCount: writtenByteCount, countStyle: .file))",
            sourceType: .localTXT,
            coverLocalPath: nil,
            chapters: chapters
        )
    }

    /// High-precision primary Chinese/English novel heading pattern (with required delimiter, opening bracket, or standalone).
    static let defaultHeadingPattern = #"^[\t \u3000]*(?:(?:正文(?:卷)?|VIP卷?|番外卷?|作品相关)[\t \u3000：:·•\-—]+)?(?:[☆★◆◇■□●○※=#*\-—~·•]+[\t \u3000、.]*)?[【〔\[（(]?[\t \u3000]*(?:(?:(?:第[\t \u3000]*[零〇一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟萬廿卅0-9０-９]{1,9}[\t \u3000]*[卷部篇集]|卷[\t \u3000]*[零〇一二两三四五六七八九十百千0-9０-９]{1,4})(?:[\t \u3000：:、.\-—·•]+[^\n]{0,24})?[\t \u3000]+)?第[\t \u3000]*[零〇一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟萬廿卅0-9０-９]{1,9}[\t \u3000]*[章回节卷部篇集话](?:[\t \u3000：:、.\-—·•】〕\]）)（(【〔\[《「『]+[^\n]{0,48}|[】〕\]）)]*)?|(?:序[章言幕]?|前言|楔子|引子|尾声|终章|大结局|后记|完本感言|番外(?:[零〇一二两三四五六七八九十百千0-9０-９]{1,4})?|卷[\t \u3000]*[零〇一二两三四五六七八九十百千0-9０-９]{1,4}|[上中下][篇卷部])(?:[\t \u3000：:、.\-—·•】〕\]）)（(【〔\[《「『]+[^\n]{1,35}|[】〕\]）)]*)?|(?:Chapter|Part|Volume|Book|Section)[\t ]+(?:\d+|[IVXLCDM]+)(?:[\t :.\-—]+[^\n]{0,45})?|(?:Prologue|Epilogue)(?:[\t :.\-—]+[^\n]{0,40})?)$"#

    /// Matches chapter-level headings (`第X章/回/节/话/集` or `Chapter N`) to distinguish real chapters
    /// from volume-only / frontmatter headers so volume lines never shadow Tier 2 / Tier 3 chapter detection.
    static let chapterLevelIndicatorRegex = try? NSRegularExpression(
        pattern: #"(?:第[\t \u3000]*[零〇一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟萬廿卅0-9０-９]{1,9}[\t \u3000]*[章回节话集]|Chapter[\t ]+(?:\d+|[IVXLCDM]+))"#,
        options: [.caseInsensitive]
    )

    /// Tier-2 compact Chinese heading pattern (`第一章重生` without space/delimiter), activated when Tier 1 finds < 2 chapter-level headings.
    static let compactChineseHeadingPattern = #"^[\t \u3000]*[【〔\[（(]?第[\t \u3000]*[零〇一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟萬廿卅0-9０-９]{1,9}[\t \u3000]*[章回节话集][^\n]{1,32}$"#

    /// Tier-3 numeric / Chinese-numeral heading pattern (`001 初遇`, `1、启程`, `（一）开端`),
    /// only used when Tier 1 & Tier 2 fail AND median chapter body length confirms real chapters.
    static let numericHeadingPattern = #"^[\t \u3000]*(?:[【〔\[（(][\t \u3000]*(?:\d{1,5}|[零〇一二两三四五六七八九十百千]{1,6})[\t \u3000]*[】〕\]）)][\t \u3000：:、.\-—·•]*[^\n]{0,36}|(?:\d{1,5}|[零〇一二两三四五六七八九十百千]{1,6})(?:[\t \u3000]*[、.．:：\-—]|[\t \u3000]+)[^\n]{1,36})$"#

    static let defaultHeadingRegex = try? NSRegularExpression(
        pattern: defaultHeadingPattern,
        options: [.caseInsensitive]
    )
    static let compactChineseHeadingRegex = try? NSRegularExpression(
        pattern: compactChineseHeadingPattern,
        options: [.caseInsensitive]
    )
    static let numericHeadingRegex = try? NSRegularExpression(
        pattern: numericHeadingPattern,
        options: [.caseInsensitive]
    )

    /// Splits normalized UTF-8 text into byte-indexed ChapterMeta entries using tiered rule selection.
    static func splitChapters(utf8Text: String, fallbackChunkBytes: Int = 24_000) -> [ChapterMeta] {
        (try? TXTChapterScanner.scanAutomatic(utf8Text, fallbackChunkBytes: fallbackChunkBytes)) ?? []
    }

    static func splitByChunks(utf8Text: String, maxChunkBytes: Int, check: () throws -> Void = {}) throws -> [ChapterMeta] {
        let utf8 = utf8Text.utf8
        let totalBytes = utf8.count
        var chapters: [ChapterMeta] = []
        var cursor = utf8.startIndex
        var byteCursor = 0

        while cursor < utf8.endIndex {
            try check()
            let remaining = totalBytes - byteCursor
            if remaining <= maxChunkBytes {
                chapters.append(ChapterMeta(
                    index: chapters.count,
                    title: chapters.isEmpty ? "正文" : "第 \(chapters.count + 1) 节",
                    byteOffset: Int64(byteCursor),
                    byteLength: remaining
                ))
                break
            }

            let targetEnd = utf8.index(cursor, offsetBy: maxChunkBytes)
            // Walk back to nearest newline so we don't cut mid-character or mid-paragraph
            var splitIndex = targetEnd
            while splitIndex > cursor {
                let prev = utf8.index(before: splitIndex)
                if utf8[prev] == UInt8(ascii: "\n") {
                    break
                }
                splitIndex = prev
            }
            if splitIndex == cursor {
                // No newline in chunk; align to valid UTF-8 scalar boundary
                splitIndex = targetEnd
                while splitIndex < utf8.endIndex, (utf8[splitIndex] & 0xC0) == 0x80 {
                    splitIndex = utf8.index(after: splitIndex)
                }
            }

            let length = utf8.distance(from: cursor, to: splitIndex)
            chapters.append(ChapterMeta(
                index: chapters.count,
                title: "第 \(chapters.count + 1) 节",
                byteOffset: Int64(byteCursor),
                byteLength: length
            ))
            byteCursor += length
            cursor = splitIndex
        }

        return chapters
    }

    // MARK: - BookContentProvider

    func fetchChapters(for book: BookDescriptor) async throws -> [ChapterMeta] {
        let fileURL = LocalFileStorage.normalizedTXTURL(for: book.id, root: storageRoot)
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw BookProviderError.fileNotFound(fileURL.lastPathComponent)
        }
        let text = try String(contentsOf: fileURL, encoding: .utf8)
        if let rule = book.txtChapterRule { return try TXTChapterScanner.scan(text, rule: rule) }
        return Self.splitChapters(utf8Text: text)
    }

    func fetchContent(for book: BookDescriptor, chapter: ChapterMeta) async throws -> String {
        let fileURL = LocalFileStorage.normalizedTXTURL(for: book.id, root: storageRoot)
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw BookProviderError.fileNotFound(fileURL.lastPathComponent)
        }
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }

        try handle.seek(toOffset: UInt64(max(0, chapter.byteOffset)))
        let data = try handle.read(upToCount: max(0, chapter.byteLength)) ?? Data()
        let raw = String(data: data, encoding: .utf8) ?? ""
        return Self.cleanChapterBody(raw, title: chapter.title)
    }

    /// Removes a duplicated leading title line from chapter body so CoreText displays the title once.
    static func cleanChapterBody(_ raw: String, title: String) -> String {
        var lines = raw.components(separatedBy: "\n")
        while let first = lines.first, first.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.removeFirst()
        }
        if let first = lines.first, first.trimmingCharacters(in: .whitespaces) == title.trimmingCharacters(in: .whitespaces) {
            lines.removeFirst()
        }
        let cleaned = lines
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        return cleaned.isEmpty ? raw.trimmingCharacters(in: .whitespacesAndNewlines) : cleaned
    }

    // MARK: - Encoding Re-decode & Manual Chapter Merge / Split

    /// Decodes a short sample (first ~2 KB) of a TXT file with a chosen encoding for live mojibake preview.
    static func previewDecodedSnippet(
        from fileURL: URL,
        encoding: TXTTextEncodingOption,
        maxBytes: Int = 2048
    ) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return nil }
        defer { try? handle.close() }
        guard let sample = try? handle.read(upToCount: maxBytes), !sample.isEmpty else { return nil }
        for trim in 0...min(3, max(0, sample.count - 1)) {
            let slice = trim == 0 ? sample : sample.dropLast(trim)
            if let decoded = try? encoding.decode(Data(slice)), !decoded.isEmpty {
                return decoded
                    .replacingOccurrences(of: "\r\n", with: "\n")
                    .replacingOccurrences(of: "\r", with: "\n")
            }
        }
        return nil
    }

    /// Re-decodes a local TXT book from its preserved `original.raw` (or an explicitly picked source file)
    /// using the selected encoding, writes normalized UTF-8 `book.txt`, and rebuilds chapters safely.
    @MainActor
    static func redecodeTXTBook(
        _ book: Book,
        encoding: TXTTextEncodingOption,
        externalSourceURL: URL? = nil,
        modelContext: ModelContext,
        player: TTSPlayer? = nil,
        storageRoot: URL? = nil
    ) throws -> Int {
        guard book.sourceType == .localTXT else { throw BookProviderError.unsupportedEncoding }
        let fm = FileManager.default
        let rawURL = LocalFileStorage.originalTXTRawURL(for: book.id, root: storageRoot)
        let normalizedURL = LocalFileStorage.normalizedTXTURL(for: book.id, root: storageRoot)

        let sourceURL: URL
        if let external = externalSourceURL {
            let accessed = external.startAccessingSecurityScopedResource()
            defer { if accessed { external.stopAccessingSecurityScopedResource() } }
            _ = try LocalFileStorage.bookDirectory(for: book.id, root: storageRoot)
            if fm.fileExists(atPath: rawURL.path) {
                try? fm.removeItem(at: rawURL)
            }
            try fm.copyItem(at: external, to: rawURL)
            sourceURL = rawURL
        } else if fm.fileExists(atPath: rawURL.path) {
            sourceURL = rawURL
        } else if fm.fileExists(atPath: normalizedURL.path) {
            sourceURL = normalizedURL
        } else {
            throw BookProviderError.fileNotFound(normalizedURL.lastPathComponent)
        }

        let rawData = try Data(contentsOf: sourceURL, options: .mappedIfSafe)
        let decoded = try encoding.decode(rawData)
        let normalized = decoded.contains("\r")
            ? decoded.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            : decoded
        guard let utf8Data = normalized.data(using: .utf8) else {
            throw BookProviderError.unsupportedEncoding
        }

        try utf8Data.write(to: normalizedURL, options: .atomic)
        let rule = book.txtChapterConfiguration?.rule ?? .automatic
        let newMetas = try TXTChapterScanner.scan(normalized, rule: rule)
        try applyManualChapterStructure(newMetas, to: book, modelContext: modelContext, player: player)
        return newMetas.count
    }

    /// Pure helper: merges chapter at `index` into `index - 1`, preserving contiguous byte coverage.
    static func mergeChapterWithPrevious(in chapters: [ChapterMeta], at index: Int) -> [ChapterMeta]? {
        guard index > 0, index < chapters.count else { return nil }
        var updated = chapters
        let prev = updated[index - 1]
        let curr = updated[index]
        let mergedEnd = max(prev.byteOffset + Int64(prev.byteLength), curr.byteOffset + Int64(curr.byteLength))
        let mergedLength = max(0, Int(mergedEnd - prev.byteOffset))
        updated[index - 1] = ChapterMeta(
            index: prev.index,
            title: prev.title,
            url: prev.url,
            byteOffset: prev.byteOffset,
            byteLength: mergedLength
        )
        updated.remove(at: index)
        return updated.enumerated().map { idx, ch in
            ChapterMeta(index: idx, title: ch.title, url: ch.url, byteOffset: ch.byteOffset, byteLength: ch.byteLength)
        }
    }

    /// Pure helper: splits chapter at `chapterIndex` at `utf8OffsetInChapter` bytes from its start.
    static func splitChapter(
        in chapters: [ChapterMeta],
        at chapterIndex: Int,
        utf8OffsetInChapter: Int,
        newChapterTitle: String
    ) -> [ChapterMeta]? {
        guard chapters.indices.contains(chapterIndex) else { return nil }
        let target = chapters[chapterIndex]
        guard utf8OffsetInChapter > 0, utf8OffsetInChapter < target.byteLength else { return nil }

        let trimmedTitle = newChapterTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = trimmedTitle.isEmpty ? "第 \(chapterIndex + 2) 章" : trimmedTitle

        let firstHalf = ChapterMeta(
            index: chapterIndex,
            title: target.title,
            url: target.url,
            byteOffset: target.byteOffset,
            byteLength: utf8OffsetInChapter
        )
        let secondHalf = ChapterMeta(
            index: chapterIndex + 1,
            title: finalTitle,
            url: target.url,
            byteOffset: target.byteOffset + Int64(utf8OffsetInChapter),
            byteLength: target.byteLength - utf8OffsetInChapter
        )

        var updated = chapters
        updated[chapterIndex] = firstHalf
        updated.insert(secondHalf, at: chapterIndex + 1)
        return updated.enumerated().map { idx, ch in
            ChapterMeta(index: idx, title: ch.title, url: ch.url, byteOffset: ch.byteOffset, byteLength: ch.byteLength)
        }
    }

    /// Extracts paragraph split candidates inside a single chapter along with exact UTF-8 byte offsets.
    static func paragraphSplitCandidates(
        for chapter: ChapterMeta,
        bookID: UUID,
        root: URL? = nil
    ) -> [TXTChapterSplitCandidate] {
        let fileURL = LocalFileStorage.normalizedTXTURL(for: bookID, root: root)
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return [] }
        defer { try? handle.close() }
        do {
            try handle.seek(toOffset: UInt64(max(0, chapter.byteOffset)))
            guard let data = try handle.read(upToCount: max(0, chapter.byteLength)),
                  let text = String(data: data, encoding: .utf8) else { return [] }
            var results: [TXTChapterSplitCandidate] = []
            var byteCursor = 0
            var paraIdx = 0
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            for (lineIndex, rawLine) in lines.enumerated() {
                let lineStr = String(rawLine)
                let trimmed = lineStr.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    if byteCursor > 0 && byteCursor < data.count {
                        results.append(TXTChapterSplitCandidate(
                            id: byteCursor,
                            paragraphIndex: paraIdx,
                            utf8OffsetInChapter: byteCursor,
                            preview: String(trimmed.prefix(48))
                        ))
                    }
                    paraIdx += 1
                }
                byteCursor += lineStr.utf8.count
                if lineIndex < lines.count - 1 {
                    byteCursor += 1
                }
            }
            return results
        } catch {
            return []
        }
    }

    @MainActor
    static func applyManualChapterStructure(
        _ newMetas: [ChapterMeta],
        to book: Book,
        modelContext: ModelContext,
        player: TTSPlayer? = nil
    ) throws {
        guard !newMetas.isEmpty else { throw TXTRepairError.invalidDirectory }
        if player?.activeBook?.id == book.id { player?.stop() }
        TXTReaderInvalidation.prepare(bookID: book.id)
        defer { TXTReaderInvalidation.reload(bookID: book.id) }

        let oldChapters = book.chapters
        let replacement = newMetas.map {
            Chapter(index: $0.index, title: $0.title, byteOffset: $0.byteOffset, byteLength: $0.byteLength, book: book)
        }
        replacement.forEach { modelContext.insert($0) }
        book.chapters = replacement
        oldChapters.forEach { modelContext.delete($0) }
        book.totalChapters = replacement.count
        book.currentChapterIndex = min(max(0, book.currentChapterIndex), max(0, replacement.count - 1))
        let existingRule = book.txtChapterConfiguration?.rule ?? .automatic
        book.txtChapterConfigurationData = try JSONEncoder().encode(
            TXTChapterConfiguration(rule: existingRule, revision: UUID())
        )
        try modelContext.save()
    }
}
