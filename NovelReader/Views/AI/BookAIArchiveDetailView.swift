import SwiftData
import SwiftUI
import UIKit

/// Lightweight asynchronous book cover thumbnail reused across AI Companion Hub and Book Archive Detail.
/// Mirrors `BookCardView` by supporting local covers and remote `CachedCoverImage` (with referer).
struct AICompanionBookMiniCover: View {
    let book: Book
    let palette: AppSkinPalette
    var width: CGFloat = 48
    var height: CGFloat = 66

    @State private var localImage: UIImage?

    var body: some View {
        ZStack {
            if let localImage {
                Image(uiImage: localImage)
                    .resizable()
                    .scaledToFill()
            } else if let remoteStr = book.coverRemoteURL, !remoteStr.isEmpty {
                CachedCoverImage(urlString: remoteStr, referer: book.sourceIdentifier) {
                    fallbackPlaceholder
                }
            } else {
                fallbackPlaceholder
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(palette.cardBorder, lineWidth: 0.6)
        )
        .task(id: "\(book.id.uuidString)-\(book.coverLocalPath ?? "")") {
            let bookID = book.id
            let localPath = book.coverLocalPath
            localImage = await Self.loadLocalCover(bookID: bookID, localPath: localPath)
        }
    }

    private var fallbackPlaceholder: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(palette.accent.opacity(palette.isDarkAppearance ? 0.20 : 0.12))
            VStack(spacing: 3) {
                Image(systemName: "book.closed.fill")
                    .font(.system(size: max(14, width * 0.30)))
                    .foregroundStyle(palette.accent.opacity(0.75))
                Text(String(book.title.prefix(4)))
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 3)
            }
        }
    }

    private nonisolated static func loadLocalCover(bookID: UUID, localPath: String?) async -> UIImage? {
        if let localPath, !localPath.isEmpty,
           let img = await LocalCoverImageCache.loadImage(bookID: bookID, relativePath: localPath, isCBZ: false) {
            return img
        }
        return await LocalCoverImageCache.loadImage(bookID: bookID, relativePath: "cover.jpg", isCBZ: false)
    }
}

/// Level-2 per-book AI Knowledge Archive ("单书 AI 档案室") displaying all persisted AI data
/// (Characters, Foreshadowing, Worldbuilding Codex, Plot Digests, Saved Conversations) with
/// strict spoiler-bounded reading progress and one-tap incremental full-span collection.
struct BookAIArchiveDetailView: View {
    enum ArchiveSection: String, CaseIterable, Identifiable {
        case timeline = "时间线"
        case mindMap = "脑图"
        case characters = "人物"
        case clues = "伏笔"
        case codex = "设定"
        case digests = "摘要"
        case sessions = "对话"

        var id: String { rawValue }
    }

    @Environment(\.modelContext) private var modelContext

    let book: Book
    let palette: AppSkinPalette
    var onOpenCompanion: (() -> Void)? = nil
    var onJumpToChapter: ((Int) -> Void)? = nil

    @State private var memoryStore = AICompanionMemoryStore.shared
    @State private var clueStore = ForeshadowingStore.shared
    @State private var codexStore = WorldbuildingCodexStore.shared
    @State private var collector = AICompanionAutoCollector.shared

    @State private var selectedSection: ArchiveSection = .characters
    @State private var characters: [BookCharacterEntry] = []
    @State private var showCharacterGraph = false
    @State private var showPodcastSheet = false
    @State private var companionSheetSeed: CompanionSheetSeed? = nil
    @State private var inspectingSession: AICompanionSessionRecord? = nil
    @State private var exportedMarkdownURL: URL? = nil
    @State private var exportMessage: String? = nil
    @State private var isRunningCleanup = false
    @Namespace private var sectionNamespace

    private struct CompanionSheetSeed: Identifiable {
        let id = UUID()
        let query: String
    }

    private var spoilerCeilingIndex: Int {
        let watermark = memoryStore.collectionWatermark(for: book.id)?.lastCollectedChapterIndex ?? -1
        return max(book.currentChapterIndex, watermark)
    }

    private var bookClues: [ForeshadowingClue] {
        clueStore.clues(for: book.id).filter { $0.chapterIndex <= spoilerCeilingIndex }
    }

    private var bookCodex: [WorldbuildingEntry] {
        codexStore.entries(for: book.id, throughChapterIndex: max(0, spoilerCeilingIndex))
    }

    private var bookDigests: [AICompanionPlotDigest] {
        _ = memoryStore.revision
        return memoryStore.digests(for: book.id, throughChapterIndex: max(0, spoilerCeilingIndex))
    }

    private var bookSessions: [AICompanionSessionRecord] {
        _ = memoryStore.revision
        return memoryStore.sessions(for: book.id)
    }

    private var collectionStatus: AICompanionBookCollectionStatus {
        collector.status(for: book.id)
    }

    private var pendingRange: ClosedRange<Int>? {
        _ = memoryStore.revision
        return memoryStore.pendingCollectionRange(for: book.id, throughChapterIndex: book.currentChapterIndex)
    }

    private var timelineStages: [BookStoryTimelineStage] {
        AICompanionArchiveMaintenance.buildStoryTimeline(
            digests: bookDigests,
            characters: characters,
            clues: bookClues
        )
    }

    var body: some View {
        // iOS 1 MB stack guard: separates ScrollView content from outer toolbar/sheet chain.
        AnyView(ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                BookAIArchiveHeaderCard(
                    book: book,
                    watermark: memoryStore.collectionWatermark(for: book.id),
                    pendingRange: pendingRange,
                    status: collectionStatus,
                    palette: palette,
                    onCollect: { force in
                        collector.collect(
                            book: book,
                            throughChapterIndex: book.currentChapterIndex,
                            forceRecollectCurrent: force,
                            modelContext: modelContext
                        )
                    },
                    onCancelCollect: {
                        collector.cancel(bookID: book.id)
                    }
                )

                if let exportMessage {
                    Text(exportMessage)
                        .font(.caption)
                        .foregroundStyle(palette.accent)
                        .padding(11)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .studyCard(palette, cornerRadius: 12)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                SeriesUniverseSharedArchiveCard(book: book, palette: palette)

                sectionTabBar
                    .animation(AppMotion.snappy, value: selectedSection)

                activeSectionContent
                    .id(selectedSection)
            }
            .animation(AppMotion.snappy, value: exportMessage)
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 32)
        })
        .studyCanvas(palette)
        .navigationTitle(book.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                BookAIArchiveToolbarMenu(
                    palette: palette,
                    hasCharacters: !characters.isEmpty,
                    hasCharactersOrCodex: !characters.isEmpty || !bookCodex.isEmpty,
                    isRunningCleanup: isRunningCleanup,
                    onLocalCleanup: {
                        let report = AICompanionArchiveMaintenance.runLocalCleanup(
                            bookID: book.id,
                            modelContext: modelContext
                        )
                        reloadCharacters()
                        exportMessage = report.summaryText
                    },
                    onAICleanup: { runAICleanup() },
                    onSyncTTSCast: {
                        let assigned = TTSMultiCharacterCastStore.shared.syncFromCharacterArchive(
                            entries: characters,
                            for: book.id
                        )
                        exportMessage = assigned > 0
                            ? "已为 \(assigned) 位角色分配有声剧专属音色，并开启多角色剧场朗读。"
                            : "本书角色均已配置过有声剧音色，已保持当前配音方案。"
                    },
                    onSyncHighlightRules: {
                        let count = HighlightRuleStore.shared.importFromAIArchive(
                            characterNames: characters.map(\.name),
                            codexNames: bookCodex.map(\.name),
                            bookTitle: book.title
                        )
                        exportMessage = count > 0
                            ? "已将本书 AI 人物与设定同步为 \(count) 组正文高亮规则。"
                            : "本书 AI 人物/设定高亮规则已是最新。"
                    },
                    onOpenPodcast: { showPodcastSheet = true },
                    onExportMarkdown: { exportBookArchiveMarkdown() },
                    onExportPackage: { exportShareableArchivePackage() }
                )

                Button {
                    openCompanion(seed: "")
                } label: {
                    Text("进入对话")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                }
            }
        }
        .onAppear { reloadCharacters() }
        .onChange(of: memoryStore.revision) { _, _ in reloadCharacters() }
        .onChange(of: collectionStatus.phase) { _, _ in reloadCharacters() }
        .sheet(isPresented: $showPodcastSheet) {
            AIDualHostPodcastSheet(book: book)
        }
        .sheet(isPresented: $showCharacterGraph) {
            CharacterRelationGraphSheet(
                book: book,
                currentChapterIndex: max(0, spoilerCeilingIndex),
                onJumpToChapter: onJumpToChapter.map { jump in
                    { chIdx, _ in
                        showCharacterGraph = false
                        jump(chIdx)
                    }
                }
            )
        }
        .sheet(item: $companionSheetSeed) { seed in
            let targetBookID = book.id
            let targetIdx = book.currentChapterIndex
            let activeChapter: Chapter? = {
                var desc = FetchDescriptor<Chapter>(
                    predicate: #Predicate<Chapter> { $0.book?.id == targetBookID && $0.index == targetIdx }
                )
                desc.fetchLimit = 1
                return try? modelContext.fetch(desc).first
            }()
            let currentChapterTitle = activeChapter?.title ?? "第 \(targetIdx + 1) 章"
            let currentChapterText = activeChapter?.cachedContent ?? ""
            AIReadingCompanionSheet(
                book: book,
                currentChapterIndex: book.currentChapterIndex,
                currentChapterTitle: currentChapterTitle,
                currentChapterText: currentChapterText,
                initialQuery: seed.query,
                onJumpToChapter: onJumpToChapter
            )
        }
        .sheet(item: $inspectingSession) { session in
            BookAISessionTranscriptSheet(
                session: session,
                palette: palette,
                onContinueInCompanion: {
                    inspectingSession = nil
                    openCompanion(seed: "")
                }
            )
        }
        .sheet(isPresented: Binding(
            get: { exportedMarkdownURL != nil },
            set: { if !$0 { exportedMarkdownURL = nil } }
        )) {
            if let url = exportedMarkdownURL {
                NotesActivityShareSheet(items: [url])
            }
        }
    }

    private var sectionTabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ArchiveSection.allCases) { section in
                    let isSelected = selectedSection == section
                    let count = count(for: section)
                    Button {
                        withAnimation(AppMotion.snappy) {
                            selectedSection = section
                        }
                    } label: {
                        Text("\(section.rawValue) (\(count))")
                            .font(.caption.weight(isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? palette.primaryButtonFg : palette.inkSecondary)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 34)
                            .background {
                                if isSelected {
                                    Capsule()
                                        .fill(palette.accent)
                                        .matchedGeometryEffect(id: "archive-section-pill", in: sectionNamespace)
                                } else {
                                    Capsule()
                                        .fill(palette.cardSurface.opacity(palette.isDarkAppearance ? 0.65 : 0.9))
                                        .overlay(Capsule().stroke(palette.cardBorder, lineWidth: 0.6))
                                }
                            }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 2)
        }
    }

    @ViewBuilder
    private var activeSectionContent: some View {
        switch selectedSection {
        case .timeline:
            BookArchiveTimelineSection(
                stages: timelineStages,
                palette: palette,
                onJumpToChapter: onJumpToChapter,
                onAskCharacter: { name in
                    openCompanion(seed: "请帮我梳理「\(name)」截至目前的人物身份、立场变化和关键关系。")
                }
            )
        case .mindMap:
            BookPlotMindMapView(
                tree: PlotMindMapBuilder.build(
                    bookTitle: book.title,
                    digests: bookDigests,
                    characters: characters,
                    clues: bookClues,
                    worldbuilding: bookCodex,
                    ceilingChapterIndex: max(0, spoilerCeilingIndex)
                ),
                palette: palette,
                onJumpToChapter: onJumpToChapter,
                onAskAI: { prompt in
                    openCompanion(seed: prompt)
                }
            )
        case .characters:
            BookArchiveCharactersSection(
                book: book,
                characters: characters,
                ceilingChapterIndex: spoilerCeilingIndex,
                palette: palette,
                onOpenGraph: { showCharacterGraph = true },
                onAskCharacter: { name in
                    openCompanion(seed: "请帮我梳理「\(name)」截至目前的人物身份、立场变化和关键关系。")
                }
            )
        case .clues:
            BookArchiveCluesSection(
                clues: bookClues,
                currentChapterIndex: book.currentChapterIndex,
                palette: palette,
                onToggleResolved: { clue in
                    if clue.status == .resolved {
                        clueStore.updateClue(id: clue.id, status: .pending)
                    } else {
                        clueStore.markResolved(
                            id: clue.id,
                            atChapterIndex: book.currentChapterIndex,
                            chapterTitle: "第 \(book.currentChapterIndex + 1) 章"
                        )
                    }
                },
                onDelete: { clueStore.deleteClue(id: $0) },
                onAskClue: { note in
                    openCompanion(seed: "关于伏笔「\(note)」，截至目前有哪些相关线索或回收迹象？")
                }
            )
        case .codex:
            BookArchiveCodexSection(
                bookTitle: book.title,
                bookIntro: book.intro,
                entries: bookCodex,
                palette: palette,
                onDelete: { codexStore.delete(id: $0) },
                onAskTerm: { name in
                    openCompanion(seed: "请结合已读内容，为我详细解释设定「\(name)」。")
                }
            )
        case .digests:
            BookArchiveDigestsSection(
                digests: bookDigests,
                palette: palette,
                onDelete: { memoryStore.deletePlotDigest(bookID: book.id, digestID: $0) }
            )
        case .sessions:
            BookArchiveSessionsSection(
                sessions: bookSessions,
                palette: palette,
                onInspect: { inspectingSession = $0 },
                onDelete: { memoryStore.deleteSession(bookID: book.id, sessionID: $0) }
            )
        }
    }

    private func count(for section: ArchiveSection) -> Int {
        switch section {
        case .timeline: return timelineStages.count
        case .mindMap: return bookDigests.count + characters.count + bookClues.count + bookCodex.count
        case .characters: return characters.count
        case .clues: return bookClues.count
        case .codex: return bookCodex.count
        case .digests: return bookDigests.count
        case .sessions: return bookSessions.count
        }
    }

    private func runAICleanup() {
        guard !isRunningCleanup else { return }
        isRunningCleanup = true
        exportMessage = "正在分析重复人物与称谓分身…"
        Task {
            do {
                let report = try await AICompanionArchiveMaintenance.runAISemanticCleanup(
                    book: book,
                    throughChapterIndex: max(0, spoilerCeilingIndex),
                    modelContext: modelContext
                )
                reloadCharacters()
                exportMessage = report.summaryText
            } catch {
                exportMessage = "AI 清洗失败：\(error.localizedDescription)"
            }
            isRunningCleanup = false
        }
    }

    private func reloadCharacters() {
        characters = BookCharacterStore.entries(
            bookID: book.id,
            throughChapterIndex: max(0, spoilerCeilingIndex),
            in: modelContext
        )
    }

    private func openCompanion(seed: String) {
        if seed.isEmpty, let onOpenCompanion {
            onOpenCompanion()
        } else {
            companionSheetSeed = CompanionSheetSeed(query: seed)
        }
    }

    private func exportBookArchiveMarkdown() {
        let bookID = book.id
        let charItems = characters.map {
            ObsidianBookExportPayload.CharacterItem(name: $0.name, aliases: $0.aliases, summary: $0.summary)
        }
        let digestItems = bookDigests.map {
            ObsidianBookExportPayload.PlotDigestItem(rangeLabel: $0.rangeLabel, summary: $0.summary)
        }
        let genre = BookWorldbuildingGenre.detect(bookTitle: book.title, bookIntro: book.intro, entries: bookCodex)
        let codexItems = bookCodex.map {
            ObsidianBookExportPayload.WorldbuildingItem(
                categoryName: $0.category.displayName(for: genre),
                name: $0.name,
                summary: $0.summary
            )
        }
        let aiHighlights: [ObsidianBookExportPayload.AIHighlightItem] = bookSessions.prefix(5).compactMap { session in
            guard let answer = session.turns.last(where: { $0.role == .assistant && !$0.displayText.isEmpty })?.displayText else {
                return nil
            }
            let q = session.turns.first(where: { $0.role == .user })?.displayText ?? ""
            return ObsidianBookExportPayload.AIHighlightItem(title: session.title, question: q, answer: answer)
        }
        let payload = ObsidianBookExportPayload(
            bookID: bookID,
            title: book.title,
            author: book.author,
            statusLabel: book.readingStatus.displayName,
            progressPercent: Int(book.readingProgress * 100),
            shelfGroup: book.shelfGroup,
            notes: [],
            clues: bookClues,
            vocabEntries: [],
            characters: charItems,
            plotDigests: digestItems,
            worldbuilding: codexItems,
            aiHighlights: aiHighlights
        )
        guard payload.totalItemCount > 0 else {
            exportMessage = "当前暂无可导出的 AI 档案数据"
            return
        }
        let md = ObsidianNotesExportService.renderBookMarkdown(payload: payload, options: ObsidianExportOptions())
        do {
            exportedMarkdownURL = try ObsidianNotesExportService.writeSingleMarkdownFile(
                content: md,
                filenameBase: "\(book.title)-AI伴读档案"
            )
            exportMessage = nil
        } catch {
            exportMessage = "导出失败：\(error.localizedDescription)"
        }
    }

    private func exportShareableArchivePackage() {
        do {
            exportedMarkdownURL = try AICompanionArchivePackageService.exportPackage(
                for: book,
                throughChapterIndex: max(0, spoilerCeilingIndex),
                modelContext: modelContext
            )
            exportMessage = nil
        } catch {
            exportMessage = "打包失败：\(error.localizedDescription)"
        }
    }
}

// MARK: - Subviews (kept small to maintain low SwiftUI Body stack footprint)

private struct BookAIArchiveHeaderCard: View {
    let book: Book
    let watermark: AICompanionCollectionWatermark?
    let pendingRange: ClosedRange<Int>?
    let status: AICompanionBookCollectionStatus
    let palette: AppSkinPalette
    let onCollect: (Bool) -> Void
    let onCancelCollect: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                AICompanionBookMiniCover(book: book, palette: palette, width: 54, height: 74)

                VStack(alignment: .leading, spacing: 5) {
                    Text(book.title)
                        .font(.bookSerif(size: 17, weight: .semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(2)

                    if let watermark {
                        Text("已收集至第 \(watermark.lastCollectedChapterIndex + 1) 章 · 当前读至第 \(book.currentChapterIndex + 1) 章")
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)
                    } else {
                        Text("尚未收集 AI 档案 · 当前读至第 \(book.currentChapterIndex + 1) 章")
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)
                    }

                    HStack(spacing: 8) {
                        if status.isRunning {
                            Button(action: onCancelCollect) {
                                HStack(spacing: 6) {
                                    ProgressView()
                                        .controlSize(.mini)
                                        .tint(palette.primaryButtonFg)
                                    Text("取消")
                                        .font(.caption.weight(.semibold))
                                }
                                .foregroundStyle(palette.primaryButtonFg)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 34)
                                .background(palette.accent, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        } else if let pendingRange {
                            Button {
                                onCollect(false)
                            } label: {
                                Label(
                                    pendingRange.count == 1
                                        ? "收集第 \(pendingRange.upperBound + 1) 章"
                                        : "增量收集 \(pendingRange.count) 章（第\(pendingRange.lowerBound + 1)–\(pendingRange.upperBound + 1)章）",
                                    systemImage: "sparkles"
                                )
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.primaryButtonFg)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 34)
                                .background(palette.accent, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        } else {
                            Button {
                                onCollect(true)
                            } label: {
                                Label("重新收集当前章", systemImage: "arrow.clockwise")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                                    .padding(.horizontal, 12)
                                    .frame(minHeight: 34)
                                    .background(palette.accent.opacity(0.12), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Spacer(minLength: 0)
            }

            if status.phase != .idle && !status.message.isEmpty {
                HStack(spacing: 8) {
                    if status.isRunning {
                        ProgressView().controlSize(.mini).tint(palette.accent)
                    } else {
                        Image(systemName: status.phase == .failed ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(palette.accent)
                    }
                    Text(status.message)
                        .font(.caption)
                        .foregroundStyle(palette.inkPrimary)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(palette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18)
    }
}

private struct BookArchiveCharactersSection: View {
    let book: Book
    let characters: [BookCharacterEntry]
    let ceilingChapterIndex: Int
    let palette: AppSkinPalette
    let onOpenGraph: () -> Void
    let onAskCharacter: (String) -> Void

    @State private var avatarStore = CharacterAvatarStore.shared
    @State private var avatarStudioTarget: BookCharacterEntry? = nil

    private var preferredStyle: CharacterAvatarArtStyle {
        _ = avatarStore.revision
        return avatarStore.stylePreference(for: book.id)
    }

    private var resolvedStyle: CharacterAvatarArtStyle {
        avatarStore.resolvedConcreteStyle(for: book.id, bookTitle: book.title, bookIntro: book.intro)
    }

    private var missingAvatarCount: Int {
        _ = avatarStore.revision
        return characters.filter { !avatarStore.hasAvatar(for: $0.id) }.count
    }

    private var batchProgress: CharacterAvatarBatchProgress? {
        avatarStore.batchProgressByBook[book.id]
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("防剧透 · 截至第 \(max(1, ceilingChapterIndex + 1)) 章")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
                Spacer()
                if !characters.isEmpty {
                    Button(action: onOpenGraph) {
                        Label("关系图谱", systemImage: "point.3.connected.trianglepath.dotted")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 30)
                            .background(palette.accent.opacity(0.10), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            if !characters.isEmpty {
                HStack(spacing: 8) {
                    Menu {
                        ForEach(CharacterAvatarArtStyle.allCases) { style in
                            Button {
                                avatarStore.setStylePreference(style, for: book.id)
                            } label: {
                                Label(
                                    style == .auto
                                        ? "智能匹配（当前：\(CharacterAvatarArtStyle.resolveStyle(preferred: .auto, bookTitle: book.title, bookIntro: book.intro).displayName)）"
                                        : "\(style.displayName) · \(style.shortHint)",
                                    systemImage: preferredStyle == style ? "checkmark" : style.systemImage
                                )
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: preferredStyle.systemImage)
                                .font(.caption2)
                            Text(preferredStyle == .auto ? "画风：自动(\(resolvedStyle.displayName))" : "画风：\(preferredStyle.displayName)")
                                .font(.caption2.weight(.semibold))
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .bold))
                        }
                        .foregroundStyle(palette.inkPrimary)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 32)
                        .background(palette.cardSurface.opacity(palette.isDarkAppearance ? 0.72 : 0.92), in: Capsule())
                        .overlay(Capsule().stroke(palette.cardBorder, lineWidth: 0.6))
                    }

                    Spacer(minLength: 4)

                    if batchProgress?.isRunning == true {
                        Button {
                            avatarStore.cancelBatch(bookID: book.id)
                        } label: {
                            HStack(spacing: 5) {
                                ProgressView().controlSize(.mini).tint(palette.primaryButtonFg)
                                Text("取消生成")
                                    .font(.caption2.weight(.semibold))
                            }
                            .foregroundStyle(palette.primaryButtonFg)
                            .padding(.horizontal, 11)
                            .frame(minHeight: 32)
                            .background(palette.accent, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    } else if missingAvatarCount > 0 {
                        Button {
                            avatarStore.generateMissingAvatars(
                                for: characters,
                                bookID: book.id,
                                bookTitle: book.title,
                                bookIntro: book.intro
                            )
                        } label: {
                            Label("批量生成头像 (\(missingAvatarCount))", systemImage: "sparkles")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(palette.primaryButtonFg)
                                .padding(.horizontal, 11)
                                .frame(minHeight: 32)
                                .background(palette.accent, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }

                if let batchProgress, !batchProgress.message.isEmpty {
                    HStack(spacing: 7) {
                        if batchProgress.isRunning {
                            ProgressView().controlSize(.mini).tint(palette.accent)
                        } else {
                            Image(systemName: "sparkles")
                                .font(.caption2)
                                .foregroundStyle(palette.accent)
                        }
                        Text(batchProgress.message)
                            .font(.caption2)
                            .foregroundStyle(palette.inkSecondary)
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(palette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }

            if characters.isEmpty {
                emptyArchivePlaceholder(
                    icon: "person.text.rectangle",
                    title: "暂无人物档案",
                    subtitle: "点击上方收集按钮或在阅读页轻点卡通伴读精灵，自动归档人物与关系。",
                    palette: palette
                )
            } else {
                ForEach(characters) { entry in
                    HStack(alignment: .top, spacing: 11) {
                        Button {
                            avatarStudioTarget = entry
                        } label: {
                            ZStack(alignment: .bottomTrailing) {
                                CharacterAvatarView(
                                    characterID: entry.id,
                                    name: entry.name,
                                    size: 46,
                                    palette: palette
                                )
                                Image(systemName: avatarStore.hasAvatar(for: entry.id) ? "paintbrush.fill" : "sparkles")
                                    .font(.system(size: 8.5, weight: .bold))
                                    .foregroundStyle(palette.primaryButtonFg)
                                    .padding(3.5)
                                    .background(palette.accent, in: Circle())
                                    .offset(x: 2, y: 2)
                            }
                            .frame(width: 46, height: 46)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("为\(entry.name)生成或更换头像")

                        Button {
                            onAskCharacter(entry.name)
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 6) {
                                    Text(entry.name)
                                        .font(.bookSerif(size: 15, weight: .semibold))
                                        .foregroundStyle(palette.inkPrimary)
                                    if !entry.aliasList.isEmpty {
                                        Text(entry.aliasList.joined(separator: " · "))
                                            .font(.caption2)
                                            .foregroundStyle(palette.inkMuted)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Text(entry.firstSeenChapterIndex == entry.lastSeenChapterIndex
                                         ? "第\(entry.firstSeenChapterIndex + 1)章"
                                         : "第\(entry.firstSeenChapterIndex + 1)→\(entry.lastSeenChapterIndex + 1)章")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(palette.accent)
                                }
                                if !entry.summary.isEmpty {
                                    Text(entry.summary)
                                        .font(.caption)
                                        .foregroundStyle(palette.inkSecondary)
                                        .multilineTextAlignment(.leading)
                                        .lineSpacing(2.5)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(13)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .studyCard(palette, cornerRadius: 14)
                }
            }
        }
        .sheet(item: $avatarStudioTarget) { entry in
            CharacterAvatarStudioSheet(
                entry: entry,
                bookTitle: book.title,
                bookIntro: book.intro,
                palette: palette
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }
}

private struct BookArchiveCluesSection: View {
    let clues: [ForeshadowingClue]
    let currentChapterIndex: Int
    let palette: AppSkinPalette
    let onToggleResolved: (ForeshadowingClue) -> Void
    let onDelete: (UUID) -> Void
    let onAskClue: (String) -> Void

    @State private var showResolved = false

    private var filtered: [ForeshadowingClue] {
        clues.filter { showResolved ? $0.status == .resolved : $0.status == .pending }
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                let pending = clues.filter { $0.status == .pending }.count
                let resolved = clues.filter { $0.status == .resolved }.count
                pill("待回收 \(pending)", active: !showResolved) {
                    showResolved = false
                }
                pill("已回收 \(resolved)", active: showResolved) {
                    showResolved = true
                }
                Spacer()
            }

            if filtered.isEmpty {
                emptyArchivePlaceholder(
                    icon: "sparkle.magnifyingglass",
                    title: showResolved ? "暂无已回收伏笔" : "暂无待回收伏笔",
                    subtitle: "精灵收集会自动记录剧情伏笔与悬念，并按章归档。",
                    palette: palette
                )
            } else {
                ForEach(filtered) { clue in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Text(clue.category.displayName)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(palette.accent)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(palette.accent.opacity(0.12), in: Capsule())
                            Text("第\(clue.chapterIndex + 1)章")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(palette.inkMuted)
                            Spacer()
                            Button {
                                onToggleResolved(clue)
                            } label: {
                                Text(clue.status == .resolved ? "标为待回收" : "标为已回收")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(palette.accent)
                            }
                            .buttonStyle(.plain)
                        }

                        Text(clue.note)
                            .font(.subheadline)
                            .foregroundStyle(palette.inkPrimary)
                            .lineSpacing(2.5)

                        if !clue.excerpt.isEmpty {
                            Text("「\(clue.excerpt)」")
                                .font(.caption2)
                                .foregroundStyle(palette.inkSecondary)
                                .lineLimit(2)
                        }

                        HStack {
                            Button {
                                onAskClue(clue.note)
                            } label: {
                                Label("问伴读", systemImage: "bubble.left")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(palette.accent)
                            }
                            .buttonStyle(.plain)
                            Spacer()
                            Button(role: .destructive) {
                                onDelete(clue.id)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(13)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .studyCard(palette, cornerRadius: 14)
                }
            }
        }
    }

    private func pill(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption2.weight(active ? .semibold : .medium))
                .foregroundStyle(active ? palette.primaryButtonFg : palette.inkSecondary)
                .padding(.horizontal, 10)
                .frame(minHeight: 28)
                .background(active ? palette.accent : palette.cardSurface.opacity(0.7), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct BookArchiveCodexSection: View {
    let bookTitle: String
    let bookIntro: String
    let entries: [WorldbuildingEntry]
    let palette: AppSkinPalette
    let onDelete: (UUID) -> Void
    let onAskTerm: (String) -> Void

    @State private var selectedCategory: WorldbuildingCategory? = nil

    private var genre: BookWorldbuildingGenre {
        BookWorldbuildingGenre.detect(bookTitle: bookTitle, bookIntro: bookIntro, entries: entries)
    }

    private var filtered: [WorldbuildingEntry] {
        guard let selectedCategory else { return entries }
        return entries.filter { $0.category == selectedCategory }
    }

    var body: some View {
        let activeGenre = genre
        let visibleItems = filtered
        LazyVStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    chip("全部", active: selectedCategory == nil) {
                        selectedCategory = nil
                    }
                    ForEach(WorldbuildingCategory.allCases) { cat in
                        chip(cat.displayName(for: activeGenre), active: selectedCategory == cat) {
                            selectedCategory = cat
                        }
                    }
                }
            }

            if visibleItems.isEmpty {
                emptyArchivePlaceholder(
                    icon: "books.vertical",
                    title: "暂无世界观设定",
                    subtitle: activeGenre.codexEmptySubtitle,
                    palette: palette
                )
            } else {
                ForEach(visibleItems) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Text(item.name)
                                .font(.bookSerif(size: 15, weight: .semibold))
                                .foregroundStyle(palette.inkPrimary)
                            Text(item.category.displayName(for: activeGenre))
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(palette.accent)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(palette.accent.opacity(0.10), in: Capsule())
                            Spacer(minLength: 28)
                        }
                        if !item.summary.isEmpty {
                            Text(item.summary)
                                .font(.caption)
                                .foregroundStyle(palette.inkSecondary)
                                .lineSpacing(2.5)
                        }
                        HStack(spacing: 12) {
                            Spacer()
                            Button {
                                onAskTerm(item.name)
                            } label: {
                                Label("追问", systemImage: "bubble.left")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(palette.accent)
                                    .frame(minHeight: 28)
                            }
                            .buttonStyle(.plain)
                            Button(role: .destructive) {
                                onDelete(item.id)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                                    .frame(minWidth: 28, minHeight: 28)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("删除设定「\(item.name)」")
                        }
                    }
                    .padding(13)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .studyCard(palette, cornerRadius: 14)
                }
            }
        }
    }

    private func chip(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption2.weight(active ? .semibold : .medium))
                .foregroundStyle(active ? palette.primaryButtonFg : palette.inkSecondary)
                .padding(.horizontal, 10)
                .frame(minHeight: 28)
                .background(active ? palette.accent : palette.cardSurface.opacity(0.7), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct BookArchiveDigestsSection: View {
    let digests: [AICompanionPlotDigest]
    let palette: AppSkinPalette
    let onDelete: (UUID) -> Void

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 10) {
            if digests.isEmpty {
                emptyArchivePlaceholder(
                    icon: "text.book.closed",
                    title: "暂无剧情摘要",
                    subtitle: "每次收集都会按章节区间保存主线剧情摘要，方便回看前情。",
                    palette: palette
                )
            } else {
                ForEach(digests.reversed()) { digest in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(digest.rangeLabel)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.accent)
                            Spacer()
                            Text(digest.updatedAt, style: .date)
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                            Button(role: .destructive) {
                                onDelete(digest.id)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                            }
                            .buttonStyle(.plain)
                        }
                        Text(digest.summary)
                            .font(.caption)
                            .foregroundStyle(palette.inkPrimary)
                            .lineSpacing(3)
                    }
                    .padding(13)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .studyCard(palette, cornerRadius: 14)
                }
            }
        }
    }
}

private struct BookArchiveSessionsSection: View {
    let sessions: [AICompanionSessionRecord]
    let palette: AppSkinPalette
    let onInspect: (AICompanionSessionRecord) -> Void
    let onDelete: (UUID) -> Void

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 10) {
            if sessions.isEmpty {
                emptyArchivePlaceholder(
                    icon: "bubble.left.and.text.bubble.right",
                    title: "暂无历史对话",
                    subtitle: "点击右上角「进入对话」开始聊这本书，历史记录会自动保存在这里。",
                    palette: palette
                )
            } else {
                ForEach(sessions) { session in
                    Button {
                        onInspect(session)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(session.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.inkPrimary)
                                    .lineLimit(1)
                                Spacer()
                                Text("第\(session.lastChapterIndex + 1)章 · \(session.turns.count) 条")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(palette.accent)
                            }
                            if !session.previewText.isEmpty {
                                Text(session.previewText)
                                    .font(.caption)
                                    .foregroundStyle(palette.inkSecondary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                            HStack {
                                Text(session.updatedAt, style: .relative)
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                                Spacer()
                                Button(role: .destructive) {
                                    onDelete(session.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.caption2)
                                        .foregroundStyle(palette.inkMuted)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(13)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .studyCard(palette, cornerRadius: 14)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

private struct BookAISessionTranscriptSheet: View {
    @Environment(\.dismiss) private var dismiss
    let session: AICompanionSessionRecord
    let palette: AppSkinPalette
    let onContinueInCompanion: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(session.turns) { turn in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(turn.role == .user ? "我" : "AI 伴读")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(turn.role == .user ? palette.inkMuted : palette.accent)
                            Text(turn.displayText)
                                .font(.subheadline)
                                .foregroundStyle(palette.inkPrimary)
                                .lineSpacing(3)
                                .textSelection(.enabled)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .studyCard(palette, cornerRadius: 14)
                    }
                }
                .padding(16)
            }
            .studyCanvas(palette)
            .navigationTitle(session.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(palette.inkSecondary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("继续对话", action: onContinueInCompanion)
                        .foregroundStyle(palette.accent)
                }
            }
        }
    }
}

private struct BookArchiveTimelineSection: View {
    let stages: [BookStoryTimelineStage]
    let palette: AppSkinPalette
    let onJumpToChapter: ((Int) -> Void)?
    let onAskCharacter: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if stages.isEmpty {
                emptyArchivePlaceholder(
                    icon: "timeline.selection",
                    title: "暂无剧情时间线",
                    subtitle: "无需额外 AI 消耗，收集剧情摘要、人物或伏笔后将自动串联成竖向剧情时间轴。",
                    palette: palette
                )
            } else {
                ForEach(Array(stages.enumerated()), id: \.element.id) { idx, stage in
                    HStack(alignment: .top, spacing: 11) {
                        VStack(spacing: 0) {
                            Circle()
                                .fill(palette.accent)
                                .frame(width: 10, height: 10)
                                .padding(.top, 6)
                            if idx < stages.count - 1 {
                                Rectangle()
                                    .fill(palette.accent.opacity(0.26))
                                    .frame(width: 2)
                                    .frame(maxHeight: .infinity)
                            }
                        }
                        .frame(width: 12)

                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(stage.rangeLabel)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(palette.accent.opacity(0.12), in: Capsule())

                                Spacer()

                                if let onJumpToChapter {
                                    Button {
                                        onJumpToChapter(stage.startChapterIndex)
                                    } label: {
                                        Text("回看本章 ›")
                                            .font(.caption2.weight(.medium))
                                            .foregroundStyle(palette.inkSecondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }

                            if !stage.summary.isEmpty {
                                Text(stage.summary)
                                    .font(.caption)
                                    .foregroundStyle(palette.inkPrimary)
                                    .lineSpacing(3)
                            }

                            if !stage.introducedCharacters.isEmpty {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 8) {
                                        ForEach(stage.introducedCharacters) { person in
                                            Button {
                                                onAskCharacter(person.name)
                                            } label: {
                                                HStack(spacing: 5) {
                                                    CharacterAvatarView(
                                                        characterID: person.id,
                                                        name: person.name,
                                                        size: 24,
                                                        palette: palette
                                                    )
                                                    Text(person.name)
                                                        .font(.caption2.weight(.medium))
                                                        .foregroundStyle(palette.inkPrimary)
                                                        .lineLimit(1)
                                                }
                                                .padding(.trailing, 8)
                                                .padding(.leading, 3)
                                                .padding(.vertical, 3)
                                                .background(palette.cardElevated, in: Capsule())
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }

                            if !stage.plantedClues.isEmpty || !stage.resolvedClues.isEmpty {
                                VStack(alignment: .leading, spacing: 4) {
                                    ForEach(stage.plantedClues.prefix(2)) { clue in
                                        HStack(alignment: .top, spacing: 5) {
                                            Text("埋下")
                                                .font(.system(size: 9.5, weight: .semibold))
                                                .foregroundStyle(palette.accent)
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1.5)
                                                .background(palette.accent.opacity(0.12), in: Capsule())
                                            Text(clue.note)
                                                .font(.caption2)
                                                .foregroundStyle(palette.inkSecondary)
                                                .lineLimit(2)
                                        }
                                    }
                                    ForEach(stage.resolvedClues.prefix(2)) { clue in
                                        HStack(alignment: .top, spacing: 5) {
                                            Text("回收")
                                                .font(.system(size: 9.5, weight: .semibold))
                                                .foregroundStyle(palette.primaryButtonFg)
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1.5)
                                                .background(palette.accent, in: Capsule())
                                            Text(clue.note)
                                                .font(.caption2)
                                                .foregroundStyle(palette.inkSecondary)
                                                .lineLimit(2)
                                        }
                                    }
                                }
                            }
                        }
                        .padding(13)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .studyCard(palette, cornerRadius: 14)
                    }
                }
            }
        }
    }
}

@MainActor
private func emptyArchivePlaceholder(
    icon: String,
    title: String,
    subtitle: String,
    palette: AppSkinPalette
) -> some View {
    VStack(spacing: 8) {
        Image(systemName: icon)
            .font(.title2)
            .foregroundStyle(palette.inkMuted)
        Text(title)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(palette.inkPrimary)
        Text(subtitle)
            .font(.caption)
            .foregroundStyle(palette.inkSecondary)
            .multilineTextAlignment(.center)
    }
    .padding(22)
    .frame(maxWidth: .infinity)
    .studyCard(palette, cornerRadius: 16)
}

private struct BookAIArchiveToolbarMenu: View {
    let palette: AppSkinPalette
    let hasCharacters: Bool
    let hasCharactersOrCodex: Bool
    let isRunningCleanup: Bool
    let onLocalCleanup: () -> Void
    let onAICleanup: () -> Void
    let onSyncTTSCast: () -> Void
    let onSyncHighlightRules: () -> Void
    let onOpenPodcast: () -> Void
    let onExportMarkdown: () -> Void
    let onExportPackage: () -> Void

    var body: some View {
        Menu {
            Button(action: onLocalCleanup) {
                Label("快速本地去重（零消耗）", systemImage: "wand.and.rays")
            }

            Button(action: onAICleanup) {
                Label("AI 合并同人分身（如官家/赵玖）", systemImage: "sparkles")
            }
            .disabled(isRunningCleanup)

            if hasCharacters {
                Button(action: onSyncTTSCast) {
                    Label("同步人物志至有声剧配音", systemImage: "person.wave.2")
                }
            }

            if hasCharactersOrCodex {
                Button(action: onSyncHighlightRules) {
                    Label("同步人物/设定至正文高亮", systemImage: "highlighter")
                }
            }

            Button(action: onOpenPodcast) {
                Label {
                    Text("双人 AI 播客导读（可听音频）")
                } icon: {
                    ThemeSlotIconView(slot: .audioPodcast, size: 15, weight: .semibold, customImageSize: 18)
                }
            }

            Divider()

            Button(action: onExportMarkdown) {
                Label("导出本书 Markdown 档案", systemImage: "doc.text")
            }

            Button(action: onExportPackage) {
                Label("分享防剧透档案包 (.guanyearchive)", systemImage: "square.and.arrow.up")
            }
        } label: {
            if isRunningCleanup {
                ProgressView().controlSize(.mini).tint(palette.accent)
            } else {
                Image(systemName: "ellipsis.circle")
                    .font(.subheadline)
            }
        }
        .accessibilityLabel("档案清洗去重与导出")
    }
}
