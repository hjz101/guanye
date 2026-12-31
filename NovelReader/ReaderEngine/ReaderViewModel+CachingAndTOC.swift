import Foundation
import SwiftData
import UIKit

extension ReaderViewModel {
    /// The download center owns these jobs beyond this reader's lifetime. The existing
    /// batch path below retains its generation-scoped contract for in-reader callers.
    func enqueueOfflineChapters(limit: Int?) {
        guard canContinue(privacyGeneration: currentPrivacyGeneration()),
              book.sourceType == .customAPI || book.sourceType == .legadoSource else { return }
        let start = min(max(0, currentChapterIndex), chapters.count)
        let count = min(max(0, limit ?? chapters.count), chapters.count - start)
        let tasks = OfflineDownloadTask.chapterTasks(for: book, positions: Array(start..<(start + count)))
        OfflineDownloadManager.shared.enqueue(tasks)
        tocRefreshMessage = tasks.isEmpty ? "所选章节均已缓存" : "已加入下载中心：\(tasks.count) 章"
    }

    static func preloadTargetIndices(around index: Int, chapterCount: Int, preloadCount: Int) -> [Int] {
        let clamped = ReaderSettingsStore.clampedChapterPreloadCount(preloadCount)
        guard clamped > 0, chapterCount > 0 else { return [] }
        let start = index + 1
        let end = min(chapterCount - 1, index + clamped)
        guard start >= 0, start <= end else { return [] }
        return Array(start...end)
    }

    /// Quietly caches the next N online chapters (user-configurable, 0...10) and pre-paginates
    /// adjacent boundary pages so horizontal swipe/curl smoothly turns across chapters without getting stuck.
    func schedulePreloadAndAdjacentPages(around index: Int) {
        let generation = currentPrivacyGeneration()
        guard canContinue(privacyGeneration: generation) else { return }
        preloadTask?.cancel()
        previousChapterLastPage = nil
        nextChapterFirstPage = nil

        preloadTask = Task { [weak self] in
            guard let self, !Task.isCancelled, self.canContinue(privacyGeneration: generation) else { return }
            // 1. Build previews immediately for any already-cached / local neighbors
            await self.refreshAdjacentPagePreview(forChapterIndex: index + 1, isNext: true)
            guard !Task.isCancelled, self.canContinue(privacyGeneration: generation) else { return }
            await self.refreshAdjacentPagePreview(forChapterIndex: index - 1, isNext: false)
            guard !Task.isCancelled, self.canContinue(privacyGeneration: generation) else { return }

            // 2. For online books, quietly cache the next N chapters and refresh next-chapter preview once ready
            guard self.book.sourceType == .customAPI || self.book.sourceType == .legadoSource else { return }
            let targets = Self.preloadTargetIndices(
                around: index,
                chapterCount: self.chapters.count,
                preloadCount: self.settings.chapterPreloadCount
            )
            let pendingTargets: [(index: Int, chapterID: UUID, meta: ChapterMeta)] = targets.compactMap { idx in
                guard self.chapters.indices.contains(idx) else { return nil }
                let ch = self.chapters[idx]
                guard ch.cachedContent?.isEmpty != false else { return nil }
                return (idx, ch.id, ch.meta)
            }
            guard !pendingTargets.isEmpty else { return }

            let descriptor = BookDescriptor(book: self.book)
            let sourceType = self.book.sourceType
            let apiSnapshot = self.apiConfigSnapshot
            let resolvedLegadoSource: LegadoBookSource? = {
                guard sourceType == .legadoSource else { return nil }
                let sourceURL = self.book.sourceIdentifier
                let query = FetchDescriptor<BookSourceRecord>(predicate: #Predicate { $0.sourceURL == sourceURL })
                return (try? self.modelContext.fetch(query).first)?.parsedSource
            }()
            if sourceType == .legadoSource && resolvedLegadoSource == nil { return }

            let capturedSourceGeneration = self.sourceGeneration
            let capturedDirectoryGeneration = self.directoryGeneration
            var unsavedWrites = 0

            // 2a. Prioritize the immediate next chapter (`index + 1`) first so cross-chapter page turn is instant
            let immediateNext = pendingTargets.first(where: { $0.index == index + 1 })
            let remainingTargets = pendingTargets.filter { $0.index != index + 1 }

            if let first = immediateNext {
                guard !Task.isCancelled, self.canContinue(privacyGeneration: generation) else { return }
                if let parsed = try? await Self.fetchRemoteStructuredChapter(
                    sourceType: sourceType,
                    descriptor: descriptor,
                    meta: first.meta,
                    apiSnapshot: apiSnapshot,
                    legadoSource: resolvedLegadoSource
                ), !parsed.plainText.isEmpty,
                   !Task.isCancelled, self.canContinue(privacyGeneration: generation),
                   self.chapters.indices.contains(first.index),
                   self.chapters[first.index].id == first.chapterID,
                   self.isCurrentChapterRequest(
                    chapterID: first.chapterID,
                    meta: first.meta,
                    sourceGeneration: capturedSourceGeneration,
                    directoryGeneration: capturedDirectoryGeneration
                   ) {
                    let ch = self.chapters[first.index]
                    ch.cachedContent = parsed.plainText
                    ch.cachedCommentsJSON = self.encodeCommentsJSON(parsed.comments)
                    try? self.modelContext.save()
                    await self.refreshAdjacentPagePreview(forChapterIndex: first.index, isNext: true)
                }
            }

            // 2b. Fetch remaining preload chapters with bounded 3-way concurrency and a single batched SwiftData save
            guard !remainingTargets.isEmpty, !Task.isCancelled, self.canContinue(privacyGeneration: generation) else { return }
            let maxPreloadConcurrency = 3
            var cursor = 0
            await withTaskGroup(of: (Int, UUID, ChapterMeta, ParsedStructuredChapter?).self) { group in
                func enqueueNext() {
                    guard cursor < remainingTargets.count else { return }
                    let work = remainingTargets[cursor]
                    cursor += 1
                    group.addTask {
                        let parsed = try? await Self.fetchRemoteStructuredChapter(
                            sourceType: sourceType,
                            descriptor: descriptor,
                            meta: work.meta,
                            apiSnapshot: apiSnapshot,
                            legadoSource: resolvedLegadoSource
                        )
                        return (work.index, work.chapterID, work.meta, parsed)
                    }
                }

                for _ in 0..<min(maxPreloadConcurrency, remainingTargets.count) {
                    enqueueNext()
                }

                for await (idx, chapterID, meta, parsed) in group {
                    guard !Task.isCancelled, self.canContinue(privacyGeneration: generation),
                          self.sourceGeneration == capturedSourceGeneration,
                          self.directoryGeneration == capturedDirectoryGeneration else {
                        group.cancelAll()
                        break
                    }
                    if let parsed, !parsed.plainText.isEmpty,
                       self.chapters.indices.contains(idx),
                       self.chapters[idx].id == chapterID,
                       self.isCurrentChapterRequest(
                        chapterID: chapterID,
                        meta: meta,
                        sourceGeneration: capturedSourceGeneration,
                        directoryGeneration: capturedDirectoryGeneration
                       ) {
                        let ch = self.chapters[idx]
                        guard ch.modelContext != nil, !ch.isDeleted else {
                            enqueueNext()
                            continue
                        }
                        ch.cachedContent = parsed.plainText
                        ch.cachedCommentsJSON = self.encodeCommentsJSON(parsed.comments)
                        unsavedWrites += 1
                    }
                    enqueueNext()
                }
            }

            if unsavedWrites > 0, !Task.isCancelled, self.canContinue(privacyGeneration: generation),
               self.book.modelContext != nil, !self.book.isDeleted,
               self.sourceGeneration == capturedSourceGeneration,
               self.directoryGeneration == capturedDirectoryGeneration {
                try? self.modelContext.save()
            }
        }
    }

    private func refreshAdjacentPagePreview(forChapterIndex targetIndex: Int, isNext: Bool) async {
        let generation = currentPrivacyGeneration()
        guard canContinue(privacyGeneration: generation) else { return }
        guard chapters.indices.contains(targetIndex) else {
            if isNext { nextChapterFirstPage = nil } else { previousChapterLastPage = nil }
            return
        }
        let chapter = chapters[targetIndex]
        let chapterID = chapter.id
        let meta = chapter.meta
        let sourceEpoch = sourceGeneration
        let directoryEpoch = directoryGeneration
        // Only build preview from local or already-cached content (never block UI with extra network requests)
        let isReadyLocally = (book.sourceType == .localTXT || book.sourceType == .localEPUB)
            || (chapter.cachedContent?.isEmpty == false)
        guard isReadyLocally else { return }

        guard let structured = try? await resolveStructuredContent(for: chapter, allowSilentFailoverToast: false) else { return }
        guard canContinue(privacyGeneration: generation) else { return }

        let chapterTitle = chapter.title
        let rawPlainText = structured.plainText
        let rawComments = structured.comments
        let rules = activeReplaceRules()
        let rulesSig = Self.replaceRulesSignature(rules)
        let bookTitle = book.title
        let scriptMode = settings.chineseScriptMode(for: book.id)
        let config = activeTypographyConfig
        let showComments = settings.showInlineComments
        let effectiveSize = viewportSize.width > 40 ? viewportSize : CGSize(width: 390, height: 740)
        let totalChapters = max(1, chapters.count)
        let strippedForLocal = TextPaginator.stripDuplicateLeadingTitle(
            chapterTitle: chapterTitle, content: rawPlainText, comments: rawComments
        )
        let baseComments = strippedForLocal.comments ?? .empty
        let mergedComments = localNotesAndComments(chapterIndex: targetIndex, baseComments: baseComments).comments

        let built: (preview: AdjacentPagePreview, cacheEntry: PrepaginatedChapterCacheEntry)? = await Task.detached(priority: .utility) {
            let prepared = ChapterBodyText.prepare(
                strippedForLocal.text,
                rules: rules,
                bookTitle: bookTitle,
                scriptMode: scriptMode
            )
            let cleaned = prepared.cleanedText
            let displayTitle = scriptMode.convert(chapterTitle)
            let displayText = prepared.displayText
            let attr = TextPaginator.buildAttributedChapter(
                title: displayTitle,
                content: displayText,
                config: config,
                comments: mergedComments,
                showComments: showComments
            )
            let slices = TextPaginator.paginate(attributedText: attr, pageSize: effectiveSize, config: config)
            guard !slices.isEmpty else { return nil }
            let pageIdx = isNext ? 0 : (slices.count - 1)
            let slice = slices[pageIdx]
            guard NSMaxRange(slice.range) <= attr.length else { return nil }
            let pageAttr = TextPaginator.pageAttributedSubstring(from: attr, range: slice.range)
            let pct = Double(targetIndex + 1) / Double(totalChapters) * 100
            let preview = AdjacentPagePreview(
                chapterIndex: targetIndex,
                chapterTitle: displayTitle,
                chapterProgressText: String(format: "%.1f%%", pct),
                pageIndex: pageIdx,
                pageCount: slices.count,
                pageAttributedText: pageAttr
            )
            let entry = PrepaginatedChapterCacheEntry(
                chapterID: chapterID,
                sourceGeneration: sourceEpoch,
                directoryGeneration: directoryEpoch,
                config: config,
                viewportSize: effectiveSize,
                scriptMode: scriptMode,
                showComments: showComments,
                rulesSignature: rulesSig,
                cleanedText: cleaned,
                displayTitle: displayTitle,
                displayText: displayText,
                baseComments: baseComments,
                mergedComments: mergedComments,
                attributedText: attr,
                slices: slices
            )
            return (preview, entry)
        }.value

        guard !Task.isCancelled,
              canContinue(privacyGeneration: generation),
              let built,
              targetIndex == (isNext ? currentChapterIndex + 1 : currentChapterIndex - 1),
              isCurrentChapterRequest(chapterID: chapterID, meta: meta, sourceGeneration: sourceEpoch,
                                      directoryGeneration: directoryEpoch) else { return }
        // Retain at most the 2 immediate neighbor layouts so cross-chapter page turns hit 0ms without unbounded memory growth.
        if prepaginatedNeighbors.count >= 3 {
            let keepIDs = Set([
                chapters.indices.contains(currentChapterIndex + 1) ? chapters[currentChapterIndex + 1].id : nil,
                chapters.indices.contains(currentChapterIndex - 1) ? chapters[currentChapterIndex - 1].id : nil
            ].compactMap { $0 })
            prepaginatedNeighbors = prepaginatedNeighbors.filter { keepIDs.contains($0.key) }
        }
        prepaginatedNeighbors[chapterID] = built.cacheEntry
        if isNext {
            nextChapterFirstPage = built.preview
        } else {
            previousChapterLastPage = built.preview
        }
    }

    static func replaceRulesSignature(_ rules: [ReplaceRuleSnapshot]) -> String {
        guard !rules.isEmpty else { return "" }
        return rules.map { "\($0.pattern)|\($0.replacement)|\($0.isRegex)|\($0.scope)" }.joined(separator: "\u{1E}")
    }

    /// Batch caches upcoming chapters (`limit == nil` caches all remaining chapters)
    /// using bounded 4-way concurrency and batched SwiftData saves.
    func startBatchCache(limit: Int?) {
        let generation = currentPrivacyGeneration()
        guard canContinue(privacyGeneration: generation) else { return }
        batchCacheTask?.cancel()
        guard book.sourceType == .customAPI || book.sourceType == .legadoSource else { return }

        let startIndex = max(0, currentChapterIndex)
        let endIndex = limit.map { min(chapters.count, startIndex + $0) } ?? chapters.count
        let pendingItems: [(index: Int, chapterID: UUID, meta: ChapterMeta)] = (startIndex..<endIndex).compactMap { idx in
            let ch = chapters[idx]
            guard ch.cachedContent?.isEmpty != false else { return nil }
            let meta = ChapterMeta(
                index: ch.index,
                title: ch.title,
                url: ch.url,
                byteOffset: ch.byteOffset,
                byteLength: ch.byteLength
            )
            return (idx, ch.id, meta)
        }
        guard !pendingItems.isEmpty else { return }

        let descriptor = BookDescriptor(book: book)
        let sourceType = book.sourceType
        let apiSnapshot = apiConfigSnapshot
        let resolvedLegadoSource: LegadoBookSource? = {
            guard sourceType == .legadoSource else { return nil }
            let sourceURL = book.sourceIdentifier
            let query = FetchDescriptor<BookSourceRecord>(predicate: #Predicate { $0.sourceURL == sourceURL })
            return (try? modelContext.fetch(query).first)?.parsedSource
        }()
        if sourceType == .legadoSource && resolvedLegadoSource == nil { return }

        let capturedSourceGeneration = sourceGeneration
        let capturedDirectoryGeneration = directoryGeneration
        isBatchCaching = true
        batchCacheCompleted = 0
        batchCacheTotal = pendingItems.count

        batchCacheTask = Task { [weak self] in
            guard let self, self.canContinue(privacyGeneration: generation) else { return }
            defer {
                if generation == self.privacyGeneration, capturedSourceGeneration == self.sourceGeneration,
                   capturedDirectoryGeneration == self.directoryGeneration { self.isBatchCaching = false }
            }

            let maxConcurrency = 4
            var nextCursor = 0
            var unsavedWrites = 0

            await withTaskGroup(of: (Int, UUID, ChapterMeta, ParsedStructuredChapter?).self) { group in
                func enqueueNext() {
                    guard nextCursor < pendingItems.count else { return }
                    let work = pendingItems[nextCursor]
                    nextCursor += 1
                    group.addTask {
                        let parsed = try? await Self.fetchRemoteStructuredChapter(
                            sourceType: sourceType,
                            descriptor: descriptor,
                            meta: work.meta,
                            apiSnapshot: apiSnapshot,
                            legadoSource: resolvedLegadoSource
                        )
                        return (work.index, work.chapterID, work.meta, parsed)
                    }
                }

                for _ in 0..<min(maxConcurrency, pendingItems.count) {
                    enqueueNext()
                }

                for await (idx, chapterID, meta, parsed) in group {
                    guard self.canContinue(privacyGeneration: generation),
                          self.sourceGeneration == capturedSourceGeneration,
                          self.directoryGeneration == capturedDirectoryGeneration else {
                        group.cancelAll()
                        break
                    }
                    // 换源/目录重建后同一索引可能已指向另一章，必须按源代次与章节身份双重校验。
                    if let parsed, !parsed.plainText.isEmpty,
                       self.chapters.indices.contains(idx),
                       self.chapters[idx].id == chapterID,
                       self.isCurrentChapterRequest(chapterID: chapterID, meta: meta,
                           sourceGeneration: capturedSourceGeneration, directoryGeneration: capturedDirectoryGeneration) {
                        let ch = self.chapters[idx]
                        ch.cachedContent = parsed.plainText
                        ch.cachedCommentsJSON = self.encodeCommentsJSON(parsed.comments)
                        unsavedWrites += 1
                        if unsavedWrites >= 8 {
                            try? self.modelContext.save()
                            unsavedWrites = 0
                        }
                        if idx == self.currentChapterIndex + 1 {
                            await self.refreshAdjacentPagePreview(forChapterIndex: idx, isNext: true)
                        }
                    }
                    guard self.canContinue(privacyGeneration: generation),
                          self.sourceGeneration == capturedSourceGeneration,
                          self.directoryGeneration == capturedDirectoryGeneration else {
                        group.cancelAll()
                        break
                    }
                    self.batchCacheCompleted += 1
                    enqueueNext()
                }
            }

            if unsavedWrites > 0, self.canContinue(privacyGeneration: generation),
               self.sourceGeneration == capturedSourceGeneration, self.directoryGeneration == capturedDirectoryGeneration {
                try? self.modelContext.save()
            }
        }
    }

    private nonisolated static func fetchRemoteStructuredChapter(
        sourceType: BookSourceType,
        descriptor: BookDescriptor,
        meta: ChapterMeta,
        apiSnapshot: CustomAPISettingsSnapshot,
        legadoSource: LegadoBookSource?
    ) async throws -> ParsedStructuredChapter {
        switch sourceType {
        case .customAPI:
            let provider = CustomAPIProvider(config: apiSnapshot)
            let content = try await provider.fetchContent(for: descriptor, chapter: meta)
            try Task.checkCancellation()
            let comments = await provider.fetchComments(for: descriptor, chapter: meta)
            try Task.checkCancellation()
            return ParsedStructuredChapter(plainText: content, comments: comments)
        case .legadoSource, .legadoAudio, .legadoManga, .legadoVideo:
            guard let legadoSource else {
                throw BookProviderError.notConfigured("未找到书源配置")
            }
            return try await LegadoProvider(source: legadoSource).fetchStructuredContent(for: descriptor, chapter: meta)
        case .localTXT, .localEPUB, .localAudio, .localPDF, .localCBZ:
            return ParsedStructuredChapter(plainText: "", comments: .empty)
        }
    }

    func isCurrentChapterRequest(chapterID: UUID, meta: ChapterMeta, sourceGeneration: UInt64, directoryGeneration: UInt64) -> Bool {
        self.sourceGeneration == sourceGeneration && self.directoryGeneration == directoryGeneration
            && book.chapters.contains { $0.id == chapterID && $0.meta == meta }
    }

    func invalidateDirectoryWork() {
        directoryGeneration &+= 1
        chapterLoadGeneration &+= 1
        activeChapterLoadCancel?()
        activeChapterLoadCancel = nil
        preloadTask?.cancel()
        preloadTask = nil
        typographyTask?.cancel()
        cancelBatchCache()
        isChapterLoadInFlight = false
        isLoading = false
        isRefreshingTOC = false
        previousChapterLastPage = nil
        nextChapterFirstPage = nil
    }

    func cancelBatchCache() {
        batchCacheTask?.cancel()
        isBatchCaching = false
    }

    /// Re-fetches the latest remote chapter list for online books (preserving cached chapters)
    /// or re-syncs local chapters, updating `chapters` and `tocRefreshMessage`.
    func refreshTOC() async {
        let generation = currentPrivacyGeneration()
        guard canContinue(privacyGeneration: generation), !isRefreshingTOC else { return }
        let reloadUnrenderedChapter = isChapterLoadInFlight
        flushProgressSave()
        invalidateDirectoryWork()
        var refreshEpoch = directoryGeneration
        let sourceEpoch = sourceGeneration
        isRefreshingTOC = true
        tocRefreshMessage = nil
        defer {
            if generation == privacyGeneration, refreshEpoch == directoryGeneration { isRefreshingTOC = false }
        }

        if book.sourceType == .localTXT || book.sourceType == .localEPUB {
            chapters = book.sortedChapters
            tocRefreshMessage = "目录已同步（共 \(chapters.count) 章）"
            return
        }

        let descriptor = BookDescriptor(book: book)
        do {
            let fetched: [ChapterMeta]
            if let chapterListResolver {
                fetched = try await chapterListResolver()
            } else {
                switch book.sourceType {
                case .customAPI:
                    fetched = try await CustomAPIProvider(config: apiConfigSnapshot).fetchChapters(for: descriptor)
                case .legadoSource, .legadoAudio, .legadoManga, .legadoVideo:
                    let sourceURL = book.sourceIdentifier
                    let query = FetchDescriptor<BookSourceRecord>(
                        predicate: #Predicate { $0.sourceURL == sourceURL }
                    )
                    guard let record = try? modelContext.fetch(query).first,
                          let source = record.parsedSource else {
                        throw BookProviderError.notConfigured("未找到对应书源配置")
                    }
                    fetched = try await LegadoProvider(source: source).fetchChapters(for: descriptor)
                case .localTXT, .localEPUB, .localAudio, .localPDF, .localCBZ:
                    fetched = []
                }
            }

            guard canContinue(privacyGeneration: generation), directoryGeneration == refreshEpoch,
                  sourceGeneration == sourceEpoch else { return }
            guard !fetched.isEmpty else {
                tocRefreshMessage = "未获取到章节，请稍后重试"
                return
            }

            flushProgressSave()
            let renderedChapter = renderedChapterIndex.flatMap { chapters.indices.contains($0) ? chapters[$0] : nil }
            let renderedID = renderedChapter?.id
            let renderedMeta = renderedChapter?.meta
            invalidateDirectoryWork()
            refreshEpoch = directoryGeneration
            isRefreshingTOC = true
            let addedCount = book.mergeOnlineDirectory(fetched, in: modelContext, discoveredAt: now())
            try? modelContext.save()
            chapters = book.sortedChapters
            currentChapterIndex = book.currentChapterIndex
            currentCharOffset = book.currentCharOffset
            clearScrollAnchor()
            if let renderedID, let renderedMeta, chapters.indices.contains(currentChapterIndex),
               chapters[currentChapterIndex].id == renderedID,
               chapters[currentChapterIndex].title == renderedMeta.title,
               chapters[currentChapterIndex].url == renderedMeta.url,
               chapters[currentChapterIndex].byteOffset == renderedMeta.byteOffset,
               chapters[currentChapterIndex].byteLength == renderedMeta.byteLength {
                renderedChapterIndex = currentChapterIndex
                fullAttributedTextChapterIndex = currentChapterIndex
                let state = localNotesAndComments(chapterIndex: currentChapterIndex, baseComments: baseChapterComments)
                currentChapterLocalNotes = state.notes
                paragraphHighlights = state.highlights
                chapterComments = state.comments
                renderToken = UUID()
                publishScrollAnchor(startsNewViewport: true)
                schedulePreloadAndAdjacentPages(around: currentChapterIndex)
            } else {
                renderedChapterIndex = nil
                fullAttributedTextChapterIndex = nil
                currentPageIndex = 0
                fullAttributedText = NSAttributedString()
                pageSlices = []
                currentChapterText = ""
                rawChapterText = ""
                visibleAIParagraphs.removeAll()
                visibleAIParagraphsByChapter.removeAll()
                lastVerticalPositionByChapter.removeAll()
                renderToken = UUID()
                if renderedID != nil || reloadUnrenderedChapter {
                    await loadChapter(at: currentChapterIndex, targetCharOffset: currentCharOffset)
                }
            }

            guard canContinue(privacyGeneration: generation), directoryGeneration == refreshEpoch,
                  sourceGeneration == sourceEpoch else { return }
            if addedCount > 0 {
                tocRefreshMessage = "已刷新，新增 \(addedCount) 章"
            } else {
                tocRefreshMessage = "已是最新目录（共 \(chapters.count) 章）"
            }
        } catch {
            guard canContinue(privacyGeneration: generation), directoryGeneration == refreshEpoch,
                  sourceGeneration == sourceEpoch else { return }
            tocRefreshMessage = "刷新失败：\(error.localizedDescription)"
        }
    }

    func reloadAfterSourceSwitch() async {
        guard canContinue(privacyGeneration: currentPrivacyGeneration()) else { return }
        let previousText = currentChapterText
        let previousOffset = currentCharOffset
        let anchorSnippet = previousOffset > 0
            ? ParagraphFingerprintAligner.extractAnchorSnippet(from: previousText, aroundUTF16Offset: previousOffset)
            : ""

        // 新源会把每个 Chapter 实体全部替换掉：作废进行中的批量缓存及其迟到结果。
        sourceGeneration &+= 1
        invalidateDirectoryWork()
        chapters = book.sortedChapters
        let targetIndex = min(max(0, book.currentChapterIndex), max(0, chapters.count - 1))
        await loadChapter(at: targetIndex, targetCharOffset: 0, jumpToLastPage: false)

        if !anchorSnippet.isEmpty,
           let alignedOffset = ParagraphFingerprintAligner.bestUTF16Offset(
               forAnchorSnippet: anchorSnippet,
               in: currentChapterText
           ),
           alignedOffset > 0 {
            await loadChapter(at: targetIndex, targetCharOffset: alignedOffset, jumpToLastPage: false)
        }
    }

    private func decodeCachedComments(from json: String?) -> ChapterCommentsBundle {
        guard let json, let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(ChapterCommentsBundle.self, from: data) else {
            return .empty
        }
        return decoded
    }

    private func encodeCommentsJSON(_ bundle: ChapterCommentsBundle) -> String? {
        guard !bundle.anchors.isEmpty,
              let data = try? JSONEncoder().encode(bundle) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    func resolveStructuredContent(
        for chapter: Chapter,
        ignoreCache: Bool = false,
        allowSilentFailoverToast: Bool = true
    ) async throws -> ParsedStructuredChapter {
        let generation = currentPrivacyGeneration()
        try checkPrivacyGeneration(generation)
        if !ignoreCache, let cached = chapter.cachedContent, !cached.isEmpty {
            let comments = decodeCachedComments(from: chapter.cachedCommentsJSON)
            return ParsedStructuredChapter(plainText: cached, comments: comments)
        }

        let descriptor = BookDescriptor(book: book)
        let meta = ChapterMeta(
            index: chapter.index,
            title: chapter.title,
            url: chapter.url,
            byteOffset: chapter.byteOffset,
            byteLength: chapter.byteLength
        )
        let chapterID = chapter.id
        let capturedSourceGeneration = sourceGeneration
        let capturedDirectoryGeneration = directoryGeneration

        switch book.sourceType {
        case .localTXT:
            let text = try await LocalTXTProvider().fetchContent(for: descriptor, chapter: meta)
            try checkPrivacyGeneration(generation)
            return ParsedStructuredChapter(plainText: text, comments: .empty)
        case .localEPUB:
            let text = try await LocalEPUBProvider().fetchContent(for: descriptor, chapter: meta)
            try checkPrivacyGeneration(generation)
            return ParsedStructuredChapter(plainText: text, comments: .empty)
        case .localAudio:
            throw BookProviderError.parseError("本地音频文件请直接通过有声播放器收听")
        case .localPDF:
            throw BookProviderError.parseError("PDF 请通过 PDF 阅读器打开")
        case .localCBZ:
            // Handled before this switch by the manga hand-off; plain text is never requested.
            return ParsedStructuredChapter(plainText: "", comments: .empty)
        case .customAPI:
            let provider = CustomAPIProvider(config: apiConfigSnapshot)
            do {
                let content = try await provider.fetchContent(for: descriptor, chapter: meta)
                try checkPrivacyGeneration(generation)
                let comments = await provider.fetchComments(for: descriptor, chapter: meta)
                try checkPrivacyGeneration(generation)
                guard isCurrentChapterRequest(chapterID: chapterID, meta: meta, sourceGeneration: capturedSourceGeneration,
                                              directoryGeneration: capturedDirectoryGeneration) else { throw CancellationError() }
                if SilentFailoverPolicy.shouldTrigger(
                    autoEnabled: settings.autoSilentSourceFailover,
                    isOnlineNovel: book.isOnlineNovel,
                    text: content,
                    hadError: false
                ) != nil,
                   let borrowed = await attemptSilentFailoverBorrow(for: chapter, generation: generation) {
                    guard isCurrentChapterRequest(chapterID: chapterID, meta: meta, sourceGeneration: capturedSourceGeneration,
                                                  directoryGeneration: capturedDirectoryGeneration) else { throw CancellationError() }
                    chapter.cachedContent = borrowed.content
                    try? modelContext.save()
                    if allowSilentFailoverToast {
                        SilentFailoverCoordinator.shared.present(bookID: book.id, sourceName: borrowed.sourceName, chapterTitle: chapter.title)
                    }
                    return ParsedStructuredChapter(plainText: borrowed.content, comments: .empty)
                }
                chapter.cachedContent = content
                chapter.cachedCommentsJSON = encodeCommentsJSON(comments)
                try? modelContext.save()
                return ParsedStructuredChapter(plainText: content, comments: comments)
            } catch {
                if !(error is CancellationError),
                   SilentFailoverPolicy.shouldTrigger(
                    autoEnabled: settings.autoSilentSourceFailover,
                    isOnlineNovel: book.isOnlineNovel,
                    text: nil,
                    hadError: true
                   ) != nil,
                   let borrowed = await attemptSilentFailoverBorrow(for: chapter, generation: generation) {
                    guard isCurrentChapterRequest(chapterID: chapterID, meta: meta, sourceGeneration: capturedSourceGeneration,
                                                  directoryGeneration: capturedDirectoryGeneration) else { throw CancellationError() }
                    chapter.cachedContent = borrowed.content
                    try? modelContext.save()
                    if allowSilentFailoverToast {
                        SilentFailoverCoordinator.shared.present(bookID: book.id, sourceName: borrowed.sourceName, chapterTitle: chapter.title)
                    }
                    return ParsedStructuredChapter(plainText: borrowed.content, comments: .empty)
                }
                throw error
            }
        case .legadoSource, .legadoAudio, .legadoManga, .legadoVideo:
            let sourceURL = book.sourceIdentifier
            let descriptorQuery = FetchDescriptor<BookSourceRecord>(
                predicate: #Predicate { $0.sourceURL == sourceURL }
            )
            guard let record = try? modelContext.fetch(descriptorQuery).first,
                  let source = record.parsedSource else {
                if book.sourceType == .legadoSource,
                   SilentFailoverPolicy.shouldTrigger(
                    autoEnabled: settings.autoSilentSourceFailover,
                    isOnlineNovel: book.isOnlineNovel,
                    text: nil,
                    hadError: true
                   ) != nil,
                   let borrowed = await attemptSilentFailoverBorrow(for: chapter, generation: generation) {
                    guard isCurrentChapterRequest(chapterID: chapterID, meta: meta, sourceGeneration: capturedSourceGeneration,
                                                  directoryGeneration: capturedDirectoryGeneration) else { throw CancellationError() }
                    chapter.cachedContent = borrowed.content
                    try? modelContext.save()
                    if allowSilentFailoverToast {
                        SilentFailoverCoordinator.shared.present(bookID: book.id, sourceName: borrowed.sourceName, chapterTitle: chapter.title)
                    }
                    return ParsedStructuredChapter(plainText: borrowed.content, comments: .empty)
                }
                throw BookProviderError.notConfigured("未找到该书对应的书源 3.0 配置（可能已被删除）")
            }
            do {
                let parsed = try await LegadoProvider(source: source).fetchStructuredContent(for: descriptor, chapter: meta)
                try checkPrivacyGeneration(generation)
                guard isCurrentChapterRequest(chapterID: chapterID, meta: meta, sourceGeneration: capturedSourceGeneration,
                                              directoryGeneration: capturedDirectoryGeneration) else { throw CancellationError() }
                if book.sourceType == .legadoSource,
                   SilentFailoverPolicy.shouldTrigger(
                    autoEnabled: settings.autoSilentSourceFailover,
                    isOnlineNovel: book.isOnlineNovel,
                    text: parsed.plainText,
                    hadError: false
                   ) != nil,
                   let borrowed = await attemptSilentFailoverBorrow(for: chapter, generation: generation) {
                    guard isCurrentChapterRequest(chapterID: chapterID, meta: meta, sourceGeneration: capturedSourceGeneration,
                                                  directoryGeneration: capturedDirectoryGeneration) else { throw CancellationError() }
                    chapter.cachedContent = borrowed.content
                    try? modelContext.save()
                    if allowSilentFailoverToast {
                        SilentFailoverCoordinator.shared.present(bookID: book.id, sourceName: borrowed.sourceName, chapterTitle: chapter.title)
                    }
                    return ParsedStructuredChapter(plainText: borrowed.content, comments: .empty)
                }
                chapter.cachedContent = parsed.plainText
                chapter.cachedCommentsJSON = encodeCommentsJSON(parsed.comments)
                try? modelContext.save()
                return parsed
            } catch {
                if !(error is CancellationError),
                   book.sourceType == .legadoSource,
                   SilentFailoverPolicy.shouldTrigger(
                    autoEnabled: settings.autoSilentSourceFailover,
                    isOnlineNovel: book.isOnlineNovel,
                    text: nil,
                    hadError: true
                   ) != nil,
                   let borrowed = await attemptSilentFailoverBorrow(for: chapter, generation: generation) {
                    guard isCurrentChapterRequest(chapterID: chapterID, meta: meta, sourceGeneration: capturedSourceGeneration,
                                                  directoryGeneration: capturedDirectoryGeneration) else { throw CancellationError() }
                    chapter.cachedContent = borrowed.content
                    try? modelContext.save()
                    if allowSilentFailoverToast {
                        SilentFailoverCoordinator.shared.present(bookID: book.id, sourceName: borrowed.sourceName, chapterTitle: chapter.title)
                    }
                    return ParsedStructuredChapter(plainText: borrowed.content, comments: .empty)
                }
                throw error
            }
        }
    }

    private func attemptSilentFailoverBorrow(
        for chapter: Chapter,
        generation: UInt64
    ) async -> (sourceName: String, content: String)? {
        guard canContinue(privacyGeneration: generation) else { return nil }
        let enabledQuery = FetchDescriptor<BookSourceRecord>(predicate: #Predicate { $0.enabled })
        let enabledSources = ((try? modelContext.fetch(enabledQuery)) ?? []).compactMap(\.parsedSource)
        guard !enabledSources.isEmpty else { return nil }
        let decision = await SilentSourceFailoverEngine.attemptBorrow(
            bookID: book.id,
            bookTitle: book.title,
            bookAuthor: book.author,
            currentSourceURL: book.sourceIdentifier,
            currentBookURL: book.bookURL,
            chapterIndex: chapter.index,
            chapterTitle: chapter.title,
            enabledSources: enabledSources
        )
        guard canContinue(privacyGeneration: generation) else { return nil }
        if case let .borrowedChapter(sourceName, _, content, _) = decision {
            return (sourceName, content)
        }
        return nil
    }
}
