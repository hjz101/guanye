import PhotosUI
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct BookshelfView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPrivacyLocked) private var appPrivacyLocked
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(CustomAPIConfigStore.self) private var apiConfig
    @Environment(ThemeManager.self) private var themeManager
    @Environment(TTSPlayer.self) private var ttsPlayer

    @Query(sort: \Book.lastReadAt, order: .reverse)
    private var books: [Book]
    @Query private var bookSources: [BookSourceRecord]

    @Namespace private var shelfNamespace

    @State private var activeBook: Book?
    @State private var activeMangaBook: Book?
    @State private var activeVideoBook: Book?
    @State private var showAudioPlayer = false
    @State private var activeZoomSourceID: String = ""
    @State private var errorMessage: String?
    @State private var isProcessingImport = false
    @State private var searchText = ""
    @State private var showSearchBar = false
    @State private var selectedGroup: String = "全部"
    @State private var selectedMediaFilter: BookMediaCategory? = nil
    @State private var isMediaFilterExpanded = false
    @State private var groupingBook: Book?
    @State private var repairingBook: Book?
    @State private var groupInputText = ""
    @State private var updateBanner: String?
    @State private var updateRadar = BookshelfUpdateRadar.shared
    @State private var coverPickingBook: Book?
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showCoverPicker = false
    @State private var isBatchEditing = false
    @State private var selectedBookIDs: Set<UUID> = []
    @State private var showBatchGroupAlert = false
    @State private var batchGroupInput = ""
    @State private var showBatchDeleteConfirm = false
    @State private var widgetPublisher = ReadingWidgetSnapshotPublisher()
    private struct ExportedFileItem: Identifiable, Equatable {
        let id = UUID()
        let url: URL
    }

    @State private var exportedFileItem: ExportedFileItem?
    @State private var isExportingBook = false
    /// Persisted so the legacy-delta migration runs once per install, not once per launch.
    @AppStorage("bookshelf.didRecomputeUnreadChapters") private var didRecomputeUnreadChapters = false

    init(initialExportURL: URL? = nil, updateRadar: BookshelfUpdateRadar = .shared) {
        _exportedFileItem = State(initialValue: initialExportURL.map { ExportedFileItem(url: $0) })
        _updateRadar = State(initialValue: updateRadar)
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var availableGroups: [String] {
        var result = ["全部"]
        if books.contains(where: \.isPinned) {
            result.append("已置顶")
        }
        let custom = Set(books.map { $0.shelfGroup.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        result.append(contentsOf: custom.sorted())
        return result
    }

    private var orderedBooks: [Book] {
        books.sorted { lhs, rhs in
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

    private var baseFilteredBooks: [Book] {
        let byGroup: [Book]
        if selectedGroup == "全部" {
            byGroup = orderedBooks
        } else if selectedGroup == "已置顶" {
            byGroup = orderedBooks.filter(\.isPinned)
        } else {
            byGroup = orderedBooks.filter { $0.shelfGroup.trimmingCharacters(in: .whitespacesAndNewlines) == selectedGroup }
        }

        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return byGroup }
        return byGroup.filter {
            $0.title.localizedCaseInsensitiveContains(query) ||
            $0.author.localizedCaseInsensitiveContains(query)
        }
    }

    private var filteredBooks: [Book] {
        guard let selectedMediaFilter else { return baseFilteredBooks }
        return baseFilteredBooks.filter { $0.resolvedMediaCategory == selectedMediaFilter }
    }

    private func mediaCount(for category: BookMediaCategory?) -> Int {
        guard let category else { return baseFilteredBooks.count }
        return baseFilteredBooks.filter { $0.resolvedMediaCategory == category }.count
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
                        VStack(alignment: .leading, spacing: 22) {
                            studyHeader

                            updateRadarCard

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
                                .studyCard(palette, cornerRadius: 14)
                            }

                            if showSearchBar {
                                searchField
                            }

                            if availableGroups.count > 1 {
                                groupFilterStrip
                            }

                            if isBatchEditing {
                                batchEditToolbar
                            }

                            if !isBatchEditing, searchText.isEmpty, selectedGroup == "全部", let heroBook = orderedBooks.first {
                                heroReadingCard(book: heroBook)
                            }

                            if settings.shelfIsGrid {
                                woodenShelfGrid
                            } else {
                                linenListSection
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 8)
                        .padding(.bottom, 32)
                    }
                    .refreshable {
                        await checkOnlineBooksForUpdates()
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .photosPicker(isPresented: $showCoverPicker, selection: $selectedPhotoItem, matching: .images)
            .onChange(of: selectedPhotoItem) { _, newItem in
                guard let newItem, let targetBook = coverPickingBook else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self),
                       let uiImage = UIImage(data: data),
                       let jpeg = uiImage.jpegData(compressionQuality: 0.82),
                       let relPath = try? LocalFileStorage.saveCustomCover(jpeg, for: targetBook.id) {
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
            }
            .fullScreenCover(item: $activeVideoBook) { book in
                VideoPlayerView(book: book)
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
            .modifier(ReadingWidgetSnapshotModifier(books: books, publisher: widgetPublisher))
            .onChange(of: appPrivacyLocked, initial: true) { _, locked in
                updateRadar.setPrivacyLocked(locked)
            }
            .onChange(of: ttsPlayer.privacyGeneration) { _, _ in
                if ttsPlayer.isPrivacyLocked { updateRadar.cancel() }
            }
            .task {
                // One-time migration: older builds stored a delta, not a high-water mark. Doing
                // this in `.task` keeps the write out of the first `body` evaluation.
                guard !didRecomputeUnreadChapters else { return }
                didRecomputeUnreadChapters = true
                guard !appPrivacyLocked else { return }
                for book in books { book.recalculateUnreadChapters() }
                try? modelContext.save()
            }
            .overlay {
                if isProcessingImport {
                    ProgressView("正在装帧入架...")
                        .padding(22)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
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

    // MARK: - Header & Search

    private var updateRadarCard: some View {
        @Bindable var settings = settings
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("追更雷达", systemImage: "dot.radiowaves.left.and.right")
                    .font(.bookSerif(size: 18, weight: .semibold))
                Spacer(minLength: 8)
                Button(updateRadar.isRunning ? "取消检查" : "一键检查") {
                    if updateRadar.isRunning { updateRadar.cancel() }
                    else { Task { await checkOnlineBooksForUpdates() } }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.accent)
                .disabled(appPrivacyLocked || ttsPlayer.isPrivacyLocked)
                .accessibilityIdentifier("bookshelf.updateRadar.check")
            }
            if updateRadar.isRunning {
                HStack(spacing: 8) {
                    ProgressView().tint(palette.accent)
                    Text("正在检查 \(updateRadar.completedCount)/\(updateRadar.entries.count) 本")
                        .font(.system(.caption, design: .monospaced))
                }
                .foregroundStyle(palette.inkSecondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(palette.cardElevated, in: Capsule())
                .accessibilityIdentifier("bookshelf.updateRadar.progress")
            }
            Toggle("自动预缓存最新章", isOn: $settings.shelfPrecacheLatestChapter)
                .font(.caption)
                .tint(palette.accent)
                .disabled(updateRadar.isRunning || appPrivacyLocked || ttsPlayer.isPrivacyLocked)
                .accessibilityIdentifier("bookshelf.updateRadar.precache")
            if !updateRadar.entries.isEmpty {
                Text(updateRadar.summary).font(.caption.monospacedDigit())
                DisclosureGroup("本批详情") {
                    ForEach(updateRadar.entries) { entry in
                        HStack(alignment: .top) {
                            Text(entry.title).font(.bookSerif(size: 14)).lineLimit(2)
                            Spacer(minLength: 8)
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(radarStateLabel(entry.state)).font(.system(.caption, design: .monospaced))
                                if let message = entry.cacheMessage { Text(message).font(.caption2) }
                            }
                            .multilineTextAlignment(.trailing)
                        }
                        .padding(.vertical, 3)
                    }
                }
                .font(.caption)
                .tint(palette.accent)
            }
            Text("默认 3 路 · 单书含排队及预缓存限时 30 秒")
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)
        }
        .foregroundStyle(palette.inkPrimary)
        .padding(14)
        .studyCard(palette, cornerRadius: 14)
    }

    private func radarStateLabel(_ state: BookshelfUpdateRadar.State) -> String {
        switch state {
        case .checking: return "检查中"
        case .caching(let count): return "新增 \(count) 章 · 预缓存中"
        case .success(let count): return count > 0 ? "成功 · 新增 \(count) 章" : "成功 · 无新增"
        case .failed(let message): return "失败 · \(message)"
        case .cancelled: return "已取消"
        }
    }
    private var studyHeader: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 3) {
                Text("私人书房 · \(books.count) 册藏书")
                    .font(.caption)
                    .foregroundStyle(palette.inkMuted)

                Text("书架")
                    .font(.bookSerif(size: 32, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
            }

            Spacer()

            HStack(spacing: 10) {
                NavigationLink {
                    ReadingStatsView()
                } label: {
                    Image(systemName: "chart.bar.doc.horizontal")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(palette.inkPrimary)
                        .frame(width: 38, height: 38)
                        .background(palette.cardSurface, in: Circle())
                        .overlay(Circle().strokeBorder(palette.cardBorder, lineWidth: 0.8))
                }
                .accessibilityLabel("阅读手账")

                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        showSearchBar.toggle()
                        if !showSearchBar { searchText = "" }
                    }
                } label: {
                    Image(systemName: showSearchBar ? "xmark" : "magnifyingglass")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(palette.inkPrimary)
                        .frame(width: 38, height: 38)
                        .background(palette.cardSurface, in: Circle())
                        .overlay(Circle().strokeBorder(palette.cardBorder, lineWidth: 0.8))
                }
                .accessibilityLabel("搜索书架")

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        settings.shelfIsGrid.toggle()
                    }
                } label: {
                    Image(systemName: settings.shelfIsGrid ? "list.bullet" : "books.vertical")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(palette.inkPrimary)
                        .frame(width: 38, height: 38)
                        .background(palette.cardSurface, in: Circle())
                        .overlay(Circle().strokeBorder(palette.cardBorder, lineWidth: 0.8))
                }
                .accessibilityLabel(settings.shelfIsGrid ? "切换清单视图" : "切换书架视图")

                Button {
                    presentBookFilePicker()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .frame(width: 38, height: 38)
                        .background(palette.primaryButtonBg, in: Circle())
                        .shadow(color: palette.shelfShadow, radius: 6, y: 3)
                }
                .disabled(isProcessingImport)
                .accessibilityLabel("导入本地书籍")
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(palette.inkMuted)
            TextField("搜索书名或作者...", text: $searchText)
                .textInputAutocapitalization(.never)
                .foregroundStyle(palette.inkPrimary)
            if !searchText.isEmpty {
                Button { searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(palette.inkMuted)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(palette.cardBorder, lineWidth: 0.8))
    }

    // MARK: - Hero "Currently Reading" Stage

    private func heroReadingCard(book: Book) -> some View {
        let currentChapterTitle = book.sortedChapters.indices.contains(book.currentChapterIndex)
            ? book.sortedChapters[book.currentChapterIndex].title
            : "准备开始阅读"

        return HStack(spacing: 18) {
            HardcoverBookView(book: book, showBellyBand: true, cornerRadius: 8)
                .frame(width: 102, height: 146)
                .matchedTransitionSource(id: "hero-\(book.id)", in: shelfNamespace)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text("正在阅读")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(palette.accent.opacity(0.12), in: Capsule())

                    Text(book.sourceType.displayName)
                        .font(.system(size: 10.5))
                        .foregroundStyle(palette.inkMuted)
                }

                Text(book.title)
                    .font(.bookSerif(size: 20, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(2)

                Text(currentChapterTitle)
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)

                HStack(spacing: 8) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(palette.inkPrimary.opacity(0.10))
                            Capsule()
                                .fill(palette.accent)
                                .frame(width: max(6, geo.size.width * book.readingProgress))
                        }
                    }
                    .frame(height: 5)

                    Text("\(Int(book.readingProgress * 100))%")
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(palette.inkSecondary)
                }
                .padding(.top, 2)

                Button {
                    openBook(book, zoomSourceID: "hero-\(book.id)")
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: book.isAudioBook ? "headphones" : (book.isMangaBook ? "photo.on.rectangle.angled" : (book.isVideoBook ? "play.rectangle.fill" : "book.pages.fill")))
                            .font(.caption)
                        Text(book.isAudioBook ? "继续听书" : (book.isMangaBook ? "继续看漫" : (book.isVideoBook ? "继续追剧" : "继续阅读")))
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(palette.primaryButtonFg)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(palette.primaryButtonBg, in: Capsule())
                }
                .padding(.top, 4)
            }
        }
        .padding(18)
        .background {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [palette.cardSurface, palette.cardElevated],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .shadow(
                    color: palette.shelfShadow,
                    radius: palette.usesHardShadow ? 0 : 14,
                    x: palette.usesHardShadow ? 3 : 0,
                    y: palette.usesHardShadow ? 3 : 7
                )
        }
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(palette.cardBorder, lineWidth: palette.cardBorderWidth)
        )
        .onTapGesture {
            openBook(book, zoomSourceID: "hero-\(book.id)")
        }
        .contextMenu {
            bookContextMenu(for: book)
        }
    }

    private var groupFilterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(availableGroups, id: \.self) { group in
                    let isSelected = selectedGroup == group
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            selectedGroup = group
                        }
                    } label: {
                        Text(group)
                            .font(.caption.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? palette.primaryButtonFg : palette.inkSecondary)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 6)
                            .background(isSelected ? palette.primaryButtonBg : palette.cardSurface, in: Capsule())
                            .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: isSelected ? 0 : 0.8))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private func bookContextMenu(for book: Book) -> some View {
        if book.sourceType == .localTXT {
            Button { repairingBook = book } label: {
                Label("修复目录", systemImage: "list.bullet.clipboard")
            }
        }
        Button {
            book.isPinned.toggle()
            try? modelContext.save()
        } label: {
            Label(book.isPinned ? "取消置顶" : "置顶书籍", systemImage: book.isPinned ? "pin.slash" : "pin.fill")
        }

        Button {
            groupInputText = book.shelfGroup
            groupingBook = book
        } label: {
            Label(book.shelfGroup.isEmpty ? "加入分组" : "修改分组（\(book.shelfGroup)）", systemImage: "folder")
        }

        if book.resolvedMediaCategory == .novel {
            let boundPackName = themeManager.boundThemePackName(for: book.id)
            Menu {
                Button {
                    themeManager.bindTheme(nil, for: book.id)
                } label: {
                    HStack {
                        Text("跟随全局主题")
                        if boundPackName == nil {
                            Image(systemName: "checkmark")
                        }
                    }
                }
                Divider()
                ForEach(themeManager.allPacks) { pack in
                    Button {
                        themeManager.bindTheme(pack.id, for: book.id)
                    } label: {
                        HStack {
                            Text(pack.name)
                            if themeManager.boundThemePackID(for: book.id) == pack.id {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                Label(
                    boundPackName.map { "专属主题（\($0)）" } ?? "绑定本书专属主题",
                    systemImage: "paintpalette"
                )
            }
        }

        Button {
            coverPickingBook = book
            showCoverPicker = true
        } label: {
            Label("从相册更换书封", systemImage: "photo")
        }

        if book.coverLocalPath != nil {
            Button {
                book.coverLocalPath = nil
                try? modelContext.save()
            } label: {
                Label("恢复默认精装书封", systemImage: "arrow.uturn.backward")
            }
        }

        if !book.isAudioBook && !book.isMangaBook && !book.isVideoBook {
            Menu {
                Button {
                    Task { await exportBook(book, asEPUB: false) }
                } label: {
                    Label("导出为标准 TXT", systemImage: "doc.plaintext")
                }
                Button {
                    Task { await exportBook(book, asEPUB: true) }
                } label: {
                    Label("导出为标准 EPUB 电子书", systemImage: "book.closed")
                }
            } label: {
                Label("导出离线书籍", systemImage: "square.and.arrow.up")
            }
        }

        Button(role: .destructive) {
            deleteBook(book)
        } label: {
            Label("移出书架", systemImage: "trash")
        }
    }

    private var batchEditToolbar: some View {
        HStack(spacing: 10) {
            Button {
                if selectedBookIDs.count == filteredBooks.count {
                    selectedBookIDs.removeAll()
                } else {
                    selectedBookIDs = Set(filteredBooks.map(\.id))
                }
            } label: {
                Text(selectedBookIDs.count == filteredBooks.count && !filteredBooks.isEmpty ? "全不选" : "全选")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
            }
            .buttonStyle(.plain)

            Text("已选 \(selectedBookIDs.count) 本")
                .font(.caption.monospacedDigit())
                .foregroundStyle(palette.inkSecondary)

            Spacer()

            Button {
                batchGroupInput = ""
                showBatchGroupAlert = true
            } label: {
                Label("分组", systemImage: "folder")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(selectedBookIDs.isEmpty ? palette.inkMuted : palette.inkPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(palette.cardElevated, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(selectedBookIDs.isEmpty)

            Button {
                showBatchDeleteConfirm = true
            } label: {
                Label("移出", systemImage: "trash")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(selectedBookIDs.isEmpty ? palette.inkMuted : palette.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(palette.accent.opacity(selectedBookIDs.isEmpty ? 0.05 : 0.14), in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(selectedBookIDs.isEmpty)

            Button("完成") {
                withAnimation(.easeInOut(duration: 0.2)) {
                    isBatchEditing = false
                    selectedBookIDs.removeAll()
                }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(palette.primaryButtonFg)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(palette.primaryButtonBg, in: Capsule())
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .studyCard(palette, cornerRadius: 16)
    }

    private var shelfSectionHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(searchText.isEmpty ? "全部藏书" : "搜索结果（\(filteredBooks.count)）")
                    .font(.bookSerif(size: 17, weight: .semibold))
                    .foregroundStyle(palette.inkSecondary)

                // Compact media filter trigger capsule ("全部 ▾" / "小说 ▾" / "漫画 ▾" / "听书 ▾" / "短剧 ▾")
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                        isMediaFilterExpanded.toggle()
                    }
                } label: {
                    let isFiltered = selectedMediaFilter != nil
                    HStack(spacing: 4) {
                        Text(selectedMediaFilter?.label ?? "全部")
                            .font(.caption2.weight(.semibold))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8.5, weight: .bold))
                            .rotationEffect(.degrees(isMediaFilterExpanded ? 180 : 0))
                    }
                    .foregroundStyle(isFiltered ? palette.accent : palette.inkPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        isFiltered ? palette.accent.opacity(0.14) : palette.cardSurface,
                        in: Capsule()
                    )
                    .overlay(
                        Capsule().strokeBorder(
                            (isMediaFilterExpanded || isFiltered) ? palette.accent.opacity(0.55) : palette.cardBorder,
                            lineWidth: isMediaFilterExpanded ? 1.1 : 0.75
                        )
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("筛选藏书类型")

                Spacer(minLength: 4)

                Menu {
                    ForEach(ShelfSortOrder.allCases) { order in
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                settings.shelfSortOrder = order
                            }
                        } label: {
                            HStack {
                                Text(order.displayName)
                                if settings.shelfSortOrder == order {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(settings.shelfSortOrder.displayName)
                            .font(.caption2.weight(.medium))
                    }
                    .foregroundStyle(palette.inkSecondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(palette.cardSurface, in: Capsule())
                    .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: 0.7))
                }

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isBatchEditing.toggle()
                        selectedBookIDs.removeAll()
                    }
                } label: {
                    Text(isBatchEditing ? "完成" : "整理")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(isBatchEditing ? palette.primaryButtonFg : palette.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            isBatchEditing ? palette.primaryButtonBg : palette.accent.opacity(0.12),
                            in: Capsule()
                        )
                }
                .buttonStyle(.plain)
            }

            if isMediaFilterExpanded {
                let choices = BookMediaCategory.popoutChoices(selected: selectedMediaFilter)
                HStack(spacing: 8) {
                    ForEach(Array(choices.enumerated()), id: \.offset) { _, choice in
                        let isAllChoice = (choice == nil)
                        let count = mediaCount(for: choice)
                        Button {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                                selectedMediaFilter = choice
                                isMediaFilterExpanded = false
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: choice?.systemImage ?? "square.grid.2x2")
                                    .font(.system(size: 10, weight: .semibold))
                                Text(choice?.label ?? "全部")
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                Text("\(count)")
                                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                                    .foregroundStyle(isAllChoice ? palette.accent.opacity(0.85) : palette.inkMuted)
                            }
                            .foregroundStyle(isAllChoice ? palette.accent : palette.inkPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 7)
                            .background(
                                isAllChoice ? palette.accent.opacity(0.12) : palette.cardSurface,
                                in: Capsule()
                            )
                            .overlay(
                                Capsule().strokeBorder(
                                    isAllChoice ? palette.accent.opacity(0.35) : palette.cardBorder,
                                    lineWidth: 0.8
                                )
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .move(edge: .top)),
                    removal: .opacity.combined(with: .move(edge: .top))
                ))
            }
        }
        .clipped()
    }

    private var emptyFilteredShelfView: some View {
        VStack(spacing: 12) {
            Text(selectedMediaFilter.map { "书架暂无「\($0.label)」藏品" } ?? "没有找到匹配的藏书")
                .font(.subheadline)
                .foregroundStyle(palette.inkMuted)

            if selectedMediaFilter != nil {
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                        selectedMediaFilter = nil
                        isMediaFilterExpanded = false
                    }
                } label: {
                    Text("返回全部藏书")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(palette.accent.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.vertical, 32)
    }

    private func toggleBatchSelection(for book: Book) {
        if selectedBookIDs.contains(book.id) {
            selectedBookIDs.remove(book.id)
        } else {
            selectedBookIDs.insert(book.id)
        }
    }

    private func applyBatchGroup(_ groupName: String) {
        let targets = books.filter { selectedBookIDs.contains($0.id) }
        for book in targets {
            book.shelfGroup = groupName
        }
        try? modelContext.save()
        withAnimation(.easeInOut(duration: 0.2)) {
            isBatchEditing = false
            selectedBookIDs.removeAll()
        }
    }

    private func deleteSelectedBooks() {
        let targets = books.filter { selectedBookIDs.contains($0.id) }
        for book in targets {
            deleteBook(book)
        }
        withAnimation(.easeInOut(duration: 0.2)) {
            isBatchEditing = false
            selectedBookIDs.removeAll()
        }
    }

    // MARK: - Wooden Bookshelf Ledges (3 books per plank)

    private var woodenShelfGrid: some View {
        let chunked = stride(from: 0, to: filteredBooks.count, by: 3).map { start in
            Array(filteredBooks[start..<min(start + 3, filteredBooks.count)])
        }

        return VStack(alignment: .leading, spacing: 14) {
            shelfSectionHeader

            if chunked.isEmpty {
                emptyFilteredShelfView
            } else {
                ForEach(Array(chunked.enumerated()), id: \.offset) { _, rowBooks in
                    VStack(spacing: 0) {
                        HStack(alignment: .bottom, spacing: 16) {
                            ForEach(rowBooks) { book in
                                let isSelected = selectedBookIDs.contains(book.id)
                                BookCardView(book: book, palette: palette)
                                    .frame(maxWidth: .infinity)
                                    .overlay(alignment: .topTrailing) {
                                        if isBatchEditing {
                                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                                .font(.system(size: 20, weight: .semibold))
                                                .foregroundStyle(isSelected ? palette.accent : palette.inkMuted)
                                                .background(palette.cardSurface.opacity(0.92), in: Circle())
                                                .padding(4)
                                        }
                                    }
                                    .opacity(isBatchEditing && !isSelected ? 0.72 : 1)
                                    .matchedTransitionSource(id: "shelf-\(book.id)", in: shelfNamespace)
                                    .onTapGesture {
                                        if isBatchEditing {
                                            toggleBatchSelection(for: book)
                                        } else {
                                            openBook(book, zoomSourceID: "shelf-\(book.id)")
                                        }
                                    }
                                    .contextMenu {
                                        bookContextMenu(for: book)
                                    }
                            }
                            if rowBooks.count < 3 {
                                ForEach(0..<(3 - rowBooks.count), id: \.self) { _ in
                                    Color.clear.frame(maxWidth: .infinity)
                                }
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.bottom, 8)

                        // Customizable shelf plank (honors ThemePack `shelfPlankStyle`)
                        shelfPlankView
                    }
                    .padding(.bottom, 10)
                }
            }
        }
    }

    @ViewBuilder
    private var shelfPlankView: some View {
        switch palette.shelfPlankStyle {
        case .warmWood:
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(palette.shelfGradient)
                    .frame(height: 13)
                    .shadow(color: palette.shelfShadow, radius: 8, y: 6)

                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.white.opacity(colorScheme == .dark ? 0.08 : 0.38))
                    .frame(height: 1.5)
                    .padding(.horizontal, 2)
            }
        case .darkWalnut:
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.32, green: 0.23, blue: 0.17),
                                Color(red: 0.20, green: 0.14, blue: 0.10)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(height: 13)
                    .shadow(color: palette.shelfShadow, radius: 9, y: 6)

                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.white.opacity(0.12))
                    .frame(height: 1.2)
                    .padding(.horizontal, 2)
            }
        case .minimalLine:
            Rectangle()
                .fill(palette.cardBorder)
                .frame(height: 1)
                .padding(.horizontal, 4)
                .padding(.top, 2)
        case .frostedGlass:
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(palette.cardSurface.opacity(0.35))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(palette.cardBorder, lineWidth: 0.7)
                )
                .frame(height: 10)
                .shadow(color: palette.shelfShadow.opacity(0.45), radius: 6, y: 4)
        case .none:
            Color.clear.frame(height: 4)
        }
    }

    private var linenListSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            shelfSectionHeader

            if filteredBooks.isEmpty {
                emptyFilteredShelfView
            } else {
                ForEach(filteredBooks) { book in
                    let isSelected = selectedBookIDs.contains(book.id)
                    Button {
                        if isBatchEditing {
                            toggleBatchSelection(for: book)
                        } else {
                            openBook(book, zoomSourceID: "hero-\(book.id)")
                        }
                    } label: {
                        HStack(spacing: 10) {
                            if isBatchEditing {
                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 20, weight: .semibold))
                                    .foregroundStyle(isSelected ? palette.accent : palette.inkMuted)
                            }
                            BookListRowView(book: book, palette: palette)
                        }
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        bookContextMenu(for: book)
                    }
                }
            }
        }
    }

    // MARK: - Empty Study View

    private var emptyStudyView: some View {
        VStack(spacing: 20) {
            ZStack {
                Circle()
                    .fill(palette.cardElevated)
                    .frame(width: 96, height: 96)
                Image(systemName: "books.vertical.fill")
                    .font(.system(size: 38))
                    .foregroundStyle(palette.accent)
            }

            VStack(spacing: 8) {
                Text("案头尚无藏书")
                    .font(.bookSerif(size: 24, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                Text("导入本地 TXT / EPUB 小说，或前往「发现」页检索示例书库与自定义书源。")
                    .font(.subheadline)
                    .foregroundStyle(palette.inkSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }

            Button {
                presentBookFilePicker()
            } label: {
                Label("导入本地书籍", systemImage: "plus")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.primaryButtonFg)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 13)
                    .background(palette.primaryButtonBg, in: Capsule())
                    .shadow(color: palette.shelfShadow, radius: 10, y: 5)
            }
            .padding(.top, 6)
        }
        .padding(32)
    }

    private func openBook(_ book: Book, zoomSourceID: String) {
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

    private func presentBookFilePicker() {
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

    private func exportBook(_ book: Book, asEPUB: Bool) async {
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

    private func deleteBook(_ book: Book) {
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

    private func checkOnlineBooksForUpdates() async {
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
