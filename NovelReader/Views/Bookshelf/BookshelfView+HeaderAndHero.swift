import SwiftData
import SwiftUI

extension BookshelfView {
    // MARK: - Header & Search

    var updateRadarCard: some View {
        @Bindable var settings = settings
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("追更雷达", systemImage: "dot.radiowaves.left.and.right")
                    .font(.bookSerif(size: 18, weight: .semibold))
                Spacer(minLength: 8)
                Button(updateRadar.isRunning ? "取消检查" : "一键检查") {
                    if updateRadar.isRunning { updateRadar.cancel() }
                    else { Task { await checkOnlineBooksForUpdates() } }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.accent)
                .disabled(appPrivacyLocked || ttsPlayer.isPrivacyLocked)
                .accessibilityIdentifier("bookshelf.updateRadar.check")
            }
            if updateRadar.isRunning {
                HStack(spacing: 8) {
                    ProgressView().tint(palette.accent)
                    Text("正在检查 \(updateRadar.completedCount)/\(updateRadar.entries.count) 本")
                        .font(.system(.caption, design: .monospaced))
                }
                .foregroundStyle(palette.inkSecondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(palette.cardElevated, in: Capsule())
                .accessibilityIdentifier("bookshelf.updateRadar.progress")
            }
            Toggle("自动预缓存最新章", isOn: $settings.shelfPrecacheLatestChapter)
                .font(.caption)
                .tint(palette.accent)
                .disabled(updateRadar.isRunning || appPrivacyLocked || ttsPlayer.isPrivacyLocked)
                .accessibilityIdentifier("bookshelf.updateRadar.precache")
            if !updateRadar.entries.isEmpty {
                Text(updateRadar.summary).font(.caption.monospacedDigit())
                DisclosureGroup("本批详情") {
                    ForEach(updateRadar.entries) { entry in
                        HStack(alignment: .top) {
                            Text(entry.title).font(.bookSerif(size: 14)).lineLimit(2)
                            Spacer(minLength: 8)
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(radarStateLabel(entry.state)).font(.system(.caption, design: .monospaced))
                                if let message = entry.cacheMessage { Text(message).font(.caption2) }
                            }
                            .multilineTextAlignment(.trailing)
                        }
                        .padding(.vertical, 3)
                    }
                }
                .font(.caption)
                .tint(palette.accent)
            }
            Text("默认 3 路 · 单书含排队及预缓存限时 30 秒")
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)
        }
        .foregroundStyle(palette.inkPrimary)
        .padding(14)
        .studyCard(palette, cornerRadius: 14)
    }

    private func radarStateLabel(_ state: BookshelfUpdateRadar.State) -> String {
        switch state {
        case .checking: return "检查中"
        case .caching(let count): return "新增 \(count) 章 · 预缓存中"
        case .success(let count): return count > 0 ? "成功 · 新增 \(count) 章" : "成功 · 无新增"
        case .failed(let message): return "失败 · \(message)"
        case .cancelled: return "已取消"
        }
    }
    var studyHeader: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 3) {
                Text("私人书房 · \(books.count) 册藏书")
                    .font(.caption)
                    .foregroundStyle(palette.inkMuted)

                Text("书架")
                    .font(.bookSerif(size: 32, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
            }

            Spacer()

            HStack(spacing: 10) {
                NavigationLink {
                    ReadingStatsView()
                } label: {
                    Image(systemName: "chart.bar.doc.horizontal")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(palette.inkPrimary)
                        .frame(width: 38, height: 38)
                        .background(palette.cardSurface, in: Circle())
                        .overlay(Circle().strokeBorder(palette.cardBorder, lineWidth: 0.8))
                }
                .accessibilityLabel("阅读手账")

                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        showSearchBar.toggle()
                        if !showSearchBar { searchText = "" }
                    }
                } label: {
                    Image(systemName: showSearchBar ? "xmark" : "magnifyingglass")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(palette.inkPrimary)
                        .frame(width: 38, height: 38)
                        .background(palette.cardSurface, in: Circle())
                        .overlay(Circle().strokeBorder(palette.cardBorder, lineWidth: 0.8))
                }
                .accessibilityLabel("搜索书架")

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        settings.shelfIsGrid.toggle()
                    }
                } label: {
                    Image(systemName: settings.shelfIsGrid ? "list.bullet" : "books.vertical")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(palette.inkPrimary)
                        .frame(width: 38, height: 38)
                        .background(palette.cardSurface, in: Circle())
                        .overlay(Circle().strokeBorder(palette.cardBorder, lineWidth: 0.8))
                }
                .accessibilityLabel(settings.shelfIsGrid ? "切换清单视图" : "切换书架视图")

                Button {
                    presentBookFilePicker()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .frame(width: 38, height: 38)
                        .background(palette.primaryButtonBg, in: Circle())
                        .shadow(color: palette.shelfShadow, radius: 6, y: 3)
                }
                .disabled(isProcessingImport)
                .accessibilityLabel("导入本地书籍")
            }
        }
    }

    var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(palette.inkMuted)
            TextField("搜索书名或作者...", text: $searchText)
                .textInputAutocapitalization(.never)
                .foregroundStyle(palette.inkPrimary)
            if !searchText.isEmpty {
                Button { searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(palette.inkMuted)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(palette.cardBorder, lineWidth: 0.8))
    }

    // MARK: - Hero "Currently Reading" Stage

    func heroReadingCard(book: Book) -> some View {
        let currentChapterTitle = book.sortedChapters.indices.contains(book.currentChapterIndex)
            ? book.sortedChapters[book.currentChapterIndex].title
            : "准备开始阅读"

        return HStack(spacing: 18) {
            HardcoverBookView(book: book, showBellyBand: true, cornerRadius: 8)
                .frame(width: 102, height: 146)
                .matchedTransitionSource(id: "hero-\(book.id)", in: shelfNamespace)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text("正在阅读")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(palette.accent.opacity(0.12), in: Capsule())

                    Text(book.sourceType.displayName)
                        .font(.system(size: 10.5))
                        .foregroundStyle(palette.inkMuted)
                }

                Text(book.title)
                    .font(.bookSerif(size: 20, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(2)

                Text(currentChapterTitle)
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)

                HStack(spacing: 8) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(palette.inkPrimary.opacity(0.10))
                            Capsule()
                                .fill(palette.accent)
                                .frame(width: max(6, geo.size.width * book.readingProgress))
                        }
                    }
                    .frame(height: 5)

                    Text("\(Int(book.readingProgress * 100))%")
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(palette.inkSecondary)
                }
                .padding(.top, 2)

                Button {
                    openBook(book, zoomSourceID: "hero-\(book.id)")
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: book.isAudioBook ? "headphones" : (book.isMangaBook ? "photo.on.rectangle.angled" : (book.isVideoBook ? "play.rectangle.fill" : "book.pages.fill")))
                            .font(.caption)
                        Text(book.isAudioBook ? "继续听书" : (book.isMangaBook ? "继续看漫" : (book.isVideoBook ? "继续追剧" : "继续阅读")))
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(palette.primaryButtonFg)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(palette.primaryButtonBg, in: Capsule())
                }
                .padding(.top, 4)
            }
        }
        .padding(18)
        .background {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [palette.cardSurface, palette.cardElevated],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .shadow(
                    color: palette.shelfShadow,
                    radius: palette.usesHardShadow ? 0 : 14,
                    x: palette.usesHardShadow ? 3 : 0,
                    y: palette.usesHardShadow ? 3 : 7
                )
        }
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(palette.cardBorder, lineWidth: palette.cardBorderWidth)
        )
        .onTapGesture {
            openBook(book, zoomSourceID: "hero-\(book.id)")
        }
        .contextMenu {
            bookContextMenu(for: book)
        }
    }

    var groupFilterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(availableGroups, id: \.self) { group in
                    let isSelected = selectedGroup == group
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            selectedGroup = group
                        }
                    } label: {
                        Text(group)
                            .font(.caption.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? palette.primaryButtonFg : palette.inkSecondary)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 6)
                            .background(isSelected ? palette.primaryButtonBg : palette.cardSurface, in: Capsule())
                            .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: isSelected ? 0 : 0.8))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    func bookContextMenu(for book: Book) -> some View {
        if book.sourceType == .localTXT {
            Button { repairingBook = book } label: {
                Label("修复目录", systemImage: "list.bullet.clipboard")
            }
        }
        Button {
            book.isPinned.toggle()
            try? modelContext.save()
        } label: {
            Label(book.isPinned ? "取消置顶" : "置顶书籍", systemImage: book.isPinned ? "pin.slash" : "pin.fill")
        }

        Button {
            groupInputText = book.shelfGroup
            groupingBook = book
        } label: {
            Label(book.shelfGroup.isEmpty ? "加入分组" : "修改分组（\(book.shelfGroup)）", systemImage: "folder")
        }

        if book.resolvedMediaCategory == .novel {
            let boundPackName = themeManager.boundThemePackName(for: book.id)
            Menu {
                Button {
                    themeManager.bindTheme(nil, for: book.id)
                } label: {
                    HStack {
                        Text("跟随全局主题")
                        if boundPackName == nil {
                            Image(systemName: "checkmark")
                        }
                    }
                }
                Divider()
                ForEach(themeManager.allPacks) { pack in
                    Button {
                        themeManager.bindTheme(pack.id, for: book.id)
                    } label: {
                        HStack {
                            Text(pack.name)
                            if themeManager.boundThemePackID(for: book.id) == pack.id {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                Label(
                    boundPackName.map { "专属主题（\($0)）" } ?? "绑定本书专属主题",
                    systemImage: "paintpalette"
                )
            }
        }

        Button {
            coverPickingBook = book
            showCoverPicker = true
        } label: {
            Label("从相册更换书封", systemImage: "photo")
        }

        if book.coverLocalPath != nil {
            Button {
                book.coverLocalPath = nil
                try? modelContext.save()
            } label: {
                Label("恢复默认精装书封", systemImage: "arrow.uturn.backward")
            }
        }

        if !book.isAudioBook && !book.isMangaBook && !book.isVideoBook {
            Menu {
                Button {
                    Task { await exportBook(book, asEPUB: false) }
                } label: {
                    Label("导出为标准 TXT", systemImage: "doc.plaintext")
                }
                Button {
                    Task { await exportBook(book, asEPUB: true) }
                } label: {
                    Label("导出为标准 EPUB 电子书", systemImage: "book.closed")
                }
            } label: {
                Label("导出离线书籍", systemImage: "square.and.arrow.up")
            }
        }

        Button(role: .destructive) {
            deleteBook(book)
        } label: {
            Label("移出书架", systemImage: "trash")
        }
    }
}
