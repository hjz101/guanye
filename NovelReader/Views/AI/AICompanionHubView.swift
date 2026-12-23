import SwiftData
import SwiftUI

/// Level-1 "AI 伴读" root tab organizing all collected AI companion knowledge by book.
/// Supports iPhone single-column navigation and iPad landscape split view (book list + archive detail).
struct AICompanionHubView: View {
    enum FilterMode: String, CaseIterable, Identifiable {
        case all = "全部书籍"
        case collected = "已有档案"
        case pending = "待收集"

        var id: String { rawValue }
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext
    @Environment(ThemeManager.self) private var themeManager

    @Query(sort: \Book.lastReadAt, order: .reverse) private var books: [Book]
    @Query private var allCharacters: [BookCharacterEntry]

    @State private var memoryStore = AICompanionMemoryStore.shared
    @State private var clueStore = ForeshadowingStore.shared
    @State private var codexStore = WorldbuildingCodexStore.shared
    @State private var mascotStore = AICompanionMascotStore.shared
    @State private var collector = AICompanionAutoCollector.shared

    @State private var searchText = ""
    @State private var filterMode: FilterMode = .all
    @State private var selectedBookID: UUID? = nil
    @State private var showMascotPicker = false
    @State private var showAISettings = false

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var readableBooks: [Book] {
        books.filter { !($0.isPreviewOnly ?? false) && $0.sourceType.mediaCategory == .novel }
    }

    private var characterCountsByBook: [UUID: Int] {
        var counts: [UUID: Int] = [:]
        for entry in allCharacters {
            counts[entry.bookID, default: 0] += 1
        }
        return counts
    }

    private struct BookArchiveSummary: Identifiable {
        let book: Book
        let characterCount: Int
        let clueCount: Int
        let codexCount: Int
        let digestCount: Int
        let sessionCount: Int
        let watermark: AICompanionCollectionWatermark?
        let pendingChapterCount: Int

        var id: UUID { book.id }

        var totalItems: Int {
            characterCount + clueCount + codexCount + digestCount + sessionCount
        }

        var hasAnyData: Bool { totalItems > 0 || watermark != nil }
    }

    private var summaries: [BookArchiveSummary] {
        _ = memoryStore.revision
        let charMap = characterCountsByBook
        let allClues = clueStore.clues
        let allCodex = codexStore.allEntries

        var cluesByBook: [UUID: Int] = [:]
        for c in allClues { cluesByBook[c.bookID, default: 0] += 1 }
        var codexByBook: [UUID: Int] = [:]
        for e in allCodex { codexByBook[e.bookID, default: 0] += 1 }

        return readableBooks.map { book in
            let mem = memoryStore.memory(for: book.id)
            let pending = memoryStore.pendingCollectionRange(for: book.id, throughChapterIndex: book.currentChapterIndex)?.count ?? 0
            return BookArchiveSummary(
                book: book,
                characterCount: charMap[book.id, default: 0],
                clueCount: cluesByBook[book.id, default: 0],
                codexCount: codexByBook[book.id, default: 0],
                digestCount: mem.digests.count,
                sessionCount: mem.sessions.count,
                watermark: mem.collectionWatermark,
                pendingChapterCount: pending
            )
        }
        .sorted { lhs, rhs in
            if lhs.hasAnyData != rhs.hasAnyData { return lhs.hasAnyData }
            let ld = lhs.watermark?.lastCollectedAt ?? lhs.book.lastReadAt
            let rd = rhs.watermark?.lastCollectedAt ?? rhs.book.lastReadAt
            return ld > rd
        }
    }

    private var filteredSummaries: [BookArchiveSummary] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return summaries.filter { item in
            switch filterMode {
            case .all: break
            case .collected: if !item.hasAnyData { return false }
            case .pending: if item.pendingChapterCount == 0 { return false }
            }
            if query.isEmpty { return true }
            return item.book.title.lowercased().contains(query)
                || item.book.author.lowercased().contains(query)
        }
    }

    private var collectedBooksCount: Int {
        summaries.filter(\.hasAnyData).count
    }

    private var totalArchiveItemsCount: Int {
        summaries.reduce(0) { $0 + $1.totalItems }
    }

    private var latestCollectedDate: Date? {
        summaries.compactMap { $0.watermark?.lastCollectedAt }.max()
    }

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let isWideSplit = proxy.size.width >= 820
                if isWideSplit {
                    HStack(spacing: 0) {
                        bookListScrollView(isSplitMode: true)
                            .frame(width: min(380, proxy.size.width * 0.42))
                        Divider().opacity(0.35)
                        splitDetailPane
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                } else {
                    bookListScrollView(isSplitMode: false)
                }
            }
            .studyCanvas(palette)
            .navigationTitle("AI 伴读")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        showMascotPicker = true
                    } label: {
                        AIMascotAvatarView(size: 26)
                            .frame(width: 34, height: 34)
                            .contentShape(Circle())
                    }
                    .accessibilityLabel("伴读卡通形象设置")

                    Button {
                        showAISettings = true
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                            .frame(width: 34, height: 34)
                            .contentShape(Circle())
                    }
                    .accessibilityLabel("AI 伴读模型与用量设置")
                }
            }
            .navigationDestination(for: UUID.self) { bookID in
                if let book = readableBooks.first(where: { $0.id == bookID }) {
                    BookAIArchiveDetailView(book: book, palette: palette)
                }
            }
            .sheet(isPresented: $showMascotPicker) {
                AIMascotPickerSheet(palette: palette)
            }
            .sheet(isPresented: $showAISettings) {
                NavigationStack {
                    AICompanionSettingsView()
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("完成") { showAISettings = false }
                                    .foregroundStyle(palette.accent)
                            }
                        }
                }
            }
        }
    }

    private func bookListScrollView(isSplitMode: Bool) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                AICompanionHubSummaryBanner(
                    collectedBooksCount: collectedBooksCount,
                    totalArchiveItemsCount: totalArchiveItemsCount,
                    latestCollectedDate: latestCollectedDate,
                    mascotName: mascotStore.activeDisplayName,
                    showInReader: mascotStore.showInReader,
                    palette: palette,
                    onTapMascot: { showMascotPicker = true }
                )

                searchAndFilterBar

                if filteredSummaries.isEmpty {
                    emptyStateCard
                } else {
                    ForEach(filteredSummaries) { item in
                        let status = collector.status(for: item.book.id)
                        if isSplitMode {
                            Button {
                                selectedBookID = item.book.id
                            } label: {
                                AICompanionHubBookCard(
                                    book: item.book,
                                    characterCount: item.characterCount,
                                    clueCount: item.clueCount,
                                    codexCount: item.codexCount,
                                    digestCount: item.digestCount,
                                    sessionCount: item.sessionCount,
                                    watermark: item.watermark,
                                    pendingChapterCount: item.pendingChapterCount,
                                    status: status,
                                    isSelected: selectedBookID == item.book.id,
                                    palette: palette,
                                    onQuickCollect: { triggerQuickCollect(for: item) }
                                )
                            }
                            .buttonStyle(.plain)
                        } else {
                            NavigationLink(value: item.book.id) {
                                AICompanionHubBookCard(
                                    book: item.book,
                                    characterCount: item.characterCount,
                                    clueCount: item.clueCount,
                                    codexCount: item.codexCount,
                                    digestCount: item.digestCount,
                                    sessionCount: item.sessionCount,
                                    watermark: item.watermark,
                                    pendingChapterCount: item.pendingChapterCount,
                                    status: status,
                                    isSelected: false,
                                    palette: palette,
                                    onQuickCollect: { triggerQuickCollect(for: item) }
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .trackDockScrollCollapse()
    }

    @ViewBuilder
    private var splitDetailPane: some View {
        let targetID = selectedBookID ?? filteredSummaries.first?.book.id
        if let targetID, let book = readableBooks.first(where: { $0.id == targetID }) {
            BookAIArchiveDetailView(book: book, palette: palette)
                .id(book.id)
        } else {
            VStack(spacing: 10) {
                AIMascotAvatarView(size: 72)
                Text("选择一本书查看 AI 伴读档案")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.inkSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var searchAndFilterBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(palette.inkMuted)
                TextField("按书名或作者筛选档案", text: $searchText)
                    .font(.subheadline)
                    .foregroundStyle(palette.inkPrimary)
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(palette.inkMuted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 38)
            .studyCard(palette, cornerRadius: 12)

            HStack(spacing: 8) {
                ForEach(FilterMode.allCases) { mode in
                    let active = filterMode == mode
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            filterMode = mode
                        }
                    } label: {
                        Text(mode.rawValue)
                            .font(.caption.weight(active ? .semibold : .medium))
                            .foregroundStyle(active ? palette.primaryButtonFg : palette.inkSecondary)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 30)
                            .background(
                                active ? palette.accent : palette.cardSurface.opacity(palette.isDarkAppearance ? 0.65 : 0.9),
                                in: Capsule()
                            )
                            .overlay(
                                Capsule().stroke(active ? Color.clear : palette.cardBorder, lineWidth: 0.6)
                            )
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
        }
    }

    private var emptyStateCard: some View {
        VStack(spacing: 10) {
            AIMascotAvatarView(size: 68)
            Text(readableBooks.isEmpty ? "书架还没有小说书籍" : "没有匹配的伴读档案")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)
            Text(readableBooks.isEmpty
                 ? "导入或加入小说后，在阅读正文轻点右下角卡通伴读精灵，即可自动收集人物、伏笔、设定与剧情摘要。"
                 : "换个筛选条件，或打开一本书点击伴读精灵开始收集。")
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .studyCard(palette, cornerRadius: 18)
    }

    private func triggerQuickCollect(for item: BookArchiveSummary) {
        if collector.isCollecting(bookID: item.book.id) {
            collector.cancel(bookID: item.book.id)
        } else {
            collector.collect(
                book: item.book,
                throughChapterIndex: item.book.currentChapterIndex,
                forceRecollectCurrent: item.pendingChapterCount == 0,
                modelContext: modelContext
            )
        }
    }
}

private struct AICompanionHubSummaryBanner: View {
    let collectedBooksCount: Int
    let totalArchiveItemsCount: Int
    let latestCollectedDate: Date?
    let mascotName: String
    let showInReader: Bool
    let palette: AppSkinPalette
    let onTapMascot: () -> Void

    var body: some View {
        Button(action: onTapMascot) {
            HStack(spacing: 12) {
                AIMascotAvatarView(size: 48)
                    .padding(4)
                    .background(palette.accent.opacity(0.10), in: Circle())

                VStack(alignment: .leading, spacing: 3) {
                    Text("已整理 \(collectedBooksCount) 本书 · 共收录 \(totalArchiveItemsCount) 项档案")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        Text("\(mascotName) · \(showInReader ? "正文悬浮开启" : "正文悬浮已隐藏")")
                            .font(.caption2)
                            .foregroundStyle(palette.inkSecondary)
                        if let latestCollectedDate {
                            Text("·")
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                            Text(latestCollectedDate, style: .relative)
                                .font(.caption2)
                                .foregroundStyle(palette.accent)
                        }
                    }
                    .lineLimit(1)
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkMuted)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: true)
        }
        .buttonStyle(.plain)
    }
}

private struct AICompanionHubBookCard: View {
    let book: Book
    let characterCount: Int
    let clueCount: Int
    let codexCount: Int
    let digestCount: Int
    let sessionCount: Int
    let watermark: AICompanionCollectionWatermark?
    let pendingChapterCount: Int
    let status: AICompanionBookCollectionStatus
    let isSelected: Bool
    let palette: AppSkinPalette
    let onQuickCollect: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                AICompanionBookMiniCover(book: book, palette: palette, width: 46, height: 64)

                VStack(alignment: .leading, spacing: 5) {
                    Text(book.title)
                        .font(.bookSerif(size: 16, weight: .semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)

                    HStack(spacing: 5) {
                        if let watermark {
                            Text("已收集至第 \(watermark.lastCollectedChapterIndex + 1) 章")
                                .font(.caption2)
                                .foregroundStyle(palette.inkSecondary)
                        } else {
                            Text("尚未收集 · 读至第 \(book.currentChapterIndex + 1) 章")
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                        }

                        if pendingChapterCount > 0 {
                            HStack(spacing: 3) {
                                Circle()
                                    .fill(palette.accent)
                                    .frame(width: 5, height: 5)
                                Text("有 \(pendingChapterCount) 章未收")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                            }
                        }
                    }
                    .lineLimit(1)

                    HStack(spacing: 6) {
                        statPill("人物", count: characterCount)
                        statPill("伏笔", count: clueCount)
                        statPill("设定", count: codexCount)
                        statPill("摘要", count: digestCount)
                    }
                }

                Spacer(minLength: 4)

                Button(action: onQuickCollect) {
                    ZStack {
                        Circle()
                            .fill(palette.accent.opacity(status.isRunning ? 0.16 : 0.10))
                            .frame(width: 40, height: 40)
                        if status.isRunning {
                            ProgressView()
                                .controlSize(.mini)
                                .tint(palette.accent)
                        } else {
                            Image(systemName: pendingChapterCount > 0 ? "arrow.triangle.2.circlepath" : "sparkles")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(palette.accent)
                        }
                    }
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(status.isRunning ? "取消收集" : "一键收集本书未收章节")
            }

            if status.isRunning || (status.phase == .failed && !status.message.isEmpty) {
                HStack(spacing: 6) {
                    if status.isRunning {
                        ProgressView().controlSize(.mini).tint(palette.accent)
                    } else {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(palette.accent)
                    }
                    Text(status.message)
                        .font(.caption2)
                        .foregroundStyle(palette.inkSecondary)
                        .lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(palette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studyCard(palette, cornerRadius: 16)
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(isSelected ? palette.accent : Color.clear, lineWidth: 1.5)
        )
    }

    private func statPill(_ label: String, count: Int) -> some View {
        Text("\(label) \(count)")
            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
            .foregroundStyle(count > 0 ? palette.inkPrimary : palette.inkMuted)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                palette.inkPrimary.opacity(palette.isDarkAppearance ? 0.08 : 0.05),
                in: Capsule()
            )
    }
}
