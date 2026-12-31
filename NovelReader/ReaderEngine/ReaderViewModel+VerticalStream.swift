import Foundation
import SwiftUI

extension ReaderViewModel {

    static let maxVerticalTailSegments = 6

    /// Ordered list of chapters currently mounted in the seamless vertical scroll stream.
    var verticalStreamChapters: [VerticalScrollChapterSegment] {
        var result: [VerticalScrollChapterSegment] = []
        if let head = verticalHeadSegment {
            result.append(head)
        }
        result.append(contentsOf: verticalTailSegments)
        return result
    }

    var activeVerticalSegment: VerticalScrollChapterSegment? {
        verticalStreamChapters.first(where: { $0.chapterIndex == currentChapterIndex })
    }

    var isInVerticalTailSegment: Bool {
        settings.effectivePageTurnMode(for: book.id) == .vertical
            && fullAttributedTextChapterIndex != currentChapterIndex
    }

    var lastLoadedVerticalChapterIndex: Int {
        verticalTailSegments.last?.chapterIndex ?? verticalHeadSegment?.chapterIndex ?? currentChapterIndex
    }

    var hasMoreVerticalChaptersToAppend: Bool {
        lastLoadedVerticalChapterIndex + 1 < chapters.count
    }

    func cancelVerticalAppend() {
        verticalAppendTask?.cancel()
        verticalAppendTask = nil
        if case .loading = verticalNextLoadState {
            verticalNextLoadState = .idle
        }
    }

    func scheduleAppendNextVerticalChapter(forceRetry: Bool = false) {
        if case .loading = verticalNextLoadState { return }
        if !forceRetry, case .failed = verticalNextLoadState { return }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.appendNextVerticalChapterIfNeeded(forceRetry: forceRetry)
        }
        verticalAppendTask = task
    }

    /// Computes UTF-16 character offset for `paragraphIndex` directly from `paragraphs`,
    /// independent of head-only `pageSlices`.
    static func verticalUTF16Offset(
        forParagraphIndex paragraphIndex: Int,
        in paragraphs: [ReaderParagraphStyler.Paragraph]
    ) -> Int {
        guard paragraphIndex > 0, !paragraphs.isEmpty else { return 0 }
        let limit = min(paragraphIndex, paragraphs.count)
        var offset = 0
        for idx in 0..<limit {
            offset += paragraphs[idx].rawText.utf16.count + 1
        }
        return offset
    }

    /// Resolves the paragraph text covering `utf16Offset` within `paragraphs`.
    static func verticalParagraphText(
        atUTF16Offset utf16Offset: Int,
        in paragraphs: [ReaderParagraphStyler.Paragraph]
    ) -> String {
        guard !paragraphs.isEmpty else { return "" }
        guard utf16Offset > 0 else { return paragraphs[0].rawText }
        var cursor = 0
        for para in paragraphs {
            let nextCursor = cursor + para.rawText.utf16.count + 1
            if utf16Offset < nextCursor {
                return para.rawText
            }
            cursor = nextCursor
        }
        return paragraphs.last?.rawText ?? ""
    }

    /// Returns a cached `NSAttributedString` built with the exact same `TextPaginator` pipeline as head chapters
    /// so offsets saved from continuous vertical tail segments match `loadChapter(at:targetCharOffset:)` 1:1.
    func renderedAttributedText(for segment: VerticalScrollChapterSegment) -> NSAttributedString {
        if segment.chapterIndex == fullAttributedTextChapterIndex, fullAttributedText.length > 0 {
            return fullAttributedText
        }
        if let cached = activeTailAttributedCache,
           cached.chapterIndex == segment.chapterIndex,
           cached.renderToken == segment.renderToken {
            return cached.attributed
        }
        let cfg = settings.typographyConfig(forBookID: book.id, bookTitle: book.title)
        let built = TextPaginator.buildAttributedChapter(
            title: segment.title,
            content: segment.displayText,
            config: cfg,
            comments: segment.comments,
            showComments: settings.showInlineComments,
            bilingualMode: ChapterBilingualStore.shared.mode,
            bilingualTranslations: ChapterBilingualStore.shared.translations(for: book.id, chapterText: segment.displayText)
        )
        activeTailAttributedCache = (segment.chapterIndex, segment.renderToken, built)
        return built
    }

    /// Resolves the UTF-16 offset for `paragraphIndex` inside `segment`.
    /// When `allowBuildIfMissing` is `false` (mid-scroll hot path), avoids synchronously rebuilding
    /// full `NSAttributedString` layouts on `@MainActor`; bookmarks and persistence pass `true`
    /// so saved offsets match `loadChapter(at:targetCharOffset:)` 1:1.
    func renderedUTF16Offset(
        forParagraphIndex paragraphIndex: Int,
        in segment: VerticalScrollChapterSegment,
        allowBuildIfMissing: Bool = false
    ) -> Int {
        guard paragraphIndex > 0 else { return 0 }
        let cachedAttributed: NSAttributedString?
        if allowBuildIfMissing {
            cachedAttributed = renderedAttributedText(for: segment)
        } else if segment.chapterIndex == fullAttributedTextChapterIndex, fullAttributedText.length > 0 {
            cachedAttributed = fullAttributedText
        } else if let cached = activeTailAttributedCache,
                  cached.chapterIndex == segment.chapterIndex,
                  cached.renderToken == segment.renderToken {
            cachedAttributed = cached.attributed
        } else {
            cachedAttributed = nil
        }
        if let attributed = cachedAttributed,
           let exact = ChapterBodyText.renderedOffset(
               for: ChapterBodyPosition(paragraphIndex: paragraphIndex, localUTF16Offset: 0),
               in: attributed
           ) {
            return exact
        }
        return Self.verticalUTF16Offset(forParagraphIndex: paragraphIndex, in: segment.paragraphs)
    }

    /// Resolves the 0-based paragraph index for a `fullAttributedText` UTF-16 offset inside `segment`.
    func renderedParagraphIndex(
        forUTF16Offset utf16Offset: Int,
        in segment: VerticalScrollChapterSegment
    ) -> Int {
        guard !segment.paragraphs.isEmpty else { return 0 }
        guard utf16Offset > 0 else { return 0 }
        let attributed = renderedAttributedText(for: segment)
        if attributed.length > 0 {
            var cursor = min(max(0, utf16Offset), attributed.length - 1)
            while cursor < attributed.length {
                var effective = NSRange(location: cursor, length: 0)
                let attrs = attributed.attributes(at: cursor, effectiveRange: &effective)
                if let index = attrs[.novelParagraphIndex] as? Int,
                   segment.paragraphs.indices.contains(index) {
                    return index
                }
                cursor = max(NSMaxRange(effective), cursor + 1)
            }
            return segment.paragraphs.count - 1
        }
        return 0
    }

    /// Continuous 0...1 chapter progress fraction for vertical scroll mode across both head and tail chapters,
    /// eliminating stale page-index freezes when scrolling across chapter boundaries.
    var verticalChapterProgressFraction: Double? {
        guard settings.effectivePageTurnMode(for: book.id) == .vertical,
              let segment = activeVerticalSegment,
              !segment.paragraphs.isEmpty else {
            return nil
        }
        let paraIdx: Int
        if segment.paragraphs.indices.contains(currentVerticalParagraphIndex) {
            paraIdx = currentVerticalParagraphIndex
        } else {
            paraIdx = renderedParagraphIndex(forUTF16Offset: currentCharOffset, in: segment)
        }
        let clampedIdx = min(max(0, paraIdx), segment.paragraphs.count - 1)
        return Double(clampedIdx + 1) / Double(segment.paragraphs.count)
    }

    func syncVerticalSegmentNotesAndHighlights(
        chapterIndex: Int,
        localNotes: [LocalReaderNote],
        highlights: [Int: String],
        comments: ChapterCommentsBundle
    ) {
        if let head = verticalHeadSegment, head.chapterIndex == chapterIndex {
            verticalHeadSegment = VerticalScrollChapterSegment(
                chapterIndex: head.chapterIndex,
                chapterID: head.chapterID,
                title: head.title,
                rawText: head.rawText,
                displayText: head.displayText,
                paragraphs: head.paragraphs,
                baseComments: head.baseComments,
                comments: comments,
                localNotes: localNotes,
                highlights: highlights,
                renderToken: head.renderToken
            )
        }
        if let tailIdx = verticalTailSegments.firstIndex(where: { $0.chapterIndex == chapterIndex }) {
            let seg = verticalTailSegments[tailIdx]
            verticalTailSegments[tailIdx] = VerticalScrollChapterSegment(
                chapterIndex: seg.chapterIndex,
                chapterID: seg.chapterID,
                title: seg.title,
                rawText: seg.rawText,
                displayText: seg.displayText,
                paragraphs: seg.paragraphs,
                baseComments: seg.baseComments,
                comments: comments,
                localNotes: localNotes,
                highlights: highlights,
                renderToken: seg.renderToken
            )
        }
    }

    /// Ensures the head segment matches the current `verticalStyling.paragraphs` (e.g. when switching
    /// from horizontal paging into vertical continuous scroll mid-chapter).
    func syncVerticalHeadSegmentFromCurrentState() {
        guard chapters.indices.contains(currentChapterIndex) else { return }
        let chapter = chapters[currentChapterIndex]
        if let existing = verticalHeadSegment, existing.chapterIndex == currentChapterIndex {
            verticalHeadSegment = VerticalScrollChapterSegment(
                chapterIndex: existing.chapterIndex,
                chapterID: existing.chapterID,
                title: currentChapterTitle,
                rawText: rawChapterText,
                displayText: currentChapterText,
                paragraphs: verticalStyling.paragraphs,
                baseComments: baseChapterComments,
                comments: chapterComments,
                localNotes: currentChapterLocalNotes,
                highlights: paragraphHighlights,
                renderToken: renderToken
            )
        } else if verticalHeadSegment == nil {
            verticalHeadSegment = VerticalScrollChapterSegment(
                chapterIndex: currentChapterIndex,
                chapterID: chapter.id,
                title: currentChapterTitle,
                rawText: rawChapterText,
                displayText: currentChapterText,
                paragraphs: verticalStyling.paragraphs,
                baseComments: baseChapterComments,
                comments: chapterComments,
                localNotes: currentChapterLocalNotes,
                highlights: paragraphHighlights,
                renderToken: renderToken
            )
        }
    }

    /// Re-styles all mounted chapters in the vertical stream when typography, theme, or highlight rules change.
    func restyleVerticalStreamForTypographyChange() {
        let config = activeTypographyConfig
        let accent = settings.readerPalette.accent

        if let head = verticalHeadSegment {
            let headParagraphs: [ReaderParagraphStyler.Paragraph]
            if head.chapterIndex == currentChapterIndex {
                verticalStyling.update(text: head.displayText, config: config, accent: accent)
                headParagraphs = verticalStyling.paragraphs
            } else {
                let styler = ReaderParagraphStyler()
                styler.update(text: head.displayText, config: config, accent: accent)
                headParagraphs = styler.paragraphs
            }
            verticalHeadSegment = VerticalScrollChapterSegment(
                chapterIndex: head.chapterIndex,
                chapterID: head.chapterID,
                title: head.title,
                rawText: head.rawText,
                displayText: head.displayText,
                paragraphs: headParagraphs,
                baseComments: head.baseComments,
                comments: head.comments,
                localNotes: head.localNotes,
                highlights: head.highlights,
                renderToken: head.renderToken
            )
        }

        if !verticalTailSegments.isEmpty {
            verticalTailSegments = verticalTailSegments.map { seg in
                let styler = ReaderParagraphStyler()
                styler.update(text: seg.displayText, config: config, accent: accent)
                return VerticalScrollChapterSegment(
                    chapterIndex: seg.chapterIndex,
                    chapterID: seg.chapterID,
                    title: seg.title,
                    rawText: seg.rawText,
                    displayText: seg.displayText,
                    paragraphs: styler.paragraphs,
                    baseComments: seg.baseComments,
                    comments: seg.comments,
                    localNotes: seg.localNotes,
                    highlights: seg.highlights,
                    renderToken: seg.renderToken
                )
            }
        }
    }

    /// Quietly loads and appends the next chapter onto the end of the continuous vertical scroll stream
    /// without resetting `ScrollView` identity or interrupting the reader's scroll momentum.
    func appendNextVerticalChapterIfNeeded(forceRetry: Bool = false) async {
        let privacyEpoch = currentPrivacyGeneration()
        guard canContinue(privacyGeneration: privacyEpoch),
              settings.effectivePageTurnMode(for: book.id) == .vertical,
              !isChapterLoadInFlight else { return }

        if case .loading = verticalNextLoadState { return }
        if !forceRetry, case .failed = verticalNextLoadState { return }

        let nextIndex = lastLoadedVerticalChapterIndex + 1
        guard chapters.indices.contains(nextIndex) else {
            verticalNextLoadState = .idle
            return
        }
        guard !verticalTailSegments.contains(where: { $0.chapterIndex == nextIndex }),
              verticalHeadSegment?.chapterIndex != nextIndex else {
            return
        }

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.performAppendNextVerticalChapter(
                nextIndex: nextIndex,
                privacyEpoch: privacyEpoch
            )
        }
        verticalAppendTask = task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        if verticalAppendTask == task {
            verticalAppendTask = nil
        }
    }

    private func performAppendNextVerticalChapter(
        nextIndex: Int,
        privacyEpoch: UInt64
    ) async {
        guard canContinue(privacyGeneration: privacyEpoch),
              chapters.indices.contains(nextIndex),
              !verticalTailSegments.contains(where: { $0.chapterIndex == nextIndex }),
              verticalHeadSegment?.chapterIndex != nextIndex else {
            return
        }

        let chapter = chapters[nextIndex]
        let chapterID = chapter.id
        let chapterMeta = chapter.meta
        let sourceEpoch = sourceGeneration
        let directoryEpoch = directoryGeneration
        let resetTokenBefore = verticalStreamResetToken
        verticalNextLoadState = .loading

        do {
            try Task.checkCancellation()
            let config = activeTypographyConfig
            let accent = settings.readerPalette.accent
            let rules = activeReplaceRules()
            let rulesSig = Self.replaceRulesSignature(rules)
            let scriptMode = settings.chineseScriptMode(for: book.id)
            let bookTitle = book.title

            let title: String
            let cleaned: String
            let displayText: String
            let baseComments: ChapterCommentsBundle
            let mergedComments: ChapterCommentsBundle
            let localNotes: [LocalReaderNote]
            let highlights: [Int: String]

            if let cached = prepaginatedNeighbors[chapterID],
               cached.sourceGeneration == sourceEpoch,
               cached.directoryGeneration == directoryEpoch,
               cached.scriptMode == scriptMode,
               cached.rulesSignature == rulesSig {
                let localState = localNotesAndComments(chapterIndex: nextIndex, baseComments: cached.baseComments)
                title = cached.displayTitle
                cleaned = cached.cleanedText
                displayText = cached.displayText
                baseComments = cached.baseComments
                mergedComments = localState.comments
                localNotes = localState.notes
                highlights = localState.highlights
            } else {
                let structured: ParsedStructuredChapter
                if let chapterResolver {
                    structured = try await chapterResolver(chapter)
                } else {
                    structured = try await resolveStructuredContent(for: chapter)
                }
                guard canContinue(privacyGeneration: privacyEpoch),
                      resetTokenBefore == verticalStreamResetToken,
                      isCurrentChapterRequest(
                        chapterID: chapterID,
                        meta: chapterMeta,
                        sourceGeneration: sourceEpoch,
                        directoryGeneration: directoryEpoch
                      ) else {
                    verticalNextLoadState = .idle
                    return
                }
                let chapterTitle = chapter.title
                let rawPlainText = structured.plainText
                let rawComments = structured.comments
                let preparedTuple: (title: String, cleaned: String, displayText: String, strippedComments: ChapterCommentsBundle)
                if rawPlainText.count >= 2500 {
                    preparedTuple = await Task.detached(priority: .userInitiated) {
                        let stripped = TextPaginator.stripDuplicateLeadingTitle(
                            chapterTitle: chapterTitle,
                            content: rawPlainText,
                            comments: rawComments
                        )
                        let prepared = ChapterBodyText.prepare(
                            stripped.text,
                            rules: rules,
                            bookTitle: bookTitle,
                            scriptMode: scriptMode,
                            searchMatch: nil
                        )
                        return (
                            title: scriptMode.convert(chapterTitle),
                            cleaned: prepared.cleanedText,
                            displayText: prepared.displayText,
                            strippedComments: stripped.comments ?? .empty
                        )
                    }.value
                    guard canContinue(privacyGeneration: privacyEpoch),
                          resetTokenBefore == verticalStreamResetToken,
                          isCurrentChapterRequest(
                            chapterID: chapterID,
                            meta: chapterMeta,
                            sourceGeneration: sourceEpoch,
                            directoryGeneration: directoryEpoch
                          ) else {
                        verticalNextLoadState = .idle
                        return
                    }
                } else {
                    let stripped = TextPaginator.stripDuplicateLeadingTitle(
                        chapterTitle: chapterTitle,
                        content: rawPlainText,
                        comments: rawComments
                    )
                    let prepared = ChapterBodyText.prepare(
                        stripped.text,
                        rules: rules,
                        bookTitle: bookTitle,
                        scriptMode: scriptMode,
                        searchMatch: nil
                    )
                    preparedTuple = (
                        title: scriptMode.convert(chapterTitle),
                        cleaned: prepared.cleanedText,
                        displayText: prepared.displayText,
                        strippedComments: stripped.comments ?? .empty
                    )
                }
                let localState = localNotesAndComments(chapterIndex: nextIndex, baseComments: preparedTuple.strippedComments)
                title = preparedTuple.title
                cleaned = preparedTuple.cleaned
                displayText = preparedTuple.displayText
                baseComments = preparedTuple.strippedComments
                mergedComments = localState.comments
                localNotes = localState.notes
                highlights = localState.highlights
            }

            guard canContinue(privacyGeneration: privacyEpoch),
                  resetTokenBefore == verticalStreamResetToken,
                  !verticalTailSegments.contains(where: { $0.chapterIndex == nextIndex }) else {
                verticalNextLoadState = .idle
                return
            }

            let styler = ReaderParagraphStyler()
            styler.update(text: displayText, config: config, accent: accent)

            let segment = VerticalScrollChapterSegment(
                chapterIndex: nextIndex,
                chapterID: chapterID,
                title: title,
                rawText: cleaned,
                displayText: displayText,
                paragraphs: styler.paragraphs,
                baseComments: baseComments,
                comments: mergedComments,
                localNotes: localNotes,
                highlights: highlights,
                renderToken: UUID()
            )
            verticalTailSegments.append(segment)
            trimExcessVerticalTailSegmentsIfNeeded()
            verticalNextLoadState = .idle
            schedulePreloadAndAdjacentPages(around: nextIndex)
            scheduleRemoteChapterCommentPrefetch(
                forChapterIndex: nextIndex,
                commentsBundle: baseComments,
                cancellingPrevious: false
            )
        } catch {
            guard resetTokenBefore == verticalStreamResetToken else { return }
            if Task.isCancelled || error is CancellationError {
                verticalNextLoadState = .idle
            } else {
                verticalNextLoadState = .failed(error.localizedDescription)
            }
        }
    }

    /// Shifts the mounted vertical stream contiguously when `verticalTailSegments` exceeds `maxVerticalTailSegments`,
    /// promoting the last removed prefix segment to `verticalHeadSegment` so `[ch1] + [ch2, ch3..ch8]` trims
    /// contiguously to `[ch2] + [ch3..ch8]` instead of dropping `ch2` between `ch1` and `ch3`.
    func trimExcessVerticalTailSegmentsIfNeeded() {
        guard verticalTailSegments.count > Self.maxVerticalTailSegments else { return }
        let excess = verticalTailSegments.count - Self.maxVerticalTailSegments
        var droppedChapterIndices: [Int] = []
        if let oldHead = verticalHeadSegment {
            droppedChapterIndices.append(oldHead.chapterIndex)
        }
        if excess > 1 {
            droppedChapterIndices.append(contentsOf: verticalTailSegments.prefix(excess - 1).map(\.chapterIndex))
        }
        let promotedHead = verticalTailSegments[excess - 1]
        verticalHeadSegment = promotedHead
        verticalTailSegments.removeFirst(excess)

        for droppedIdx in droppedChapterIndices {
            visibleAIParagraphsByChapter.removeValue(forKey: droppedIdx)
            lastVerticalPositionByChapter.removeValue(forKey: droppedIdx)
            if activeTailAttributedCache?.chapterIndex == droppedIdx {
                activeTailAttributedCache = nil
            }
        }
    }

    /// Synchronizes active chapter metadata and reading progress as the user scrolls naturally
    /// across chapter boundaries in continuous vertical scroll mode, without resetting the ScrollView.
    func activateScrolledVerticalChapter(to chapterIndex: Int, initialParagraphIndex: Int? = nil) {
        guard settings.effectivePageTurnMode(for: book.id) == .vertical,
              !isPrivacyLocked,
              chapters.indices.contains(chapterIndex),
              chapterIndex != currentChapterIndex else { return }

        guard let segment = verticalStreamChapters.first(where: { $0.chapterIndex == chapterIndex }) else {
            return
        }

        // Preserve outgoing chapter's spoiler-safe read paragraphs and last reading offset so minor
        // oscillations across a chapter boundary never erase read context or reset chapter N to offset 0.
        visibleAIParagraphsByChapter[currentChapterIndex] = visibleAIParagraphs
        lastVerticalPositionByChapter[currentChapterIndex] = (
            paragraphIndex: currentVerticalParagraphIndex,
            charOffset: currentCharOffset
        )

        let resolvedParagraphIndex: Int
        let resolvedCharOffset: Int
        if let initialParagraphIndex {
            let clamped = segment.paragraphs.isEmpty
                ? 0
                : min(max(0, initialParagraphIndex), segment.paragraphs.count - 1)
            resolvedParagraphIndex = clamped
            resolvedCharOffset = renderedUTF16Offset(forParagraphIndex: clamped, in: segment)
        } else if let saved = lastVerticalPositionByChapter[chapterIndex] {
            resolvedParagraphIndex = saved.paragraphIndex
            resolvedCharOffset = saved.charOffset
        } else {
            resolvedParagraphIndex = 0
            resolvedCharOffset = 0
        }

        currentChapterIndex = chapterIndex
        renderedChapterIndex = chapterIndex
        currentChapterTitle = segment.title
        rawChapterTitle = chapters[chapterIndex].title
        rawChapterText = segment.rawText
        currentChapterText = segment.displayText
        baseChapterComments = segment.baseComments
        chapterComments = segment.comments
        currentChapterLocalNotes = segment.localNotes
        paragraphHighlights = segment.highlights
        renderToken = segment.renderToken
        visibleAIParagraphs = visibleAIParagraphsByChapter[chapterIndex] ?? [:]
        currentVerticalParagraphIndex = resolvedParagraphIndex
        currentCharOffset = resolvedCharOffset
        lastVerticalPositionByChapter[chapterIndex] = (resolvedParagraphIndex, resolvedCharOffset)
        activeTailAttributedCache = nil
        // Immediately discard any throttled pending save belonging to the previous chapter so neither
        // the 1.2s debounce timer nor exiting the reader can overwrite this newly entered chapter,
        // and persist the cross-chapter boundary immediately (deferIntraChapterPersistence only defers
        // intra-chapter scroll ticks, never cross-chapter transitions).
        progressSaveTask?.cancel()
        progressSaveTask = nil
        hasPendingProgressSave = false
        pendingProgressSnapshot = nil
        let shouldTouchTimestamp = Date().timeIntervalSince(book.lastReadAt) >= 30
        saveProgress(updateLastReadAt: shouldTouchTimestamp, finishedChapter: false)
    }

    func chapterCommentAnchor(for segment: VerticalScrollChapterSegment) -> CommentAnchor {
        if let existing = segment.comments.chapterAnchor {
            return existing
        }
        let localCount = segment.localNotes.filter { $0.paragraphIndex == -1 }.count
        return CommentAnchor(
            id: "local-chapter-\(segment.chapterIndex)",
            paragraphIndex: -1,
            kind: .chapter,
            count: localCount,
            previewText: "",
            remoteURL: nil,
            title: segment.title,
            nativeComments: []
        )
    }
}
