import SwiftData
import SwiftUI

/// Searches all enabled online sources by book title and seamlessly switches the current book's source
/// while preserving reading progress on the matching chapter.
struct SourceSwitchSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(CustomAPIConfigStore.self) private var apiConfig
    @Query(filter: #Predicate<BookSourceRecord> { $0.enabled })
    private var enabledSources: [BookSourceRecord]

    let book: Book
    let currentChapterTitle: String
    let onSourceSwitched: () -> Void

    @State private var candidates: [SearchBookResult] = []
    @State private var isSearching = false
    @State private var isSwitching = false
    @State private var errorMessage: String?

    private var palette: AppSkinPalette {
        AppSkinPalette.palette(for: settings.appSkin, colorScheme: colorScheme)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                palette.canvasGradient.ignoresSafeArea()

                Group {
                    if isSearching {
                        VStack(spacing: 12) {
                            ProgressView()
                            Text("正在全源检索《\(book.title)》...")
                                .font(.subheadline)
                                .foregroundStyle(palette.inkSecondary)
                        }
                    } else if candidates.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.largeTitle)
                                .foregroundStyle(palette.inkMuted)
                            Text("未找到可切换的其他书源")
                                .font(.bookSerif(size: 18, weight: .semibold))
                                .foregroundStyle(palette.inkPrimary)
                            if let errorMessage {
                                Text(errorMessage)
                                    .font(.caption)
                                    .foregroundStyle(.red)
                                    .multilineTextAlignment(.center)
                            }
                            Button("重新检索") {
                                Task { await searchAlternatives() }
                            }
                            .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                        }
                        .padding(28)
                    } else {
                        List {
                            ForEach(candidates) { item in
                                let isCurrent = (item.sourceIdentifier == book.sourceIdentifier && item.bookURL == book.bookURL)
                                Button {
                                    Task { await switchTo(item) }
                                } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack {
                                            Text(item.title)
                                                .font(.bookSerif(size: 15.5, weight: .semibold))
                                                .foregroundStyle(palette.inkPrimary)
                                            Spacer()
                                            StudyBadge(text: isCurrent ? "当前源" : item.sourceName, palette: palette)
                                        }
                                        Text(item.author)
                                            .font(.caption)
                                            .foregroundStyle(palette.inkSecondary)
                                        if let latest = item.latestChapter, !latest.isEmpty {
                                            Text("最新：\(latest)")
                                                .font(.caption2)
                                                .foregroundStyle(palette.inkMuted)
                                                .lineLimit(1)
                                        }
                                    }
                                    .padding(.vertical, 4)
                                }
                                .buttonStyle(.plain)
                                .disabled(isSwitching)
                                .listRowBackground(palette.cardSurface)
                            }
                        }
                        .listStyle(.insetGrouped)
                        .scrollContentBackground(.hidden)
                    }
                }
            }
            .overlay {
                if isSwitching {
                    ProgressView("正在拉取新书源目录...")
                        .padding(20)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
            .navigationTitle("切换书源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(palette.inkPrimary)
                }
            }
            .task {
                await searchAlternatives()
            }
        }
    }

    private func searchAlternatives() async {
        isSearching = true
        errorMessage = nil
        defer { isSearching = false }

        let queryTitle = book.title
        var found: [SearchBookResult] = []
        if apiConfig.isEnabled {
            if let apiItems = try? await CustomAPIProvider(config: apiConfig.snapshot).search(keyword: queryTitle) {
                found.append(contentsOf: apiItems)
            }
        }

        let sources = enabledSources.compactMap(\.parsedSource)
        await withTaskGroup(of: [SearchBookResult].self) { group in
            for src in sources {
                group.addTask {
                    (try? await LegadoProvider(source: src).search(keyword: queryTitle)) ?? []
                }
            }
            for await batch in group {
                found.append(contentsOf: batch)
            }
        }

        // Prioritize exact title matches first
        candidates = found.sorted { lhs, rhs in
            let lExact = lhs.title == book.title
            let rExact = rhs.title == book.title
            if lExact != rExact { return lExact }
            return lhs.sourceName < rhs.sourceName
        }
    }

    private func switchTo(_ candidate: SearchBookResult) async {
        isSwitching = true
        errorMessage = nil
        defer { isSwitching = false }

        let descriptor = BookDescriptor(
            id: book.id,
            title: candidate.title,
            sourceType: candidate.sourceType,
            sourceIdentifier: candidate.sourceIdentifier,
            bookURL: candidate.bookURL,
            tocURL: candidate.tocURL
        )

        do {
            let newChapters: [ChapterMeta]
            switch candidate.sourceType {
            case .customAPI:
                newChapters = try await CustomAPIProvider(config: apiConfig.snapshot).fetchChapters(for: descriptor)
            case .legadoSource:
                guard let record = enabledSources.first(where: { $0.sourceURL == candidate.sourceIdentifier }),
                      let src = record.parsedSource else {
                    throw BookProviderError.notConfigured("书源不存在")
                }
                newChapters = try await LegadoProvider(source: src).fetchChapters(for: descriptor)
            case .localTXT, .localEPUB:
                return
            }

            guard !newChapters.isEmpty else {
                throw BookProviderError.parseError("新书源未解析到目录章节")
            }

            // Replace old chapters cleanly
            for old in book.chapters {
                modelContext.delete(old)
            }
            book.sourceType = candidate.sourceType
            book.sourceIdentifier = candidate.sourceIdentifier
            book.bookURL = candidate.bookURL
            book.tocURL = candidate.tocURL
            if let cover = candidate.coverURL, !cover.isEmpty {
                book.coverRemoteURL = cover
            }
            book.totalChapters = newChapters.count

            // Match previous reading position by chapter title or fallback to clamped index
            let matchedIndex = newChapters.firstIndex(where: {
                $0.title.trimmingCharacters(in: .whitespaces) == currentChapterTitle.trimmingCharacters(in: .whitespaces)
            }) ?? min(book.currentChapterIndex, newChapters.count - 1)
            book.currentChapterIndex = max(0, matchedIndex)
            book.currentCharOffset = 0

            for meta in newChapters {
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
            try modelContext.save()

            onSourceSwitched()
            dismiss()
        } catch {
            errorMessage = "换源失败：\(error.localizedDescription)"
        }
    }
}
