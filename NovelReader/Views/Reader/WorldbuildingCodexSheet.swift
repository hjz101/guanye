import SwiftUI

/// Worldbuilding & Realm Ladder Codex sheet for managing per-book realms, factions, artifacts, and locations.
struct WorldbuildingCodexSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let bookID: UUID
    let bookTitle: String
    let currentChapterText: String
    var book: Book? = nil
    var currentChapterIndex: Int = 0
    var currentChapterVisibleText: String? = nil
    var onJumpToChapter: ((Int, Int) -> Void)? = nil

    @State private var store = WorldbuildingCodexStore.shared
    @State private var selectedCategory: WorldbuildingCategory? = nil
    @State private var showAddSheet = false
    @State private var arcTargetEntry: WorldbuildingEntry? = nil
    @State private var newCategory: WorldbuildingCategory = .realm
    @State private var newName = ""
    @State private var newSummary = ""
    @State private var newTierRank = 1
    @State private var toastMessage: String? = nil

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var spoilerCeiling: Int? {
        book != nil ? max(0, currentChapterIndex) : nil
    }

    private var genre: BookWorldbuildingGenre {
        BookWorldbuildingGenre.detect(
            bookTitle: bookTitle,
            bookIntro: book?.intro ?? "",
            sampleText: currentChapterText,
            entries: store.entries(for: bookID, throughChapterIndex: spoilerCeiling)
        )
    }

    private var visibleEntries: [WorldbuildingEntry] {
        store.entries(for: bookID, category: selectedCategory, throughChapterIndex: spoilerCeiling)
    }

    var body: some View {
        let activeGenre = genre
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Category filter pills
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            filterChip(title: "全部", isSelected: selectedCategory == nil) {
                                selectedCategory = nil
                            }
                            ForEach(WorldbuildingCategory.allCases) { cat in
                                filterChip(title: cat.displayName(for: activeGenre), isSelected: selectedCategory == cat) {
                                    selectedCategory = cat
                                }
                            }
                        }
                    }

                    // Quick tools: scan chapter + starter templates
                    HStack(spacing: 10) {
                        Button {
                            let added = store.scanAndImport(
                                from: currentChapterText,
                                bookID: bookID,
                                genre: activeGenre,
                                chapterIndex: currentChapterIndex
                            )
                            toastMessage = added > 0 ? "已从本章已读内容提取 \(added) 条设定" : "本章已读内容未发现新的高频设定词条"
                        } label: {
                            Label("扫描本章设定", systemImage: "wand.and.stars")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.primaryButtonFg)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(palette.accent, in: Capsule())
                        }
                        .buttonStyle(.plain)

                        Button {
                            newName = ""
                            newSummary = ""
                            newCategory = selectedCategory ?? .realm
                            showAddSheet = true
                        } label: {
                            Label("手动新增词条", systemImage: "plus")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.accent)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(palette.accent.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    if let toast = toastMessage {
                        Text(toast)
                            .font(.caption)
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(palette.accent.opacity(0.1), in: Capsule())
                    }

                    // Starter templates strip
                    VStack(alignment: .leading, spacing: 8) {
                        Text(activeGenre == .historical ? "一键导入官制 / 体系参考模板" : "一键导入体系模板")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkMuted)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(WorldbuildingStarterTemplate.presets(for: activeGenre)) { preset in
                                    Button {
                                        let added = store.applyTemplate(preset, to: bookID)
                                        toastMessage = added > 0 ? "已导入「\(preset.title)」(\(added) 阶)" : "「\(preset.title)」已在设定集中"
                                    } label: {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(preset.title)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(palette.inkPrimary)
                                            Text(preset.subtitle)
                                                .font(.caption2)
                                                .foregroundStyle(palette.inkMuted)
                                                .lineLimit(1)
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 9)
                                        .frame(width: 210, alignment: .leading)
                                        .studyCard(palette, cornerRadius: 14)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    if visibleEntries.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "stairs")
                                .font(.system(size: 30))
                                .foregroundStyle(palette.accent.opacity(0.7))
                            Text("《\(bookTitle)》暂无世界观设定")
                                .font(.bookSerif(size: 16, weight: .semibold))
                                .foregroundStyle(palette.inkPrimary)
                            Text(activeGenre.codexEmptySubtitle)
                                .font(.caption)
                                .foregroundStyle(palette.inkMuted)
                                .multilineTextAlignment(.center)
                        }
                        .padding(24)
                        .frame(maxWidth: .infinity)
                        .studyCard(palette, cornerRadius: 18)
                    } else {
                        LazyVStack(spacing: 10) {
                            ForEach(visibleEntries) { entry in
                                HStack(alignment: .top, spacing: 10) {
                                    if entry.category == .realm, let rank = entry.tierRank {
                                        Text("Lv.\(rank)")
                                            .font(.caption2.weight(.bold).monospacedDigit())
                                            .foregroundStyle(palette.primaryButtonFg)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 4)
                                            .background(palette.accent, in: Capsule())
                                    } else {
                                        Image(systemName: entry.category.systemImage(for: activeGenre))
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(palette.accent)
                                            .frame(width: 26, height: 26)
                                            .background(palette.accent.opacity(0.12), in: Circle())
                                    }

                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text(entry.name)
                                                .font(.bookSerif(size: 15.5, weight: .semibold))
                                                .foregroundStyle(palette.inkPrimary)
                                            Text(entry.category.displayName(for: activeGenre))
                                                .font(.caption2)
                                                .foregroundStyle(palette.inkMuted)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(palette.cardElevated, in: Capsule())
                                        }
                                        if !entry.summary.isEmpty {
                                            Text(entry.summary)
                                                .font(.caption)
                                                .foregroundStyle(palette.inkSecondary)
                                        }
                                    }
                                    Spacer(minLength: 4)
                                    if book != nil {
                                        Button {
                                            arcTargetEntry = entry
                                        } label: {
                                            Image(systemName: "timeline.selection")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(palette.accent)
                                                .frame(width: 44, height: 44)
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel("追踪「\(entry.name)」出场脉络")
                                    }
                                    Button {
                                        store.delete(id: entry.id)
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.caption)
                                            .foregroundStyle(palette.inkMuted)
                                            .frame(width: 44, height: 44)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(12)
                                .studyCard(palette, cornerRadius: 15)
                            }
                        }
                    }
                }
                .padding(16)
            }
            .studyCanvas(palette)
            .navigationTitle(activeGenre == .historical ? "历史设定与典章词典" : "世界观设定词典")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(palette.accent)
                }
            }
            .sheet(item: $arcTargetEntry) { entry in
                if let book {
                    CharacterArcTimelineSheet(
                        book: book,
                        entityName: entry.name,
                        aliases: [],
                        currentChapterIndex: currentChapterIndex,
                        currentChapterVisibleText: currentChapterVisibleText ?? currentChapterText
                    ) { targetIdx, charOffset in
                        arcTargetEntry = nil
                        dismiss()
                        onJumpToChapter?(targetIdx, charOffset)
                    }
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
                }
            }
            .sheet(isPresented: $showAddSheet) {
                NavigationStack {
                    Form {
                        Section {
                            Picker("分类", selection: $newCategory) {
                                ForEach(WorldbuildingCategory.allCases) { cat in
                                    Text(cat.displayName(for: activeGenre)).tag(cat)
                                }
                            }
                            TextField(activeGenre == .historical ? "词条名称（如：御营司 / 密札批答制）" : "词条名称（如：金丹期 / 青云宗）", text: $newName)
                            if newCategory == .realm {
                                Stepper(activeGenre == .historical ? "品阶排序：第 \(newTierRank) 阶" : "战力阶梯：第 \(newTierRank) 阶", value: $newTierRank, in: 1...30)
                            }
                            TextField("设定说明", text: $newSummary, axis: .vertical)
                                .lineLimit(3...6)
                        }
                        .listRowBackground(palette.cardSurface)
                    }
                    .scrollContentBackground(.hidden)
                    .groupedStudyCanvas(palette)
                    .foregroundStyle(palette.inkPrimary)
                    .tint(palette.accent)
                    .navigationTitle("新增设定词条")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("取消") { showAddSheet = false }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("保存") {
                                store.add(
                                    WorldbuildingEntry(
                                        bookID: bookID,
                                        category: newCategory,
                                        name: newName,
                                        summary: newSummary,
                                        tierRank: newCategory == .realm ? newTierRank : nil,
                                        firstSeenChapterIndex: currentChapterIndex
                                    )
                                )
                                showAddSheet = false
                            }
                            .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
                .presentationDetents([.medium])
            }
        }
    }

    private func filterChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? palette.primaryButtonFg : palette.inkSecondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(isSelected ? palette.accent : palette.cardElevated, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}
