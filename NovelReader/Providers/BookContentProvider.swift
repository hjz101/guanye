import Foundation

/// Value-type chapter metadata returned by any BookContentProvider.
struct ChapterMeta: Codable, Sendable, Hashable {
    let index: Int
    let title: String
    let url: String
    let byteOffset: Int64
    let byteLength: Int

    init(index: Int, title: String, url: String = "", byteOffset: Int64 = 0, byteLength: Int = 0) {
        self.index = index
        self.title = title
        self.url = url
        self.byteOffset = byteOffset
        self.byteLength = byteLength
    }
}

/// Value-type search result returned by online providers (Custom API / Legado 3.0).
struct SearchBookResult: Identifiable, Codable, Sendable, Hashable {
    let id: String
    let title: String
    let author: String
    let intro: String
    let coverURL: String?
    let bookURL: String
    let tocURL: String
    let latestChapter: String?
    let sourceName: String
    let sourceIdentifier: String
    let sourceType: BookSourceType
    var wordCount: String? = nil
    var kind: String? = nil
}

/// Unified descriptor passed to providers so providers stay decoupled from SwiftData ModelContext.
struct BookDescriptor: Sendable {
    let id: UUID
    let title: String
    let sourceType: BookSourceType
    let sourceIdentifier: String
    let bookURL: String
    let tocURL: String
    var txtChapterRule: TXTChapterRule? = nil

    @MainActor
    init(book: Book) {
        self.id = book.id
        self.title = book.title
        self.sourceType = book.sourceType
        self.sourceIdentifier = book.sourceIdentifier
        self.bookURL = book.bookURL
        self.tocURL = book.tocURL
        self.txtChapterRule = book.txtChapterConfiguration?.rule
    }

    init(
        id: UUID,
        title: String,
        sourceType: BookSourceType,
        sourceIdentifier: String,
        bookURL: String = "",
        tocURL: String = ""
    ) {
        self.id = id
        self.title = title
        self.sourceType = sourceType
        self.sourceIdentifier = sourceIdentifier
        self.bookURL = bookURL
        self.tocURL = tocURL
    }
}

enum BookProviderError: LocalizedError, Sendable {
    case fileNotFound(String)
    case unsupportedEncoding
    case invalidEPUB(String)
    case networkError(String)
    case parseError(String)
    case notConfigured(String)

    var errorDescription: String? {
        switch self {
        case .fileNotFound(let msg): return "找不到文件：\(msg)"
        case .unsupportedEncoding: return "无法识别该文本文件的字符编码"
        case .invalidEPUB(let msg): return "EPUB 解析失败：\(msg)"
        case .networkError(let msg): return "网络请求失败：\(msg)"
        case .parseError(let msg): return "内容解析失败：\(msg)"
        case .notConfigured(let msg): return "配置缺失：\(msg)"
        }
    }
}

/// Unified content provider contract implemented by Local TXT, Local EPUB, Custom API, and Legado 3.0.
protocol BookContentProvider: Sendable {
    func fetchChapters(for book: BookDescriptor) async throws -> [ChapterMeta]
    func fetchContent(for book: BookDescriptor, chapter: ChapterMeta) async throws -> String
}
