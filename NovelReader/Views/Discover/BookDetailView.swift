import SwiftData
import SwiftUI

struct BookDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(CustomAPIConfigStore.self) private var apiConfig
    @Query private var shelfBooks: [Book]
    @Query private var bookSources: [BookSourceRecord]

    let result: SearchBookResult

    @State private var chapters: [ChapterMeta] = []
    @State private var isLoadingChapters = false
    @State private var errorMessage: String?
    @State private var readerBook: Book?

    private var existingBook: Book? {
        shelfBooks.first {
            $0.sourceType == result.sourceType &&
            $0.sourceIdentifier == result.sourceIdentifier &&
            $0.bookURL == result.bookURL
        }
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Text(result.title)
                        .font(.title2.bold())
                    HStack(spacing: 10) {
                        Label(result.author, systemImage: "person")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text(result.sourceName)
                            .font(.caption)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.tint.opacity(0.14), in: Capsule())
                    }
                    if !result.intro.isEmpty {
                        Text(result.intro)
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .padding(.top, 4)
                    }

                    HStack(spacing: 12) {
                        Button {
                            let book = ensureBookInShelf()
                            readerBook = book
                        } label: {
                            Label("立即阅读", systemImage: "book.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(chapters.isEmpty)

                        Button {
                            _ = ensureBookInShelf()
                        } label: {
                            Label(existingBook == nil ? "加入书架" : "已在书架", systemImage: existingBook == nil ? "plus" : "checkmark")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(existingBook != nil || chapters.isEmpty)
                    }
                    .padding(.top, 8)
                }
                .padding(.vertical, 6)
            }

            Section("目录（共 \(chapters.count) 章）") {
                if isLoadingChapters {
                    HStack {
                        ProgressView()
                        Text("正在加载目录...")
                            .foregroundStyle(.secondary)
                    }
                } else if let errorMessage {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(errorMessage).foregroundStyle(.red)
                        Button("重试") {
                            Task { await loadChapters() }
                        }
                    }
                } else {
                    ForEach(chapters.prefix(50), id: \.index) { chapter in
                        Text(chapter.title)
                            .font(.subheadline)
                            .lineLimit(1)
                    }
                    if chapters.count > 50 {
                        Text("... 其余 \(chapters.count - 50) 章加入书架后可完整查看")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("书籍详情")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await loadChapters()
        }
        .fullScreenCover(item: $readerBook) { book in
            ReaderView(book: book)
        }
    }

    private func loadChapters() async {
        isLoadingChapters = true
        errorMessage = nil
        defer { isLoadingChapters = false }

        let descriptor = BookDescriptor(
            id: UUID(),
            title: result.title,
            sourceType: result.sourceType,
            sourceIdentifier: result.sourceIdentifier,
            bookURL: result.bookURL,
            tocURL: result.tocURL
        )

        do {
            switch result.sourceType {
            case .customAPI:
                chapters = try await CustomAPIProvider(config: apiConfig.snapshot).fetchChapters(for: descriptor)
            case .legadoSource:
                guard let record = bookSources.first(where: { $0.sourceURL == result.sourceIdentifier }),
                      let source = record.parsedSource else {
                    throw BookProviderError.notConfigured("未找到对应的书源 3.0 配置")
                }
                chapters = try await LegadoProvider(source: source).fetchChapters(for: descriptor)
            case .localTXT, .localEPUB:
                chapters = []
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func ensureBookInShelf() -> Book {
        if let existing = existingBook {
            return existing
        }
        let book = Book(
            title: result.title,
            author: result.author,
            intro: result.intro,
            sourceType: result.sourceType,
            sourceIdentifier: result.sourceIdentifier,
            bookURL: result.bookURL,
            tocURL: result.tocURL,
            coverRemoteURL: result.coverURL,
            totalChapters: chapters.count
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
        try? modelContext.save()
        return book
    }
}
