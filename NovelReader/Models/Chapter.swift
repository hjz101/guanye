import Foundation
import SwiftData

@Model
final class Chapter {
    #Index<Chapter>([\.index])

    @Attribute(.unique) var id: UUID
    var index: Int
    var title: String
    /// Relative path inside EPUB directory, or remote URL for online chapters.
    var url: String
    /// Byte offset inside normalized UTF-8 book.txt (for TXT files).
    var byteOffset: Int64
    /// Byte length inside normalized UTF-8 book.txt (for TXT files).
    var byteLength: Int
    /// Cached chapter plain text for online books (nil if not yet fetched).
    @Attribute(.externalStorage) var cachedContent: String?
    /// Cached serialized `ChapterCommentsBundle` JSON for paragraph/god/chapter comments.
    @Attribute(.externalStorage) var cachedCommentsJSON: String?

    var book: Book?

    var isCached: Bool {
        if let cachedContent, !cachedContent.isEmpty {
            return true
        }
        return byteLength > 0 || book?.sourceType == .localEPUB || book?.sourceType == .localAudio
    }

    init(
        id: UUID = UUID(),
        index: Int,
        title: String,
        url: String = "",
        byteOffset: Int64 = 0,
        byteLength: Int = 0,
        cachedContent: String? = nil,
        book: Book? = nil
    ) {
        self.id = id
        self.index = index
        self.title = title
        self.url = url
        self.byteOffset = byteOffset
        self.byteLength = byteLength
        self.cachedContent = cachedContent
        self.book = book
    }

    var meta: ChapterMeta {
        ChapterMeta(index: index, title: title, url: url, byteOffset: byteOffset, byteLength: byteLength)
    }
}
