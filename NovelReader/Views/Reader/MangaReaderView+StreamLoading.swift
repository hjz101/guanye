import SwiftData
import SwiftUI

extension MangaReaderView {
    // MARK: - Continuous Stream Loading & Progress Tracking

    func pauseForPrivacyLock() {
        flushPendingProgressSave()
        privacyRequiresReload = true
        resources.pauseForPrivacy()
        _ = loads.begin()
        prefetchTask?.cancel()
        prefetchTask = nil
        pagePrefetchTask?.cancel()
        pagePrefetchTask = nil
        loadingNextChapterIndex = nil
        isLoadingInitial = false
        resetZoom()
    }

    private func beginLoad() -> UUID {
        loadPrivacyGeneration = ttsPlayer.privacyGeneration
        return loads.begin()
    }

    private var hasCurrentPrivacyGeneration: Bool {
        loadPrivacyGeneration == ttsPlayer.privacyGeneration
    }

    func canCommit(epoch: UUID) -> Bool {
        isVisible && !isPrivacyLocked && !privacyRequiresReload && hasCurrentPrivacyGeneration
            && loads.isCurrent(epoch) && !Task.isCancelled
    }

    private func resolveProvider() -> LegadoProvider? {
        let targetURL = book.sourceIdentifier
        guard !targetURL.isEmpty else { return nil }
        var descriptor = FetchDescriptor<BookSourceRecord>(
            predicate: #Predicate { $0.sourceURL == targetURL }
        )
        descriptor.fetchLimit = 1
        guard let rec = (try? modelContext.fetch(descriptor).first),
              let src = rec.parsedSource else {
            return nil
        }
        return LegadoProvider(source: src)
    }

    private func resolveImages(for chapter: ChapterMeta) async throws -> [LegadoProvider.ResolvedMangaImage] {
        try Task.checkCancellation()
        if book.sourceType == .localCBZ {
            let urls = LocalCBZProvider().imageURLs(for: book.id, pageList: chapter.url)
            guard !urls.isEmpty else { throw BookProviderError.parseError("本地漫画图片不存在，请重新导入") }
            return urls.enumerated().map { LegadoProvider.ResolvedMangaImage(index: $0.offset, url: $0.element, headers: [:]) }
        }
        if let cached = MangaImageCache.shared.cachedChapterImages(for: BookDescriptor(book: book), chapter: chapter) { return cached }
        guard let provider = resolveProvider() else { throw BookProviderError.notConfigured("未找到对应的漫画书源") }
        return try await provider.fetchMangaImages(for: BookDescriptor(book: book), chapter: chapter)
    }

    /// Slider requests and native paging both pass through the live privacy/epoch gate.
    func jumpToPage(_ proposed: Double) {
        guard let section = loadedSections.first(where: { $0.chapterIndex == currentChapterIndex }),
              let pageIndex = MangaReaderInteraction.pageIndex(for: proposed, pageCount: section.images.count,
                                                               canCommit: canCommit(epoch: section.epoch)) else { return }
        resetZoom()
        handleTileAppear(section: section, pageIndex: pageIndex)
        scrollTarget = PageTarget(sectionID: section.id, pageIndex: pageIndex)
        scrollRequestToken = UUID()
    }

    func selectPagedTarget(_ target: PageTarget) {
        guard let section = loadedSections.first(where: { $0.id == target.sectionID }),
              section.images.indices.contains(target.pageIndex), canCommit(epoch: section.epoch) else { return }
        pendingVerticalRestoreTarget = nil
        resetZoom()
        handleTileAppear(section: section, pageIndex: target.pageIndex)
    }

    func handleTileAppear(section: LoadedChapterSection, pageIndex: Int) {
        guard canCommit(epoch: section.epoch), section.images.indices.contains(pageIndex),
              loadedSections.contains(where: { $0.id == section.id }) else { return }
        if let pending = pendingVerticalRestoreTarget {
            if pending.sectionID == section.id && pending.pageIndex == pageIndex {
                pendingVerticalRestoreTarget = nil
            } else if pending.sectionID == section.id {
                // Ignore transient initial page-0 appearances while ScrollViewReader is scrolling to saved page
                return
            }
        }
        visiblePageIndex = pageIndex
        visibleChapterTotalPages = section.images.count

        if currentChapterIndex != section.chapterIndex {
            resetZoom()
            currentChapterIndex = section.chapterIndex
            resources.commit(section.images, at: section.chapterIndex)
            persistProgress(chapterIndex: section.chapterIndex, pageIndex: pageIndex, force: true)
        } else {
            persistProgress(chapterIndex: section.chapterIndex, pageIndex: pageIndex, force: false)
        }

        // Continuously prewarm the next 4 pages in the active section for stutter-free scrolling
        if pageIndex + 1 < section.images.count {
            prewarmUpcomingPages(in: section, after: pageIndex, epoch: section.epoch)
        }

        // Seamless infinite scroll: when reaching the last 3 pages of the final loaded chapter,
        // automatically append the next chapter directly into `loadedSections`!
        if section.chapterIndex == loadedSections.last?.chapterIndex,
           pageIndex >= max(0, section.images.count - 3) {
            Task { await appendNextChapterIfNeeded() }
        }
    }

    func flushPendingProgressSave() {
        progressSaveTask?.cancel()
        progressSaveTask = nil
        guard let pending = pendingProgressSave else { return }
        pendingProgressSave = nil
        commitProgressImmediately(chapterIndex: pending.chapterIndex, pageIndex: pending.pageIndex)
    }

    private func persistProgress(chapterIndex: Int, pageIndex: Int = 0, force: Bool = true) {
        guard canCommit(epoch: loads.epoch) else { return }
        let safePage = max(0, pageIndex)
        if force {
            progressSaveTask?.cancel()
            progressSaveTask = nil
            pendingProgressSave = nil
            commitProgressImmediately(chapterIndex: chapterIndex, pageIndex: safePage, force: true)
            return
        }
        let changed = book.currentChapterIndex != chapterIndex
            || book.currentCharOffset != safePage
            || book.unreadUpdateCount > 0
        guard changed else { return }
        pendingProgressSave = (chapterIndex, safePage)
        progressSaveTask?.cancel()
        let epoch = loads.epoch
        progressSaveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled, canCommit(epoch: epoch) else { return }
            flushPendingProgressSave()
        }
    }

    private func commitProgressImmediately(chapterIndex: Int, pageIndex: Int, force: Bool = false) {
        guard book.modelContext != nil, !book.isDeleted else { return }
        let safePage = max(0, pageIndex)
        let changed = force
            || book.currentChapterIndex != chapterIndex
            || book.currentCharOffset != safePage
            || book.unreadUpdateCount > 0
        guard changed else { return }
        book.currentChapterIndex = chapterIndex
        book.currentCharOffset = safePage
        book.lastReadAt = .now
        if book.unreadUpdateCount > 0 { book.unreadUpdateCount = 0 }
        try? modelContext.save()
    }

    func bootstrap() async {
        guard isVisible, !isPrivacyLocked, !privacyRequiresReload, !Task.isCancelled else { return }
        let epoch = beginLoad()
        chapters = book.sortedChapters
        currentChapterIndex = min(max(book.currentChapterIndex, 0), max(0, chapters.count - 1))

        let fetchChapters = chapterResolver ?? resolveProvider().map { provider in
            { (descriptor: BookDescriptor) in try await provider.fetchChapters(for: descriptor) }
        }
        if chapters.isEmpty, let fetchChapters {
            isLoadingInitial = true
            var failed = false
            await loads.load(epoch: epoch, resolve: {
                try await fetchChapters(BookDescriptor(book: book))
            }, success: { metas in
                guard canCommit(epoch: epoch) else { return }
                for m in metas {
                    let ch = Chapter(index: m.index, title: m.title, url: m.url, book: book)
                    modelContext.insert(ch)
                }
                book.totalChapters = metas.count
                try? modelContext.save()
                chapters = book.sortedChapters
                currentChapterIndex = min(max(book.currentChapterIndex, 0), max(0, chapters.count - 1))
            }, failure: { error in
                guard canCommit(epoch: epoch) else { return }
                failed = true
                initialErrorMessage = "目录加载失败：\(error.localizedDescription)"
                isLoadingInitial = false
            })
            guard !failed, canCommit(epoch: epoch) else { return }
        }

        guard canCommit(epoch: epoch) else { return }
        let savedPage = max(0, book.currentCharOffset)
        await resources.bootstrap(at: currentChapterIndex, use: { images in
            let title = chapters.indices.contains(currentChapterIndex) ? chapters[currentChapterIndex].title : book.title
            commitChapter(images, index: currentChapterIndex, title: title, epoch: epoch, initialPageIndex: savedPage)
        }, resolve: {
            await jumpToChapter(currentChapterIndex, initialPageIndex: savedPage)
        })
    }

    /// Resets the continuous stream cleanly to `index` (used on initial open, TOC jump, or HUD prev/next tap).
    func jumpToChapter(_ index: Int, initialPageIndex: Int = 0) async {
        guard isVisible, !isPrivacyLocked, !privacyRequiresReload, !Task.isCancelled else { return }
        flushPendingProgressSave()
        resources.beginChapter()
        let epoch = beginLoad()
        prefetchTask?.cancel()
        prefetchTask = nil
        pagePrefetchTask?.cancel()
        pagePrefetchTask = nil
        loadedSections = []
        loadingNextChapterIndex = nil
        nextChapterError = nil
        initialErrorMessage = nil
        guard chapters.indices.contains(index) else {
            isLoadingInitial = false
            initialErrorMessage = "当前漫画暂无可用章节"
            return
        }
        currentChapterIndex = index
        visiblePageIndex = 0
        resetZoom()
        scrollTarget = nil
        isLoadingInitial = true

        let ch = chapters[index]
        let meta = ch.meta
        await loads.load(epoch: epoch, resolve: {
            try await resolveImages(for: meta)
        }, success: { resolved in
            commitChapter(resolved, index: index, title: ch.title, epoch: epoch, initialPageIndex: initialPageIndex)
        }, failure: { error in
            guard canCommit(epoch: epoch) else { return }
            initialErrorMessage = error.localizedDescription
            isLoadingInitial = false
        })
    }

    private func commitChapter(
        _ images: [LegadoProvider.ResolvedMangaImage],
        index: Int,
        title: String,
        epoch: UUID,
        initialPageIndex: Int = 0
    ) {
        guard canCommit(epoch: epoch) else { return }
        MangaImageCache.shared.register(images, for: book.id)
        resources.commit(images, at: index)
        resetZoom()
        let clampedPage = images.isEmpty ? 0 : min(max(0, initialPageIndex), images.count - 1)
        let section = LoadedChapterSection(epoch: epoch, chapterIndex: index, chapterTitle: title, images: images)
        visiblePageIndex = clampedPage
        loadedSections = [section]
        currentChapterIndex = index
        visibleChapterTotalPages = images.count
        scrollResetToken = UUID()
        if clampedPage > 0 {
            let target = PageTarget(sectionID: section.id, pageIndex: clampedPage)
            pendingVerticalRestoreTarget = target
            scrollTarget = target
            scrollRequestToken = UUID()
        } else {
            pendingVerticalRestoreTarget = nil
            scrollTarget = nil
        }
        isLoadingInitial = false
        persistProgress(chapterIndex: index, pageIndex: clampedPage)
        prewarmImages(Array(images.dropFirst(clampedPage).prefix(4)), epoch: epoch)
    }

    func reloadAfterSourceSwitch() async {
        chapters = book.sortedChapters
        currentChapterIndex = min(max(book.currentChapterIndex, 0), max(0, chapters.count - 1))
        await jumpToChapter(currentChapterIndex, initialPageIndex: 0)
    }

    /// Seamlessly appends the chapter immediately following `loadedSections.last` for uninterrupted vertical scrolling.
    func appendNextChapterIfNeeded() async {
        guard isVisible, !isPrivacyLocked, !privacyRequiresReload, hasCurrentPrivacyGeneration, loadingNextChapterIndex == nil,
              let lastLoaded = loadedSections.last else { return }
        let epoch = loads.epoch
        guard lastLoaded.epoch == epoch, !Task.isCancelled else { return }
        let nextIdx = lastLoaded.chapterIndex + 1
        guard chapters.indices.contains(nextIdx),
              !loadedSections.contains(where: { $0.chapterIndex == nextIdx }) else { return }

        loadingNextChapterIndex = nextIdx
        defer {
            if loads.isCurrent(epoch), loadingNextChapterIndex == nextIdx { loadingNextChapterIndex = nil }
        }
        nextChapterError = nil

        let ch = chapters[nextIdx]
        let meta = ch.meta
        await loads.load(epoch: epoch, resolve: {
            try await resolveImages(for: meta)
        }, success: { resolved in
            guard canCommit(epoch: epoch),
                  loadedSections.last?.id == lastLoaded.id, loadedSections.last?.chapterIndex == nextIdx - 1 else { return }
            if !loadedSections.contains(where: { $0.chapterIndex == nextIdx }) {
                MangaImageCache.shared.register(resolved, for: book.id)
                loadedSections.append(LoadedChapterSection(epoch: epoch, chapterIndex: nextIdx, chapterTitle: ch.title, images: resolved))
                // Cap memory footprint on ultra-long binges by keeping the latest 8 chapters in view hierarchy
                if loadedSections.count > 8 {
                    loadedSections.removeFirst(loadedSections.count - 8)
                }
            }
            loadingNextChapterIndex = nil
            prewarmImages(Array(resolved.prefix(4)), epoch: epoch)
        }, failure: { error in
            guard canCommit(epoch: epoch),
                  loadedSections.last?.id == lastLoaded.id, loadingNextChapterIndex == nextIdx else { return }
            loadingNextChapterIndex = nil
            nextChapterError = (nextIdx, error.localizedDescription)
        })
    }

    private func prewarmImages(_ items: [LegadoProvider.ResolvedMangaImage], epoch: UUID) {
        prefetchTask?.cancel()
        guard !items.isEmpty, canCommit(epoch: epoch) else { return }
        prefetchTask = Task(priority: .utility) {
            await Self.fetchImagesConcurrently(items, maxConcurrency: 3)
        }
    }

    private func prewarmUpcomingPages(in section: LoadedChapterSection, after pageIndex: Int, epoch: UUID) {
        let start = pageIndex + 1
        let end = min(section.images.count, start + 4)
        guard start < end, canCommit(epoch: epoch) else { return }
        let targets = section.images[start..<end].filter { MangaImageCache.shared.memoryImage(for: $0) == nil }
        guard !targets.isEmpty else { return }
        pagePrefetchTask?.cancel()
        pagePrefetchTask = Task(priority: .utility) {
            await Self.fetchImagesConcurrently(targets, maxConcurrency: 3)
        }
    }

    private nonisolated static func fetchImagesConcurrently(
        _ items: [LegadoProvider.ResolvedMangaImage],
        maxConcurrency: Int
    ) async {
        guard !items.isEmpty else { return }
        var cursor = 0
        await withTaskGroup(of: Void.self) { group in
            func enqueueNext() {
                guard cursor < items.count else { return }
                let item = items[cursor]
                cursor += 1
                group.addTask {
                    guard !Task.isCancelled else { return }
                    _ = try? await MangaImageCache.shared.fetchImage(item)
                }
            }
            for _ in 0..<min(maxConcurrency, items.count) {
                enqueueNext()
            }
            while await group.next() != nil {
                if Task.isCancelled {
                    group.cancelAll()
                    break
                }
                enqueueNext()
            }
        }
    }
}
