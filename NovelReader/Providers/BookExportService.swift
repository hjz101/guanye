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

    /// Exports chapters into a standards-compliant EPUB 3 (`.epub`) archive with TOC (`nav.xhtml` + `toc.ncx`) and optional cover.
    static func exportEPUB(
        title: String,
        author: String,
        intro: String = "",
        chapters: [ExportChapter],
        coverJPEGData: Data? = nil,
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
        let css = """
        body { font-family: "Songti SC", "STSong", serif; line-height: 1.8; margin: 1.2em; color: #222; }
        h1 { font-size: 1.35em; margin-bottom: 1.2em; text-align: center; }
        p { text-indent: 2em; margin: 0.6em 0; }
        """
        try addEntry(path: "OEBPS/style.css", data: Data(css.utf8))

        // 4. Optional cover image
        var manifestItems: [String] = [
            #"<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>"#,
            #"<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>"#,
            #"<item id="css" href="style.css" media-type="text/css"/>"#
        ]
        if let coverJPEGData, !coverJPEGData.isEmpty {
            try addEntry(path: "OEBPS/cover.jpg", data: coverJPEGData)
            manifestItems.append(#"<item id="cover-image" href="cover.jpg" media-type="image/jpeg" properties="cover-image"/>"#)
        }

        // 5. Chapters XHTML + manifest/spine/TOC entries
        var spineItems: [String] = []
        var navLinks: [String] = []
        var ncxNavPoints: [String] = []

        for (seq, ch) in chapters.enumerated() {
            let itemID = String(format: "ch_%04d", seq + 1)
            let filename = "\(itemID).xhtml"
            let escapedTitle = xmlEscape(ch.title)

            let paraHTML = ch.content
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
            navLinks.append(#"<li><a href="\#(filename)">\#(escapedTitle)</a></li>"#)
            ncxNavPoints.append("""
            <navPoint id="navPoint-\(seq + 1)" playOrder="\(seq + 1)">
              <navLabel><text>\(escapedTitle)</text></navLabel>
              <content src="\(filename)"/>
            </navPoint>
            """)
        }

        let escapedBookTitle = xmlEscape(title)
        let escapedAuthor = xmlEscape(author.isEmpty ? "未知作者" : author)
        let escapedIntro = xmlEscape(intro)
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
        let coverMeta = coverJPEGData != nil ? #"<meta name="cover" content="cover-image"/>"# : ""
        let contentOPF = """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="BookId" xml:lang="zh-CN">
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
