import Foundation
import ZIPFoundation

/// Imports local `.cbz` (a ZIP of images) as a manga book, reusing EPUB-grade ZIP safety limits.
struct LocalCBZProvider: Sendable {
    let storageRoot: URL?

    init(storageRoot: URL? = nil) {
        self.storageRoot = storageRoot
    }

    /// Natural-order entry names: `page2.jpg` before `page10.jpg`.
    ///
    /// Comics are exported with zero-padded or plain numeric names; plain string sorting would put
    /// page 10 before page 2. Digits are compared numerically inside a numeric run only.
    static func naturalSortedImageEntries(_ names: [String]) -> [String] {
        names.sorted { lhs, rhs in
            let l = Array(lhs.lowercased())
            let r = Array(rhs.lowercased())
            var i = 0, j = 0
            while i < l.count, j < r.count {
                if l[i].isNumber, r[j].isNumber {
                    var li = i, ri = j
                    while li < l.count, l[li].isNumber { li += 1 }
                    while ri < r.count, r[ri].isNumber { ri += 1 }
                    let ln = Int(String(l[i..<li])) ?? 0
                    let rn = Int(String(r[j..<ri])) ?? 0
                    if ln != rn { return ln < rn }
                    i = li; j = ri
                } else {
                    if l[i] != r[j] { return l[i] < r[j] }
                    i += 1; j += 1
                }
            }
            let lRest = l.count - i
            let rRest = r.count - j
            if lRest != rRest { return lRest < rRest }
            return lhs < rhs
        }
    }

    static let supportedExtensions: Set<String> = ["jpg", "jpeg", "png", "webp", "gif", "heic"]

    func importFile(from sourceURL: URL, bookID: UUID = UUID()) throws -> ImportedLocalBook {
        let didAccess = sourceURL.startAccessingSecurityScopedResource()
        defer { if didAccess { sourceURL.stopAccessingSecurityScopedResource() } }

        _ = try LocalFileStorage.bookDirectory(for: bookID, root: storageRoot)
        let extractDir = LocalFileStorage.cbzExtractDirectory(for: bookID, root: storageRoot)
        if FileManager.default.fileExists(atPath: extractDir.path) {
            try FileManager.default.removeItem(at: extractDir)
        }
        var imported = false
        defer { if !imported { try? FileManager.default.removeItem(at: extractDir) } }

        let archive = try Archive(url: sourceURL, accessMode: .read)
        try LocalArchiveSafety.preflight(archive, destination: extractDir)
        try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)
        try LocalArchiveSafety.extract(archive, to: extractDir)

        let images = archive.compactMap { entry -> String? in
            guard entry.type != .directory else { return nil }
            let ext = (entry.path as NSString).pathExtension.lowercased()
            guard Self.supportedExtensions.contains(ext),
                  !entry.path.contains("__MACOSX"),
                  !(entry.path as NSString).lastPathComponent.hasPrefix(".") else { return nil }
            return entry.path
        }
        let ordered = Self.naturalSortedImageEntries(images)
        guard !ordered.isEmpty else {
            throw BookProviderError.invalidEPUB("CBZ 中没有可用的图片页面")
        }

        imported = true
        return ImportedLocalBook(
            bookID: bookID,
            title: sourceURL.deletingPathExtension().lastPathComponent,
            author: "",
            intro: "本地漫画 · \(ordered.count) 页",
            sourceType: .localCBZ,
            coverLocalPath: ordered.first.map { "cbz/\($0)" },
            chapters: [ChapterMeta(index: 0, title: "全一话", url: ordered.joined(separator: "\n"))]
        )
    }

    /// Ordered local image URLs for a CBZ book's page list.
    func imageURLs(for bookID: UUID, pageList: String) -> [URL] {
        let root = LocalFileStorage.cbzExtractDirectory(for: bookID, root: storageRoot)
        return pageList.split(separator: "\n").compactMap { relative in
            let url = root.appendingPathComponent(String(relative)).standardizedFileURL
            guard url.path.hasPrefix(root.standardizedFileURL.path + "/") else { return nil }
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
    }
}
