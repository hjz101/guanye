import Foundation
import NaturalLanguage

struct SemanticSearchChunk: Sendable {
    let chapterIndex: Int
    let chapterTitle: String
    let bodyParagraphIndex: Int
    let charOffset: Int
    let text: String
}

struct SemanticSearchHit: Identifiable, Equatable, Sendable {
    let chapterIndex: Int
    let chapterTitle: String
    let bodyParagraphIndex: Int
    let charOffset: Int
    let snippet: String
    let paragraphText: String
    let score: Double
    let usedEmbedding: Bool

    var id: String { "\(chapterIndex)-\(bodyParagraphIndex)-\(charOffset)" }
}

/// On-device hybrid semantic search engine combining `NLTokenizer` + CJK Bi-gram BM25 recall
/// with optional `NLEmbedding` sentence-vector cosine reranking and strict spoiler boundaries.
enum LocalSemanticSearchEngine {
    struct ChapterInput: Sendable {
        let index: Int
        let title: String
        let content: String
    }

    nonisolated static func tokenize(_ text: String) -> [String] {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return [] }

        var tokens: [String] = []
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = cleaned
        tokenizer.enumerateTokens(in: cleaned.startIndex..<cleaned.endIndex) { range, _ in
            let tok = cleaned[range].lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            if !tok.isEmpty {
                tokens.append(tok)
            }
            return true
        }

        // Supplement with CJK character bi-grams so fuzzy Chinese queries match synonyms/compounds
        let cjkChars = cleaned.unicodeScalars.filter { $0.value >= 0x4E00 && $0.value <= 0x9FFF }
        let scalars = Array(cjkChars)
        if scalars.count >= 2 {
            for i in 0..<(scalars.count - 1) {
                var view = String.UnicodeScalarView()
                view.append(scalars[i])
                view.append(scalars[i + 1])
                tokens.append(String(view))
            }
        }
        for scalar in scalars {
            tokens.append(String(scalar))
        }
        return tokens
    }

    nonisolated static func splitParagraphChunks(
        chapterIndex: Int,
        chapterTitle: String,
        content: String
    ) -> [SemanticSearchChunk] {
        let body = TextPaginator.stripDuplicateLeadingTitle(chapterTitle: chapterTitle, content: content)
        let paragraphs = ChapterBodyText.paragraphs(in: body)
        var chunks: [SemanticSearchChunk] = []
        for (paragraphIndex, paragraph) in paragraphs.enumerated() {
            if paragraph.text.count >= 8 {
                chunks.append(SemanticSearchChunk(
                    chapterIndex: chapterIndex,
                    chapterTitle: chapterTitle,
                    bodyParagraphIndex: paragraphIndex,
                    charOffset: paragraph.range.location,
                    text: String(paragraph.text.prefix(260))
                ))
            }
        }
        return chunks
    }

    nonisolated static func bm25Scores(
        queryTokens: [String],
        documents: [[String]],
        k1: Double = 1.5,
        b: Double = 0.75
    ) -> [Double] {
        guard !queryTokens.isEmpty, !documents.isEmpty else {
            return Array(repeating: 0, count: documents.count)
        }
        let uniqueQuery = Array(Set(queryTokens))
        let totalDocs = Double(documents.count)
        let avgLen = max(1.0, Double(documents.reduce(0) { $0 + $1.count }) / totalDocs)

        var docFreq: [String: Int] = [:]
        for doc in documents {
            let uniqueDoc = Set(doc)
            for term in uniqueQuery where uniqueDoc.contains(term) {
                docFreq[term, default: 0] += 1
            }
        }

        var scores = [Double](repeating: 0, count: documents.count)
        for (docIdx, doc) in documents.enumerated() {
            guard !doc.isEmpty else { continue }
            var tfMap: [String: Int] = [:]
            for tok in doc {
                tfMap[tok, default: 0] += 1
            }
            let docLen = Double(doc.count)
            var score = 0.0
            for term in uniqueQuery {
                guard let tf = tfMap[term], tf > 0 else { continue }
                let df = Double(docFreq[term] ?? 0)
                let idf = log(1.0 + (totalDocs - df + 0.5) / (df + 0.5))
                let tfDouble = Double(tf)
                let denom = tfDouble + k1 * (1.0 - b + b * (docLen / avgLen))
                score += idf * (tfDouble * (k1 + 1.0)) / max(0.001, denom)
            }
            scores[docIdx] = score
        }
        return scores
    }

    nonisolated static func search(
        query: String,
        chapters: [ChapterInput],
        maxChapterIndex: Int? = nil,
        limit: Int = 30
    ) -> [SemanticSearchHit] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else { return [] }
        let queryTokens = tokenize(trimmedQuery)
        guard !queryTokens.isEmpty else { return [] }

        var chunks: [SemanticSearchChunk] = []
        for chapter in chapters {
            if Task.isCancelled { return [] }
            if let limitIdx = maxChapterIndex, chapter.index > limitIdx {
                continue
            }
            chunks.append(contentsOf: splitParagraphChunks(
                chapterIndex: chapter.index,
                chapterTitle: chapter.title,
                content: chapter.content
            ))
        }
        guard !chunks.isEmpty, !Task.isCancelled else { return [] }

        var tokenizedDocs: [[String]] = []
        tokenizedDocs.reserveCapacity(chunks.count)
        for chunk in chunks {
            if Task.isCancelled { return [] }
            tokenizedDocs.append(tokenize(chunk.text))
        }
        guard !Task.isCancelled else { return [] }
        let rawBM25 = bm25Scores(queryTokens: queryTokens, documents: tokenizedDocs)

        // Stage 1: Recall top 120 BM25 candidates
        let indexed = rawBM25.enumerated()
            .filter { $0.element > 0.01 }
            .sorted { $0.element > $1.element }
            .prefix(120)

        guard let maxBM25 = indexed.first?.element, maxBM25 > 0 else { return [] }

        // Stage 2: Optional NLEmbedding sentence rerank on top 40 candidates
        let language = NLLanguageRecognizer.dominantLanguage(for: trimmedQuery) ?? .simplifiedChinese
        let embedding = NLEmbedding.sentenceEmbedding(for: language)
            ?? NLEmbedding.sentenceEmbedding(for: .simplifiedChinese)
            ?? NLEmbedding.sentenceEmbedding(for: .english)

        var hits: [SemanticSearchHit] = []
        hits.reserveCapacity(min(limit, indexed.count))

        for (rankIdx, (chunkIdx, bm25)) in indexed.enumerated() {
            let chunk = chunks[chunkIdx]
            let normBM25 = bm25 / maxBM25
            var finalScore = normBM25
            var didUseEmbedding = false

            if rankIdx < 40, let embedding {
                let dist = embedding.distance(between: trimmedQuery, and: chunk.text, distanceType: .cosine)
                if dist.isFinite && dist >= 0 && dist <= 2.0 {
                    let cosineSim = max(0.0, 1.0 - dist / 2.0)
                    finalScore = 0.55 * normBM25 + 0.45 * cosineSim
                    didUseEmbedding = true
                }
            }

            hits.append(SemanticSearchHit(
                chapterIndex: chunk.chapterIndex,
                chapterTitle: chunk.chapterTitle,
                bodyParagraphIndex: chunk.bodyParagraphIndex,
                charOffset: chunk.charOffset,
                snippet: String(chunk.text.prefix(120)),
                paragraphText: chunk.text,
                score: finalScore,
                usedEmbedding: didUseEmbedding
            ))
        }

        return Array(
            hits.sorted {
                if abs($0.score - $1.score) > 0.0001 { return $0.score > $1.score }
                return $0.chapterIndex < $1.chapterIndex
            }
            .prefix(max(1, limit))
        )
    }
}
