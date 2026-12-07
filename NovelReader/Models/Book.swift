import Foundation
import SwiftData

enum BookSourceType: String, Codable, CaseIterable, Sendable {
    case localTXT
    case localEPUB
    case localAudio
    case customAPI
    case legadoSource
    case legadoAudio
    case legadoManga
    case legadoVideo

    var isAudio: Bool {
        self == .localAudio || self == .legadoAudio
    }

    var isManga: Bool {
        self == .legadoManga
    }

    var isVideo: Bool {
        self == .legadoVideo
    }

    var isLegadoBacked: Bool {
        self == .legadoSource || self == .legadoAudio || self == .legadoManga || self == .legadoVideo
    }

    var displayName: String {
        switch self {
        case .localTXT: return "本地 TXT"
        case .localEPUB: return "本地 EPUB"
        case .localAudio: return "本地有声"
        case .customAPI: return "自有 API"
        case .legadoSource: return "书源 3.0"
        case .legadoAudio: return "有声书源"
        case .legadoManga: return "漫画书源"
        case .legadoVideo: return "短剧视频"
        }
    }
}

enum BookMediaCategory: String, CaseIterable, Identifiable, Sendable {
    case novel
    case manga
    case audio
    case video

    var id: String { rawValue }

    var label: String {
        switch self {
        case .novel: return "小说"
        case .manga: return "漫画"
        case .audio: return "听书"
        case .video: return "短剧"
        }
    }

    var systemImage: String {
        switch self {
        case .novel: return "book.closed"
        case .manga: return "photo.on.rectangle.angled"
        case .audio: return "headphones"
        case .video: return "play.rectangle"
        }
    }

    var unitLabel: String {
        switch self {
        case .novel, .audio: return "章"
        case .manga: return "话"
        case .video: return "集"
        }
    }

    /// Always returns exactly 4 compact filter choices for the Bookshelf pop-out capsule bar:
    /// when `selected == nil` ("全部"), shows `[小说, 漫画, 听书, 短剧]`;
    /// when a specific category is active, replaces it with `nil` ("全部") at the front so returning to all is one tap.
    static func popoutChoices(selected: BookMediaCategory?) -> [BookMediaCategory?] {
        guard let selected else {
            return allCases.map { Optional($0) }
        }
        return [nil] + allCases.filter { $0 != selected }.map { Optional($0) }
    }
}

@Model
final class Book {
    @Attribute(.unique) var id: UUID
    var title: String
    var author: String
    var intro: String
    var sourceTypeRaw: String
    /// Local storage folder name, custom API book ID, or Legado source URL.
    var sourceIdentifier: String
    /// Remote book detail URL (for online books) or original file name (for local books).
    var bookURL: String
    /// Remote TOC URL (used by Legado / online sources).
    var tocURL: String
    /// Relative path under Books/<id>/ for local cover image.
    var coverLocalPath: String?
    /// Remote cover URL for online books.
    var coverRemoteURL: String?

    var currentChapterIndex: Int
    var currentCharOffset: Int
    /// Resume position in seconds for audio books; kept separate from text character offsets.
    var audioResumeSeconds: Int = 0
    /// nil identifies a persisted record from before explicit audio progress migration.
    var audioProgressVersion: Int? = nil
    var totalChapters: Int
    @Attribute(originalName: "unreadUpdateCount") var unreadNewChapterCount: Int = 0
    /// Last successful directory check; failed, cancelled and stale requests never advance it.
    var lastUpdateCheckAt: Date? = nil

    // Preserve the existing reader and shelf API while migrating its persisted column in place.
    var unreadUpdateCount: Int {
        get { unreadNewChapterCount }
        set { unreadNewChapterCount = newValue }
    }
    /// Zero-based position in sortedChapters, like currentChapterIndex; never a source Chapter.index.
    /// nil migrates from the persisted resume position.
    var readThroughChapterIndex: Int? = nil
    /// Local discovery time, not the source's timestamp or the last successful check.
    var lastChapterDiscoveredAt: Date? = nil
    var isPinned: Bool = false
    var shelfGroup: String = ""
    var addedAt: Date
    var lastReadAt: Date

    @Relationship(deleteRule: .cascade, inverse: \Chapter.book)
    var chapters: [Chapter] = []

    @Relationship(deleteRule: .cascade, inverse: \Bookmark.book)
    var bookmarks: [Bookmark] = []

    var sourceType: BookSourceType {
        get { BookSourceType(rawValue: sourceTypeRaw) ?? .localTXT }
        set {
            // Remember the old record's meaning before automatic media detection
            // changes a known text source into an audio source.
            migrateLegacyAudioProgressIfNeeded()
            sourceTypeRaw = newValue.rawValue
        }
    }

    var isAudioBook: Bool {
        sourceType.isAudio
    }

    var isMangaBook: Bool {
        sourceType.isManga
    }

    var isVideoBook: Bool {
        sourceType.isVideo
    }

    /// Unified media classification for bookshelf filtering & badges, including legacy books
    /// whose `sourceType` was stored as `.legadoSource` before dedicated media types existed.
    var resolvedMediaCategory: BookMediaCategory {
        if isAudioBook
            || LegadoProvider.isAudioBookURL(bookURL)
            || LegadoProvider.isAudioBookURL(tocURL) {
            return .audio
        }
        if isMangaBook
            || LegadoProvider.isMangaBookURL(bookURL)
            || LegadoProvider.isMangaBookURL(tocURL) {
            return .manga
        }
        if isVideoBook
            || LegadoProvider.isVideoBookURL(bookURL)
            || LegadoProvider.isVideoBookURL(tocURL) {
            return .video
        }
        return .novel
    }

    var sortedChapters: [Chapter] {
        chapters.sorted { $0.index < $1.index }
    }

    var sortedBookmarks: [Bookmark] {
        bookmarks.sorted { $0.createdAt > $1.createdAt }
    }

    var readingProgress: Double {
        guard totalChapters > 0 else { return 0 }
        return min(max(Double(currentChapterIndex + 1) / Double(totalChapters), 0), 1)
    }

    init(
        id: UUID = UUID(),
        title: String,
        author: String = "未知作者",
        intro: String = "",
        sourceType: BookSourceType,
        sourceIdentifier: String = "",
        bookURL: String = "",
        tocURL: String = "",
        coverLocalPath: String? = nil,
        coverRemoteURL: String? = nil,
        currentChapterIndex: Int = 0,
        currentCharOffset: Int = 0,
        audioResumeSeconds: Int = 0,
        audioProgressVersion: Int? = 1,
        totalChapters: Int = 0,
        addedAt: Date = .now,
        lastReadAt: Date = .now
    ) {
        self.id = id
        self.title = title
        self.author = author
        self.intro = intro
        self.sourceTypeRaw = sourceType.rawValue
        self.sourceIdentifier = sourceIdentifier
        self.bookURL = bookURL
        self.tocURL = tocURL
        self.coverLocalPath = coverLocalPath
        self.coverRemoteURL = coverRemoteURL
        self.currentChapterIndex = currentChapterIndex
        self.currentCharOffset = currentCharOffset
        self.audioResumeSeconds = audioResumeSeconds
        self.audioProgressVersion = audioProgressVersion
        self.totalChapters = totalChapters
        self.addedAt = addedAt
        self.lastReadAt = lastReadAt
    }

    func migrateLegacyAudioProgressIfNeeded() {
        guard audioProgressVersion == nil else { return }
        // Only these source types historically stored seconds in currentCharOffset.
        // A text/aggregate record is marked examined before any later type conversion.
        if sourceType.isAudio, audioResumeSeconds == 0, currentCharOffset > 0 {
            audioResumeSeconds = currentCharOffset
        }
        audioProgressVersion = 1
    }

    var isOnlineNovel: Bool {
        (sourceType == .customAPI || sourceType.isLegadoBacked) && resolvedMediaCategory == .novel
    }

    func updateUnreadProgress(chapterIndex: Int, finishedChapter: Bool) {
        guard isOnlineNovel else { return }
        let previous = readThroughChapterIndex ?? max(-1, currentChapterIndex - 1)
        readThroughChapterIndex = max(previous, chapterIndex - (finishedChapter ? 0 : 1))
        recalculateUnreadChapters()
    }

    func recalculateUnreadChapters() {
        guard isOnlineNovel else { return }
        let through = readThroughChapterIndex ?? max(-1, currentChapterIndex - 1)
        unreadUpdateCount = max(0, chapters.count - max(0, through + 1))
    }

    @discardableResult
    func mergeOnlineDirectory(_ fetched: [ChapterMeta], in context: ModelContext, discoveredAt: Date) -> Int {
        let existing = Dictionary(chapters.map { ($0.index, $0) }, uniquingKeysWith: { first, _ in first })
        var added = 0
        for meta in fetched {
            if let chapter = existing[meta.index] {
                chapter.title = meta.title
                chapter.url = meta.url
            } else {
                context.insert(Chapter(index: meta.index, title: meta.title, url: meta.url,
                    byteOffset: meta.byteOffset, byteLength: meta.byteLength, book: self))
                added += 1
            }
        }
        totalChapters = chapters.count
        if added > 0 { lastChapterDiscoveredAt = discoveredAt }
        lastUpdateCheckAt = discoveredAt
        recalculateUnreadChapters()
        return added
    }

    static func recentlyUpdatedBefore(_ lhs: Book, _ rhs: Book) -> Bool {
        let left = lhs.lastChapterDiscoveredAt ?? .distantPast
        let right = rhs.lastChapterDiscoveredAt ?? .distantPast
        if left != right { return left > right }
        if lhs.addedAt != rhs.addedAt { return lhs.addedAt > rhs.addedAt }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}
