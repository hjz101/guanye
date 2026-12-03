import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct BookshelfView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(ReaderSettingsStore.self) private var settings

    @Query(sort: \Book.lastReadAt, order: .reverse)
    private var books: [Book]

    @State private var isImportingFile = false
    @State private var activeBook: Book?
    @State private var errorMessage: String?
    @State private var isProcessingImport = false
    @State private var searchText = ""

    private var filteredBooks: [Book] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return books }
        return books.filter {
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
            Group {
                if books.isEmpty {
                    emptyShelfView
                } else if settings.shelfIsGrid {
                    gridShelfView
                } else {
                    listShelfView
                }
            }
            .navigationTitle("书架")
            .searchable(text: $searchText, prompt: "搜索书名或作者")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        settings.shelfIsGrid.toggle()
                    } label: {
                        Image(systemName: settings.shelfIsGrid ? "list.bullet" : "square.grid.2x2")
                    }
                    .accessibilityLabel(settings.shelfIsGrid ? "切换列表视图" : "切换网格视图")
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        isImportingFile = true
                    } label: {
                        Label("导入书籍", systemImage: "plus")
                    }
                    .disabled(isProcessingImport)
                }
            }
            .fileImporter(
                isPresented: $isImportingFile,
                allowedContentTypes: supportedImportTypes,
                allowsMultipleSelection: true
            ) { result in
                handleFileImport(result)
            }
            .fullScreenCover(item: $activeBook) { book in
                ReaderView(book: book)
            }
            .overlay {
                if isProcessingImport {
                    ProgressView("正在解析书籍...")
                        .padding(20)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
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
        }
    }

    private var emptyShelfView: some View {
        ContentUnavailableView {
            Label("书架还是空的", systemImage: "book.closed")
        } description: {
            Text("点击右上角导入本地 TXT 或 EPUB 小说，自动识别编码与分章。")
        } actions: {
            Button("导入本地书籍") {
                isImportingFile = true
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var gridShelfView: some View {
        ScrollView {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 108, maximum: 140), spacing: 16)],
                spacing: 20
            ) {
                ForEach(filteredBooks) { book in
                    BookCardView(book: book)
                        .onTapGesture {
                            activeBook = book
                        }
                        .contextMenu {
                            Button(role: .destructive) {
                                deleteBook(book)
                            } label: {
                                Label("移出书架", systemImage: "trash")
                            }
                        }
                }
            }
            .padding()
        }
    }

    private var listShelfView: some View {
        List {
            ForEach(filteredBooks) { book in
                Button {
                    activeBook = book
                } label: {
                    BookListRowView(book: book)
                }
                .buttonStyle(.plain)
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) {
                        deleteBook(book)
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                }
            }
        }
        .listStyle(.plain)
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
}
