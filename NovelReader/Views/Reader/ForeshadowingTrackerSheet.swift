import SwiftUI

struct ForeshadowingTrackerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let bookID: UUID
    let bookTitle: String
    let currentChapterIndex: Int
    let currentChapterTitle: String
    let seedExcerpt: String
    let onJumpToChapter: (Int) -> Void

    @State private var store = ForeshadowingStore.shared
    @State private var statusFilter: ForeshadowingStatus? = nil
    @State private var categoryFilter: ForeshadowingCategory? = nil
    @State private var showComposer = false
    @State private var draftExcerpt = ""
    @State private var draftNote = ""
    @State private var draftCategory: ForeshadowingCategory = .foreshadowing
    @State private var resolvingClue: ForeshadowingClue? = nil
    @State private var resolutionNote = ""

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var bookClues: [ForeshadowingClue] {
        store.clues(for: bookID)
    }

    private var filteredClues: [ForeshadowingClue] {
        bookClues.filter { clue in
            if let statusFilter, clue.status != statusFilter { return false }
            if let categoryFilter, clue.category != categoryFilter { return false }
            return true
        }
    }

    private var pendingCount: Int {
        bookClues.filter { $0.status == .pending }.count
    }

    private var resolvedCount: Int {
        bookClues.filter { $0.status == .resolved }.count
    }

    var body: some View {
        NavigationStack {
            List {
                summarySection

                if showComposer {
                    composerSection
                }

                filterSection

                if filteredClues.isEmpty {
                    ContentUnavailableView(
                        bookClues.isEmpty ? "尚未记录伏笔线索" : "当前筛选下无线索",
                        systemImage: "sparkle.magnifyingglass",
                        description: Text(bookClues.isEmpty
                            ? "在阅读正文时长按段落选择「记伏笔」，或点击右上角「+」随时记下悬念与关键设定。"
                            : "切换状态或分类筛选即可查看全部线索。")
                    )
                    .listRowBackground(Color.clear)
                } else {
                    Section("线索时间线（共 \(filteredClues.count) 条）") {
                        ForEach(filteredClues) { clue in
                            clueRow(clue)
                                .studyListRow(palette)
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button(role: .destructive) {
                                        store.deleteClue(id: clue.id)
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                }
                                .swipeActions(edge: .leading, allowsFullSwipe: false) {
                                    if clue.status == .pending {
                                        Button {
                                            resolutionNote = clue.resolvedNote
                                            resolvingClue = clue
                                        } label: {
                                            Label("标记回收", systemImage: "checkmark.seal")
                                        }
                                        .tint(palette.accent)
                                    } else {
                                        Button {
                                            store.updateClue(id: clue.id, status: .pending)
                                        } label: {
                                            Label("重开待回收", systemImage: "arrow.uturn.backward")
                                        }
                                        .tint(.orange)
                                    }
                                }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .studyCanvas(palette)
            .navigationTitle("伏笔与线索本")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        withAnimation(AppMotion.snappy) {
                            showComposer.toggle()
                        }
                    } label: {
                        Image(systemName: showComposer ? "minus.circle.fill" : "plus.circle.fill")
                            .foregroundStyle(palette.accent)
                    }
                    .accessibilityLabel("新增伏笔")
                }
            }
            .onAppear {
                let trimmed = seedExcerpt.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    draftExcerpt = trimmed
                    showComposer = true
                }
            }
            .alert("标记伏笔已回收", isPresented: Binding(
                get: { resolvingClue != nil },
                set: { if !$0 { resolvingClue = nil } }
            )) {
                TextField("回收说明（选填，例如：第 412 章揭晓真相）", text: $resolutionNote)
                Button("取消", role: .cancel) { resolvingClue = nil }
                Button("绑定当前章并回收") {
                    if let target = resolvingClue {
                        store.markResolved(
                            id: target.id,
                            atChapterIndex: currentChapterIndex,
                            chapterTitle: currentChapterTitle,
                            resolutionNote: resolutionNote
                        )
                    }
                    resolvingClue = nil
                    resolutionNote = ""
                }
            } message: {
                Text("将关联当前阅读章节「\(currentChapterTitle.isEmpty ? "第 \(currentChapterIndex + 1) 章" : currentChapterTitle)」作为回收节点。")
            }
        }
    }

    private var summarySection: some View {
        Section {
            HStack(spacing: 12) {
                kpiTile(title: "待回收", value: "\(pendingCount)", tint: palette.accent)
                kpiTile(title: "已回收", value: "\(resolvedCount)", tint: .green)
                kpiTile(title: "总线索", value: "\(bookClues.count)", tint: palette.inkSecondary)
            }
            .padding(.vertical, 4)
            .studyListRow(palette)
        }
    }

    private func kpiTile(title: String, value: String, tint: Color) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.title3.weight(.bold).monospacedDigit())
                .foregroundStyle(tint)
            Text(title)
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var composerSection: some View {
        Section("新增线索（\(currentChapterTitle.isEmpty ? "第 \(currentChapterIndex + 1) 章" : currentChapterTitle)）") {
            VStack(alignment: .leading, spacing: 10) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(ForeshadowingCategory.allCases) { cat in
                            let selected = draftCategory == cat
                            Button {
                                draftCategory = cat
                            } label: {
                                Label(cat.displayName, systemImage: cat.systemImage)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(selected ? palette.primaryButtonBg : palette.cardElevated, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                TextField("原文片段（选填，长按段落可自动带入）", text: $draftExcerpt, axis: .vertical)
                    .font(.caption)
                    .lineLimit(2...4)
                    .padding(10)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                TextField("写下你的推测、疑点或关键设定…", text: $draftNote, axis: .vertical)
                    .font(.subheadline)
                    .lineLimit(2...5)
                    .padding(10)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                HStack {
                    Spacer()
                    Button("保存线索") {
                        let hasContent = !draftNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || !draftExcerpt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        guard hasContent else { return }
                        store.addClue(
                            bookID: bookID,
                            bookTitle: bookTitle,
                            chapterIndex: currentChapterIndex,
                            chapterTitle: currentChapterTitle.isEmpty ? "第 \(currentChapterIndex + 1) 章" : currentChapterTitle,
                            excerpt: draftExcerpt,
                            note: draftNote.isEmpty ? "标记了一处关键伏笔" : draftNote,
                            category: draftCategory
                        )
                        draftExcerpt = ""
                        draftNote = ""
                        withAnimation(AppMotion.snappy) {
                            showComposer = false
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.primaryButtonFg)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(palette.primaryButtonBg, in: Capsule())
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 4)
            .studyListRow(palette)
        }
    }

    private var filterSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        filterChip(title: "全部状态", active: statusFilter == nil) { statusFilter = nil }
                        ForEach(ForeshadowingStatus.allCases) { st in
                            filterChip(title: st.displayName, active: statusFilter == st) {
                                statusFilter = (statusFilter == st) ? nil : st
                            }
                        }
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        filterChip(title: "全部分类", active: categoryFilter == nil) { categoryFilter = nil }
                        ForEach(ForeshadowingCategory.allCases) { cat in
                            filterChip(title: cat.displayName, active: categoryFilter == cat) {
                                categoryFilter = (categoryFilter == cat) ? nil : cat
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 2)
            .studyListRow(palette)
        }
    }

    private func filterChip(title: String, active: Bool, action: @escaping () -> Void) -> some View {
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
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label(clue.category.displayName, systemImage: clue.category.systemImage)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(palette.accent.opacity(0.12), in: Capsule())

                Text(clue.status.displayName)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(clue.status == .resolved ? .green : (clue.status == .pending ? .orange : palette.inkMuted))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        (clue.status == .resolved ? Color.green : (clue.status == .pending ? Color.orange : palette.inkMuted)).opacity(0.12),
                        in: Capsule()
                    )

                Spacer()

                Button {
                    dismiss()
                    onJumpToChapter(clue.chapterIndex)
                } label: {
                    Text(clue.chapterTitle)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(palette.inkSecondary)
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
            }

            if !clue.excerpt.isEmpty {
                Text("「\(clue.excerpt)」")
                    .font(.bookSerif(size: 13))
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(3)
                    .padding(.leading, 8)
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(palette.accent.opacity(0.55))
                            .frame(width: 2.5)
                    }
            }

            if !clue.note.isEmpty {
                Text(clue.note)
                    .font(.subheadline)
                    .foregroundStyle(palette.inkPrimary)
            }

            if clue.status == .resolved, let resolvedIdx = clue.resolvedChapterIndex {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.turn.down.right")
                        .font(.caption2)
                        .foregroundStyle(.green)
                    Button {
                        dismiss()
                        onJumpToChapter(resolvedIdx)
                    } label: {
                        Text("已于「\(clue.resolvedChapterTitle ?? "第 \(resolvedIdx + 1) 章")」回收")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.green)
                    }
                    .buttonStyle(.plain)
                    if !clue.resolvedNote.isEmpty {
                        Text("· \(clue.resolvedNote)")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                            .lineLimit(1)
                    }
                }
            } else if clue.status == .pending {
                HStack {
                    Spacer()
                    Button {
                        resolutionNote = ""
                        resolvingClue = clue
                    } label: {
                        Label("在当前章标记回收", systemImage: "checkmark.seal")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.accent)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.vertical, 4)
    }
}
