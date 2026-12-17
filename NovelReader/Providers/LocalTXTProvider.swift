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

    private static let defaultHeadingRegex = try? NSRegularExpression(
        pattern: defaultHeadingPattern,
        options: [.anchorsMatchLines, .caseInsensitive]
    )

    /// Splits normalized UTF-8 text into byte-indexed ChapterMeta entries.
    static func splitChapters(utf8Text: String, fallbackChunkBytes: Int = 24_000) -> [ChapterMeta] {
        let regex = defaultHeadingRegex

        let utf8View = utf8Text.utf8
        let totalBytes = utf8View.count
        guard totalBytes > 0 else {
            return [ChapterMeta(index: 0, title: "正文", byteOffset: 0, byteLength: 0)]
        }

        let nsText = utf8Text as NSString
        let matches = regex?.matches(in: utf8Text, range: NSRange(location: 0, length: nsText.length)) ?? []

        // Convert matches to (title, utf8ByteOffset) in strictly O(N) via advancing UTF-8 cursor
        var rawPoints: [(title: String, byteOffset: Int)] = []
        rawPoints.reserveCapacity(matches.count)
        var cursorUTF8 = utf8View.startIndex
        var runningByteOffset = 0

        for match in matches {
            guard let swiftRange = Range(match.range, in: utf8Text) else { continue }
            let rawTitle = utf8Text[swiftRange].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawTitle.isEmpty, rawTitle.count <= 60 else { continue }
            let targetUTF8 = swiftRange.lowerBound.samePosition(in: utf8View) ?? utf8View.startIndex
            if targetUTF8 >= cursorUTF8 {
                runningByteOffset += utf8View.distance(from: cursorUTF8, to: targetUTF8)
            } else {
                runningByteOffset = utf8View.distance(from: utf8View.startIndex, to: targetUTF8)
            }
            cursorUTF8 = targetUTF8
            // Deduplicate consecutive matches at identical offset
            if let last = rawPoints.last, last.byteOffset == runningByteOffset { continue }
            rawPoints.append((rawTitle, runningByteOffset))
        }

        // If no chapter headings found, split cleanly on newline boundaries
        if rawPoints.isEmpty {
            return (try? splitByChunks(utf8Text: utf8Text, maxChunkBytes: fallbackChunkBytes)) ?? []
        }

        var result: [ChapterMeta] = []
        result.reserveCapacity(rawPoints.count + 1)

        // Include non-trivial preface before first heading
        if let firstOffset = rawPoints.first?.byteOffset, firstOffset > 0 {
            let prefaceIndex = utf8View.index(utf8View.startIndex, offsetBy: firstOffset)
            let prefaceStr = String(utf8Text[..<prefaceIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !prefaceStr.isEmpty {
                result.append(ChapterMeta(
                    index: 0,
                    title: "序言",
                    byteOffset: 0,
                    byteLength: firstOffset
                ))
            }
        }

        for i in 0..<rawPoints.count {
            let start = rawPoints[i].byteOffset
            let end = (i + 1 < rawPoints.count) ? rawPoints[i + 1].byteOffset : totalBytes
            let length = max(0, end - start)
            result.append(ChapterMeta(
                index: result.count,
                title: rawPoints[i].title,
                byteOffset: Int64(start),
                byteLength: length
            ))
        }

        return result
    }

    static let defaultHeadingPattern = #"^[\t \u3000]*(第[零〇一二两三四五六七八九十百千万0-9]{1,8}[章回节卷部篇集](?:[\t \u3000：:、.\-—]+[^\n]{0,40})?|(?:序[章言幕]?|楔子|引子|尾声|番外|后记)[\t \u3000：:、.\-—]*[^\n]{0,30}|Chapter[\t ]+\d+[^\n]{0,40})$"#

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
