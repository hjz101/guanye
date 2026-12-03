import SwiftData
import SwiftUI

struct BookDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(CustomAPIConfigStore.self) private var apiConfig
    @Query private var shelfBooks: [Book]
    @Query private var bookSources: [BookSourceRecord]

    let result: SearchBookResult

    @State private var chapters: [ChapterMeta] = []
    @State private var isLoadingChapters = false
    @State private var errorMessage: String?
    @State private var readerBook: Book?

    private var palette: AppSkinPalette {
        AppSkinPalette.palette(for: settings.appSkin, colorScheme: colorScheme)
    }

    private var existingBook: Book? {
        shelfBooks.first {
            $0.sourceType == result.sourceType &&
            $0.sourceIdentifier == result.sourceIdentifier &&
            $0.bookURL == result.bookURL
        }
    }

    var body: some View {
        ZStack {
            palette.canvasGradient.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // Hero Detail Card
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .top, spacing: 16) {
                            detailCover
                                .frame(width: 88, height: 124)

                            VStack(alignment: .leading, spacing: 6) {
                                Text(result.sourceName)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(palette.accent)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 3)
                                    .background(palette.accent.opacity(0.12), in: Capsule())

                                Text(result.title)
                                    .font(.bookSerif(size: 21, weight: .bold))
                                    .foregroundStyle(palette.inkPrimary)

                                Label(result.author, systemImage: "person")
                                    .font(.subheadline)
                                    .foregroundStyle(palette.inkSecondary)

                                if !chapters.isEmpty {
                                    Text("共 \(chapters.count) 章")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(palette.inkMuted)
                                }
                            }
                        }

                        if !result.intro.isEmpty {
                            Text(result.intro)
                                .font(.subheadline)
                                .foregroundStyle(palette.inkSecondary)
                                .lineSpacing(4)
                        }

                        HStack(spacing: 12) {
                            Button {
                                let book = ensureBookInShelf()
                                readerBook = book
                            } label: {
                                Label("立即阅读", systemImage: "book.pages.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.primaryButtonFg)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .background(palette.primaryButtonBg, in: Capsule())
                            }
                            .disabled(chapters.isEmpty)

                            Button {
                                _ = ensureBookInShelf()
                            } label: {
                                Label(existingBook == nil ? "加入书架" : "已在书架", systemImage: existingBook == nil ? "plus" : "checkmark")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.inkPrimary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .background(palette.cardElevated, in: Capsule())
                                    .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: 0.9))
                            }
                            .disabled(existingBook != nil || chapters.isEmpty)
                        }
                    }
                    .padding(18)
                    .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(palette.cardBorder, lineWidth: 0.9))

                    // TOC Preview Card
                    VStack(alignment: .leading, spacing: 12) {
                        Text("目录预览（共 \(chapters.count) 章）")
                            .font(.bookSerif(size: 17, weight: .semibold))
                            .foregroundStyle(palette.inkPrimary)

                        if isLoadingChapters {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text("正在解析目录...")
                                    .font(.subheadline)
                                    .foregroundStyle(palette.inkSecondary)
                            }
                            .padding(.vertical, 12)
                        } else if let errorMessage {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(errorMessage)
                                    .font(.subheadline)
                                    .foregroundStyle(.red)
                                Button("重试") {
                                    Task { await loadChapters() }
                                }
                                .buttonStyle(.borderedProminent)
                            }
                        } else {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(chapters.prefix(50), id: \.index) { chapter in
                                    VStack(alignment: .leading, spacing: 0) {
                                        Text(chapter.title)
                                            .font(.subheadline)
                                            .foregroundStyle(palette.inkPrimary)
                                            .lineLimit(1)
                                            .padding(.vertical, 11)
                                        Divider().opacity(0.4)
                                    }
                                }
                            }
                            if chapters.count > 50 {
                                Text("其余 \(chapters.count - 50) 章加入书架后可完整浏览")
                                    .font(.caption)
                                    .foregroundStyle(palette.inkMuted)
                                    .padding(.top, 4)
                            }
                        }
                    }
                    .padding(18)
                    .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(palette.cardBorder, lineWidth: 0.9))
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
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

    private var detailCover: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(red: 0.24, green: 0.34, blue: 0.46), Color(red: 0.13, green: 0.20, blue: 0.29)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            if let cover = result.coverURL, let url = URL(string: cover) {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        Text(String(result.title.prefix(1)))
                            .font(.bookSerif(size: 30, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
            } else {
                Text(String(result.title.prefix(1)))
                    .font(.bookSerif(size: 30, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .shadow(color: palette.shelfShadow, radius: 8, y: 4)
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
