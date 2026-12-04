import SwiftData
import SwiftUI

struct BookDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(CustomAPIConfigStore.self) private var apiConfig
    @Environment(ThemeManager.self) private var themeManager
    @Query private var shelfBooks: [Book]
    @Query private var bookSources: [BookSourceRecord]

    let result: SearchBookResult

    @State private var chapters: [ChapterMeta] = []
    @State private var isLoadingChapters = false
    @State private var errorMessage: String?
    @State private var shelfFeedback: String?
    @State private var readerBook: Book?
    @State private var showSourceLogin = false

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var matchingLegadoSource: LegadoBookSource? {
        guard result.sourceType == .legadoSource else { return nil }
        return bookSources.first(where: { $0.sourceURL == result.sourceIdentifier })?.parsedSource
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
            StudyCanvasBackgroundView(palette: palette).ignoresSafeArea()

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
                                } else if let latest = result.latestChapter, !latest.isEmpty {
                                    Text("最新：\(latest)")
                                        .font(.caption2)
                                        .foregroundStyle(palette.inkMuted)
                                        .lineLimit(1)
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
                                if let book = ensureBookInShelf() {
                                    readerBook = book
                                }
                            } label: {
                                Label("立即阅读", systemImage: "book.pages.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.primaryButtonFg)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .background(palette.primaryButtonBg, in: Capsule())
                            }

                            Button {
                                if ensureBookInShelf() != nil {
                                    shelfFeedback = "已加入书架"
                                }
                            } label: {
                                Label(existingBook == nil ? "加入书架" : "已在书架", systemImage: existingBook == nil ? "plus" : "checkmark")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(existingBook == nil ? palette.inkPrimary : palette.accent)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .background(
                                        existingBook == nil ? palette.cardElevated : palette.accent.opacity(0.12),
                                        in: Capsule()
                                    )
                                    .overlay(
                                        Capsule().strokeBorder(
                                            existingBook == nil ? palette.cardBorder : palette.accent.opacity(0.45),
                                            lineWidth: 0.9
                                        )
                                    )
                            }
                            .disabled(existingBook != nil)
                        }

                        if let shelfFeedback {
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(palette.accent)
                                Text(shelfFeedback)
                                    .font(.caption)
                                    .foregroundStyle(palette.inkSecondary)
                            }
                        }
                    }
                    .padding(18)
                    .studyCard(palette, cornerRadius: 24)

                    // TOC Preview Card
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("目录预览（共 \(chapters.count) 章）")
                                .font(.bookSerif(size: 17, weight: .semibold))
                                .foregroundStyle(palette.inkPrimary)
                            Spacer()
                            if !isLoadingChapters && (!chapters.isEmpty || errorMessage != nil) {
                                Button {
                                    Task { await loadChapters() }
                                } label: {
                                    Label("刷新", systemImage: "arrow.clockwise")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(palette.accent)
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        if isLoadingChapters {
                            HStack(spacing: 10) {
                                ProgressView()
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("正在后台解析目录...")
                                        .font(.subheadline)
                                        .foregroundStyle(palette.inkSecondary)
                                    Text("可随时直接点上方「加入书架」，无需等待")
                                        .font(.caption2)
                                        .foregroundStyle(palette.inkMuted)
                                }
                            }
                            .padding(.vertical, 10)
                        } else if let errorMessage {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(errorMessage)
                                    .font(.subheadline)
                                    .foregroundStyle(palette.accent)
                                    .fixedSize(horizontal: false, vertical: true)

                                HStack(spacing: 10) {
                                    Button("重试解析") {
                                        Task { await loadChapters() }
                                    }
                                    .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))

                                    if let src = matchingLegadoSource,
                                       !(src.loginUi?.isEmpty ?? true) || !(src.loginUrl?.isEmpty ?? true) {
                                        Button("书源登录 / 配置") {
                                            showSourceLogin = true
                                        }
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(palette.accent)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 10)
                                        .background(palette.accent.opacity(0.12), in: Capsule())
                                    }
                                }
                            }
                        } else if chapters.isEmpty {
                            Text("暂未解析到目录，可直接加入书架并在阅读时自动重新拉取。")
                                .font(.caption)
                                .foregroundStyle(palette.inkMuted)
                                .padding(.vertical, 6)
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
                    .studyCard(palette, cornerRadius: 22)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
            }
        }
        .navigationTitle("书籍详情")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if let existing = existingBook, !existing.chapters.isEmpty {
                chapters = existing.sortedChapters.map {
                    ChapterMeta(index: $0.index, title: $0.title, url: $0.url, byteOffset: $0.byteOffset, byteLength: $0.byteLength)
                }
            } else {
                await loadChapters()
            }
        }
        .fullScreenCover(item: $readerBook) { book in
            ReaderView(book: book)
        }
        .sheet(isPresented: $showSourceLogin) {
            if let src = matchingLegadoSource {
                NavigationStack {
                    BookSourceLoginView(source: src)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("完成") {
                                    showSourceLogin = false
                                    Task { await loadChapters() }
                                }
                                .foregroundStyle(palette.accent)
                            }
                        }
                }
            }
        }
    }

    private var detailCover: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [Color(red: 0.24, green: 0.34, blue: 0.46), Color(red: 0.13, green: 0.20, blue: 0.29)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .overlay {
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
            let fetched: [ChapterMeta]
            switch result.sourceType {
            case .customAPI:
                fetched = try await CustomAPIProvider(config: apiConfig.snapshot).fetchChapters(for: descriptor)
            case .legadoSource:
                guard let source = matchingLegadoSource else {
                    throw BookProviderError.notConfigured("未找到对应的书源 3.0 配置")
                }
                fetched = try await LegadoProvider(source: source).fetchChapters(for: descriptor)
            case .localTXT, .localEPUB:
                fetched = []
            }
            chapters = fetched

            // If user already added the book to shelf while TOC was loading, sync chapters automatically
            if let existing = existingBook, existing.chapters.isEmpty, !fetched.isEmpty {
                attachChapters(fetched, to: existing)
            }
        } catch is CancellationError {
            // View dismissed before completion
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func ensureBookInShelf() -> Book? {
        if let existing = existingBook {
            if existing.chapters.isEmpty && !chapters.isEmpty {
                attachChapters(chapters, to: existing)
            }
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
        do {
            try modelContext.save()
            return book
        } catch {
            shelfFeedback = "加入书架失败：\(error.localizedDescription)"
            return nil
        }
    }

    private func attachChapters(_ metas: [ChapterMeta], to book: Book) {
        for meta in metas {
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
        book.totalChapters = metas.count
        try? modelContext.save()
    }
}
