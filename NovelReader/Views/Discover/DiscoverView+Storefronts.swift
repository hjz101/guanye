import SwiftUI

extension DiscoverView {

    // MARK: - Quick Explore Mode & Server Filter Bar (小说/听书/漫画/短剧 · 线路 · 平台)

    func quickExploreFilterPanel(
        source: LegadoBookSource,
        filters: [LegadoExploreKind],
        modeButtons: [LegadoExploreKind] = []
    ) -> some View {
        let isAggregated = (selection == .allAggregated)
        let primaryModeFilter = Self.primaryMediaModeSelectFilter(in: filters)
        let secondaryFilters = isAggregated ? [] : filters.filter { $0.id != primaryModeFilter?.id }
        let showSourceLoginShortcut = !isAggregated && source.hasLoginConfig

        return VStack(alignment: .leading, spacing: 10) {
            // Row 1A: Direct 1-tap mode switcher from `select` filter (e.g. 小说 / 听书 / 短剧 / 漫画)
            if let modeFilter = primaryModeFilter {
                HStack(spacing: 6) {
                    ForEach(modeFilter.options, id: \.self) { option in
                        let isSelected: Bool = {
                            if isAggregated, let activeMode = aggregatedMediaMode {
                                return AggregatedMediaMode.match(label: option) == activeMode
                            }
                            return modeFilter.selectedValue == option
                        }()
                        Button {
                            guard !isSelected else { return }
                            UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.5)
                            withAnimation(AppMotion.snappy) {
                                startExploreFilter(
                                    source: source,
                                    filter: modeFilter,
                                    option: option,
                                    allFilters: filters
                                )
                            }
                        } label: {
                            HStack(spacing: 3.5) {
                                if !Self.startsWithEmoji(option) {
                                    Image(systemName: Self.modeSymbol(for: option))
                                        .font(.system(size: 11, weight: .semibold))
                                }
                                Text(option)
                                    .font(.caption.weight(isSelected ? .bold : .medium))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                            }
                            .foregroundStyle(isSelected ? palette.primaryButtonFg : palette.inkPrimary)
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .padding(.horizontal, 4)
                            .background(
                                isSelected ? palette.accent : palette.cardElevated,
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else if !modeButtons.isEmpty {
                // Row 1B: Direct 1-tap mode switcher from `type: "button"` items (e.g. UXX 📖小说 / 🎧有声 / 🖼漫画 / 🎬视频)
                HStack(spacing: 6) {
                    ForEach(modeButtons) { btn in
                        let cleanLabel = btn.title
                            .replacingOccurrences(of: "✅", with: "")
                            .replacingOccurrences(of: "✓", with: "")
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        let isSelected: Bool = {
                            if isAggregated, let activeMode = aggregatedMediaMode {
                                return AggregatedMediaMode.match(label: cleanLabel) == activeMode
                            }
                            return btn.title.contains("✅") || btn.title.contains("✓")
                        }()
                        Button {
                            guard !isSelected else { return }
                            UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.5)
                            withAnimation(AppMotion.snappy) {
                                startExploreFilter(
                                    source: source,
                                    filter: btn,
                                    option: cleanLabel,
                                    allFilters: filters
                                )
                            }
                        } label: {
                            Text(cleanLabel)
                                .font(.caption.weight(isSelected ? .bold : .medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                                .foregroundStyle(isSelected ? palette.primaryButtonFg : palette.inkPrimary)
                                .frame(maxWidth: .infinity, minHeight: 36)
                                .padding(.horizontal, 4)
                                .background(
                                    isSelected ? palette.accent : palette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Row 2: Single-source only — compact horizontal Menus for Server (线路), Platform (平台), Channel (频道), etc. + Login shortcut
            if !secondaryFilters.isEmpty || showSourceLoginShortcut || isApplyingFilter {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        if isApplyingFilter {
                            HStack(spacing: 5) {
                                ProgressView()
                                    .tint(palette.accent)
                                    .scaleEffect(0.7)
                                Text("切换中")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(palette.inkSecondary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(palette.cardElevated, in: Capsule())
                        }

                        ForEach(secondaryFilters) { filter in
                            Menu {
                                ForEach(filter.options, id: \.self) { option in
                                    Button {
                                        guard option != filter.selectedValue else { return }
                                        startExploreFilter(
                                            source: source,
                                            filter: filter,
                                            option: option,
                                            allFilters: filters
                                        )
                                    } label: {
                                        HStack {
                                            Text(Self.menuOptionLabel(for: option, filterTitle: filter.title))
                                            if option == filter.selectedValue {
                                                Image(systemName: "checkmark")
                                            }
                                        }
                                    }
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: Self.filterSymbol(for: filter.title))
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(palette.accent)
                                    Text(filter.title)
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(palette.inkMuted)
                                    Text(Self.compactFilterValue(filter.selectedValue, filterTitle: filter.title))
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(palette.inkPrimary)
                                        .lineLimit(1)
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 8.5, weight: .bold))
                                        .foregroundStyle(palette.inkMuted)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6.5)
                                .background(palette.cardElevated, in: Capsule())
                                .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: 0.6))
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                            }
                        }

                        if showSourceLoginShortcut {
                            NavigationLink {
                                BookSourceLoginView(source: source)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "person.badge.key")
                                        .font(.system(size: 10.5, weight: .semibold))
                                    Text("登录/配置")
                                        .font(.caption2.weight(.semibold))
                                }
                                .foregroundStyle(palette.accent)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6.5)
                                .background(palette.accent.opacity(0.11), in: Capsule())
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            if let notice = filterStatusNotice {
                Text(notice)
                    .font(.caption2)
                    .foregroundStyle(palette.accent)
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .studyCard(palette, cornerRadius: 16)
    }

    private func startExploreFilter(
        source: LegadoBookSource,
        filter: LegadoExploreKind,
        option: String,
        allFilters: [LegadoExploreKind]
    ) {
        // Cancel any in-flight filter or shelf fetch immediately so LegadoExecutor workers free up within ~25ms.
        activeFilterTask?.cancel()
        activeReloadTask?.cancel()
        let opID = UUID()
        filterOperationID = opID
        activeFilterTask = Task { @MainActor in
            await applyExploreFilter(
                source: source,
                filter: filter,
                option: option,
                allFilters: allFilters,
                operationID: opID
            )
        }
    }

    private func applyExploreFilter(
        source: LegadoBookSource,
        filter: LegadoExploreKind,
        option: String,
        allFilters: [LegadoExploreKind],
        operationID: UUID
    ) async {
        isApplyingFilter = true
        filterStatusNotice = nil
        let uiBridge = LegadoUIBridge.shared
        uiBridge.suppressExploreCacheInvalidationCount += 1
        defer {
            uiBridge.suppressExploreCacheInvalidationCount = max(0, uiBridge.suppressExploreCacheInvalidationCount - 1)
            if filterOperationID == operationID {
                isApplyingFilter = false
            }
        }

        let isModeAction = filter.title.contains("模式")
            || Self.isModeSwitchButton(filter)
            || filter.options.contains(where: { Self.mediaModeMatchesAny($0) })
        let targetAggregatedMode: AggregatedMediaMode? =
            (selection == .allAggregated && isModeAction) ? AggregatedMediaMode.match(label: option) : nil

        // Immediate 0ms UI feedback so the active mode/filter pill updates instantaneously and never feels stuck.
        if let targetAggregatedMode {
            aggregatedMediaMode = targetAggregatedMode
        }
        exploreCache.optimisticallySelectFilter(sourceURL: source.bookSourceUrl, filterID: filter.id, option: option)
        exploreCache.invalidateBooks(sourceURL: source.bookSourceUrl)

        // Snapshot broadcast targets BEFORE any async work so all multi-mode sources switch concurrently.
        var broadcastTargets: [(source: LegadoBookSource, filter: LegadoExploreKind, option: String, selects: [LegadoExploreKind])] = []
        if let targetAggregatedMode {
            for other in exploreSources where other.bookSourceUrl != source.bookSourceUrl {
                let otherKinds = exploreCache.kindsBySource[other.bookSourceUrl] ?? []
                if let matched = Self.matchingModeControl(in: otherKinds, for: targetAggregatedMode) {
                    exploreCache.optimisticallySelectFilter(sourceURL: other.bookSourceUrl, filterID: matched.filter.id, option: matched.option)
                    exploreCache.invalidateBooks(sourceURL: other.bookSourceUrl)
                    broadcastTargets.append((other, matched.filter, matched.option, matched.allFilters))
                }
            }
        }

        // Execute primary + broadcast JS filter actions concurrently with a tight 10s timeout
        // (local source-variable mutation finishes in <100ms; never blocks 30-90s).
        var primaryError: Error?
        await withTaskGroup(of: (Bool, Error?).self) { group in
            group.addTask {
                do {
                    _ = try await LegadoProvider(source: source).executeExploreFilterAction(
                        kind: filter,
                        selectedOption: option,
                        allFilters: allFilters,
                        executionTimeout: 10
                    )
                    return (true, nil)
                } catch {
                    return (true, error)
                }
            }
            for target in broadcastTargets {
                group.addTask {
                    _ = try? await LegadoProvider(source: target.source).executeExploreFilterAction(
                        kind: target.filter,
                        selectedOption: target.option,
                        allFilters: target.selects,
                        executionTimeout: 10
                    )
                    return (false, nil)
                }
            }
            for await (isPrimary, err) in group {
                if isPrimary, let err {
                    primaryError = err
                }
            }
        }

        guard !Task.isCancelled, filterOperationID == operationID else { return }

        if let primaryError, !(primaryError is CancellationError) {
            filterStatusNotice = "切换「\(filter.title)」失败：\(primaryError.localizedDescription)"
        } else if let targetAggregatedMode {
            filterStatusNotice = "已切换全部聚合为「\(targetAggregatedMode.rawValue)」模式"
        }

        focusedKind = nil
        spotlightIndex = 0

        // Release `isApplyingFilter` BEFORE streaming fresh shelves so the UI stays 100% interactive
        // while slow sources load asynchronously in the background.
        isApplyingFilter = false
        launchBackgroundReload(forceRefresh: true)
    }

    private static func mediaModeMatchesAny(_ label: String) -> Bool {
        AggregatedMediaMode.match(label: label) != nil
    }

    nonisolated static func matchingModeControl(
        in kinds: [LegadoExploreKind],
        for targetMode: AggregatedMediaMode
    ) -> (filter: LegadoExploreKind, option: String, allFilters: [LegadoExploreKind])? {
        let selects = kinds.filter(\.isSelectFilter)
        if let modeSelect = selects.first(where: { f in
            (f.title.contains("模式") || f.options.contains(where: { $0.contains("听书") || $0.contains("小说") }))
                && f.options.count >= 2 && f.options.count <= 6
        }),
           let opt = modeSelect.options.first(where: { AggregatedMediaMode.match(label: $0) == targetMode }) {
            return (modeSelect, opt, selects)
        }
        let buttons = kinds.filter { Self.isModeSwitchButton($0) }
        if let btn = buttons.first(where: { AggregatedMediaMode.match(label: $0.title) == targetMode }) {
            let clean = btn.title
                .replacingOccurrences(of: "✅", with: "")
                .replacingOccurrences(of: "✓", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return (btn, clean, selects)
        }
        return nil
    }

    func sourceMatchesAggregatedMode(_ src: LegadoBookSource, mode: AggregatedMediaMode, cachedKinds: [LegadoExploreKind]) -> Bool {
        switch mode {
        case .video:
            return src.isVideoSource
                || LegadoProvider.isSourceInVideoMode(sourceURL: src.bookSourceUrl)
                || Self.matchingModeControl(in: cachedKinds, for: .video) != nil
        case .manga:
            return src.isMangaSource
                || LegadoProvider.isSourceInMangaMode(sourceURL: src.bookSourceUrl)
                || Self.matchingModeControl(in: cachedKinds, for: .manga) != nil
        case .audio:
            return src.isAudioSource
                || LegadoProvider.isSourceInAudioMode(sourceURL: src.bookSourceUrl)
                || Self.matchingModeControl(in: cachedKinds, for: .audio) != nil
        case .novel:
            return !src.isAudioSource && !src.isMangaSource && !src.isVideoSource
        }
    }

    nonisolated static func isModeSwitchButton(_ kind: LegadoExploreKind) -> Bool {
        guard kind.kindType == "button", let action = kind.action, !action.isEmpty else { return false }
        let act = action.lowercased()
        guard act.contains("setvariable") || act.contains("refreshexplore") else { return false }
        let t = kind.title
        return t.contains("小说") || t.contains("有声") || t.contains("听书") || t.contains("漫画") || t.contains("视频") || t.contains("短剧")
    }

    private static func startsWithEmoji(_ text: String) -> Bool {
        guard let first = text.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.first else {
            return false
        }
        return first.properties.isEmojiPresentation || first.properties.isEmoji && first.value > 0x2300
    }

    private static func modeSymbol(for option: String) -> String {
        if option.contains("听书") || option.contains("有声") { return "headphones" }
        if option.contains("漫画") { return "photo.on.rectangle" }
        if option.contains("短剧") || option.contains("视频") || option.contains("影视") { return "play.rectangle" }
        return "book.closed"
    }

    private static func filterSymbol(for title: String) -> String {
        if title.contains("线路") || title.contains("服务器") || title.contains("节点") { return "server.rack" }
        if title.contains("平台") || title.contains("来源") { return "square.stack.3d.up" }
        if title.contains("频道") { return "person.2" }
        if title.contains("排序") { return "arrow.up.arrow.down" }
        return "line.3.horizontal.decrease"
    }

    private static func compactFilterValue(_ value: String, filterTitle: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "默认" }
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://"),
           let url = URL(string: trimmed), let host = url.host, !host.isEmpty {
            return host.count > 16 ? String(host.prefix(16)) + "…" : host
        }
        return trimmed.count > 10 ? String(trimmed.prefix(10)) + "…" : trimmed
    }

    private static func menuOptionLabel(for option: String, filterTitle: String) -> String {
        let trimmed = option.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://"),
           let url = URL(string: trimmed), let host = url.host, !host.isEmpty {
            if let port = url.port {
                return "\(host):\(port)"
            }
            return host
        }
        return trimmed
    }

    func sourcePill(
        title: String,
        icon: String?,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon {
                    Image(systemName: icon)
                        .font(.caption2.weight(.semibold))
                }
                Text(title)
                    .font(.caption.weight(isSelected ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? palette.primaryButtonFg : palette.inkSecondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(
                isSelected ? palette.primaryButtonBg : palette.cardSurface,
                in: Capsule()
            )
            .overlay(
                Capsule().strokeBorder(
                    isSelected ? Color.clear : palette.cardBorder,
                    lineWidth: palette.cardBorderWidth
                )
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - MODE 1: All Sources Aggregated Storefront (Plan A)

    @MainActor
    static func tasteFilteredShelfBooks(_ books: [SearchBookResult]) -> [SearchBookResult] {
        let store = TasteProfileStore.shared
        guard store.config.isEnabled else { return books }
        var matched: [SearchBookResult] = []
        var neutral: [SearchBookResult] = []
        for book in books {
            let verdict = store.evaluate(book)
            if verdict.isBlocked { continue }
            if verdict.isMatched {
                matched.append(book)
            } else {
                neutral.append(book)
            }
        }
        let combined = matched + neutral
        return combined.isEmpty ? books : combined
    }

    @ViewBuilder
    var aggregatedStorefrontBody: some View {
        let spotlightItems: [(book: SearchBookResult, tag: String)] = aggregatedShelves.compactMap { shelf in
            guard let top = Self.tasteFilteredShelfBooks(shelf.books).first else { return nil }
            return (top, Self.shortSourceTitle(shelf.sourceName))
        }

        if !spotlightItems.isEmpty {
            editorialSpotlightCarousel(items: spotlightItems, subtitlePrefix: "各源主推")
                .padding(.horizontal, 18)
        }

        if aggregatedShelves.isEmpty {
            loadingPlaceholderCard(text: "正在并发载入多书源热榜...")
                .padding(.horizontal, 18)
        } else {
            LazyVStack(alignment: .leading, spacing: 20) {
                ForEach(Array(aggregatedShelves.enumerated()), id: \.element.id) { idx, shelf in
                    VStack(alignment: .leading, spacing: 12) {
                        shelfSectionHeader(
                            title: shelf.title,
                            actionTitle: "全部榜单"
                        ) {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                if shelf.sourceURL == "__custom_api__" {
                                    selection = .customAPI
                                } else {
                                    selection = .singleSource(shelf.sourceURL)
                                }
                                focusedKind = nil
                                spotlightIndex = 0
                            }
                        }

                        shelfBooksDisplay(
                            shelf: shelf,
                            useCompactColumns: idx % 2 == 1,
                            onRetry: {
                                Task { await reloadSingleAggregatedShelf(shelfID: shelf.id, forceRefresh: true) }
                            }
                        )
                    }
                }
            }
        }
    }

    // MARK: - MODE 2: Single-Source Multi-Shelf Bookstore (Plan 5)

    @ViewBuilder
    func singleSourceStorefrontBody(for source: LegadoBookSource) -> some View {
        if let kind = focusedKind {
            focusedCategoryBody(for: source, kind: kind)
        } else if isLoadingSingleKinds && singleSourceShelves.isEmpty {
            loadingPlaceholderCard(text: "正在加载「\(Self.shortSourceTitle(source.bookSourceName))」多榜展柜...")
                .padding(.horizontal, 18)
        } else if singleSourceKinds.isEmpty {
            VStack(spacing: 12) {
                Text("「\(Self.shortSourceTitle(source.bookSourceName))」暂未返回发现分类")
                    .font(.bookSerif(size: 16, weight: .semibold))
                    .foregroundStyle(palette.inkPrimary)
                if let err = singleKindsError {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(palette.accent)
                        .multilineTextAlignment(.center)
                }
                Button("重新拉取") {
                    Task { await loadSingleSourceStorefront(for: source, forceRefresh: true) }
                }
                .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
            }
            .frame(maxWidth: .infinity)
            .padding(24)
            .studyCard(palette)
            .padding(.horizontal, 18)
        } else {
            // 1. Editorial Spotlight cycling top 3 books of the primary shelf
            let primaryBooks = Self.tasteFilteredShelfBooks(singleSourceShelves.first?.books ?? []).prefix(3)
            let spotlightItems = primaryBooks.enumerated().map { idx, book in
                (book: book, tag: "\(singleSourceShelves.first?.kind?.title ?? "热榜") · NO.0\(idx + 1)")
            }
            if !spotlightItems.isEmpty {
                editorialSpotlightCarousel(items: spotlightItems, subtitlePrefix: "今日主推")
                    .padding(.horizontal, 18)
            }

            // 2. Directly expand ALL ranking shelves vertically (lazy-loaded on scroll; top-right 「分类」 handles direct jumping)
            LazyVStack(alignment: .leading, spacing: 20) {
                ForEach(Array(singleSourceShelves.enumerated()), id: \.element.id) { idx, shelf in
                    VStack(alignment: .leading, spacing: 12) {
                        shelfSectionHeader(
                            title: shelf.title,
                            actionTitle: "查看全部"
                        ) {
                            if let k = shelf.kind {
                                openFocusedCategory(k, from: source)
                            }
                        }

                        shelfBooksDisplay(
                            shelf: shelf,
                            useCompactColumns: idx % 2 == 1,
                            onRetry: {
                                Task { await reloadSingleStoreShelf(shelfID: shelf.id, source: source, forceRefresh: true) }
                            }
                        )
                    }
                    .onAppear {
                        ensureSingleStoreShelfLoaded(shelfID: shelf.id, source: source)
                    }
                    .onDisappear {
                        cancelLazySingleStoreShelfLoad(shelfID: shelf.id)
                    }
                }
            }
        }
    }

    // MARK: - Single-Source Focused Category Full Paginated List

    @ViewBuilder
    private func focusedCategoryBody(for source: LegadoBookSource, kind: LegadoExploreKind) -> some View {
        // Back to Multi-Shelf Bookstore + quick sibling category pills
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        focusedKind = nil
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.caption2.weight(.bold))
                        Text("返回书馆")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(palette.accent.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)

                ForEach(Self.rankingKinds(in: singleSourceKinds).prefix(12)) { sibling in
                    let isSelected = (sibling.id == kind.id)
                    Button {
                        openFocusedCategory(sibling, from: source)
                    } label: {
                        Text(sibling.title)
                            .font(.caption.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? palette.inkPrimary : palette.inkSecondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(
                                isSelected ? palette.cardElevated : palette.cardSurface,
                                in: Capsule()
                            )
                            .overlay(
                                Capsule().strokeBorder(
                                    isSelected ? palette.accent : palette.cardBorder,
                                    lineWidth: isSelected ? 1.2 : palette.cardBorderWidth
                                )
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 18)
        }

        if isLoadingFocused && focusedBooks.isEmpty {
            loadingPlaceholderCard(text: "正在加载「\(kind.title)」榜单...")
                .padding(.horizontal, 18)
        } else if let err = focusedError, focusedBooks.isEmpty {
            VStack(spacing: 10) {
                Text(err)
                    .font(.subheadline)
                    .foregroundStyle(palette.accent)
                    .multilineTextAlignment(.center)
                Button("重试") {
                    Task { await loadFocusedBooks(kind: kind, source: source, page: 1, append: false, forceRefresh: true) }
                }
                .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
            }
            .frame(maxWidth: .infinity)
            .padding(24)
            .studyCard(palette)
            .padding(.horizontal, 18)
        } else if focusedBooks.isEmpty {
            Text("该分类暂时没有返回书籍")
                .font(.subheadline)
                .foregroundStyle(palette.inkSecondary)
                .frame(maxWidth: .infinity)
                .padding(28)
                .studyCard(palette)
                .padding(.horizontal, 18)
        } else {
            // Clean Borderless Paper Rank Feed with local taste-match & minefield folding
            TasteFilteredDiscoverFeed(
                items: focusedBooks,
                palette: palette,
                onSelectBook: { openBookDetail($0) }
            ) { item, rank, _ in
                cleanPaperRankRow(item: item, rank: rank)
            }
            .padding(.horizontal, 18)

            if let err = focusedError {
                HStack(spacing: 10) {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(palette.accent)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("重试") {
                        loadNextFocusedPage(kind: kind, source: source)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .frame(minWidth: 44, minHeight: 44)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(
                    palette.cardSurface.opacity(palette.hasCustomWallpaper ? 0.88 : 1.0),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(palette.cardBorder, lineWidth: palette.cardBorderWidth)
                )
                .padding(.horizontal, 18)
            }

            if focusedHasMore {
                Button {
                    loadNextFocusedPage(kind: kind, source: source)
                } label: {
                    HStack(spacing: 8) {
                        if isLoadingFocused { ProgressView() }
                        Text(isLoadingFocused ? "加载中..." : "加载下一页（第 \(focusedPage + 1) 页）")
                    }
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 44)
                }
                .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                .disabled(isLoadingFocused)
                .adaptiveCenteredContent(maxWidth: 420)
                .padding(.horizontal, 18)
            } else {
                Text("已加载全部（共 \(focusedBooks.count) 本）")
                    .font(.caption)
                    .foregroundStyle(palette.inkMuted)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .padding(.horizontal, 18)
            }
        }
    }

    // MARK: - MODE 3: Custom API Storefront

    @ViewBuilder
    var customAPIStorefrontBody: some View {
        if isLoadingCustomAPI && customAPIBooks.isEmpty {
            loadingPlaceholderCard(text: "正在载入自有书库...")
                .padding(.horizontal, 18)
        } else if customAPIBooks.isEmpty {
            Text("自有书库暂无返回书籍")
                .font(.subheadline)
                .foregroundStyle(palette.inkSecondary)
                .frame(maxWidth: .infinity)
                .padding(24)
                .studyCard(palette)
                .padding(.horizontal, 18)
        } else {
            let spotItems = customAPIBooks.prefix(3).enumerated().map { idx, b in
                (book: b, tag: "精选 · NO.0\(idx + 1)")
            }
            editorialSpotlightCarousel(items: spotItems, subtitlePrefix: "案头推荐")
                .padding(.horizontal, 18)

            TasteFilteredDiscoverFeed(
                items: customAPIBooks,
                palette: palette,
                onSelectBook: { openBookDetail($0) }
            ) { item, rank, _ in
                cleanPaperRankRow(item: item, rank: rank)
            }
            .padding(.horizontal, 18)
        }
    }
}
