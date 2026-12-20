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
        let parsedURL = Self.parseChapterURL(chapter.url)
        let fileURL = try LocalArchiveSafety.sandboxedURL(parsedURL.filePath, relativeTo: extractDir, root: extractDir, percentEncoded: false)
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw BookProviderError.fileNotFound(chapter.url)
        }
        let rawData = try Data(contentsOf: fileURL)
        let fullHTML = try LocalTXTProvider.decodeText(from: rawData)
        let html: String
        if let startID = parsedURL.startFragment {
            html = Self.extractFragmentHTML(fromXHTML: fullHTML, startID: startID, endID: parsedURL.endFragment) ?? fullHTML
        } else {
            html = fullHTML
        }
        let rich = try EPUBRichContentParser.extractRichContent(fromXHTML: html)
        if !rich.footnotes.isEmpty || !rich.tables.isEmpty || !rich.codeBlocks.isEmpty {
            await MainActor.run {
                EPUBRichContentStore.shared.store(
                    bookID: book.id,
                    chapterURL: chapter.url,
                    footnotes: rich.footnotes,
                    tables: rich.tables,
                    codeBlocks: rich.codeBlocks
                )
            }
        }
        let text = rich.plainText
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
        let parsedURL = Self.parseChapterURL(chapter.url)
        guard let fileURL = try? LocalArchiveSafety.sandboxedURL(parsedURL.filePath, relativeTo: extractDir, root: extractDir, percentEncoded: false),
              let fullHTML = try? LocalTXTProvider.decodeText(from: Data(contentsOf: fileURL)) else { return [] }
        let html: String
        if let startID = parsedURL.startFragment {
            html = Self.extractFragmentHTML(fromXHTML: fullHTML, startID: startID, endID: parsedURL.endFragment) ?? fullHTML
        } else {
            html = fullHTML
        }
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
            guard !buffer.isEmpty else { return }
            let collapsed = Self.collapseWhitespace(buffer)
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

    /// Single-pass O(N) whitespace normalization replacing NBSP and ASCII whitespace runs without regex overhead.
    private static func collapseWhitespace(_ input: String) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(input.unicodeScalars.count)
        var pendingSpace = false
        for scalar in input.unicodeScalars {
            if scalar == " " || scalar == "\t" || scalar == "\r" || scalar == "\n" || scalar == "\u{00A0}" {
                if !scalars.isEmpty {
                    pendingSpace = true
                }
            } else {
                if pendingSpace {
                    scalars.append(" ")
                    pendingSpace = false
                }
                scalars.append(scalar)
            }
        }
        return String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Internal EPUB Parsing

    /// Metadata budgets prevent decompression bombs before ZIPFoundation writes any entry.
    private func preflightArchive(at source: URL, destination: URL) throws -> Archive {
        let archive = try Archive(url: source, accessMode: .read)
        try LocalArchiveSafety.preflight(archive, destination: destination)
        return archive
    }

    private func extractArchive(_ archive: Archive, to root: URL) throws {
        try LocalArchiveSafety.extract(archive, to: root)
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
        let opfURL = try LocalArchiveSafety.sandboxedURL(opfRelativePath, relativeTo: rootDir, root: rootDir)
        guard FileManager.default.fileExists(atPath: opfURL.path) else {
            throw BookProviderError.invalidEPUB("缺少 OPF 文件：\(opfRelativePath)")
        }

        let opfData = try Data(contentsOf: opfURL)
        let opf = try OPFXMLParser.parse(data: opfData)
        let opfDir = opfURL.deletingLastPathComponent()
        let rootPath = LocalArchiveSafety.canonicalPath(for: rootDir)

        func relativeToRoot(_ href: String, directory: URL? = nil) throws -> String {
            let url = try LocalArchiveSafety.sandboxedURL(href, relativeTo: directory ?? opfDir, root: rootDir, canonicalRootPath: rootPath)
            return String(url.path.dropFirst(rootPath.count + 1))
        }

        struct TOCEntry {
            let relPath: String
            let fragment: String?
            let label: String
            let depth: Int
        }

        // Parse EPUB 3 nav (explicitly preferring epub:type="toc", skipping landmarks/page-list)
        var navEntries: [TOCEntry] = []
        var navRelPath: String? = nil
        if let navItem = opf.manifest.values.first(where: { ($0.properties ?? "").contains("nav") }) {
            let navURL = try LocalArchiveSafety.sandboxedURL(navItem.href, relativeTo: opfDir, root: rootDir, canonicalRootPath: rootPath)
            navRelPath = try? relativeToRoot(navItem.href)
            if let navData = try? Data(contentsOf: navURL),
               let navHTML = try? LocalTXTProvider.decodeText(from: navData),
               let doc = try? SwiftSoup.parse(navHTML),
               let navElements = try? doc.select("nav") {
                let tocNavs = navElements.array().filter { nav in
                    let epubType = ((try? nav.attr("epub:type")) ?? "").lowercased()
                    let role = ((try? nav.attr("role")) ?? "").lowercased()
                    return epubType.contains("toc") || role == "doc-toc"
                }
                let fallbackNavs = navElements.array().filter { nav in
                    let epubType = ((try? nav.attr("epub:type")) ?? "").lowercased()
                    return !epubType.contains("landmarks") && !epubType.contains("page-list")
                }
                let selectedNavs = !tocNavs.isEmpty ? tocNavs : fallbackNavs
                let navDir = navURL.deletingLastPathComponent()
                for nav in selectedNavs {
                    guard let links = try? nav.select("a[href]") else { continue }
                    for link in links {
                        guard let href = try? link.attr("href"),
                              let label = try? link.text().trimmingCharacters(in: .whitespacesAndNewlines),
                              !label.isEmpty else { continue }
                        let split = Self.splitHrefFragment(href)
                        guard !split.path.isEmpty,
                              let key = try? relativeToRoot(split.path, directory: navDir) else { continue }
                        let depth = Self.nestingDepth(of: link, inside: nav)
                        navEntries.append(TOCEntry(relPath: key, fragment: split.fragment, label: label, depth: depth))
                    }
                }
            }
        }

        // Also parse EPUB 2 NCX so we can prefer whichever TOC is richer and backfill any gaps
        var ncxEntries: [TOCEntry] = []
        if let ncxID = opf.spineTOCId ?? opf.manifest.first(where: { $0.value.mediaType.contains("dtbncx") })?.key,
           let ncxItem = opf.manifest[ncxID] {
            let ncxURL = try LocalArchiveSafety.sandboxedURL(ncxItem.href, relativeTo: opfDir, root: rootDir, canonicalRootPath: rootPath)
            if let ncxData = try? Data(contentsOf: ncxURL) {
                let ncxDir = ncxURL.deletingLastPathComponent()
                for entry in NCXXMLParser.parse(data: ncxData) {
                    let split = Self.splitHrefFragment(entry.src)
                    guard !split.path.isEmpty,
                          let key = try? relativeToRoot(split.path, directory: ncxDir) else { continue }
                    ncxEntries.append(TOCEntry(relPath: key, fragment: split.fragment, label: entry.label, depth: entry.depth))
                }
            }
        }

        let primaryTOC = navEntries.count >= ncxEntries.count ? navEntries : ncxEntries
        let secondaryTOC = navEntries.count >= ncxEntries.count ? ncxEntries : navEntries

        var tocByPath: [String: [TOCEntry]] = [:]
        for entry in primaryTOC {
            tocByPath[entry.relPath, default: []].append(entry)
        }
        var secondaryTitleByPath: [String: String] = [:]
        for entry in secondaryTOC {
            if secondaryTitleByPath[entry.relPath] == nil {
                secondaryTitleByPath[entry.relPath] = entry.label
            }
        }

        // Build ordered chapters from spine, expanding multi-chapter #fragment files and skipping raw nav HTML
        var chapters: [ChapterMeta] = []
        let hasMultipleSpineItems = opf.spineIDRefs.count > 1
        for idref in opf.spineIDRefs {
            guard let item = opf.manifest[idref] else { continue }
            let relPath = try relativeToRoot(item.href)

            // Skip the EPUB 3 navigation TOC document itself if accidentally listed in <spine>
            if hasMultipleSpineItems,
               (item.properties ?? "").contains("nav") || relPath == navRelPath {
                continue
            }

            let fileEntries = tocByPath[relPath] ?? []
            // Collect entries with distinct non-empty fragments (single-file multi-chapter EPUBs)
            var distinctAnchored: [TOCEntry] = []
            var seenFragments: Set<String> = []
            for entry in fileEntries {
                if let frag = entry.fragment, !frag.isEmpty, seenFragments.insert(frag).inserted {
                    distinctAnchored.append(entry)
                }
            }

            if distinctAnchored.count >= 2 {
                for i in 0..<distinctAnchored.count {
                    let current = distinctAnchored[i]
                    let nextFrag = (i + 1 < distinctAnchored.count) ? distinctAnchored[i + 1].fragment : nil
                    let encodedURL = Self.encodeChapterURL(
                        filePath: relPath,
                        startFragment: current.fragment,
                        endFragment: nextFrag
                    )
                    chapters.append(ChapterMeta(
                        index: chapters.count,
                        title: current.label,
                        url: encodedURL
                    ))
                }
                continue
            }

            // Single chapter per spine file: if both a Volume wrapper and a Chapter child point to
            // this same file, prefer the deepest (most specific) chapter label.
            let bestTOCTitle: String? = fileEntries.max(by: { $0.depth < $1.depth })?.label
                ?? secondaryTitleByPath[relPath]
            let chapterTitle = bestTOCTitle
                ?? extractHeadingTitle(at: rootDir.appendingPathComponent(relPath), bookTitle: opf.title)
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

    // MARK: - Fragment URL & DOM Section Extraction Helpers

    private static let fragmentMarker = "#guanye_frag="

    static func splitHrefFragment(_ href: String) -> (path: String, fragment: String?) {
        let parts = href.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        let pathPart = parts.first.map(String.init) ?? href
        let rawFrag = parts.count > 1 ? String(parts[1]) : nil
        let decodedFrag = rawFrag.flatMap { ($0.removingPercentEncoding ?? $0).trimmingCharacters(in: .whitespacesAndNewlines) }
        return (pathPart, (decodedFrag?.isEmpty == false) ? decodedFrag : nil)
    }

    static func encodeChapterURL(filePath: String, startFragment: String?, endFragment: String?) -> String {
        guard let startFragment, !startFragment.isEmpty else { return filePath }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let encStart = startFragment.addingPercentEncoding(withAllowedCharacters: allowed) ?? startFragment
        if let endFragment, !endFragment.isEmpty {
            let encEnd = endFragment.addingPercentEncoding(withAllowedCharacters: allowed) ?? endFragment
            return "\(filePath)\(fragmentMarker)\(encStart)&end=\(encEnd)"
        }
        return "\(filePath)\(fragmentMarker)\(encStart)"
    }

    static func parseChapterURL(_ chapterURL: String) -> (filePath: String, startFragment: String?, endFragment: String?) {
        guard let markerRange = chapterURL.range(of: fragmentMarker) else {
            return (chapterURL, nil, nil)
        }
        let filePath = String(chapterURL[..<markerRange.lowerBound])
        let payload = String(chapterURL[markerRange.upperBound...])
        let parts = payload.components(separatedBy: "&end=")
        let start = parts.first?.removingPercentEncoding
        let end = parts.count > 1 ? parts[1].removingPercentEncoding : nil
        return (filePath, (start?.isEmpty == false) ? start : nil, (end?.isEmpty == false) ? end : nil)
    }

    private static func nestingDepth(of link: Element, inside nav: Element) -> Int {
        var depth = 0
        var cur = link.parent()
        while let node = cur, node !== nav {
            let tag = node.tagName().lowercased()
            if tag == "ol" || tag == "ul" {
                depth += 1
            }
            cur = node.parent()
        }
        return max(1, depth)
    }

    /// Slices the XHTML DOM between `#startID` (inclusive) and `#endID` (exclusive) for multi-chapter files.
    static func extractFragmentHTML(fromXHTML html: String, startID: String, endID: String?) -> String? {
        guard let doc = try? SwiftSoup.parse(html), let body = doc.body() else { return nil }

        func findAnchor(_ id: String) -> Element? {
            if let byID = try? doc.getElementById(id) { return byID }
            let escaped = id.replacingOccurrences(of: "\"", with: "\\\"")
            return try? body.select("[id=\"\(escaped)\"], [name=\"\(escaped)\"]").first()
        }

        func promoteInlineAnchor(_ element: Element) -> Element {
            let tag = element.tagName().lowercased()
            if (tag == "a" || tag == "span"),
               ((try? element.text().trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) ?? true),
               let parent = element.parent() {
                let pTag = parent.tagName().lowercased()
                if ["h1", "h2", "h3", "h4", "h5", "h6", "p", "div"].contains(pTag) {
                    return parent
                }
            }
            return element
        }

        guard let rawStart = findAnchor(startID) else { return nil }
        let startEl = promoteInlineAnchor(rawStart)
        let endEl = endID.flatMap(findAnchor).map(promoteInlineAnchor)

        func ancestors(of element: Element) -> Set<ObjectIdentifier> {
            var set: Set<ObjectIdentifier> = []
            var cur: Element? = element
            while let node = cur {
                set.insert(ObjectIdentifier(node))
                cur = node.parent()
            }
            return set
        }

        let startAncestors = ancestors(of: startEl)
        let endAncestors = endEl.map(ancestors(of:)) ?? []
        let startObj = ObjectIdentifier(startEl)
        let endObj = endEl.map(ObjectIdentifier.init)

        var collecting = false
        var stopped = false
        var chunks: [String] = []

        func walk(_ node: Node) {
            if stopped { return }
            let oid = ObjectIdentifier(node)
            if oid == endObj {
                stopped = true
                return
            }
            if !collecting {
                if oid == startObj {
                    collecting = true
                    if endAncestors.contains(oid) {
                        for child in node.getChildNodes() { walk(child) }
                    } else if let htmlFrag = try? node.outerHtml() {
                        chunks.append(htmlFrag)
                    }
                    return
                }
                if startAncestors.contains(oid) {
                    for child in node.getChildNodes() { walk(child) }
                }
                return
            }

            if endAncestors.contains(oid) {
                for child in node.getChildNodes() { walk(child) }
            } else if let htmlFrag = try? node.outerHtml() {
                chunks.append(htmlFrag)
            }
        }

        for child in body.getChildNodes() {
            walk(child)
            if stopped { break }
        }

        guard !chunks.isEmpty else { return nil }
        return "<html><body>\(chunks.joined(separator: "\n"))</body></html>"
    }

    /// Reads the leading 16 KB of an XHTML file to extract its real chapter heading during TOC build,
    /// filtering out generic `<title>` placeholders ("Unknown", "Untitled", book title repeated).
    private func extractHeadingTitle(at fileURL: URL, bookTitle: String) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return nil }
        defer { try? handle.close() }
        guard let prefixData = try? handle.read(upToCount: 16_384), !prefixData.isEmpty else {
            return nil
        }
        let html = (try? LocalTXTProvider.decodeText(from: prefixData))
            ?? String(decoding: prefixData, as: UTF8.self)
        guard let doc = try? SwiftSoup.parse(html) else {
            return nil
        }
        let normalizedBookTitle = bookTitle.trimmingCharacters(in: .whitespacesAndNewlines)

        func isValidHeading(_ candidate: String?) -> String? {
            guard let raw = candidate?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty, raw.count <= 80 else { return nil }
            let lower = raw.lowercased()
            let genericPlaceholders: Set<String> = [
                "unknown", "untitled", "未知", "无标题", "index", "document", "body", "text", "chapter"
            ]
            if genericPlaceholders.contains(lower) { return nil }
            if !normalizedBookTitle.isEmpty, raw == normalizedBookTitle { return nil }
            return raw
        }

        if let heading = isValidHeading(try? doc.select("h1, h2, h3, h4").first()?.text()) {
            return heading
        }
        if let classed = isValidHeading(try? doc.select("[class*=title], [class*=head], [class*=chap]").first()?.text()) {
            return classed
        }
        if let paragraphs = try? doc.select("p").array().prefix(4) {
            for p in paragraphs {
                if let text = isValidHeading(try? p.text()),
                   text.count <= 48,
                   let regex = LocalTXTProvider.defaultHeadingRegex,
                   regex.firstMatch(in: text, range: NSRange(location: 0, length: text.utf16.count)) != nil {
                    return text
                }
            }
        }
        if let title = isValidHeading(try? doc.title()) {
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
    private var entries: [(src: String, label: String, depth: Int)] = []
    private var navPointDepth = 0
    private var inNavLabel = false
    private var inText = false
    private var currentLabel = ""

    static func parse(data: Data) -> [(src: String, label: String, depth: Int)] {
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
        if local == "navpoint" {
            navPointDepth += 1
            currentLabel = ""
        } else if local == "navlabel" {
            inNavLabel = true
            currentLabel = ""
        } else if local == "text", inNavLabel {
            inText = true
        } else if local == "content", let src = attributeDict["src"] {
            let trimmed = currentLabel.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                entries.append((src, trimmed, max(1, navPointDepth)))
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
        if local == "navpoint" { navPointDepth = max(0, navPointDepth - 1) }
    }
}
