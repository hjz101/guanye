import SwiftData
import SwiftUI
import UniformTypeIdentifiers

extension BookshelfView {
    func openBook(_ book: Book, zoomSourceID: String) {
        let firstChapterURL = book.sortedChapters.first?.url ?? ""
        let isAudio = book.isAudioBook
            || LegadoProvider.isAudioBookURL(book.bookURL)
            || LegadoProvider.isAudioBookURL(book.tocURL)
            || LegadoProvider.isAudioBookURL(firstChapterURL)
        let isManga = !isAudio && (
            book.isMangaBook
                || LegadoProvider.isMangaBookURL(book.bookURL)
                || LegadoProvider.isMangaBookURL(book.tocURL)
                || LegadoProvider.isMangaBookURL(firstChapterURL)
        )
        let isVideo = !isAudio && !isManga && (
            book.isVideoBook
                || LegadoProvider.isVideoBookURL(book.bookURL)
                || LegadoProvider.isVideoBookURL(book.tocURL)
                || LegadoProvider.isVideoBookURL(firstChapterURL)
        )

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
            showAudioPlayer = true
        } else if isManga {
            if !book.isMangaBook {
                book.sourceType = .legadoManga
                try? modelContext.save()
            }
            activeMangaBook = book
        } else if isVideo {
            if !book.isVideoBook {
                book.sourceType = .legadoVideo
                try? modelContext.save()
            }
            activeVideoBook = book
        } else {
            activeZoomSourceID = zoomSourceID
            activeBook = book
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

                for url in docURLs {
                    let ext = url.pathExtension.lowercased()
                    if ext == "json" {
                        errorMessage = "「\(url.lastPathComponent)」是 JSON 文件，导入书源请前往「设置 → 书源 3.0 管理」。"
                        continue
                    }
                    do {
                        let imported = try await Task.detached(priority: .userInitiated) {
                            if ext == "epub" {
                                return try LocalEPUBProvider().importFile(from: url)
                            } else {
                                return try LocalTXTProvider().importFile(from: url)
                            }
                        }.value
                        persistImportedLocalBook(imported, fileName: url.lastPathComponent)
                    } catch {
                        errorMessage = "\(url.lastPathComponent)：\(error.localizedDescription)"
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
        do {
            if asEPUB {
                var coverData: Data? = nil
                if let relPath = book.coverLocalPath {
                    let coverURL = LocalFileStorage.booksRootDirectory
                        .appendingPathComponent(book.id.uuidString, isDirectory: true)
                        .appendingPathComponent(relPath)
                    coverData = try? Data(contentsOf: coverURL)
                }
                let url = try BookExportService.exportEPUB(
                    title: book.title,
                    author: book.author,
                    intro: book.intro,
                    chapters: chapters,
                    coverJPEGData: coverData
                )
                exportedFileItem = ExportedFileItem(url: url)
            } else {
                let url = try BookExportService.exportTXT(
                    title: book.title,
                    author: book.author,
                    intro: book.intro,
                    chapters: chapters
                )
                exportedFileItem = ExportedFileItem(url: url)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteBook(_ book: Book) {
        if book.sourceType == .localTXT || book.sourceType == .localEPUB || book.sourceType == .localAudio || book.coverLocalPath != nil {
            LocalFileStorage.deleteBookFiles(for: book.id)
        }
        if book.sourceType == .legadoAudio {
            AudioEpisodeCache.shared.clearCache(for: book.id)
        }
        try? BookCharacterStore.deleteAll(bookID: book.id, in: modelContext)
        modelContext.delete(book)
        try? modelContext.save()
    }

    func checkOnlineBooksForUpdates() async {
        guard !appPrivacyLocked, !ttsPlayer.isPrivacyLocked else { return }
        let jobs = BookshelfUpdateRadar.jobs(books: books, sources: bookSources, api: apiConfig.snapshot)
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
