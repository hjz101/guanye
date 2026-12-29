import SwiftData
import SwiftUI

/// Self-contained toolbar trigger for Taste Profile & Minefield Settings (keeps parent view stack < 8 KB).
struct TasteProfileToolbarButton: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    @State private var showSheet = false

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var hasActiveFilter: Bool {
        let cfg = TasteProfileStore.shared.config
        return cfg.isEnabled && (!cfg.blockedKeywords.isEmpty || cfg.minimumWordCountWan > 0)
    }

    var body: some View {
        Button {
            showSheet = true
        } label: {
            HStack(spacing: 4) {
                ThemeSlotIconView(
                    slot: .discoverTasteFilter,
                    size: 13,
                    weight: .semibold,
                    fallbackSymbol: hasActiveFilter ? "line.3.horizontal.decrease.circle.fill" : "slider.horizontal.3"
                )
                Text("口味")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(hasActiveFilter ? palette.accent : palette.inkPrimary)
            .padding(.horizontal, 8)
            .frame(minWidth: 44, minHeight: 38)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("口味画像与雷区屏蔽")
        .sheet(isPresented: $showSheet) {
            TasteProfileSettingsSheet()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
        }
    }
}

/// Settings sheet for inspecting local reading taste weights and configuring minefield keyword/word-count filters.
struct TasteProfileSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager
    @Query private var books: [Book]

    @State private var store = TasteProfileStore.shared
    @State private var draftKeyword = ""

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private let wordCountOptions: [Int] = [0, 30, 50, 100, 200]

    var body: some View {
        NavigationStack {
            ZStack {
                StudyCanvasBackgroundView(palette: palette).ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        masterSwitchCard
                        tasteSummaryCard
                        minefieldCard
                        wordCountThresholdCard
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 28)
                }
            }
            .navigationTitle("书荒口味与雷区屏蔽")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(palette.accent)
                }
            }
            .onAppear {
                store.rebuild(from: books)
            }
        }
    }

    private var masterSwitchCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(
                get: { store.config.isEnabled },
                set: { store.config.isEnabled = $0 }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("启用本地口味画像与雷区折叠")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Text("100% 本地计算，发现页与搜索结果自动标注「契合」并折叠雷区书籍")
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                }
            }
            .tint(palette.accent)
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }

    private var tasteSummaryCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("我的口味画像")
                    .font(.bookSerif(size: 16, weight: .semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Button("重新计算") {
                    store.rebuild(from: books)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.accent)
                .frame(minHeight: 36)
            }

            if let hint = store.preferredWordCountRangeHint {
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
            }

            if store.topPreferredTags.isEmpty && store.topAvoidedTags.isEmpty {
                Text("书架暂无足够评分或状态记录。标记几本「封神」「已读完」或「弃坑」后，这里会自动沉淀你的专属题材偏好。")
                    .font(.caption)
                    .foregroundStyle(palette.inkMuted)
                    .lineSpacing(3)
            } else {
                if !store.topPreferredTags.isEmpty {
                    Text("偏好题材")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.inkSecondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 82), alignment: .leading)], alignment: .leading, spacing: 8) {
                        ForEach(store.topPreferredTags, id: \.tag) { item in
                            HStack(spacing: 4) {
                                Text(item.tag)
                                Text("+\(String(format: "%.1f", item.weight))")
                                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(palette.accent)
                            }
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(palette.accent.opacity(0.12), in: Capsule())
                        }
                    }
                }

                if !store.topAvoidedTags.isEmpty {
                    Text("弃坑倾向")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.inkSecondary)
                        .padding(.top, 4)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 82), alignment: .leading)], alignment: .leading, spacing: 8) {
                        ForEach(store.topAvoidedTags, id: \.tag) { item in
                            Text("\(item.tag) \(String(format: "%.1f", item.weight))")
                                .font(.caption)
                                .foregroundStyle(palette.inkMuted)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(palette.cardElevated, in: Capsule())
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studyCard(palette, cornerRadius: 16)
    }

    private var minefieldCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("雷区关键词屏蔽")
                .font(.bookSerif(size: 16, weight: .semibold))
                .foregroundStyle(palette.inkPrimary)

            HStack(spacing: 8) {
                TextField("输入要屏蔽的标签或词，如 后宫", text: $draftKeyword)
                    .textFieldStyle(.plain)
                    .font(.subheadline)
                    .foregroundStyle(palette.inkPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .submitLabel(.done)
                    .onSubmit(commitDraftKeyword)

                Button("添加", action: commitDraftKeyword)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.primaryButtonFg)
                    .padding(.horizontal, 14)
                    .frame(minWidth: 56, minHeight: 40)
                    .background(palette.primaryButtonBg, in: Capsule())
                    .buttonStyle(.plain)
            }

            if !store.config.blockedKeywords.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 78), alignment: .leading)], alignment: .leading, spacing: 8) {
                    ForEach(store.config.blockedKeywords, id: \.self) { kw in
                        Button {
                            store.removeBlockedKeyword(kw)
                        } label: {
                            HStack(spacing: 4) {
                                Text(kw)
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .bold))
                            }
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(palette.cardElevated, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("移除屏蔽词 \(kw)")
                    }
                }
            }

            Text("常用雷区快捷添加")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(palette.inkMuted)
                .padding(.top, 2)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 68), alignment: .leading)], alignment: .leading, spacing: 7) {
                ForEach(TasteProfileEngine.suggestedBlockKeywords, id: \.self) { suggestion in
                    let alreadyAdded = store.config.blockedKeywords.contains(suggestion)
                    Button {
                        if alreadyAdded {
                            store.removeBlockedKeyword(suggestion)
                        } else {
                            store.addBlockedKeyword(suggestion)
                        }
                    } label: {
                        Text(alreadyAdded ? "✓ \(suggestion)" : "+ \(suggestion)")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(alreadyAdded ? palette.accent : palette.inkSecondary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(
                                alreadyAdded ? palette.accent.opacity(0.14) : palette.cardElevated,
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studyCard(palette, cornerRadius: 16)
    }

    private var wordCountThresholdCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("最小字数门槛")
                .font(.bookSerif(size: 16, weight: .semibold))
                .foregroundStyle(palette.inkPrimary)

            HStack(spacing: 8) {
                ForEach(wordCountOptions, id: \.self) { threshold in
                    let selected = store.config.minimumWordCountWan == threshold
                    Button {
                        store.config.minimumWordCountWan = threshold
                    } label: {
                        Text(threshold == 0 ? "不限" : "\(threshold)万+")
                            .font(.caption.weight(selected ? .semibold : .medium))
                            .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .background(
                                selected ? palette.primaryButtonBg : palette.cardElevated,
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studyCard(palette, cornerRadius: 16)
    }

    private func commitDraftKeyword() {
        store.addBlockedKeyword(draftKeyword)
        draftKeyword = ""
    }
}

/// Self-contained wrapper for aggregated search results with local taste-match badges
/// and collapsible minefield-blocked results.
struct TasteFilteredSearchResultsView: View {
    let groups: [AggregatedSearchBook]
    let palette: AppSkinPalette
    let onOpenCompare: (AggregatedSearchBook) -> Void

    @State private var tasteStore = TasteProfileStore.shared
    @State private var showBlocked = false
    @State private var containerWidth: CGFloat = 390

    private var partitioned: (visible: [(AggregatedSearchBook, TasteMatchVerdict)], blocked: [(AggregatedSearchBook, String)]) {
        var visible: [(AggregatedSearchBook, TasteMatchVerdict)] = []
        var blocked: [(AggregatedSearchBook, String)] = []
        for group in groups {
            let verdict = tasteStore.evaluate(group)
            switch verdict {
            case .blocked(let reason):
                blocked.append((group, reason))
            case .matched, .neutral:
                visible.append((group, verdict))
            }
        }
        return (visible, blocked)
    }

    var body: some View {
        let split = partitioned
        let columns = AdaptiveLayoutMetrics.shelfListColumns(for: containerWidth)
        VStack(alignment: .leading, spacing: 11) {
            if columns > 1 {
                let gridItems = Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: columns)
                LazyVGrid(columns: gridItems, spacing: 11) {
                    ForEach(split.visible, id: \.0.id) { item in
                        searchResultRow(item)
                    }
                }
            } else {
                LazyVStack(spacing: 11) {
                    ForEach(split.visible, id: \.0.id) { item in
                        searchResultRow(item)
                    }
                }
            }

            if !split.blocked.isEmpty {
                Button {
                    withAnimation(AppMotion.snappy) {
                        showBlocked.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: showBlocked ? "eye.slash" : "eye")
                            .font(.caption.weight(.semibold))
                        Text(showBlocked ? "收起被雷区屏蔽的 \(split.blocked.count) 本" : "显示被屏蔽的 \(split.blocked.count) 本")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(palette.inkSecondary)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .studyCard(palette, cornerRadius: 14)
                }
                .buttonStyle(.plain)

                if showBlocked {
                    ForEach(split.blocked, id: \.0.id) { item in
                        HStack(spacing: 8) {
                            NavigationLink {
                                BookDetailView(result: item.0.primary, alternateSources: item.0.sources)
                            } label: {
                                AggregatedSearchRow(
                                    group: item.0,
                                    palette: palette,
                                    matchBadge: item.1,
                                    onOpenCompare: nil
                                )
                                .opacity(0.75)
                            }
                            .buttonStyle(StudyCardPressStyle())

                            if item.0.sourceCount > 1 {
                                Button {
                                    onOpenCompare(item.0)
                                } label: {
                                    VStack(spacing: 3) {
                                        Image(systemName: "tablecells")
                                            .font(.caption.weight(.semibold))
                                        Text("\(item.0.sourceCount)源")
                                            .font(.caption2.weight(.semibold))
                                    }
                                    .foregroundStyle(palette.accent)
                                    .frame(width: 48, height: 64)
                                    .studyCard(palette, cornerRadius: 14)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("全源比对表，共 \(item.0.sourceCount) 个书源")
                            }
                        }
                    }
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            if newWidth > 0, abs(containerWidth - newWidth) > 2 {
                containerWidth = newWidth
            }
        }
    }

    @ViewBuilder
    private func searchResultRow(_ item: (AggregatedSearchBook, TasteMatchVerdict)) -> some View {
        HStack(spacing: 8) {
            NavigationLink {
                BookDetailView(result: item.0.primary, alternateSources: item.0.sources)
            } label: {
                AggregatedSearchRow(
                    group: item.0,
                    palette: palette,
                    matchBadge: item.1.isMatched ? "契合" : nil,
                    onOpenCompare: nil
                )
            }
            .buttonStyle(StudyCardPressStyle())
            .ipadHoverHighlight()

            if item.0.sourceCount > 1 {
                Button {
                    onOpenCompare(item.0)
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: "tablecells")
                            .font(.caption.weight(.semibold))
                        Text("\(item.0.sourceCount)源")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(palette.accent)
                    .frame(width: 48, height: 64)
                    .studyCard(palette, cornerRadius: 14)
                }
                .buttonStyle(.plain)
                .ipadHoverHighlight()
                .accessibilityLabel("全源比对表，共 \(item.0.sourceCount) 个书源")
            }
        }
    }
}

/// Self-contained wrapper for Discover single-category or custom-API rank lists that folds
/// minefield hits and overlays a subtle "契合" badge on high-affinity books.
struct TasteFilteredDiscoverFeed<RowContent: View>: View {
    let items: [SearchBookResult]
    let palette: AppSkinPalette
    @ViewBuilder let rowContent: (SearchBookResult, Int, Bool) -> RowContent

    @State private var tasteStore = TasteProfileStore.shared
    @State private var showBlocked = false
    @State private var containerWidth: CGFloat = 390

    private var partitioned: (visible: [(SearchBookResult, Bool)], blocked: [(SearchBookResult, String)]) {
        var visible: [(SearchBookResult, Bool)] = []
        var blocked: [(SearchBookResult, String)] = []
        for item in items {
            switch tasteStore.evaluate(item) {
            case .blocked(let reason):
                blocked.append((item, reason))
            case .matched:
                visible.append((item, true))
            case .neutral:
                visible.append((item, false))
            }
        }
        return (visible, blocked)
    }

    var body: some View {
        let split = partitioned
        let gridColumnCount: Int = {
            if containerWidth >= 1020 { return 3 }
            if containerWidth >= 680 { return 2 }
            return 1
        }()
        VStack(spacing: 12) {
            if gridColumnCount > 1 {
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: gridColumnCount),
                    spacing: 14
                ) {
                    ForEach(Array(split.visible.enumerated()), id: \.element.0.id) { idx, entry in
                        NavigationLink {
                            BookDetailView(result: entry.0)
                        } label: {
                            ZStack(alignment: .topTrailing) {
                                rowContent(entry.0, idx + 1, entry.1)
                                if entry.1 {
                                    Text("契合")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(palette.accent)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(palette.accent.opacity(0.12), in: Capsule())
                                        .padding(.top, 10)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(lightweightSurface(cornerRadius: 18))
                        }
                        .buttonStyle(.plain)
                        .ipadHoverLift()
                    }
                }
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(Array(split.visible.enumerated()), id: \.element.0.id) { idx, entry in
                        NavigationLink {
                            BookDetailView(result: entry.0)
                        } label: {
                            ZStack(alignment: .topTrailing) {
                                rowContent(entry.0, idx + 1, entry.1)
                                if entry.1 {
                                    Text("契合")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(palette.accent)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(palette.accent.opacity(0.12), in: Capsule())
                                        .padding(.top, 10)
                                }
                            }
                        }
                        .buttonStyle(.plain)

                        if idx + 1 < split.visible.count {
                            Divider()
                                .opacity(0.32)
                                .padding(.leading, 44)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .background(lightweightSurface(cornerRadius: 20))
            }

            if !split.blocked.isEmpty {
                Button {
                    withAnimation(AppMotion.snappy) {
                        showBlocked.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: showBlocked ? "eye.slash" : "eye")
                            .font(.caption.weight(.semibold))
                        Text(showBlocked ? "收起被雷区屏蔽的 \(split.blocked.count) 本" : "显示被屏蔽的 \(split.blocked.count) 本")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(palette.inkSecondary)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .studyCard(palette, cornerRadius: 14)
                }
                .buttonStyle(.plain)

                if showBlocked {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(split.blocked.enumerated()), id: \.element.0.id) { idx, entry in
                            NavigationLink {
                                BookDetailView(result: entry.0)
                            } label: {
                                ZStack(alignment: .topTrailing) {
                                    rowContent(entry.0, idx + 1, false)
                                        .opacity(0.72)
                                    Text(entry.1)
                                        .font(.system(size: 9.5, weight: .medium))
                                        .foregroundStyle(palette.inkMuted)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(palette.cardElevated, in: Capsule())
                                        .padding(.top, 10)
                                }
                            }
                            .buttonStyle(.plain)

                            if idx + 1 < split.blocked.count {
                                Divider().opacity(0.32).padding(.leading, 44)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                    .background(lightweightSurface(cornerRadius: 20))
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            if abs(newWidth - containerWidth) > 4 {
                containerWidth = newWidth
            }
        }
    }

    /// Lightweight non-glass surface for dynamically growing `LazyVStack` / `LazyVGrid` feeds:
    /// avoids applying native `.glassEffect` to multi-thousand-pixel lazy containers (which stalls scrolling on pagination).
    private func lightweightSurface(cornerRadius: CGFloat) -> some View {
        let radius = palette.scaledCornerRadius(base: cornerRadius)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return shape
            .fill(palette.cardSurface.opacity(palette.hasCustomWallpaper ? 0.88 : 1.0))
            .overlay(shape.strokeBorder(palette.cardBorder, lineWidth: palette.cardBorderWidth))
    }
}

