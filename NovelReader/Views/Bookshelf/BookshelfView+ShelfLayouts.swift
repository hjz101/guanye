import SwiftData
import SwiftUI

extension BookshelfView {
    var batchEditToolbar: some View {
        HStack(spacing: 10) {
            Button {
                if selectedBookIDs.count == filteredBooks.count {
                    selectedBookIDs.removeAll()
                } else {
                    selectedBookIDs = Set(filteredBooks.map(\.id))
                }
            } label: {
                Text(selectedBookIDs.count == filteredBooks.count && !filteredBooks.isEmpty ? "全不选" : "全选")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
            }
            .buttonStyle(.plain)

            Text("已选 \(selectedBookIDs.count) 本")
                .font(.caption.monospacedDigit())
                .foregroundStyle(palette.inkSecondary)

            Spacer()

            Button {
                batchGroupInput = ""
                showBatchGroupAlert = true
            } label: {
                Label("分组", systemImage: "folder")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(selectedBookIDs.isEmpty ? palette.inkMuted : palette.inkPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(palette.cardElevated, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(selectedBookIDs.isEmpty)

            Button {
                showBatchDeleteConfirm = true
            } label: {
                Label("移出", systemImage: "trash")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(selectedBookIDs.isEmpty ? palette.inkMuted : palette.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(palette.accent.opacity(selectedBookIDs.isEmpty ? 0.05 : 0.14), in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(selectedBookIDs.isEmpty)

            Button("完成") {
                withAnimation(.easeInOut(duration: 0.2)) {
                    isBatchEditing = false
                    selectedBookIDs.removeAll()
                }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(palette.primaryButtonFg)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(palette.primaryButtonBg, in: Capsule())
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .studyCard(palette, cornerRadius: 16)
    }

    private var shelfSectionHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(searchText.isEmpty ? "全部藏书" : "搜索结果（\(filteredBooks.count)）")
                    .font(.bookSerif(size: 17, weight: .semibold))
                    .foregroundStyle(palette.inkSecondary)

                // Compact media filter trigger capsule ("全部 ▾" / "小说 ▾" / "漫画 ▾" / "听书 ▾" / "短剧 ▾")
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                        isMediaFilterExpanded.toggle()
                    }
                } label: {
                    let isFiltered = selectedMediaFilter != nil
                    HStack(spacing: 4) {
                        Text(selectedMediaFilter?.label ?? "全部")
                            .font(.caption2.weight(.semibold))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8.5, weight: .bold))
                            .rotationEffect(.degrees(isMediaFilterExpanded ? 180 : 0))
                    }
                    .foregroundStyle(isFiltered ? palette.accent : palette.inkPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        isFiltered ? palette.accent.opacity(0.14) : palette.cardSurface,
                        in: Capsule()
                    )
                    .overlay(
                        Capsule().strokeBorder(
                            (isMediaFilterExpanded || isFiltered) ? palette.accent.opacity(0.55) : palette.cardBorder,
                            lineWidth: isMediaFilterExpanded ? 1.1 : 0.75
                        )
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("筛选藏书类型")

                Spacer(minLength: 4)

                Menu {
                    ForEach(ShelfSortOrder.allCases) { order in
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                settings.shelfSortOrder = order
                            }
                        } label: {
                            HStack {
                                Text(order.displayName)
                                if settings.shelfSortOrder == order {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(settings.shelfSortOrder.displayName)
                            .font(.caption2.weight(.medium))
                    }
                    .foregroundStyle(palette.inkSecondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(palette.cardSurface, in: Capsule())
                    .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: 0.7))
                }

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isBatchEditing.toggle()
                        selectedBookIDs.removeAll()
                    }
                } label: {
                    Text(isBatchEditing ? "完成" : "整理")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(isBatchEditing ? palette.primaryButtonFg : palette.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            isBatchEditing ? palette.primaryButtonBg : palette.accent.opacity(0.12),
                            in: Capsule()
                        )
                }
                .buttonStyle(.plain)
            }

            if isMediaFilterExpanded {
                let choices = BookMediaCategory.popoutChoices(selected: selectedMediaFilter)
                HStack(spacing: 8) {
                    ForEach(Array(choices.enumerated()), id: \.offset) { _, choice in
                        let isAllChoice = (choice == nil)
                        let count = mediaCount(for: choice)
                        Button {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                                selectedMediaFilter = choice
                                isMediaFilterExpanded = false
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: choice?.systemImage ?? "square.grid.2x2")
                                    .font(.system(size: 10, weight: .semibold))
                                Text(choice?.label ?? "全部")
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                Text("\(count)")
                                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                                    .foregroundStyle(isAllChoice ? palette.accent.opacity(0.85) : palette.inkMuted)
                            }
                            .foregroundStyle(isAllChoice ? palette.accent : palette.inkPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 7)
                            .background(
                                isAllChoice ? palette.accent.opacity(0.12) : palette.cardSurface,
                                in: Capsule()
                            )
                            .overlay(
                                Capsule().strokeBorder(
                                    isAllChoice ? palette.accent.opacity(0.35) : palette.cardBorder,
                                    lineWidth: 0.8
                                )
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .move(edge: .top)),
                    removal: .opacity.combined(with: .move(edge: .top))
                ))
            }
        }
        .clipped()
    }

    private var emptyFilteredShelfView: some View {
        VStack(spacing: 12) {
            Text(selectedMediaFilter.map { "书架暂无「\($0.label)」藏品" } ?? "没有找到匹配的藏书")
                .font(.subheadline)
                .foregroundStyle(palette.inkMuted)

            if selectedMediaFilter != nil {
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                        selectedMediaFilter = nil
                        isMediaFilterExpanded = false
                    }
                } label: {
                    Text("返回全部藏书")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(palette.accent.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.vertical, 32)
    }

    private func toggleBatchSelection(for book: Book) {
        if selectedBookIDs.contains(book.id) {
            selectedBookIDs.remove(book.id)
        } else {
            selectedBookIDs.insert(book.id)
        }
    }

    func applyBatchGroup(_ groupName: String) {
        let targets = books.filter { selectedBookIDs.contains($0.id) }
        for book in targets {
            book.shelfGroup = groupName
        }
        try? modelContext.save()
        withAnimation(.easeInOut(duration: 0.2)) {
            isBatchEditing = false
            selectedBookIDs.removeAll()
        }
    }

    func deleteSelectedBooks() {
        let targets = books.filter { selectedBookIDs.contains($0.id) }
        for book in targets {
            deleteBook(book)
        }
        withAnimation(.easeInOut(duration: 0.2)) {
            isBatchEditing = false
            selectedBookIDs.removeAll()
        }
    }

    // MARK: - Wooden Bookshelf Ledges (3 books per plank)

    var woodenShelfGrid: some View {
        let chunked = stride(from: 0, to: filteredBooks.count, by: 3).map { start in
            Array(filteredBooks[start..<min(start + 3, filteredBooks.count)])
        }

        return VStack(alignment: .leading, spacing: 14) {
            shelfSectionHeader

            if chunked.isEmpty {
                emptyFilteredShelfView
            } else {
                ForEach(Array(chunked.enumerated()), id: \.offset) { _, rowBooks in
                    VStack(spacing: 0) {
                        HStack(alignment: .bottom, spacing: 16) {
                            ForEach(rowBooks) { book in
                                let isSelected = selectedBookIDs.contains(book.id)
                                BookCardView(book: book, palette: palette)
                                    .frame(maxWidth: .infinity)
                                    .overlay(alignment: .topTrailing) {
                                        if isBatchEditing {
                                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                                .font(.system(size: 20, weight: .semibold))
                                                .foregroundStyle(isSelected ? palette.accent : palette.inkMuted)
                                                .background(palette.cardSurface.opacity(0.92), in: Circle())
                                                .padding(4)
                                        }
                                    }
                                    .opacity(isBatchEditing && !isSelected ? 0.72 : 1)
                                    .matchedTransitionSource(id: "shelf-\(book.id)", in: shelfNamespace)
                                    .onTapGesture {
                                        if isBatchEditing {
                                            toggleBatchSelection(for: book)
                                        } else {
                                            openBook(book, zoomSourceID: "shelf-\(book.id)")
                                        }
                                    }
                                    .contextMenu {
                                        bookContextMenu(for: book)
                                    }
                            }
                            if rowBooks.count < 3 {
                                ForEach(0..<(3 - rowBooks.count), id: \.self) { _ in
                                    Color.clear.frame(maxWidth: .infinity)
                                }
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.bottom, 8)

                        // Customizable shelf plank (honors ThemePack `shelfPlankStyle`)
                        shelfPlankView
                    }
                    .padding(.bottom, 10)
                }
            }
        }
    }

    @ViewBuilder
    private var shelfPlankView: some View {
        switch palette.shelfPlankStyle {
        case .warmWood:
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(palette.shelfGradient)
                    .frame(height: 13)
                    .shadow(color: palette.shelfShadow, radius: 8, y: 6)

                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.white.opacity(colorScheme == .dark ? 0.08 : 0.38))
                    .frame(height: 1.5)
                    .padding(.horizontal, 2)
            }
        case .darkWalnut:
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.32, green: 0.23, blue: 0.17),
                                Color(red: 0.20, green: 0.14, blue: 0.10)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(height: 13)
                    .shadow(color: palette.shelfShadow, radius: 9, y: 6)

                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.white.opacity(0.12))
                    .frame(height: 1.2)
                    .padding(.horizontal, 2)
            }
        case .minimalLine:
            Rectangle()
                .fill(palette.cardBorder)
                .frame(height: 1)
                .padding(.horizontal, 4)
                .padding(.top, 2)
        case .frostedGlass:
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(palette.cardSurface.opacity(0.35))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(palette.cardBorder, lineWidth: 0.7)
                )
                .frame(height: 10)
                .shadow(color: palette.shelfShadow.opacity(0.45), radius: 6, y: 4)
        case .none:
            Color.clear.frame(height: 4)
        }
    }

    var linenListSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            shelfSectionHeader

            if filteredBooks.isEmpty {
                emptyFilteredShelfView
            } else {
                ForEach(filteredBooks) { book in
                    let isSelected = selectedBookIDs.contains(book.id)
                    Button {
                        if isBatchEditing {
                            toggleBatchSelection(for: book)
                        } else {
                            openBook(book, zoomSourceID: "hero-\(book.id)")
                        }
                    } label: {
                        HStack(spacing: 10) {
                            if isBatchEditing {
                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 20, weight: .semibold))
                                    .foregroundStyle(isSelected ? palette.accent : palette.inkMuted)
                            }
                            BookListRowView(book: book, palette: palette)
                        }
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        bookContextMenu(for: book)
                    }
                }
            }
        }
    }

    // MARK: - Empty Study View

    var emptyStudyView: some View {
        VStack(spacing: 20) {
            ZStack {
                Circle()
                    .fill(palette.cardElevated)
                    .frame(width: 96, height: 96)
                Image(systemName: "books.vertical.fill")
                    .font(.system(size: 38))
                    .foregroundStyle(palette.accent)
            }

            VStack(spacing: 8) {
                Text("案头尚无藏书")
                    .font(.bookSerif(size: 24, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                Text("导入本地 TXT / EPUB 小说，或前往「发现」页检索示例书库与自定义书源。")
                    .font(.subheadline)
                    .foregroundStyle(palette.inkSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }

            Button {
                presentBookFilePicker()
            } label: {
                Label("导入本地书籍", systemImage: "plus")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.primaryButtonFg)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 13)
                    .background(palette.primaryButtonBg, in: Capsule())
                    .shadow(color: palette.shelfShadow, radius: 10, y: 5)
            }
            .padding(.top, 6)
        }
        .padding(32)
    }
}
