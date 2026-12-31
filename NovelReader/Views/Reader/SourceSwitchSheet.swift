import SwiftData
import SwiftUI

/// Half-screen streaming source switcher: queries all enabled online sources concurrently,
/// displays candidates as soon as each source responds with latency telemetry, and preserves
/// reading progress on the matching chapter when switching.
struct SourceSwitchSheet: View {
    private typealias TimedCandidate = SourceSwitchRanker.RankedEntry

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appPrivacyLocked) private var appPrivacyLocked
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(CustomAPIConfigStore.self) private var apiConfig
    @Environment(ThemeManager.self) private var themeManager
    @Query(filter: #Predicate<BookSourceRecord> { $0.enabled })
    private var enabledSources: [BookSourceRecord]

    let book: Book
    let currentChapterTitle: String
    let onSourceSwitched: () -> Void
    let preserveAudio: Bool
    let autoSwitchBest: Bool
    let onSourceSwitching: () -> Void

    @State private var candidates: [TimedCandidate] = []
    @State private var isSearching = false
    @State private var completedSources = 0
    @State private var totalSources = 0
    @State private var isSwitching = false
    @State private var didAutoSwitch = false
    @State private var errorMessage: String?
    @State private var searchTask: Task<Void, Never>?
    @State private var switchTask: Task<Void, Never>?

    init(book: Book, currentChapterTitle: String, initialCandidates: [SearchBookResult] = [], preserveAudio: Bool = false,
         autoSwitchBest: Bool = false,
         onSourceSwitching: @escaping () -> Void = {}, onSourceSwitched: @escaping () -> Void) {
        self.book = book
        self.currentChapterTitle = currentChapterTitle
        self.onSourceSwitched = onSourceSwitched
        self.preserveAudio = preserveAudio
        self.autoSwitchBest = autoSwitchBest
        self.onSourceSwitching = onSourceSwitching
        let category: BookMediaCategory = preserveAudio ? .audio : book.resolvedMediaCategory
        let filtered = initialCandidates.filter {
            SourceSwitchPolicy.targetType(
                expectedCategory: category,
                candidate: $0,
                sourceInAudioMode: LegadoProvider.isSourceInAudioMode(sourceURL: $0.sourceIdentifier),
                sourceInMangaMode: LegadoProvider.isSourceInMangaMode(sourceURL: $0.sourceIdentifier),
                sourceInVideoMode: LegadoProvider.isSourceInVideoMode(sourceURL: $0.sourceIdentifier)
            ) != nil
        }.map { (item: $0, latencyMs: 0) }
        _candidates = State(initialValue: SourceSwitchRanker.rank(
            candidates: filtered,
            targetTitle: book.title,
            targetAuthor: book.author,
            currentSourceURL: book.sourceIdentifier,
            currentBookURL: book.bookURL,
            prioritizeAlternatives: autoSwitchBest,
            healthRecords: BookSourceHealthStore.shared.records
        ))
    }

    private var isPrivacyLocked: Bool { appPrivacyLocked || OfflineDownloadManager.shared.isPrivacyLocked }
    private var expectedCategory: BookMediaCategory { preserveAudio ? .audio : book.resolvedMediaCategory }
    private var isAudioContext: Bool { expectedCategory == .audio }

    private func targetType(for candidate: SearchBookResult) -> BookSourceType? {
        SourceSwitchPolicy.targetType(
            expectedCategory: expectedCategory,
            candidate: candidate,
            sourceInAudioMode: LegadoProvider.isSourceInAudioMode(sourceURL: candidate.sourceIdentifier),
            sourceInMangaMode: LegadoProvider.isSourceInMangaMode(sourceURL: candidate.sourceIdentifier),
            sourceInVideoMode: LegadoProvider.isSourceInVideoMode(sourceURL: candidate.sourceIdentifier)
        )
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
                            let bestAltID = SourceSwitchRanker.bestAutoRecoveryCandidate(in: candidates)?.id
                            ForEach(candidates) { entry in
                                let item = entry.item
                                let isCurrent = entry.isCurrent
                                let isBestAlt = (entry.id == bestAltID)
                                Button {
                                    switchTask?.cancel()
                                    switchTask = Task { await switchTo(item) }
                                } label: {
                                    VStack(alignment: .leading, spacing: 5) {
                                        HStack(spacing: 6) {
                                            Text(item.title)
                                                .font(.bookSerif(size: 15.5, weight: .semibold))
                                                .foregroundStyle(palette.inkPrimary)
                                                .lineLimit(1)
                                            if isBestAlt {
                                                Text("推荐")
                                                    .font(.system(size: 9.5, weight: .bold))
                                                    .foregroundStyle(palette.primaryButtonFg)
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(palette.accent, in: Capsule())
                                            }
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
                                .disabled(isSwitching || isPrivacyLocked)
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
                        .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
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
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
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
                switchTask?.cancel()
            }
            .onChange(of: OfflineDownloadManager.shared.privacyGeneration) { _, _ in
                searchTask?.cancel()
                switchTask?.cancel()
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func startSearch() {
        guard !isPrivacyLocked else { return }
        searchTask?.cancel()
        searchTask = Task {
            await searchAlternatives()
        }
    }

    private func searchAlternatives() async {
        let queryTitle = book.title
        guard !isPrivacyLocked else { return }
        let sources = enabledSources.compactMap(\.parsedSource).filter { src in
            switch expectedCategory {
            case .audio: return src.isAudioSource || src.bookSourceType == 0
            case .manga: return src.isMangaSource || src.bookSourceType == 0
            case .video: return src.isVideoSource || src.bookSourceType == 0
            case .novel: return src.bookSourceType == 0
            }
        }
        let includeAPI = apiConfig.isEnabled && expectedCategory == .novel
        let apiSnapshot = apiConfig.snapshot

        isSearching = true
        errorMessage = nil
        candidates = []
        completedSources = 0
        totalSources = sources.count + (includeAPI ? 1 : 0)
        defer { isSearching = false }

        guard totalSources > 0 else { return }

        var seenKeys: Set<String> = []
        var collected: [(item: SearchBookResult, latencyMs: Int)] = []

        await withTaskGroup(of: [(item: SearchBookResult, latencyMs: Int)].self) { group in
            if includeAPI {
                group.addTask {
                    let start = ContinuousClock.now
                    let items = (try? await CustomAPIProvider(config: apiSnapshot).search(keyword: queryTitle)) ?? []
                    let ms = Self.durationMillis(since: start)
                    return items.map { ($0, ms) }
                }
            }

            for src in sources {
                group.addTask {
                    let start = ContinuousClock.now
                    let items = (try? await LegadoProvider(source: src).search(keyword: queryTitle)) ?? []
                    let ms = Self.durationMillis(since: start)
                    return items.map { ($0, ms) }
                }
            }

            for await batch in group {
                if Task.isCancelled { break }
                completedSources += 1
                var changed = false
                for entry in batch {
                    guard targetType(for: entry.item) != nil else { continue }
                    let key = "\(entry.item.sourceIdentifier)|\(entry.item.bookURL)"
                    if seenKeys.insert(key).inserted {
                        collected.append(entry)
                        changed = true
                    }
                }
                if changed {
                    candidates = sortCandidates(collected)
                }
            }
        }

        if autoSwitchBest && !didAutoSwitch && !Task.isCancelled && !isSwitching,
           let best = SourceSwitchRanker.bestAutoRecoveryCandidate(in: candidates) {
            didAutoSwitch = true
            await switchTo(best.item)
        }
    }

    private func sortCandidates(_ list: [(item: SearchBookResult, latencyMs: Int)]) -> [TimedCandidate] {
        SourceSwitchRanker.rank(
            candidates: list,
            targetTitle: book.title,
            targetAuthor: book.author,
            currentSourceURL: book.sourceIdentifier,
            currentBookURL: book.bookURL,
            prioritizeAlternatives: autoSwitchBest,
            healthRecords: BookSourceHealthStore.shared.records
        )
    }

    private nonisolated static func durationMillis(since start: ContinuousClock.Instant) -> Int {
        let dur = start.duration(to: .now)
        let seconds = Double(dur.components.seconds) + Double(dur.components.attoseconds) / 1e18
        return max(1, Int(seconds * 1000))
    }

    private func switchTo(_ candidate: SearchBookResult) async {
        guard !isPrivacyLocked, let nextType = targetType(for: candidate) else { return }
        let privacyGeneration = OfflineDownloadManager.shared.privacyGeneration
        let previous = BookDescriptor(book: book)
        let previousDirectory = book.sortedChapters.map(\.id)
        isSwitching = true
        errorMessage = nil
        defer { isSwitching = false }

        let descriptor = BookDescriptor(
            id: book.id,
            title: candidate.title,
            sourceType: nextType,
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

            guard !Task.isCancelled, !isPrivacyLocked, privacyGeneration == OfflineDownloadManager.shared.privacyGeneration,
                  book.sourceType == previous.sourceType, book.sourceIdentifier == previous.sourceIdentifier,
                  book.bookURL == previous.bookURL, book.tocURL == previous.tocURL,
                  book.sortedChapters.map(\.id) == previousDirectory, targetType(for: candidate) == nextType else { return }
            try SourceSwitchMigration.apply(to: book, candidate: candidate, targetType: nextType,
                                            chapters: newChapters, currentChapterTitle: currentChapterTitle, context: modelContext) {
                onSourceSwitching()
                OfflineDownloadManager.shared.cancelDownloads(for: book.id)
            }

            // Episode files use book/index identity, so old-source bytes cannot survive a switch.
            if isAudioContext { AudioEpisodeCache.shared.clearCache(for: book.id) }

            onSourceSwitched()
            dismiss()
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, !isPrivacyLocked else { return }
            errorMessage = "换源失败：\(error.localizedDescription)"
        }
    }
}
