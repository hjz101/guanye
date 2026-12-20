import Foundation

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
        if data.count >= 3, data[0] == 0xEF, data[1] == 0xBB, data[2] == 0xBF {
            if let str = String(data: data.dropFirst(3), encoding: .utf8) {
                return str
            }
        }
        if data.count >= 2 {
            if data[0] == 0xFF, data[1] == 0xFE, let str = String(data: data.dropFirst(2), encoding: .utf16LittleEndian) {
                return str
            }
            if data[0] == 0xFE, data[1] == 0xFF, let str = String(data: data.dropFirst(2), encoding: .utf16BigEndian) {
                return str
            }
        }

        // 2. Strict UTF-8
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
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

        // 3. GB18030 (superset of GBK & GB2312, covers mainstream Chinese TXT novels)
        let gb18030Encoding = CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        )
        if let gb = String(data: data, encoding: String.Encoding(rawValue: gb18030Encoding)) {
            return gb
        }

        // 4. Big5
        let big5Encoding = CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.big5.rawValue)
        )
        if let big5 = String(data: data, encoding: String.Encoding(rawValue: big5Encoding)) {
            return big5
        }

        // 5. Fallback UTF-16 / Latin1
        if let utf16 = String(data: data, encoding: .utf16) {
            return utf16
        }
        if let latin1 = String(data: data, encoding: .isoLatin1) {
            return latin1
        }

        throw BookProviderError.unsupportedEncoding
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
}
