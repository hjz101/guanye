import Foundation

/// Builds spoiler-safe model context from the visible reading boundary, long-term book memory
/// (characters, rolling plot digests, reader notes), and on-device historical recall (RAG).
enum AIReadingContext {
    struct ChapterExcerpt: Equatable, Sendable {
        let index: Int
        let title: String
        let text: String
    }

    /// Lightweight Sendable snapshot of a chapter's storage coordinates so TXT/EPUB disk reads run off MainActor.
    struct ChapterDiskDescriptor: Sendable {
        let index: Int
        let title: String
        let cachedContent: String?
        let byteOffset: Int64
        let byteLength: Int
        let url: String
    }

    struct CharacterMemorySnapshot: Sendable {
        let name: String
        let aliases: String
        let summary: String
        let firstSeenChapterIndex: Int
        let lastSeenChapterIndex: Int
    }

    struct ReaderNoteSnapshot: Sendable {
        let chapterIndex: Int
        let excerpt: String
        let content: String
    }

    struct PrequelMemoryBlock: Sendable {
        let bookTitle: String
        let digests: [AICompanionPlotDigest]
        let characters: [CharacterMemorySnapshot]
        let worldbuilding: [WorldbuildingEntry]
    }

    struct RichContextResult: Sendable {
        let composedText: String
        let recentChapterCount: Int
        let characterCount: Int
        let digestCount: Int
        let noteCount: Int
        let recalledHits: [SemanticSearchHit]
        let worldbuildingCount: Int
        let clueCount: Int
        let prequelBookCount: Int

        init(
            composedText: String,
            recentChapterCount: Int,
            characterCount: Int,
            digestCount: Int,
            noteCount: Int,
            recalledHits: [SemanticSearchHit],
            worldbuildingCount: Int = 0,
            clueCount: Int = 0,
            prequelBookCount: Int = 0
        ) {
            self.composedText = composedText
            self.recentChapterCount = recentChapterCount
            self.characterCount = characterCount
            self.digestCount = digestCount
            self.noteCount = noteCount
            self.recalledHits = recalledHits
            self.worldbuildingCount = worldbuildingCount
            self.clueCount = clueCount
            self.prequelBookCount = prequelBookCount
        }

        var summaryChips: [String] {
            var chips: [String] = []
            if recentChapterCount > 0 { chips.append("近\(recentChapterCount)章正文") }
            if characterCount > 0 { chips.append("人物志 \(characterCount)") }
            if digestCount > 0 { chips.append("阶段记忆 \(digestCount)") }
            if worldbuildingCount > 0 { chips.append("设定 \(worldbuildingCount)") }
            if clueCount > 0 { chips.append("伏笔 \(clueCount)") }
            if prequelBookCount > 0 { chips.append("前作 \(prequelBookCount)册") }
            if !recalledHits.isEmpty { chips.append("跨章回忆 \(recalledHits.count)") }
            if noteCount > 0 { chips.append("批注 \(noteCount)") }
            return chips
        }
    }

    static func readText(from text: NSAttributedString, throughUTF16Offset offset: Int) -> String {
        let string = text.string as NSString
        var end = min(max(0, offset), text.length)
        if end > 0, end < text.length {
            let composed = string.rangeOfComposedCharacterSequence(at: end - 1)
            if NSMaxRange(composed) > end { end = composed.location }
        }
        var result = ""
        text.enumerateAttributes(in: NSRange(location: 0, length: end)) { attributes, range, _ in
            guard attributes[.novelParagraphIndex] != nil,
                  attributes[.novelChapterTitleLine] == nil,
                  attributes[.novelCommentAnchorID] == nil,
                  attributes[.novelCommentBubbleKind] == nil else { return }
            result += string.substring(with: range)
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func excerpt(
        mode: AICompanionMode, chapters: [ChapterExcerpt],
        currentChapterIndex: Int, currentChapterTitle: String,
        currentReadText: String, chapterCount: Int
    ) -> String {
        guard currentChapterIndex >= 0 else { return "" }
        let current = currentReadText.isEmpty ? "" : "【\(currentChapterTitle) · 已显示部分】\n\(currentReadText.suffix(4000))"
        if mode == .chapterSummary { return current }
        let start = max(0, currentChapterIndex - max(0, min(8, chapterCount) - 1))
        let previous = chapters.filter { $0.index >= start && $0.index < currentChapterIndex && !$0.text.isEmpty }
            .sorted { $0.index > $1.index }
        var chunks = current.isEmpty ? [] : [current]
        var remaining = max(0, 10000 - current.count)
        for chapter in previous {
            let chunk = "【\(chapter.title)】\n\(balancedTrim(chapter.text, maxChars: 2200))"
            guard chunk.count + 2 <= remaining else { break }
            chunks.insert(chunk, at: 0)
            remaining -= chunk.count + 2
        }
        return chunks.joined(separator: "\n\n")
    }

    /// Preserves both the opening context and the ending cliffhanger of a chapter instead of discarding its start.
    nonisolated static func balancedTrim(_ text: String, maxChars: Int) -> String {
        guard maxChars > 40, text.count > maxChars else { return text }
        let headCount = Int(Double(maxChars) * 0.42)
        let tailCount = max(1, maxChars - headCount - 9)
        return "\(text.prefix(headCount))\n…（中略）…\n\(text.suffix(tailCount))"
    }

    /// Loads chapter bodies for `0...currentChapterIndex` off the main thread so TXT/EPUB disk IO never hitches UI.
    nonisolated static func loadReadableChaptersOffMain(
        bookID: UUID,
        sourceType: BookSourceType,
        descriptors: [ChapterDiskDescriptor],
        throughChapterIndex maxIndex: Int
    ) -> [ChapterExcerpt] {
        guard maxIndex >= 0 else { return [] }
        let txtURL = (sourceType == .localTXT) ? LocalFileStorage.normalizedTXTURL(for: bookID) : nil
        let txtHandle = txtURL.flatMap { try? FileHandle(forReadingFrom: $0) }
        defer { try? txtHandle?.close() }
        let epubDir = (sourceType == .localEPUB) ? LocalFileStorage.epubExtractDirectory(for: bookID).standardizedFileURL : nil

        var out: [ChapterExcerpt] = []
        out.reserveCapacity(min(descriptors.count, maxIndex + 1))
        for item in descriptors where item.index >= 0 && item.index <= maxIndex {
            if let cached = item.cachedContent, !cached.isEmpty {
                out.append(ChapterExcerpt(index: item.index, title: item.title, text: cached))
                continue
            }
            switch sourceType {
            case .localTXT:
                guard let txtHandle,
                      item.byteLength > 0,
                      (try? txtHandle.seek(toOffset: UInt64(max(0, item.byteOffset)))) != nil,
                      let data = try? txtHandle.read(upToCount: item.byteLength),
                      let raw = String(data: data, encoding: .utf8) else { continue }
                let cleaned = LocalTXTProvider.cleanChapterBody(raw, title: item.title)
                if !cleaned.isEmpty {
                    out.append(ChapterExcerpt(index: item.index, title: item.title, text: cleaned))
                }
            case .localEPUB:
                guard let epubDir else { continue }
                let candidate = URL(fileURLWithPath: item.url, relativeTo: epubDir).standardizedFileURL
                guard candidate.path.hasPrefix(epubDir.path + "/"),
                      let data = try? Data(contentsOf: candidate),
                      let html = try? LocalTXTProvider.decodeText(from: data),
                      let plain = try? LocalEPUBProvider.extractPlainText(fromXHTML: html) else { continue }
                if !plain.isEmpty {
                    out.append(ChapterExcerpt(index: item.index, title: item.title, text: plain))
                }
            default:
                continue
            }
        }
        return out
    }

    /// Assembles the 3-tier spoiler-safe context:
    /// L1 Current reading window + L2 Long-term book memory (characters, plot digests, worldbuilding, clues, prequels, notes) + L3 Local RAG recall.
    nonisolated static func buildRichContext(
        mode: AICompanionMode,
        chapters: [ChapterExcerpt],
        currentChapterIndex: Int,
        currentChapterTitle: String,
        currentReadText: String,
        lookbackChapterCount: Int,
        userQuery: String,
        characters: [CharacterMemorySnapshot],
        digests: [AICompanionPlotDigest],
        notes: [ReaderNoteSnapshot],
        worldbuilding: [WorldbuildingEntry] = [],
        pendingClues: [ForeshadowingClue] = [],
        prequelBlocks: [PrequelMemoryBlock] = []
    ) -> RichContextResult {
        guard currentChapterIndex >= 0 else {
            return RichContextResult(composedText: "", recentChapterCount: 0, characterCount: 0, digestCount: 0, noteCount: 0, recalledHits: [])
        }

        // Strict spoiler ceiling: discard anything beyond `currentChapterIndex`.
        let safeChapters = chapters.filter { $0.index >= 0 && $0.index < currentChapterIndex && !$0.text.isEmpty }
        let safeCharacters = characters.filter { $0.firstSeenChapterIndex <= currentChapterIndex }
        let safeDigests = digests.filter { $0.endChapterIndex <= currentChapterIndex && !$0.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let safeNotes = notes.filter { $0.chapterIndex >= 0 && $0.chapterIndex <= currentChapterIndex && !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let safeWorldbuilding = worldbuilding.filter { ($0.firstSeenChapterIndex ?? 0) <= currentChapterIndex }
        let safeClues = pendingClues.filter { $0.chapterIndex >= 0 && $0.chapterIndex <= currentChapterIndex && $0.status == .pending }

        var sections: [String] = []
        var usedCharacters = 0
        var usedDigests = 0
        var usedNotes = 0
        var usedWorldbuilding = 0
        var usedClues = 0
        var usedPrequels = 0
        var recalledHits: [SemanticSearchHit] = []

        // L2-0. Linked prequel books (strictly their already-read digests/characters/codex)
        if mode != .chapterSummary && !prequelBlocks.isEmpty {
            var prequelLines: [String] = []
            for block in prequelBlocks.prefix(3) {
                var sub: [String] = []
                for d in block.digests.suffix(2) {
                    sub.append("剧情[\(d.rangeLabel)]：\(String(d.summary.prefix(160)))")
                }
                for c in block.characters.prefix(4) {
                    sub.append("人物 \(c.name)：\(String(c.summary.prefix(70)))")
                }
                for w in block.worldbuilding.prefix(3) {
                    sub.append("设定 \(w.name)：\(String(w.summary.prefix(60)))")
                }
                if !sub.isEmpty {
                    usedPrequels += 1
                    prequelLines.append("《\(block.bookTitle)》：" + sub.joined(separator: "；"))
                }
            }
            if !prequelLines.isEmpty {
                sections.append("【同系列前作记忆（仅已读）】\n" + prequelLines.joined(separator: "\n"))
            }
        }

        // L2a. Rolling long-term plot digests (gives continuity over 50-500 chapters in minimal tokens)
        if mode != .chapterSummary && !safeDigests.isEmpty {
            let recentDigests = Array(safeDigests.suffix(6))
            usedDigests = recentDigests.count
            let lines = recentDigests.map { "· [\($0.rangeLabel)] \($0.summary)" }
            sections.append("【长期剧情记忆（截至第\(currentChapterIndex + 1)章）】\n" + lines.joined(separator: "\n"))
        }

        // L2b. Spoiler-capped character archive (BM25 + mention priority when query is given)
        if !safeCharacters.isEmpty {
            let queryAndCurrent = userQuery + "\n" + currentReadText
            let trimmedForRank = userQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            let charBM25: [Double]
            if !trimmedForRank.isEmpty {
                let qTokens = LocalSemanticSearchEngine.tokenize(trimmedForRank)
                let docs = safeCharacters.map { LocalSemanticSearchEngine.tokenize("\($0.name) \($0.aliases) \($0.summary)") }
                charBM25 = LocalSemanticSearchEngine.bm25Scores(queryTokens: qTokens, documents: docs)
            } else {
                charBM25 = Array(repeating: 0, count: safeCharacters.count)
            }
            let ranked = safeCharacters.enumerated().sorted { lhs, rhs in
                let lScore = charBM25[lhs.offset] + (queryAndCurrent.contains(lhs.element.name) ? 3.0 : 0.0)
                let rScore = charBM25[rhs.offset] + (queryAndCurrent.contains(rhs.element.name) ? 3.0 : 0.0)
                if abs(lScore - rScore) > 0.01 { return lScore > rScore }
                return lhs.element.lastSeenChapterIndex > rhs.element.lastSeenChapterIndex
            }.map(\.element)
            let picked = Array(ranked.prefix(12))
            usedCharacters = picked.count
            let lines = picked.map { entry -> String in
                let aliasPart = entry.aliases.isEmpty ? "" : "（别名：\(entry.aliases)）"
                return "· \(entry.name)\(aliasPart)[第\(entry.firstSeenChapterIndex + 1)→\(entry.lastSeenChapterIndex + 1)章]：\(entry.summary)"
            }
            sections.append("【本书人物志（已读范围）】\n" + lines.joined(separator: "\n"))
        }

        // L2c. Worldbuilding codex entries (BM25 + mention priority when query is given)
        if !safeWorldbuilding.isEmpty {
            let queryAndCurrent = userQuery + "\n" + currentReadText
            let trimmedForRank = userQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            let codexBM25: [Double]
            if !trimmedForRank.isEmpty {
                let qTokens = LocalSemanticSearchEngine.tokenize(trimmedForRank)
                let docs = safeWorldbuilding.map { LocalSemanticSearchEngine.tokenize("\($0.name) \($0.summary)") }
                codexBM25 = LocalSemanticSearchEngine.bm25Scores(queryTokens: qTokens, documents: docs)
            } else {
                codexBM25 = Array(repeating: 0, count: safeWorldbuilding.count)
            }
            let ranked = safeWorldbuilding.enumerated().sorted { lhs, rhs in
                let lScore = codexBM25[lhs.offset] + (queryAndCurrent.contains(lhs.element.name) ? 3.0 : 0.0)
                let rScore = codexBM25[rhs.offset] + (queryAndCurrent.contains(rhs.element.name) ? 3.0 : 0.0)
                if abs(lScore - rScore) > 0.01 { return lScore > rScore }
                return lhs.element.createdAt > rhs.element.createdAt
            }.map(\.element)
            let picked = Array(ranked.prefix(10))
            usedWorldbuilding = picked.count
            let lines = picked.map { "· [\($0.category.displayName)] \($0.name)：\(String($0.summary.prefix(100)))" }
            sections.append("【世界观词条库】\n" + lines.joined(separator: "\n"))
        }

        // L2d. Pending foreshadowing clues up to current chapter (BM25 prioritized when query is given)
        if mode != .chapterSummary && !safeClues.isEmpty {
            let trimmedForRank = userQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            let rankedClues: [ForeshadowingClue]
            if !trimmedForRank.isEmpty {
                let qTokens = LocalSemanticSearchEngine.tokenize(trimmedForRank)
                let docs = safeClues.map { LocalSemanticSearchEngine.tokenize("\($0.excerpt) \($0.note)") }
                let scores = LocalSemanticSearchEngine.bm25Scores(queryTokens: qTokens, documents: docs)
                rankedClues = safeClues.enumerated().sorted { lhs, rhs in
                    if abs(scores[lhs.offset] - scores[rhs.offset]) > 0.01 {
                        return scores[lhs.offset] > scores[rhs.offset]
                    }
                    return lhs.element.chapterIndex > rhs.element.chapterIndex
                }.map(\.element)
            } else {
                rankedClues = safeClues.sorted { $0.chapterIndex > $1.chapterIndex }
            }
            let picked = Array(rankedClues.prefix(6))
            usedClues = picked.count
            let lines = picked.map { clue -> String in
                let desc = clue.note.isEmpty ? clue.excerpt : clue.note
                return "· [第\(clue.chapterIndex + 1)章·\(clue.category.displayName)] \(String(desc.prefix(110)))"
            }
            sections.append("【待回收伏笔线索】\n" + lines.joined(separator: "\n"))
        }

        // L2e. Reader's own notes/annotations up to current chapter (BM25 prioritized when query is given)
        if !safeNotes.isEmpty {
            let trimmedForRank = userQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            let rankedNotes: [ReaderNoteSnapshot]
            if !trimmedForRank.isEmpty {
                let qTokens = LocalSemanticSearchEngine.tokenize(trimmedForRank)
                let docs = safeNotes.map { LocalSemanticSearchEngine.tokenize("\($0.excerpt) \($0.content)") }
                let scores = LocalSemanticSearchEngine.bm25Scores(queryTokens: qTokens, documents: docs)
                rankedNotes = safeNotes.enumerated().sorted { lhs, rhs in
                    if abs(scores[lhs.offset] - scores[rhs.offset]) > 0.01 {
                        return scores[lhs.offset] > scores[rhs.offset]
                    }
                    return lhs.element.chapterIndex > rhs.element.chapterIndex
                }.map(\.element)
            } else {
                rankedNotes = safeNotes.sorted { $0.chapterIndex > $1.chapterIndex }
            }
            let pickedNotes = Array(rankedNotes.prefix(6))
            usedNotes = pickedNotes.count
            let lines = pickedNotes.map { note -> String in
                let quote = note.excerpt.isEmpty ? "" : "「\(String(note.excerpt.prefix(40)))」→ "
                return "· [第\(note.chapterIndex + 1)章] \(quote)\(String(note.content.prefix(120)))"
            }
            sections.append("【读者批注与线索】\n" + lines.joined(separator: "\n"))
        }

        // L1. Current reading window
        let clampedLookback = max(1, min(8, lookbackChapterCount))
        let windowStart = max(0, currentChapterIndex - (clampedLookback - 1))
        var recentChaptersUsed = currentReadText.isEmpty ? 0 : 1
        var windowChunks: [String] = []
        if !currentReadText.isEmpty {
            windowChunks.append("【第\(currentChapterIndex + 1)章 \(currentChapterTitle) · 已显示部分】\n\(currentReadText.suffix(4200))")
        }
        var recentIndices = Set<Int>([currentChapterIndex])
        if mode != .chapterSummary {
            let previous = safeChapters
                .filter { $0.index >= windowStart && $0.index < currentChapterIndex }
                .sorted { $0.index > $1.index }
            var remainingBudget = max(0, 6800 - (windowChunks.first?.count ?? 0))
            for ch in previous {
                let chunk = "【第\(ch.index + 1)章 \(ch.title)】\n\(balancedTrim(ch.text, maxChars: 1800))"
                guard chunk.count + 2 <= remainingBudget else { break }
                windowChunks.insert(chunk, at: 0)
                recentIndices.insert(ch.index)
                recentChaptersUsed += 1
                remainingBudget -= chunk.count + 2
            }
        }

        // L3. On-demand spoiler-safe local RAG recall for historical chapters earlier than the recent window
        let trimmedQuery = userQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedQuery.isEmpty && mode != .chapterSummary {
            let historicalInputs: [LocalSemanticSearchEngine.ChapterInput] = safeChapters
                .filter { !recentIndices.contains($0.index) }
                .map { LocalSemanticSearchEngine.ChapterInput(index: $0.index, title: $0.title, content: $0.text) }
            if !historicalInputs.isEmpty {
                let hits = LocalSemanticSearchEngine.search(
                    query: trimmedQuery,
                    chapters: historicalInputs,
                    maxChapterIndex: currentChapterIndex - 1,
                    limit: 4
                )
                if !hits.isEmpty {
                    recalledHits = hits
                    let lines = hits.map { hit in
                        "· [第\(hit.chapterIndex + 1)章 \(hit.chapterTitle)] \(hit.paragraphText)"
                    }
                    sections.append("【跨章回忆检索（本地防剧透命中）】\n" + lines.joined(separator: "\n"))
                }
            }
        }

        if !windowChunks.isEmpty {
            sections.append(windowChunks.joined(separator: "\n\n"))
        }

        return RichContextResult(
            composedText: sections.joined(separator: "\n\n"),
            recentChapterCount: recentChaptersUsed,
            characterCount: usedCharacters,
            digestCount: usedDigests,
            noteCount: usedNotes,
            recalledHits: recalledHits,
            worldbuildingCount: usedWorldbuilding,
            clueCount: usedClues,
            prequelBookCount: usedPrequels
        )
    }

    // MARK: - Chapter Citation Parsing (Arabic & Chinese Numerals)

    /// Extracts unique 0-based chapter indices cited in an AI reply (e.g. `第12章` / `第七十九章`),
    /// strictly bounded to `0...maxChapterIndex` so tapping a citation can never jump ahead and spoil.
    nonisolated static func extractCitedChapterIndices(
        from replyText: String,
        maxChapterIndex: Int,
        chapterTitles: [String] = []
    ) -> [Int] {
        guard maxChapterIndex >= 0, !replyText.isEmpty else { return [] }
        let pattern = #"第\s*([0-9]{1,5}|[零〇一二两三四五六七八九十百千万]{1,12})\s*[章回节话]"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = replyText as NSString
        let matches = regex.matches(in: replyText, range: NSRange(location: 0, length: ns.length))
        var seen = Set<Int>()
        var result: [Int] = []
        for match in matches where match.numberOfRanges >= 2 {
            let token = ns.substring(with: match.range(at: 1))
            guard let chapterNumber = parseChapterNumber(token), chapterNumber >= 1 else { continue }
            let resolvedIndex: Int?
            if !chapterTitles.isEmpty,
               let exactMatch = chapterTitles.prefix(maxChapterIndex + 1).firstIndex(where: { title in
                   titleMatchesChapterNumber(title, number: chapterNumber)
               }) {
                resolvedIndex = exactMatch
            } else {
                let candidate = chapterNumber - 1
                resolvedIndex = (candidate >= 0 && candidate <= maxChapterIndex) ? candidate : nil
            }
            if let idx = resolvedIndex, idx >= 0, idx <= maxChapterIndex, seen.insert(idx).inserted {
                result.append(idx)
            }
        }
        return result
    }

    private nonisolated static func titleMatchesChapterNumber(_ title: String, number: Int) -> Bool {
        let pattern = #"第\s*([0-9]{1,5}|[零〇一二两三四五六七八九十百千万]{1,12})\s*[章回节话]"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        let ns = title as NSString
        guard let m = regex.firstMatch(in: title, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges >= 2 else { return false }
        return parseChapterNumber(ns.substring(with: m.range(at: 1))) == number
    }

    nonisolated static func parseChapterNumber(_ raw: String) -> Int? {
        if let arabic = Int(raw) { return arabic }
        let digits: [Character: Int] = [
            "零": 0, "〇": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4,
            "五": 5, "六": 6, "七": 7, "八": 8, "九": 9
        ]
        let units: [Character: Int] = ["十": 10, "百": 100, "千": 1000, "万": 10000]
        var total = 0
        var section = 0
        var number = 0
        for ch in raw {
            if let d = digits[ch] {
                number = d
            } else if let u = units[ch] {
                if u == 10000 {
                    section = (section + number) * u
                    total += section
                    section = 0
                    number = 0
                } else {
                    let factor = (number == 0 && u == 10 && section == 0) ? 1 : number
                    section += factor * u
                    number = 0
                }
            } else {
                return nil
            }
        }
        let value = total + section + number
        return value > 0 ? value : nil
    }
}
