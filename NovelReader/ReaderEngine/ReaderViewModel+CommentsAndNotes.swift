import Foundation
import SwiftData
import UIKit

extension ReaderViewModel {
    // MARK: - Paragraph / God / Chapter Comments & Local Notes

    struct CommentSelection: Identifiable {
        let anchor: CommentAnchor
        let chapterID: UUID?
        let chapterGeneration: UInt64
        var id: String { anchor.id }
    }

    func commentSelection(for anchor: CommentAnchor) -> CommentSelection {
        CommentSelection(
            anchor: anchor,
            chapterID: chapters.indices.contains(currentChapterIndex) ? chapters[currentChapterIndex].id : nil,
            chapterGeneration: chapterLoadGeneration
        )
    }

    func commentAnchor(for selection: CommentSelection) -> CommentAnchor? {
        guard selection.chapterGeneration == chapterLoadGeneration,
              chapters.indices.contains(currentChapterIndex),
              selection.chapterID == chapters[currentChapterIndex].id,
              !isPrivacyLocked else { return nil }
        if let anchor = chapterComments.anchors.first(where: { $0.id == selection.anchor.id }) {
            return anchor
        }
        let anchor = selection.anchor
        guard anchor.remoteURL == nil else { return nil }
        if anchor.kind == .chapter, anchor.paragraphIndex == -1,
           anchor.id == "local-chapter-\(currentChapterIndex)" {
            return chapterCommentAnchor()
        }
        if anchor.kind == .paragraph, cleanedParagraphs.indices.contains(anchor.paragraphIndex),
           anchor.id == "local-para-\(anchor.paragraphIndex)" {
            return paragraphCommentAnchor(for: anchor.paragraphIndex, paragraphText: cleanedParagraphs[anchor.paragraphIndex])
        }
        return nil
    }

    func submitLocalNote(_ content: String, for selection: CommentSelection) {
        guard let anchor = commentAnchor(for: selection) else { return }
        addLocalNote(paragraphIndex: anchor.paragraphIndex, excerpt: anchor.previewText, content: content)
    }

    var cleanedParagraphs: [String] {
        let text = currentChapterText
        if cachedCleanedParagraphsText == text {
            return cachedCleanedParagraphs
        }
        let parsed = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        cachedCleanedParagraphsText = text
        cachedCleanedParagraphs = parsed
        return parsed
    }

    var chapterGodHighlights: [CommentAnchor] {
        chapterComments.anchors.filter { $0.kind == .godComment }
    }

    var totalChapterCommentCount: Int {
        let chapterCount = chapterComments.chapterAnchor?.count ?? 0
        if chapterCount > 0 { return chapterCount }
        return chapterComments.anchors.reduce(0) { $0 + $1.count }
    }

    func chapterCommentAnchor() -> CommentAnchor {
        if let existing = chapterComments.chapterAnchor {
            return existing
        }
        let localCount = localNotes(for: -1).count
        return CommentAnchor(
            id: "local-chapter-\(currentChapterIndex)",
            paragraphIndex: -1,
            kind: .chapter,
            count: localCount,
            previewText: "",
            remoteURL: nil,
            title: "本章说"
        )
    }

    func paragraphCommentAnchor(for paragraphIndex: Int, paragraphText: String) -> CommentAnchor {
        if let existing = chapterComments.paragraphAnchorsByIndex[paragraphIndex] {
            return existing
        }
        return CommentAnchor(
            id: "local-para-\(paragraphIndex)",
            paragraphIndex: paragraphIndex,
            kind: .paragraph,
            count: localNotes(for: paragraphIndex).count,
            previewText: String(paragraphText.prefix(60)),
            remoteURL: nil,
            title: "段评批注"
        )
    }

    func localNotes(for paragraphIndex: Int) -> [LocalReaderNote] {
        currentChapterLocalNotes.filter {
            $0.paragraphIndex == paragraphIndex && !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    var tocNotes: [LocalReaderNote] {
        _ = localNotesRevision
        guard !isPrivacyLocked else { return [] }
        let targetBookID = book.id
        let descriptor = FetchDescriptor<LocalReaderNote>(
            predicate: #Predicate { $0.bookID == targetBookID && $0.content != "" },
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    func jumpToLocalNote(_ note: LocalReaderNote) async {
        let privacyGeneration = currentPrivacyGeneration()
        guard canContinue(privacyGeneration: privacyGeneration), note.bookID == book.id,
              tocNotes.contains(where: { $0.id == note.id }), chapters.indices.contains(note.chapterIndex) else { return }
        let chapterIndex = note.chapterIndex
        let paragraphIndex = note.paragraphIndex
        guard let generation = await loadChapter(at: chapterIndex, targetCharOffset: 0),
              generation == chapterLoadGeneration, currentChapterIndex == chapterIndex,
              canContinue(privacyGeneration: privacyGeneration) else { return }
        if paragraphIndex >= 0 { jumpToParagraph(paragraphIndex) }
    }

    func addLocalNote(paragraphIndex: Int, excerpt: String, content: String) {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let note = LocalReaderNote(
            bookID: book.id,
            chapterIndex: currentChapterIndex,
            paragraphIndex: paragraphIndex,
            paragraphExcerpt: excerpt,
            content: trimmed,
            bookTitle: book.title,
            chapterTitle: currentChapterTitle
        )
        modelContext.insert(note)
        try? modelContext.save()
        reloadLocalNotesAndMergeComments()
        repaginate(preservingOffset: true)
    }

    /// Adds, recolors, or clears a multi-color highlight underline on a paragraph.
    func toggleHighlight(paragraphIndex: Int, paragraphText: String, color: HighlightInkColor) {
        let existing = currentChapterLocalNotes.first {
            $0.paragraphIndex == paragraphIndex && !$0.highlightColorHex.isEmpty
        }
        if let existing {
            if existing.highlightColorHex == color.hex {
                if existing.content.isEmpty {
                    modelContext.delete(existing)
                } else {
                    existing.highlightColorHex = ""
                }
            } else {
                existing.highlightColorHex = color.hex
            }
        } else {
            let note = LocalReaderNote(
                bookID: book.id,
                chapterIndex: currentChapterIndex,
                paragraphIndex: paragraphIndex,
                paragraphExcerpt: paragraphText.trimmingCharacters(in: .whitespacesAndNewlines),
                content: "",
                highlightColorHex: color.hex,
                bookTitle: book.title,
                chapterTitle: currentChapterTitle
            )
            modelContext.insert(note)
        }
        try? modelContext.save()
        reloadLocalNotesAndMergeComments()
    }

    /// Finds which 0-based paginated page contains the given 0-based body paragraph index (for TTS auto-follow).
    func pageIndex(containingParagraph targetParagraphIndex: Int) -> Int? {
        guard targetParagraphIndex >= 0, !pageSlices.isEmpty else { return nil }
        if cachedParagraphPageMapToken != renderToken {
            var map: [Int: Int] = [:]
            let fullLen = fullAttributedText.length
            for (idx, slice) in pageSlices.enumerated() {
                let clamped = NSIntersectionRange(slice.range, NSRange(location: 0, length: fullLen))
                guard clamped.length > 0 else { continue }
                fullAttributedText.enumerateAttribute(.novelParagraphIndex, in: clamped) { value, _, _ in
                    if let pIdx = value as? Int, map[pIdx] == nil {
                        map[pIdx] = idx
                    }
                }
            }
            cachedParagraphPageMap = map
            cachedParagraphPageMapToken = renderToken
        }
        return cachedParagraphPageMap[targetParagraphIndex]
    }

    func jumpToPage(_ targetPageIndex: Int, scrollCharOffset: Int? = nil) {
        guard canContinue(privacyGeneration: currentPrivacyGeneration()), pageSlices.indices.contains(targetPageIndex) else { return }
        currentPageIndex = targetPageIndex
        currentCharOffset = pageSlices[targetPageIndex].range.location
        publishScrollAnchor(charOffset: scrollCharOffset)
        saveProgress()
    }

    func jumpToParagraph(_ index: Int) {
        var offset: Int?
        fullAttributedText.enumerateAttribute(.novelParagraphIndex, in: NSRange(location: 0, length: fullAttributedText.length)) { value, range, stop in
            if value as? Int == index {
                offset = range.location
                stop.pointee = true
            }
        }
        guard let offset, let page = pageIndex(containingParagraph: index) else { return }
        jumpToPage(page, scrollCharOffset: offset)
    }

    func deleteLocalNote(_ note: LocalReaderNote) {
        guard canContinue(privacyGeneration: currentPrivacyGeneration()), note.bookID == book.id else { return }
        if note.highlightColorHex.isEmpty {
            modelContext.delete(note)
        } else {
            note.content = "" // keep the highlight; only the comment is removed
        }
        try? modelContext.save()
        reloadLocalNotesAndMergeComments()
        repaginate(preservingOffset: true)
    }

    enum InlineCorrectionScope: String, CaseIterable, Sendable {
        case bookReplaceRule
        case currentChapterOnly
    }

    /// Previews how many occurrences a plain-text inline correction will match in the current chapter and cached chapters.
    func previewInlineCorrectionMatchCount(for displayedText: String) -> (currentChapterHits: Int, cachedChaptersAffected: Int, totalCachedHits: Int) {
        let trimmed = displayedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return (0, 0, 0) }
        let pattern = resolvedRawPurifyPattern(for: trimmed)
        let currentHits = Self.countOccurrences(of: pattern, in: rawChapterText)
        var chaptersHit = 0
        var totalHits = 0
        for ch in book.chapters {
            guard let cached = ch.cachedContent, !cached.isEmpty else { continue }
            let hits = Self.countOccurrences(of: pattern, in: cached)
            if hits > 0 {
                chaptersHit += 1
                totalHits += hits
            }
        }
        return (currentHits, chaptersHit, max(currentHits, totalHits))
    }

    /// Applies a WYSIWYG inline text correction either to the current chapter's cached text
    /// or as a persistent book-scoped plain-text `ReplaceRule`, then immediately repaginates.
    @discardableResult
    func applyInlineTextCorrection(
        original: String,
        replacement: String,
        scope: InlineCorrectionScope
    ) -> Int {
        let trimmed = original.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != replacement else { return 0 }
        let effectivePattern = resolvedRawPurifyPattern(for: trimmed)

        switch scope {
        case .currentChapterOnly:
            let hits = Self.countOccurrences(of: effectivePattern, in: rawChapterText)
            let updatedRaw = rawChapterText.replacingOccurrences(of: effectivePattern, with: replacement)
            rawChapterText = updatedRaw
            if let currentCh = book.chapters.first(where: { $0.index == currentChapterIndex }),
               let cached = currentCh.cachedContent {
                currentCh.cachedContent = cached.replacingOccurrences(of: effectivePattern, with: replacement)
                try? modelContext.save()
            }
            currentChapterText = settings.chineseScriptMode(for: book.id).convert(updatedRaw)
            repaginate(preservingOffset: true)
            return max(1, hits)

        case .bookReplaceRule:
            let preview = previewInlineCorrectionMatchCount(for: trimmed)
            let shortLabel = String(trimmed.prefix(14))
            let rule = ReplaceRule(
                name: replacement.isEmpty ? "快捷净化：\(shortLabel)" : "正文纠错：\(shortLabel)",
                pattern: effectivePattern,
                replacement: replacement,
                isRegex: false,
                isEnabled: true,
                scope: book.title
            )
            modelContext.insert(rule)
            try? modelContext.save()

            let cleaned = applyActiveReplaceRules(to: rawChapterText)
            rawChapterText = cleaned
            currentChapterText = settings.chineseScriptMode(for: book.id).convert(cleaned)
            repaginate(preservingOffset: true)
            return max(1, preview.totalCachedHits)
        }
    }

    private static func countOccurrences(of needle: String, in haystack: String) -> Int {
        guard !needle.isEmpty else { return 0 }
        var count = 0
        var searchStart = haystack.startIndex
        while searchStart < haystack.endIndex,
              let range = haystack.range(of: needle, range: searchStart..<haystack.endIndex) {
            count += 1
            searchStart = range.upperBound
        }
        return count
    }

    /// Adds a one-tap plain-text purification rule scoped to this book and immediately refreshes the chapter.
    func addQuickReplaceRule(for targetText: String) {
        let trimmed = targetText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let effectivePattern = resolvedRawPurifyPattern(for: trimmed)
        let shortLabel = String(trimmed.prefix(16))
        let rule = ReplaceRule(
            name: "快捷净化：\(shortLabel)",
            pattern: effectivePattern,
            replacement: "",
            isRegex: false,
            isEnabled: true,
            scope: book.title
        )
        modelContext.insert(rule)
        try? modelContext.save()

        let cleaned = applyActiveReplaceRules(to: rawChapterText)
        rawChapterText = cleaned
        currentChapterText = settings.chineseScriptMode(for: book.id).convert(cleaned)
        repaginate(preservingOffset: true)
    }

    /// Maps displayed Traditional/converted text back to its pre-conversion substring in `rawChapterText`
    /// because `ReplaceRule` runs before `chineseScriptMode.convert`.
    private func resolvedRawPurifyPattern(for displayedText: String) -> String {
        let scriptMode = settings.chineseScriptMode(for: book.id)
        guard scriptMode != .original, !rawChapterText.contains(displayedText) else {
            return displayedText
        }
        let rawLines = rawChapterText.components(separatedBy: .newlines)
        for rawLine in rawLines {
            let trimmedRaw = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedRaw.isEmpty else { continue }
            let converted = scriptMode.convert(trimmedRaw)
            if converted == displayedText {
                return trimmedRaw
            }
            if let range = converted.range(of: displayedText), converted.count == trimmedRaw.count {
                let startOffset = converted.distance(from: converted.startIndex, to: range.lowerBound)
                let length = converted.distance(from: range.lowerBound, to: range.upperBound)
                let rawStart = trimmedRaw.index(trimmedRaw.startIndex, offsetBy: startOffset)
                let rawEnd = trimmedRaw.index(rawStart, offsetBy: length)
                return String(trimmedRaw[rawStart..<rawEnd])
            }
        }
        return displayedText
    }

    private func reloadLocalNotesAndMergeComments() {
        let state = localNotesAndComments(chapterIndex: currentChapterIndex, baseComments: baseChapterComments)
        currentChapterLocalNotes = state.notes
        paragraphHighlights = state.highlights
        chapterComments = state.comments
        syncVerticalSegmentNotesAndHighlights(
            chapterIndex: currentChapterIndex,
            localNotes: state.notes,
            highlights: state.highlights,
            comments: state.comments
        )
        localNotesRevision &+= 1
    }

    /// Background-fetches real chapter comments ("本章说") from a Legado `remoteURL`
    /// AND expands source-truncated (`...`) god-comment previews when multi-line display is enabled,
    /// then refreshes the chapter-end glass bar / pagination in place.
    func scheduleRemoteChapterCommentPrefetch(
        forChapterIndex targetChapterIndex: Int,
        commentsBundle: ChapterCommentsBundle,
        cancellingPrevious: Bool = true
    ) {
        let chapterAnchor = commentsBundle.chapterAnchor
        let needsChapterFetch = (chapterAnchor?.kind == .chapter)
            && (chapterAnchor?.nativeComments.isEmpty ?? false)
            && !(chapterAnchor?.remoteURL?.isEmpty ?? true)
        let cStyle = settings.typographyConfig(forBookID: book.id, bookTitle: book.title).commentStyle
        let maxGodLines = cStyle.godCommentMaxLines
        let maxGodCount = cStyle.godCommentMaxCount
        let godMap = commentsBundle.godCommentsByParagraphIndex
        let paraMap = commentsBundle.paragraphAnchorsByIndex

        let truncatedGodAnchors: [CommentAnchor] = (maxGodLines != 1)
            ? Array(commentsBundle.anchors.filter { anchor in
                anchor.kind == .godComment
                    && !(anchor.remoteURL?.isEmpty ?? true)
                    && (anchor.previewText.hasSuffix("...") || anchor.previewText.hasSuffix("…"))
            }.prefix(3))
            : []

        // When user requests > 1 god comments per paragraph, select up to 6 hottest paragraphs
        // (prioritizing paragraphs that already carry a source god comment, then top hot paragraph anchors).
        let multiGodTargets: [(paragraphIndex: Int, url: String)] = {
            guard maxGodCount > 1 else { return [] }
            var candidates: [(paragraphIndex: Int, url: String, hasExistingGod: Bool, heat: Int)] = []
            var seenParas = Set<Int>()

            for (pIdx, gods) in godMap {
                guard gods.count < maxGodCount else { continue }
                let url = gods.compactMap(\.remoteURL).first(where: { !$0.isEmpty })
                    ?? paraMap[pIdx]?.remoteURL
                guard let url, !url.isEmpty else { continue }
                seenParas.insert(pIdx)
                candidates.append((pIdx, url, true, max(paraMap[pIdx]?.count ?? 0, 1)))
            }

            let minHeat = max(3, cStyle.minHotCommentCount)
            for (pIdx, para) in paraMap where !seenParas.contains(pIdx) {
                guard para.count >= minHeat, let url = para.remoteURL, !url.isEmpty else { continue }
                candidates.append((pIdx, url, false, para.count))
            }

            candidates.sort { lhs, rhs in
                if lhs.hasExistingGod != rhs.hasExistingGod { return lhs.hasExistingGod && !rhs.hasExistingGod }
                if lhs.heat != rhs.heat { return lhs.heat > rhs.heat }
                return lhs.paragraphIndex < rhs.paragraphIndex
            }
            return candidates.prefix(6).map { ($0.paragraphIndex, $0.url) }
        }()

        guard needsChapterFetch || !truncatedGodAnchors.isEmpty || !multiGodTargets.isEmpty else { return }

        if cancellingPrevious {
            remoteChapterCommentTask?.cancel()
        }
        let privacyEpoch = currentPrivacyGeneration()
        let sourceKey = book.sourceIdentifier
        let chapterRemoteURL = needsChapterFetch ? chapterAnchor?.remoteURL : nil

        let task = Task { @MainActor [weak self] in
            var fetchedChapterItems: [ChapterCommentItem] = []
            if let remoteURL = chapterRemoteURL {
                fetchedChapterItems = await RemoteChapterCommentFetcher.fetchChapterComments(
                    urlString: remoteURL,
                    sourceKey: sourceKey,
                    limit: 8
                )
            }

            var extraGodsByParagraph: [Int: [ChapterCommentItem]] = [:]
            if !multiGodTargets.isEmpty {
                let fetchLimit = max(maxGodCount + 2, 6)
                for target in multiGodTargets {
                    guard !Task.isCancelled else { break }
                    let items = await RemoteChapterCommentFetcher.fetchChapterComments(
                        urlString: target.url,
                        sourceKey: sourceKey,
                        limit: fetchLimit
                    )
                    if !items.isEmpty {
                        extraGodsByParagraph[target.paragraphIndex] = items
                    }
                }
            }

            var expandedGodTexts: [String: String] = [:]
            for god in truncatedGodAnchors {
                guard !Task.isCancelled else { break }
                if extraGodsByParagraph[god.paragraphIndex] != nil { continue }
                guard let url = god.remoteURL else { continue }
                let items = await RemoteChapterCommentFetcher.fetchChapterComments(
                    urlString: url,
                    sourceKey: sourceKey,
                    limit: 3
                )
                let rawStem = god.previewText
                    .replacingOccurrences(of: "...", with: "")
                    .replacingOccurrences(of: "…", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let matchPrefix = String(rawStem.prefix(min(10, rawStem.count)))
                if let matched = items.first(where: { !matchPrefix.isEmpty && $0.content.contains(matchPrefix) && $0.content.count > rawStem.count })
                    ?? items.first(where: { $0.content.count > rawStem.count + 4 }) {
                    expandedGodTexts[god.id] = matched.content
                }
            }

            guard let self,
                  !Task.isCancelled,
                  (!fetchedChapterItems.isEmpty || !expandedGodTexts.isEmpty || !extraGodsByParagraph.isEmpty),
                  self.canContinue(privacyGeneration: privacyEpoch) else { return }

            if self.currentChapterIndex == targetChapterIndex {
                var updatedBase = self.baseChapterComments
                if !fetchedChapterItems.isEmpty {
                    updatedBase = updatedBase.withInjectedChapterComments(fetchedChapterItems)
                }
                if !expandedGodTexts.isEmpty {
                    updatedBase = updatedBase.withExpandedGodComments(expandedGodTexts)
                }
                if !extraGodsByParagraph.isEmpty {
                    updatedBase = updatedBase.withAppendedGodComments(extraGodsByParagraph, maxPerParagraph: maxGodCount)
                }
                self.baseChapterComments = updatedBase
                let state = self.localNotesAndComments(
                    chapterIndex: targetChapterIndex,
                    baseComments: updatedBase
                )
                self.chapterComments = state.comments
                self.syncVerticalSegmentNotesAndHighlights(
                    chapterIndex: targetChapterIndex,
                    localNotes: state.notes,
                    highlights: state.highlights,
                    comments: state.comments
                )
                if self.settings.effectivePageTurnMode(for: self.book.id) != .vertical,
                   self.renderedChapterIndex == targetChapterIndex {
                    self.repaginate(preservingOffset: true)
                }
            } else if let idx = self.verticalTailSegments.firstIndex(where: { $0.chapterIndex == targetChapterIndex }) {
                let seg = self.verticalTailSegments[idx]
                var updatedBase = seg.baseComments
                if !fetchedChapterItems.isEmpty {
                    updatedBase = updatedBase.withInjectedChapterComments(fetchedChapterItems)
                }
                if !expandedGodTexts.isEmpty {
                    updatedBase = updatedBase.withExpandedGodComments(expandedGodTexts)
                }
                if !extraGodsByParagraph.isEmpty {
                    updatedBase = updatedBase.withAppendedGodComments(extraGodsByParagraph, maxPerParagraph: maxGodCount)
                }
                let state = self.localNotesAndComments(chapterIndex: targetChapterIndex, baseComments: updatedBase)
                self.verticalTailSegments[idx] = VerticalScrollChapterSegment(
                    chapterIndex: seg.chapterIndex,
                    chapterID: seg.chapterID,
                    title: seg.title,
                    rawText: seg.rawText,
                    displayText: seg.displayText,
                    paragraphs: seg.paragraphs,
                    baseComments: updatedBase,
                    comments: state.comments,
                    localNotes: state.notes,
                    highlights: state.highlights,
                    renderToken: seg.renderToken
                )
            }
        }
        if cancellingPrevious {
            remoteChapterCommentTask = task
        }
    }

    func localNotesAndComments(
        chapterIndex targetChapterIndex: Int,
        baseComments: ChapterCommentsBundle
    ) -> (notes: [LocalReaderNote], highlights: [Int: String], comments: ChapterCommentsBundle) {
        let targetBookID = book.id
        let descriptor = FetchDescriptor<LocalReaderNote>(
            predicate: #Predicate { $0.bookID == targetBookID && $0.chapterIndex == targetChapterIndex },
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        let notes = (try? modelContext.fetch(descriptor)) ?? []
        var hiMap: [Int: String] = [:]
        for n in notes where n.paragraphIndex >= 0 && !n.highlightColorHex.isEmpty {
            if hiMap[n.paragraphIndex] == nil {
                hiMap[n.paragraphIndex] = n.highlightColorHex
            }
        }
        var mergedAnchors = baseComments.anchors
        let notesByPara = Dictionary(
            grouping: notes.filter { !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty },
            by: \.paragraphIndex
        )

        for (paraIdx, paraNotes) in notesByPara {
            guard !paraNotes.isEmpty else { continue }
            if paraIdx < 0 {
                if let existingIdx = mergedAnchors.firstIndex(where: { $0.kind == .chapter }) {
                    let old = mergedAnchors[existingIdx]
                    mergedAnchors[existingIdx] = CommentAnchor(
                        id: old.id,
                        paragraphIndex: -1,
                        kind: .chapter,
                        count: old.count + paraNotes.count,
                        previewText: old.previewText,
                        remoteURL: old.remoteURL,
                        title: old.title,
                        nativeComments: old.nativeComments
                    )
                } else {
                    mergedAnchors.append(CommentAnchor(
                        id: "local-chapter-\(targetChapterIndex)",
                        paragraphIndex: -1,
                        kind: .chapter,
                        count: paraNotes.count,
                        previewText: "",
                        remoteURL: nil,
                        title: "本章说"
                    ))
                }
            } else {
                if let existingIdx = mergedAnchors.firstIndex(where: { $0.kind == .paragraph && $0.paragraphIndex == paraIdx }) {
                    let old = mergedAnchors[existingIdx]
                    mergedAnchors[existingIdx] = CommentAnchor(
                        id: old.id,
                        paragraphIndex: paraIdx,
                        kind: .paragraph,
                        count: old.count + paraNotes.count,
                        previewText: old.previewText,
                        remoteURL: old.remoteURL,
                        title: old.title,
                        nativeComments: old.nativeComments
                    )
                } else {
                    mergedAnchors.append(CommentAnchor(
                        id: "local-para-\(paraIdx)",
                        paragraphIndex: paraIdx,
                        kind: .paragraph,
                        count: paraNotes.count,
                        previewText: paraNotes.first?.paragraphExcerpt ?? "",
                        remoteURL: nil,
                        title: "段评批注"
                    ))
                }
            }
        }

        // Merge on-demand AI陪看模拟神评 into native `.godComment` anchors so local TXT/EPUB & niche books share exact god-comment styling
        let simulated = AICompanionSimulatedCommentsStore.shared.comments(for: targetBookID, chapterIndex: targetChapterIndex)
        for item in simulated {
            let anchorID = "ai-sim-god-\(targetChapterIndex)-\(item.paragraphIndex)-\(item.id.uuidString.prefix(6))"
            if !mergedAnchors.contains(where: { $0.id == anchorID }) {
                mergedAnchors.append(
                    CommentAnchor(
                        id: anchorID,
                        paragraphIndex: item.paragraphIndex,
                        kind: .godComment,
                        count: 1,
                        previewText: "\(item.authorName)：\(item.content)",
                        remoteURL: nil,
                        title: "AI 陪看神评"
                    )
                )
            }
        }

        return (notes, hiMap, ChapterCommentsBundle(anchors: mergedAnchors))
    }

    func refreshSimulatedCommentsAndRepaginate() {
        reloadLocalNotesAndMergeComments()
        repaginate(preservingOffset: true)
    }

    private func applyActiveReplaceRules(to raw: String) -> String {
        ReplaceRuleEngine.apply(rules: activeReplaceRules(), to: raw, bookTitle: book.title)
    }

    func activeReplaceRules() -> [ReplaceRuleSnapshot] {
        guard settings.replaceRulesEnabled(for: book.id) else { return [] }
        let descriptor = FetchDescriptor<ReplaceRule>(predicate: #Predicate { $0.isEnabled })
        return ((try? modelContext.fetch(descriptor)) ?? []).map(\.snapshot)
    }
}
