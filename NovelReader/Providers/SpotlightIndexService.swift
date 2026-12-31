import CoreSpotlight
import Foundation
import UniformTypeIdentifiers

/// Indexes bookshelf books and user highlights/notes into iOS Spotlight (`CoreSpotlight`)
/// while strictly respecting App Privacy Lock (purging Spotlight when locked).
enum SpotlightIndexService {
    static let booksDomain = "com.novelreader.spotlight.books"
    static let notesDomain = "com.novelreader.spotlight.notes"
    static let vocabDomain = "com.novelreader.spotlight.vocab"

    struct BookRecord: Hashable, Sendable {
        let id: UUID
        let title: String
        let author: String
        let intro: String
        let group: String
        let statusLabel: String
        let lastReadAt: Date
    }

    struct NoteRecord: Hashable, Sendable {
        let id: UUID
        let bookID: UUID
        let bookTitle: String
        let chapterIndex: Int
        let chapterTitle: String
        let paragraphIndex: Int
        let excerpt: String
        let note: String
        let createdAt: Date
    }

    static func bookItemIdentifier(bookID: UUID) -> String {
        "guanye.book.\(bookID.uuidString)"
    }

    static func noteItemIdentifier(
        bookID: UUID,
        chapterIndex: Int,
        paragraphIndex: Int,
        noteID: UUID
    ) -> String {
        "guanye.note.\(bookID.uuidString).\(max(0, chapterIndex)).\(max(0, paragraphIndex)).\(noteID.uuidString)"
    }

    /// Parses a Spotlight unique identifier back into an AppIntentRoute deep link
    /// so opening from iOS Spotlight always goes through the privacy-locked ingress gate.
    static func deepLinkURL(forSpotlightIdentifier identifier: String) -> URL? {
        if identifier.hasPrefix("guanye.book.") {
            let uuidStr = String(identifier.dropFirst("guanye.book.".count))
            guard let bookID = UUID(uuidString: uuidStr) else { return nil }
            return AppIntentRoute.openBook(id: bookID)
        }
        if identifier.hasPrefix("guanye.note.") {
            let tail = String(identifier.dropFirst("guanye.note.".count))
            let parts = tail.split(separator: ".")
            guard parts.count >= 4,
                  let bookID = UUID(uuidString: String(parts[0])),
                  let chapterIndex = Int(parts[1]),
                  let paragraphIndex = Int(parts[2]) else {
                return nil
            }
            return AppIntentRoute.openBook(
                id: bookID,
                chapterIndex: max(0, chapterIndex),
                paragraphIndex: max(0, paragraphIndex)
            )
        }
        if identifier.hasPrefix("guanye.vocab.") {
            return URL(string: "guanye://vocabulary")
        }
        return nil
    }

    static func buildBookItems(_ books: [BookRecord]) -> [CSSearchableItem] {
        books.prefix(400).map { book in
            let attrs = CSSearchableItemAttributeSet(contentType: .text)
            attrs.title = book.title
            let subtitleParts = [book.author, book.statusLabel, book.group].filter { !$0.isEmpty }
            let introSnippet = book.intro.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120)
            attrs.contentDescription = introSnippet.isEmpty
                ? subtitleParts.joined(separator: " · ")
                : "\(subtitleParts.joined(separator: " · "))\n\(introSnippet)"
            attrs.keywords = [book.title, book.author, book.group, book.statusLabel, "观页", "小说"]
                .filter { !$0.isEmpty }
            attrs.lastUsedDate = book.lastReadAt
            return CSSearchableItem(
                uniqueIdentifier: bookItemIdentifier(bookID: book.id),
                domainIdentifier: booksDomain,
                attributeSet: attrs
            )
        }
    }

    static func buildNoteItems(_ notes: [NoteRecord]) -> [CSSearchableItem] {
        notes.prefix(300).compactMap { note in
            let quote = note.excerpt.trimmingCharacters(in: .whitespacesAndNewlines)
            let body = note.note.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !quote.isEmpty || !body.isEmpty else { return nil }
            let attrs = CSSearchableItemAttributeSet(contentType: .text)
            let titleText = body.isEmpty ? String(quote.prefix(48)) : String(body.prefix(48))
            attrs.title = "书摘 · \(titleText)"
            var descParts: [String] = []
            if !note.bookTitle.isEmpty {
                let ch = note.chapterTitle.isEmpty ? "第\(note.chapterIndex + 1)章" : note.chapterTitle
                descParts.append("《\(note.bookTitle)》\(ch)")
            }
            if !quote.isEmpty { descParts.append("「\(quote.prefix(100))」") }
            if !body.isEmpty && body != quote { descParts.append(String(body.prefix(100))) }
            attrs.contentDescription = descParts.joined(separator: "\n")
            attrs.keywords = [note.bookTitle, note.chapterTitle, "观页书摘", "笔记"]
                .filter { !$0.isEmpty }
            attrs.contentCreationDate = note.createdAt
            return CSSearchableItem(
                uniqueIdentifier: noteItemIdentifier(
                    bookID: note.bookID,
                    chapterIndex: note.chapterIndex,
                    paragraphIndex: note.paragraphIndex,
                    noteID: note.id
                ),
                domainIdentifier: notesDomain,
                attributeSet: attrs
            )
        }
    }

    static func buildVocabularyItems(_ entries: [VocabularyEntry]) -> [CSSearchableItem] {
        entries.prefix(200).map { entry in
            let attrs = CSSearchableItemAttributeSet(contentType: .text)
            attrs.title = "生词 · \(entry.word)"
            let desc = [entry.translation, entry.bookTitle.isEmpty ? "" : "《\(entry.bookTitle)》"]
                .filter { !$0.isEmpty }
                .joined(separator: " · ")
            attrs.contentDescription = desc.isEmpty ? entry.contextSentence : desc
            attrs.keywords = [entry.word, entry.translation, entry.bookTitle, "观页生词本"].filter { !$0.isEmpty }
            attrs.contentCreationDate = entry.createdAt
            return CSSearchableItem(
                uniqueIdentifier: "guanye.vocab.\(entry.id.uuidString)",
                domainIdentifier: vocabDomain,
                attributeSet: attrs
            )
        }
    }

    @MainActor
    private static var lastFingerprint: Int?

    @MainActor
    static func syncIndex(
        books: [Book],
        notes: [LocalReaderNote],
        isPrivacyLocked: Bool
    ) {
        guard CSSearchableIndex.isIndexingAvailable() else { return }
        if isPrivacyLocked {
            guard lastFingerprint != -1 else { return }
            lastFingerprint = -1
            CSSearchableIndex.default().deleteSearchableItems(
                withDomainIdentifiers: [booksDomain, notesDomain, vocabDomain],
                completionHandler: nil
            )
            return
        }

        let bookRecords: [BookRecord] = books
            .filter { $0.isInBookshelf && !PrivateBookshelfStore.shared.isPrivate($0.id) }
            .sorted { $0.lastReadAt > $1.lastReadAt }
            .prefix(400)
            .map {
                BookRecord(
                    id: $0.id,
                    title: $0.title,
                    author: $0.author,
                    intro: $0.intro,
                    group: $0.shelfGroup,
                    statusLabel: $0.readingStatus.displayName,
                    lastReadAt: $0.lastReadAt
                )
            }

        let noteRecords: [NoteRecord] = notes
            .filter { !PrivateBookshelfStore.shared.isPrivate($0.bookID) }
            .sorted { $0.createdAt > $1.createdAt }
            .prefix(300)
            .map {
                NoteRecord(
                    id: $0.id,
                    bookID: $0.bookID,
                    bookTitle: $0.bookTitle,
                    chapterIndex: $0.chapterIndex,
                    chapterTitle: $0.chapterTitle,
                    paragraphIndex: max(0, $0.paragraphIndex),
                    excerpt: $0.paragraphExcerpt,
                    note: $0.content,
                    createdAt: $0.createdAt
                )
            }

        let privateTitles = Set(
            books
                .filter { PrivateBookshelfStore.shared.isPrivate($0.id) }
                .map(\.title)
                .filter { !$0.isEmpty }
        )
        let vocabEntries = VocabularyStore.shared.entries.filter {
            $0.bookTitle.isEmpty || !privateTitles.contains($0.bookTitle)
        }
        var hasher = Hasher()
        hasher.combine(bookRecords)
        hasher.combine(noteRecords)
        hasher.combine(vocabEntries.map(\.id))
        let fingerprint = hasher.finalize()
        guard fingerprint != lastFingerprint else { return }
        lastFingerprint = fingerprint

        Task.detached(priority: .utility) {
            let items = buildBookItems(bookRecords) + buildNoteItems(noteRecords) + buildVocabularyItems(vocabEntries)
            let index = CSSearchableIndex.default()
            try? await index.deleteSearchableItems(withDomainIdentifiers: [booksDomain, notesDomain, vocabDomain])
            if !items.isEmpty {
                try? await index.indexSearchableItems(items)
            }
        }
    }
}
