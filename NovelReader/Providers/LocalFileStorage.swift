import Foundation

/// Manages per-book sandboxed storage under Application Support/NovelReader/Books/<bookID>.
enum LocalFileStorage {
    static var booksRootDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("NovelReader/Books", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func bookDirectory(for bookID: UUID, root: URL? = nil) throws -> URL {
        let dir = (root ?? booksRootDirectory).appendingPathComponent(bookID.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func normalizedTXTURL(for bookID: UUID, root: URL? = nil) -> URL {
        (root ?? booksRootDirectory)
            .appendingPathComponent(bookID.uuidString, isDirectory: true)
            .appendingPathComponent("book.txt")
    }

    /// Raw unmodified source bytes of an imported TXT so the user can re-decode with another encoding later.
    static func originalTXTRawURL(for bookID: UUID, root: URL? = nil) -> URL {
        (root ?? booksRootDirectory)
            .appendingPathComponent(bookID.uuidString, isDirectory: true)
            .appendingPathComponent("original.raw")
    }

    static func epubExtractDirectory(for bookID: UUID, root: URL? = nil) -> URL {
        (root ?? booksRootDirectory)
            .appendingPathComponent(bookID.uuidString, isDirectory: true)
            .appendingPathComponent("epub", isDirectory: true)
    }

    static func cbzExtractDirectory(for bookID: UUID, root: URL? = nil) -> URL {
        (root ?? booksRootDirectory)
            .appendingPathComponent(bookID.uuidString, isDirectory: true)
            .appendingPathComponent("cbz", isDirectory: true)
    }

    /// Sandboxed copy of an imported PDF, so the book keeps working after the source URL is revoked.
    static func pdfCopyURL(for bookID: UUID, root: URL? = nil) -> URL {
        (root ?? booksRootDirectory)
            .appendingPathComponent(bookID.uuidString, isDirectory: true)
            .appendingPathComponent("book.pdf")
    }

    static func deleteBookFiles(for bookID: UUID, root: URL? = nil) {
        let dir = (root ?? booksRootDirectory).appendingPathComponent(bookID.uuidString, isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
    }

    static func saveCustomCover(_ rawImageData: Data, for bookID: UUID, root: URL? = nil) throws -> String {
        let dir = try bookDirectory(for: bookID, root: root)
        let fileName = "custom_cover_\(Int(Date().timeIntervalSince1970)).jpg"
        let dest = dir.appendingPathComponent(fileName)
        try rawImageData.write(to: dest, options: .atomic)
        return fileName
    }

    static func booksStorageSizeBytes(root: URL? = nil) -> Int64 {
        let dir = root ?? booksRootDirectory
        guard let enumerator = FileManager.default.enumerator(
            at: dir,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                total += Int64(size)
            }
        }
        return total
    }
}
