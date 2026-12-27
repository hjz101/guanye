import SwiftData
import SwiftUI
import UIKit

extension BookDetailView {
    func switchToSeason(_ seasonResult: SearchBookResult) {
        let normalized = SearchBookResult(
            id: seasonResult.id,
            title: seasonResult.title,
            author: seasonResult.author,
            intro: seasonResult.intro,
            coverURL: seasonResult.coverURL,
            bookURL: seasonResult.bookURL,
            tocURL: seasonResult.tocURL,
            latestChapter: seasonResult.latestChapter,
            sourceName: seasonResult.sourceName,
            sourceIdentifier: seasonResult.sourceIdentifier,
            sourceType: seasonResult.sourceType.isVideo ? seasonResult.sourceType : resolvedTargetSourceType,
            wordCount: seasonResult.wordCount,
            kind: seasonResult.kind
        )
        activeResult = normalized
        chapters = []
        errorMessage = nil
        shelfFeedback = nil
        relatedSeasons = relatedSeasons.map { item in
            DramaSeasonItem(
                id: item.id,
                result: item.result,
                parsed: item.parsed,
                isCurrent: item.result.sourceIdentifier == normalized.sourceIdentifier
                    && item.result.bookURL == normalized.bookURL
            )
        }
    }

    func discoverRelatedSeasonsIfNeeded() {
        seasonSearchTask?.cancel()
        guard isVideoTarget else {
            relatedSeasons = []
            return
        }
        let target = activeResult
        let parsed = DramaSeriesSeasonMatcher.parse(target.title)
        guard parsed.normalizedBaseKey.count >= 2,
              let provider = matchingLegadoProvider else {
            return
        }
        if let first = relatedSeasons.first,
           first.parsed.normalizedBaseKey == parsed.normalizedBaseKey,
           relatedSeasons.contains(where: { $0.result.bookURL == target.bookURL && $0.result.sourceIdentifier == target.sourceIdentifier }) {
            return
        }
        isLoadingSeasons = true
        seasonSearchTask = Task {
            defer { isLoadingSeasons = false }
            let candidates = (try? await provider.search(keyword: parsed.baseTitle)) ?? []
            guard !Task.isCancelled,
                  activeResult.bookURL == target.bookURL,
                  activeResult.sourceIdentifier == target.sourceIdentifier else { return }
            relatedSeasons = DramaSeriesSeasonMatcher.extractRelatedSeasons(for: target, from: candidates)
        }
    }

    // MARK: - Actions & Data Loading

    func switchSource(to candidate: SearchBookResult) {
        tocLoadTask?.cancel()
        tocLoadGeneration = UUID()
        withAnimation(AppMotion.snappy) {
            activeResult = candidate
            let seedMeta = LegadoBookInfoMetadata(kind: candidate.kind, wordCount: candidate.wordCount)
            detailWordCount = candidate.wordCount
            detailStatus = seedMeta.parsedStatus
            detailRankBadge = seedMeta.parsedRankBadge
            detailKindTags = seedMeta.displayTags
            chapters = []
            errorMessage = nil
            shelfFeedback = nil
            isLoadingChapters = false
        }
    }

    func toggleQuickLayoutPreset() {
        withAnimation(AppMotion.fluid) {
            var config = detailConfig
            config.layoutStyle = resolvedStyle.layoutStyle == .bento ? .centered : .bento
            var targetPack = themeManager.activePack
            if targetPack.isBuiltIn {
                guard let cloned = try? themeManager.duplicatePack(
                    targetPack,
                    name: "\(targetPack.name)·详情定制",
                    activateGlobal: true
                ) else { return }
                targetPack = cloned
            }
            targetPack.bookDetail = config
            _ = themeManager.updatePack(targetPack, pruneOrphans: false)
        }
    }

    func triggerAICharacterAnalysis() {
        guard !isLoadingAI else { return }
        isLoadingAI = true
        aiErrorMessage = nil
        let key = aiCacheKey
        let title = activeResult.title
        let author = activeResult.author
        let intro = activeResult.intro
        let tags = detailKindTags
        let titles = chapters.prefix(12).map(\.title)

        Task {
            do {
                let analysis = try await BookDetailAICharacterService.shared.analyze(
                    cacheKey: key,
                    title: title,
                    author: author,
                    intro: intro,
                    tags: tags,
                    chapterTitles: titles
                )
                aiAnalysis = analysis
            } catch {
                aiErrorMessage = error.localizedDescription
            }
            isLoadingAI = false
        }
    }

    func openPrimaryDestination() {
        guard let book = prepareBookForOpen() else { return }
        if book.isAudioBook || isAudioTarget {
            ttsPlayer.startAudioBook(
                book: book,
                modelContext: modelContext,
                settings: settings,
                apiConfig: apiConfig.snapshot
            )
            showAudioPlayer = true
        } else if book.isMangaBook || isMangaTarget {
            mangaBook = book
        } else if book.isVideoBook || isVideoTarget {
            videoBook = book
        } else {
            readerBook = book
        }
    }

    func launchTTSFromDetail() {
        guard !isStartingTTS, let book = prepareBookForOpen() else { return }
        isStartingTTS = true
        Task {
            defer { isStartingTTS = false }
            if book.chapters.isEmpty && !chapters.isEmpty {
                attachChapters(chapters, to: book)
            }
            if book.chapters.isEmpty {
                await loadChapters(preserveExistingChaptersOnError: false)
                if !chapters.isEmpty { attachChapters(chapters, to: book) }
            }
            let ordered = book.sortedChapters
            let idx = min(max(0, book.currentChapterIndex), max(0, ordered.count - 1))
            guard ordered.indices.contains(idx) else {
                shelfFeedback = "暂未获取到可朗读的章节"
                return
            }
            let targetChapter = ordered[idx]
            var text = targetChapter.cachedContent ?? ""
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let descriptor = BookDescriptor(book: book)
                let meta = ChapterMeta(index: targetChapter.index, title: targetChapter.title, url: targetChapter.url, byteOffset: targetChapter.byteOffset, byteLength: targetChapter.byteLength)
                do {
                    switch book.sourceType {
                    case .customAPI:
                        text = try await CustomAPIProvider(config: apiConfig.snapshot).fetchContent(for: descriptor, chapter: meta)
                    case .legadoSource, .legadoAudio, .legadoManga, .legadoVideo:
                        if let provider = matchingLegadoProvider {
                            text = try await provider.fetchContent(for: descriptor, chapter: meta)
                        }
                    default:
                        break
                    }
                    if !text.isEmpty {
                        targetChapter.cachedContent = text
                        try? modelContext.save()
                    }
                } catch {
                    shelfFeedback = "拉取朗读正文失败：\(error.localizedDescription)"
                    return
                }
            }
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                shelfFeedback = "本章正文为空，无法开始听书"
                return
            }
            ttsPlayer.startBookPlayback(
                book: book,
                chapters: ordered,
                chapterIndex: idx,
                chapterTitle: targetChapter.title,
                text: text,
                modelContext: modelContext,
                settings: settings,
                apiConfigSnapshot: apiConfig.snapshot,
                startingAt: 0
            )
            showAudioPlayer = true
        }
    }

    func triggerDetailCallback(event: String) {
        guard let provider = matchingLegadoProvider else { return }
        let descriptor = BookDescriptor(
            id: existingBook?.id ?? existingPreviewBook?.id ?? UUID(),
            title: activeResult.title,
            sourceType: resolvedTargetSourceType,
            sourceIdentifier: activeResult.sourceIdentifier,
            bookURL: activeResult.bookURL,
            tocURL: activeResult.tocURL.isEmpty ? (existingBook?.tocURL ?? existingPreviewBook?.tocURL ?? "") : activeResult.tocURL
        )
        Task {
            _ = try? await provider.runContentCallback(event: event, book: descriptor)
        }
    }

    func openAtChapter(_ index: Int) {
        guard let book = prepareBookForOpen() else { return }
        let safeIdx = max(0, min(index, max(0, book.totalChapters - 1)))
        book.currentChapterIndex = safeIdx
        book.currentCharOffset = 0
        book.lastReadAt = .now
        try? modelContext.save()
        if book.isAudioBook {
            ttsPlayer.startAudioBook(
                book: book,
                chapterIndex: safeIdx,
                resumeSeconds: 0,
                modelContext: modelContext,
                settings: settings,
                apiConfig: apiConfig.snapshot
            )
            showAudioPlayer = true
        } else if book.isMangaBook {
            mangaBook = book
        } else if book.isVideoBook {
            videoBook = book
        } else {
            readerBook = book
        }
    }

    func triggerManualTOCReload() {
        tocLoadTask?.cancel()
        tocLoadTask = Task {
            await loadChapters(preserveExistingChaptersOnError: false)
        }
    }

    func loadChapters(preserveExistingChaptersOnError: Bool) async {
        let generation = UUID()
        tocLoadGeneration = generation
        isLoadingChapters = true
        errorMessage = nil
        defer {
            if tocLoadGeneration == generation {
                isLoadingChapters = false
            }
        }

        let target = activeResult
        let descriptor = BookDescriptor(
            id: UUID(),
            title: target.title,
            sourceType: target.sourceType,
            sourceIdentifier: target.sourceIdentifier,
            bookURL: target.bookURL,
            tocURL: target.tocURL
        )

        do {
            let fetched: [ChapterMeta]
            var fetchedBookInfo: LegadoBookInfoMetadata?
            switch target.sourceType {
            case .customAPI:
                fetched = try await CustomAPIProvider(config: apiConfig.snapshot).fetchChapters(for: descriptor)
            case .legadoSource, .legadoAudio, .legadoManga, .legadoVideo:
                guard let source = matchingLegadoSource else {
                    throw BookProviderError.notConfigured("未找到对应的书源 3.0 配置")
                }
                let loaded = try await LegadoProvider(source: source).fetchChaptersAndBookInfo(for: descriptor)
                fetched = loaded.chapters
                fetchedBookInfo = loaded.bookInfo
            case .localTXT, .localEPUB, .localAudio, .localPDF, .localCBZ:
                fetched = []
            }
            guard !Task.isCancelled, tocLoadGeneration == generation else { return }
            if !fetched.isEmpty || !preserveExistingChaptersOnError {
                chapters = fetched
            }
            if let info = fetchedBookInfo {
                let mergedIntro = (info.intro?.isEmpty == false) ? info.intro! : activeResult.intro
                let mergedAuthor = (info.author?.isEmpty == false) ? info.author! : activeResult.author
                let mergedLatest = (info.lastChapter?.isEmpty == false) ? info.lastChapter : activeResult.latestChapter
                let mergedCover = (info.coverURL?.isEmpty == false) ? info.coverURL : activeResult.coverURL
                let mergedTocURL = (info.tocURL?.isEmpty == false) ? info.tocURL! : activeResult.tocURL
                activeResult = SearchBookResult(
                    id: activeResult.id,
                    title: activeResult.title,
                    author: mergedAuthor,
                    intro: mergedIntro,
                    coverURL: mergedCover,
                    bookURL: activeResult.bookURL,
                    tocURL: mergedTocURL,
                    latestChapter: mergedLatest,
                    sourceName: activeResult.sourceName,
                    sourceIdentifier: activeResult.sourceIdentifier,
                    sourceType: resolvedTargetSourceType
                )
                if let words = info.wordCount, !words.isEmpty {
                    detailWordCount = words
                }
                if let status = info.parsedStatus {
                    detailStatus = status
                }
                if let badge = info.parsedRankBadge {
                    detailRankBadge = badge
                }
                if !info.displayTags.isEmpty {
                    detailKindTags = info.displayTags
                }
            }

            if let existing = existingBook ?? existingPreviewBook {
                syncMetadataIfNeeded(existing)
            }
        } catch is CancellationError {
            // View dismissed or switched source before completion
        } catch {
            guard tocLoadGeneration == generation else { return }
            if !preserveExistingChaptersOnError {
                errorMessage = error.localizedDescription
            }
        }
    }

    func prepareBookForOpen() -> Book? {
        if let existing = existingBook {
            syncMetadataIfNeeded(existing)
            return existing
        }
        if let preview = existingPreviewBook {
            syncMetadataIfNeeded(preview)
            return preview
        }
        let created = createBookRecord(isPreviewOnly: true)
        refreshCachedLookup()
        return created
    }

    func ensureBookInShelf() -> Book? {
        if let existing = existingBook {
            syncMetadataIfNeeded(existing)
            return existing
        }
        if let preview = existingPreviewBook {
            syncMetadataIfNeeded(preview)
            BookshelfPreviewCoordinator.promoteToBookshelf(preview, in: modelContext)
            refreshCachedLookup()
            return preview
        }
        if let created = createBookRecord(isPreviewOnly: nil) {
            BookshelfPreviewCoordinator.notifyLegadoShelfEvent("addBookShelf", for: created, in: modelContext)
            refreshCachedLookup()
            return created
        }
        return nil
    }

    func syncMetadataIfNeeded(_ book: Book) {
        var didMutate = false
        let targetType = resolvedTargetSourceType
        if targetType != book.sourceType && targetType != .legadoSource {
            book.sourceType = targetType
            didMutate = true
        }
        if book.sourceType == .legadoSource && resolvedTargetSourceType != .legadoSource {
            book.sourceType = resolvedTargetSourceType
            didMutate = true
        }
        if book.tocURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !activeResult.tocURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            book.tocURL = activeResult.tocURL
            didMutate = true
        }
        if book.author.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !activeResult.author.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            book.author = activeResult.author
            didMutate = true
        }
        let persistedIntro = BookDetailUseWebIntroHelper.plainText(from: activeResult.intro)
        if book.intro.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !persistedIntro.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            book.intro = persistedIntro
            didMutate = true
        }
        if (book.coverRemoteURL?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true),
           let cover = activeResult.coverURL,
           !cover.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            book.coverRemoteURL = cover
            didMutate = true
        }
        if book.chapters.isEmpty && !chapters.isEmpty {
            attachChapters(chapters, to: book)
        } else if didMutate {
            try? modelContext.save()
        }
    }

    func createBookRecord(isPreviewOnly: Bool?) -> Book? {
        let book = Book(
            title: activeResult.title,
            author: activeResult.author,
            intro: BookDetailUseWebIntroHelper.plainText(from: activeResult.intro),
            sourceType: resolvedTargetSourceType,
            sourceIdentifier: activeResult.sourceIdentifier,
            bookURL: activeResult.bookURL,
            tocURL: activeResult.tocURL,
            coverRemoteURL: activeResult.coverURL,
            totalChapters: chapters.count,
            isPreviewOnly: isPreviewOnly
        )
        modelContext.insert(book)
        for meta in chapters {
            let chapter = Chapter(
                index: meta.index,
                title: meta.title,
                url: meta.url,
                byteOffset: meta.byteOffset,
                byteLength: meta.byteLength,
                book: book
            )
            modelContext.insert(chapter)
        }
        do {
            try modelContext.save()
            return book
        } catch {
            modelContext.delete(book)
            shelfFeedback = "打开书籍失败：\(error.localizedDescription)"
            return nil
        }
    }

    func attachChapters(_ metas: [ChapterMeta], to book: Book) {
        for meta in metas {
            let chapter = Chapter(
                index: meta.index,
                title: meta.title,
                url: meta.url,
                byteOffset: meta.byteOffset,
                byteLength: meta.byteLength,
                book: book
            )
            modelContext.insert(chapter)
        }
        book.totalChapters = metas.count
        book.recalculateUnreadChapters()
        try? modelContext.save()
    }

    func executeUseHTMLButtonAction(_ button: BookDetailUseHTMLButton) async {
        guard let source = matchingLegadoSource else { return }
        let bookSnapshot = LegadoJSBookSnapshot(
            name: activeResult.title,
            author: activeResult.author,
            intro: BookDetailUseWebIntroHelper.plainText(from: activeResult.intro),
            bookUrl: activeResult.bookURL,
            tocUrl: activeResult.tocURL,
            type: source.bookSourceType
        )
        let config = LegadoJSContextConfig(
            source: source,
            baseUrl: activeResult.bookURL.isEmpty ? source.bookSourceUrl : activeResult.bookURL,
            book: bookSnapshot,
            store: .shared,
            executionTimeout: 30
        )
        let rawLogin = (source.loginUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let prelude: String = {
            if rawLogin.hasPrefix("@js:") { return String(rawLogin.dropFirst(4)) }
            let lower = rawLogin.lowercased()
            if lower.hasPrefix("http://") || lower.hasPrefix("https://") { return "" }
            return rawLogin
        }()
        LegadoUIBridge.shared.dismissToast()
        do {
            let output = try await LegadoJSSandbox.evaluateAsync(
                script: button.script,
                result: "",
                config: config,
                extraPrelude: prelude
            )
            let toast = LegadoUIBridge.shared.toastMessage
            let message = !output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? output
                : (toast ?? "「\(button.title)」已执行")
            if toast != nil { LegadoUIBridge.shared.dismissToast() }
            shelfFeedback = message
            DiscoverExploreCache.shared.invalidate(sourceURL: source.bookSourceUrl)
            await loadChapters(preserveExistingChaptersOnError: true)
        } catch {
            shelfFeedback = "操作失败：\(error.localizedDescription)"
        }
    }
}
