import SwiftData
import SwiftUI

/// Level-2 tab inside `AICompanionMemoryDrawerView` for AI-assisted Foreshadowing tracking & resolution checks.
struct AICompanionForeshadowingTabView: View {
    let book: Book
    let currentChapterIndex: Int
    let isExtractingClues: Bool
    let isCheckingResolutions: Bool
    let statusMessage: String?
    let palette: AppSkinPalette
    let onExtractClues: () -> Void
    let onCheckResolutions: () -> Void
    let onJumpToChapter: ((Int) -> Void)?
    let onAskClue: (String) -> Void

    @State private var store = ForeshadowingStore.shared
    @State private var showResolved = false

    private var allVisibleClues: [ForeshadowingClue] {
        store.clues(for: book.id).filter { $0.chapterIndex <= currentChapterIndex }
    }

    private var filteredClues: [ForeshadowingClue] {
        allVisibleClues.filter { showResolved ? $0.status == .resolved : $0.status == .pending }
    }

    private var pendingCount: Int {
        allVisibleClues.filter { $0.status == .pending }.count
    }

    private var resolvedCount: Int {
        allVisibleClues.filter { $0.status == .resolved }.count
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                filterPill(title: "待回收 \(pendingCount)", active: !showResolved) { showResolved = false }
                filterPill(title: "已回收 \(resolvedCount)", active: showResolved) { showResolved = true }
                Spacer()
                Button {
                    onExtractClues()
                } label: {
                    if isExtractingClues {
                        ProgressView().controlSize(.mini)
                    } else {
                        Label("AI 挖伏笔", systemImage: "sparkle.magnifyingglass")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                    }
                }
                .buttonStyle(.plain)
                .disabled(isExtractingClues || isCheckingResolutions)
            }

            if pendingCount > 0 {
                Button {
                    onCheckResolutions()
                } label: {
                    HStack(spacing: 6) {
                        if isCheckingResolutions {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "checkmark.seal")
                                .font(.caption.weight(.semibold))
                        }
                        Text(isCheckingResolutions ? "正在对照近期章节核对旧伏笔…" : "一键核对：哪些旧伏笔已在近期回收")
                            .font(.caption.weight(.medium))
                        Spacer()
                    }
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(palette.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isExtractingClues || isCheckingResolutions)
            }

            if let statusMessage {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundStyle(palette.accent)
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .studyCard(palette, cornerRadius: 12)
            }

            if filteredClues.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: showResolved ? "checkmark.seal" : "sparkle.magnifyingglass")
                        .font(.title3)
                        .foregroundStyle(palette.inkMuted)
                    Text(showResolved ? "暂无已回收伏笔" : "暂未记录待回收伏笔")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                    Text("点上方「AI 挖伏笔」从已读章节自动提取悬念，所有线索都与伏笔本实时同步。")
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                        .multilineTextAlignment(.center)
                }
                .padding(18)
                .frame(maxWidth: .infinity)
                .studyCard(palette, cornerRadius: 14)
            } else {
                ForEach(filteredClues) { clue in
                    clueRow(clue)
                }
            }
        }
    }

    private func filterPill(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption2.weight(active ? .semibold : .medium))
                .foregroundStyle(active ? palette.primaryButtonFg : palette.inkSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(active ? palette.primaryButtonBg : palette.cardElevated, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func clueRow(_ clue: ForeshadowingClue) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Label(clue.category.displayName, systemImage: clue.category.systemImage)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.accent)
                Spacer()
                if let onJumpToChapter {
                    Button {
                        onJumpToChapter(clue.chapterIndex)
                    } label: {
                        Text("第\(clue.chapterIndex + 1)章 ↗")
                            .font(.caption2.monospacedDigit().weight(.medium))
                            .foregroundStyle(palette.accent)
                    }
                    .buttonStyle(.plain)
                } else {
                    Text("第\(clue.chapterIndex + 1)章")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(palette.inkMuted)
                }
            }

            Text(clue.note.isEmpty ? clue.excerpt : clue.note)
                .font(.caption)
                .foregroundStyle(palette.inkPrimary)
                .lineSpacing(3)

            if !clue.excerpt.isEmpty && !clue.note.isEmpty {
                Text("「\(clue.excerpt)」")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
                    .lineLimit(2)
            }

            if clue.status == .resolved, !clue.resolvedNote.isEmpty {
                Text("已回收：\(clue.resolvedNote)")
                    .font(.caption2)
                    .foregroundStyle(palette.accent)
            }

            HStack(spacing: 12) {
                Button {
                    onAskClue("结合截至当前的已读内容，分析这条伏笔的来龙去脉：\(clue.note.isEmpty ? clue.excerpt : clue.note)")
                } label: {
                    Label("追问", systemImage: "bubble.left")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(palette.inkSecondary)
                }
                .buttonStyle(.plain)

                Button {
                    if clue.status == .resolved {
                        store.updateClue(id: clue.id, status: .pending)
                    } else {
                        store.markResolved(
                            id: clue.id,
                            atChapterIndex: currentChapterIndex,
                            chapterTitle: "第\(currentChapterIndex + 1)章",
                            resolutionNote: "手动标记已回收"
                        )
                    }
                } label: {
                    Label(clue.status == .resolved ? "改回待回收" : "标为已回收", systemImage: clue.status == .resolved ? "arrow.uturn.backward" : "checkmark.circle")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(palette.inkSecondary)
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    store.deleteClue(id: clue.id)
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

/// Level-2 tab inside `AICompanionMemoryDrawerView` for Worldbuilding Codex entries (synced with `WorldbuildingCodexStore`).
struct AICompanionWorldbuildingTabView: View {
    let book: Book
    var currentChapterIndex: Int? = nil
    let isExtractingCodex: Bool
    let statusMessage: String?
    let palette: AppSkinPalette
    let onExtractCodex: () -> Void
    let onAskTerm: (String) -> Void

    @State private var codexStore = WorldbuildingCodexStore.shared
    @State private var selectedCategory: WorldbuildingCategory? = nil

    private var allBookEntries: [WorldbuildingEntry] {
        codexStore.entries(for: book.id, throughChapterIndex: currentChapterIndex)
    }

    private var genre: BookWorldbuildingGenre {
        BookWorldbuildingGenre.detect(bookTitle: book.title, bookIntro: book.intro, entries: allBookEntries)
    }

    private var entries: [WorldbuildingEntry] {
        codexStore.entries(for: book.id, category: selectedCategory, throughChapterIndex: currentChapterIndex)
    }

    var body: some View {
        let activeGenre = genre
        LazyVStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        categoryChip(title: "全部", active: selectedCategory == nil) { selectedCategory = nil }
                        ForEach(WorldbuildingCategory.allCases) { cat in
                            categoryChip(title: cat.displayName(for: activeGenre), active: selectedCategory == cat) { selectedCategory = cat }
                        }
                    }
                }
                Button {
                    onExtractCodex()
                } label: {
                    if isExtractingCodex {
                        ProgressView().controlSize(.mini)
                    } else {
                        Label("AI 提炼", systemImage: "sparkles")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                    }
                }
                .buttonStyle(.plain)
                .disabled(isExtractingCodex)
            }

            if let statusMessage {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundStyle(palette.accent)
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .studyCard(palette, cornerRadius: 12)
            }

            if entries.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "books.vertical")
                        .font(.title3)
                        .foregroundStyle(palette.inkMuted)
                    Text("还没有世界观词条")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                    Text("\(activeGenre.codexEmptySubtitle) 提取结果会自动注入伴读上下文，且阅读页划词支持零延迟秒查。")
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                        .multilineTextAlignment(.center)
                }
                .padding(18)
                .frame(maxWidth: .infinity)
                .studyCard(palette, cornerRadius: 14)
            } else {
                ForEach(entries) { entry in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Image(systemName: entry.category.systemImage(for: activeGenre))
                                .font(.caption2)
                                .foregroundStyle(palette.accent)
                            Text(entry.name)
                                .font(.bookSerif(size: 15, weight: .semibold))
                                .foregroundStyle(palette.inkPrimary)
                            Text(entry.category.displayName(for: activeGenre))
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(palette.inkMuted)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(palette.cardElevated, in: Capsule())
                            Spacer()
                            Button {
                                onAskTerm("结合已读内容详细说说「\(entry.name)」的设定细节与相关情节。")
                            } label: {
                                Text("追问")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(palette.accent)
                            }
                            .buttonStyle(.plain)
                            Button {
                                codexStore.delete(id: entry.id)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                            }
                            .buttonStyle(.plain)
                        }
                        if !entry.summary.isEmpty {
                            Text(entry.summary)
                                .font(.caption)
                                .foregroundStyle(palette.inkSecondary)
                                .lineSpacing(3)
                        }
                    }
                    .padding(13)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .studyCard(palette, cornerRadius: 14)
                }
            }
        }
    }

    private func categoryChip(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption2.weight(active ? .semibold : .medium))
                .foregroundStyle(active ? palette.primaryButtonFg : palette.inkSecondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(active ? palette.primaryButtonBg : palette.cardElevated, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Level-2 tab for linking already-read prequel books in the same series / universe.
struct AICompanionSeriesLinkTabView: View {
    @Query(sort: \Book.lastReadAt, order: .reverse) private var allBooks: [Book]

    let book: Book
    let palette: AppSkinPalette

    @State private var memoryStore = AICompanionMemoryStore.shared

    private var candidateBooks: [Book] {
        allBooks.filter { $0.id != book.id && $0.isInBookshelf }
    }

    private var linkedIDs: Set<UUID> {
        _ = memoryStore.revision
        return Set(memoryStore.linkedPrequelBookIDs(for: book.id))
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            Text("勾选同系列或同世界观的前作后，AI 会以只读方式参考前作已读的剧情记忆、人物志与设定词条（严格遵守前作阅读进度，绝不剧透）。")
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)
                .padding(.horizontal, 4)

            if candidateBooks.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "books.vertical.fill")
                        .font(.title3)
                        .foregroundStyle(palette.inkMuted)
                    Text("书架暂无其他可关联书籍")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                }
                .padding(18)
                .frame(maxWidth: .infinity)
                .studyCard(palette, cornerRadius: 14)
            } else {
                ForEach(candidateBooks) { other in
                    let isLinked = linkedIDs.contains(other.id)
                    let digestCount = memoryStore.digests(for: other.id, throughChapterIndex: max(0, other.currentChapterIndex)).count
                    let codexCount = WorldbuildingCodexStore.shared.entries(for: other.id).count
                    Button {
                        memoryStore.setLinkedPrequel(bookID: book.id, prequelBookID: other.id, linked: !isLinked)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: isLinked ? "checkmark.circle.fill" : "circle")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(isLinked ? palette.accent : palette.inkMuted)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(other.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.inkPrimary)
                                    .lineLimit(1)
                                Text("已读至第 \(other.currentChapterIndex + 1) 章 · 记忆 \(digestCount) · 设定 \(codexCount)")
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                            }
                            Spacer()
                            if isLinked {
                                Text("已关联")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(palette.accent)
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
