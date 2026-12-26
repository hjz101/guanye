import Foundation
import SwiftData

enum BookSourceType: String, Codable, CaseIterable, Sendable {
    case localTXT
    case localEPUB
    case localAudio
    case localPDF
    case localCBZ
    case customAPI
    case legadoSource
    case legadoAudio
    case legadoManga
    case legadoVideo

    var isAudio: Bool {
        self == .localAudio || self == .legadoAudio
    }

    var isManga: Bool {
        self == .legadoManga || self == .localCBZ
    }

    var isVideo: Bool {
        self == .legadoVideo
    }

    var isLegadoBacked: Bool {
        self == .legadoSource || self == .legadoAudio || self == .legadoManga || self == .legadoVideo
    }

    var mediaCategory: BookMediaCategory {
        if isAudio { return .audio }
        if isManga { return .manga }
        if isVideo { return .video }
        return .novel
    }

    var displayName: String {
        switch self {
        case .localTXT: return "本地 TXT"
        case .localEPUB: return "本地 EPUB"
        case .localAudio: return "本地有声"
        case .localPDF: return "本地 PDF"
        case .localCBZ: return "本地漫画包"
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

enum BookReadingStatus: String, CaseIterable, Identifiable, Codable, Sendable {
    case reading
    case fattening
    case wantToRead
    case finished
    case masterpiece
    case dropped

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .reading: return "在读"
        case .fattening: return "养肥中"
        case .wantToRead: return "想读"
        case .finished: return "已读完"
        case .masterpiece: return "封神"
        case .dropped: return "弃坑"
        }
    }

    var systemImage: String {
        switch self {
        case .reading: return "book.fill"
        case .fattening: return "hourglass"
        case .wantToRead: return "bookmark.fill"
        case .finished: return "checkmark.seal.fill"
        case .masterpiece: return "crown.fill"
        case .dropped: return "xmark.bin.fill"
        }
    }
}

@Model
final class Book {
    #Index<Book>([\.lastReadAt], [\.sourceIdentifier])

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
    /// Nil is the original import algorithm. Optional storage permits lightweight migration.
    var txtChapterConfigurationData: Data?

    var txtChapterConfiguration: TXTChapterConfiguration? {
        guard let data = txtChapterConfigurationData else { return nil }
        return try? JSONDecoder().decode(TXTChapterConfiguration.self, from: data)
    }
    @Attribute(originalName: "unreadUpdateCount") var unreadNewChapterCount: Int = 0
    /// Last successful directory check; failed, cancelled and stale requests never advance it.
    var lastUpdateCheckAt: Date? = nil

    // Preserve the existing reader and shelf API while migrating its persisted column in place.
    var unreadUpdateCount: Int {
        get { unreadNewChapterCount }
        set { unreadNewChapterCount = newValue }
    }
    /// Source `Chapter.index` of the last fully read chapter — never a position in `sortedChapters`.
    /// A directory that inserts chapters before the read point would otherwise shift the mark onto
    /// a chapter the user never opened. nil means "nothing finished yet".
    var lastFinishedChapterIndex: Int? = nil
    /// Local discovery time, not the source's timestamp or the last successful check.
    var lastChapterDiscoveredAt: Date? = nil
    var isPinned: Bool = false
    var shelfGroup: String = ""
    /// Optional explicit reading status (`nil` defaults to `.reading` for lightweight SwiftData migration).
    var readingStatusRaw: String? = nil
    /// Target unread chapters before a fattening serial is ready to binge (default 30).
    var fattenTargetChapters: Int? = nil

    var readingStatus: BookReadingStatus {
        get { readingStatusRaw.flatMap(BookReadingStatus.init(rawValue:)) ?? .reading }
        set { readingStatusRaw = newValue.rawValue }
    }

    var resolvedFattenTarget: Int {
        let raw = fattenTargetChapters ?? 30
        return min(max(raw, 5), 500)
    }

    var isFattenGoalReached: Bool {
        readingStatus == .fattening && unreadUpdateCount >= resolvedFattenTarget
    }

    var fattenStatusBadgeText: String? {
        guard readingStatus == .fattening else { return nil }
        if isFattenGoalReached {
            return "已肥可宰"
        }
        return "养肥 \(unreadUpdateCount)/\(resolvedFattenTarget)"
    }
    /// `true` marks a temporary trial/preview book opened from search/discover before joining the bookshelf.
    /// `nil` / `false` means the book is a normal bookshelf item (preserves lightweight migration for existing stores).
    var isPreviewOnly: Bool? = nil
    /// `true` opts this book out of automatic/batch bookshelf update checks ("关闭更新").
    /// Optional for lightweight SwiftData schema migration (`nil` defaults to `false`).
    var isUpdateCheckDisabled: Bool? = nil
    var addedAt: Date
    var lastReadAt: Date

    var autoUpdateDisabled: Bool {
        get { isUpdateCheckDisabled ?? false }
        set { isUpdateCheckDisabled = newValue }
    }

    @Relationship(deleteRule: .cascade, inverse: \Chapter.book)
    var chapters: [Chapter] = []

    @Relationship(deleteRule: .cascade, inverse: \Bookmark.book)
    var bookmarks: [Bookmark] = []

    var isInBookshelf: Bool {
        !(isPreviewOnly ?? false)
    }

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

    /// Distinguishes untouched books (`0.0`) from started (`0 < p < 1`) and finished (`1.0`) for bookshelf progress graphics.
    var shelfReadingProgress: Double {
        if readingStatus == .finished { return 1 }
        guard totalChapters > 0 else { return 0 }
        let hasRecordedProgress = currentChapterIndex > 0
            || currentCharOffset > 0
            || audioResumeSeconds > 0
            || lastFinishedChapterIndex != nil
            || lastReadAt.timeIntervalSince(addedAt) > 1.0
        guard hasRecordedProgress else { return 0 }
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
        isPreviewOnly: Bool? = nil,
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
        self.isPreviewOnly = isPreviewOnly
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

    /// Records reader progress. `position` is a position in `sortedChapters` (what the reader
    /// tracks); the mark itself is stored as a source `Chapter.index` so it survives renumbering.
    func updateUnreadProgress(position: Int, finishedChapter: Bool, orderedChapters: [Chapter]? = nil) {
        guard isOnlineNovel else { return }
        let ordered = orderedChapters ?? sortedChapters
        // Jumping into a chapter consumes everything before it, but not the chapter itself.
        let target = finishedChapter ? position : position - 1
        guard ordered.indices.contains(target) else {
            recalculateUnreadChapters(orderedChapters: ordered)
            return
        }
        lastFinishedChapterIndex = max(lastFinishedChapterIndex ?? Int.min, ordered[target].index)
        recalculateUnreadChapters(orderedChapters: ordered)
    }

    func recalculateUnreadChapters(orderedChapters: [Chapter]? = nil) {
        guard isOnlineNovel else { return }
        if let stored = lastFinishedChapterIndex {
            unreadUpdateCount = chapters.reduce(0) { $0 + ($1.index > stored ? 1 : 0) }
            return
        }
        let ordered = orderedChapters ?? sortedChapters
        // Never opened: everything from the resume chapter onwards is unread.
        let previous = currentChapterIndex - 1
        let mark = ordered.indices.contains(previous) ? ordered[previous].index : Int.min
        unreadUpdateCount = ordered.reduce(0) { $0 + ($1.index > mark ? 1 : 0) }
    }

    @discardableResult
    func mergeOnlineDirectory(_ fetched: [ChapterMeta], in context: ModelContext, discoveredAt: Date) -> Int {
        let previous = chapters
        let previousPositions = sortedChapters.map(\.id)
        let byIndex = Dictionary(grouping: previous, by: \.index)
        let byURL = Dictionary(grouping: previous.filter { !$0.url.isEmpty }, by: \.url)
        var seen = Set<Int>()
        let directory = fetched.filter { seen.insert($0.index).inserted }
        let fetchedByURL = Dictionary(grouping: directory.filter { !$0.url.isEmpty }, by: \.url)

        // Reserve stable URL matches before reusing any index. An inserted chapter must not
        // consume an old row whose cached body belongs to a later, renumbered directory item.
        var stableMatches: [Int: Chapter] = [:]
        for meta in directory where fetchedByURL[meta.url]?.count == 1 {
            if let candidates = byURL[meta.url], candidates.count == 1 {
                stableMatches[meta.index] = candidates[0]
            }
        }
        let reservedIDs = Set(stableMatches.values.map(\.id))
        var retainedIDs = Set<UUID>()
        var preservedIdentityIDs = Set<UUID>()

        var added = 0
        for meta in directory {
            let stable = stableMatches[meta.index]
            let fallback = byIndex[meta.index]?.first { !reservedIDs.contains($0.id) && !retainedIDs.contains($0.id) }
            if let chapter = stable ?? fallback {
                let identicalWithoutURL = meta.url.isEmpty && chapter.url.isEmpty
                    && byIndex[meta.index]?.count == 1 && chapter.title == meta.title
                    && chapter.byteOffset == meta.byteOffset && chapter.byteLength == meta.byteLength
                if stable == nil && !identicalWithoutURL {
                    chapter.cachedContent = nil
                    chapter.cachedCommentsJSON = nil
                }
                if stable != nil || identicalWithoutURL
                    || (chapter.url.isEmpty && byIndex[meta.index]?.count == 1 && chapter.title == meta.title
                        && chapter.byteOffset == meta.byteOffset && chapter.byteLength == meta.byteLength) {
                    preservedIdentityIDs.insert(chapter.id)
                }
                chapter.index = meta.index
                chapter.title = meta.title
                chapter.url = meta.url
                chapter.byteOffset = meta.byteOffset
                chapter.byteLength = meta.byteLength
                retainedIDs.insert(chapter.id)
            } else {
                context.insert(Chapter(index: meta.index, title: meta.title, url: meta.url,
                    byteOffset: meta.byteOffset, byteLength: meta.byteLength, book: self))
                added += 1
            }
        }

        // The source directory is authoritative: a renumbered source (inserted 公告 chapter, split or
        // merged chapters, corrected TOC) must not leave orphan rows behind. Orphans inflate
        // `totalChapters` and make the unread badge impossible to clear.
        let removed = previous.filter { !retainedIDs.contains($0.id) }
        if !removed.isEmpty {
            let removedIDs = Set(removed.map(\.persistentModelID))
            for chapter in removed { context.delete(chapter) }
            // Deleted models linger in the relationship until the next save; drop them now so
            // `sortedChapters` (and the unread count computed from it) is immediately correct.
            chapters.removeAll { removedIDs.contains($0.persistentModelID) }
        }

        totalChapters = seen.count
        let ordered = sortedChapters
        let positionsByID = Dictionary(uniqueKeysWithValues: ordered.enumerated().compactMap { position, chapter in
            preservedIdentityIDs.contains(chapter.id) ? (chapter.id, position) : nil
        })
        func migratedPosition(_ position: Int) -> Int? {
            guard previousPositions.indices.contains(position) else { return nil }
            return positionsByID[previousPositions[position]]
        }
        if let position = migratedPosition(currentChapterIndex) {
            currentChapterIndex = position
        } else {
            currentChapterIndex = 0
            currentCharOffset = 0
        }
        for bookmark in bookmarks {
            // Detached annotations retain their contents; -1 can never resolve to another chapter.
            bookmark.chapterIndex = migratedPosition(bookmark.chapterIndex) ?? -1
        }
        if context.container.schema.entities.contains(where: { $0.name == "LocalReaderNote" }) {
            let bookID = id
            let notes = (try? context.fetch(FetchDescriptor<LocalReaderNote>(predicate: #Predicate { $0.bookID == bookID }))) ?? []
            for note in notes { note.chapterIndex = migratedPosition(note.chapterIndex) ?? -1 }
        }
        if added > 0 { lastChapterDiscoveredAt = discoveredAt }
        lastUpdateCheckAt = discoveredAt
        recalculateUnreadChapters(orderedChapters: ordered)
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
