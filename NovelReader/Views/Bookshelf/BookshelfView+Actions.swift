import SwiftData
import SwiftUI
import UniformTypeIdentifiers

extension BookshelfView {
    /// Session cache avoiding repeated synchronous SQLite `Chapter` & `BookSourceRecord` fetches
    /// on the touch frame when opening `.legadoSource` novels.
    @MainActor
    private static var openBookMediaCache: [String: BookMediaCategory] = [:]

    private func resolveOpenMediaCategory(for book: Book) -> BookMediaCategory {
        if book.isAudioBook { return .audio }
        if book.isMangaBook { return .manga }
        if book.isVideoBook { return .video }
        guard book.sourceType.isLegadoBacked else { return .novel }

        let cacheKey = "\(book.id.uuidString)|\(book.sourceTypeRaw)|\(book.sourceIdentifier)|\(book.totalChapters)"
        if let cached = Self.openBookMediaCache[cacheKey] {
            return cached
        }

        let urlCategory = book.resolvedMediaCategory
        if urlCategory != .novel {
            Self.openBookMediaCache[cacheKey] = urlCategory
            return urlCategory
        }

        let bookID = book.id
        var descriptor = FetchDescriptor<Chapter>(
            predicate: #Predicate<Chapter> { $0.book?.id == bookID },
            sortBy: [SortDescriptor(\.index)]
        )
        descriptor.fetchLimit = 1
        let firstChapterURL = (try? modelContext.fetch(descriptor).first)?.url ?? ""

        let resolved: BookMediaCategory
        if LegadoProvider.isAudioBookURL(firstChapterURL) {
            resolved = .audio
        } else if LegadoProvider.isMangaBookURL(firstChapterURL) {
            resolved = .manga
        } else if LegadoProvider.isVideoBookURL(firstChapterURL) {
            resolved = .video
        } else if book.sourceType == .legadoSource, !book.sourceIdentifier.isEmpty {
            let sourceURL = book.sourceIdentifier
            let query = FetchDescriptor<BookSourceRecord>(predicate: #Predicate { $0.sourceURL == sourceURL })
            let isVideoSource = (try? modelContext.fetch(query).first)?.parsedSource?.isVideoSource == true
            resolved = isVideoSource ? .video : .novel
        } else {
            resolved = .novel
        }

        if Self.openBookMediaCache.count > 256 {
            Self.openBookMediaCache.removeAll(keepingCapacity: true)
        }
        Self.openBookMediaCache[cacheKey] = resolved
        return resolved
    }

    func openBook(_ book: Book, zoomSourceID: String) {
        let media = resolveOpenMediaCategory(for: book)
        let isAudio = (media == .audio)
        let isManga = (media == .manga)
        let isVideo = (media == .video)

        if isAudio {
            if !book.isAudioBook {
                book.sourceType = .legadoAudio
                try? modelContext.save()
            }
            if book.unreadUpdateCount > 0 {
                book.unreadUpdateCount = 0
                try? modelContext.save()
            }
            ttsPlayer.startAudioBook(
                book: book,
                modelContext: modelContext,
                settings: settings,
                apiConfig: apiConfig.snapshot
            )
            activeZoomSourceID = zoomSourceID
            showAudioPlayer = true
        } else if isManga {
            guard !bookTransitionStore.isTransitionActive else { return }
            if !book.isMangaBook {
                book.sourceType = .legadoManga
                try? modelContext.save()
            }
            if UIAccessibility.isReduceMotionEnabled {
                activeZoomSourceID = zoomSourceID
                activeMangaBook = book
            } else {
                bookTransitionStore.startOpening(
                    book: book,
                    zoomSourceID: zoomSourceID,
                    isManga: true,
                    from3DSpine: zoomSourceID.hasPrefix("spine-")
                ) {
                    var tx = Transaction()
                    tx.disablesAnimations = true
                    withTransaction(tx) {
                        activeZoomSourceID = zoomSourceID
                        activeMangaBook = book
                    }
                }
            }
        } else if isVideo {
            if !book.isVideoBook {
                book.sourceType = .legadoVideo
                try? modelContext.save()
            }
            activeZoomSourceID = zoomSourceID
            activeVideoBook = book
        } else {
            guard !bookTransitionStore.isTransitionActive else { return }
            if UIAccessibility.isReduceMotionEnabled {
                activeZoomSourceID = zoomSourceID
                activeBook = book
            } else {
                bookTransitionStore.startOpening(
                    book: book,
                    zoomSourceID: zoomSourceID,
                    isManga: false,
                    from3DSpine: zoomSourceID.hasPrefix("spine-")
                ) {
                    var tx = Transaction()
                    tx.disablesAnimations = true
                    withTransaction(tx) {
                        activeZoomSourceID = zoomSourceID
                        activeBook = book
                    }
                }
            }
        }
    }

    func closeBookWithAnimation(_ book: Book, isManga: Bool) {
        if UIAccessibility.isReduceMotionEnabled || book.isDeleted || book.modelContext == nil {
            if isManga {
                activeMangaBook = nil
            } else {
                activeBook = nil
            }
            return
        }
        bookTransitionStore.startClosing(
            book: book,
            zoomSourceID: activeZoomSourceID,
            isManga: isManga,
            to3DSpine: activeZoomSourceID.hasPrefix("spine-")
        ) {
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                if isManga {
                    activeMangaBook = nil
                } else {
                    activeBook = nil
                }
            }
        }
    }

    // MARK: - Import & Delete

    func presentBookFilePicker() {
        SystemFilePicker.present(contentTypes: [.item], allowsMultipleSelection: true) { urls in
            handleFileImport(.success(urls))
        }
    }

    private func handleFileImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            errorMessage = error.localizedDescription
        case .success(let urls):
            guard !urls.isEmpty else { return }
            isProcessingImport = true
            Task {
                defer { isProcessingImport = false }

                let audioURLs = urls.filter { LocalAudioProvider.isSupportedAudioURL($0) }
                let docURLs = urls.filter { !LocalAudioProvider.isSupportedAudioURL($0) }

                if !audioURLs.isEmpty {
                    do {
                        let imported = try await LocalAudioProvider().importAudioFiles(from: audioURLs)
                        persistImportedLocalBook(imported, fileName: audioURLs.first?.lastPathComponent ?? "")
                    } catch {
                        errorMessage = "有声书导入失败：\(error.localizedDescription)"
                    }
                }

                var importedBooksTotal = 0
                for url in docURLs {
                    do {
                        let prepared = try await AppFileImport.prepareExternal(url)
                        let outcome = try AppFileImport.commitPreparedExternal(
                            prepared,
                            originalURL: url,
                            themeManager: themeManager,
                            settings: settings,
                            modelContext: modelContext
                        )
                        importedBooksTotal += outcome.importedBooksCount
                        if outcome.importedBooksCount == 0 {
                            LegadoUIBridge.shared.showToast(outcome.message, long: true)
                        }
                    } catch {
                        errorMessage = "\(url.lastPathComponent)：\(error.localizedDescription)"
                    }
                }
                if importedBooksTotal > 0 {
                    let missingCount = books.filter { BookCoverStudioService.isMissingCover($0) }.count
                    if missingCount > 0 {
                        updateBanner = "已导入书籍（\(missingCount) 本暂无封面），可在右上角「··· → 一键补齐无封面书籍」补图"
                    }
                }
            }
        }
    }

    private func persistImportedLocalBook(_ imported: ImportedLocalBook, fileName: String) {
        let book = Book(
            id: imported.bookID,
            title: imported.title,
            author: imported.author,
            intro: imported.intro,
            sourceType: imported.sourceType,
            sourceIdentifier: imported.bookID.uuidString,
            bookURL: fileName,
            coverLocalPath: imported.coverLocalPath,
            totalChapters: imported.chapters.count
        )
        modelContext.insert(book)

        for meta in imported.chapters {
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
        try? modelContext.save()
    }

    func exportBook(_ book: Book, asEPUB: Bool) async {
        guard !isExportingBook else { return }
        isExportingBook = true
        defer { isExportingBook = false }
        let chapters = await BookExportService.collectChapters(for: book)
        let title = book.title
        let author = book.author
        let intro = book.intro
        let bookID = book.id
        let coverRelPath = book.coverLocalPath
        do {
            let url = try await Task.detached(priority: .userInitiated) { () throws -> URL in
                if asEPUB {
                    var coverData: Data? = nil
                    if let relPath = coverRelPath {
                        let coverURL = LocalFileStorage.booksRootDirectory
                            .appendingPathComponent(bookID.uuidString, isDirectory: true)
                            .appendingPathComponent(relPath)
                        coverData = try? Data(contentsOf: coverURL)
                    }
                    return try BookExportService.exportEPUB(
                        title: title,
                        author: author,
                        intro: intro,
                        chapters: chapters,
                        coverJPEGData: coverData
                    )
                } else {
                    return try BookExportService.exportTXT(
                        title: title,
                        author: author,
                        intro: intro,
                        chapters: chapters
                    )
                }
            }.value
            sheetRouter.present(.exportedFile(ExportedFileItem(url: url)))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteBook(_ book: Book) {
        deleteBooks([book])
    }

    func deleteBooks(_ targets: [Book]) {
        guard !targets.isEmpty else { return }
        let targetIDs = Set(targets.map(\.id))
        if let activeID = ttsPlayer.activeBook?.id, targetIDs.contains(activeID) {
            ttsPlayer.stop()
        }
        var deletedArtifacts: [(bookID: UUID, characterIDs: [UUID], noteIDs: [UUID])] = []
        for book in targets {
            if book.isInBookshelf {
                BookshelfPreviewCoordinator.notifyLegadoShelfEvent("delBookShelf", for: book, in: modelContext)
            }
            let bookID = book.id
            OfflineDownloadManager.shared.cancelDownloads(for: bookID)
            let charIDs = ((try? modelContext.fetch(FetchDescriptor<BookCharacterEntry>(predicate: #Predicate { $0.bookID == bookID }))) ?? []).map(\.id)
            var noteIDs: [UUID] = []
            try? BookCharacterStore.deleteAll(bookID: bookID, in: modelContext)
            if let notes = try? modelContext.fetch(FetchDescriptor<LocalReaderNote>(predicate: #Predicate { $0.bookID == bookID })) {
                noteIDs = notes.map(\.id)
                for note in notes { modelContext.delete(note) }
            }
            deletedArtifacts.append((bookID: bookID, characterIDs: charIDs, noteIDs: noteIDs))
            if let recoveries = try? modelContext.fetch(FetchDescriptor<PendingTXTRecovery>(predicate: #Predicate { $0.bookID == bookID })) {
                for recovery in recoveries { modelContext.delete(recovery) }
            }
            modelContext.delete(book)
        }
        do {
            try modelContext.save()
        } catch {
            AppDiagnosticLog.shared.error(.app, "删书保存数据库失败：\(error.localizedDescription)")
            return
        }
        let appSupportDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        var reviewEntries = BookReviewMetaStore.shared.entries
        var didMutateReviews = false
        for item in deletedArtifacts {
            let bookID = item.bookID
            RecentBookBridge.clearIfMatching(bookID)
            PrivateBookshelfStore.shared.removeDeletedBook(bookID)
            LocalFileStorage.deleteBookFiles(for: bookID)
            AudioEpisodeCache.shared.clearCache(for: bookID)
            MangaImageCache.shared.clearCache(for: bookID)
            VideoOfflineCacheService.shared.clearCache(for: bookID)
            ChapterDwellHeatStore.shared.removeBook(bookID)
            ChapterStudyNotesStore.shared.removeBook(bookID)
            AICompanionMemoryStore.shared.clearBookMemory(bookID: bookID)
            AICompanionSimulatedCommentsStore.shared.clearBook(bookID: bookID)
            CrossMediaSentenceSyncStore.shared.clearBook(bookID)
            CrossMediaLinkStore.shared.unlink(bookID: bookID)
            ForeshadowingStore.shared.deleteAll(for: bookID)
            for entry in WorldbuildingCodexStore.shared.entries(for: bookID) {
                WorldbuildingCodexStore.shared.delete(id: entry.id)
            }
            TTSMultiCharacterCastStore.shared.clearCast(for: bookID)
            for col in BookCollectionStore.shared.collections(containing: bookID) {
                BookCollectionStore.shared.removeBook(bookID, from: col.id)
            }
            if reviewEntries.removeValue(forKey: bookID.uuidString) != nil {
                didMutateReviews = true
            }
            for nid in item.noteIDs {
                AudioExcerptClipStore.shared.deleteClip(for: nid)
                if let appSupportDir {
                    try? FileManager.default.removeItem(
                        at: appSupportDir.appendingPathComponent("MangaExcerpts/\(nid.uuidString).jpg")
                    )
                }
            }
            for cid in item.characterIDs {
                CharacterAvatarStore.shared.deleteAvatar(for: cid)
            }
            CharacterAvatarStore.shared.clearBookStyleOverride(for: bookID)
            UserDefaults.standard.removeObject(forKey: "video.skipIntro.\(bookID.uuidString)")
            UserDefaults.standard.removeObject(forKey: "video.skipOutro.\(bookID.uuidString)")
            themeManager.bindTheme(nil, for: bookID)
        }
        if didMutateReviews {
            BookReviewMetaStore.shared.replaceAll(reviewEntries)
        }
    }

    func checkOnlineBooksForUpdates() async {
        guard !appPrivacyLocked, !ttsPlayer.isPrivacyLocked else { return }
        let fetchedSources = (try? modelContext.fetch(FetchDescriptor<BookSourceRecord>())) ?? []
        let jobs = BookshelfUpdateRadar.jobs(books: books, sources: fetchedSources, api: apiConfig.snapshot)
        guard !jobs.isEmpty else {
            updateBanner = "书架暂无可用在线小说，请先启用对应书源"
            return
        }
        // The app lock must gate the batch through the coordinator's own check: `setPrivacyLocked(false)`
        // here would clear the only app-lock guard while the shelf may be off-screen.
        updateRadar.start(jobs: jobs, context: modelContext,
            precacheLatestChapter: settings.shelfPrecacheLatestChapter,
            privacyState: { (appPrivacyLocked || ttsPlayer.isPrivacyLocked, ttsPlayer.privacyGeneration) })
        await updateRadar.waitForCompletion()
    }
}

struct BookExportShareSheet: UIViewControllerRepresentable {
    let url: URL
    let onComplete: () -> Void

    @MainActor final class Coordinator {
        let url: URL
        let onComplete: () -> Void
        private var finished = false
        init(url: URL, onComplete: @escaping () -> Void) {
            self.url = url
            self.onComplete = onComplete
        }
        func finish(updatePresentation: Bool) {
            guard !finished else { return }
            finished = true
            BookExportService.cleanupExportedFile(at: url)
            if updatePresentation { onComplete() }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(url: url, onComplete: onComplete) }

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let vc = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        let coordinator = context.coordinator
        vc.completionWithItemsHandler = { _, _, _, _ in
            coordinator.finish(updatePresentation: true)
        }
        return vc
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}

    static func dismantleUIViewController(_ controller: UIActivityViewController, coordinator: Coordinator) {
        controller.completionWithItemsHandler = nil
        coordinator.finish(updatePresentation: false)
    }
}
