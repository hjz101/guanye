import Foundation
import ZIPFoundation

/// Exports any cached online or local book into a clean UTF-8 `.txt` or valid EPUB 3 (`.epub`) file.
enum BookExportService {
    private static var temporaryExportRoot: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("NovelReaderExports", isDirectory: true)
    }

    private static func outputURL(title: String, extension ext: String, directory: URL?) throws -> URL {
        let name = sanitizedFilename(title)
        if let directory {
            return directory.appendingPathComponent("\(name)-\(UUID().uuidString).\(ext)")
        }
        let folder = temporaryExportRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("\(name).\(ext)")
    }

    private static func cleanupFailedExport(at url: URL) {
        try? FileManager.default.removeItem(at: url)
        cleanupExportedFile(at: url)
    }

    struct ExportChapter: Sendable {
        let index: Int
        let title: String
        let content: String
    }

    struct ExportNote: Sendable {
        let chapterTitle: String
        let excerpt: String
        let note: String
        let createdAt: Date
    }

    enum DeluxeEPUBTypographyPreset: String, CaseIterable, Identifiable, Sendable {
        case classicSong = "古籍宋体"
        case modernClear = "现代清朗"
        case warmPaper = "护眼米纸"

        var id: String { rawValue }

        var css: String {
            switch self {
            case .classicSong:
                return """
                body { font-family: "Songti SC", "STSong", "Noto Serif CJK SC", serif; line-height: 1.9; margin: 1.4em; color: #222; }
                h1 { font-size: 1.4em; margin: 1.2em 0 1em; text-align: center; letter-spacing: 0.08em; border-bottom: 1px solid #d8d2c5; padding-bottom: 0.45em; }
                p { text-indent: 2em; margin: 0.65em 0; text-align: justify; }
                .titlepage { text-align: center; margin-top: 12%; }
                .titlepage img { max-width: 62%; border-radius: 6px; margin-bottom: 1.2em; }
                .titlepage .author { color: #666; font-size: 0.95em; margin-top: 0.5em; }
                .titlepage .intro { text-align: left; text-indent: 2em; font-size: 0.9em; color: #444; margin-top: 1.6em; border-top: 1px solid #ddd; padding-top: 1em; }
                .note-card { margin: 1em 0; padding: 0.8em 1em; border-left: 3px solid #9e4738; background: #f8f5ef; }
                .note-meta { font-size: 0.82em; color: #777; margin-bottom: 0.35em; text-indent: 0; }
                .note-excerpt { font-style: italic; text-indent: 0; margin: 0.3em 0; }
                .note-body { text-indent: 0; margin: 0.4em 0 0; font-weight: 500; }
                """
            case .modernClear:
                return """
                body { font-family: -apple-system, "PingFang SC", "Hiragino Sans GB", sans-serif; line-height: 1.8; margin: 1.2em; color: #1d1d1f; }
                h1 { font-size: 1.35em; font-weight: 700; margin: 1em 0 1em; text-align: left; }
                p { text-indent: 2em; margin: 0.6em 0; }
                .titlepage { text-align: center; margin-top: 10%; }
                .titlepage img { max-width: 60%; border-radius: 10px; margin-bottom: 1.2em; }
                .titlepage .author { color: #6e6e73; font-size: 0.95em; }
                .titlepage .intro { text-align: left; text-indent: 0; font-size: 0.9em; color: #48484a; margin-top: 1.4em; padding-top: 1em; border-top: 1px solid #e5e5ea; }
                .note-card { margin: 1em 0; padding: 0.8em 1em; border-radius: 8px; background: #f2f2f7; }
                .note-meta { font-size: 0.8em; color: #6e6e73; text-indent: 0; }
                .note-excerpt { text-indent: 0; margin: 0.3em 0; color: #3a3a3c; }
                .note-body { text-indent: 0; margin: 0.4em 0 0; }
                """
            case .warmPaper:
                return """
                body { font-family: "Kaiti SC", "STKaiti", "Songti SC", serif; line-height: 1.9; margin: 1.3em; background: #f7f1e3; color: #33291e; }
                h1 { font-size: 1.38em; margin: 1em 0 1em; text-align: center; color: #5b3a29; }
                p { text-indent: 2em; margin: 0.65em 0; text-align: justify; }
                .titlepage { text-align: center; margin-top: 10%; }
                .titlepage img { max-width: 60%; border-radius: 8px; margin-bottom: 1.2em; }
                .titlepage .author { color: #7a6855; font-size: 0.95em; }
                .titlepage .intro { text-align: left; text-indent: 2em; font-size: 0.9em; color: #5c4b3a; margin-top: 1.4em; border-top: 1px solid #dfd4be; padding-top: 1em; }
                .note-card { margin: 1em 0; padding: 0.8em 1em; border-left: 3px solid #8c4a32; background: #efe7d6; }
                .note-meta { font-size: 0.8em; color: #7a6855; text-indent: 0; }
                .note-excerpt { text-indent: 0; margin: 0.3em 0; }
                .note-body { text-indent: 0; margin: 0.4em 0 0; }
                """
            }
        }
    }

    struct DeluxeEPUBOptions: Sendable {
        var typography: DeluxeEPUBTypographyPreset = .classicSong
        var includeTitlePage: Bool = true
        var includeNotesAppendix: Bool = true
        var groupVolumesInTOC: Bool = true
        var replaceRules: [ReplaceRuleSnapshot] = []
        var notes: [ExportNote] = []

        static let standard = DeluxeEPUBOptions()
    }

    enum ExportError: LocalizedError {
        case noCachedChapters
        case zipCreationFailed

        var errorDescription: String? {
            switch self {
            case .noCachedChapters:
                return "当前书籍尚无已缓存的正文章节，请先在阅读器中缓存章节后再导出"
            case .zipCreationFailed:
                return "EPUB 打包失败，请稍后重试"
            }
        }
    }

    /// Collects readable chapters for export from a SwiftData `Book` (works for both cached online books and local TXT/EPUB).
    @MainActor
    static func collectChapters(for book: Book) async -> [ExportChapter] {
        let descriptor = BookDescriptor(book: book)
        let sourceType = book.sourceType
        let entries: [(meta: ChapterMeta, cached: String?)] = book.sortedChapters.map { ch in
            (ChapterMeta(index: ch.index, title: ch.title, url: ch.url, byteOffset: ch.byteOffset, byteLength: ch.byteLength), ch.cachedContent)
        }
        return await Task.detached(priority: .userInitiated) {
            var collected: [ExportChapter] = []
            let txtProvider = LocalTXTProvider()
            let epubProvider = LocalEPUBProvider()
            for entry in entries {
                if let cached = entry.cached?.trimmingCharacters(in: .whitespacesAndNewlines), !cached.isEmpty {
                    collected.append(ExportChapter(index: entry.meta.index, title: entry.meta.title, content: cached))
                    continue
                }
                if sourceType == .localTXT {
                    if let text = try? await txtProvider.fetchContent(for: descriptor, chapter: entry.meta), !text.isEmpty {
                        collected.append(ExportChapter(index: entry.meta.index, title: entry.meta.title, content: text))
                    }
                } else if sourceType == .localEPUB {
                    if let text = try? await epubProvider.fetchContent(for: descriptor, chapter: entry.meta), !text.isEmpty {
                        collected.append(ExportChapter(index: entry.meta.index, title: entry.meta.title, content: text))
                    }
                }
            }
            return collected
        }.value
    }

    /// Exports chapters to a UTF-8 `.txt` file.
    static func exportTXT(
        title: String,
        author: String,
        intro: String = "",
        chapters: [ExportChapter],
        outputDirectory: URL? = nil
    ) throws -> URL {
        guard !chapters.isEmpty else { throw ExportError.noCachedChapters }

        var lines: [String] = []
        lines.append("《\(title)》")
        if !author.isEmpty { lines.append("作者：\(author)") }
        if !intro.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("简介：\(intro.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        lines.append("导出章节数：\(chapters.count) 章")
        lines.append(String(repeating: "—", count: 24))
        lines.append("")

        for ch in chapters {
            lines.append(ch.title)
            lines.append("")
            lines.append(ch.content.trimmingCharacters(in: .whitespacesAndNewlines))
            lines.append("")
            lines.append("")
        }

        let url = try outputURL(title: title, extension: "txt", directory: outputDirectory)
        let data = Data(lines.joined(separator: "\n").utf8)
        do { try data.write(to: url, options: .atomic) }
        catch { cleanupFailedExport(at: url); throw error }
        return url
    }

    /// Removes a temporary file previously produced by exportTXT/exportEPUB after sharing.
    /// Only this service's private temporary export directories are owned by sharing.
    static func cleanupExportedFile(at url: URL) {
        let root = temporaryExportRoot.resolvingSymlinksInPath()
        let folder = url.deletingLastPathComponent().resolvingSymlinksInPath()
        guard folder.deletingLastPathComponent() == root, UUID(uuidString: folder.lastPathComponent) != nil else { return }
        try? FileManager.default.removeItem(at: folder)
    }

    /// Exports chapters into a standards-compliant EPUB 3 (`.epub`) archive with TOC (`nav.xhtml` + `toc.ncx`),
    /// optional cover, deluxe title page, ReplaceRule purification, volume grouping, and reader notes appendix.
    static func exportEPUB(
        title: String,
        author: String,
        intro: String = "",
        chapters: [ExportChapter],
        coverJPEGData: Data? = nil,
        options: DeluxeEPUBOptions = .standard,
        outputDirectory: URL? = nil
    ) throws -> URL {
        guard !chapters.isEmpty else { throw ExportError.noCachedChapters }

        let destURL = try outputURL(title: title, extension: "epub", directory: outputDirectory)
        var completed = false
        defer { if !completed { cleanupFailedExport(at: destURL) } }

        let archive = try Archive(url: destURL, accessMode: .create)
        let bookUUID = UUID().uuidString

        func addEntry(path: String, data: Data, compress: Bool = true) throws {
            try archive.addEntry(
                with: path,
                type: .file,
                uncompressedSize: Int64(data.count),
                compressionMethod: compress ? .deflate : .none
            ) { position, size in
                let start = Int(position)
                let end = min(data.count, start + size)
                return data.subdata(in: start..<end)
            }
        }

        // 1. Uncompressed `mimetype` MUST be the very first entry in an EPUB archive
        try addEntry(path: "mimetype", data: Data("application/epub+zip".utf8), compress: false)

        // 2. META-INF/container.xml
        let containerXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
          <rootfiles>
            <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
          </rootfiles>
        </container>
        """
        try addEntry(path: "META-INF/container.xml", data: Data(containerXML.utf8))

        // 3. CSS
        try addEntry(path: "OEBPS/style.css", data: Data(options.typography.css.utf8))

        // 4. Optional cover image
        var manifestItems: [String] = [
            #"<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>"#,
            #"<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>"#,
            #"<item id="css" href="style.css" media-type="text/css"/>"#
        ]
        let hasCover = (coverJPEGData?.isEmpty == false)
        if let coverJPEGData, !coverJPEGData.isEmpty {
            try addEntry(path: "OEBPS/cover.jpg", data: coverJPEGData)
            manifestItems.append(#"<item id="cover-image" href="cover.jpg" media-type="image/jpeg" properties="cover-image"/>"#)
        }

        let escapedBookTitle = xmlEscape(title)
        let escapedAuthor = xmlEscape(author.isEmpty ? "未知作者" : author)
        let escapedIntro = xmlEscape(intro.trimmingCharacters(in: .whitespacesAndNewlines))

        var spineItems: [String] = []
        var navLinks: [String] = []
        var ncxNavPoints: [String] = []
        var playOrder = 1

        // 4.5 Deluxe Title Page
        if options.includeTitlePage {
            let coverTag = hasCover ? #"<img src="cover.jpg" alt="封面"/>"# : ""
            let introTag = escapedIntro.isEmpty ? "" : #"<div class="intro">\#(escapedIntro)</div>"#
            let titlePageXHTML = """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE html>
            <html xmlns="http://www.w3.org/1999/xhtml" xml:lang="zh-CN">
            <head>
              <meta charset="utf-8"/>
              <title>\(escapedBookTitle)</title>
              <link rel="stylesheet" type="text/css" href="style.css"/>
            </head>
            <body>
              <div class="titlepage">
                \(coverTag)
                <h1>\(escapedBookTitle)</h1>
                <div class="author">作者：\(escapedAuthor)</div>
                \(introTag)
              </div>
            </body>
            </html>
            """
            try addEntry(path: "OEBPS/titlepage.xhtml", data: Data(titlePageXHTML.utf8))
            manifestItems.append(#"<item id="titlepage" href="titlepage.xhtml" media-type="application/xhtml+xml"/>"#)
            spineItems.append(#"<itemref idref="titlepage"/>"#)
            navLinks.append(#"<li><a href="titlepage.xhtml">扉页</a></li>"#)
            ncxNavPoints.append("""
            <navPoint id="navPoint-\(playOrder)" playOrder="\(playOrder)">
              <navLabel><text>扉页</text></navLabel>
              <content src="titlepage.xhtml"/>
            </navPoint>
            """)
            playOrder += 1
        }

        // 5. Chapters XHTML + manifest/spine/TOC entries
        let activeRules = options.replaceRules.filter(\.isEnabled)
        var currentVolumeTitle: String? = nil
        var currentVolumeLinks: [String] = []
        var currentVolumeFirstHref: String? = nil

        func flushOpenVolume() {
            guard let volTitle = currentVolumeTitle, let firstHref = currentVolumeFirstHref else { return }
            let inner = currentVolumeLinks.joined(separator: "\n")
            navLinks.append("<li><a href=\"\(firstHref)\">\(xmlEscape(volTitle))</a><ol>\n\(inner)\n</ol></li>")
            currentVolumeTitle = nil
            currentVolumeLinks = []
            currentVolumeFirstHref = nil
        }

        for (seq, ch) in chapters.enumerated() {
            let itemID = String(format: "ch_%04d", seq + 1)
            let filename = "\(itemID).xhtml"
            let rawTitle = activeRules.isEmpty ? ch.title : ReplaceRuleEngine.apply(rules: activeRules, to: ch.title, bookTitle: title)
            let rawContent = activeRules.isEmpty ? ch.content : ReplaceRuleEngine.apply(rules: activeRules, to: ch.content, bookTitle: title)
            let escapedTitle = xmlEscape(rawTitle)

            let paraHTML = rawContent
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .map { "<p>\(xmlEscape($0))</p>" }
                .joined(separator: "\n")

            let xhtml = """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE html>
            <html xmlns="http://www.w3.org/1999/xhtml" xml:lang="zh-CN">
            <head>
              <meta charset="utf-8"/>
              <title>\(escapedTitle)</title>
              <link rel="stylesheet" type="text/css" href="style.css"/>
            </head>
            <body>
              <h1>\(escapedTitle)</h1>
              \(paraHTML)
            </body>
            </html>
            """
            try addEntry(path: "OEBPS/\(filename)", data: Data(xhtml.utf8))
            manifestItems.append(#"<item id="\#(itemID)" href="\#(filename)" media-type="application/xhtml+xml"/>"#)
            spineItems.append(#"<itemref idref="\#(itemID)"/>"#)

            if options.groupVolumesInTOC, let detectedVol = detectVolumePrefix(in: rawTitle) {
                if currentVolumeTitle != detectedVol {
                    flushOpenVolume()
                    currentVolumeTitle = detectedVol
                    currentVolumeFirstHref = filename
                }
                currentVolumeLinks.append(#"<li><a href="\#(filename)">\#(escapedTitle)</a></li>"#)
            } else {
                flushOpenVolume()
                navLinks.append(#"<li><a href="\#(filename)">\#(escapedTitle)</a></li>"#)
            }

            ncxNavPoints.append("""
            <navPoint id="navPoint-\(playOrder)" playOrder="\(playOrder)">
              <navLabel><text>\(escapedTitle)</text></navLabel>
              <content src="\(filename)"/>
            </navPoint>
            """)
            playOrder += 1
        }
        flushOpenVolume()

        // 5.5 Optional Reader Highlights & Notes Appendix
        if options.includeNotesAppendix && !options.notes.isEmpty {
            let df = DateFormatter()
            df.dateFormat = "yyyy-MM-dd"
            let noteBlocks = options.notes.map { n -> String in
                let meta = xmlEscape("\(n.chapterTitle) · \(df.string(from: n.createdAt))")
                let excerptHTML = n.excerpt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? ""
                    : #"<p class="note-excerpt">「\#(xmlEscape(n.excerpt))」</p>"#
                let bodyHTML = n.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? ""
                    : #"<p class="note-body">\#(xmlEscape(n.note))</p>"#
                return """
                <div class="note-card">
                  <p class="note-meta">\(meta)</p>
                  \(excerptHTML)
                  \(bodyHTML)
                </div>
                """
            }.joined(separator: "\n")

            let notesXHTML = """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE html>
            <html xmlns="http://www.w3.org/1999/xhtml" xml:lang="zh-CN">
            <head>
              <meta charset="utf-8"/>
              <title>阅读批注与摘录</title>
              <link rel="stylesheet" type="text/css" href="style.css"/>
            </head>
            <body>
              <h1>阅读批注与摘录（共 \(options.notes.count) 条）</h1>
              \(noteBlocks)
            </body>
            </html>
            """
            try addEntry(path: "OEBPS/notes.xhtml", data: Data(notesXHTML.utf8))
            manifestItems.append(#"<item id="notes" href="notes.xhtml" media-type="application/xhtml+xml"/>"#)
            spineItems.append(#"<itemref idref="notes"/>"#)
            navLinks.append(#"<li><a href="notes.xhtml">附录 · 阅读批注与摘录</a></li>"#)
            ncxNavPoints.append("""
            <navPoint id="navPoint-\(playOrder)" playOrder="\(playOrder)">
              <navLabel><text>附录 · 阅读批注与摘录</text></navLabel>
              <content src="notes.xhtml"/>
            </navPoint>
            """)
        }

        let isoDate = ISO8601DateFormatter().string(from: .now)

        // 6. OEBPS/nav.xhtml
        let navXHTML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" xml:lang="zh-CN">
        <head><meta charset="utf-8"/><title>目录</title></head>
        <body>
          <nav epub:type="toc" id="toc">
            <h1>目录</h1>
            <ol>
              \(navLinks.joined(separator: "\n"))
            </ol>
          </nav>
        </body>
        </html>
        """
        try addEntry(path: "OEBPS/nav.xhtml", data: Data(navXHTML.utf8))

        // 7. OEBPS/toc.ncx
        let tocNCX = """
        <?xml version="1.0" encoding="UTF-8"?>
        <ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
          <head>
            <meta name="dtb:uid" content="urn:uuid:\(bookUUID)"/>
            <meta name="dtb:depth" content="1"/>
          </head>
          <docTitle><text>\(escapedBookTitle)</text></docTitle>
          <navMap>
            \(ncxNavPoints.joined(separator: "\n"))
          </navMap>
        </ncx>
        """
        try addEntry(path: "OEBPS/toc.ncx", data: Data(tocNCX.utf8))

        // 8. OEBPS/content.opf
        let coverMeta = hasCover ? #"<meta name="cover" content="cover-image"/>"# : ""
        let contentOPF = """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/opf" version="3.0" unique-identifier="BookId" xml:lang="zh-CN">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:identifier id="BookId">urn:uuid:\(bookUUID)</dc:identifier>
            <dc:title>\(escapedBookTitle)</dc:title>
            <dc:creator>\(escapedAuthor)</dc:creator>
            <dc:language>zh-CN</dc:language>
            <dc:description>\(escapedIntro)</dc:description>
            <meta property="dcterms:modified">\(isoDate)</meta>
            \(coverMeta)
          </metadata>
          <manifest>
            \(manifestItems.joined(separator: "\n"))
          </manifest>
          <spine toc="ncx">
            \(spineItems.joined(separator: "\n"))
          </spine>
        </package>
        """
        try addEntry(path: "OEBPS/content.opf", data: Data(contentOPF.utf8))

        completed = true
        return destURL
    }

    private static func detectVolumePrefix(in chapterTitle: String) -> String? {
        let trimmed = chapterTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let regex = CompiledRegexCache.regex(pattern: #"^(第[一二三四五六七八九十百千0-9]+卷[^\s　:：—\-]{0,12}|卷[一二三四五六七八九十0-9]+[^\s　:：—\-]{0,12})\s+"#) else {
            return nil
        }
        let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        guard let match = regex.firstMatch(in: trimmed, range: range),
              let r = Range(match.range(at: 1), in: trimmed) else {
            return nil
        }
        return String(trimmed[r])
    }

    private static func sanitizedFilename(_ raw: String) -> String {
        let cleaned = raw
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .replacingOccurrences(of: "\\", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "观页导出书籍" : cleaned
    }

    private static func xmlEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
}
