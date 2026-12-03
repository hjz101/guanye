import Foundation
import SwiftData

@Model
final class Bookmark {
    @Attribute(.unique) var id: UUID
    var chapterIndex: Int
    var chapterTitle: String
    var charOffset: Int
    var excerpt: String
    var note: String
    var createdAt: Date

    var book: Book?

    init(
        id: UUID = UUID(),
        chapterIndex: Int,
        chapterTitle: String,
        charOffset: Int,
        excerpt: String,
        note: String = "",
        createdAt: Date = .now,
        book: Book? = nil
    ) {
        self.id = id
        self.chapterIndex = chapterIndex
        self.chapterTitle = chapterTitle
        self.charOffset = charOffset
        self.excerpt = excerpt
        self.note = note
        self.createdAt = createdAt
        self.book = book
    }
}
