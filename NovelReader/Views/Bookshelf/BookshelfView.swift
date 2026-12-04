import PhotosUI
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct BookshelfView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(CustomAPIConfigStore.self) private var apiConfig
    @Environment(ThemeManager.self) private var themeManager

    @Query(sort: \Book.lastReadAt, order: .reverse)
    private var books: [Book]
    @Query private var bookSources: [BookSourceRecord]

    @Namespace private var shelfNamespace

    @State private var isImportingFile = false
    @State private var activeBook: Book?
    @State private var activeZoomSourceID: String = ""
    @State private var errorMessage: String?
    @State private var isProcessingImport = false
    @State private var searchText = ""
    @State private var showSearchBar = false
    @State private var selectedGroup: String = "全部"
    @State private var groupingBook: Book?
    @State private var groupInputText = ""
    @State private var updateBanner: String?
    @State private var coverPickingBook: Book?
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showCoverPicker = false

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
            return lhs.lastReadAt > rhs.lastReadAt
        }
    }

    private var filteredBooks: [Book] {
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

                            if searchText.isEmpty, selectedGroup == "全部", let heroBook = orderedBooks.first {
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
            .fileImporter(
                isPresented: $isImportingFile,
                allowedContentTypes: supportedImportTypes,
                allowsMultipleSelection: true
            ) { result in
                handleFileImport(result)
            }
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
                    .navigationTransition(.zoom(sourceID: activeZoomSourceID.isEmpty ? "hero-\(book.id)" : activeZoomSourceID, in: shelfNamespace))
                    .onAppear {
                        if book.unreadUpdateCount > 0 {
                            book.unreadUpdateCount = 0
                            try? modelContext.save()
                        }
                    }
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
        }
    }

    // MARK: - Header & Search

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
                    isImportingFile = true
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
                    activeZoomSourceID = "hero-\(book.id)"
                    activeBook = book
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "book.pages.fill")
                            .font(.caption)
                        Text("继续阅读")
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
            activeZoomSourceID = "hero-\(book.id)"
            activeBook = book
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

        Button(role: .destructive) {
            deleteBook(book)
        } label: {
            Label("移出书架", systemImage: "trash")
        }
    }

    // MARK: - Wooden Bookshelf Ledges (3 books per plank)

    private var woodenShelfGrid: some View {
        let chunked = stride(from: 0, to: filteredBooks.count, by: 3).map { start in
            Array(filteredBooks[start..<min(start + 3, filteredBooks.count)])
        }

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(searchText.isEmpty ? "全部藏书" : "搜索结果（\(filteredBooks.count)）")
                    .font(.bookSerif(size: 17, weight: .semibold))
                    .foregroundStyle(palette.inkSecondary)
                Spacer()
                Text("长按书籍可移出")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            }

            if chunked.isEmpty {
                Text("没有找到匹配的藏书")
                    .font(.subheadline)
                    .foregroundStyle(palette.inkMuted)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 32)
            } else {
                ForEach(Array(chunked.enumerated()), id: \.offset) { _, rowBooks in
                    VStack(spacing: 0) {
                        HStack(alignment: .bottom, spacing: 16) {
                            ForEach(rowBooks) { book in
                                BookCardView(book: book, palette: palette)
                                    .frame(maxWidth: .infinity)
                                    .matchedTransitionSource(id: "shelf-\(book.id)", in: shelfNamespace)
                                    .onTapGesture {
                                        activeZoomSourceID = "shelf-\(book.id)"
                                        activeBook = book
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

                        // Warm beveled wooden shelf plank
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
                    }
                    .padding(.bottom, 10)
                }
            }
        }
    }

    private var linenListSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(searchText.isEmpty ? "全部藏书" : "搜索结果（\(filteredBooks.count)）")
                .font(.bookSerif(size: 17, weight: .semibold))
                .foregroundStyle(palette.inkSecondary)

            ForEach(filteredBooks) { book in
                Button {
                    activeZoomSourceID = "hero-\(book.id)"
                    activeBook = book
                } label: {
                    BookListRowView(book: book, palette: palette)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    bookContextMenu(for: book)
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
                isImportingFile = true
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

    // MARK: - Import & Delete

    private func handleFileImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            errorMessage = error.localizedDescription
        case .success(let urls):
            guard !urls.isEmpty else { return }
            isProcessingImport = true
            Task {
                defer { isProcessingImport = false }
                for url in urls {
                    do {
                        let imported = try await Task.detached(priority: .userInitiated) {
                            let ext = url.pathExtension.lowercased()
                            if ext == "epub" {
                                return try LocalEPUBProvider().importFile(from: url)
                            } else {
                                return try LocalTXTProvider().importFile(from: url)
                            }
                        }.value

                        let book = Book(
                            id: imported.bookID,
                            title: imported.title,
                            author: imported.author,
                            intro: imported.intro,
                            sourceType: imported.sourceType,
                            sourceIdentifier: imported.bookID.uuidString,
                            bookURL: url.lastPathComponent,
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
                        try modelContext.save()
                    } catch {
                        errorMessage = "\(url.lastPathComponent)：\(error.localizedDescription)"
                    }
                }
            }
        }
    }

    private func deleteBook(_ book: Book) {
        if book.sourceType == .localTXT || book.sourceType == .localEPUB {
            LocalFileStorage.deleteBookFiles(for: book.id)
        }
        modelContext.delete(book)
        try? modelContext.save()
    }

    private func checkOnlineBooksForUpdates() async {
        let onlineBooks = books.filter { $0.sourceType == .customAPI || $0.sourceType == .legadoSource }
        guard !onlineBooks.isEmpty else {
            updateBanner = "书架暂无在线追更书籍"
            return
        }

        let apiSnapshot = apiConfig.snapshot
        let sourceMap: [String: LegadoBookSource] = Dictionary(
            uniqueKeysWithValues: bookSources.compactMap { rec in
                rec.parsedSource.map { (rec.sourceURL, $0) }
            }
        )

        var totalNewChapters = 0
        var updatedBookCount = 0

        for book in onlineBooks {
            let descriptor = BookDescriptor(book: book)
            let fetched: [ChapterMeta]?
            switch book.sourceType {
            case .customAPI:
                fetched = try? await CustomAPIProvider(config: apiSnapshot).fetchChapters(for: descriptor)
            case .legadoSource:
                if let src = sourceMap[book.sourceIdentifier] {
                    fetched = try? await LegadoProvider(source: src).fetchChapters(for: descriptor)
                } else {
                    fetched = nil
                }
            case .localTXT, .localEPUB:
                fetched = nil
            }

            guard let fetched, fetched.count > book.chapters.count else { continue }
            let oldCount = book.chapters.count
            let added = fetched.dropFirst(oldCount)
            for meta in added {
                let ch = Chapter(
                    index: meta.index,
                    title: meta.title,
                    url: meta.url,
                    byteOffset: meta.byteOffset,
                    byteLength: meta.byteLength,
                    book: book
                )
                modelContext.insert(ch)
            }
            let diff = fetched.count - oldCount
            book.totalChapters = fetched.count
            book.unreadUpdateCount += diff
            totalNewChapters += diff
            updatedBookCount += 1
        }

        try? modelContext.save()
        if totalNewChapters > 0 {
            updateBanner = "已检查 \(onlineBooks.count) 本，\(updatedBookCount) 本共更新 \(totalNewChapters) 章"
        } else {
            updateBanner = "已检查 \(onlineBooks.count) 本在线书籍，均已是最新章节"
        }
    }
}
