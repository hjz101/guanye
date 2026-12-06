import Foundation
import SwiftData

enum AppFileImport {
    /// Only parsing/copying happens before the lock gate; model and UI commits happen afterwards.
    static func prepare(_ url: URL) async throws -> ImportedLocalBook? {
        let ext = url.pathExtension.lowercased()
        if LocalAudioProvider.supportedExtensions.contains(ext) {
            return try await LocalAudioProvider().importAudioFiles(from: [url])
        }
        guard ext == "epub" || ext == "txt" else { return nil }
        return try await Task.detached(priority: .userInitiated) {
            if ext == "epub" { return try LocalEPUBProvider().importFile(from: url) }
            return try LocalTXTProvider().importFile(from: url)
        }.value
    }

    @MainActor
    static func commitBook(_ imported: ImportedLocalBook, originalURL: URL, modelContext: ModelContext) throws {
        let book = Book(
            id: imported.bookID, title: imported.title, author: imported.author, intro: imported.intro,
            sourceType: imported.sourceType, sourceIdentifier: imported.bookID.uuidString,
            bookURL: originalURL.lastPathComponent, coverLocalPath: imported.coverLocalPath,
            totalChapters: imported.chapters.count
        )
        modelContext.insert(book)
        for meta in imported.chapters {
            modelContext.insert(Chapter(index: meta.index, title: meta.title, url: meta.url,
                byteOffset: meta.byteOffset, byteLength: meta.byteLength, book: book))
        }
        try modelContext.save()
    }
}
