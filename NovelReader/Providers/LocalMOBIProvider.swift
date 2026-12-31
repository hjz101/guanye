import Foundation
import UIKit

/// Pure-Swift native parser & importer for DRM-free Kindle MOBI, AZW3 (KF8), AZW, and PRC ebooks.
///
/// Parses PalmDB containers, PalmDOC LZ77 decompression, MOBI/KF8 combo (`BOUNDARY`) records,
/// EXTH metadata (title, author, description, cover image), and HTML chapter structure, then
/// packages the result into a clean sandboxed local EPUB so every reader, TTS, AI companion,
/// backup, and sync feature works natively with zero format fragmentation.
struct LocalMOBIProvider: Sendable {
    let storageRoot: URL?

    init(storageRoot: URL? = nil) {
        self.storageRoot = storageRoot
    }

    enum MOBIError: LocalizedError {
        case invalidHeader(String)
        case drmProtected
        case unsupportedCompression(UInt16)
        case emptyContent

        var errorDescription: String? {
            switch self {
            case .invalidHeader(let detail):
                return "无法解析 MOBI / AZW3 文件：\(detail)"
            case .drmProtected:
                return "该 Kindle 电子书受 DRM 加密保护，请先解除 DRM 后再导入"
            case .unsupportedCompression(let code):
                return "该文件使用了暂不支持的压缩方式（\(code)，如 HuffCDIC），建议用 Calibre 转为 EPUB 后导入"
            case .emptyContent:
                return "未能从该 MOBI / AZW3 文件中提取到正文内容"
            }
        }
    }

    struct ParsedMOBIBook: Sendable {
        let title: String
        let author: String
        let intro: String
        let chapters: [BookExportService.ExportChapter]
        let coverJPEGData: Data?
    }

    // MARK: - Public Import Entry

    func importFile(from sourceURL: URL, bookID: UUID = UUID()) throws -> ImportedLocalBook {
        let didAccess = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didAccess { sourceURL.stopAccessingSecurityScopedResource() }
        }

        let fileSize = (try? sourceURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard fileSize <= 128 * 1024 * 1024 else {
            throw BookProviderError.invalidEPUB("MOBI/AZW3 文件超过 128 MB 安全导入上限")
        }
        let fileData = try Data(contentsOf: sourceURL, options: .mappedIfSafe)
        let fallbackTitle = sourceURL.deletingPathExtension().lastPathComponent
        let parsed = try Self.parse(data: fileData, fallbackTitle: fallbackTitle)

        let epubURL = try BookExportService.exportEPUB(
            title: parsed.title,
            author: parsed.author,
            intro: parsed.intro,
            chapters: parsed.chapters,
            coverJPEGData: parsed.coverJPEGData,
            options: BookExportService.DeluxeEPUBOptions(
                typography: .classicSong,
                includeTitlePage: true,
                includeNotesAppendix: false,
                groupVolumesInTOC: true,
                replaceRules: [],
                notes: []
            )
        )
        defer { try? FileManager.default.removeItem(at: epubURL) }

        let imported = try LocalEPUBProvider(storageRoot: storageRoot).importFile(from: epubURL, bookID: bookID)
        return ImportedLocalBook(
            bookID: imported.bookID,
            title: parsed.title,
            author: parsed.author,
            intro: parsed.intro.isEmpty ? imported.intro : parsed.intro,
            sourceType: .localEPUB,
            coverLocalPath: imported.coverLocalPath,
            chapters: imported.chapters
        )
    }

    // MARK: - Pure Binary Parser

    static func parse(data: Data, fallbackTitle: String = "未命名电子书") throws -> ParsedMOBIBook {
        guard data.count >= 86 else {
            throw MOBIError.invalidHeader("文件过小或已损坏")
        }

        // 1. PalmDB header
        let pdbNameData = data.subdata(in: 0..<32)
        let pdbName = String(data: pdbNameData.prefix(while: { $0 != 0 }), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let pdbType = String(data: data.subdata(in: 60..<64), encoding: .ascii) ?? ""
        let pdbCreator = String(data: data.subdata(in: 64..<68), encoding: .ascii) ?? ""
        guard (pdbType == "BOOK" && pdbCreator == "MOBI") || (pdbType == "TEXt" && pdbCreator == "REAd") else {
            throw MOBIError.invalidHeader("非标准 PalmDB MOBI/AZW3 头部（\(pdbType)/\(pdbCreator)）")
        }

        let recordCount = Int(readUInt16BE(data, at: 76) ?? 0)
        guard recordCount >= 2, recordCount <= 100_000 else {
            throw MOBIError.invalidHeader("记录数量异常（\(recordCount)）")
        }
        let recordTableEnd = 78 + recordCount * 8
        guard recordTableEnd <= data.count else {
            throw MOBIError.invalidHeader("记录索引表截断")
        }

        var offsets: [Int] = []
        offsets.reserveCapacity(recordCount)
        for i in 0..<recordCount {
            let off = Int(readUInt32BE(data, at: 78 + i * 8) ?? 0)
            guard off >= 0, off <= data.count else {
                throw MOBIError.invalidHeader("记录偏移越界")
            }
            offsets.append(off)
        }

        func recordSlice(at index: Int) -> Data? {
            guard index >= 0, index < offsets.count else { return nil }
            let start = offsets[index]
            let end = (index + 1 < offsets.count) ? offsets[index + 1] : data.count
            guard start <= end, end <= data.count else { return nil }
            return data.subdata(in: start..<end)
        }

        // Check for combo MOBI+KF8 BOUNDARY marker and prefer clean KF8 section when usable
        var headerRecordIndex = 0
        let boundaryMagic = Data("BOUNDARY".utf8)
        for idx in 1..<min(recordCount - 1, 2048) {
            if let rec = recordSlice(at: idx), rec == boundaryMagic,
               let kf8Header = recordSlice(at: idx + 1),
               kf8Header.count >= 132,
               String(data: kf8Header.subdata(in: 16..<20), encoding: .ascii) == "MOBI" {
                let kf8Compression = readUInt16BE(kf8Header, at: 0) ?? 0
                let kf8Encryption = readUInt16BE(kf8Header, at: 12) ?? 0
                if kf8Encryption == 0 && (kf8Compression == 1 || kf8Compression == 2) {
                    headerRecordIndex = idx + 1
                }
                break
            }
        }

        guard let record0 = recordSlice(at: headerRecordIndex), record0.count >= 16 else {
            throw MOBIError.invalidHeader("缺少 Record 0 头信息")
        }

        // 2. PalmDOC header (bytes 0..<16 of header record)
        let compression = readUInt16BE(record0, at: 0) ?? 0
        let textRecordCount = Int(readUInt16BE(record0, at: 8) ?? 0)
        let encryptionType = readUInt16BE(record0, at: 12) ?? 0

        if encryptionType != 0 {
            throw MOBIError.drmProtected
        }
        guard compression == 1 || compression == 2 else {
            throw MOBIError.unsupportedCompression(compression)
        }
        guard textRecordCount >= 1 else {
            throw MOBIError.emptyContent
        }

        // 3. MOBI header (optional for pure PalmDOC, present for MOBI/AZW3)
        var textEncodingCode: UInt32 = 65001
        var fullName: String? = nil
        var firstImageIndex: Int? = nil
        var extraDataFlags: UInt16 = 0
        var exthTitle: String? = nil
        var exthAuthor: String? = nil
        var exthDescription: String? = nil
        var coverOffset: Int? = nil

        if record0.count >= 132,
           String(data: record0.subdata(in: 16..<20), encoding: .ascii) == "MOBI" {
            let mobiHeaderLen = Int(readUInt32BE(record0, at: 20) ?? 0)
            textEncodingCode = readUInt32BE(record0, at: 28) ?? 65001

            if let fnOffset = readUInt32BE(record0, at: 84).map(Int.init),
               let fnLen = readUInt32BE(record0, at: 88).map(Int.init),
               fnLen > 0, fnOffset >= 0, fnOffset + fnLen <= record0.count {
                fullName = decodeString(record0.subdata(in: fnOffset..<(fnOffset + fnLen)), encodingCode: textEncodingCode)
            }

            if let imgIdx = readUInt32BE(record0, at: 108), imgIdx != 0xFFFFFFFF {
                firstImageIndex = Int(imgIdx)
            }

            if mobiHeaderLen >= 228, record0.count >= 244 {
                extraDataFlags = readUInt16BE(record0, at: 242) ?? 0
            }

            let exthFlags = readUInt32BE(record0, at: 128) ?? 0
            let exthStart = 16 + mobiHeaderLen
            if (exthFlags & 0x40) != 0,
               exthStart + 12 <= record0.count,
               String(data: record0.subdata(in: exthStart..<(exthStart + 4)), encoding: .ascii) == "EXTH" {
                let exthCount = Int(readUInt32BE(record0, at: exthStart + 8) ?? 0)
                var cursor = exthStart + 12
                for _ in 0..<min(exthCount, 256) {
                    guard cursor + 8 <= record0.count else { break }
                    let recType = readUInt32BE(record0, at: cursor) ?? 0
                    let recLen = Int(readUInt32BE(record0, at: cursor + 4) ?? 0)
                    guard recLen >= 8, cursor + recLen <= record0.count else { break }
                    let payload = record0.subdata(in: (cursor + 8)..<(cursor + recLen))
                    switch recType {
                    case 100:
                        if let author = decodeString(payload, encodingCode: textEncodingCode), !author.isEmpty {
                            exthAuthor = exthAuthor.map { "\($0)、\(author)" } ?? author
                        }
                    case 103:
                        if let desc = decodeString(payload, encodingCode: textEncodingCode), !desc.isEmpty {
                            exthDescription = stripHTMLToPlainText(desc)
                        }
                    case 503:
                        if let t = decodeString(payload, encodingCode: textEncodingCode), !t.isEmpty {
                            exthTitle = t
                        }
                    case 201:
                        if payload.count >= 4, let off = readUInt32BE(payload, at: 0), off != 0xFFFFFFFF {
                            coverOffset = Int(off)
                        }
                    case 202:
                        if coverOffset == nil, payload.count >= 4, let off = readUInt32BE(payload, at: 0), off != 0xFFFFFFFF {
                            coverOffset = Int(off)
                        }
                    default:
                        break
                    }
                    cursor += recLen
                }
            }
        }

        // 4. Decompress text records
        var rawTextData = Data()
        let firstTextIdx = headerRecordIndex + 1
        let lastTextIdx = min(recordCount - 1, headerRecordIndex + textRecordCount)
        guard firstTextIdx <= lastTextIdx else {
            throw MOBIError.emptyContent
        }
        // Bound total decompressed size at 64 MB to protect mobile RAM from malformed inputs.
        let maxDecompressedBytes = 64 * 1024 * 1024
        for idx in firstTextIdx...lastTextIdx {
            let remainingBudget = maxDecompressedBytes - rawTextData.count
            guard remainingBudget > 0 else { break }
            guard let rec = recordSlice(at: idx) else { continue }
            let trimmed = stripTrailingEntries(rec, extraDataFlags: extraDataFlags)
            let chunk: Data = (compression == 2)
                ? decompressPalmDOC(trimmed, maxOutputBytes: remainingBudget)
                : trimmed.prefix(remainingBudget)
            rawTextData.append(chunk)
            if rawTextData.count >= maxDecompressedBytes {
                break
            }
        }

        guard let decodedHTML = decodeString(rawTextData, encodingCode: textEncodingCode),
              !decodedHTML.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw MOBIError.emptyContent
        }

        // 5. Extract embedded cover image (if present)
        var coverJPEG: Data? = nil
        if let firstImg = firstImageIndex {
            let targetImgIdx = firstImg + (coverOffset ?? 0)
            let imgRecordIndex = headerRecordIndex == 0 ? targetImgIdx : targetImgIdx
            if let imgRec = recordSlice(at: imgRecordIndex) ?? recordSlice(at: firstImg) {
                coverJPEG = normalizeCoverJPEGData(imgRec)
            }
        }

        // 6. Split HTML into chapters
        let resolvedTitle = [exthTitle, fullName, pdbName, fallbackTitle]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? "未命名电子书"
        let resolvedAuthor = exthAuthor?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmptyOrFallback("Kindle 导入") ?? "Kindle 导入"
        let resolvedIntro = exthDescription?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let chapters = extractChapters(fromHTML: decodedHTML, fallbackBookTitle: resolvedTitle)
        guard !chapters.isEmpty else {
            throw MOBIError.emptyContent
        }

        return ParsedMOBIBook(
            title: resolvedTitle,
            author: resolvedAuthor,
            intro: resolvedIntro,
            chapters: chapters,
            coverJPEGData: coverJPEG
        )
    }

    // MARK: - PalmDOC LZ77 Decompression & Trailing Entry Stripping

    static func decompressPalmDOC(_ input: Data, maxOutputBytes: Int = 64 * 1024 * 1024) -> Data {
        guard !input.isEmpty, maxOutputBytes > 0 else { return Data() }
        var output = Data()
        output.reserveCapacity(min(min(input.count * 2, 16_384), maxOutputBytes))

        input.withUnsafeBytes { rawBuf in
            guard let ptr = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return }
            var i = 0
            let n = rawBuf.count

            while i < n && output.count < maxOutputBytes {
                let b = ptr[i]
                i += 1
                if b == 0x00 || (b >= 0x09 && b <= 0x7F) {
                    output.append(b)
                } else if b >= 0x01 && b <= 0x08 {
                    let count = min(min(Int(b), n - i), maxOutputBytes - output.count)
                    if count > 0 {
                        output.append(ptr + i, count: count)
                        i += count
                    }
                } else if b >= 0x80 && b <= 0xBF {
                    guard i < n else { break }
                    let next = ptr[i]
                    i += 1
                    let combined = (Int(b) << 8) | Int(next)
                    let distance = (combined >> 3) & 0x07FF
                    let length = min((combined & 0x07) + 3, maxOutputBytes - output.count)
                    guard distance > 0, distance <= output.count, length > 0 else { continue }
                    for _ in 0..<length {
                        let srcIdx = output.count - distance
                        output.append(output[srcIdx])
                    }
                } else {
                    // 0xC0...0xFF: space + (byte ^ 0x80)
                    output.append(0x20)
                    if output.count < maxOutputBytes {
                        output.append(b ^ 0x80)
                    }
                }
            }
        }
        return output
    }

    static func stripTrailingEntries(_ record: Data, extraDataFlags: UInt16) -> Data {
        guard extraDataFlags != 0, !record.isEmpty else { return record }
        var end = record.count

        // Bits 1..15 each denote a backward-encoded variable-length trailing entry size.
        var flags = extraDataFlags >> 1
        while flags != 0 && end > 0 {
            if (flags & 1) != 0 {
                var size = 0
                var shift = 0
                var pos = end - 1
                while pos >= 0 && shift < 28 {
                    let byte = Int(record[pos])
                    size |= (byte & 0x7F) << shift
                    shift += 7
                    pos -= 1
                    if (byte & 0x80) != 0 { break }
                }
                if size > 0 && size <= end {
                    end -= size
                } else {
                    break
                }
            }
            flags >>= 1
        }

        // Bit 0 denotes multibyte UTF-8 overlap suffix: drop (lastByte & 0x03) + 1 bytes.
        if (extraDataFlags & 1) != 0, end > 0 {
            let overlap = Int(record[end - 1] & 0x03) + 1
            if overlap <= end {
                end -= overlap
            }
        }

        return end < record.count ? record.subdata(in: 0..<max(0, end)) : record
    }

    // MARK: - HTML Cleaning & Chapter Extraction

    static func extractChapters(
        fromHTML html: String,
        fallbackBookTitle: String
    ) -> [BookExportService.ExportChapter] {
        // Strip <head>, <script>, <style> blocks first
        var cleaned = html
        for pattern in [
            #"(?is)<head\b[^>]*>.*?</head>"#,
            #"(?is)<script\b[^>]*>.*?</script>"#,
            #"(?is)<style\b[^>]*>.*?</style>"#
        ] {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                cleaned = regex.stringByReplacingMatches(
                    in: cleaned,
                    range: NSRange(location: 0, length: (cleaned as NSString).length),
                    withTemplate: ""
                )
            }
        }

        // Strategy 1: Split on `<mbp:pagebreak` when present
        let pageBreakSplit = splitHTMLByPageBreak(cleaned)
        if pageBreakSplit.count >= 2 {
            var chapters: [BookExportService.ExportChapter] = []
            for rawSection in pageBreakSplit {
                let plain = stripHTMLToPlainText(rawSection)
                let lines = plain.split(separator: "\n", omittingEmptySubsequences: true)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                guard !lines.isEmpty else { continue }
                let firstLine = lines[0]
                let title: String
                let body: String
                if firstLine.count <= 42 && lines.count >= 2 {
                    title = firstLine
                    body = lines.dropFirst().joined(separator: "\n")
                } else {
                    title = "第 \(chapters.count + 1) 章"
                    body = lines.joined(separator: "\n")
                }
                guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                chapters.append(BookExportService.ExportChapter(
                    index: chapters.count,
                    title: title,
                    content: body
                ))
            }
            if chapters.count >= 2 {
                return chapters
            }
        }

        // Strategy 2: Convert whole book to normalized plain text and reuse TXT chapter scanner
        let fullText = stripHTMLToPlainText(cleaned)
        guard !fullText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return []
        }
        let metas = LocalTXTProvider.splitChapters(utf8Text: fullText)
        let utf8 = Data(fullText.utf8)
        var chapters: [BookExportService.ExportChapter] = []
        for meta in metas {
            let start = max(0, min(Int(meta.byteOffset), utf8.count))
            let end = max(start, min(start + meta.byteLength, utf8.count))
            guard let slice = String(data: utf8.subdata(in: start..<end), encoding: .utf8) else { continue }
            let body = LocalTXTProvider.cleanChapterBody(slice, title: meta.title)
            guard !body.isEmpty else { continue }
            chapters.append(BookExportService.ExportChapter(
                index: chapters.count,
                title: meta.title,
                content: body
            ))
        }
        if chapters.isEmpty {
            chapters.append(BookExportService.ExportChapter(index: 0, title: fallbackBookTitle, content: fullText))
        }
        return chapters
    }

    private static func splitHTMLByPageBreak(_ html: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"(?i)<mbp:pagebreak\b[^>]*/?>"#) else {
            return [html]
        }
        let ns = html as NSString
        let matches = regex.matches(in: html, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return [html] }
        var segments: [String] = []
        var cursor = 0
        for m in matches {
            if m.range.location > cursor {
                segments.append(ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor)))
            }
            cursor = NSMaxRange(m.range)
        }
        if cursor < ns.length {
            segments.append(ns.substring(from: cursor))
        }
        return segments
    }

    static func stripHTMLToPlainText(_ html: String) -> String {
        var text = html
        // Convert block boundaries into newlines before removing tags
        if let blockRegex = try? NSRegularExpression(pattern: #"(?i)</?(?:p|div|br|h[1-6]|li|tr|blockquote|section|article)\b[^>]*>"#) {
            text = blockRegex.stringByReplacingMatches(
                in: text,
                range: NSRange(location: 0, length: (text as NSString).length),
                withTemplate: "\n"
            )
        }
        if let tagRegex = try? NSRegularExpression(pattern: #"<[^>]+>"#) {
            text = tagRegex.stringByReplacingMatches(
                in: text,
                range: NSRange(location: 0, length: (text as NSString).length),
                withTemplate: ""
            )
        }
        text = decodeHTMLEntities(text)
        let lines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return lines.joined(separator: "\n")
    }

    private static let htmlEntityRegex = try? NSRegularExpression(
        pattern: #"&(?:#[xX]([0-9A-Fa-f]{1,6})|#([0-9]{1,7})|([A-Za-z]{2,10}));"#
    )

    static func decodeHTMLEntities(_ input: String) -> String {
        guard input.contains("&"), let regex = htmlEntityRegex else { return input }
        let ns = input as NSString
        let fullRange = NSRange(location: 0, length: ns.length)
        let matches = regex.matches(in: input, range: fullRange)
        guard !matches.isEmpty else { return input }

        let out = NSMutableString(capacity: ns.length)
        var cursor = 0
        for m in matches {
            if m.range.location > cursor {
                out.append(ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor)))
            }
            var decoded: String?
            if m.range(at: 1).location != NSNotFound {
                if let cp = UInt32(ns.substring(with: m.range(at: 1)), radix: 16),
                   let scalar = UnicodeScalar(cp) {
                    decoded = String(scalar)
                }
            } else if m.range(at: 2).location != NSNotFound {
                if let cp = UInt32(ns.substring(with: m.range(at: 2)), radix: 10),
                   let scalar = UnicodeScalar(cp) {
                    decoded = String(scalar)
                }
            } else if m.range(at: 3).location != NSNotFound {
                switch ns.substring(with: m.range(at: 3)).lowercased() {
                case "nbsp": decoded = " "
                case "amp": decoded = "&"
                case "lt": decoded = "<"
                case "gt": decoded = ">"
                case "quot": decoded = "\""
                case "apos": decoded = "'"
                case "ldquo": decoded = "“"
                case "rdquo": decoded = "”"
                case "lsquo": decoded = "‘"
                case "rsquo": decoded = "’"
                case "mdash": decoded = "—"
                case "ndash": decoded = "–"
                case "hellip": decoded = "…"
                case "middot": decoded = "·"
                case "emsp": decoded = "\u{2003}"
                case "ensp": decoded = "\u{2002}"
                default: break
                }
            }
            if let decoded {
                out.append(decoded)
            } else {
                out.append(ns.substring(with: m.range))
            }
            cursor = NSMaxRange(m.range)
        }
        if cursor < ns.length {
            out.append(ns.substring(from: cursor))
        }
        return out as String
    }

    private static func normalizeCoverJPEGData(_ raw: Data) -> Data? {
        guard raw.count >= 16 else { return nil }
        // JPEG magic FF D8 FF
        if raw[0] == 0xFF && raw[1] == 0xD8 && raw[2] == 0xFF {
            return raw
        }
        // PNG / GIF / BMP -> convert to JPEG via UIImage
        if let img = UIImage(data: raw), let jpeg = img.jpegData(compressionQuality: 0.85) {
            return jpeg
        }
        return nil
    }

    static func decodeString(_ data: Data, encodingCode: UInt32) -> String? {
        if data.isEmpty { return "" }
        if encodingCode == 1252 {
            return String(data: data, encoding: .windowsCP1252) ?? String(data: data, encoding: .isoLatin1)
        }
        if encodingCode == 936 || encodingCode == 54936 {
            let gbEnc = CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
            )
            if let gb = String(data: data, encoding: String.Encoding(rawValue: gbEnc)) {
                return gb
            }
        }
        if encodingCode == 950 {
            let big5Enc = CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.big5.rawValue)
            )
            if let big5 = String(data: data, encoding: String.Encoding(rawValue: big5Enc)) {
                return big5
            }
        }
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        if let detected = try? LocalTXTProvider.decodeText(from: data), !detected.isEmpty {
            return detected
        }
        let lossy = String(decoding: data, as: UTF8.self)
        return lossy.isEmpty ? nil : lossy
    }

    private static func readUInt16BE(_ data: Data, at offset: Int) -> UInt16? {
        guard offset >= 0, offset + 2 <= data.count else { return nil }
        return (UInt16(data[offset]) << 8) | UInt16(data[offset + 1])
    }

    private static func readUInt32BE(_ data: Data, at offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= data.count else { return nil }
        return (UInt32(data[offset]) << 24)
            | (UInt32(data[offset + 1]) << 16)
            | (UInt32(data[offset + 2]) << 8)
            | UInt32(data[offset + 3])
    }
}

private extension String {
    func nonEmptyOrFallback(_ fallback: String) -> String {
        isEmpty ? fallback : self
    }
}
