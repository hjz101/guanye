import SwiftData
import SwiftUI

/// Half-screen streaming source switcher: queries all enabled online sources concurrently,
/// displays candidates as soon as each source responds with latency telemetry, and preserves
/// reading progress on the matching chapter when switching.
struct SourceSwitchSheet: View {
    private struct TimedCandidate: Identifiable {
        let item: SearchBookResult
        let latencyMs: Int

        var id: String { "\(item.sourceIdentifier)|\(item.bookURL)" }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(CustomAPIConfigStore.self) private var apiConfig
    @Environment(ThemeManager.self) private var themeManager
    @Query(filter: #Predicate<BookSourceRecord> { $0.enabled })
    private var enabledSources: [BookSourceRecord]

    let book: Book
    let currentChapterTitle: String
    let onSourceSwitched: () -> Void

    @State private var candidates: [TimedCandidate] = []
    @State private var isSearching = false
    @State private var completedSources = 0
    @State private var totalSources = 0
    @State private var isSwitching = false
    @State private var errorMessage: String?
    @State private var searchTask: Task<Void, Never>?

    init(book: Book, currentChapterTitle: String, initialCandidates: [SearchBookResult] = [], onSourceSwitched: @escaping () -> Void) {
        self.book = book
        self.currentChapterTitle = currentChapterTitle
        self.onSourceSwitched = onSourceSwitched
        _candidates = State(initialValue: initialCandidates.map { TimedCandidate(item: $0, latencyMs: 0) })
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                StudyCanvasBackgroundView(palette: palette).ignoresSafeArea()

                VStack(spacing: 0) {
                    if isSearching {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                                .tint(palette.accent)
                            Text("正在并发换源（\(completedSources)/\(max(1, totalSources)) 源已响应）")
                                .font(.caption)
                                .foregroundStyle(palette.inkSecondary)
                                .monospacedDigit()
                            Spacer()
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 9)
                        .background(palette.cardSurface.opacity(0.9))
                        .overlay(alignment: .bottom) {
                            Divider().opacity(0.35)
                        }
                    }

                    if let errorMessage {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(palette.accent)
                            Text(errorMessage)
                                .font(.caption)
                                .foregroundStyle(palette.inkPrimary)
                                .lineLimit(2)
                            Spacer()
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(palette.accent.opacity(0.10))
                    }

                    if candidates.isEmpty && !isSearching {
                        VStack(spacing: 12) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.largeTitle)
                                .foregroundStyle(palette.inkMuted)
                            Text("未找到可切换的其他书源")
                                .font(.bookSerif(size: 17, weight: .semibold))
                                .foregroundStyle(palette.inkPrimary)
                            Button("重新检索") {
                                startSearch()
                            }
                            .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(28)
                    } else if candidates.isEmpty {
                        VStack(spacing: 12) {
                            ProgressView()
                                .tint(palette.accent)
                            Text("正在全源检索《\(book.title)》...")
                                .font(.subheadline)
                                .foregroundStyle(palette.inkSecondary)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        List {
                            ForEach(candidates) { entry in
                                let item = entry.item
                                let isCurrent = (item.sourceIdentifier == book.sourceIdentifier && item.bookURL == book.bookURL)
                                Button {
                                    Task { await switchTo(item) }
                                } label: {
                                    VStack(alignment: .leading, spacing: 5) {
                                        HStack(spacing: 8) {
                                            Text(item.title)
                                                .font(.bookSerif(size: 15.5, weight: .semibold))
                                                .foregroundStyle(palette.inkPrimary)
                                                .lineLimit(1)
                                            Spacer(minLength: 4)
                                            Text("\(entry.latencyMs)ms")
                                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                                .foregroundStyle(entry.latencyMs < 1500 ? palette.accent : palette.inkMuted)
                                            StudyBadge(text: isCurrent ? "当前源" : item.sourceName, palette: palette)
                                        }
                                        HStack(spacing: 8) {
                                            Text(item.author.isEmpty ? "佚名" : item.author)
                                                .font(.caption)
                                                .foregroundStyle(palette.inkSecondary)
                                                .lineLimit(1)
                                            if let latest = item.latestChapter, !latest.isEmpty {
                                                Text("· \(latest)")
                                                    .font(.caption2)
                                                    .foregroundStyle(palette.inkMuted)
                                                    .lineLimit(1)
                                            }
                                        }
                                    }
                                    .padding(.vertical, 4)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .disabled(isSwitching)
                                .studyListRow(palette, highlighted: isCurrent)
                            }
                        }
                        .listStyle(.plain)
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
                    Button {
                        startSearch()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(palette.inkPrimary)
                            .frame(width: 30, height: 30)
                            .contentShape(Circle())
                    }
                    .disabled(isSearching)
                    .accessibilityLabel("重新测速换源")
                }
            }
            .onAppear {
                if candidates.isEmpty && !isSearching {
                    startSearch()
                }
            }
            .onDisappear {
                searchTask?.cancel()
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func startSearch() {
        searchTask?.cancel()
        searchTask = Task {
            await searchAlternatives()
        }
    }

    private func searchAlternatives() async {
        let queryTitle = book.title
        let sources = enabledSources.compactMap(\.parsedSource)
        let includeAPI = apiConfig.isEnabled
        let apiSnapshot = apiConfig.snapshot

        isSearching = true
        errorMessage = nil
        candidates = []
        completedSources = 0
        totalSources = sources.count + (includeAPI ? 1 : 0)
        defer { isSearching = false }

        guard totalSources > 0 else { return }

        var seenKeys: Set<String> = []
        var collected: [TimedCandidate] = []

        await withTaskGroup(of: [TimedCandidate].self) { group in
            if includeAPI {
                group.addTask {
                    let start = ContinuousClock.now
                    let items = (try? await CustomAPIProvider(config: apiSnapshot).search(keyword: queryTitle)) ?? []
                    let ms = Self.durationMillis(since: start)
                    return items.map { TimedCandidate(item: $0, latencyMs: ms) }
                }
            }

            for src in sources {
                group.addTask {
                    let start = ContinuousClock.now
                    let items = (try? await LegadoProvider(source: src).search(keyword: queryTitle)) ?? []
                    let ms = Self.durationMillis(since: start)
                    return items.map { TimedCandidate(item: $0, latencyMs: ms) }
                }
            }

            for await batch in group {
                if Task.isCancelled { break }
                completedSources += 1
                var changed = false
                for entry in batch {
                    if seenKeys.insert(entry.id).inserted {
                        collected.append(entry)
                        changed = true
                    }
                }
                if changed {
                    candidates = sortCandidates(collected)
                }
            }
        }
    }

    private func sortCandidates(_ list: [TimedCandidate]) -> [TimedCandidate] {
        let normBookTitle = AggregatedSearchBook.normalizeTitle(book.title)
        return list.sorted { lhs, rhs in
            let lCurrent = (lhs.item.sourceIdentifier == book.sourceIdentifier && lhs.item.bookURL == book.bookURL)
            let rCurrent = (rhs.item.sourceIdentifier == book.sourceIdentifier && rhs.item.bookURL == book.bookURL)
            if lCurrent != rCurrent { return lCurrent }

            let lExact = AggregatedSearchBook.normalizeTitle(lhs.item.title) == normBookTitle
            let rExact = AggregatedSearchBook.normalizeTitle(rhs.item.title) == normBookTitle
            if lExact != rExact { return lExact }

            if lhs.latencyMs != rhs.latencyMs { return lhs.latencyMs < rhs.latencyMs }
            return lhs.item.sourceName < rhs.item.sourceName
        }
    }

    private nonisolated static func durationMillis(since start: ContinuousClock.Instant) -> Int {
        let dur = start.duration(to: .now)
        let seconds = Double(dur.components.seconds) + Double(dur.components.attoseconds) / 1e18
        return max(1, Int(seconds * 1000))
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
            case .legadoSource, .legadoAudio, .legadoManga, .legadoVideo:
                guard let record = enabledSources.first(where: { $0.sourceURL == candidate.sourceIdentifier }),
                      let src = record.parsedSource else {
                    throw BookProviderError.notConfigured("书源不存在")
                }
                newChapters = try await LegadoProvider(source: src).fetchChapters(for: descriptor)
            case .localTXT, .localEPUB, .localAudio, .localPDF, .localCBZ:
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
