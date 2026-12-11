import Foundation
import PDFKit

/// Imports a local `.pdf` by copying it into the book sandbox and reading its outline / page count
/// through `PDFKit` (zero third-party dependency).
struct LocalPDFProvider: Sendable {
    let storageRoot: URL?

    init(storageRoot: URL? = nil) {
        self.storageRoot = storageRoot
    }

    func importFile(from sourceURL: URL, bookID: UUID = UUID()) throws -> ImportedLocalBook {
        let didAccess = sourceURL.startAccessingSecurityScopedResource()
        defer { if didAccess { sourceURL.stopAccessingSecurityScopedResource() } }

        _ = try LocalFileStorage.bookDirectory(for: bookID, root: storageRoot)
        let destination = LocalFileStorage.pdfCopyURL(for: bookID, root: storageRoot)

        // Copy into the sandbox first: the source's security scope is revoked as soon as import ends.
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.copyItem(at: sourceURL, to: destination)

        guard let document = PDFDocument(url: destination), document.pageCount > 0 else {
            try? FileManager.default.removeItem(at: destination)
            throw BookProviderError.invalidEPUB("PDF 无法打开或没有页面")
        }

        // One chapter per outline destination when the PDF has a usable outline, else a single chapter.
        var chapters: [ChapterMeta] = []
        let outlineEntries = Self.flattenOutline(document)
        if outlineEntries.count > 1 {
            for (offset, entry) in outlineEntries.enumerated() {
                chapters.append(ChapterMeta(index: offset, title: entry.title, url: "page:\(entry.pageIndex)"))
            }
        } else {
            chapters.append(ChapterMeta(index: 0, title: sourceURL.deletingPathExtension().lastPathComponent, url: "page:0"))
        }

        let title = document.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String
        let author = document.documentAttributes?[PDFDocumentAttribute.authorAttribute] as? String

        return ImportedLocalBook(
            bookID: bookID,
            title: (title?.isEmpty == false ? title! : sourceURL.deletingPathExtension().lastPathComponent),
            author: author ?? "",
            intro: "本地 PDF · \(document.pageCount) 页",
            sourceType: .localPDF,
            coverLocalPath: nil,
            chapters: chapters
        )
    }

    /// Flat list of outline destinations in reading order, filtered to entries that resolve to a page.
    static func flattenOutline(_ document: PDFDocument) -> [(title: String, pageIndex: Int)] {
        guard let root = document.outlineRoot else { return [] }
        var result: [(String, Int)] = []
        func walk(_ node: PDFOutline, depth: Int) {
            guard depth < 3 else { return } // Guard against cyclic outlines.
            for index in 0..<node.numberOfChildren {
                guard let child = node.child(at: index) else { continue }
                let title = (child.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let destination = child.destination ?? (child.action as? PDFActionGoTo)?.destination
                if !title.isEmpty, let page = destination?.page {
                    let pageIndex = document.index(for: page)
                    if pageIndex != NSNotFound, pageIndex >= 0, pageIndex < document.pageCount,
                       result.last?.1 != pageIndex {
                        result.append((title, pageIndex))
                    }
                }
                walk(child, depth: depth + 1)
            }
        }
        walk(root, depth: 0)
        return result
    }

    /// Page index encoded in a PDF chapter's `url` (`page:<n>`), clamped to the document.
    static func pageIndex(fromChapterURL url: String, pageCount: Int) -> Int {
        guard url.hasPrefix("page:"), let raw = Int(url.dropFirst(5)) else { return 0 }
        return min(max(0, raw), max(0, pageCount - 1))
    }
}
