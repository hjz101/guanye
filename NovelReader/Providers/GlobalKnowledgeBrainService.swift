import Foundation
import NaturalLanguage

enum KnowledgeBrainSourceKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case character
    case worldbuilding
    case clue
    case note
    case digest
    case chapter

    var id: String { rawValue }

    nonisolated var displayName: String {
        switch self {
        case .character: return "人物"
        case .worldbuilding: return "设定"
        case .clue: return "伏笔"
        case .note: return "笔记"
        case .digest: return "剧情"
        case .chapter: return "正文"
        }
    }

    nonisolated var systemImage: String {
        switch self {
        case .character: return "person.crop.circle"
        case .worldbuilding: return "globe.asia.australia"
        case .clue: return "sparkle.magnifyingglass"
        case .note: return "highlighter"
        case .digest: return "text.book.closed"
        case .chapter: return "doc.text"
        }
    }
}

struct KnowledgeBrainDocument: Identifiable, Equatable, Sendable {
    let id: String
    let source: KnowledgeBrainSourceKind
    let bookID: UUID
    let bookTitle: String
    let chapterIndex: Int
    let chapterTitle: String
    let title: String
    let body: String

    nonisolated var citationLabel: String {
        if chapterIndex >= 0 {
            return "《\(bookTitle)》· 第\(chapterIndex + 1)章 · \(source.displayName)"
        }
        return "《\(bookTitle)》· \(source.displayName)"
    }

    nonisolated var searchableText: String {
        "\(bookTitle) \(title) \(chapterTitle) \(body)"
    }
}

struct KnowledgeBrainHit: Identifiable, Equatable, Sendable {
    let document: KnowledgeBrainDocument
    let snippet: String
    let score: Double
    let usedEmbedding: Bool

    var id: String { document.id }
}

/// On-device cross-book hybrid semantic RAG engine combining CJK bigram BM25 recall
/// with optional `NLEmbedding` sentence-vector reranking and per-book spoiler ceilings.
enum GlobalKnowledgeBrainService {
    struct BookInput: Sendable {
        let id: UUID
        let title: String
        let currentChapterIndex: Int
        let cachedChapters: [LocalSemanticSearchEngine.ChapterInput]
    }

    struct NoteInput: Sendable {
        let id: UUID
        let bookID: UUID
        let chapterIndex: Int
        let chapterTitle: String
        let excerpt: String
        let content: String
    }

    struct CharacterInput: Sendable {
        let id: UUID
        let bookID: UUID
        let name: String
        let aliases: String
        let summary: String
        let firstSeenChapterIndex: Int
        let lastSeenChapterIndex: Int
    }

    /// Collects spoiler-bounded knowledge documents across all visible books.
    nonisolated static func collectDocuments(
        books: [BookInput],
        notes: [NoteInput],
        characters: [CharacterInput],
        worldbuilding: [WorldbuildingEntry],
        clues: [ForeshadowingClue],
        memories: [AICompanionBookMemory],
        strictSpoilerFree: Bool = true,
        includeCachedChapters: Bool = true
    ) -> [KnowledgeBrainDocument] {
        let bookMap = Dictionary(uniqueKeysWithValues: books.map { ($0.id, $0) })
        var docs: [KnowledgeBrainDocument] = []

        func isAllowed(bookID: UUID, chapterIndex: Int) -> Bool {
            guard let book = bookMap[bookID] else { return false }
            if !strictSpoilerFree { return true }
            return chapterIndex <= max(0, book.currentChapterIndex)
        }

        // 1. Character profiles
        for ch in characters {
            guard let book = bookMap[ch.bookID],
                  isAllowed(bookID: ch.bookID, chapterIndex: ch.firstSeenChapterIndex) else { continue }
            let aliasPart = ch.aliases.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = aliasPart.isEmpty ? ch.name : "\(ch.name)（\(aliasPart)）"
            let body = ch.summary.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !ch.name.isEmpty || !body.isEmpty else { continue }
            let anchorChapter = strictSpoilerFree
                ? min(max(0, ch.lastSeenChapterIndex), max(0, book.currentChapterIndex))
                : max(0, ch.lastSeenChapterIndex)
            docs.append(KnowledgeBrainDocument(
                id: "char-\(ch.id.uuidString)",
                source: .character,
                bookID: ch.bookID,
                bookTitle: book.title,
                chapterIndex: anchorChapter,
                chapterTitle: "第 \(anchorChapter + 1) 章",
                title: title,
                body: body
            ))
        }

        // 2. Worldbuilding codex
        for entry in worldbuilding {
            guard let book = bookMap[entry.bookID] else { continue }
            let body = entry.summary.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !entry.name.isEmpty || !body.isEmpty else { continue }
            docs.append(KnowledgeBrainDocument(
                id: "world-\(entry.id.uuidString)",
                source: .worldbuilding,
                bookID: entry.bookID,
                bookTitle: book.title,
                chapterIndex: max(0, book.currentChapterIndex),
                chapterTitle: entry.category.displayName,
                title: "[\(entry.category.displayName)] \(entry.name)",
                body: body
            ))
        }

        // 3. Foreshadowing clues
        for clue in clues {
            guard let book = bookMap[clue.bookID],
                  isAllowed(bookID: clue.bookID, chapterIndex: clue.chapterIndex) else { continue }
            let parts = [clue.excerpt, clue.note, clue.resolvedNote]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard !parts.isEmpty else { continue }
            docs.append(KnowledgeBrainDocument(
                id: "clue-\(clue.id.uuidString)",
                source: .clue,
                bookID: clue.bookID,
                bookTitle: book.title,
                chapterIndex: max(0, clue.chapterIndex),
                chapterTitle: clue.chapterTitle.isEmpty ? "第 \(clue.chapterIndex + 1) 章" : clue.chapterTitle,
                title: "\(clue.category.displayName) · \(clue.status == .resolved ? "已回收" : "待回收")",
                body: parts.joined(separator: " ｜ ")
            ))
        }

        // 4. Reader notes & highlights
        for note in notes {
            guard let book = bookMap[note.bookID],
                  isAllowed(bookID: note.bookID, chapterIndex: note.chapterIndex) else { continue }
            let excerpt = note.excerpt.trimmingCharacters(in: .whitespacesAndNewlines)
            let content = note.content.trimmingCharacters(in: .whitespacesAndNewlines)
            let body = [excerpt.isEmpty ? nil : "「\(excerpt)」", content.isEmpty ? nil : content]
                .compactMap { $0 }
                .joined(separator: " → ")
            guard !body.isEmpty else { continue }
            docs.append(KnowledgeBrainDocument(
                id: "note-\(note.id.uuidString)",
                source: .note,
                bookID: note.bookID,
                bookTitle: book.title,
                chapterIndex: max(0, note.chapterIndex),
                chapterTitle: note.chapterTitle.isEmpty ? "第 \(note.chapterIndex + 1) 章" : note.chapterTitle,
                title: "批注摘录",
                body: body
            ))
        }

        // 5. Rolling plot digests
        for mem in memories {
            guard let book = bookMap[mem.bookID] else { continue }
            for digest in mem.digests {
                guard isAllowed(bookID: mem.bookID, chapterIndex: digest.endChapterIndex) else { continue }
                let summary = digest.summary.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !summary.isEmpty else { continue }
                docs.append(KnowledgeBrainDocument(
                    id: "digest-\(digest.id.uuidString)",
                    source: .digest,
                    bookID: mem.bookID,
                    bookTitle: book.title,
                    chapterIndex: max(0, digest.startChapterIndex),
                    chapterTitle: digest.rangeLabel,
                    title: "阶段剧情摘要（\(digest.rangeLabel)）",
                    body: summary
                ))
            }
        }

        // 6. Cached/local chapter paragraphs (bounded per book to keep on-device search sub-100ms)
        if includeCachedChapters {
            for book in books {
                let eligible = book.cachedChapters.filter {
                    !strictSpoilerFree || $0.index <= max(0, book.currentChapterIndex)
                }
                for ch in eligible.suffix(40) {
                    let chunks = LocalSemanticSearchEngine.splitParagraphChunks(
                        chapterIndex: ch.index,
                        chapterTitle: ch.title,
                        content: ch.content
                    )
                    for chunk in chunks.prefix(24) {
                        docs.append(KnowledgeBrainDocument(
                            id: "ch-\(book.id.uuidString)-\(chunk.chapterIndex)-\(chunk.bodyParagraphIndex)",
                            source: .chapter,
                            bookID: book.id,
                            bookTitle: book.title,
                            chapterIndex: chunk.chapterIndex,
                            chapterTitle: chunk.chapterTitle,
                            title: chunk.chapterTitle,
                            body: chunk.text
                        ))
                    }
                }
            }
        }

        return docs
    }

    /// Hybrid BM25 + optional NLEmbedding cosine rerank over collected knowledge documents.
    nonisolated static func search(
        query: String,
        documents: [KnowledgeBrainDocument],
        sourceFilter: KnowledgeBrainSourceKind? = nil,
        limit: Int = 24
    ) -> [KnowledgeBrainHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let queryTokens = LocalSemanticSearchEngine.tokenize(trimmed)
        guard !queryTokens.isEmpty else { return [] }

        let scoped: [KnowledgeBrainDocument]
        if let sourceFilter {
            scoped = documents.filter { $0.source == sourceFilter }
        } else {
            scoped = documents
        }
        guard !scoped.isEmpty else { return [] }

        let tokenizedDocs = scoped.map { LocalSemanticSearchEngine.tokenize($0.searchableText) }
        let rawBM25 = LocalSemanticSearchEngine.bm25Scores(queryTokens: queryTokens, documents: tokenizedDocs)

        let topCandidates = rawBM25.enumerated()
            .filter { $0.element > 0.01 }
            .sorted { $0.element > $1.element }
            .prefix(80)

        guard let maxBM25 = topCandidates.first?.element, maxBM25 > 0 else { return [] }

        let language = NLLanguageRecognizer.dominantLanguage(for: trimmed) ?? .simplifiedChinese
        let embedding = NLEmbedding.sentenceEmbedding(for: language)
            ?? NLEmbedding.sentenceEmbedding(for: .simplifiedChinese)
            ?? NLEmbedding.sentenceEmbedding(for: .english)

        var hits: [KnowledgeBrainHit] = []
        hits.reserveCapacity(min(limit, topCandidates.count))

        for (rankIdx, (docIdx, bm25)) in topCandidates.enumerated() {
            let doc = scoped[docIdx]
            let normBM25 = bm25 / maxBM25
            var finalScore = normBM25
            var didUseEmbedding = false

            if rankIdx < 32, let embedding {
                let candidateText = String((doc.title + " " + doc.body).prefix(240))
                let dist = embedding.distance(between: trimmed, and: candidateText, distanceType: .cosine)
                if dist.isFinite && dist >= 0 && dist <= 2.0 {
                    let cosineSim = max(0.0, 1.0 - dist / 2.0)
                    finalScore = 0.58 * normBM25 + 0.42 * cosineSim
                    didUseEmbedding = true
                }
            }

            // Slight boost for curated knowledge (characters/worldbuilding/notes/clues) over raw chapter noise
            if doc.source != .chapter {
                finalScore *= 1.08
            }

            let snippetSource = doc.body.isEmpty ? doc.title : doc.body
            hits.append(KnowledgeBrainHit(
                document: doc,
                snippet: String(snippetSource.prefix(160)),
                score: finalScore,
                usedEmbedding: didUseEmbedding
            ))
        }

        return Array(
            hits.sorted {
                if abs($0.score - $1.score) > 0.0001 { return $0.score > $1.score }
                return $0.document.chapterIndex < $1.document.chapterIndex
            }
            .prefix(max(1, limit))
        )
    }

    /// Builds a strictly cited cross-book RAG prompt grounded in the top retrieved passages.
    nonisolated static func buildKnowledgeQAPrompt(
        query: String,
        hits: [KnowledgeBrainHit],
        customInstruction: String = ""
    ) -> (system: String, user: String) {
        var system = """
        你是「观页」书房的跨书 AI 知识大脑。
        请严格仅基于下方「已读防剧透检索证据」回答用户问题，绝不可编造或剧透未读后续剧情。
        每条结论后请尽量使用原文来源标注，例如 [《书名》· 第12章]，方便用户核对跳转。
        如果检索到的证据不足以回答，请如实指出缺口并建议用户先收集相关书籍档案或换关键词检索。
        """
        let extra = customInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
        if !extra.isEmpty {
            system += "\n用户补充偏好：\(extra)"
        }

        let evidenceLines = hits.prefix(10).enumerated().map { idx, hit in
            let doc = hit.document
            return "[\(idx + 1)] \(doc.citationLabel) | \(doc.title)：\(String(doc.body.prefix(260)))"
        }

        let user = """
        用户问题：\(query.trimmingCharacters(in: .whitespacesAndNewlines))

        --- 端侧检索证据（已按每本书的已读进度截断防剧透） ---
        \(evidenceLines.joined(separator: "\n"))
        """
        return (system, user)
    }
}
