import SwiftData
import SwiftUI

extension BookshelfView {
    // MARK: - Header & Search

    var updateRadarCard: some View {
        @Bindable var settings = settings
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    ThemeSlotIconView(slot: .bookshelfRadar, size: 16, weight: .semibold)
                        .foregroundStyle(palette.accent)
                    Text("追更雷达")
                        .font(.bookSerif(size: 18, weight: .semibold))
                        .lineLimit(1)
                }
                .fixedSize(horizontal: true, vertical: false)

                Spacer(minLength: 8)

                Button(updateRadar.isRunning ? "取消检查" : "一键检查") {
                    if updateRadar.isRunning { updateRadar.cancel() }
                    else { Task { await checkOnlineBooksForUpdates() } }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.accent)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .disabled(appPrivacyLocked || ttsPlayer.isPrivacyLocked)
                .accessibilityIdentifier("bookshelf.updateRadar.check")

                Button {
                    closeRadarPanel()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(palette.inkMuted)
                        .frame(width: 28, height: 28)
                        .background(palette.cardElevated, in: Circle())
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭追更雷达")
                .accessibilityIdentifier("bookshelf.updateRadar.close")
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    DailyDigestRadarTriggerPill(books: books, palette: palette)

                    Button {
                        sheetRouter.present(.updateCalendar)
                    } label: {
                        Text("追更日历")
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .foregroundStyle(palette.inkSecondary)
                            .padding(.horizontal, 12)
                            .frame(height: 34)
                            .background(palette.cardElevated, in: Capsule())
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        sheetRouter.present(.fattenGoalManager)
                    } label: {
                        Text("养肥提醒")
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .foregroundStyle(palette.inkSecondary)
                            .padding(.horizontal, 12)
                            .frame(height: 34)
                            .background(palette.cardElevated, in: Capsule())
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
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
            Toggle("后台静默追更通知", isOn: Binding(
                get: { BackgroundUpdateNotifier.shared.isEnabled },
                set: { newValue in
                    Task { await BackgroundUpdateNotifier.shared.setEnabledWithPermissionCheck(newValue) }
                }
            ))
            .font(.caption)
            .tint(palette.accent)
            if BackgroundUpdateNotifier.shared.notificationPermissionDenied {
                Text("未授予系统通知权限，请在 iOS 设置中开启「观页」通知。")
                    .font(.caption2)
                    .foregroundStyle(palette.destructiveInk)
            }
            if !updateRadar.entries.isEmpty {
                let ripeCount = books.filter(\.isFattenGoalReached).count
                Text(ripeCount > 0 ? "\(updateRadar.summary) · 养肥池 \(ripeCount) 本已肥可宰" : updateRadar.summary)
                    .font(.caption.monospacedDigit())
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
        .animation(AppMotion.snappy, value: updateRadar.isRunning)
        .animation(AppMotion.snappy, value: updateRadar.entries.isEmpty)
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
        studyHeader(snapshot: makeShelfDerivedSnapshot())
    }

    func studyHeader(snapshot: ShelfDerivedSnapshot) -> some View {
        let activeScopeLabel: String = {
            if let media = selectedMediaFilter { return media.label }
            return selectedGroup == "全部" ? "\(snapshot.shelfBooks.count) 册" : selectedGroup
        }()

        return HStack(alignment: .center, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("书架")
                    .font(.appTitle(size: 32, weight: .bold, palette: palette))
                    .foregroundStyle(palette.inkPrimary)

                Menu {
                    Section("分组筛选") {
                        ForEach(snapshot.availableGroups, id: \.self) { group in
                            Button {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    selectedGroup = group
                                }
                            } label: {
                                if selectedGroup == group {
                                    Label(group, systemImage: "checkmark")
                                } else {
                                    Text(group)
                                }
                            }
                        }
                    }

                    Section("媒介类型") {
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) { selectedMediaFilter = nil }
                        } label: {
                            if selectedMediaFilter == nil {
                                Label("全部类型", systemImage: "checkmark")
                            } else {
                                Text("全部类型")
                            }
                        }
                        ForEach(BookMediaCategory.allCases) { category in
                            let count = snapshot.mediaCount(for: category)
                            if count > 0 || selectedMediaFilter == category {
                                Button {
                                    withAnimation(.easeInOut(duration: 0.18)) { selectedMediaFilter = category }
                                } label: {
                                    let title = "\(category.label) (\(count))"
                                    if selectedMediaFilter == category {
                                        Label(title, systemImage: "checkmark")
                                    } else {
                                        Text(title)
                                    }
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(activeScopeLabel)
                            .font(.caption.weight(.medium))
                            .monospacedDigit()
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .foregroundStyle(selectedGroup != "全部" || selectedMediaFilter != nil ? palette.accent : palette.inkSecondary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .liquidGlassSurface(
                        palette,
                        in: Capsule(),
                        interactive: true,
                        tintOverride: (selectedGroup != "全部" || selectedMediaFilter != nil) ? palette.accent.opacity(0.12) : nil
                    )
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 8)

            // Unified Native Liquid Glass Action Capsule
            HStack(spacing: 0) {
                NavigationLink {
                    ReadingStatsView()
                } label: {
                    ThemeSlotIconView(slot: .bookshelfStats, size: 15, weight: .medium)
                        .foregroundStyle(palette.inkPrimary)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("阅读手账")

                Menu {
                    Button {
                        presentBookFilePicker()
                    } label: {
                        ThemeMenuLabel(title: "从文件导入书籍 / 主题 / 书源", slot: .bookshelfImportFile)
                    }
                    Button {
                        sheetRouter.present(.webArticleImport)
                    } label: {
                        ThemeMenuLabel(title: "收录网页长文（稍后阅读）", slot: .bookshelfWebArticle)
                    }
                } label: {
                    ThemeSlotIconView(slot: .bookshelfImport, size: 16, weight: .semibold)
                        .foregroundStyle(palette.inkPrimary)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .disabled(isProcessingImport)
                .accessibilityLabel("导入书籍或收录网页")

                Menu {
                    Button {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                            showSearchBar.toggle()
                            if !showSearchBar { searchText = "" }
                        }
                    } label: {
                        ThemeMenuLabel(
                            title: showSearchBar ? "收起书架搜索" : "搜索书架",
                            slot: .bookshelfSearch
                        )
                    }

                    Button {
                        sheetRouter.present(.globalFullTextSearch)
                    } label: {
                        ThemeMenuLabel(
                            title: "全书库正文与笔记全文检索",
                            slot: .bookshelfFullTextSearch
                        )
                    }

                    Menu {
                        ForEach(BookshelfLayoutMode.allCases) { mode in
                            Button {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                                    settings.shelfLayoutMode = mode
                                }
                            } label: {
                                if settings.shelfLayoutMode == mode {
                                    Label(mode.displayName, systemImage: "checkmark")
                                } else {
                                    Label(mode.displayName, systemImage: mode.systemImage)
                                }
                            }
                        }

                        if settings.shelfLayoutMode.isInteractiveShowcase {
                            Divider()
                            Button {
                                withAnimation(AppMotion.fluid) {
                                    settings.shelfShowcaseFullscreen = false
                                }
                            } label: {
                                Label(
                                    "展区 + 下方藏书网格",
                                    systemImage: settings.shelfShowcaseFullscreen ? "rectangle.split.1x2" : "checkmark"
                                )
                            }
                            Button {
                                withAnimation(AppMotion.fluid) {
                                    settings.shelfShowcaseFullscreen = true
                                }
                            } label: {
                                Label(
                                    "全屏沉浸展区",
                                    systemImage: settings.shelfShowcaseFullscreen ? "checkmark" : "arrow.up.left.and.arrow.down.right"
                                )
                            }
                        }
                    } label: {
                        ThemeMenuLabel(
                            title: "书架视图（\(settings.shelfLayoutMode.displayName)）",
                            slot: .bookshelfLayoutMode,
                            fallbackSymbol: settings.shelfLayoutMode.systemImage
                        )
                    }

                    Menu {
                        ForEach(BookshelfProgressStyle.allCases) { style in
                            Button {
                                withAnimation(AppMotion.fluid) {
                                    settings.shelfProgressStyle = style
                                }
                            } label: {
                                if settings.shelfProgressStyle == style {
                                    Label(style.displayName, systemImage: "checkmark")
                                } else {
                                    Label(style.displayName, systemImage: style.systemImage)
                                }
                            }
                        }
                    } label: {
                        ThemeMenuLabel(
                            title: "进度图案（\(settings.shelfProgressStyle.displayName)）",
                            slot: .bookshelfProgressStyle,
                            fallbackSymbol: settings.shelfProgressStyle.systemImage
                        )
                    }

                    Menu {
                        ForEach(ShelfSortOrder.allCases) { order in
                            Button {
                                settings.shelfSortOrder = order
                            } label: {
                                if settings.shelfSortOrder == order {
                                    Label(order.displayName, systemImage: "checkmark")
                                } else {
                                    Text(order.displayName)
                                }
                            }
                        }
                    } label: {
                        ThemeMenuLabel(title: "排序方式", slot: .bookshelfSortOrder)
                    }

                    Button {
                        sheetRouter.present(.bookCollections)
                    } label: {
                        ThemeMenuLabel(title: "作品合集 · 宇宙时间线", slot: .bookshelfCollections)
                    }

                    Button {
                        sheetRouter.present(.blindBox)
                    } label: {
                        ThemeMenuLabel(title: "书荒盲盒 · 今日抽书", slot: .bookshelfBlindBox)
                    }

                    Button {
                        sheetRouter.present(.shelfHealthCheck)
                    } label: {
                        ThemeMenuLabel(title: "书架一键体检（去重与分组）", slot: .bookshelfHealthCheck)
                    }

                    Button {
                        sheetRouter.present(.batchCoverFill)
                    } label: {
                        // Avoid synchronous FileManager.fileExists disk stats in Menu body; exact check runs inside BatchCoverFillSheet.
                        let missingCount = snapshot.shelfBooks.filter {
                            ($0.coverLocalPath?.isEmpty ?? true) && ($0.coverRemoteURL?.isEmpty ?? true)
                        }.count
                        ThemeMenuLabel(
                            title: missingCount > 0 ? "一键补齐无封面书籍（\(missingCount)）" : "批量补齐封面",
                            slot: .bookshelfBatchCover
                        )
                    }

                    Button {
                        sheetRouter.present(.fattenGoalManager)
                    } label: {
                        ThemeMenuLabel(title: "养肥开宰阈值提醒", slot: .bookshelfFattenGoal)
                    }

                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isBatchEditing.toggle()
                            if !isBatchEditing { selectedBookIDs.removeAll() }
                        }
                    } label: {
                        ThemeMenuLabel(
                            title: isBatchEditing ? "完成批量管理" : "批量整理书籍",
                            slot: .bookshelfBatchManage
                        )
                    }

                    Button {
                        Task {
                            let ok = await privateShelfStore.authenticate()
                            if ok {
                                sheetRouter.present(.privateBookshelf)
                            }
                        }
                    } label: {
                        let hiddenCount = privateBooks.count
                        ThemeMenuLabel(
                            title: hiddenCount > 0 ? "藏书暗格（\(hiddenCount)）" : "藏书暗格（私密书架）",
                            slot: .bookshelfPrivateVault
                        )
                    }

                    Divider()

                    Button {
                        if isRadarVisible {
                            closeRadarPanel()
                        } else {
                            withAnimation(AppMotion.snappy) {
                                showRadarPanel = true
                            }
                        }
                    } label: {
                        ThemeMenuLabel(
                            title: isRadarVisible ? "关闭追更雷达" : "打开追更雷达",
                            slot: .bookshelfRadar
                        )
                    }
                } label: {
                    ThemeSlotIconView(slot: .bookshelfMore, size: 15, weight: .semibold)
                        .foregroundStyle(palette.inkPrimary)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("更多书架操作")
            }
            .padding(.horizontal, 4)
            .liquidGlassSurface(palette, in: Capsule(), interactive: true)
        }
    }

    var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(palette.inkMuted)
            TextField("搜索书名或作者...", text: $searchText)
                .textInputAutocapitalization(.never)
                .foregroundStyle(palette.inkPrimary)
            if !searchText.isEmpty {
                Button { searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(palette.inkMuted)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索词")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, searchText.isEmpty ? 14 : 4)
        .frame(minHeight: 44)
        .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - Slim Atmospheric "Continue Reading" Ribbon

    func heroReadingCard(book: Book) -> some View {
        let cloth = AppSkinPalette.covers.cloth(for: book.title)
        let heroInk = AppSkinPalette.covers.titleInk
        let heroHighlight = AppSkinPalette.covers.highlight
        let clampedProgress = min(max(book.readingProgress, 0.03), 1.0)

        return HStack(spacing: 14) {
            HardcoverBookView(book: book, showBellyBand: false, cornerRadius: 8)
                .frame(width: 56, height: 78)
                .shadow(color: .black.opacity(0.22), radius: 8, y: 4)
                .matchedTransitionSource(id: "hero-\(book.id)", in: shelfNamespace)
                .bookTransitionAnchor(sourceID: "hero-\(book.id)", bookID: book.id)

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(book.title)
                        .font(.appTitle(size: 17, weight: .bold, palette: palette))
                        .foregroundStyle(heroInk)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text("\(Int(book.readingProgress * 100))%")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(heroInk.opacity(0.86))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(heroHighlight.opacity(0.14), in: Capsule())
                }

                HeroChapterTitleText(book: book, inkColor: heroInk)

                Capsule()
                    .fill(heroHighlight.opacity(0.20))
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(palette.accent)
                            .mask(alignment: .leading) {
                                Rectangle().scaleEffect(x: clampedProgress, anchor: .leading)
                            }
                    }
                    .frame(height: 3.5)
                    .padding(.top, 3)
            }

            Image(systemName: book.isAudioBook ? "headphones" : "play.fill")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(heroInk)
                .frame(width: 38, height: 38)
                .background(heroHighlight.opacity(0.18), in: Circle())
                .overlay(
                    Circle().strokeBorder(
                        LinearGradient(
                            colors: [heroHighlight.opacity(0.45), heroHighlight.opacity(0.12)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.75
                    )
                )
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [cloth.top.opacity(0.92), cloth.bottom.opacity(0.96)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [heroHighlight.opacity(0.32), heroHighlight.opacity(0.06)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.8
                        )
                )
                .shadow(color: palette.shelfShadow, radius: 14, y: 6)
        }
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .ipadHoverLift()
        .onTapGesture {
            openBook(book, zoomSourceID: "hero-\(book.id)")
        }
        .bookshelfBookLongPress(for: book) {
            bookContextMenu(for: book)
        }
        .adaptiveCenteredContent(maxWidth: 680)
    }

    var groupFilterStrip: some View {
        let groups = availableGroups
        let effectiveSelected = groups.contains(selectedGroup) ? selectedGroup : "全部"
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(groups, id: \.self) { group in
                    let isSelected = effectiveSelected == group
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
                            .background {
                                if isSelected { Capsule().fill(palette.primaryButtonBg) }
                            }
                            .liquidGlassSurface(
                                palette,
                                in: Capsule(),
                                interactive: true,
                                tintOverride: isSelected ? palette.primaryButtonBg.opacity(0.24) : nil
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    func bookContextMenu(for book: Book) -> some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            Button {
                openWindow(id: BookWindowReaderScene.windowID, value: book.id)
            } label: {
                Label("在新窗口打开", systemImage: "macwindow.badge.plus")
            }
        }
        if book.sourceType == .localTXT {
            Button { sheetRouter.present(.tocRepair(book)) } label: {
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

        if !book.isMangaBook && !book.isVideoBook {
            if let info = CrossMediaLinkStore.shared.partnerInfo(for: book.id),
               let partner = books.first(where: { $0.id == info.partnerID }) {
                Button {
                    CrossMediaLinkStore.shared.syncProgress(from: book, to: partner, in: modelContext)
                    openBook(partner, zoomSourceID: "crossmedia-\(partner.id)")
                } label: {
                    Label(
                        info.isPartnerAudio ? "无缝接力去听书（《\(partner.title)》）" : "无缝接力看文字（《\(partner.title)》）",
                        systemImage: info.isPartnerAudio ? "headphones" : "book.pages.fill"
                    )
                }
            }
            Button {
                sheetRouter.present(.crossMediaLink(book))
            } label: {
                Label(
                    CrossMediaLinkStore.shared.link(for: book.id) != nil ? "管理看听接力绑定" : "绑定看听无缝接力",
                    systemImage: "arrow.triangle.2.circlepath"
                )
            }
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
            sheetRouter.present(.coverStudio(book))
        } label: {
            Label("更换 / 补齐封面", systemImage: "photo.badge.plus")
        }

        if book.coverLocalPath != nil {
            Button {
                BookCoverStudioService.clearCustomCover(for: book, modelContext: modelContext)
            } label: {
                Label("恢复默认精装书封", systemImage: "arrow.uturn.backward")
            }
        }

        if !book.isAudioBook && !book.isMangaBook && !book.isVideoBook {
            Menu {
                Button {
                    book.readingStatus = .reading
                    try? modelContext.save()
                } label: {
                    Label("标记为在读", systemImage: book.readingStatus == .reading ? "checkmark" : "book.fill")
                }
                Menu {
                    ForEach([20, 30, 50, 100], id: \.self) { target in
                        Button("攒够 \(target) 章提醒开宰") {
                            book.readingStatus = .fattening
                            book.fattenTargetChapters = target
                            try? modelContext.save()
                        }
                    }
                } label: {
                    Label(
                        book.readingStatus == .fattening ? "养肥中（目标 \(book.resolvedFattenTarget) 章）" : "放入养肥池",
                        systemImage: "hourglass"
                    )
                }
                Button {
                    book.readingStatus = .wantToRead
                    try? modelContext.save()
                } label: {
                    Label("标记为想读", systemImage: book.readingStatus == .wantToRead ? "checkmark" : "bookmark.fill")
                }
                Button {
                    book.readingStatus = .finished
                    try? modelContext.save()
                } label: {
                    Label("标记为已读完", systemImage: book.readingStatus == .finished ? "checkmark" : "checkmark.seal.fill")
                }
                Button {
                    book.readingStatus = .masterpiece
                    try? modelContext.save()
                } label: {
                    Label("标记为封神", systemImage: book.readingStatus == .masterpiece ? "checkmark" : "crown.fill")
                }
                Button {
                    book.readingStatus = .dropped
                    try? modelContext.save()
                } label: {
                    Label("标记为弃坑", systemImage: book.readingStatus == .dropped ? "checkmark" : "xmark.bin.fill")
                }
            } label: {
                Label("阅读状态（\(book.readingStatus.displayName)）", systemImage: book.readingStatus.systemImage)
            }

            Menu {
                let currentRating = BookReviewMetaStore.shared.meta(for: book.id).starRating
                ForEach((1...5).reversed(), id: \.self) { stars in
                    Button {
                        BookReviewMetaStore.shared.setRating(stars, for: book.id)
                    } label: {
                        Label(
                            String(repeating: "★", count: stars) + "（\(stars) 星）",
                            systemImage: currentRating == stars ? "checkmark" : "star.fill"
                        )
                    }
                }
                if currentRating > 0 {
                    Divider()
                    Button("清除评分") {
                        BookReviewMetaStore.shared.setRating(0, for: book.id)
                    }
                }
            } label: {
                let currentRating = BookReviewMetaStore.shared.meta(for: book.id).starRating
                Label(
                    currentRating > 0 ? "本书评分（\(currentRating) 星）" : "为本书打星",
                    systemImage: "star.leadinghalf.filled"
                )
            }

            Button {
                sheetRouter.present(.completionCard(book))
            } label: {
                Label("阅读纪念卡", systemImage: "bookmark.circle")
            }

            Menu {
                Button {
                    Task { await exportBook(book, asEPUB: false) }
                } label: {
                    Label("导出为标准 TXT", systemImage: "doc.plaintext")
                }
                Button {
                    sheetRouter.present(.deluxeEPUBExport(book))
                } label: {
                    Label("导出精装 EPUB 电子书…", systemImage: "book.closed.fill")
                }
            } label: {
                Label("导出离线书籍", systemImage: "square.and.arrow.up")
            }
        }

        Button {
            withAnimation(AppMotion.snappy) {
                privateShelfStore.hide(book.id)
            }
            UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.65)
        } label: {
            Label("移入藏书暗格（私密隐藏）", systemImage: "lock.shield")
        }

        Button(role: .destructive) {
            deleteBook(book)
        } label: {
            Label("移出书架", systemImage: "trash")
        }
    }
}

private struct HeroChapterTitleText: View {
    @Environment(\.modelContext) private var modelContext

    let book: Book
    let inkColor: Color

    @State private var cachedTitle: (key: String, title: String)?

    private var cacheKey: String {
        "\(book.id.uuidString)-\(book.currentChapterIndex)-\(book.totalChapters)-\(book.lastUpdateCheckAt?.timeIntervalSinceReferenceDate ?? 0)"
    }

    private var fallbackTitle: String {
        book.totalChapters > 0 ? "第 \(book.currentChapterIndex + 1) 章" : "准备开始阅读"
    }

    private var displayedTitle: String {
        if let cachedTitle, cachedTitle.key == cacheKey {
            return cachedTitle.title
        }
        return fallbackTitle
    }

    var body: some View {
        let key = cacheKey
        Text(displayedTitle)
            .font(.caption)
            .foregroundStyle(inkColor.opacity(0.80))
            .lineLimit(1)
            .task(id: key) {
                let targetBookID = book.id
                let targetIdx = book.currentChapterIndex
                // Fetch only 1 chapter row via FetchDescriptor instead of faulting all chapters + cachedContent.
                var descriptor = FetchDescriptor<Chapter>(
                    predicate: #Predicate<Chapter> { ch in
                        ch.book?.id == targetBookID && ch.index == targetIdx
                    }
                )
                descriptor.fetchLimit = 1
                let title = (try? modelContext.fetch(descriptor).first?.title) ?? fallbackTitle
                cachedTitle = (key, title)
            }
    }
}
