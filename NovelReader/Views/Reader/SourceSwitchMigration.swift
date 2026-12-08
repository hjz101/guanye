import SwiftData

@MainActor
enum SourceSwitchMigration {
    /// Flush prior edits before the atomic directory replacement so a failed save can
    /// roll back only this migration, including chapter deletions and source metadata.
    static func apply(to book: Book, candidate: SearchBookResult, targetType: BookSourceType,
                      chapters: [ChapterMeta], currentChapterTitle: String, context: ModelContext,
                      beforeChange: () -> Void) throws {
        guard !chapters.isEmpty else { throw BookProviderError.parseError("新书源未解析到目录章节") }
        try context.save()
        beforeChange()
        let position = SourceSwitchPolicy.chapterPosition(chapters, title: currentChapterTitle, fallback: book.currentChapterIndex)
        do {
            for old in book.chapters { context.delete(old) }
            book.sourceType = targetType
            book.sourceIdentifier = candidate.sourceIdentifier
            book.bookURL = candidate.bookURL
            book.tocURL = candidate.tocURL
            if let cover = candidate.coverURL, !cover.isEmpty { book.coverRemoteURL = cover }
            book.totalChapters = chapters.count
            book.currentChapterIndex = position
            book.currentCharOffset = 0
            var created: [Chapter] = []
            for meta in chapters {
                let chapter = Chapter(index: meta.index, title: meta.title, url: meta.url,
                                      byteOffset: meta.byteOffset, byteLength: meta.byteLength, book: book)
                context.insert(chapter)
                created.append(chapter)
            }
            book.chapters = created
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }
}
