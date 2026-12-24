import SwiftData
import SwiftUI

extension BookshelfView {
    func batchEditToolbar(books list: [Book]) -> some View {
        HStack(spacing: 10) {
            Button {
                if selectedBookIDs.count == list.count {
                    selectedBookIDs.removeAll()
                } else {
                    selectedBookIDs = Set(list.map(\.id))
                }
            } label: {
                Text(selectedBookIDs.count == list.count && !list.isEmpty ? "全不选" : "全选")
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

    private func shelfSectionHeader(snapshot: ShelfDerivedSnapshot) -> some View {
        let displayedCount = snapshot.displayedBooks.count
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(searchText.isEmpty ? "全部藏书" : "搜索结果（\(displayedCount)）")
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
                        let count = snapshot.mediaCount(for: choice)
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

    var emptyFilteredShelfView: some View {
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

    func toggleBatchSelection(for book: Book) {
        UISelectionFeedbackGenerator().selectionChanged()
        withAnimation(AppMotion.snappy) {
            if selectedBookIDs.contains(book.id) {
                selectedBookIDs.remove(book.id)
            } else {
                selectedBookIDs.insert(book.id)
            }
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
        deleteBooks(targets)
        withAnimation(.easeInOut(duration: 0.2)) {
            isBatchEditing = false
            selectedBookIDs.removeAll()
        }
    }

    // MARK: - Wooden Bookshelf Ledges (Adaptive Columns by Container Width)

    func woodenShelfGrid(snapshot: ShelfDerivedSnapshot) -> some View {
        let list = snapshot.displayedBooks
        let columns = AdaptiveLayoutMetrics.classicShelfColumns(for: containerWidth)
        let chunked = stride(from: 0, to: list.count, by: columns).map { start in
            Array(list[start..<min(start + columns, list.count)])
        }

        return LazyVStack(alignment: .leading, spacing: 14) {
            shelfSectionHeader(snapshot: snapshot)

            if chunked.isEmpty {
                emptyFilteredShelfView
            } else {
                ForEach(Array(chunked.enumerated()), id: \.offset) { _, rowBooks in
                    VStack(spacing: 0) {
                        HStack(alignment: .bottom, spacing: 16) {
                            ForEach(rowBooks) { book in
                                let isSelected = selectedBookIDs.contains(book.id)
                                BookCardView(
                                    book: book,
                                    palette: palette,
                                    progressStyle: settings.shelfProgressStyle,
                                    transitionSourceID: "shelf-\(book.id)"
                                )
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
                                    .ipadHoverLift()
                                    .onTapGesture {
                                        if isBatchEditing {
                                            toggleBatchSelection(for: book)
                                        } else {
                                            openBook(book, zoomSourceID: "shelf-\(book.id)")
                                        }
                                    }
                                    .bookshelfBookLongPress(for: book) {
                                        bookContextMenu(for: book)
                                    }
                            }
                            if rowBooks.count < columns {
                                ForEach(0..<(columns - rowBooks.count), id: \.self) { _ in
                                    Color.clear.frame(maxWidth: .infinity)
                                }
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.bottom, 8)
                    }
                    .padding(.bottom, 10)
                }
            }
        }
    }

    func timelineFilmstripSection(snapshot: ShelfDerivedSnapshot) -> some View {
        let list = snapshot.displayedBooks
        return LazyVStack(alignment: .leading, spacing: 14) {
            shelfSectionHeader(snapshot: snapshot)

            if list.isEmpty {
                emptyFilteredShelfView
            } else {
                BookshelfReadingTimelineView(
                    books: list,
                    palette: palette,
                    isBatchEditing: isBatchEditing,
                    selectedBookIDs: selectedBookIDs,
                    shelfNamespace: shelfNamespace,
                    onToggleSelection: { book in toggleBatchSelection(for: book) },
                    onOpenBook: { book in openBook(book, zoomSourceID: "timeline-\(book.id)") },
                    contextMenuBuilder: { book in bookContextMenu(for: book) }
                )
            }
        }
    }

    func linenListSection(snapshot: ShelfDerivedSnapshot) -> some View {
        let list = snapshot.displayedBooks
        let listColumns = AdaptiveLayoutMetrics.shelfListColumns(for: containerWidth)
        return LazyVStack(alignment: .leading, spacing: 12) {
            shelfSectionHeader(snapshot: snapshot)

            if list.isEmpty {
                emptyFilteredShelfView
            } else if listColumns > 1 {
                let gridItems = Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: listColumns)
                LazyVGrid(columns: gridItems, spacing: 12) {
                    ForEach(list) { book in
                        linenListRowButton(for: book)
                    }
                }
            } else {
                ForEach(list) { book in
                    linenListRowButton(for: book)
                }
            }
        }
    }

    private func linenListRowButton(for book: Book) -> some View {
        let isSelected = selectedBookIDs.contains(book.id)
        return Button {
            if isBatchEditing {
                toggleBatchSelection(for: book)
            } else {
                openBook(book, zoomSourceID: "list-\(book.id)")
            }
        } label: {
            HStack(spacing: 10) {
                if isBatchEditing {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(isSelected ? palette.accent : palette.inkMuted)
                }
                BookListRowView(
                    book: book,
                    palette: palette,
                    progressStyle: settings.shelfProgressStyle,
                    transitionSourceID: "list-\(book.id)"
                )
            }
        }
        .buttonStyle(StudyCardPressStyle(pressedScale: 0.985))
        .ipadHoverHighlight()
        .bookshelfBookLongPress(for: book) {
            bookContextMenu(for: book)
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
                Text("导入本地 TXT / EPUB 小说，或前往「发现」与「搜索」页检索自定义书源与私有书库。")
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
