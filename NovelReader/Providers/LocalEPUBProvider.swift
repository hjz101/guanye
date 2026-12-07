import Foundation
import SwiftSoup
import ZIPFoundation

/// Extracts and parses EPUB 2 & EPUB 3 files using ZIPFoundation + XMLParser + SwiftSoup.
struct LocalEPUBProvider: BookContentProvider, Sendable {
    let storageRoot: URL?

    init(storageRoot: URL? = nil) {
        self.storageRoot = storageRoot
    }

    func importFile(from sourceURL: URL, bookID: UUID = UUID()) throws -> ImportedLocalBook {
        let didAccess = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didAccess { sourceURL.stopAccessingSecurityScopedResource() }
        }

        _ = try LocalFileStorage.bookDirectory(for: bookID, root: storageRoot)
        let extractDir = LocalFileStorage.epubExtractDirectory(for: bookID, root: storageRoot)
        if FileManager.default.fileExists(atPath: extractDir.path) {
            try FileManager.default.removeItem(at: extractDir)
        }
        var imported = false
        defer {
            if !imported { try? FileManager.default.removeItem(at: extractDir) }
        }
        let archive = try preflightArchive(at: sourceURL, destination: extractDir)
        try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)
        try extractArchive(archive, to: extractDir)

        let parsed = try parseExtractedEPUB(at: extractDir, fallbackTitle: sourceURL.deletingPathExtension().lastPathComponent)

        imported = true
        return ImportedLocalBook(
            bookID: bookID,
            title: parsed.title,
            author: parsed.author,
            intro: parsed.intro,
            sourceType: .localEPUB,
            coverLocalPath: parsed.coverRelativePath,
            chapters: parsed.chapters
        )
    }

    func fetchChapters(for book: BookDescriptor) async throws -> [ChapterMeta] {
        let extractDir = LocalFileStorage.epubExtractDirectory(for: book.id, root: storageRoot)
        guard FileManager.default.fileExists(atPath: extractDir.path) else {
            throw BookProviderError.fileNotFound("EPUB 内容目录不存在")
        }
        return try parseExtractedEPUB(at: extractDir, fallbackTitle: book.title).chapters
    }

    func fetchContent(for book: BookDescriptor, chapter: ChapterMeta) async throws -> String {
        let extractDir = LocalFileStorage.epubExtractDirectory(for: book.id, root: storageRoot)
        let fileURL = try sandboxedURL(chapter.url, relativeTo: extractDir, root: extractDir, percentEncoded: false)
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw BookProviderError.fileNotFound(chapter.url)
        }
        let rawData = try Data(contentsOf: fileURL)
        let html = try LocalTXTProvider.decodeText(from: rawData)
        let text = try Self.extractPlainText(fromXHTML: html)
        // Append discrete illustration markers so readers can find and open inline art via the
        // gallery, without disturbing CoreText pagination of the body text.
        let illustrations = EPUBIllustrationResolver.illustrations(
            in: html, chapterDirectory: fileURL.deletingLastPathComponent(), root: extractDir
        )
        guard !illustrations.isEmpty else { return text }
        let markers = illustrations.map(\.marker).joined(separator: "\n")
        return text + "\n\n" + markers
    }

    /// Sandboxed local URLs for a chapter's inline illustrations, in document order.
    func illustrationURLs(for bookID: UUID, chapter: ChapterMeta) -> [URL] {
        let extractDir = LocalFileStorage.epubExtractDirectory(for: bookID, root: storageRoot)
        guard let fileURL = try? sandboxedURL(chapter.url, relativeTo: extractDir, root: extractDir, percentEncoded: false),
              let html = try? LocalTXTProvider.decodeText(from: Data(contentsOf: fileURL)) else { return [] }
        return EPUBIllustrationResolver.illustrations(
            in: html, chapterDirectory: fileURL.deletingLastPathComponent(), root: extractDir
        ).compactMap { relative in
            let url = extractDir.appendingPathComponent(relative.relativePath).standardizedFileURL
            guard url.path.hasPrefix(extractDir.standardizedFileURL.path + "/"),
                  FileManager.default.fileExists(atPath: url.path) else { return nil }
            return url
        }
    }

    /// Converts EPUB XHTML content into cleanly paragraphed plain text for CoreText pagination.
    /// Handles `<p>`, `<div>`-only web-novel EPUBs, `<br>` line breaks, and nested `<blockquote><p>`
    /// without collapsing paragraphs or duplicating nested blocks.
    static func extractPlainText(fromXHTML html: String) throws -> String {
        let doc = try SwiftSoup.parse(html)
        try doc.select("script, style, head, rt, rp").remove()

        guard let body = doc.body() else {
            return try doc.text()
        }

        let blockTags: Set<String> = [
            "h1", "h2", "h3", "h4", "h5", "h6",
            "p", "div", "li", "blockquote", "pre",
            "section", "article", "header", "footer", "tr", "dt", "dd"
        ]

        var paragraphs: [String] = []
        var buffer = ""

        func flushBuffer() {
            let collapsed = buffer
                .replacingOccurrences(of: "\u{00A0}", with: " ")
                .replacingOccurrences(of: #"[ \t\r\n]+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !collapsed.isEmpty {
                paragraphs.append(collapsed)
            }
            buffer = ""
        }

        func walk(_ node: Node) {
            if let textNode = node as? TextNode {
                buffer.append(textNode.getWholeText())
                return
            }
            guard let el = node as? Element else { return }
            let tag = el.tagName().lowercased()
            if tag == "br" {
                flushBuffer()
                return
            }
            let isBlock = blockTags.contains(tag)
            if isBlock { flushBuffer() }
            for child in el.getChildNodes() {
                walk(child)
            }
            if isBlock { flushBuffer() }
        }

        walk(body)
        flushBuffer()

        if paragraphs.isEmpty {
            let fallback = try body.text().trimmingCharacters(in: .whitespacesAndNewlines)
            if !fallback.isEmpty {
                paragraphs.append(fallback)
            }
        }

        return paragraphs.joined(separator: "\n")
    }

    // MARK: - Internal EPUB Parsing

    /// Metadata budgets prevent decompression bombs before ZIPFoundation writes any entry.
    private func preflightArchive(at source: URL, destination: URL) throws -> Archive {
        let archive = try Archive(url: source, accessMode: .read)
        let maxFile: UInt64 = 64 * 1024 * 1024
        let maxTotal: UInt64 = 256 * 1024 * 1024
        var total: UInt64 = 0
        var count = 0
        for entry in archive {
            count += 1
            guard count <= 10_000, entry.type != .symlink,
                  entry.uncompressedSize <= maxFile,
                  entry.uncompressedSize <= maxTotal - total,
                  entry.uncompressedSize <= 1024 * 1024 || Double(entry.uncompressedSize) <= Double(max(1, entry.compressedSize)) * 200 else {
                throw BookProviderError.invalidEPUB("EPUB 解压资源超过安全限制或包含符号链接")
            }
            _ = try sandboxedURL(entry.path, relativeTo: destination, root: destination, percentEncoded: false, allowRoot: entry.type == .directory)
            total += entry.uncompressedSize
        }
        return archive
    }

    /// ZIP metadata can lie. Bound each consumer before writing and verify both length and CRC32.
    private func extractArchive(_ archive: Archive, to root: URL) throws {
        let manager = FileManager.default
        for entry in archive {
            let target = try sandboxedURL(entry.path, relativeTo: root, root: root, percentEncoded: false, allowRoot: entry.type == .directory)
            if entry.type == .directory {
                try manager.createDirectory(at: target, withIntermediateDirectories: true)
                continue
            }
            try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard !manager.fileExists(atPath: target.path), manager.createFile(atPath: target.path, contents: nil) else {
                throw BookProviderError.invalidEPUB("EPUB 包含重复或不可写文件")
            }
            let file = try FileHandle(forWritingTo: target)
            defer { try? file.close() }
            var written: UInt64 = 0
            let checksum = try archive.extract(entry) { chunk in
                guard UInt64(chunk.count) <= entry.uncompressedSize - written else {
                    throw BookProviderError.invalidEPUB("EPUB 实际解压大小超过声明值")
                }
                written += UInt64(chunk.count)
                try file.write(contentsOf: chunk)
            }
            guard written == entry.uncompressedSize, checksum == entry.checksum else {
                throw BookProviderError.invalidEPUB("EPUB 文件长度或校验和无效")
            }
        }
    }

    private func sandboxedURL(_ reference: String, relativeTo directory: URL, root: URL, percentEncoded: Bool = true, allowRoot: Bool = false) throws -> URL {
        let path: String
        if percentEncoded {
            guard let components = URLComponents(string: reference), components.scheme == nil, components.host == nil,
                  let decoded = components.percentEncodedPath.removingPercentEncoding else {
                throw BookProviderError.invalidEPUB("非法 EPUB 链接")
            }
            path = decoded
        } else {
            path = reference
        }
        guard !path.hasPrefix("/"), !path.contains("\\"), !path.contains("\0") else {
            throw BookProviderError.invalidEPUB("非法 EPUB 路径")
        }
        let url = directory.appendingPathComponent(path).standardizedFileURL.resolvingSymlinksInPath()
        let rootPath = root.standardizedFileURL.resolvingSymlinksInPath().path
        guard url.path.hasPrefix(rootPath + "/") || (allowRoot && url.path == rootPath) else {
            throw BookProviderError.invalidEPUB("EPUB 路径超出书籍目录")
        }
        return url
    }

    private struct ParsedEPUB {
        let title: String
        let author: String
        let intro: String
        let coverRelativePath: String?
        let chapters: [ChapterMeta]
    }

    private func parseExtractedEPUB(at rootDir: URL, fallbackTitle: String) throws -> ParsedEPUB {
        let containerURL = rootDir.appendingPathComponent("META-INF/container.xml")
        guard FileManager.default.fileExists(atPath: containerURL.path) else {
            throw BookProviderError.invalidEPUB("缺少 META-INF/container.xml")
        }
        let containerData = try Data(contentsOf: containerURL)
        let opfRelativePath = try ContainerXMLParser.parseOPFPath(from: containerData)
        let opfURL = try sandboxedURL(opfRelativePath, relativeTo: rootDir, root: rootDir)
        guard FileManager.default.fileExists(atPath: opfURL.path) else {
            throw BookProviderError.invalidEPUB("缺少 OPF 文件：\(opfRelativePath)")
        }

        let opfData = try Data(contentsOf: opfURL)
        let opf = try OPFXMLParser.parse(data: opfData)
        let opfDir = opfURL.deletingLastPathComponent()
        let rootPath = rootDir.standardizedFileURL.resolvingSymlinksInPath().path

        func relativeToRoot(_ href: String, directory: URL? = nil) throws -> String {
            let url = try sandboxedURL(href, relativeTo: directory ?? opfDir, root: rootDir)
            return String(url.path.dropFirst(rootPath.count + 1))
        }

        // Parse TOC titles (prefer EPUB 3 nav, fallback to EPUB 2 NCX)
        var hrefToTitle: [String: String] = [:]
        if let navItem = opf.manifest.values.first(where: { ($0.properties ?? "").contains("nav") }) {
            let navURL = try sandboxedURL(navItem.href, relativeTo: opfDir, root: rootDir)
            if let navHTML = try? String(contentsOf: navURL, encoding: .utf8),
               let doc = try? SwiftSoup.parse(navHTML),
               let links = try? doc.select("nav a[href]") {
                for link in links {
                    if let href = try? link.attr("href"), let label = try? link.text().trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty {
                        guard let key = try? relativeToRoot(href, directory: navURL.deletingLastPathComponent()) else { continue }
                        if hrefToTitle[key] == nil {
                            hrefToTitle[key] = label
                        }
                    }
                }
            }
        }

        if hrefToTitle.isEmpty,
           let ncxID = opf.spineTOCId ?? opf.manifest.first(where: { $0.value.mediaType.contains("dtbncx") })?.key,
           let ncxItem = opf.manifest[ncxID] {
            let ncxURL = try sandboxedURL(ncxItem.href, relativeTo: opfDir, root: rootDir)
            if let ncxData = try? Data(contentsOf: ncxURL) {
                let ncxEntries = NCXXMLParser.parse(data: ncxData)
                for (src, label) in ncxEntries {
                    guard let key = try? relativeToRoot(src, directory: ncxURL.deletingLastPathComponent()) else { continue }
                    if hrefToTitle[key] == nil {
                        hrefToTitle[key] = label
                    }
                }
            }
        }

        // Build ordered chapters from spine
        var chapters: [ChapterMeta] = []
        for idref in opf.spineIDRefs {
            guard let item = opf.manifest[idref] else { continue }
            let relPath = try relativeToRoot(item.href)
            let chapterTitle = hrefToTitle[relPath]
                ?? extractHeadingTitle(at: rootDir.appendingPathComponent(relPath))
                ?? "第 \(chapters.count + 1) 章"
            chapters.append(ChapterMeta(
                index: chapters.count,
                title: chapterTitle,
                url: relPath
            ))
        }

        if chapters.isEmpty {
            throw BookProviderError.invalidEPUB("未在 spine 中找到可读章节")
        }

        var coverRelativePath: String?
        if let coverID = opf.coverItemID, let coverItem = opf.manifest[coverID] {
            coverRelativePath = "epub/" + (try relativeToRoot(coverItem.href))
        } else if let coverItem = opf.manifest.values.first(where: { ($0.properties ?? "").contains("cover-image") }) {
            coverRelativePath = "epub/" + (try relativeToRoot(coverItem.href))
        }

        return ParsedEPUB(
            title: opf.title.isEmpty ? (fallbackTitle.isEmpty ? "未命名电子书" : fallbackTitle) : opf.title,
            author: opf.author.isEmpty ? "未知作者" : opf.author,
            intro: opf.description.isEmpty ? "EPUB 电子书 · 共 \(chapters.count) 章" : opf.description,
            coverRelativePath: coverRelativePath,
            chapters: chapters
        )
    }

    private func extractHeadingTitle(at fileURL: URL) -> String? {
        guard let html = try? String(contentsOf: fileURL, encoding: .utf8),
              let doc = try? SwiftSoup.parse(html) else {
            return nil
        }
        if let heading = try? doc.select("h1, h2, h3").first()?.text().trimmingCharacters(in: .whitespacesAndNewlines),
           !heading.isEmpty {
            return heading
        }
        if let title = try? doc.title().trimmingCharacters(in: .whitespacesAndNewlines),
           !title.isEmpty {
            return title
        }
        return nil
    }
}

// MARK: - Lightweight XML Parsers

private final class ContainerXMLParser: NSObject, XMLParserDelegate {
    private var opfPath: String?

    static func parseOPFPath(from data: Data) throws -> String {
        let delegate = ContainerXMLParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        guard let path = delegate.opfPath, !path.isEmpty else {
            throw BookProviderError.invalidEPUB("container.xml 中未找到 rootfile")
        }
        return path
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        if elementName.hasSuffix("rootfile"), let fullPath = attributeDict["full-path"] {
            opfPath = fullPath
        }
    }
}

private struct OPFManifestItem {
    let id: String
    let href: String
    let mediaType: String
    let properties: String?
}

private struct OPFPackage {
    var title: String = ""
    var author: String = ""
    var description: String = ""
    var coverItemID: String?
    var spineTOCId: String?
    var manifest: [String: OPFManifestItem] = [:]
    var spineIDRefs: [String] = []
}

private final class OPFXMLParser: NSObject, XMLParserDelegate {
    private var package = OPFPackage()
    private var currentElement = ""
    private var currentText = ""

    static func parse(data: Data) throws -> OPFPackage {
        let delegate = OPFXMLParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else {
            throw BookProviderError.invalidEPUB("OPF XML 语法无效")
        }
        return delegate.package
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let localName = elementName.components(separatedBy: ":").last?.lowercased() ?? elementName.lowercased()
        currentElement = localName
        currentText = ""

        switch localName {
        case "meta":
            if attributeDict["name"]?.lowercased() == "cover", let content = attributeDict["content"] {
                package.coverItemID = content
            }
        case "item":
            if let id = attributeDict["id"], let href = attributeDict["href"] {
                package.manifest[id] = OPFManifestItem(
                    id: id,
                    href: href,
                    mediaType: attributeDict["media-type"] ?? "",
                    properties: attributeDict["properties"]
                )
            }
        case "spine":
            package.spineTOCId = attributeDict["toc"]
        case "itemref":
            if let idref = attributeDict["idref"], attributeDict["linear"]?.lowercased() != "no" {
                package.spineIDRefs.append(idref)
            }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentText += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let localName = elementName.components(separatedBy: ":").last?.lowercased() ?? elementName.lowercased()
        let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            switch localName {
            case "title":
                if package.title.isEmpty { package.title = trimmed }
            case "creator":
                if package.author.isEmpty { package.author = trimmed }
            case "description":
                if package.description.isEmpty { package.description = trimmed }
            default:
                break
            }
        }
        currentElement = ""
        currentText = ""
    }
}

private final class NCXXMLParser: NSObject, XMLParserDelegate {
    private var entries: [(src: String, label: String)] = []
    private var inNavLabel = false
    private var inText = false
    private var currentLabel = ""

    static func parse(data: Data) -> [(src: String, label: String)] {
        let delegate = NCXXMLParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.entries
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let local = elementName.components(separatedBy: ":").last?.lowercased() ?? elementName.lowercased()
        if local == "navlabel" {
            inNavLabel = true
            currentLabel = ""
        } else if local == "text", inNavLabel {
            inText = true
        } else if local == "content", let src = attributeDict["src"] {
            let trimmed = currentLabel.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                entries.append((src, trimmed))
            }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inText { currentLabel += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let local = elementName.components(separatedBy: ":").last?.lowercased() ?? elementName.lowercased()
        if local == "text" { inText = false }
        if local == "navlabel" { inNavLabel = false }
    }
}
