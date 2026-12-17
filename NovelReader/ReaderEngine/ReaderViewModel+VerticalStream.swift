import Foundation
import SwiftUI

extension ReaderViewModel {

    /// Ordered list of chapters currently mounted in the seamless vertical scroll stream.
    var verticalStreamChapters: [VerticalScrollChapterSegment] {
        var result: [VerticalScrollChapterSegment] = []
        if let head = verticalHeadSegment {
            result.append(head)
        }
        result.append(contentsOf: verticalTailSegments)
        return result
    }

    var lastLoadedVerticalChapterIndex: Int {
        verticalTailSegments.last?.chapterIndex ?? verticalHeadSegment?.chapterIndex ?? currentChapterIndex
    }

    var hasMoreVerticalChaptersToAppend: Bool {
        lastLoadedVerticalChapterIndex + 1 < chapters.count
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

        let chapter = chapters[nextIndex]
        let chapterID = chapter.id
        let chapterMeta = chapter.meta
        let sourceEpoch = sourceGeneration
        let directoryEpoch = directoryGeneration
        let resetTokenBefore = verticalStreamResetToken
        verticalNextLoadState = .loading

        do {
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
            verticalNextLoadState = .idle
            schedulePreloadAndAdjacentPages(around: nextIndex)
        } catch {
            guard resetTokenBefore == verticalStreamResetToken else { return }
            if Task.isCancelled || error is CancellationError {
                verticalNextLoadState = .idle
            } else {
                verticalNextLoadState = .failed(error.localizedDescription)
            }
        }
    }

    /// Synchronizes active chapter metadata and reading progress as the user scrolls naturally
    /// across chapter boundaries in continuous vertical scroll mode, without resetting the ScrollView.
    func activateScrolledVerticalChapter(to chapterIndex: Int) {
        guard settings.effectivePageTurnMode(for: book.id) == .vertical,
              !isPrivacyLocked,
              chapters.indices.contains(chapterIndex),
              chapterIndex != currentChapterIndex else { return }

        guard let segment = verticalStreamChapters.first(where: { $0.chapterIndex == chapterIndex }) else {
            return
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
        currentCharOffset = 0
        let ordered = chapters.count == book.chapters.count ? chapters : nil
        book.updateUnreadProgress(position: chapterIndex, finishedChapter: false, orderedChapters: ordered)
        book.currentChapterIndex = chapterIndex
        book.currentCharOffset = 0
        if Date().timeIntervalSince(book.lastReadAt) >= 30 {
            book.lastReadAt = .now
        }
        try? modelContext.save()
    }

    func chapterCommentAnchor(for segment: VerticalScrollChapterSegment) -> CommentAnchor {
        if let existing = segment.comments.chapterAnchor {
            return existing
        }
        let localCount = segment.localNotes.filter { $0.paragraphIndex == -1 }.count
        return CommentAnchor(
            id: "chapter-\(segment.chapterIndex)",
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
