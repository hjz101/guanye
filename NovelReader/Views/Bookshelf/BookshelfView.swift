import PhotosUI
import ImageIO
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct BookshelfView: View {
    @Environment(\.modelContext) var modelContext
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.appPrivacyLocked) var appPrivacyLocked
    @Environment(\.openWindow) var openWindow
    @Environment(ReaderSettingsStore.self) var settings
    @Environment(CustomAPIConfigStore.self) var apiConfig
    @Environment(ThemeManager.self) var themeManager
    @Environment(TTSPlayer.self) var ttsPlayer

    @Query(sort: \Book.lastReadAt, order: .reverse)
    private var allStoredBooks: [Book]

    var books: [Book] {
        allStoredBooks.filter { $0.isInBookshelf && !privateShelfStore.isPrivate($0.id) }
    }

    var privateBooks: [Book] {
        allStoredBooks.filter { $0.isInBookshelf && privateShelfStore.isPrivate($0.id) }
    }

    @Namespace var shelfNamespace

    @State var activeBook: Book?
    @State var activeMangaBook: Book?
    @State var activeVideoBook: Book?
    @State var showAudioPlayer = false
    @State var activeZoomSourceID: String = ""
    @State var openingBookRequest: BookOpeningRequest? = nil
    @State var closingBookRequest: BookClosingRequest? = nil
    @State var errorMessage: String?
    @State var isProcessingImport = false
    @State var searchText = ""
    @State var showSearchBar = false
    @State var selectedGroup: String = "全部"
    @State var selectedMediaFilter: BookMediaCategory? = nil
    @State var isMediaFilterExpanded = false
    @State var groupingBook: Book?
    @State var privateShelfStore = PrivateBookshelfStore.shared
    @State var sheetRouter: BookshelfSheetRouter
    @State var jumpToChapterForActiveBook: Int? = nil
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
    @State var containerWidth: CGFloat = 390
    @State private var widgetPublisher = ReadingWidgetSnapshotPublisher()
    struct ExportedFileItem: Identifiable, Equatable {
        let id = UUID()
        let url: URL
    }

    @State var isExportingBook = false
    /// Persisted so the legacy-delta migration runs once per install, not once per launch.
    @AppStorage("bookshelf.didRecomputeUnreadChapters") private var didRecomputeUnreadChapters = false

    init(initialExportURL: URL? = nil, updateRadar: BookshelfUpdateRadar = .shared) {
        _sheetRouter = State(initialValue: BookshelfSheetRouter(initialExportURL: initialExportURL))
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

    struct ShelfDerivedSnapshot {
        let shelfBooks: [Book]
        let availableGroups: [String]
        let baseFilteredCount: Int
        let mediaCounts: [BookMediaCategory: Int]
        let displayedBooks: [Book]

        func mediaCount(for category: BookMediaCategory?) -> Int {
            guard let category else { return baseFilteredCount }
            return mediaCounts[category] ?? 0
        }
    }

    func makeShelfDerivedSnapshot() -> ShelfDerivedSnapshot {
        let shelfBooks = allStoredBooks.filter { $0.isInBookshelf && !privateShelfStore.isPrivate($0.id) }
        var hasPinned = false
        var hasFattenGoalReached = false
        var hasFattening = false
        var hasWantToRead = false
        var hasFinished = false
        var hasMasterpiece = false
        var hasDropped = false
        var hasHiatus = false
        var customGroups = Set<String>()
        let reviewStore = BookReviewMetaStore.shared
        let now = Date()

        for book in shelfBooks {
            if book.isPinned { hasPinned = true }
            if book.isFattenGoalReached { hasFattenGoalReached = true }
            if reviewStore.isHiatus(book: book, now: now) { hasHiatus = true }
            switch book.readingStatus {
            case .fattening: hasFattening = true
            case .wantToRead: hasWantToRead = true
            case .finished: hasFinished = true
            case .masterpiece: hasMasterpiece = true
            case .dropped: hasDropped = true
            case .reading: break
            }
            let trimmedGroup = book.shelfGroup.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedGroup.isEmpty {
                customGroups.insert(trimmedGroup)
            }
        }

        var groups = ["全部"]
        if hasPinned { groups.append("已置顶") }
        if hasMasterpiece { groups.append("封神") }
        if hasFattenGoalReached { groups.append("已肥可宰") }
        if hasFattening { groups.append("养肥池") }
        if hasHiatus { groups.append("断更预警") }
        if hasWantToRead { groups.append("想读") }
        if hasFinished { groups.append("已读完") }
        if hasDropped { groups.append("弃坑") }
        if !customGroups.isEmpty {
            groups.append(contentsOf: customGroups.sorted())
        }

        let effectiveGroup = groups.contains(selectedGroup) ? selectedGroup : "全部"
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasQuery = !query.isEmpty

        var baseFilteredCount = 0
        var mediaCounts: [BookMediaCategory: Int] = [:]
        var matched: [Book] = []
        matched.reserveCapacity(shelfBooks.count)

        for book in shelfBooks {
            let inGroup: Bool
            switch effectiveGroup {
            case "全部": inGroup = true
            case "已置顶": inGroup = book.isPinned
            case "封神": inGroup = (book.readingStatus == .masterpiece)
            case "已肥可宰": inGroup = book.isFattenGoalReached
            case "养肥池": inGroup = (book.readingStatus == .fattening)
            case "断更预警": inGroup = reviewStore.isHiatus(book: book, now: now)
            case "想读": inGroup = (book.readingStatus == .wantToRead)
            case "已读完": inGroup = (book.readingStatus == .finished)
            case "弃坑": inGroup = (book.readingStatus == .dropped)
            default:
                inGroup = (book.shelfGroup.trimmingCharacters(in: .whitespacesAndNewlines) == effectiveGroup)
            }
            guard inGroup else { continue }
            if hasQuery {
                guard book.title.localizedCaseInsensitiveContains(query)
                    || book.author.localizedCaseInsensitiveContains(query) else { continue }
            }
            baseFilteredCount += 1
            let category = book.resolvedMediaCategory
            mediaCounts[category, default: 0] += 1
            if selectedMediaFilter == nil || selectedMediaFilter == category {
                matched.append(book)
            }
        }

        return ShelfDerivedSnapshot(
            shelfBooks: shelfBooks,
            availableGroups: groups,
            baseFilteredCount: baseFilteredCount,
            mediaCounts: mediaCounts,
            displayedBooks: sortedBooks(matched)
        )
    }

    var availableGroups: [String] {
        makeShelfDerivedSnapshot().availableGroups
    }

    private func book(withID id: UUID) -> Book? {
        books.first { $0.id == id }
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

    var filteredBooks: [Book] {
        makeShelfDerivedSnapshot().displayedBooks
    }

    func mediaCount(for category: BookMediaCategory?) -> Int {
        makeShelfDerivedSnapshot().mediaCount(for: category)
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
            // Stack guard: keeps BookshelfView.Body < 8 KB for iOS 1 MB main-thread stack.
            AnyView(bookshelfPresentationsStage)
                .environment(\.presentBookActionSheet) { book in
                    guard !isBatchEditing else { return }
                    sheetRouter.present(.bookActions(book))
                }
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.width
                } action: { newWidth in
                    if newWidth > 0, abs(containerWidth - newWidth) > 2 {
                        containerWidth = newWidth
                    }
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

    private var bookshelfPresentationsStage: some View {
        AnyView(bookshelfCanvasStage)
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
                        if !targetBook.isDeleted, targetBook.modelContext != nil {
                            targetBook.coverLocalPath = relPath
                            try? modelContext.save()
                        }
                    }
                    selectedPhotoItem = nil
                    coverPickingBook = nil
                }
            }
            .fullScreenCover(item: $activeBook, onDismiss: {
                jumpToChapterForActiveBook = nil
            }) { book in
                ReaderView(
                    book: book,
                    jumpToChapterIndex: jumpToChapterForActiveBook,
                    onRequestClose: {
                        closeBookWithAnimation(book, isManga: false)
                    }
                )
                    .id(book.id)
                    .navigationTransition(.zoom(sourceID: activeZoomSourceID.isEmpty ? "hero-\(book.id)" : activeZoomSourceID, in: shelfNamespace))
            }
            .fullScreenCover(isPresented: $showAudioPlayer) {
                AudiobookPlayerView {
                    showAudioPlayer = false
                }
            }
            .fullScreenCover(item: $activeMangaBook) { book in
                MangaReaderView(
                    book: book,
                    onRequestClose: {
                        closeBookWithAnimation(book, isManga: true)
                    }
                )
                    .id(book.id)
                    .navigationTransition(.zoom(sourceID: activeZoomSourceID.isEmpty ? "hero-\(book.id)" : activeZoomSourceID, in: shelfNamespace))
            }
            .fullScreenCover(item: $activeVideoBook) { book in
                VideoPlayerView(book: book)
                    .id(book.id)
                    .navigationTransition(.zoom(sourceID: activeZoomSourceID.isEmpty ? "hero-\(book.id)" : activeZoomSourceID, in: shelfNamespace))
            }
            .sheet(item: $sheetRouter.activeSheet, onDismiss: {
                sheetRouter.handleSheetDismissed()
            }) { route in
                bookshelfSheetContent(for: route)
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
                guard !didRecomputeUnreadChapters, !appPrivacyLocked else { return }
                didRecomputeUnreadChapters = true
                for book in books { book.recalculateUnreadChapters() }
                try? modelContext.save()
            }
            .onReceive(NotificationCenter.default.publisher(for: IPadMenuCommandNotification.importBook)) { _ in
                presentBookFilePicker()
            }
            .onReceive(NotificationCenter.default.publisher(for: IPadMenuCommandNotification.refreshBookshelf)) { _ in
                if !updateRadar.isRunning {
                    withAnimation(AppMotion.snappy) { showRadarPanel = true }
                    Task { await checkOnlineBooksForUpdates() }
                }
            }
    }

    private var bookshelfCanvasStage: some View {
        ZStack {
            StudyCanvasBackgroundView(palette: palette).ignoresSafeArea()

            Group {
                if books.isEmpty {
                    AnyView(emptyStudyView)
                } else {
                    AnyView(bookshelfScrollStage)
                }
            }
            .tabForegroundEntrance(for: .bookshelf)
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
            if let closeRequest = closingBookRequest {
                BookCloseTransitionOverlay(
                    request: closeRequest,
                    paperBackground: settings.effectiveBackgroundColor,
                    paperInk: settings.effectiveTextColor,
                    palette: palette,
                    onDismissReader: {
                        var tx = Transaction()
                        tx.disablesAnimations = true
                        withTransaction(tx) {
                            if closeRequest.isManga {
                                activeMangaBook = nil
                            } else {
                                activeBook = nil
                            }
                        }
                    },
                    onComplete: {
                        if closingBookRequest?.id == closeRequest.id {
                            closingBookRequest = nil
                        }
                    }
                )
                .zIndex(999)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    private var bookshelfScrollStage: some View {
        let snapshot = makeShelfDerivedSnapshot()
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                AnyView(studyHeader(snapshot: snapshot))

                if isRadarVisible {
                    AnyView(updateRadarCard)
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
                    AnyView(searchField)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                if isBatchEditing {
                    AnyView(batchEditToolbar(books: snapshot.displayedBooks))
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                AnyView(bookshelfLayoutContent(snapshot: snapshot))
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
        .animation(AppMotion.fluid, value: settings.shelfShowcaseFullscreen)
        .animation(AppMotion.snappy, value: selectedGroup)
        .animation(AppMotion.snappy, value: selectedMediaFilter)
        .animation(AppMotion.snappy, value: settings.shelfSortOrder)
        .refreshable {
            await checkOnlineBooksForUpdates()
        }
    }

    @ViewBuilder
    private func bookshelfLayoutContent(snapshot: ShelfDerivedSnapshot) -> some View {
        let displayedBooks = snapshot.displayedBooks
        if settings.shelfLayoutMode.isInteractiveShowcase && !isBatchEditing {
            Group {
                if displayedBooks.isEmpty {
                    emptyFilteredShelfView
                } else {
                    interactiveShowcaseView(
                        for: settings.shelfLayoutMode,
                        books: displayedBooks,
                        isFullscreen: settings.shelfShowcaseFullscreen
                    )
                    .padding(.top, settings.shelfShowcaseFullscreen ? 12 : 0)

                    if !settings.shelfShowcaseFullscreen {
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
                            woodenShelfGrid(snapshot: snapshot)
                        }
                        .padding(.top, 4)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                }
            }
            .transition(.opacity.combined(with: .scale(scale: 0.985)))
        } else if settings.shelfLayoutMode == .woodenPlank {
            BookshelfWoodenPlankView(
                books: displayedBooks,
                palette: palette,
                shelfNamespace: shelfNamespace,
                containerWidth: containerWidth,
                isBatchEditing: isBatchEditing,
                selectedBookIDs: selectedBookIDs,
                isRefreshingUpdates: updateRadar.isRunning,
                availableGroups: snapshot.availableGroups,
                selectedGroup: selectedGroup,
                selectedMediaFilter: selectedMediaFilter,
                shelfSortOrder: settings.shelfSortOrder,
                onSelectGroup: { group in
                    withAnimation(.easeInOut(duration: 0.18)) { selectedGroup = group }
                },
                onSelectMediaFilter: { category in
                    withAnimation(.easeInOut(duration: 0.18)) { selectedMediaFilter = category }
                },
                onSelectSortOrder: { order in
                    withAnimation(.easeInOut(duration: 0.18)) { settings.shelfSortOrder = order }
                },
                onRefreshUpdates: {
                    if updateRadar.isRunning {
                        updateRadar.cancel()
                    } else {
                        withAnimation(AppMotion.snappy) { showRadarPanel = true }
                        Task { await checkOnlineBooksForUpdates() }
                    }
                },
                onToggleSelection: { book in toggleBatchSelection(for: book) },
                onOpenBook: { book, sourceID in openBook(book, zoomSourceID: sourceID) },
                contextMenuBuilder: { book in bookContextMenu(for: book) }
            )
            .transition(.opacity.combined(with: .scale(scale: 0.985)))
        } else if settings.shelfLayoutMode == .readingTimeline {
            timelineFilmstripSection(snapshot: snapshot)
                .transition(.opacity.combined(with: .scale(scale: 0.985)))
        } else {
            Group {
                if !isBatchEditing, searchText.isEmpty, selectedGroup == "全部", selectedMediaFilter == nil, let heroBook = displayedBooks.first {
                    heroReadingCard(book: heroBook)
                }

                if settings.shelfLayoutMode == .list && !isBatchEditing {
                    linenListSection(snapshot: snapshot)
                } else {
                    woodenShelfGrid(snapshot: snapshot)
                }
            }
            .transition(.opacity.combined(with: .scale(scale: 0.985)))
        }
    }

    private func toggleShowcaseFullscreen() {
        withAnimation(AppMotion.fluid) {
            settings.shelfShowcaseFullscreen.toggle()
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.55)
    }

    @ViewBuilder
    private func interactiveShowcaseView(
        for mode: BookshelfLayoutMode,
        books displayedBooks: [Book],
        isFullscreen: Bool
    ) -> some View {
        switch mode {
        case .spine3D:
            Bookshelf3DSpineCarouselView(
                books: displayedBooks,
                palette: palette,
                shelfNamespace: shelfNamespace,
                openingBookID: openingBookRequest?.book.id ?? closingBookRequest?.book.id,
                isFullscreen: isFullscreen,
                onToggleFullscreen: toggleShowcaseFullscreen,
                onOpenBook: { book in openBook(book, zoomSourceID: "spine-\(book.id)") },
                contextMenuBuilder: { book in bookContextMenu(for: book) }
            )
        case .kaleidoscope:
            BookshelfKaleidoscopeCarouselView(
                books: displayedBooks,
                palette: palette,
                shelfNamespace: shelfNamespace,
                openingBookID: openingBookRequest?.book.id ?? closingBookRequest?.book.id,
                isFullscreen: isFullscreen,
                onToggleFullscreen: toggleShowcaseFullscreen,
                onOpenBook: { book in openBook(book, zoomSourceID: "kaleidoscope-\(book.id)") },
                contextMenuBuilder: { book in bookContextMenu(for: book) }
            )
        case .vinylCrate:
            BookshelfVinylCrateView(
                books: displayedBooks,
                palette: palette,
                shelfNamespace: shelfNamespace,
                isFullscreen: isFullscreen,
                onToggleFullscreen: toggleShowcaseFullscreen,
                onOpenBook: { book in openBook(book, zoomSourceID: "crate-\(book.id)") },
                contextMenuBuilder: { book in bookContextMenu(for: book) }
            )
        case .deskFlatLay:
            BookshelfDeskFlatLayView(
                books: displayedBooks,
                palette: palette,
                shelfNamespace: shelfNamespace,
                isFullscreen: isFullscreen,
                onToggleFullscreen: toggleShowcaseFullscreen,
                onOpenBook: { book in openBook(book, zoomSourceID: "desk-\(book.id)") },
                contextMenuBuilder: { book in bookContextMenu(for: book) }
            )
        case .coverFlowArc:
            BookshelfCoverFlowArcView(
                books: displayedBooks,
                palette: palette,
                shelfNamespace: shelfNamespace,
                isFullscreen: isFullscreen,
                onToggleFullscreen: toggleShowcaseFullscreen,
                onOpenBook: { book in openBook(book, zoomSourceID: "arc-\(book.id)") },
                contextMenuBuilder: { book in bookContextMenu(for: book) }
            )
        case .indexCardBox:
            BookshelfIndexCardBoxView(
                books: displayedBooks,
                palette: palette,
                shelfNamespace: shelfNamespace,
                isFullscreen: isFullscreen,
                onToggleFullscreen: toggleShowcaseFullscreen,
                onOpenBook: { book in openBook(book, zoomSourceID: "card-\(book.id)") },
                contextMenuBuilder: { book in bookContextMenu(for: book) }
            )
        case .foldingScreen:
            BookshelfFoldingScreenView(
                books: displayedBooks,
                palette: palette,
                shelfNamespace: shelfNamespace,
                isFullscreen: isFullscreen,
                onToggleFullscreen: toggleShowcaseFullscreen,
                onOpenBook: { book in openBook(book, zoomSourceID: "screen-\(book.id)") },
                contextMenuBuilder: { book in bookContextMenu(for: book) }
            )
        case .rotatingTower:
            BookshelfRotatingTowerView(
                books: displayedBooks,
                palette: palette,
                shelfNamespace: shelfNamespace,
                isFullscreen: isFullscreen,
                onToggleFullscreen: toggleShowcaseFullscreen,
                onOpenBook: { book in openBook(book, zoomSourceID: "tower-\(book.id)") },
                contextMenuBuilder: { book in bookContextMenu(for: book) }
            )
        case .orbitalBookshelf:
            BookshelfOrbitalView(
                books: displayedBooks,
                palette: palette,
                shelfNamespace: shelfNamespace,
                isFullscreen: isFullscreen,
                onToggleFullscreen: toggleShowcaseFullscreen,
                onOpenBook: { book in openBook(book, zoomSourceID: "orbit-\(book.id)") },
                contextMenuBuilder: { book in bookContextMenu(for: book) }
            )
        case .woodenPlank, .readingTimeline, .grid, .list:
            EmptyView()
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
