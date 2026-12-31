import Foundation
import SwiftData
import UIKit

private struct RepaginatedResultBox: @unchecked Sendable {
    let attr: NSAttributedString
    let slices: [PageSlice]
}

extension ReaderViewModel {
    func updateViewportSize(_ size: CGSize) {
        guard size.width.isFinite, size.height.isFinite, size.width > 40, size.height > 80 else { return }
        let changedViewport = abs(size.width - viewportSize.width) > 0.5 || abs(size.height - viewportSize.height) > 0.5
        let staleLayout = renderedChapterIndex != nil
            && (abs(size.width - lastPaginatedViewportSize.width) > 0.5 || abs(size.height - lastPaginatedViewportSize.height) > 0.5)
        if changedViewport || staleLayout {
            viewportSize = size
            guard renderedChapterIndex != nil else { return }
            if currentChapterText.count >= 1200 {
                scheduleBackgroundRepagination(debounceMilliseconds: 0)
            } else {
                typographyTask?.cancel()
                repaginate(preservingOffset: true)
            }
        }
    }

    /// Safety net called when `ReaderPageContentViewController` observes CoreText dropping trailing
    /// characters on the live canvas. Re-syncs `viewportSize` and repaginates at most once per render token.
    func handleRenderedPageOverflow(availableSize: CGSize) {
        guard availableSize.width.isFinite, availableSize.height.isFinite,
              availableSize.width > 40, availableSize.height > 80,
              renderedChapterIndex != nil,
              lastOverflowRepaginationToken != renderToken else { return }
        lastOverflowRepaginationToken = renderToken
        let sizeDiffers = abs(availableSize.width - lastPaginatedViewportSize.width) > 0.5
            || abs(availableSize.height - lastPaginatedViewportSize.height) > 0.5
            || abs(availableSize.width - viewportSize.width) > 0.5
            || abs(availableSize.height - viewportSize.height) > 0.5
        guard sizeDiffers else { return }
        viewportSize = availableSize
        typographyTask?.cancel()
        repaginate(preservingOffset: true)
        lastOverflowRepaginationToken = renderToken
    }

    func applyTypographyChange() {
        guard canContinue(privacyGeneration: currentPrivacyGeneration()) else { return }
        // Debounce continuous slider changes and offload heavy CoreText pagination off MainActor.
        let scriptMode = settings.chineseScriptMode(for: book.id)
        if !rawChapterTitle.isEmpty {
            currentChapterTitle = scriptMode.convert(rawChapterTitle)
        }
        if !rawChapterText.isEmpty {
            currentChapterText = scriptMode.convert(rawChapterText)
        }
        prepaginatedNeighbors.removeAll()
        previousChapterLastPage = nil
        nextChapterFirstPage = nil
        activeTailAttributedCache = nil
        scheduleBackgroundRepagination(debounceMilliseconds: 90)
        scheduleRemoteChapterCommentPrefetch(forChapterIndex: currentChapterIndex, commentsBundle: baseChapterComments)
    }

    private func scheduleBackgroundRepagination(debounceMilliseconds: Int) {
        typographyTask?.cancel()
        let generation = chapterLoadGeneration
        let privacyEpoch = currentPrivacyGeneration()
        typographyTask = Task { [weak self] in
            if debounceMilliseconds > 0 {
                try? await Task.sleep(for: .milliseconds(debounceMilliseconds))
            }
            guard !Task.isCancelled else { return }
            guard let self,
                  generation == self.chapterLoadGeneration,
                  self.canContinue(privacyGeneration: privacyEpoch),
                  self.renderedChapterIndex != nil else { return }

            let title = self.currentChapterTitle
            let content = self.currentChapterText
            let config = self.settings.typographyConfig(forBookID: self.book.id, bookTitle: self.book.title)
            let comments = self.chapterComments
            let showComments = self.settings.showInlineComments
            let bilingualMode = ChapterBilingualStore.shared.mode
            let bilingualTranslations = ChapterBilingualStore.shared.translations(for: self.book.id, chapterText: content)
            let effectiveSize = self.viewportSize.width > 40 ? self.viewportSize : CGSize(width: 390, height: 740)

            if content.count >= 600 {
                self.prepaginatedNeighbors.removeAll()
                self.previousChapterLastPage = nil
                self.nextChapterFirstPage = nil
                let computed: RepaginatedResultBox = await Task.detached(priority: .userInitiated) {
                    let attr = TextPaginator.buildAttributedChapter(
                        title: title,
                        content: content,
                        config: config,
                        comments: comments,
                        showComments: showComments,
                        bilingualMode: bilingualMode,
                        bilingualTranslations: bilingualTranslations
                    )
                    let slices = TextPaginator.paginate(attributedText: attr, pageSize: effectiveSize, config: config)
                    return RepaginatedResultBox(attr: attr, slices: slices)
                }.value
                guard !Task.isCancelled,
                      generation == self.chapterLoadGeneration,
                      self.canContinue(privacyGeneration: privacyEpoch) else { return }
                let latestConfig = self.settings.typographyConfig(forBookID: self.book.id, bookTitle: self.book.title)
                let latestSize = self.viewportSize.width > 40 ? self.viewportSize : CGSize(width: 390, height: 740)
                if latestConfig != config
                    || abs(latestSize.width - effectiveSize.width) > 0.5
                    || abs(latestSize.height - effectiveSize.height) > 0.5 {
                    self.scheduleBackgroundRepagination(debounceMilliseconds: 0)
                    return
                }
                self.commitRepaginatedResult(
                    attr: computed.attr,
                    slices: computed.slices,
                    config: config,
                    effectiveSize: effectiveSize,
                    preservingOffset: true
                )
            } else {
                self.repaginate(preservingOffset: true)
            }
        }
    }

    func repaginate(preservingOffset: Bool, refreshNeighbors: Bool = true) {
        // Initial layout can arrive before chapter loading. Keep the persisted anchor until real text is ready.
        guard canContinue(privacyGeneration: currentPrivacyGeneration()), renderedChapterIndex != nil else { return }
        typographyTask?.cancel()
        prepaginatedNeighbors.removeAll()
        previousChapterLastPage = nil
        nextChapterFirstPage = nil
        let config = settings.typographyConfig(forBookID: book.id, bookTitle: book.title)
        let bilingualMode = ChapterBilingualStore.shared.mode
        let bilingualTranslations = ChapterBilingualStore.shared.translations(for: book.id, chapterText: currentChapterText)
        let attr = TextPaginator.buildAttributedChapter(
            title: currentChapterTitle,
            content: currentChapterText,
            config: config,
            comments: chapterComments,
            showComments: settings.showInlineComments,
            bilingualMode: bilingualMode,
            bilingualTranslations: bilingualTranslations
        )
        let effectiveSize = viewportSize.width > 40 ? viewportSize : CGSize(width: 390, height: 740)
        let slices = TextPaginator.paginate(attributedText: attr, pageSize: effectiveSize, config: config)
        commitRepaginatedResult(
            attr: attr,
            slices: slices,
            config: config,
            effectiveSize: effectiveSize,
            preservingOffset: preservingOffset,
            refreshNeighbors: refreshNeighbors
        )
    }

    private func commitRepaginatedResult(
        attr: NSAttributedString,
        slices: [PageSlice],
        config: ReaderTypographyConfig,
        effectiveSize: CGSize,
        preservingOffset: Bool,
        refreshNeighbors: Bool = true
    ) {
        lastPaginatedViewportSize = effectiveSize
        guard !slices.isEmpty else {
            if errorMessage == nil || hasPaginationError {
                errorMessage = Self.paginationErrorMessage
                hasPaginationError = true
            }
            return
        }
        if hasPaginationError, errorMessage == Self.paginationErrorMessage {
            errorMessage = nil
            hasPaginationError = false
        }
        activeTypographyConfig = config
        fullAttributedText = attr
        fullAttributedTextChapterIndex = currentChapterIndex
        if settings.effectivePageTurnMode(for: book.id) == .vertical {
            let bilingualMode = ChapterBilingualStore.shared.mode
            let bilingualTranslations = ChapterBilingualStore.shared.translations(for: book.id, chapterText: currentChapterText)
            verticalStyling.update(
                text: currentChapterText,
                config: config,
                accent: settings.readerPalette.accent,
                bilingualMode: bilingualMode,
                bilingualTranslations: bilingualTranslations
            )
            syncVerticalHeadSegmentFromCurrentState()
            restyleVerticalStreamForTypographyChange()
        }
        pageSlices = slices

        let anchorOffset = preservingOffset ? pendingVerticalScrollAnchor?.charOffset ?? currentCharOffset : 0
        if preservingOffset {
            currentPageIndex = TextPaginator.pageIndex(forCharOffset: anchorOffset, in: pageSlices)
        } else {
            currentPageIndex = 0
        }

        if pageSlices.indices.contains(currentPageIndex) {
            currentCharOffset = pageSlices[currentPageIndex].range.location
        }
        ReadingPaceEstimator.shared.resetPageAnchor(charOffset: currentCharOffset)
        renderToken = UUID()
        publishScrollAnchor(charOffset: anchorOffset)
        if refreshNeighbors, chapters.indices.contains(currentChapterIndex) {
            schedulePreloadAndAdjacentPages(around: currentChapterIndex)
        }
        AppDiagnosticLog.shared.debug(
            .reader,
            "重排完成 mode=\(settings.effectivePageTurnMode(for: book.id).rawValue) size=\(Int(effectiveSize.width))x\(Int(effectiveSize.height)) pages=\(slices.count) page=\(currentPageIndex)"
        )
    }

    func ensureVerticalStylingCurrent() {
        guard !currentChapterText.isEmpty else { return }
        verticalStyling.update(text: currentChapterText, config: activeTypographyConfig, accent: settings.readerPalette.accent)
        syncVerticalHeadSegmentFromCurrentState()
    }

    func beginApplyingVerticalScrollAnchor(_ anchor: ScrollAnchor) -> Bool {
        guard pendingVerticalScrollAnchor == anchor, applyingVerticalScrollAnchor != anchor else { return false }
        applyingVerticalScrollAnchor = anchor
        return true
    }

    func didApplyVerticalScrollAnchor(_ anchor: ScrollAnchor) {
        if pendingVerticalScrollAnchor == anchor { pendingVerticalScrollAnchor = nil }
        if applyingVerticalScrollAnchor == anchor { applyingVerticalScrollAnchor = nil }
    }

    func prepareVerticalScrollAnchor() -> ScrollAnchor? {
        guard renderedChapterIndex != nil, canContinue(privacyGeneration: currentPrivacyGeneration()) else { return nil }
        if let pendingVerticalScrollAnchor { return pendingVerticalScrollAnchor }
        publishScrollAnchor(startsNewViewport: true)
        return scrollAnchor
    }

    private func sliceContainsParagraph(_ sliceIndex: Int, paragraphIndex: Int) -> Bool {
        guard pageSlices.indices.contains(sliceIndex), paragraphIndex >= 0 else { return false }
        let fullLen = fullAttributedText.length
        let clamped = NSIntersectionRange(pageSlices[sliceIndex].range, NSRange(location: 0, length: fullLen))
        guard clamped.length > 0 else { return false }
        var matched = false
        fullAttributedText.enumerateAttribute(.novelParagraphIndex, in: clamped) { value, _, stop in
            if (value as? Int) == paragraphIndex {
                matched = true
                stop.pointee = true
            }
        }
        return matched
    }

    /// Computes the `TTSPlayer` chunk index corresponding to the first visible paragraph of the
    /// currently displayed page (or current vertical scroll position) so tapping "朗读" starts
    /// from what the user is reading right now instead of restarting from the chapter title.
    func currentPageFirstTTSParagraphIndex() -> Int {
        let titleOffset = currentChapterTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0 : 1
        if settings.effectivePageTurnMode(for: book.id) == .vertical {
            guard currentVerticalParagraphIndex > 0 || currentCharOffset > 0 else { return 0 }
            let paraIdx: Int
            if let segment = activeVerticalSegment, !segment.paragraphs.isEmpty {
                paraIdx = min(max(0, currentVerticalParagraphIndex), segment.paragraphs.count - 1)
            } else {
                paraIdx = max(0, currentVerticalParagraphIndex)
            }
            return paraIdx + titleOffset
        }

        guard currentPageIndex > 0,
              pageSlices.indices.contains(currentPageIndex),
              fullAttributedText.length > 0 else {
            return 0
        }
        let rawSliceRange = pageSlices[currentPageIndex].range
        let clampedRange = NSIntersectionRange(rawSliceRange, NSRange(location: 0, length: fullAttributedText.length))
        var firstBodyIndex: Int?
        if clampedRange.length > 0 {
            fullAttributedText.enumerateAttributes(in: clampedRange) { attrs, _, stop in
                guard attrs[.novelChapterTitleLine] == nil,
                      attrs[.novelChapterKickerLine] == nil,
                      attrs[.novelCommentAnchorID] == nil,
                      attrs[.novelCommentBubbleKind] == nil,
                      let paraIdx = attrs[.novelParagraphIndex] as? Int else { return }
                firstBodyIndex = paraIdx
                stop.pointee = true
            }
        }
        if let firstBodyIndex {
            return firstBodyIndex + titleOffset
        }
        var cursor = min(max(0, rawSliceRange.location), fullAttributedText.length - 1)
        while cursor > 0 {
            let attrs = fullAttributedText.attributes(at: cursor, effectiveRange: nil)
            if attrs[.novelCommentAnchorID] == nil,
               attrs[.novelCommentBubbleKind] == nil,
               let paraIdx = attrs[.novelParagraphIndex] as? Int {
                return paraIdx + titleOffset
            }
            cursor -= 1
        }
        return 0
    }

    /// Returns whether TTS advancing to a new paragraph should automatically turn the reader page.
    /// Returns `false` once the user has manually paged away from the spoken page so free browsing
    /// is never interrupted by jumping back to the spoken page.
    static func shouldAutoFollowTTSPage(
        currentPageIndex: Int,
        previousSpokenPageIndex: Int?,
        nextSpokenPageIndex: Int,
        isAutoFollowEnabled: Bool
    ) -> Bool {
        guard isAutoFollowEnabled else { return false }
        if currentPageIndex == nextSpokenPageIndex {
            return false
        }
        if let previousSpokenPageIndex, currentPageIndex != previousSpokenPageIndex {
            return false
        }
        return true
    }

    func updateVerticalReadingPosition(paragraphIndex: Int, renderToken: UUID) {
        guard canContinue(privacyGeneration: currentPrivacyGeneration()),
              pendingVerticalScrollAnchor == nil else { return }
        let activeSegment = activeVerticalSegment
        let expectedToken = activeSegment?.renderToken ?? self.renderToken
        guard renderToken == expectedToken || renderToken == self.renderToken else { return }

        if isInVerticalTailSegment {
            guard let segment = activeSegment else { return }
            currentVerticalParagraphIndex = paragraphIndex
            let newOffset = renderedUTF16Offset(forParagraphIndex: paragraphIndex, in: segment)
            lastVerticalPositionByChapter[currentChapterIndex] = (paragraphIndex, newOffset)
            guard newOffset != currentCharOffset else { return }
            currentCharOffset = newOffset
            ReadingPaceEstimator.shared.recordPageAdvance(toCharOffset: currentCharOffset)
            if deferIntraChapterPersistence {
                scheduleDebouncedProgressSave()
            } else {
                let shouldTouchTimestamp = Date().timeIntervalSince(book.lastReadAt) >= 30
                saveProgress(updateLastReadAt: shouldTouchTimestamp)
            }
            return
        }

        currentVerticalParagraphIndex = paragraphIndex
        if let segment = activeSegment {
            let newOffset = renderedUTF16Offset(forParagraphIndex: paragraphIndex, in: segment)
            lastVerticalPositionByChapter[currentChapterIndex] = (paragraphIndex, newOffset)
            if let page = pageIndex(containingParagraph: paragraphIndex), page != currentPageIndex {
                currentPageIndex = page
            }
            guard newOffset != currentCharOffset else { return }
            currentCharOffset = newOffset
            ReadingPaceEstimator.shared.recordPageAdvance(toCharOffset: currentCharOffset)
            if deferIntraChapterPersistence {
                scheduleDebouncedProgressSave()
            } else {
                let shouldTouchTimestamp = Date().timeIntervalSince(book.lastReadAt) >= 30
                saveProgress(updateLastReadAt: shouldTouchTimestamp)
            }
        } else if !sliceContainsParagraph(currentPageIndex, paragraphIndex: paragraphIndex),
                  let page = pageIndex(containingParagraph: paragraphIndex), page != currentPageIndex {
            handlePageChanged(to: page)
        }
    }

    func handlePageChanged(to pageIndex: Int) {
        guard canContinue(privacyGeneration: currentPrivacyGeneration()), pageSlices.indices.contains(pageIndex) else { return }
        currentPageIndex = pageIndex
        currentCharOffset = pageSlices[pageIndex].range.location
        ReadingPaceEstimator.shared.recordPageAdvance(toCharOffset: currentCharOffset)
        if deferIntraChapterPersistence {
            scheduleDebouncedProgressSave()
        } else {
            let shouldTouchTimestamp = Date().timeIntervalSince(book.lastReadAt) >= 30
            saveProgress(updateLastReadAt: shouldTouchTimestamp)
        }
    }

    var chapterRemainingETAText: String {
        if isInVerticalTailSegment {
            let totalLen = currentChapterText.utf16.count
            guard totalLen > 0 else { return "" }
            let remaining = max(0, totalLen - min(currentCharOffset, totalLen))
            return ReadingPaceEstimator.shared.estimatedRemainingText(remainingCharacters: remaining)
        }
        let totalLen = fullAttributedText.length
        guard totalLen > 0 else { return "" }
        let remaining: Int
        if pageSlices.indices.contains(currentPageIndex) {
            remaining = max(0, totalLen - pageSlices[currentPageIndex].range.location)
        } else {
            remaining = max(0, totalLen - currentCharOffset)
        }
        return ReadingPaceEstimator.shared.estimatedRemainingText(remainingCharacters: remaining)
    }

    func scheduleDebouncedProgressSave() {
        guard renderedChapterIndex == currentChapterIndex, !isChapterLoadInFlight, !isLoading,
              errorMessage == nil, !hasPaginationError, chapters.indices.contains(currentChapterIndex) else { return }
        let chapter = chapters[currentChapterIndex]
        pendingProgressSnapshot = ProgressSnapshot(chapterID: chapter.id, meta: chapter.meta,
            charOffset: currentCharOffset,
            finishedChapter: settings.effectivePageTurnMode(for: book.id) != .vertical && currentPageIndex == pageSlices.count - 1)
        hasPendingProgressSave = true
        progressSaveTask?.cancel()
        let generation = currentPrivacyGeneration()
        progressSaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard let self, !Task.isCancelled, self.canContinue(privacyGeneration: generation) else { return }
            self.flushProgressSave(updateLastReadAt: Date().timeIntervalSince(self.book.lastReadAt) >= 30)
        }
    }

    func flushProgressSave(updateLastReadAt: Bool = true) {
        progressSaveTask?.cancel()
        progressSaveTask = nil
        guard hasPendingProgressSave, let snapshot = pendingProgressSnapshot else { return }
        // Reject stale snapshots captured before the reader moved to another chapter.
        if chapters.indices.contains(currentChapterIndex),
           chapters[currentChapterIndex].id != snapshot.chapterID {
            hasPendingProgressSave = false
            pendingProgressSnapshot = nil
            return
        }
        let position: Int
        let ordered: [Chapter]
        if chapters.count == book.chapters.count,
           chapters.indices.contains(currentChapterIndex),
           chapters[currentChapterIndex].id == snapshot.chapterID,
           chapters[currentChapterIndex].meta == snapshot.meta {
            position = currentChapterIndex
            ordered = chapters
        } else {
            let sorted = book.sortedChapters
            guard let resolved = sorted.firstIndex(where: { $0.id == snapshot.chapterID && $0.meta == snapshot.meta }) else { return }
            position = resolved
            ordered = sorted
        }
        var resolvedCharOffset = snapshot.charOffset
        if settings.effectivePageTurnMode(for: book.id) == .vertical,
           isInVerticalTailSegment,
           let segment = activeVerticalSegment,
           segment.chapterIndex == position {
            resolvedCharOffset = renderedUTF16Offset(
                forParagraphIndex: currentVerticalParagraphIndex,
                in: segment,
                allowBuildIfMissing: true
            )
            currentCharOffset = resolvedCharOffset
        }
        persistLocalProgress(position: position, charOffset: resolvedCharOffset,
                             finishedChapter: snapshot.finishedChapter, updateLastReadAt: updateLastReadAt,
                             orderedChapters: ordered)
    }

    var aiReadContextText: String {
        guard renderedChapterIndex == currentChapterIndex, !isLoading else { return "" }
        if settings.effectivePageTurnMode(for: book.id) == .vertical {
            let paragraphs = cleanedParagraphs
            return visibleAIParagraphs.keys.sorted().compactMap { index in
                guard paragraphs.indices.contains(index),
                      visibleAIParagraphs[index] == paragraphs[index] else { return nil }
                return paragraphs[index]
            }.joined(separator: "\n")
        }
        guard pageSlices.indices.contains(currentPageIndex) else { return "" }
        return AIReadingContext.readText(from: fullAttributedText, throughUTF16Offset: NSMaxRange(pageSlices[currentPageIndex].range))
    }

    func markVerticalChapterEndVisible(renderToken: UUID) {
        guard settings.effectivePageTurnMode(for: book.id) == .vertical, self.renderToken == renderToken,
              renderedChapterIndex == currentChapterIndex else { return }
        let shouldTouchTimestamp = Date().timeIntervalSince(book.lastReadAt) >= 30
        saveProgress(updateLastReadAt: shouldTouchTimestamp, finishedChapter: true)
        if !hasNextChapter {
            notifyReachedBookEnd()
        }
    }

    func markAIParagraphVisible(_ index: Int, text: String, chapterIndex: Int? = nil) {
        let targetChapter = chapterIndex ?? currentChapterIndex
        if targetChapter != currentChapterIndex {
            guard let segment = verticalStreamChapters.first(where: { $0.chapterIndex == targetChapter }),
                  segment.paragraphs.indices.contains(index),
                  segment.paragraphs[index].rawText == text else { return }
            visibleAIParagraphsByChapter[targetChapter, default: [:]][index] = text
            return
        }
        if visibleAIParagraphs[index] == text { return }
        let paragraphs = cleanedParagraphs
        guard renderedChapterIndex == currentChapterIndex, paragraphs.indices.contains(index),
              paragraphs[index] == text else { return }
        visibleAIParagraphs[index] = text
        visibleAIParagraphsByChapter[targetChapter, default: [:]][index] = text
    }

    func turnPageForward() async {
        if currentPageIndex + 1 < pageSlices.count {
            handlePageChanged(to: currentPageIndex + 1)
            if settings.effectivePageTurnMode(for: book.id) == .vertical {
                publishScrollAnchor()
            }
        } else if hasNextChapter {
            await goToNextChapter()
        } else {
            notifyReachedBookEnd()
        }
    }

    func turnPageBackward() async {
        if currentPageIndex > 0 {
            handlePageChanged(to: currentPageIndex - 1)
            if settings.effectivePageTurnMode(for: book.id) == .vertical {
                publishScrollAnchor()
            }
        } else {
            await goToPreviousChapter(jumpToLastPage: true)
        }
    }

    func goToNextChapter() async {
        guard currentChapterIndex + 1 < chapters.count else { return }
        await loadChapter(at: currentChapterIndex + 1, targetCharOffset: 0, jumpToLastPage: false)
    }

    func goToPreviousChapter(jumpToLastPage: Bool = true) async {
        guard currentChapterIndex > 0 else { return }
        await loadChapter(at: currentChapterIndex - 1, targetCharOffset: 0, jumpToLastPage: jumpToLastPage)
    }

    func toggleBookmark() {
        var bookmarkOffset = currentCharOffset
        var verticalExcerpt: String? = nil
        if settings.effectivePageTurnMode(for: book.id) == .vertical,
           let segment = activeVerticalSegment,
           !segment.paragraphs.isEmpty {
            let paraIdx: Int
            if segment.paragraphs.indices.contains(currentVerticalParagraphIndex) {
                paraIdx = currentVerticalParagraphIndex
                bookmarkOffset = renderedUTF16Offset(
                    forParagraphIndex: paraIdx,
                    in: segment,
                    allowBuildIfMissing: true
                )
                currentCharOffset = bookmarkOffset
            } else {
                paraIdx = renderedParagraphIndex(forUTF16Offset: bookmarkOffset, in: segment)
            }
            let activePara = segment.paragraphs[min(max(0, paraIdx), segment.paragraphs.count - 1)].rawText
            verticalExcerpt = String(activePara.prefix(60)).replacingOccurrences(of: "\n", with: " ")
        }

        if let existing = book.bookmarks.first(where: {
            ($0.positionKind == .textUTF16 || ($0.positionKind == nil && book.sourceType != .localTXT)) && $0.chapterIndex == currentChapterIndex && abs($0.charOffset - bookmarkOffset) < 120
        }) {
            modelContext.delete(existing)
        } else {
            let excerpt: String
            if let verticalExcerpt {
                excerpt = verticalExcerpt
            } else if pageSlices.indices.contains(currentPageIndex), !pageSlices[currentPageIndex].plainTextPreview.isEmpty {
                excerpt = pageSlices[currentPageIndex].plainTextPreview
            } else {
                excerpt = String(currentChapterText.prefix(60)).replacingOccurrences(of: "\n", with: " ")
            }
            let bookmark = Bookmark(
                chapterIndex: currentChapterIndex,
                chapterTitle: currentChapterTitle,
                charOffset: bookmarkOffset,
                excerpt: excerpt,
                book: book,
                positionKind: .textUTF16
            )
            modelContext.insert(bookmark)
        }
        try? modelContext.save()
    }

    func deleteBookmark(_ bookmark: Bookmark) {
        modelContext.delete(bookmark)
        try? modelContext.save()
    }

    func jumpToBookmark(_ bookmark: Bookmark, chapterIndex: Int? = nil) async {
        let index = chapterIndex ?? bookmark.chapterIndex
        if bookmark.positionKind == .audioSeconds || (book.sourceType == .localTXT && bookmark.positionKind == nil) {
            errorMessage = "请先在修复目录中确认这条旧标记的正文位置或朗读段落。"
            return
        }
        if bookmark.positionKind == .ttsParagraph {
            let privacyGeneration = currentPrivacyGeneration()
            guard let generation = await loadChapter(at: index, targetCharOffset: 0),
                  generation == chapterLoadGeneration, currentChapterIndex == index,
                  canContinue(privacyGeneration: privacyGeneration) else { return }
            let paragraph = bookmark.charOffset - (currentChapterTitle.isEmpty ? 0 : 1)
            jumpToParagraph(paragraph)
            return
        }
        await loadChapter(at: index, targetCharOffset: bookmark.charOffset, jumpToLastPage: false)
    }

    func saveProgress(updateLastReadAt: Bool = true, finishedChapter: Bool? = nil) {
        guard canContinue(privacyGeneration: currentPrivacyGeneration()), !isChapterLoadInFlight, errorMessage == nil else { return }
        progressSaveTask?.cancel()
        progressSaveTask = nil
        if settings.effectivePageTurnMode(for: book.id) == .vertical,
           isInVerticalTailSegment,
           let segment = activeVerticalSegment,
           segment.chapterIndex == currentChapterIndex {
            currentCharOffset = renderedUTF16Offset(
                forParagraphIndex: currentVerticalParagraphIndex,
                in: segment,
                allowBuildIfMissing: true
            )
        }
        let ordered = chapters.count == book.chapters.count ? chapters : nil
        persistLocalProgress(position: currentChapterIndex, charOffset: currentCharOffset,
            finishedChapter: finishedChapter ?? (settings.effectivePageTurnMode(for: book.id) != .vertical && !pageSlices.isEmpty && currentPageIndex == pageSlices.count - 1),
            updateLastReadAt: updateLastReadAt,
            orderedChapters: ordered)
    }

    private func persistLocalProgress(position: Int, charOffset: Int, finishedChapter: Bool, updateLastReadAt: Bool, orderedChapters: [Chapter]? = nil) {
        book.updateUnreadProgress(position: position, finishedChapter: finishedChapter, orderedChapters: orderedChapters)
        book.currentChapterIndex = position
        book.currentCharOffset = charOffset
        if updateLastReadAt {
            book.lastReadAt = .now
        }
        do {
            try modelContext.save()
            hasPendingProgressSave = false
            pendingProgressSnapshot = nil
        } catch {
            // Keep the confirmed snapshot available for a later local flush.
        }
    }
}
