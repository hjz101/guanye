import PhotosUI
import ImageIO
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct BookshelfView: View {
    @Environment(\.modelContext) var modelContext
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.appPrivacyLocked) var appPrivacyLocked
    @Environment(ReaderSettingsStore.self) var settings
    @Environment(CustomAPIConfigStore.self) var apiConfig
    @Environment(ThemeManager.self) var themeManager
    @Environment(TTSPlayer.self) var ttsPlayer

    @Query(sort: \Book.lastReadAt, order: .reverse)
    private var allStoredBooks: [Book]
    @Query var bookSources: [BookSourceRecord]

    var books: [Book] {
        allStoredBooks.filter(\.isInBookshelf)
    }

    @Namespace var shelfNamespace

    @State var activeBook: Book?
    @State var activeMangaBook: Book?
    @State var activeVideoBook: Book?
    @State var showAudioPlayer = false
    @State var activeZoomSourceID: String = ""
    @State var openingBookRequest: BookOpeningRequest? = nil
    @State var errorMessage: String?
    @State var isProcessingImport = false
    @State var searchText = ""
    @State var showSearchBar = false
    @State var selectedGroup: String = "全部"
    @State var selectedMediaFilter: BookMediaCategory? = nil
    @State var isMediaFilterExpanded = false
    @State var groupingBook: Book?
    @State var repairingBook: Book?
    @State var groupInputText = ""
    @State var updateBanner: String?
    @State var showRadarPanel = false
    @State var updateRadar = BookshelfUpdateRadar.shared
    @State var coverPickingBook: Book?
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State var showCoverPicker = false
    @State var isBatchEditing = false
    @State var selectedBookIDs: Set<UUID> = []
    @State var showBatchGroupAlert = false
    @State var batchGroupInput = ""
    @State var showBatchDeleteConfirm = false
    @State private var widgetPublisher = ReadingWidgetSnapshotPublisher()
    struct ExportedFileItem: Identifiable, Equatable {
        let id = UUID()
        let url: URL
    }

    @State var exportedFileItem: ExportedFileItem?
    @State var isExportingBook = false
    /// Persisted so the legacy-delta migration runs once per install, not once per launch.
    @AppStorage("bookshelf.didRecomputeUnreadChapters") private var didRecomputeUnreadChapters = false

    init(initialExportURL: URL? = nil, updateRadar: BookshelfUpdateRadar = .shared) {
        _exportedFileItem = State(initialValue: initialExportURL.map { ExportedFileItem(url: $0) })
        _updateRadar = State(initialValue: updateRadar)
    }

    var isRadarVisible: Bool {
        showRadarPanel || updateRadar.isRunning || !updateRadar.entries.isEmpty
    }

    func closeRadarPanel() {
        withAnimation(AppMotion.snappy) {
            showRadarPanel = false
            updateRadar.dismiss()
        }
    }

    var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var availableGroups: [String] {
        var result = ["全部"]
        if books.contains(where: \.isPinned) {
            result.append("已置顶")
        }
        let custom = Set(books.map { $0.shelfGroup.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        result.append(contentsOf: custom.sorted())
        return result
    }

    private func sortedBooks(_ source: [Book]) -> [Book] {
        source.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
            switch settings.shelfSortOrder {
            case .recentRead:
                return lhs.lastReadAt > rhs.lastReadAt
            case .recentUpdate:
                return Book.recentlyUpdatedBefore(lhs, rhs)
            case .addedAt:
                return lhs.addedAt > rhs.addedAt
            case .title:
                return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
            }
        }
    }

    /// Unsorted group + search match set used for O(N) category counts without redundant sorting.
    private var unsortedBaseFilteredBooks: [Book] {
        let byGroup: [Book]
        if selectedGroup == "全部" {
            byGroup = books
        } else if selectedGroup == "已置顶" {
            byGroup = books.filter(\.isPinned)
        } else {
            byGroup = books.filter { $0.shelfGroup.trimmingCharacters(in: .whitespacesAndNewlines) == selectedGroup }
        }

        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return byGroup }
        return byGroup.filter {
            $0.title.localizedCaseInsensitiveContains(query) ||
            $0.author.localizedCaseInsensitiveContains(query)
        }
    }

    var filteredBooks: [Book] {
        let base = unsortedBaseFilteredBooks
        let matched = selectedMediaFilter.map { filter in
            base.filter { $0.resolvedMediaCategory == filter }
        } ?? base
        return sortedBooks(matched)
    }

    func mediaCount(for category: BookMediaCategory?) -> Int {
        let base = unsortedBaseFilteredBooks
        guard let category else { return base.count }
        return base.reduce(0) { $0 + ($1.resolvedMediaCategory == category ? 1 : 0) }
    }

    private var supportedImportTypes: [UTType] {
        var types: [UTType] = [.plainText]
        if let epub = UTType(filenameExtension: "epub") {
            types.append(epub)
        }
        return types
    }

    var body: some View {
        NavigationStack {
            ZStack {
                StudyCanvasBackgroundView(palette: palette).ignoresSafeArea()

                if books.isEmpty {
                    emptyStudyView
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            studyHeader

                            if isRadarVisible {
                                updateRadarCard
                                    .transition(.opacity.combined(with: .move(edge: .top)))
                            }

                            if let updateBanner {
                                HStack(spacing: 8) {
                                    Image(systemName: "sparkles")
                                        .font(.caption)
                                        .foregroundStyle(palette.accent)
                                    Text(updateBanner)
                                        .font(.caption)
                                        .foregroundStyle(palette.inkSecondary)
                                    Spacer()
                                    Button {
                                        self.updateBanner = nil
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.caption2)
                                            .foregroundStyle(palette.inkMuted)
                                    }
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .groupedStudyCard(palette, cornerRadius: 14)
                                .transition(.move(edge: .top).combined(with: .opacity))
                            }

                            if showSearchBar {
                                searchField
                                    .transition(.move(edge: .top).combined(with: .opacity))
                            }

                            let displayedBooks = filteredBooks

                            if isBatchEditing {
                                batchEditToolbar(books: displayedBooks)
                                    .transition(.move(edge: .top).combined(with: .opacity))
                            }

                            if settings.shelfLayoutMode == .spine3D && !isBatchEditing {
                                Group {
                                    if displayedBooks.isEmpty {
                                        emptyFilteredShelfView
                                    } else {
                                        Bookshelf3DSpineCarouselView(
                                            books: displayedBooks,
                                            palette: palette,
                                            shelfNamespace: shelfNamespace,
                                            openingBookID: openingBookRequest?.book.id,
                                            onOpenBook: { book in
                                                openBook(book, zoomSourceID: "spine-\(book.id)")
                                            },
                                            contextMenuBuilder: { book in
                                                bookContextMenu(for: book)
                                            }
                                        )

                                        VStack(alignment: .leading, spacing: 10) {
                                            HStack(spacing: 8) {
                                                Text("02 / ARCHIVE INDEX")
                                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                                    .tracking(1.1)
                                                    .foregroundStyle(palette.inkMuted)
                                                Rectangle()
                                                    .fill(palette.cardBorder.opacity(0.6))
                                                    .frame(height: 0.7)
                                            }
                                            woodenShelfGrid(books: displayedBooks)
                                        }
                                        .padding(.top, 4)
                                    }
                                }
                                .transition(.opacity.combined(with: .scale(scale: 0.985)))
                            } else {
                                Group {
                                    if !isBatchEditing, searchText.isEmpty, selectedGroup == "全部", selectedMediaFilter == nil, let heroBook = displayedBooks.first {
                                        heroReadingCard(book: heroBook)
                                    }

                                    if settings.shelfLayoutMode == .list && !isBatchEditing {
                                        linenListSection(books: displayedBooks)
                                    } else {
                                        woodenShelfGrid(books: displayedBooks)
                                    }
                                }
                                .transition(.opacity.combined(with: .scale(scale: 0.985)))
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 8)
                        .padding(.bottom, 32)
                    }
                    .trackDockScrollCollapse()
                    .animation(AppMotion.snappy, value: isRadarVisible)
                    .animation(AppMotion.snappy, value: showSearchBar)
                    .animation(AppMotion.snappy, value: isBatchEditing)
                    .animation(AppMotion.snappy, value: updateBanner != nil)
                    .animation(AppMotion.fluid, value: settings.shelfLayoutMode)
                    .animation(AppMotion.snappy, value: selectedGroup)
                    .animation(AppMotion.snappy, value: selectedMediaFilter)
                    .animation(AppMotion.snappy, value: settings.shelfSortOrder)
                    .refreshable {
                        await checkOnlineBooksForUpdates()
                    }
                }
            }
            .overlay {
                if let request = openingBookRequest {
                    BookOpenTransitionOverlay(
                        request: request,
                        paperBackground: settings.effectiveBackgroundColor,
                        paperInk: settings.effectiveTextColor,
                        palette: palette,
                        onPresentReader: {
                            var tx = Transaction()
                            tx.disablesAnimations = true
                            withTransaction(tx) {
                                activeZoomSourceID = request.zoomSourceID
                                if request.isManga {
                                    activeMangaBook = request.book
                                } else {
                                    activeBook = request.book
                                }
                            }
                        },
                        onComplete: {
                            if openingBookRequest?.id == request.id {
                                openingBookRequest = nil
                            }
                        }
                    )
                    .zIndex(999)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .photosPicker(isPresented: $showCoverPicker, selection: $selectedPhotoItem, matching: .images)
            .onChange(of: selectedPhotoItem) { _, newItem in
                guard let newItem, let targetBook = coverPickingBook else { return }
                let targetBookID = targetBook.id
                let oldRel = targetBook.coverLocalPath
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self),
                       let jpeg = await Task.detached(priority: .userInitiated, operation: {
                           Self.downsampledCoverJPEG(from: data, maxPixelSize: 900)
                       }).value,
                       let relPath = try? LocalFileStorage.saveCustomCover(jpeg, for: targetBookID) {
                        if let oldRel {
                            LocalCoverImageCache.invalidate(bookID: targetBookID, relativePath: oldRel)
                        }
                        LocalCoverImageCache.invalidate(bookID: targetBookID, relativePath: relPath)
                        targetBook.coverLocalPath = relPath
                        try? modelContext.save()
                    }
                    selectedPhotoItem = nil
                    coverPickingBook = nil
                }
            }
            .fullScreenCover(item: $activeBook) { book in
                ReaderView(book: book)
                .id(book.id)
                    .navigationTransition(.zoom(sourceID: activeZoomSourceID.isEmpty ? "hero-\(book.id)" : activeZoomSourceID, in: shelfNamespace))
                    .onAppear {
                        book.recalculateUnreadChapters()
                        try? modelContext.save()
                    }
            }
            .fullScreenCover(isPresented: $showAudioPlayer) {
                AudiobookPlayerView {
                    showAudioPlayer = false
                }
            }
            .fullScreenCover(item: $activeMangaBook) { book in
                MangaReaderView(book: book)
                    .id(book.id)
                    .navigationTransition(.zoom(sourceID: activeZoomSourceID.isEmpty ? "hero-\(book.id)" : activeZoomSourceID, in: shelfNamespace))
            }
            .fullScreenCover(item: $activeVideoBook) { book in
                VideoPlayerView(book: book)
                    .id(book.id)
                    .navigationTransition(.zoom(sourceID: activeZoomSourceID.isEmpty ? "hero-\(book.id)" : activeZoomSourceID, in: shelfNamespace))
            }
            .sheet(item: $exportedFileItem) { item in
                BookExportShareSheet(url: item.url) {
                    if exportedFileItem?.id == item.id { exportedFileItem = nil }
                }
            }
            .sheet(item: $repairingBook) { book in
                TXTTOCRepairView(book: book)
            }
            .onChange(of: exportedFileItem) { previous, current in
                if let previous, previous.id != current?.id {
                    BookExportService.cleanupExportedFile(at: previous.url)
                }
            }
            .modifier(ReadingWidgetSnapshotModifier(
                books: books,
                publisher: widgetPublisher,
                redactForPrivacyLock: settings.appLockEnabled
            ))
            .onChange(of: appPrivacyLocked, initial: true) { _, locked in
                updateRadar.setPrivacyLocked(locked)
            }
            .onChange(of: ttsPlayer.privacyGeneration) { _, _ in
                if ttsPlayer.isPrivacyLocked { updateRadar.cancel() }
            }
            .task(id: appPrivacyLocked) {
                // One-time migration: older builds stored a delta, not a high-water mark. Doing
                // this in `.task` keeps the write out of the first `body` evaluation.
                guard !didRecomputeUnreadChapters, !appPrivacyLocked else { return }
                didRecomputeUnreadChapters = true
                for book in books { book.recalculateUnreadChapters() }
                try? modelContext.save()
            }
            .overlay {
                if isProcessingImport {
                    AppLoadingIndicator(text: "正在装帧入架…")
                        .padding(.horizontal, 24)
                        .padding(.vertical, 20)
                        .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
            }
            .alert("导入失败", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("好", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
            .alert("设置书架分组", isPresented: Binding(
                get: { groupingBook != nil },
                set: { if !$0 { groupingBook = nil } }
            )) {
                TextField("输入分组名（留空清除分组）", text: $groupInputText)
                Button("取消", role: .cancel) { groupingBook = nil }
                Button("保存") {
                    if let target = groupingBook {
                        target.shelfGroup = groupInputText.trimmingCharacters(in: .whitespacesAndNewlines)
                        try? modelContext.save()
                    }
                    groupingBook = nil
                }
            } message: {
                Text("为《\(groupingBook?.title ?? "")》指定书架分组")
            }
            .alert("批量移入分组", isPresented: $showBatchGroupAlert) {
                TextField("输入分组名（留空清除分组）", text: $batchGroupInput)
                Button("取消", role: .cancel) {}
                Button("应用") {
                    applyBatchGroup(batchGroupInput.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            } message: {
                Text("为已选中的 \(selectedBookIDs.count) 本藏书设置书架分组")
            }
            .confirmationDialog(
                "确定将选中的 \(selectedBookIDs.count) 本书移出书架？",
                isPresented: $showBatchDeleteConfirm,
                titleVisibility: .visible
            ) {
                Button("移出 \(selectedBookIDs.count) 本书", role: .destructive) {
                    deleteSelectedBooks()
                }
                Button("取消", role: .cancel) {}
            }
        }
    }

    nonisolated static func downsampledCoverJPEG(from data: Data, maxPixelSize: CGFloat = 900) -> Data? {
        if let source = CGImageSourceCreateWithData(data as CFData, nil) {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                kCGImageSourceShouldCacheImmediately: true
            ]
            if let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                return UIImage(cgImage: cg).jpegData(compressionQuality: 0.82)
            }
        }
        return UIImage(data: data)?.jpegData(compressionQuality: 0.82)
    }
}
