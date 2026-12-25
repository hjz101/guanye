import SwiftUI
import UIKit

/// Online Theme Hub browser & updater inside Theme Studio.
/// Connects to any Guanye Theme Hub Cloudflare Worker (`catalog.json`), supports live browsing,
/// one-tap `.qtheme` install, revision update checks, and local-edit conflict protection.
struct ThemeOnlineStoreView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(ThemeManager.self) private var themeManager
    @Environment(ReaderSettingsStore.self) private var settings

    /// Optional deep-link target (`guanye://theme/install?catalog=...&id=...`).
    var initialCatalogURL: String? = nil
    var initialThemeID: String? = nil
    var isPresentedAsSheet: Bool = false

    private enum ActiveHubSheet: Identifiable {
        case sources
        case auth
        case publish
        var id: String {
            switch self {
            case .sources: return "sources"
            case .auth: return "auth"
            case .publish: return "publish"
            }
        }
    }

    private enum SortOrder: String, CaseIterable {
        case latest = "按最新"
        case downloads = "按下载量"
        case likes = "最多点赞"
    }

    @State private var store = ThemeStoreClient.shared
    @State private var searchText: String = ""
    @State private var selectedKind: ThemeStoreResourceKind? = nil
    @State private var selectedTag: String? = nil
    @State private var authorFilter: String? = nil
    @State private var likedOnly: Bool = false
    @State private var sortOrder: SortOrder = .latest
    @State private var activeHubSheet: ActiveHubSheet? = nil
    @State private var selectedItem: ThemeStoreCatalogItem? = nil
    @State private var statusBanner: String? = nil
    @State private var conflictTarget: (item: ThemeStoreCatalogItem, localPack: ThemePack, catalogURL: String)? = nil
    @State private var pendingExternalCatalogURL: String? = nil
    @State private var isBatchUpdating: Bool = false

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var activeCatalogURL: String {
        store.activeSource?.catalogURL ?? ""
    }

    private var availableUpdates: [ThemeStoreAvailableUpdate] {
        store.availableUpdates(for: themeManager.customPacks)
    }

    private var kindFilteredItems: [ThemeStoreCatalogItem] {
        guard let selectedKind else { return store.activeItems }
        return store.activeItems.filter { $0.resolvedKind == selectedKind }
    }

    private var allTags: [String] {
        var seen = Set<String>()
        var result: [String] = []
        for item in kindFilteredItems {
            for tag in item.tags where !seen.contains(tag) {
                seen.insert(tag)
                result.append(tag)
            }
        }
        return result
    }

    private var filteredItems: [ThemeStoreCatalogItem] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let list = kindFilteredItems.filter { item in
            if likedOnly, item.likedByMe != true { return false }
            if let authorFilter, item.author != authorFilter { return false }
            if let selectedTag, !item.tags.contains(selectedTag) { return false }
            if q.isEmpty { return true }
            return item.name.localizedCaseInsensitiveContains(q)
                || item.tagline.localizedCaseInsensitiveContains(q)
                || item.author.localizedCaseInsensitiveContains(q)
                || item.tags.contains(where: { $0.localizedCaseInsensitiveContains(q) })
        }
        switch sortOrder {
        case .downloads:
            return list.sorted { $0.downloads > $1.downloads }
        case .likes:
            return list.sorted { ($0.likesCount ?? 0) > ($1.likesCount ?? 0) }
        case .latest:
            return list.sorted { $0.updatedAt > $1.updatedAt }
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let banner = statusBanner ?? store.lastErrorMessage {
                    HStack(spacing: 8) {
                        Image(systemName: store.lastErrorMessage != nil && statusBanner == nil ? "exclamationmark.triangle.fill" : "sparkles")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                        Text(banner)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button {
                            withAnimation(AppMotion.snappy) {
                                statusBanner = nil
                                store.lastErrorMessage = nil
                            }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(palette.inkMuted)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .groupedStudyCard(palette)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }

                sourceControlBar

                if !availableUpdates.isEmpty {
                    updatesAvailableCard
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                if store.sources.isEmpty {
                    emptySourceSetupCard
                } else {
                    searchAndFilterBar

                    if store.isRefreshing && store.activeItems.isEmpty {
                        AppLoadingIndicator(text: "正在加载主题广场…")
                            .padding(.vertical, 44)
                    } else if filteredItems.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "paintpalette")
                                .font(.title2)
                                .foregroundStyle(palette.inkMuted)
                            Text(store.activeItems.isEmpty ? "当前主题源暂无已上架主题" : "没有找到匹配的主题")
                                .font(.subheadline)
                                .foregroundStyle(palette.inkSecondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 44)
                        .groupedStudyCard(palette)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 158), spacing: 12)], spacing: 12) {
                            ForEach(filteredItems) { item in
                                themeStoreCard(item)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, 32)
        }
        .animation(AppMotion.snappy, value: statusBanner)
        .animation(AppMotion.snappy, value: availableUpdates.count)
        .animation(AppMotion.snappy, value: selectedKind)
        .animation(AppMotion.snappy, value: selectedTag)
        .groupedStudyCanvas(palette)
        .navigationTitle("在线主题广场")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isPresentedAsSheet {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    activeHubSheet = .publish
                } label: {
                    Image(systemName: "arrow.up.circle")
                }
                .accessibilityLabel("发布本地主题到广场")

                Button {
                    activeHubSheet = .auth
                } label: {
                    Image(systemName: store.hubUser != nil ? "person.crop.circle.fill" : "person.crop.circle")
                }
                .accessibilityLabel("创作者账号")

                Button {
                    activeHubSheet = .sources
                } label: {
                    Image(systemName: "server.rack")
                }
                .accessibilityLabel("管理主题源")

                Button {
                    Task {
                        await store.refreshAllSubscribedCatalogs(installedPacks: themeManager.customPacks)
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(store.isRefreshing || store.sources.isEmpty)
                .accessibilityLabel("刷新主题广场")
            }
        }
        .hidesMainDock()
        .refreshable {
            await store.refreshAllSubscribedCatalogs(installedPacks: themeManager.customPacks)
        }
        .task {
            if let rawCatalog = initialCatalogURL,
               let normalized = ThemeStoreClient.normalizedCatalogURL(from: rawCatalog) {
                if let existing = store.sources.first(where: { $0.catalogURL.caseInsensitiveCompare(normalized) == .orderedSame }) {
                    store.activeSourceID = existing.id
                } else {
                    pendingExternalCatalogURL = normalized
                }
            }
            await store.refreshAllSubscribedCatalogs(installedPacks: themeManager.customPacks)
            if pendingExternalCatalogURL == nil,
               let initialThemeID,
               let match = store.activeItems.first(where: { $0.id == initialThemeID }) {
                selectedItem = match
            }
        }
        .alert(
            "添加外部主题源？",
            isPresented: Binding(
                get: { pendingExternalCatalogURL != nil },
                set: { if !$0 { pendingExternalCatalogURL = nil } }
            )
        ) {
            Button("取消", role: .cancel) { pendingExternalCatalogURL = nil }
            Button("确认添加并加载") {
                guard let url = pendingExternalCatalogURL else { return }
                pendingExternalCatalogURL = nil
                _ = store.addOrSelectSource(name: "", rawURL: url)
                Task {
                    await store.refreshActiveCatalog()
                    if let initialThemeID,
                       let match = store.activeItems.first(where: { $0.id == initialThemeID }) {
                        selectedItem = match
                    }
                }
            }
        } message: {
            Text("检测到外部链接请求订阅第三方主题源：\n\(pendingExternalCatalogURL ?? "")\n请确认来源可信后再添加。")
        }
        .sheet(item: $activeHubSheet) { sheet in
            switch sheet {
            case .sources:
                ThemeStoreSourceManagerSheet(store: store, palette: palette) {
                    Task { await store.refreshActiveCatalog() }
                }
            case .auth:
                ThemeHubAuthSheet(catalogURL: activeCatalogURL, palette: palette) { user in
                    statusBanner = "已登录广场账号：\(user.displayName)"
                }
            case .publish:
                ThemeHubPublishSheet(catalogURL: activeCatalogURL, palette: palette) { message in
                    statusBanner = message
                }
            }
        }
        .sheet(item: $selectedItem) { item in
            ThemeOnlineDetailSheet(
                item: item,
                catalogURL: activeCatalogURL,
                installedPack: store.installedPack(for: item, catalogURL: activeCatalogURL, in: themeManager.customPacks),
                isInstalling: store.installingThemeID == item.id,
                palette: palette,
                onFilterByAuthor: { author in
                    selectedItem = nil
                    withAnimation(AppMotion.snappy) {
                        authorFilter = author
                    }
                },
                onInstallOrUpdate: {
                    handleInstallOrUpdateTap(item: item, catalogURL: activeCatalogURL)
                }
            )
            .presentationDragIndicator(.visible)
        }
        .confirmationDialog(
            "检测到本地修改",
            isPresented: Binding(
                get: { conflictTarget != nil },
                set: { if !$0 { conflictTarget = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let target = conflictTarget {
                Button("覆盖更新（保留绑定与分组）", role: .destructive) {
                    conflictTarget = nil
                    performInstall(item: target.item, catalogURL: target.catalogURL, replacePackID: target.localPack.id)
                }
                Button("保留我的修改，另存为新主题") {
                    conflictTarget = nil
                    performInstall(item: target.item, catalogURL: target.catalogURL, replacePackID: nil)
                }
            }
            Button("取消", role: .cancel) { conflictTarget = nil }
        } message: {
            if let target = conflictTarget {
                Text("你在本地修改过「\(target.localPack.name)」。直接覆盖会用作者新版 v\(target.item.revision) 替换当前调整；另存为新主题则保留你的修改。")
            }
        }
    }

    // MARK: - Subviews

    private var sourceControlBar: some View {
        HStack(spacing: 10) {
            if store.sources.isEmpty {
                Label("尚未连接主题广场域名", systemImage: "globe")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                Spacer()
                Button("添加源地址") { activeHubSheet = .sources }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.primaryButtonFg)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(palette.accent, in: Capsule())
                    .buttonStyle(.plain)
            } else {
                Menu {
                    ForEach(store.sources) { src in
                        Button {
                            store.activeSourceID = src.id
                            Task { await store.refreshActiveCatalog() }
                        } label: {
                            if src.id == store.activeSource?.id {
                                Label(src.name, systemImage: "checkmark")
                            } else {
                                Text(src.name)
                            }
                        }
                    }
                    Divider()
                    Button {
                        activeHubSheet = .sources
                    } label: {
                        Label("添加或管理主题源…", systemImage: "plus.circle")
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "globe")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                        Text(store.activeSource?.name ?? "主题广场")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(palette.inkMuted)
                    }
                }

                Spacer()

                Menu {
                    ForEach(SortOrder.allCases, id: \.self) { order in
                        Button {
                            withAnimation(AppMotion.snappy) { sortOrder = order }
                        } label: {
                            if sortOrder == order {
                                Label(order.rawValue, systemImage: "checkmark")
                            } else {
                                Text(order.rawValue)
                            }
                        }
                    }
                } label: {
                    Label(sortOrder.rawValue, systemImage: "arrow.up.arrow.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.inkSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(palette.cardElevated, in: Capsule())
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .groupedStudyCard(palette)
    }

    private var updatesAvailableCard: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(palette.accent.opacity(0.14))
                    .frame(width: 36, height: 36)
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(palette.accent)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("发现 \(availableUpdates.count) 套主题有新版本")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Text(availableUpdates.map { "\($0.localPack.name) v\($0.installedRevision)→v\($0.remoteItem.revision)" }.joined(separator: " · "))
                    .font(.caption2)
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button {
                Task { await updateAllCleanThemes() }
            } label: {
                if isBatchUpdating {
                    ProgressView().controlSize(.mini).tint(palette.primaryButtonFg)
                        .frame(width: 58, height: 30)
                } else {
                    Text("一键更新")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                }
            }
            .background(palette.accent, in: Capsule())
            .buttonStyle(StudyCardPressStyle())
            .disabled(isBatchUpdating)
        }
        .padding(14)
        .groupedStudyCard(palette)
    }

    private var emptySourceSetupCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "icloud.and.arrow.down")
                .font(.system(size: 34))
                .foregroundStyle(palette.accent)
            Text("接入你的观页主题广场")
                .font(.headline)
                .foregroundStyle(palette.inkPrimary)
            Text("部署 `ThemeHubWeb` 到 Cloudflare Workers 后，填入自定义域名（如 `https://themes.yourdomain.com`），即可在 App 内直接浏览、下载并一键更新主题。")
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)
                .multilineTextAlignment(.center)
            Button("添加主题源域名") {
                activeHubSheet = .sources
            }
            .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
            .padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .groupedStudyCard(palette)
    }

    private var searchAndFilterBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(palette.inkMuted)
                TextField("搜索主题名、作者或标签", text: $searchText)
                    .font(.subheadline)
                    .foregroundStyle(palette.inkPrimary)
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(palette.inkMuted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .groupedStudyCard(palette)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    tagChip(title: "全部 (\(store.activeItems.count))", active: selectedKind == nil && !likedOnly) {
                        selectedKind = nil
                        selectedTag = nil
                        likedOnly = false
                    }
                    if store.hubUser != nil {
                        tagChip(title: "♥ 我的点赞", active: likedOnly) {
                            likedOnly.toggle()
                        }
                    }
                    if let authorFilter {
                        tagChip(title: "作者：\(authorFilter) ×", active: true) {
                            self.authorFilter = nil
                        }
                    }
                    ForEach(ThemeStoreResourceKind.allCases) { kind in
                        let count = store.activeItems.filter { $0.resolvedKind == kind }.count
                        tagChip(title: "\(kind.displayName) (\(count))", active: selectedKind == kind) {
                            selectedKind = (selectedKind == kind) ? nil : kind
                            selectedTag = nil
                        }
                    }
                }
            }

            if !allTags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        tagChip(title: "全部标签", active: selectedTag == nil) {
                            selectedTag = nil
                        }
                        ForEach(allTags, id: \.self) { tag in
                            tagChip(title: tag, active: selectedTag == tag) {
                                selectedTag = (selectedTag == tag) ? nil : tag
                            }
                        }
                    }
                }
            }
        }
    }

    private func tagChip(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(AppMotion.snappy) { action() }
        } label: {
            Text(title)
                .font(.caption.weight(active ? .semibold : .medium))
                .foregroundStyle(active ? palette.primaryButtonFg : palette.inkSecondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(active ? palette.accent : palette.cardSurface, in: Capsule())
                .overlay(Capsule().strokeBorder(active ? Color.clear : palette.cardBorder, lineWidth: 0.7))
        }
        .buttonStyle(.plain)
    }

    private func themeStoreCard(_ item: ThemeStoreCatalogItem) -> some View {
        let local = item.resolvedKind == .theme
            ? store.installedPack(for: item, catalogURL: activeCatalogURL, in: themeManager.customPacks)
            : nil
        let hasUpdate = (local?.remoteSource?.installedRevision ?? Int.max) < item.revision
        let isInstalling = store.installingThemeID == item.id

        return Button {
            selectedItem = item
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .top) {
                    if let firstPreview = item.previewImages.first, let url = URL(string: firstPreview) {
                        AsyncImage(url: url) { phase in
                            switch phase {
                            case .success(let image):
                                image.resizable().scaledToFill()
                            default:
                                palettePreviewFallback(item)
                            }
                        }
                    } else {
                        palettePreviewFallback(item)
                    }

                    HStack {
                        Text(item.resolvedKind.displayName)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(palette.primaryButtonFg)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(palette.inkPrimary.opacity(0.62), in: Capsule())
                        Spacer()
                        Text(hasUpdate ? "可更新 v\(item.revision)" : "v\(item.revision)")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(palette.primaryButtonFg)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(hasUpdate ? palette.accent : palette.inkPrimary.opacity(0.68), in: Capsule())
                    }
                    .padding(8)
                }
                .frame(height: 132)
                .frame(maxWidth: .infinity)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)
                    Text(item.tagline.isEmpty ? "by \(item.author)" : item.tagline)
                        .font(.caption2)
                        .foregroundStyle(palette.inkSecondary)
                        .lineLimit(1)
                }

                HStack(spacing: 4) {
                    Text(item.author)
                        .font(.system(size: 10.5))
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                    if let likes = item.likesCount, likes > 0 {
                        Text("♥\(likes)")
                            .font(.system(size: 10, weight: .medium).monospacedDigit())
                            .foregroundStyle(palette.accent.opacity(0.85))
                    }
                    Spacer()
                    if isInstalling {
                        ProgressView().controlSize(.mini).tint(palette.accent)
                    } else if hasUpdate {
                        Text("更新")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(palette.accent)
                    } else if local != nil {
                        Text("已安装")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(palette.inkMuted)
                    } else {
                        Text("获取")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.accent)
                    }
                }
            }
            .padding(10)
            .groupedStudyCard(palette)
        }
        .buttonStyle(StudyCardPressStyle())
    }

    private func palettePreviewFallback(_ item: ThemeStoreCatalogItem) -> some View {
        let light = item.canvasLightHex.flatMap(UIColor.init(hexString:)).map(Color.init(uiColor:)) ?? palette.cardSurface
        let dark = item.canvasDarkHex.flatMap(UIColor.init(hexString:)).map(Color.init(uiColor:)) ?? palette.cardElevated
        let accent = item.accentHex.flatMap(UIColor.init(hexString:)).map(Color.init(uiColor:)) ?? palette.accent
        return ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: [light, dark], startPoint: .topLeading, endPoint: .bottomTrailing)
            ZStack {
                Circle()
                    .fill(accent)
                    .frame(width: 30, height: 30)
                Image(systemName: item.resolvedKind.symbolName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.primaryButtonFg)
            }
            .padding(10)
        }
    }

    // MARK: - Actions

    private func handleInstallOrUpdateTap(item: ThemeStoreCatalogItem, catalogURL: String) {
        if item.resolvedKind == .theme,
           let local = store.installedPack(for: item, catalogURL: catalogURL, in: themeManager.customPacks) {
            if local.remoteSource?.hasLocalEdits == true {
                selectedItem = nil
                conflictTarget = (item, local, catalogURL)
            } else {
                performInstall(item: item, catalogURL: catalogURL, replacePackID: local.id)
            }
        } else {
            performInstall(item: item, catalogURL: catalogURL, replacePackID: nil)
        }
    }

    private func performInstall(item: ThemeStoreCatalogItem, catalogURL: String, replacePackID: String?) {
        Task {
            do {
                let message = try await store.installResource(
                    item: item,
                    catalogURL: catalogURL,
                    themeManager: themeManager,
                    settings: settings,
                    replaceExistingPackID: replacePackID,
                    activateGlobal: true
                )
                UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: 0.7)
                selectedItem = nil
                withAnimation(AppMotion.snappy) {
                    statusBanner = message
                }
            } catch {
                withAnimation(AppMotion.snappy) {
                    statusBanner = "安装失败：\(error.localizedDescription)"
                }
            }
        }
    }

    private func updateAllCleanThemes() async {
        let updates = availableUpdates
        guard !updates.isEmpty else { return }
        isBatchUpdating = true
        defer { isBatchUpdating = false }

        var updatedCount = 0
        var failedCount = 0
        var skippedEdited = 0
        for upd in updates {
            if upd.hasLocalEdits {
                skippedEdited += 1
                continue
            }
            do {
                _ = try await store.installResource(
                    item: upd.remoteItem,
                    catalogURL: upd.catalogURL,
                    themeManager: themeManager,
                    settings: settings,
                    replaceExistingPackID: upd.localPack.id,
                    activateGlobal: themeManager.activePackID == upd.localPack.id
                )
                updatedCount += 1
            } catch {
                failedCount += 1
            }
        }
        withAnimation(AppMotion.snappy) {
            if failedCount > 0 {
                statusBanner = "已更新 \(updatedCount) 套，失败 \(failedCount) 套" + (skippedEdited > 0 ? "，\(skippedEdited) 套含本地修改" : "")
            } else if skippedEdited > 0 {
                statusBanner = "已更新 \(updatedCount) 套主题，\(skippedEdited) 套含本地修改请单独确认"
            } else {
                statusBanner = "已全部更新 \(updatedCount) 套主题"
            }
        }
    }
}

private struct ThemeOnlineDetailSheet: View {
    let item: ThemeStoreCatalogItem
    let catalogURL: String
    let installedPack: ThemePack?
    let isInstalling: Bool
    let palette: AppSkinPalette
    var onFilterByAuthor: ((String) -> Void)? = nil
    let onInstallOrUpdate: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var revisions: [ThemeStoreRevisionEntry] = []
    @State private var zoomedPreviewIndex: Int? = nil
    @State private var shareCopiedNotice = false

    private var shareURL: URL? {
        ThemeStoreClient.sharePageURL(themeID: item.id, catalogURL: catalogURL)
    }

    private var installedRev: Int? { installedPack?.remoteSource?.installedRevision }
    private var hasUpdate: Bool {
        if let installedRev { return item.revision > installedRev }
        return false
    }

    private var primaryButtonTitle: String {
        if isInstalling { return "正在下载校验…" }
        let sizeText = ByteCountFormatter.string(fromByteCount: Int64(item.fileSizeBytes), countStyle: .file)
        switch item.resolvedKind {
        case .theme:
            if hasUpdate, let installedRev { return "更新至 v\(item.revision)（当前 v\(installedRev)）" }
            if installedPack != nil { return "重新下载并应用" }
            return "下载并应用（\(sizeText)）"
        case .bubble:
            return "导入到气泡素材库（\(sizeText)）"
        case .widget:
            return "添加到阅读手帐（\(sizeText)）"
        case .bookDetail:
            return "导入到详情页模板库（\(sizeText)）"
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !item.previewImages.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("实景预览截图（\(item.previewImages.count) 张）")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.inkSecondary)
                                Spacer()
                                Text("轻点查看大图")
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                            }
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 10) {
                                    ForEach(Array(item.previewImages.enumerated()), id: \.offset) { idx, urlStr in
                                        if let url = URL(string: urlStr) {
                                            Button {
                                                zoomedPreviewIndex = idx
                                            } label: {
                                                AsyncImage(url: url) { phase in
                                                    switch phase {
                                                    case .success(let image):
                                                        image.resizable().scaledToFill()
                                                    default:
                                                        palette.cardElevated
                                                    }
                                                }
                                                .frame(width: 170, height: 300)
                                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                                        .strokeBorder(palette.cardBorder, lineWidth: palette.cardBorderWidth)
                                                )
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }
                        }
                    }

                    if item.resolvedKind == .theme {
                        ThemeHubLivePreviewCard(item: item, palette: palette)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(item.name)
                                .font(.title3.weight(.bold))
                                .foregroundStyle(palette.inkPrimary)
                            Spacer()
                            Text("v\(item.revision)")
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(palette.accent)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(palette.accent.opacity(0.12), in: Capsule())
                        }
                        HStack(spacing: 6) {
                            Button {
                                onFilterByAuthor?(item.author)
                            } label: {
                                Text("作者：\(item.author) ↗")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                            }
                            .buttonStyle(.plain)
                            Text("· \(item.downloads) 次下载")
                                .font(.caption)
                                .foregroundStyle(palette.inkMuted)
                        }
                        if !item.tagline.isEmpty {
                            Text(item.tagline)
                                .font(.subheadline)
                                .foregroundStyle(palette.inkSecondary)
                                .padding(.top, 2)
                        }
                    }
                    .padding(14)
                    .groupedStudyCard(palette)

                    Button(action: onInstallOrUpdate) {
                        HStack(spacing: 8) {
                            if isInstalling {
                                ProgressView().controlSize(.small).tint(palette.primaryButtonFg)
                            } else {
                                Image(systemName: hasUpdate ? "arrow.down.circle.fill" : "square.and.arrow.down")
                            }
                            Text(primaryButtonTitle)
                                .font(.subheadline.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                    .disabled(isInstalling)

                    ThemeHubSocialDetailSection(
                        item: item,
                        catalogURL: catalogURL,
                        palette: palette
                    )

                    VStack(alignment: .leading, spacing: 10) {
                        Text("版本更新日志")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)

                        let displayRevs: [ThemeStoreRevisionEntry] = revisions.isEmpty
                            ? [ThemeStoreRevisionEntry(revision: item.revision, fileSizeBytes: item.fileSizeBytes, sha256: item.sha256, changelog: item.changelog, createdAt: item.updatedAt)]
                            : revisions

                        ForEach(displayRevs) { rev in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text("v\(rev.revision)")
                                        .font(.caption.weight(.bold).monospacedDigit())
                                        .foregroundStyle(palette.accent)
                                    Spacer()
                                    Text(ByteCountFormatter.string(fromByteCount: Int64(rev.fileSizeBytes), countStyle: .file))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(palette.inkMuted)
                                }
                                Text(rev.changelog.isEmpty ? "常规更新" : rev.changelog)
                                    .font(.caption)
                                    .foregroundStyle(palette.inkSecondary)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                    .padding(14)
                    .groupedStudyCard(palette)
                }
                .padding(18)
            }
            .groupedStudyCanvas(palette)
            .navigationTitle("\(item.resolvedKind.displayName)详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                if let shareURL {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button {
                            UIPasteboard.general.string = shareURL.absoluteString
                            shareCopiedNotice = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                                shareCopiedNotice = false
                            }
                        } label: {
                            Image(systemName: shareCopiedNotice ? "checkmark" : "link")
                        }
                        .accessibilityLabel("复制分享链接")

                        ShareLink(
                            item: shareURL,
                            subject: Text(item.name),
                            message: Text("分享一套观页主题「\(item.name)」：\(item.tagline)")
                        ) {
                            Image(systemName: "square.and.arrow.up")
                        }
                    }
                }
            }
            .fullScreenCover(isPresented: Binding(
                get: { zoomedPreviewIndex != nil },
                set: { if !$0 { zoomedPreviewIndex = nil } }
            )) {
                ThemePreviewZoomGallerySheet(
                    imageURLs: item.previewImages,
                    initialIndex: zoomedPreviewIndex ?? 0
                ) {
                    zoomedPreviewIndex = nil
                }
            }
            .task {
                if let detail = await ThemeStoreClient.shared.fetchThemeDetail(id: item.id, catalogURL: catalogURL) {
                    revisions = detail.revisions
                }
            }
        }
    }
}

private struct ThemePreviewZoomGallerySheet: View {
    let imageURLs: [String]
    let initialIndex: Int
    let onClose: () -> Void

    @State private var currentIndex: Int = 0

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()

            TabView(selection: $currentIndex) {
                ForEach(Array(imageURLs.enumerated()), id: \.offset) { idx, urlStr in
                    if let url = URL(string: urlStr) {
                        AsyncImage(url: url) { phase in
                            switch phase {
                            case .success(let image):
                                image
                                    .resizable()
                                    .scaledToFit()
                                    .padding(16)
                            case .failure:
                                Text("图片加载失败")
                                    .foregroundStyle(.white.opacity(0.7))
                            default:
                                ProgressView().tint(.white)
                            }
                        }
                        .tag(idx)
                    }
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))

            HStack {
                Text("\(min(currentIndex + 1, max(1, imageURLs.count))) / \(max(1, imageURLs.count))")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.black.opacity(0.5), in: Capsule())
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(.black.opacity(0.5), in: Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
        }
        .onAppear {
            currentIndex = min(max(0, initialIndex), max(0, imageURLs.count - 1))
        }
    }
}

private struct ThemeStoreSourceManagerSheet: View {
    let store: ThemeStoreClient
    let palette: AppSkinPalette
    let onChanged: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var nameInput = ""
    @State private var urlInput = ""
    @State private var errorHint: String? = nil

    var body: some View {
        NavigationStack {
            List {
                Section("添加主题广场源") {
                    TextField("源名称（可选，如 观页官方广场）", text: $nameInput)
                    TextField("域名或 catalog.json 地址", text: $urlInput)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if let errorHint {
                        Text(errorHint)
                            .font(.caption)
                            .foregroundStyle(palette.destructiveInk)
                    }
                    Button("添加并切换") {
                        guard store.addOrSelectSource(name: nameInput, rawURL: urlInput) != nil else {
                            errorHint = "请输入有效的 http(s) 域名或 catalog.json 地址"
                            return
                        }
                        nameInput = ""
                        urlInput = ""
                        errorHint = nil
                        onChanged()
                        dismiss()
                    }
                    .foregroundStyle(palette.accent)
                    .disabled(urlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if !store.sources.isEmpty {
                    Section("已订阅主题源") {
                        ForEach(store.sources) { src in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(src.name).font(.subheadline.weight(.medium))
                                    Text(src.catalogURL).font(.caption2).foregroundStyle(palette.inkMuted).lineLimit(1)
                                }
                                Spacer()
                                if src.id == store.activeSource?.id {
                                    Image(systemName: "checkmark").foregroundStyle(palette.accent)
                                }
                            }
                            .contentShape(Rectangle())
                            .onTapGesture {
                                store.activeSourceID = src.id
                                onChanged()
                                dismiss()
                            }
                            .swipeActions {
                                if !src.isBuiltIn {
                                    Button("删除", role: .destructive) {
                                        store.removeSource(id: src.id)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .groupedStudyCanvas(palette)
            .navigationTitle("管理主题源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
