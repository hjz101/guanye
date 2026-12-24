import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Crisp Vector SVG Preview Tile (CoreGraphics via SwiftDraw)

struct ThemeLibrarySVGPreview: View {
    let svgXML: String
    let palette: AppSkinPalette
    var size: CGSize = CGSize(width: 96, height: 48)

    var body: some View {
        let accentHex = UIColor(palette.accent).hexString
        let tokens = ReaderSVGRenderer.ColorTokens(
            currentColorHex: accentHex,
            accentHex: accentHex,
            inkHex: UIColor(palette.inkPrimary).hexString,
            secondaryInkHex: UIColor(palette.inkSecondary).hexString,
            paperHex: UIColor(palette.cardSurface).hexString
        )
        let normalizedXML = svgXML.replacingOccurrences(of: "{{accent}}", with: "var(--accent)")
        Group {
            if let img = ReaderSVGRenderer.shared.rasterize(
                xml: normalizedXML,
                size: size,
                tokens: tokens,
                scale: UITraitCollection.current.displayScale
            ) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: size.width, maxHeight: size.height)
            } else {
                Image(systemName: "scribble.variable")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(palette.accent)
            }
        }
    }
}

// MARK: - Full-Screen Theme Asset Library View

struct ThemeAssetLibraryView: View {
    @Environment(\.colorScheme) var colorScheme
    @Environment(ThemeManager.self) var themeManager

    enum FilterTab: String, CaseIterable, Identifiable {
        case all = "全部"
        case wallpaper = "壁纸"
        case texture = "底纹"
        case icon = "图标"
        case svg = "SVG"
        case css = "CSS"
        case launchAnimation = "动效"
        var id: String { rawValue }

        var assetKind: ThemeAssetKind? {
            switch self {
            case .all, .launchAnimation: return nil
            case .wallpaper: return .wallpaper
            case .texture: return .texture
            case .icon: return .icon
            case .svg: return .svg
            case .css: return .css
            }
        }
    }

    enum SortOrder: String, CaseIterable, Identifiable { case grouped = "默认分组"; case sizeDesc = "按体积排序"; var id: String { rawValue } }

    @State var launchStore = LaunchAnimationStore.shared
    @State var loaderStore = LoadingAnimationStore.shared
    @State var selectedFilter: FilterTab = .all
    @State var searchQuery: String = ""
    @State var sortOrder: SortOrder = .grouped
    @State var isMultiSelectMode: Bool = false
    @State var selectedAssetIDs: Set<UUID> = []
    @State var selectedLaunchIDs: Set<String> = []
    @State var selectedLoaderIDs: Set<String> = []
    @State var showBatchDeleteConfirm = false
    @State var photoPickerItems: [PhotosPickerItem] = []
    @State var activePhotoImportKind: ThemeAssetKind = .wallpaper
    @State var showPhotoPicker = false
    @State var showSVGImportSheet = false
    @State var showCSSImportSheet = false
    @State var previewLaunchItem: LaunchAnimationItem?
    @State var launchExportURL: URL?
    @State var renamingAsset: ThemeLibraryAsset?
    @State var renameDraft = ""
    @State var statusMessage: String?
    @State var storageBytes: Int64 = 0
    @State var assetFileSizes: [UUID: Int64] = [:]
    @State var groupExpansionOverrides: [String: Bool] = [:]

    var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var activeThemeName: String {
        themeManager.effectivePack(for: colorScheme).name
    }

    var allAssets: [ThemeLibraryAsset] {
        _ = themeManager.assetLibraryRevision
        let base = themeManager.assetStore.libraryAssets(kind: nil, includeBuiltInSVG: true)
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return base }
        return base.filter {
            $0.name.localizedCaseInsensitiveContains(q)
                || ($0.groupName?.localizedCaseInsensitiveContains(q) == true)
        }
    }

    var filteredVisibleAssets: [ThemeLibraryAsset] {
        if let kind = selectedFilter.assetKind {
            return allAssets.filter { $0.kind == kind }
        }
        return selectedFilter == .launchAnimation ? [] : allAssets
    }

    func byteSize(of asset: ThemeLibraryAsset) -> Int64 {
        if let cached = assetFileSizes[asset.id] { return cached }
        if let svg = asset.svgContent { return Int64(svg.utf8.count) }
        if let css = asset.cssContent { return Int64(css.utf8.count) }
        return 0
    }

    var totalSelectedCount: Int {
        selectedAssetIDs.count + selectedLaunchIDs.count + selectedLoaderIDs.count
    }

    var visibleLaunchItems: [LaunchAnimationItem] {
        guard selectedFilter == .all || selectedFilter == .launchAnimation else { return [] }
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return launchStore.customItems }
        return launchStore.customItems.filter { $0.name.localizedCaseInsensitiveContains(q) }
    }

    var visibleLoaderItems: [LoadingAnimationItem] {
        guard selectedFilter == .all || selectedFilter == .launchAnimation else { return [] }
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return loaderStore.customItems }
        return loaderStore.customItems.filter { $0.name.localizedCaseInsensitiveContains(q) }
    }

    func clearAllSelections() {
        selectedAssetIDs.removeAll()
        selectedLaunchIDs.removeAll()
        selectedLoaderIDs.removeAll()
    }

    func toggleAssetSelection(_ asset: ThemeLibraryAsset) {
        guard !asset.isBuiltIn else { return }
        if selectedAssetIDs.contains(asset.id) {
            selectedAssetIDs.remove(asset.id)
        } else {
            selectedAssetIDs.insert(asset.id)
        }
    }

    func toggleLaunchSelection(_ item: LaunchAnimationItem) {
        if selectedLaunchIDs.contains(item.id) {
            selectedLaunchIDs.remove(item.id)
        } else {
            selectedLaunchIDs.insert(item.id)
        }
    }

    func toggleLoaderSelection(_ item: LoadingAnimationItem) {
        if selectedLoaderIDs.contains(item.id) {
            selectedLoaderIDs.remove(item.id)
        } else {
            selectedLoaderIDs.insert(item.id)
        }
    }

    func toggleAssetGroupSelection(_ removableIDs: Set<UUID>) {
        guard !removableIDs.isEmpty else { return }
        if removableIDs.isSubset(of: selectedAssetIDs) {
            selectedAssetIDs.subtract(removableIDs)
        } else {
            selectedAssetIDs.formUnion(removableIDs)
        }
    }

    var wallpapers: [ThemeLibraryAsset] {
        allAssets.filter { $0.kind == .wallpaper }
    }

    var textures: [ThemeLibraryAsset] {
        allAssets.filter { $0.kind == .texture }
    }

    var icons: [ThemeLibraryAsset] {
        allAssets.filter { $0.kind == .icon }
    }

    var svgs: [ThemeLibraryAsset] {
        allAssets.filter { $0.kind == .svg }
    }

    var cssAssets: [ThemeLibraryAsset] {
        allAssets.filter { $0.kind == .css }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                if let statusMessage {
                    ThemeAssetStatusBanner(
                        message: statusMessage,
                        palette: palette,
                        onDismiss: {
                            withAnimation(AppMotion.snappy) {
                                self.statusMessage = nil
                            }
                        }
                    )
                    .transition(.move(edge: .top).combined(with: .opacity))
                }

                ThemeAssetFilterBar(palette: palette, selectedFilter: $selectedFilter)

                ThemeAssetSearchBar(
                    palette: palette,
                    searchQuery: $searchQuery,
                    sortOrder: $sortOrder
                )

                if sortOrder == .sizeDesc && selectedFilter != .launchAnimation {
                    AnyView(sizeSortedAssetsSection)
                        .transition(.opacity)
                } else {
                    if selectedFilter == .all || selectedFilter == .wallpaper {
                        AnyView(wallpaperSection)
                            .transition(.opacity)
                    }

                    if selectedFilter == .all || selectedFilter == .texture {
                        AnyView(textureSection)
                            .transition(.opacity)
                    }

                    if selectedFilter == .all || selectedFilter == .icon {
                        AnyView(iconSection)
                            .transition(.opacity)
                    }

                    if selectedFilter == .all || selectedFilter == .svg {
                        AnyView(svgSection)
                            .transition(.opacity)
                    }

                    if selectedFilter == .all || selectedFilter == .css {
                        AnyView(cssSection)
                            .transition(.opacity)
                    }

                    if selectedFilter == .all || selectedFilter == .launchAnimation {
                        AnyView(launchAnimationSection)
                            .transition(.opacity)
                        AnyView(loadingAnimationSection)
                            .transition(.opacity)
                    }
                }

                AnyView(storageSummaryBar)
            }
            .animation(AppMotion.snappy, value: selectedFilter)
            .animation(AppMotion.snappy, value: sortOrder)
            .animation(AppMotion.gentle, value: statusMessage)
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, isMultiSelectMode ? 88 : 32)
        }
        .groupedStudyCanvas(palette)
        .safeAreaInset(edge: .bottom) {
            if isMultiSelectMode {
                AnyView(batchActionBar)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .navigationTitle("主题素材库")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(isMultiSelectMode ? "完成" : "多选") {
                    withAnimation(AppMotion.snappy) {
                        isMultiSelectMode.toggle()
                        if !isMultiSelectMode { clearAllSelections() }
                    }
                }
                .font(.subheadline.weight(isMultiSelectMode ? .semibold : .regular))
                .foregroundStyle(isMultiSelectMode ? palette.accent : palette.inkPrimary)
            }
            ToolbarItem(placement: .topBarTrailing) {
                ThemeAssetImportMenu(
                    accent: palette.accent,
                    onImportWallpaper: { presentPhotoPicker(for: .wallpaper) },
                    onImportTexture: { presentPhotoPicker(for: .texture) },
                    onImportIcon: { presentPhotoPicker(for: .icon) },
                    onImportSVG: { showSVGImportSheet = true },
                    onImportCSS: { showCSSImportSheet = true },
                    onImportStylesPackage: presentStylesPackageImporter,
                    onImportLaunchAnimation: presentLaunchFilePicker,
                    onImportLoaderAnimation: presentLoaderFilePicker,
                    onCollectFromThemes: collectFromCustomThemes
                )
            }
        }
        .photosPicker(
            isPresented: $showPhotoPicker,
            selection: $photoPickerItems,
            maxSelectionCount: activePhotoImportKind == .icon ? 12 : 8,
            matching: .images
        )
        .onChange(of: photoPickerItems) { _, items in
            guard !items.isEmpty else { return }
            let kind = activePhotoImportKind
            Task { await importPhotoItems(items, kind: kind) }
        }
        .sheet(isPresented: $showSVGImportSheet) {
            ThemeLibrarySVGImportSheet(palette: palette) { name, rawSVG in
                do {
                    _ = try themeManager.assetStore.saveLibrarySVG(name: name, rawSVG: rawSVG)
                    themeManager.bumpAssetLibraryRevision()
                    storageBytes = themeManager.assetStore.totalStorageBytes()
                    statusMessage = "已保存 SVG 素材「\(name)」"
                    return nil
                } catch {
                    return error.localizedDescription
                }
            }
        }
        .sheet(isPresented: $showCSSImportSheet) {
            ThemeLibraryCSSImportSheet(palette: palette) { name, rawCSS, scope in
                do {
                    _ = try themeManager.assetStore.saveLibraryCSS(name: name, rawCSS: rawCSS, scope: scope)
                    themeManager.bumpAssetLibraryRevision()
                    storageBytes = themeManager.assetStore.totalStorageBytes()
                    statusMessage = "已保存 CSS 样式「\(name)」"
                    return nil
                } catch {
                    return error.localizedDescription
                }
            }
        }
        .fullScreenCover(item: $previewLaunchItem) { item in
            LaunchAnimationOverlayView(
                item: item,
                store: launchStore,
                palette: palette,
                duration: launchStore.durationSeconds,
                allowSkip: true,
                muteVideo: launchStore.muteVideoAudio
            ) {
                previewLaunchItem = nil
            }
        }
        .sheet(isPresented: Binding(
            get: { launchExportURL != nil },
            set: { if !$0 { launchExportURL = nil } }
        )) {
            if let launchExportURL {
                ShareActivitySheet(activityItems: [launchExportURL]) {
                    self.launchExportURL = nil
                }
            }
        }
        .alert("重命名素材", isPresented: Binding(
            get: { renamingAsset != nil },
            set: { if !$0 { renamingAsset = nil } }
        )) {
            TextField("素材名称", text: $renameDraft)
            Button("取消", role: .cancel) { renamingAsset = nil }
            Button("保存") {
                if let target = renamingAsset {
                    try? themeManager.assetStore.renameLibraryAsset(id: target.id, newName: renameDraft)
                    themeManager.bumpAssetLibraryRevision()
                }
                renamingAsset = nil
            }
        }
        .confirmationDialog(
            "批量删除 \(totalSelectedCount) 项素材",
            isPresented: $showBatchDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("确认删除 \(totalSelectedCount) 项素材", role: .destructive) {
                performBatchDelete()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将从素材库移除已选的 \(totalSelectedCount) 项素材；仍被现有主题引用的底层文件会自动保留。")
        }
        .task(id: themeManager.assetLibraryRevision) {
            let store = themeManager.assetStore
            let snapshot = store.libraryAssets(kind: nil, includeBuiltInSVG: true)
            let (bytes, sizes) = await Task.detached(priority: .utility) {
                (store.totalStorageBytes(), store.computeByteSizes(for: snapshot))
            }.value
            if !Task.isCancelled {
                storageBytes = bytes
                assetFileSizes = sizes
            }
        }
        .task(id: "\(selectedFilter.rawValue)_\(themeManager.assetLibraryRevision)") {
            let filenames = filteredVisibleAssets.compactMap(\.filename).filter { !$0.isEmpty }
            let pixelSize = (selectedFilter == .icon) ? 144 : 320
            await ThemeAssetImagePipeline.shared.prefetchThumbnails(
                filenames: filenames,
                maxPixelSize: pixelSize,
                from: themeManager.assetStore
            )
        }
        .onDisappear {
            Task { await ThemeAssetImagePipeline.shared.cancelPrefetch() }
        }
    }

    // MARK: - Group Expansion & Bucketing Helpers

    func isGroupExpanded(
        sectionKey: String,
        group: ThemeAssetOriginGroup,
        bucketIndex: Int,
        itemCount: Int
    ) -> Bool {
        let key = "\(sectionKey)|\(group.id)"
        if let explicit = groupExpansionOverrides[key] {
            return explicit
        }
        if selectedFilter == .all {
            return bucketIndex == 0 && itemCount <= 6
        }
        return bucketIndex == 0 || itemCount <= 6
    }

    func toggleGroupExpansion(
        sectionKey: String,
        group: ThemeAssetOriginGroup,
        currentlyExpanded: Bool
    ) {
        let key = "\(sectionKey)|\(group.id)"
        withAnimation(AppMotion.snappy) {
            groupExpansionOverrides[key] = !currentlyExpanded
        }
    }

    func assetBuckets(for items: [ThemeLibraryAsset]) -> [ThemeAssetGroupBucket<ThemeLibraryAsset>] {
        ThemeLibraryAsset.grouped(
            items,
            customPacks: themeManager.customPacks,
            activePackName: activeThemeName
        )
    }

    func groupedCustomItems<Item: Identifiable>(
        _ items: [Item],
        nameOf: (Item) -> String,
        idOf: (Item) -> String,
        themeBindings: [String: String]
    ) -> [ThemeAssetGroupBucket<Item>] {
        guard !items.isEmpty else { return [] }
        let packNameByAnimID: [String: String] = {
            var map: [String: String] = [:]
            for pack in themeManager.customPacks {
                if let animID = themeBindings[pack.id], map[animID] == nil {
                    map[animID] = pack.name
                }
            }
            return map
        }()
        var buckets: [ThemeAssetOriginGroup: [Item]] = [:]
        var order: [ThemeAssetOriginGroup] = []
        for item in items {
            let itemID = idOf(item)
            let rawName = nameOf(item)
            let group: ThemeAssetOriginGroup
            if let boundName = packNameByAnimID[itemID] {
                group = .theme(boundName)
            } else if let split = ThemeLibraryAsset.splitThemePrefixName(rawName) {
                group = .theme(split.themeName)
            } else {
                group = .standalone
            }
            if buckets[group] == nil { order.append(group) }
            buckets[group, default: []].append(item)
        }
        let currentActiveThemeName = activeThemeName
        let sorted = order.sorted { lhs, rhs in
            func tier(_ g: ThemeAssetOriginGroup) -> Int {
                switch g {
                case .standalone: return 0
                case .theme(let n): return (n == currentActiveThemeName) ? 1 : 2
                case .builtIn: return 3
                }
            }
            let lt = tier(lhs), rt = tier(rhs)
            if lt != rt { return lt < rt }
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }
        return sorted.compactMap { g in
            guard let list = buckets[g], !list.isEmpty else { return nil }
            return ThemeAssetGroupBucket(group: g, items: list)
        }
    }

    func shortDisplayName(_ rawName: String, in group: ThemeAssetOriginGroup) -> String {
        guard case .theme(let themeName) = group else { return rawName }
        for sep in [" · ", "·"] {
            let prefix = "\(themeName)\(sep)"
            if rawName.hasPrefix(prefix) {
                let rest = String(rawName.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !rest.isEmpty { return rest }
            }
        }
        return rawName
    }

    @ViewBuilder
    func assetMiniThumb(_ asset: ThemeLibraryAsset) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(palette.cardElevated)
            if asset.kind == .svg, let svg = asset.svgContent {
                ThemeLibrarySVGPreview(svgXML: svg, palette: palette, size: CGSize(width: 18, height: 18))
            } else if asset.kind == .css {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(palette.accent)
            } else if let filename = asset.filename, !filename.isEmpty {
                ThemeAssetThumbnailView(
                    filename: filename,
                    assetStore: themeManager.assetStore,
                    maxPixelSize: 96,
                    contentMode: asset.kind == .icon ? .fit : .fill,
                    placeholderColor: palette.cardElevated
                )
                .frame(width: asset.kind == .icon ? 16 : 24, height: asset.kind == .icon ? 16 : 24)
                .clipped()
            }
        }
        .frame(width: 24, height: 24)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    func collapsibleAssetGroupCard<Content: View>(
        sectionKey: String,
        bucket: ThemeAssetGroupBucket<ThemeLibraryAsset>,
        bucketIndex: Int,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let expanded = isGroupExpanded(
            sectionKey: sectionKey,
            group: bucket.group,
            bucketIndex: bucketIndex,
            itemCount: bucket.items.count
        )
        let isActiveTheme: Bool = {
            if case .theme(let n) = bucket.group { return n == activeThemeName }
            return false
        }()
        let removableIDs = Set(bucket.items.filter { !$0.isBuiltIn }.map(\.id))
        let groupAllSelected = !removableIDs.isEmpty && removableIDs.isSubset(of: selectedAssetIDs)

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                if isMultiSelectMode && !removableIDs.isEmpty {
                    Button {
                        toggleAssetGroupSelection(removableIDs)
                    } label: {
                        Image(systemName: groupAllSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(groupAllSelected ? palette.accent : palette.inkMuted)
                            .frame(width: 44, height: 48)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(groupAllSelected ? "取消全选\(bucket.group.title)" : "全选\(bucket.group.title)")
                }

                Button {
                    toggleGroupExpansion(sectionKey: sectionKey, group: bucket.group, currentlyExpanded: expanded)
                } label: {
                    HStack(spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(bucket.group == .builtIn ? palette.cardElevated : palette.accent.opacity(0.12))
                            Image(systemName: bucket.group.systemImage)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(bucket.group == .builtIn ? palette.inkSecondary : palette.accent)
                        }
                        .frame(width: 28, height: 28)

                        Text(bucket.group.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                            .lineLimit(1)

                        if isActiveTheme {
                            Text("当前主题")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(palette.accent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(palette.accent.opacity(0.12), in: Capsule())
                        }

                        Text("\(bucket.items.count) 项")
                            .font(.caption.monospacedDigit().weight(.medium))
                            .foregroundStyle(palette.inkMuted)

                        Spacer(minLength: 4)

                        if !expanded {
                            HStack(spacing: 4) {
                                ForEach(bucket.items.prefix(3)) { sample in
                                    assetMiniThumb(sample)
                                }
                            }
                        }

                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkMuted)
                            .rotationEffect(.degrees(expanded ? 180 : 0))
                    }
                    .padding(.leading, (isMultiSelectMode && !removableIDs.isEmpty) ? 2 : 12)
                    .padding(.trailing, 12)
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .contextMenu {
                Button {
                    toggleGroupExpansion(sectionKey: sectionKey, group: bucket.group, currentlyExpanded: expanded)
                } label: {
                    Label(expanded ? "收起本组" : "展开本组", systemImage: expanded ? "chevron.up" : "chevron.down")
                }
                if !removableIDs.isEmpty {
                    Divider()
                    Button(role: .destructive) {
                        let removed = (try? themeManager.assetStore.deleteLibraryAssets(
                            ids: removableIDs,
                            referencedByPacks: themeManager.allReferencedAssetFilenames
                        )) ?? 0
                        themeManager.bumpAssetLibraryRevision()
                        storageBytes = themeManager.assetStore.totalStorageBytes()
                        statusMessage = "已从素材库移除「\(bucket.group.title)」中的 \(removed) 项素材"
                    } label: {
                        Label("移除本组全部素材（\(removableIDs.count) 项）", systemImage: "trash")
                    }
                }
            }

            if expanded {
                Divider()
                    .overlay(palette.cardBorder)
                    .padding(.horizontal, 12)

                content()
                    .padding(12)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(AppMotion.snappy, value: expanded)
        .animation(AppMotion.snappy, value: isMultiSelectMode)
        .studyCard(palette, cornerRadius: 16)
    }

}
