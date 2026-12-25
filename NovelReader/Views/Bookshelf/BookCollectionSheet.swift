import SwiftData
import SwiftUI

/// Multi-media Series / Universe Timeline sheet ("作品合集 / 宇宙时间线").
/// Groups text, audiobook, manga, and video editions or sequential volumes with unified stats & 1-tap switching.
struct BookCollectionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager
    @Query private var sessions: [ReadingSession]

    let books: [Book]
    let onOpenBook: (Book) -> Void

    @State private var store = BookCollectionStore.shared
    @State private var editingCollection: BookCollectionItem?
    @State private var isCreatingNew = false

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var booksByID: [UUID: Book] {
        Dictionary(books.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private var sessionSnapshots: [ReadingSessionSnapshot] {
        sessions.map(\.snapshot)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if store.collections.isEmpty {
                        emptyStateCard
                    } else {
                        ForEach(store.collections) { collection in
                            collectionCard(collection)
                        }
                    }
                }
                .padding(16)
            }
            .studyCanvas(palette)
            .navigationTitle("作品合集 · 宇宙时间线")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(palette.inkSecondary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        isCreatingNew = true
                        editingCollection = BookCollectionItem(name: "")
                    } label: {
                        Label("新建合集", systemImage: "plus")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.accent)
                    }
                }
            }
            .sheet(item: $editingCollection) { item in
                BookCollectionEditorSheet(
                    collection: item,
                    isNew: isCreatingNew,
                    availableBooks: books,
                    onSave: { updated in
                        if isCreatingNew {
                            store.createCollection(
                                name: updated.name,
                                tagline: updated.tagline,
                                memberBookIDs: updated.memberBookIDs,
                                sharesCompanionKnowledge: updated.sharesCompanionKnowledge
                            )
                        } else {
                            store.updateCollection(updated)
                        }
                    }
                )
            }
        }
    }

    private var emptyStateCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "books.vertical.circle")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(palette.accent)
            Text("把同系列与多媒介版本收拢到一起")
                .font(.bookSerif(size: 16, weight: .semibold))
                .foregroundStyle(palette.inkPrimary)
            Text("例如将《绍宋》文字版与有声剧版、或某作者三部曲与番外编成一条作品时间线，合并统计阅读时长并一键切媒介续读。")
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)
                .multilineTextAlignment(.center)
            Button {
                isCreatingNew = true
                editingCollection = BookCollectionItem(name: "")
            } label: {
                Text("创建第一个作品合集")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.primaryButtonFg)
                    .padding(.horizontal, 20)
                    .frame(minHeight: 44)
                    .background(palette.primaryButtonBg, in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .studyCard(palette, cornerRadius: 20)
    }

    private func collectionCard(_ collection: BookCollectionItem) -> some View {
        let members = collection.memberBookIDs.compactMap { booksByID[$0] }
        let summary = BookCollectionStore.summary(
            for: collection,
            booksByID: booksByID,
            sessions: sessionSnapshots
        )

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(collection.name)
                        .font(.bookSerif(size: 17, weight: .bold))
                        .foregroundStyle(palette.inkPrimary)
                    if !collection.tagline.isEmpty {
                        Text(collection.tagline)
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)
                    }
                }
                Spacer()
                Menu {
                    Button("编辑合集与顺序", systemImage: "pencil") {
                        isCreatingNew = false
                        editingCollection = collection
                    }
                    Button("删除合集", systemImage: "trash", role: .destructive) {
                        store.deleteCollection(id: collection.id)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.body)
                        .foregroundStyle(palette.inkSecondary)
                        .frame(width: 36, height: 36)
                }
            }

            HStack(spacing: 8) {
                Text("共 \(summary.memberCount) 部")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(palette.accent.opacity(0.12), in: Capsule())

                if collection.sharesCompanionKnowledge {
                    Label("AI 宇宙互通", systemImage: "sparkles")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(palette.inkSecondary)
                }

                Text("合集时长 \(summary.totalReadingMinutes) 分钟")
                    .font(.caption2)
                    .foregroundStyle(palette.inkSecondary)

                Spacer()

                Text("总进度 \(Int((summary.averageProgress * 100).rounded()))%")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
            }

            ProgressView(value: summary.averageProgress)
                .tint(palette.accent)

            if !members.isEmpty {
                VStack(spacing: 8) {
                    ForEach(Array(members.enumerated()), id: \.element.id) { idx, book in
                        Button {
                            dismiss()
                            onOpenBook(book)
                        } label: {
                            HStack(spacing: 10) {
                                Text("\(idx + 1)")
                                    .font(.caption2.monospacedDigit().weight(.bold))
                                    .foregroundStyle(palette.inkMuted)
                                    .frame(width: 18)

                                HardcoverBookView(book: book, showBellyBand: false, cornerRadius: 5)
                                    .frame(width: 34, height: 46)

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(book.title)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(palette.inkPrimary)
                                        .lineLimit(1)
                                    HStack(spacing: 6) {
                                        Text(book.resolvedMediaCategory.label)
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(palette.accent)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(palette.accent.opacity(0.10), in: Capsule())
                                        Text("第 \(book.currentChapterIndex + 1)/\(max(1, book.totalChapters)) 章")
                                            .font(.caption2)
                                            .foregroundStyle(palette.inkMuted)
                                    }
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                            }
                            .padding(8)
                            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18)
    }
}

private struct BookCollectionEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    @State private var name: String
    @State private var tagline: String
    @State private var selectedBookIDs: [UUID]
    @State private var sharesCompanionKnowledge: Bool

    let originalID: UUID
    let isNew: Bool
    let availableBooks: [Book]
    let onSave: (BookCollectionItem) -> Void

    init(collection: BookCollectionItem, isNew: Bool, availableBooks: [Book], onSave: @escaping (BookCollectionItem) -> Void) {
        self.originalID = collection.id
        self.isNew = isNew
        self.availableBooks = availableBooks
        self.onSave = onSave
        _name = State(initialValue: collection.name)
        _tagline = State(initialValue: collection.tagline)
        _selectedBookIDs = State(initialValue: collection.memberBookIDs)
        _sharesCompanionKnowledge = State(initialValue: collection.sharesCompanionKnowledge)
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        NavigationStack {
            List {
                Section("合集信息") {
                    TextField("合集名称（如：绍宋多媒介合集 / 诡秘宇宙）", text: $name)
                        .studyListRow(palette)
                    TextField("时间线简介（可选）", text: $tagline)
                        .studyListRow(palette)
                    Toggle(isOn: $sharesCompanionKnowledge) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("共享 AI 伴读宇宙知识库")
                                .font(.subheadline)
                                .foregroundStyle(palette.inkPrimary)
                            Text("系列书之间自动互通人物志、世界观设定与跨部伏笔回响（严格防剧透）")
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                        }
                    }
                    .tint(palette.accent)
                    .studyListRow(palette)
                }

                Section("勾选加入书架作品（按勾选顺序排时间线）") {
                    ForEach(availableBooks) { book in
                        let idx = selectedBookIDs.firstIndex(of: book.id)
                        Button {
                            if let idx {
                                selectedBookIDs.remove(at: idx)
                            } else {
                                selectedBookIDs.append(book.id)
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: idx != nil ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(idx != nil ? palette.accent : palette.inkMuted)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(book.title)
                                        .font(.subheadline)
                                        .foregroundStyle(palette.inkPrimary)
                                        .lineLimit(1)
                                    Text(book.author.isEmpty ? "未知作者" : book.author)
                                        .font(.caption2)
                                        .foregroundStyle(palette.inkMuted)
                                }
                                Spacer()
                                if let idx {
                                    Text("#\(idx + 1)")
                                        .font(.caption.monospacedDigit().weight(.bold))
                                        .foregroundStyle(palette.accent)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .studyListRow(palette)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .studyCanvas(palette)
            .navigationTitle(isNew ? "新建作品合集" : "编辑作品合集")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(palette.inkSecondary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        onSave(BookCollectionItem(
                            id: originalID,
                            name: name,
                            tagline: tagline,
                            memberBookIDs: selectedBookIDs,
                            sharesCompanionKnowledge: sharesCompanionKnowledge
                        ))
                        dismiss()
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || selectedBookIDs.isEmpty)
                }
            }
        }
    }
}
