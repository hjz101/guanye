import SwiftData
import SwiftUI

/// Standalone trigger capsule embedded in `BookshelfUpdateRadar` so `BookshelfView`
/// adds zero `@State` properties and stays well below the 8 KB stack-safety budget.
struct DailyDigestRadarTriggerPill: View {
    let books: [Book]
    let palette: AppSkinPalette

    @State private var showDigestReader = false

    private var updatedCount: Int {
        DailyDigestFeedStore.updatedBooksCount(in: books)
    }

    var body: some View {
        if updatedCount >= 2 {
            Button {
                showDigestReader = true
            } label: {
                HStack(spacing: 5) {
                    ThemeSlotIconView(
                        slot: .bookshelfDailyDigest,
                        size: 13,
                        weight: .semibold,
                        fallbackSymbol: "newspaper.fill"
                    )
                    Text("今日合刊连读（\(updatedCount) 本）")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(palette.primaryButtonFg)
                .padding(.horizontal, 12)
                .frame(height: 34)
                .background(palette.accent, in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fullScreenCover(isPresented: $showDigestReader) {
                DailyUpdateDigestReaderView(books: books)
            }
        }
    }
}

/// Continuous multi-book serial digest reader for "今日追更合刊".
struct DailyUpdateDigestReaderView: View {
    let books: [Book]

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(CustomAPIConfigStore.self) private var apiConfig
    @Environment(ThemeManager.self) private var themeManager
    @Query private var bookSources: [BookSourceRecord]

    @State private var feedStore = DailyDigestFeedStore.shared
    @State private var entries: [DailyDigestEntry] = []
    @State private var loadingEntryIDs: Set<String> = []
    @State private var failedEntryMessages: [String: String] = [:]

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var completedCount: Int {
        entries.filter(\.isRead).count
    }

    var body: some View {
        NavigationStack {
            ZStack {
                settings.effectiveBackgroundColor.ignoresSafeArea()

                if entries.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.largeTitle)
                            .foregroundStyle(palette.accent)
                        Text("今日追更已全部读完")
                            .font(.headline)
                            .foregroundStyle(palette.inkPrimary)
                        Text("目前没有新的未读连载章节。")
                            .font(.subheadline)
                            .foregroundStyle(palette.inkSecondary)
                    }
                    .padding(24)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 24) {
                            ForEach(Array(entries.enumerated()), id: \.element.id) { idx, entry in
                                VStack(alignment: .leading, spacing: 14) {
                                    if idx > 0 && entries[idx - 1].bookID != entry.bookID {
                                        bookDividerCard(entry: entry)
                                    }
                                    chapterHeader(entry: entry, index: idx)
                                    chapterBodySection(entry: entry, index: idx)
                                    chapterFooterAction(entry: entry, index: idx)
                                }
                                .padding(.horizontal, max(16, settings.horizontalMargin))
                                .task(id: entry.id) {
                                    await loadBodyIfNeeded(at: idx)
                                }
                            }
                        }
                        .padding(.vertical, 20)
                    }
                }
            }
            .navigationTitle("今日追更合刊")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                        .frame(minWidth: 44, minHeight: 44)
                }
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 1) {
                        Text("今日追更合刊")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                        if !entries.isEmpty {
                            Text("已读 \(completedCount) / \(entries.count) 章")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(palette.inkSecondary)
                        }
                    }
                }
            }
            .onAppear {
                if entries.isEmpty {
                    entries = DailyDigestFeedStore.buildEntries(
                        from: books,
                        maxPerBook: feedStore.maxChaptersPerBook
                    )
                }
            }
        }
    }

    private func bookDividerCard(entry: DailyDigestEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("下一本")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(palette.accent)
            Text("《\(entry.bookTitle)》· \(entry.chapterTitle)")
                .font(.bookSerif(size: 16, weight: .bold))
                .foregroundStyle(palette.inkPrimary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func chapterHeader(entry: DailyDigestEntry, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("《\(entry.bookTitle)》")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                if entry.isRead {
                    Text("已同步进度")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(palette.inkMuted)
                }
            }
            Text(entry.chapterTitle)
                .font(.bookSerif(size: settings.fontSize + 4, weight: .bold))
                .foregroundStyle(settings.effectiveTextColor)
        }
    }

    @ViewBuilder
    private func chapterBodySection(entry: DailyDigestEntry, index: Int) -> some View {
        if let body = entry.bodyText, !body.isEmpty {
            let paragraphs = body
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            VStack(alignment: .leading, spacing: settings.paragraphSpacing) {
                ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, para in
                    Text("　　\(para)")
                        .font(.bookSerif(size: settings.fontSize))
                        .lineSpacing(settings.lineSpacing)
                        .foregroundStyle(settings.effectiveTextColor)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        } else if loadingEntryIDs.contains(entry.id) {
            HStack(spacing: 8) {
                ProgressView().tint(palette.accent)
                Text("正在加载正文…")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
            }
            .padding(.vertical, 16)
        } else if let err = failedEntryMessages[entry.id] {
            VStack(alignment: .leading, spacing: 8) {
                Text("正文加载失败：\(err)")
                    .font(.caption)
                    .foregroundStyle(palette.destructiveInk)
                Button("重试加载") {
                    failedEntryMessages.removeValue(forKey: entry.id)
                    Task { await loadBodyIfNeeded(at: index, force: true) }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.accent)
                .frame(minHeight: 44)
                .buttonStyle(.plain)
            }
        }
    }

    private func chapterFooterAction(entry: DailyDigestEntry, index: Int) -> some View {
        HStack {
            Spacer()
            Button {
                markRead(at: index)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: entry.isRead ? "checkmark.circle.fill" : "checkmark.circle")
                    Text(entry.isRead ? "已同步本书进度" : "标记本章已读并同步进度")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(entry.isRead ? palette.inkMuted : palette.accent)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(
                    (entry.isRead ? palette.cardElevated : palette.accent.opacity(0.12)),
                    in: Capsule()
                )
            }
            .buttonStyle(.plain)
            .disabled(entry.isRead)
        }
        .padding(.bottom, 8)
        .onAppear {
            if let body = entry.bodyText, !body.isEmpty, !entry.isRead {
                markRead(at: index)
            }
        }
    }

    private func markRead(at index: Int) {
        guard entries.indices.contains(index), !entries[index].isRead else { return }
        entries[index].isRead = true
        DailyDigestFeedStore.markEntryRead(entries[index], in: books, modelContext: modelContext)
    }

    private func loadBodyIfNeeded(at index: Int, force: Bool = false) async {
        guard entries.indices.contains(index) else { return }
        let entry = entries[index]
        if !force, let text = entry.bodyText, !text.isEmpty { return }
        guard !loadingEntryIDs.contains(entry.id) else { return }
        guard let book = books.first(where: { $0.id == entry.bookID }) else { return }
        let ordered = book.sortedChapters
        guard ordered.indices.contains(entry.chapterIndex) else { return }
        let chapter = ordered[entry.chapterIndex]

        if let cached = chapter.cachedContent, !cached.isEmpty {
            entries[index].bodyText = cached
            return
        }

        loadingEntryIDs.insert(entry.id)
        defer { loadingEntryIDs.remove(entry.id) }

        let descriptor = BookDescriptor(book: book)
        let meta = ChapterMeta(
            index: chapter.index,
            title: chapter.title,
            url: chapter.url,
            byteOffset: chapter.byteOffset,
            byteLength: chapter.byteLength
        )

        do {
            let content: String
            if book.sourceType == .customAPI {
                let provider = CustomAPIProvider(config: apiConfig.snapshot)
                content = try await provider.fetchContent(for: descriptor, chapter: meta)
            } else if let record = bookSources.first(where: { $0.sourceURL == book.sourceIdentifier }),
                      let parsed = record.parsedSource {
                let provider = LegadoProvider(source: parsed)
                content = try await provider.fetchContent(for: descriptor, chapter: meta)
            } else {
                throw BookProviderError.parseError("未找到该书对应的在线书源")
            }
            chapter.cachedContent = content
            try? modelContext.save()
            if entries.indices.contains(index) && entries[index].id == entry.id {
                entries[index].bodyText = content
            }
        } catch {
            failedEntryMessages[entry.id] = error.localizedDescription
        }
    }
}
