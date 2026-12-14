import PhotosUI
import SwiftUI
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
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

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

    @State private var launchStore = LaunchAnimationStore.shared
    @State private var loaderStore = LoadingAnimationStore.shared
    @State private var selectedFilter: FilterTab = .all
    @State private var searchQuery: String = ""
    @State private var sortOrder: SortOrder = .grouped
    @State private var isMultiSelectMode: Bool = false
    @State private var selectedAssetIDs: Set<UUID> = []
    @State private var photoPickerItems: [PhotosPickerItem] = []
    @State private var activePhotoImportKind: ThemeAssetKind = .wallpaper
    @State private var showPhotoPicker = false
    @State private var showSVGImportSheet = false
    @State private var showCSSImportSheet = false
    @State private var previewLaunchItem: LaunchAnimationItem?
    @State private var launchExportURL: URL?
    @State private var renamingAsset: ThemeLibraryAsset?
    @State private var renameDraft = ""
    @State private var statusMessage: String?
    @State private var storageBytes: Int64 = 0
    @State private var assetFileSizes: [UUID: Int64] = [:]
    @State private var groupExpansionOverrides: [String: Bool] = [:]

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var activeThemeName: String {
        themeManager.effectivePack(for: colorScheme).name
    }

    private var allAssets: [ThemeLibraryAsset] {
        _ = themeManager.assetLibraryRevision
        let base = themeManager.assetStore.libraryAssets(kind: nil, includeBuiltInSVG: true)
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return base }
        return base.filter {
            $0.name.localizedCaseInsensitiveContains(q)
                || ($0.groupName?.localizedCaseInsensitiveContains(q) == true)
        }
    }

    private var filteredVisibleAssets: [ThemeLibraryAsset] {
        if let kind = selectedFilter.assetKind {
            return allAssets.filter { $0.kind == kind }
        }
        return selectedFilter == .launchAnimation ? [] : allAssets
    }

    private func byteSize(of asset: ThemeLibraryAsset) -> Int64 {
        if let cached = assetFileSizes[asset.id] { return cached }
        if let svg = asset.svgContent { return Int64(svg.utf8.count) }
        if let css = asset.cssContent { return Int64(css.utf8.count) }
        return 0
    }

    private func toggleAssetSelection(_ asset: ThemeLibraryAsset) {
        guard !asset.isBuiltIn else { return }
        if selectedAssetIDs.contains(asset.id) {
            selectedAssetIDs.remove(asset.id)
        } else {
            selectedAssetIDs.insert(asset.id)
        }
    }

    private var wallpapers: [ThemeLibraryAsset] {
        allAssets.filter { $0.kind == .wallpaper }
    }

    private var textures: [ThemeLibraryAsset] {
        allAssets.filter { $0.kind == .texture }
    }

    private var icons: [ThemeLibraryAsset] {
        allAssets.filter { $0.kind == .icon }
    }

    private var svgs: [ThemeLibraryAsset] {
        allAssets.filter { $0.kind == .svg }
    }

    private var cssAssets: [ThemeLibraryAsset] {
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
                batchActionBar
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
                        if !isMultiSelectMode { selectedAssetIDs.removeAll() }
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
    }

    // MARK: - Group Expansion & Bucketing Helpers

    private func isGroupExpanded(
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

    private func toggleGroupExpansion(
        sectionKey: String,
        group: ThemeAssetOriginGroup,
        currentlyExpanded: Bool
    ) {
        let key = "\(sectionKey)|\(group.id)"
        withAnimation(AppMotion.snappy) {
            groupExpansionOverrides[key] = !currentlyExpanded
        }
    }

    private func assetBuckets(for items: [ThemeLibraryAsset]) -> [ThemeAssetGroupBucket<ThemeLibraryAsset>] {
        ThemeLibraryAsset.grouped(
            items,
            customPacks: themeManager.customPacks,
            activePackName: activeThemeName
        )
    }

    private func groupedCustomItems<Item: Identifiable>(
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
        let sorted = order.sorted { lhs, rhs in
            func tier(_ g: ThemeAssetOriginGroup) -> Int {
                switch g {
                case .standalone: return 0
                case .theme(let n): return (n == activeThemeName) ? 1 : 2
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

    private func shortDisplayName(_ rawName: String, in group: ThemeAssetOriginGroup) -> String {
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
    private func assetMiniThumb(_ asset: ThemeLibraryAsset) -> some View {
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

    private func collapsibleAssetGroupCard<Content: View>(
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

        return VStack(alignment: .leading, spacing: 0) {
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

                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkMuted)
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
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
            }
        }
        .studyCard(palette, cornerRadius: 16)
    }

    // MARK: - Sections

    private var wallpaperSection: some View {
        let buckets = assetBuckets(for: wallpapers)
        let refCounts = themeManager.referenceCountByFilename
        return VStack(alignment: .leading, spacing: 10) {
            sectionTitle("壁纸", count: wallpapers.count, actionTitle: "+ 选图") {
                presentPhotoPicker(for: .wallpaper)
            }

            if buckets.isEmpty {
                emptyPlaceholder(
                    icon: "photo.on.rectangle.angled",
                    text: "暂无入库壁纸，点击右上角导入后可在任意主题一键调用"
                )
            } else {
                ForEach(Array(buckets.enumerated()), id: \.element.id) { idx, bucket in
                    collapsibleAssetGroupCard(sectionKey: "wallpaper", bucket: bucket, bucketIndex: idx) {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                            ForEach(bucket.items) { asset in
                                wallpaperCard(asset, in: bucket.group, refCounts: refCounts)
                            }
                        }
                    }
                }
            }
        }
    }

    private var textureSection: some View {
        let buckets = assetBuckets(for: textures)
        let refCounts = themeManager.referenceCountByFilename
        return VStack(alignment: .leading, spacing: 10) {
            sectionTitle("卡片与纸张底纹", count: textures.count, actionTitle: "+ 选图") {
                presentPhotoPicker(for: .texture)
            }

            if buckets.isEmpty {
                emptyPlaceholder(
                    icon: "square.grid.3x3.fill",
                    text: "暂无入库底纹，导入后可用于栏目卡片底纹，也可与壁纸互选复用"
                )
            } else {
                ForEach(Array(buckets.enumerated()), id: \.element.id) { idx, bucket in
                    collapsibleAssetGroupCard(sectionKey: "texture", bucket: bucket, bucketIndex: idx) {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                            ForEach(bucket.items) { asset in
                                wallpaperCard(asset, in: bucket.group, refCounts: refCounts)
                            }
                        }
                    }
                }
            }
        }
    }

    private func wallpaperCard(_ asset: ThemeLibraryAsset, in group: ThemeAssetOriginGroup, refCounts: [String: Int]) -> some View {
        let refs = asset.filename.flatMap { refCounts[$0] } ?? 0
        let isSelected = selectedAssetIDs.contains(asset.id)
        return VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                if let filename = asset.filename, !filename.isEmpty {
                    ThemeAssetThumbnailView(
                        filename: filename,
                        assetStore: themeManager.assetStore,
                        maxPixelSize: 320,
                        contentMode: .fill,
                        placeholderColor: palette.cardElevated
                    )
                } else {
                    ZStack {
                        palette.cardElevated
                        Image(systemName: "photo")
                            .foregroundStyle(palette.inkMuted)
                    }
                }
                if isMultiSelectMode && !asset.isBuiltIn {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(isSelected ? palette.accent : .white.opacity(0.9))
                        .shadow(radius: 2)
                        .padding(6)
                }
            }
            .frame(height: 102)
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.10 : 0.45), lineWidth: 0.5)
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(asset.displayLabel(in: group))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(refs > 0 ? "\(refs) 个主题引用" : "待调用")
                    .font(.caption2)
                    .foregroundStyle(refs > 0 ? palette.accent : palette.inkMuted)
            }
            .padding(.horizontal, 4)
        }
        .padding(7)
        .background(palette.cardElevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(isSelected ? palette.accent : palette.cardBorder, lineWidth: isSelected ? 2 : 0.6)
        )
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onTapGesture {
            if isMultiSelectMode { toggleAssetSelection(asset) }
        }
        .contextMenu {
            assetContextMenu(for: asset, in: group)
        }
    }

    private var iconSection: some View {
        let buckets = assetBuckets(for: icons)
        let refCounts = themeManager.referenceCountByFilename
        return VStack(alignment: .leading, spacing: 10) {
            sectionTitle("自定义图标", count: icons.count, actionTitle: "+ 选图") {
                presentPhotoPicker(for: .icon)
            }

            if buckets.isEmpty {
                emptyPlaceholder(
                    icon: "app.grid",
                    text: "导入透明 PNG 图标后，编辑全局图标槽位时可直接复用"
                )
            } else {
                ForEach(Array(buckets.enumerated()), id: \.element.id) { idx, bucket in
                    collapsibleAssetGroupCard(sectionKey: "icon", bucket: bucket, bucketIndex: idx) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 70), spacing: 9)], spacing: 9) {
                            ForEach(bucket.items) { asset in
                                let refs = asset.filename.flatMap { refCounts[$0] } ?? 0
                                VStack(spacing: 5) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(palette.cardElevated)
                                        if let filename = asset.filename, !filename.isEmpty {
                                            ThemeAssetThumbnailView(
                                                filename: filename,
                                                assetStore: themeManager.assetStore,
                                                maxPixelSize: 144,
                                                contentMode: .fit,
                                                placeholderColor: .clear
                                            )
                                            .frame(width: 32, height: 32)
                                        }
                                    }
                                    .frame(width: 54, height: 54)

                                    Text(asset.displayLabel(in: bucket.group))
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(palette.inkPrimary)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.82)

                                    if refs > 0 {
                                        Text("\(refs) 引用")
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .foregroundStyle(palette.accent)
                                    }
                                }
                                .padding(.vertical, 7)
                                .padding(.horizontal, 5)
                                .frame(maxWidth: .infinity)
                                .background(palette.cardElevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                                        .strokeBorder(palette.cardBorder, lineWidth: 0.6)
                                )
                                .contextMenu {
                                    assetContextMenu(for: asset, in: bucket.group)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private var svgSection: some View {
        let buckets = assetBuckets(for: svgs)
        return VStack(alignment: .leading, spacing: 10) {
            sectionTitle("SVG 气泡与章头装饰", count: svgs.count, actionTitle: "+ 导入 SVG") {
                showSVGImportSheet = true
            }

            ForEach(Array(buckets.enumerated()), id: \.element.id) { idx, bucket in
                collapsibleAssetGroupCard(sectionKey: "svg", bucket: bucket, bucketIndex: idx) {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(bucket.items) { asset in
                            VStack(alignment: .leading, spacing: 7) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .fill(palette.cardElevated)
                                    if let svg = asset.svgContent {
                                        ThemeLibrarySVGPreview(svgXML: svg, palette: palette, size: CGSize(width: 108, height: 48))
                                    }
                                }
                                .frame(height: 68)

                                HStack(spacing: 4) {
                                    Text(asset.displayLabel(in: bucket.group))
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(palette.inkPrimary)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.85)
                                    Spacer(minLength: 2)
                                    Text(asset.isBuiltIn ? "内置" : "自导")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(asset.isBuiltIn ? palette.inkMuted : palette.accent)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(
                                            (asset.isBuiltIn ? palette.cardElevated : palette.accent.opacity(0.12)),
                                            in: Capsule()
                                        )
                                }
                            }
                            .padding(9)
                            .background(palette.cardElevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(palette.cardBorder, lineWidth: 0.6)
                            )
                            .contextMenu {
                                if let svg = asset.svgContent {
                                    Button {
                                        UIPasteboard.general.string = svg
                                        statusMessage = "已复制「\(asset.name)」SVG 代码"
                                    } label: {
                                        Label("复制 SVG 代码", systemImage: "doc.on.doc")
                                    }
                                }
                                if !asset.isBuiltIn {
                                    assetContextMenu(for: asset, in: bucket.group)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private var cssSection: some View {
        let buckets = assetBuckets(for: cssAssets)
        return VStack(alignment: .leading, spacing: 10) {
            sectionTitle("CSS 样式片段", count: cssAssets.count, actionTitle: "+ 导入 CSS") {
                showCSSImportSheet = true
            }

            if buckets.isEmpty {
                emptyPlaceholder(
                    icon: "chevron.left.forwardslash.chevron.right",
                    text: "暂无入库 CSS，支持导入 .css 文件或粘贴代码，可在章节标题、段评气泡与神评卡片中复用"
                )
            } else {
                ForEach(Array(buckets.enumerated()), id: \.element.id) { idx, bucket in
                    collapsibleAssetGroupCard(sectionKey: "css", bucket: bucket, bucketIndex: idx) {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                            ForEach(bucket.items) { asset in
                                VStack(alignment: .leading, spacing: 7) {
                                    ZStack(alignment: .topLeading) {
                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                            .fill(palette.cardElevated)
                                        Text((asset.cssContent ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(palette.inkSecondary)
                                            .lineLimit(3)
                                            .multilineTextAlignment(.leading)
                                            .padding(8)
                                    }
                                    .frame(height: 68)

                                    HStack(spacing: 4) {
                                        Text(asset.displayLabel(in: bucket.group))
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(palette.inkPrimary)
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.85)
                                        Spacer(minLength: 2)
                                        Text(asset.cssScopeLabel)
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .foregroundStyle(palette.accent)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(palette.accent.opacity(0.12), in: Capsule())
                                    }
                                }
                                .padding(9)
                                .background(palette.cardElevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(palette.cardBorder, lineWidth: 0.6)
                                )
                                .contextMenu {
                                    if let css = asset.cssContent {
                                        Button {
                                            UIPasteboard.general.string = css
                                            statusMessage = "已复制「\(asset.name)」CSS 代码"
                                        } label: {
                                            Label("复制 CSS 代码", systemImage: "doc.on.doc")
                                        }
                                    }
                                    assetContextMenu(for: asset, in: bucket.group)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private var sizeSortedAssetsSection: some View {
        let sorted = filteredVisibleAssets
            .map { (asset: $0, bytes: byteSize(of: $0)) }
            .sorted { $0.bytes > $1.bytes }

        return VStack(alignment: .leading, spacing: 10) {
            Text("按占用体积从大到小（共 \(sorted.count) 项）")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)
                .padding(.horizontal, 2)

            if sorted.isEmpty {
                emptyPlaceholder(icon: "magnifyingglass", text: "未找到符合条件的素材")
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(sorted, id: \.asset.id) { entry in
                        let asset = entry.asset
                        let isSelected = selectedAssetIDs.contains(asset.id)
                        HStack(spacing: 10) {
                            if isMultiSelectMode && !asset.isBuiltIn {
                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 18))
                                    .foregroundStyle(isSelected ? palette.accent : palette.inkMuted)
                            }
                            assetMiniThumb(asset)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(asset.name)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.inkPrimary)
                                    .lineLimit(1)
                                HStack(spacing: 6) {
                                    Text(asset.kind.displayName)
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(palette.accent)
                                    if let g = asset.groupName, !g.isEmpty, g != ThemeLibraryAsset.standaloneExplicitMarker {
                                        Text(g)
                                            .font(.system(size: 10))
                                            .foregroundStyle(palette.inkMuted)
                                            .lineLimit(1)
                                    }
                                }
                            }
                            Spacer(minLength: 4)
                            Text(ByteCountFormatter.string(fromByteCount: entry.bytes, countStyle: .file))
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .foregroundStyle(entry.bytes > 500_000 ? .orange : palette.inkSecondary)
                        }
                        .padding(10)
                        .studyCard(palette, cornerRadius: 14)
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(isSelected ? palette.accent : .clear, lineWidth: 1.6)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .onTapGesture {
                            if isMultiSelectMode { toggleAssetSelection(asset) }
                        }
                        .contextMenu {
                            assetContextMenu(for: asset, in: .standalone)
                        }
                    }
                }
            }
        }
    }

    private var batchActionBar: some View {
        let selectableIDs = Set(filteredVisibleAssets.filter { !$0.isBuiltIn }.map(\.id))
        let allSelected = !selectableIDs.isEmpty && selectableIDs.isSubset(of: selectedAssetIDs)

        return HStack(spacing: 10) {
            Button(allSelected ? "取消全选" : "全选") {
                if allSelected {
                    selectedAssetIDs.subtract(selectableIDs)
                } else {
                    selectedAssetIDs.formUnion(selectableIDs)
                }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(palette.accent)
            .buttonStyle(.plain)

            Text("已选 \(selectedAssetIDs.count)")
                .font(.caption.monospacedDigit().weight(.medium))
                .foregroundStyle(palette.inkSecondary)

            Spacer(minLength: 4)

            Menu {
                Button {
                    batchMoveSelected(groupName: ThemeLibraryAsset.standaloneExplicitMarker, sourcePackID: nil, label: "单独导入")
                } label: {
                    Label("归入「单独导入」", systemImage: "tray.and.arrow.down.fill")
                }
                ForEach(themeManager.customPacks) { pack in
                    Button {
                        batchMoveSelected(groupName: pack.name, sourcePackID: pack.id, label: pack.name)
                    } label: {
                        Label("归入「\(pack.name)」", systemImage: "paintpalette")
                    }
                }
            } label: {
                Label("移动分组", systemImage: "folder")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .padding(.horizontal, 11)
                    .frame(minHeight: 34)
                    .background(palette.cardElevated, in: Capsule())
            }
            .disabled(selectedAssetIDs.isEmpty)

            Button {
                let removed = (try? themeManager.assetStore.deleteLibraryAssets(
                    ids: selectedAssetIDs,
                    referencedByPacks: themeManager.allReferencedAssetFilenames
                )) ?? 0
                selectedAssetIDs.removeAll()
                isMultiSelectMode = false
                themeManager.bumpAssetLibraryRevision()
                storageBytes = themeManager.assetStore.totalStorageBytes()
                statusMessage = "已批量移除 \(removed) 项素材"
            } label: {
                Label("删除", systemImage: "trash")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 34)
                    .background(selectedAssetIDs.isEmpty ? Color.gray.opacity(0.4) : palette.destructiveInk, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(selectedAssetIDs.isEmpty)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .liquidGlassSurface(palette, in: Capsule(), interactive: true)
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
    }

    private func batchMoveSelected(groupName: String, sourcePackID: String?, label: String) {
        let ids = selectedAssetIDs
        guard !ids.isEmpty else { return }
        let moved = (try? themeManager.assetStore.setLibraryAssetGroup(
            ids: ids,
            groupName: groupName,
            sourcePackID: sourcePackID
        )) ?? 0
        selectedAssetIDs.removeAll()
        isMultiSelectMode = false
        themeManager.bumpAssetLibraryRevision()
        statusMessage = "已将 \(moved) 项素材移入「\(label)」"
    }

    private var storageSummaryBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("共 \(allAssets.count) 项素材 · 占用 \(ByteCountFormatter.string(fromByteCount: storageBytes, countStyle: .file))")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(palette.inkPrimary)
                Text("已入库素材受保护，删除主题不会误删素材库文件")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            }
            Spacer(minLength: 8)
            Button("清理未引用") {
                let removed = themeManager.pruneUnreferencedAssets()
                storageBytes = themeManager.assetStore.totalStorageBytes()
                statusMessage = removed > 0 ? "已清理 \(removed) 个未入库且未引用的冗余文件" : "当前无冗余孤儿文件"
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(palette.accent)
            .padding(.horizontal, 12)
            .frame(minHeight: 34)
            .liquidGlassSurface(palette, in: Capsule(), interactive: true)
            .buttonStyle(.plain)
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18)
    }

    @ViewBuilder
    private func assetContextMenu(for asset: ThemeLibraryAsset, in group: ThemeAssetOriginGroup) -> some View {
        if !asset.isBuiltIn {
            Button {
                renameDraft = asset.name
                renamingAsset = asset
            } label: {
                Label("重命名", systemImage: "pencil")
            }

            Menu {
                if group != .standalone {
                    Button {
                        try? themeManager.assetStore.setLibraryAssetGroup(
                            id: asset.id,
                            groupName: ThemeLibraryAsset.standaloneExplicitMarker,
                            sourcePackID: nil
                        )
                        themeManager.bumpAssetLibraryRevision()
                        statusMessage = "已将「\(asset.displayLabel(in: group))」归入单独导入"
                    } label: {
                        Label("归入「单独导入」", systemImage: "tray.and.arrow.down.fill")
                    }
                }
                ForEach(themeManager.customPacks) { pack in
                    if group != .theme(pack.name) {
                        Button {
                            try? themeManager.assetStore.setLibraryAssetGroup(
                                id: asset.id,
                                groupName: pack.name,
                                sourcePackID: pack.id
                            )
                            themeManager.bumpAssetLibraryRevision()
                            statusMessage = "已将素材归入主题「\(pack.name)」"
                        } label: {
                            Label("归入「\(pack.name)」", systemImage: "paintpalette")
                        }
                    }
                }
            } label: {
                Label("移动所属分类", systemImage: "folder")
            }

            Button(role: .destructive) {
                try? themeManager.assetStore.deleteLibraryAsset(
                    id: asset.id,
                    referencedByPacks: themeManager.allReferencedAssetFilenames
                )
                themeManager.bumpAssetLibraryRevision()
                storageBytes = themeManager.assetStore.totalStorageBytes()
                statusMessage = "已从素材库移除「\(asset.name)」"
            } label: {
                Label("从素材库删除", systemImage: "trash")
            }
        }
    }

    private func sectionTitle(_ title: String, count: Int, actionTitle: String, action: @escaping () -> Void) -> some View {
        HStack {
            Text("\(title) (\(count))")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)
            Spacer()
            Button(actionTitle, action: action)
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.accent)
                .buttonStyle(.plain)
        }
        .padding(.horizontal, 2)
    }

    private func emptyPlaceholder(icon: String, text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.subheadline)
                .foregroundStyle(palette.inkMuted)
            Text(text)
                .font(.caption)
                .foregroundStyle(palette.inkMuted)
            Spacer()
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 14)
    }

    private static var launchImportTypes: [UTType] {
        var types: [UTType] = [.movie, .mpeg4Movie, .quickTimeMovie, .gif, .png, .webP, .html, .svg, .json, .data]
        if let custom = UTType(filenameExtension: "guanyesplash") {
            types.insert(custom, at: 0)
        }
        return types
    }

    private func handleLaunchAnimationImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let err):
            statusMessage = "导入启动动画失败：\(err.localizedDescription)"
        case .success(let urls):
            guard let url = urls.first else { return }
            do {
                let item = try launchStore.importFile(from: url)
                statusMessage = "已导入启动动画「\(item.name)」至素材库"
            } catch {
                statusMessage = error.localizedDescription
            }
        }
    }

    private func collapsibleAnimationGroupCard<Item: Identifiable, Content: View>(
        sectionKey: String,
        bucket: ThemeAssetGroupBucket<Item>,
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

        return VStack(alignment: .leading, spacing: 0) {
            Button {
                toggleGroupExpansion(sectionKey: sectionKey, group: bucket.group, currentlyExpanded: expanded)
            } label: {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(palette.accent.opacity(0.12))
                        Image(systemName: bucket.group.systemImage)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(palette.accent)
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

                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkMuted)
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                Divider()
                    .overlay(palette.cardBorder)
                    .padding(.horizontal, 12)

                content()
                    .padding(12)
            }
        }
        .studyCard(palette, cornerRadius: 16)
    }

    private var launchAnimationSection: some View {
        let buckets = groupedCustomItems(
            launchStore.customItems,
            nameOf: \.name,
            idOf: \.id,
            themeBindings: launchStore.themeBindings
        )
        return VStack(alignment: .leading, spacing: 10) {
            sectionTitle("自定义启动动画", count: launchStore.customItems.count, actionTitle: "+ 导入") {
                presentLaunchFilePicker()
            }

            if buckets.isEmpty {
                emptyPlaceholder(
                    icon: "sparkles.tv",
                    text: "暂无第三方启动动画，支持导入 MP4/MOV、GIF/APNG、HTML/SVG 与 .guanyesplash"
                )
            } else {
                ForEach(Array(buckets.enumerated()), id: \.element.id) { idx, bucket in
                    collapsibleAnimationGroupCard(sectionKey: "launch", bucket: bucket, bucketIndex: idx) {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                            ForEach(bucket.items) { item in
                                launchAnimationCard(item, in: bucket.group)
                            }
                        }
                    }
                }
            }
        }
    }

    private func launchAnimationCard(_ item: LaunchAnimationItem, in group: ThemeAssetOriginGroup) -> some View {
        let isActive = (launchStore.activeAnimationID == item.id)
        return VStack(alignment: .leading, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(isActive ? palette.accent.opacity(0.16) : palette.cardElevated)
                VStack(spacing: 4) {
                    Image(systemName: item.kind.systemImage)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(isActive ? palette.accent : palette.inkPrimary)
                    Text(item.kind.badgeTitle)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(palette.inkSecondary)
                }
            }
            .frame(height: 82)
            .onTapGesture {
                previewLaunchItem = item
            }

            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(shortDisplayName(item.name, in: group))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Text(isActive ? "当前默认" : "长按管理 / 点图预览")
                        .font(.caption2)
                        .foregroundStyle(isActive ? palette.accent : palette.inkMuted)
                        .lineLimit(1)
                }
                Spacer(minLength: 2)
                Button {
                    launchStore.activeAnimationID = item.id
                    launchStore.isEnabled = true
                    statusMessage = "已将「\(item.name)」设为全局启动动画"
                } label: {
                    Text(isActive ? "已用" : "启用")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(isActive ? palette.primaryButtonFg : palette.accent)
                        .padding(.horizontal, 8)
                        .frame(minHeight: 26)
                        .background(isActive ? palette.accent : palette.accent.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 2)
        }
        .padding(8)
        .background(palette.cardElevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(palette.cardBorder, lineWidth: 0.6)
        )
        .contextMenu {
            Button {
                previewLaunchItem = item
            } label: {
                Label("全屏预览", systemImage: "play.fill")
            }
            Button {
                if let url = try? launchStore.exportPackageFile(for: item) {
                    launchExportURL = url
                }
            } label: {
                Label("导出 .guanyesplash", systemImage: "square.and.arrow.up")
            }
            Button(role: .destructive) {
                launchStore.deleteCustomItem(id: item.id)
                statusMessage = "已删除启动动画「\(item.name)」"
            } label: {
                Label("删除", systemImage: "trash")
            }
        }
    }

    private func handleLoadingAnimationImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let err):
            statusMessage = "导入加载动画失败：\(err.localizedDescription)"
        case .success(let urls):
            guard let url = urls.first else { return }
            do {
                let item = try loaderStore.importFile(from: url)
                statusMessage = "已导入加载动画「\(item.name)」至素材库"
            } catch {
                statusMessage = error.localizedDescription
            }
        }
    }

    private var loadingAnimationSection: some View {
        let buckets = groupedCustomItems(
            loaderStore.customItems,
            nameOf: \.name,
            idOf: \.id,
            themeBindings: loaderStore.themeBindings
        )
        return VStack(alignment: .leading, spacing: 10) {
            sectionTitle("自定义加载动画", count: loaderStore.customItems.count, actionTitle: "+ 导入") {
                presentLoaderFilePicker()
            }

            if buckets.isEmpty {
                emptyPlaceholder(
                    icon: "rays",
                    text: "暂无第三方加载动画，支持导入 GIF/APNG、透明 PNG 贴纸、HTML/SVG 与 .guanyeloader"
                )
            } else {
                ForEach(Array(buckets.enumerated()), id: \.element.id) { idx, bucket in
                    collapsibleAnimationGroupCard(sectionKey: "loader", bucket: bucket, bucketIndex: idx) {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                            ForEach(bucket.items) { item in
                                loadingAnimationCard(item, in: bucket.group)
                            }
                        }
                    }
                }
            }
        }
    }

    private func loadingAnimationCard(_ item: LoadingAnimationItem, in group: ThemeAssetOriginGroup) -> some View {
        let isActive = (loaderStore.activeAnimationID == item.id)
        return VStack(alignment: .leading, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(isActive ? palette.accent.opacity(0.14) : palette.cardElevated)
                AppLoadingIndicator(compact: false, explicitItem: item)
            }
            .frame(height: 82)

            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(shortDisplayName(item.name, in: group))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Text(isActive ? "当前默认" : item.kind.badgeTitle)
                        .font(.caption2)
                        .foregroundStyle(isActive ? palette.accent : palette.inkMuted)
                        .lineLimit(1)
                }
                Spacer(minLength: 2)
                Button {
                    loaderStore.activeAnimationID = item.id
                    statusMessage = "已将「\(item.name)」设为全局加载动画"
                } label: {
                    Text(isActive ? "已用" : "启用")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(isActive ? palette.primaryButtonFg : palette.accent)
                        .padding(.horizontal, 8)
                        .frame(minHeight: 26)
                        .background(isActive ? palette.accent : palette.accent.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 2)
        }
        .padding(8)
        .background(palette.cardElevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(palette.cardBorder, lineWidth: 0.6)
        )
        .contextMenu {
            Button {
                if let url = try? loaderStore.exportPackageFile(for: item) {
                    launchExportURL = url
                }
            } label: {
                Label("导出 .guanyeloader", systemImage: "square.and.arrow.up")
            }
            Button(role: .destructive) {
                loaderStore.deleteCustomItem(id: item.id)
                statusMessage = "已删除加载动画「\(item.name)」"
            } label: {
                Label("删除", systemImage: "trash")
            }
        }
    }

    private func presentStylesPackageImporter() {
        SystemFilePicker.present(contentTypes: ExternalStylesImporter.supportedStyleTypes, allowsMultipleSelection: false) { urls in
            guard let url = urls.first else { return }
            do {
                let saved = try ExternalStylesImporter.importIntoLibrary(from: url, assetStore: themeManager.assetStore)
                themeManager.bumpAssetLibraryRevision()
                storageBytes = themeManager.assetStore.totalStorageBytes()
                statusMessage = "已从「\(url.lastPathComponent)」导入 \(saved.count) 组样式至素材库"
            } catch {
                statusMessage = error.localizedDescription
            }
        }
    }

    private func collectFromCustomThemes() {
        var totalAdded = 0
        for pack in themeManager.customPacks {
            totalAdded += themeManager.collectAssetsIntoLibrary(from: pack)
        }
        storageBytes = themeManager.assetStore.totalStorageBytes()
        statusMessage = totalAdded > 0
            ? "已从现有自定义主题收录 \(totalAdded) 项壁纸、图标、SVG 与 CSS"
            : "现有自定义主题中的资源均已在素材库中"
    }

    private func importPhotoItems(_ items: [PhotosPickerItem], kind: ThemeAssetKind) async {
        var success = 0
        for (idx, item) in items.enumerated() {
            if let data = try? await item.loadTransferable(type: Data.self) {
                let suffix = items.count > 1 ? " #\(idx + 1)" : ""
                switch kind {
                case .wallpaper:
                    if (try? themeManager.assetStore.importLibraryWallpaper(from: data, name: "相册壁纸\(suffix)")) != nil {
                        success += 1
                    }
                case .texture:
                    if (try? themeManager.assetStore.importLibraryTexture(from: data, name: "相册底纹\(suffix)")) != nil {
                        success += 1
                    }
                default:
                    if (try? themeManager.assetStore.importLibraryIcon(from: data, name: "相册图标\(suffix)")) != nil {
                        success += 1
                    }
                }
            }
        }
        photoPickerItems = []
        if success > 0 {
            themeManager.bumpAssetLibraryRevision()
            storageBytes = themeManager.assetStore.totalStorageBytes()
            statusMessage = "已导入 \(success) 项\(kind.displayName)到主题素材库"
        }
    }

    private func presentPhotoPicker(for kind: ThemeAssetKind) {
        activePhotoImportKind = kind
        photoPickerItems = []
        showPhotoPicker = true
    }

    private func presentLaunchFilePicker() {
        SystemFilePicker.present(contentTypes: Self.launchImportTypes, allowsMultipleSelection: false) { urls in
            guard let first = urls.first else { return }
            handleLaunchAnimationImport(.success([first]))
        }
    }

    private func presentLoaderFilePicker() {
        SystemFilePicker.present(
            contentTypes: LaunchAnimationSettingsView.supportedLoaderImportTypes,
            allowsMultipleSelection: false
        ) { urls in
            guard let first = urls.first else { return }
            handleLoadingAnimationImport(.success([first]))
        }
    }
}

// MARK: - Header Controls (split out to keep ThemeAssetLibraryView.Body small)

struct ThemeAssetStatusBanner: View {
    let message: String
    let palette: AppSkinPalette
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.accent)
            Text(message)
                .font(.caption.weight(.medium))
                .foregroundStyle(palette.inkPrimary)
            Spacer()
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .studyCard(palette, cornerRadius: 14)
    }
}

struct ThemeAssetFilterBar: View {
    let palette: AppSkinPalette
    @Binding var selectedFilter: ThemeAssetLibraryView.FilterTab

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(ThemeAssetLibraryView.FilterTab.allCases) { tab in
                    let selected = (selectedFilter == tab)
                    Button {
                        withAnimation(AppMotion.snappy) {
                            selectedFilter = tab
                        }
                    } label: {
                        Text(tab.rawValue)
                            .font(.caption.weight(selected ? .semibold : .medium))
                            .foregroundStyle(selected ? palette.accent : palette.inkSecondary)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 36)
                            .contentShape(Capsule())
                            .background(selected ? palette.cardSurface : .clear, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
            .liquidGlassSurface(palette, in: Capsule(), interactive: true)
        }
    }
}

struct ThemeAssetSearchBar: View {
    let palette: AppSkinPalette
    @Binding var searchQuery: String
    @Binding var sortOrder: ThemeAssetLibraryView.SortOrder

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(palette.inkMuted)
                TextField("搜索素材名称或所属主题…", text: $searchQuery)
                    .font(.caption)
                    .foregroundStyle(palette.inkPrimary)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(palette.inkMuted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 36)
            .studyCard(palette, cornerRadius: 12)

            Button {
                withAnimation(AppMotion.snappy) {
                    sortOrder = (sortOrder == .grouped) ? .sizeDesc : .grouped
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: sortOrder == .sizeDesc ? "arrow.down.wide.short" : "folder")
                        .font(.system(size: 11, weight: .semibold))
                    Text(sortOrder == .sizeDesc ? "按体积" : "按分组")
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(sortOrder == .sizeDesc ? palette.accent : palette.inkSecondary)
                .padding(.horizontal, 10)
                .frame(minHeight: 36)
                .liquidGlassSurface(palette, in: Capsule(), interactive: true)
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: - Import Menu (split out to keep ThemeAssetLibraryView.Body small)

struct ThemeAssetImportMenu: View {
    let accent: Color
    let onImportWallpaper: () -> Void
    let onImportTexture: () -> Void
    let onImportIcon: () -> Void
    let onImportSVG: () -> Void
    let onImportCSS: () -> Void
    let onImportStylesPackage: () -> Void
    let onImportLaunchAnimation: () -> Void
    let onImportLoaderAnimation: () -> Void
    let onCollectFromThemes: () -> Void

    var body: some View {
        Menu {
            Button(action: onImportWallpaper) {
                Label("导入壁纸（相册多选）", systemImage: "photo.on.rectangle.angled")
            }
            Button(action: onImportTexture) {
                Label("导入底纹（卡片 / 纸纹）", systemImage: "square.grid.3x3.fill")
            }
            Button(action: onImportIcon) {
                Label("导入图标（透明 PNG）", systemImage: "app.grid")
            }
            Button(action: onImportSVG) {
                Label("导入 SVG 装饰（文件 / 代码）", systemImage: "scribble.variable")
            }
            Button(action: onImportCSS) {
                Label("导入 CSS / .styles 样式", systemImage: "chevron.left.forwardslash.chevron.right")
            }
            Button(action: onImportStylesPackage) {
                Label("一键解析导入 .styles 样式包", systemImage: "doc.badge.gearshape")
            }
            Button(action: onImportLaunchAnimation) {
                Label("导入启动动画（视频 / GIF / .guanyesplash）", systemImage: "sparkles.tv")
            }
            Button(action: onImportLoaderAnimation) {
                Label("导入加载动画（GIF / 贴纸 / .guanyeloader）", systemImage: "rays")
            }
            Divider()
            Button(action: onCollectFromThemes) {
                Label("从现有主题一键收录", systemImage: "tray.and.arrow.down.fill")
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "plus")
                    .font(.system(size: 13, weight: .semibold))
                Text("导入素材")
                    .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(accent)
        }
        .accessibilityLabel("导入主题素材")
    }
}

// MARK: - Inline SVG Import Sheet (File or Paste)

struct ThemeLibrarySVGImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    let palette: AppSkinPalette
    let onSave: (String, String) -> String?

    @State private var name = ""
    @State private var svgText = ""
    @State private var errorMsg: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    TextField("素材名称（如：青花印章 / 气泡框）", text: $name)
                        .font(.subheadline)
                        .padding(12)
                        .studyCard(palette, cornerRadius: 12)

                    HStack(spacing: 10) {
                        Button {
                            SystemFilePicker.present(contentTypes: [.svg, .xml, .plainText], allowsMultipleSelection: false) { urls in
                                guard let url = urls.first else { return }
                                let scoped = url.startAccessingSecurityScopedResource()
                                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                                if let data = try? Data(contentsOf: url),
                                   let text = String(data: data, encoding: .utf8) {
                                    svgText = text
                                    if name.isEmpty {
                                        name = url.deletingPathExtension().lastPathComponent
                                    }
                                }
                            }
                        } label: {
                            Label("从文件导入 .svg", systemImage: "doc.badge.plus")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.accent)
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .background(palette.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        Button {
                            if let clip = UIPasteboard.general.string {
                                svgText = clip
                            }
                        } label: {
                            Label("粘贴剪贴板 SVG", systemImage: "doc.on.clipboard")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }

                    if let valid = ReaderSVGRenderer.extractSVGXML(from: svgText) {
                        VStack(spacing: 6) {
                            Text("实时矢量预览（支持 var(--accent) / currentColor）")
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                            ThemeLibrarySVGPreview(svgXML: valid, palette: palette, size: CGSize(width: 180, height: 64))
                                .padding(.vertical, 8)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(12)
                        .studyCard(palette, cornerRadius: 14)
                    }

                    TextEditor(text: $svgText)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(palette.inkPrimary)
                        .scrollContentBackground(.hidden)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                        .frame(minHeight: 160)
                        .padding(10)
                        .studyCard(palette, cornerRadius: 14)

                    if let errorMsg {
                        Text(errorMsg)
                            .font(.caption)
                            .foregroundStyle(palette.destructiveInk)
                    }
                }
                .padding(16)
            }
            .groupedStudyCanvas(palette)
            .navigationTitle("导入 SVG 装饰")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(palette.inkSecondary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("入库") {
                        let finalName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        if let err = onSave(finalName.isEmpty ? "自定义 SVG" : finalName, svgText) {
                            errorMsg = err
                        } else {
                            dismiss()
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .disabled(svgText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

// MARK: - Inline CSS Import Sheet (File or Paste)

struct ThemeLibraryCSSImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    let palette: AppSkinPalette
    var defaultScope: ReaderCSSScope? = nil
    let onSave: (String, String, ReaderCSSScope?) -> String?

    static var supportedCSSTypes: [UTType] {
        ExternalStylesImporter.supportedStyleTypes
    }

    @State private var name = ""
    @State private var cssText = ""
    @State private var selectedScope: ReaderCSSScope?
    @State private var errorMsg: String?

    init(
        palette: AppSkinPalette,
        defaultScope: ReaderCSSScope? = nil,
        onSave: @escaping (String, String, ReaderCSSScope?) -> String?
    ) {
        self.palette = palette
        self.defaultScope = defaultScope
        self.onSave = onSave
        _selectedScope = State(initialValue: defaultScope)
    }

    private static let scopeOptions: [(label: String, scope: ReaderCSSScope?)] = [
        ("通用", nil),
        ("章节标题", .chapterTitle),
        ("段评气泡", .commentBubble),
        ("神评卡片", .godComment)
    ]

    var body: some View {
        let trimmed = cssText.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed = trimmed.isEmpty ? nil : ReaderCSSStyleSheet.parse(trimmed, defaultScope: selectedScope ?? .chapterTitle)

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    TextField("素材名称（如：水墨章头 / 磨砂气泡）", text: $name)
                        .font(.subheadline)
                        .padding(12)
                        .studyCard(palette, cornerRadius: 12)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("适用位置")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkMuted)
                        HStack(spacing: 6) {
                            ForEach(Self.scopeOptions, id: \.label) { opt in
                                let selected = (selectedScope == opt.scope)
                                Button(opt.label) {
                                    selectedScope = opt.scope
                                }
                                .font(.caption.weight(selected ? .semibold : .medium))
                                .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                                .frame(maxWidth: .infinity, minHeight: 32)
                                .background(
                                    selected ? palette.accent : palette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    HStack(spacing: 10) {
                        Button {
                            SystemFilePicker.present(contentTypes: Self.supportedCSSTypes, allowsMultipleSelection: false) { urls in
                                guard let url = urls.first else { return }
                                let scoped = url.startAccessingSecurityScopedResource()
                                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                                do {
                                    let data = try Data(contentsOf: url)
                                    let baseName = url.deletingPathExtension().lastPathComponent
                                    let entries = try ExternalStylesImporter.parse(data: data, defaultName: baseName)
                                    if let first = entries.first {
                                        cssText = entries.count == 1 ? first.css : entries.map(\.css).joined(separator: "\n\n")
                                        if name.isEmpty { name = baseName }
                                        if selectedScope == nil, let inferred = first.scope {
                                            selectedScope = inferred
                                        }
                                        errorMsg = nil
                                    }
                                } catch {
                                    errorMsg = error.localizedDescription
                                }
                            }
                        } label: {
                            Label("导入 .css/.styles", systemImage: "doc.badge.plus")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.accent)
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .background(palette.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        Button {
                            if let clip = UIPasteboard.general.string {
                                cssText = clip
                                errorMsg = nil
                            }
                        } label: {
                            Label("粘贴剪贴板 CSS", systemImage: "doc.on.clipboard")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }

                    if let parsed {
                        let byteCount = trimmed.utf8.count
                        let hasEmbeddedImage = trimmed.lowercased().contains("data:image/")
                        HStack(spacing: 6) {
                            Image(systemName: parsed.diagnostics.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .font(.caption2)
                                .foregroundStyle(palette.accent)
                            if let firstDiag = parsed.diagnostics.first {
                                Text("已解析 \(parsed.rules.count) 组规则 · 第 \(firstDiag.line) 行：\(firstDiag.message)")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(palette.inkSecondary)
                                    .lineLimit(2)
                            } else if hasEmbeddedImage {
                                let kb = max(1, (byteCount + 512) / 1024)
                                Text("语法正常 · 已解析 \(parsed.rules.count) 组规则 · 含内嵌图片（约 \(kb) KB）")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(palette.inkMuted)
                                    .lineLimit(2)
                            } else {
                                Text("语法正常 · 已解析 \(parsed.rules.count) 组样式规则")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(palette.inkMuted)
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .studyCard(palette, cornerRadius: 12)
                    }

                    TextEditor(text: $cssText)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(palette.inkPrimary)
                        .scrollContentBackground(.hidden)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                        .frame(minHeight: 180)
                        .padding(10)
                        .studyCard(palette, cornerRadius: 14)

                    if let errorMsg {
                        Text(errorMsg)
                            .font(.caption)
                            .foregroundStyle(palette.destructiveInk)
                    }
                }
                .padding(16)
            }
            .groupedStudyCanvas(palette)
            .navigationTitle("导入 CSS 样式")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(palette.inkSecondary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("入库") {
                        let finalName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        if let err = onSave(finalName.isEmpty ? "自定义 CSS" : finalName, cssText, selectedScope) {
                            errorMsg = err
                        } else {
                            dismiss()
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .disabled(trimmed.isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

// MARK: - One-Tap Asset Picker Sheet (Called Directly Inside ThemeEditorView)

struct ThemeAssetLibraryPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let kind: ThemeAssetKind
    let palette: AppSkinPalette
    var selectedFilename: String? = nil
    var title: String = "从素材库调用"
    var preferredCSSScope: ReaderCSSScope? = nil
    let onSelect: (ThemeLibraryAsset) -> Void

    @State private var activeKind: ThemeAssetKind
    @State private var photoItem: PhotosPickerItem?
    @State private var showPhotoPicker = false
    @State private var showSVGImport = false
    @State private var showCSSImport = false
    @State private var importError: String?
    @State private var groupExpansionOverrides: [String: Bool] = [:]

    init(
        kind: ThemeAssetKind,
        palette: AppSkinPalette,
        selectedFilename: String? = nil,
        title: String = "从素材库调用",
        preferredCSSScope: ReaderCSSScope? = nil,
        onSelect: @escaping (ThemeLibraryAsset) -> Void
    ) {
        self.kind = kind
        self.palette = palette
        self.selectedFilename = selectedFilename
        self.title = title
        self.preferredCSSScope = preferredCSSScope
        self.onSelect = onSelect
        _activeKind = State(initialValue: kind)
    }

    private var supportsBackdropCrossPick: Bool {
        kind == .wallpaper || kind == .texture
    }

    private var assets: [ThemeLibraryAsset] {
        _ = themeManager.assetLibraryRevision
        return themeManager.assetStore.libraryAssets(kind: activeKind, includeBuiltInSVG: activeKind == .svg)
    }

    private var buckets: [ThemeAssetGroupBucket<ThemeLibraryAsset>] {
        ThemeLibraryAsset.grouped(
            assets,
            customPacks: themeManager.customPacks,
            activePackName: themeManager.effectivePack(for: colorScheme).name
        )
    }

    private func isPickerBucketExpanded(_ bucket: ThemeAssetGroupBucket<ThemeLibraryAsset>, index: Int) -> Bool {
        let key = "\(activeKind.rawValue)|\(bucket.group.id)"
        if let explicit = groupExpansionOverrides[key] {
            return explicit
        }
        if let selectedFilename, bucket.items.contains(where: { $0.filename == selectedFilename }) {
            return true
        }
        return index == 0 || bucket.items.count <= 6
    }

    @ViewBuilder
    private func pickerGrid(for bucket: ThemeAssetGroupBucket<ThemeLibraryAsset>) -> some View {
        if activeKind == .wallpaper || activeKind == .texture {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(bucket.items) { asset in
                    let isChosen = (selectedFilename != nil && asset.filename == selectedFilename)
                    Button {
                        onSelect(asset)
                        dismiss()
                    } label: {
                        VStack(spacing: 5) {
                            ZStack(alignment: .topTrailing) {
                                if let filename = asset.filename, !filename.isEmpty {
                                    ThemeAssetThumbnailView(
                                        filename: filename,
                                        assetStore: themeManager.assetStore,
                                        maxPixelSize: 240,
                                        contentMode: .fill,
                                        placeholderColor: palette.cardElevated
                                    )
                                } else {
                                    palette.cardElevated
                                }
                                if isChosen {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(palette.accent)
                                        .padding(5)
                                }
                            }
                            .frame(height: 84)
                            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .strokeBorder(isChosen ? palette.accent : palette.cardBorder, lineWidth: isChosen ? 2 : 0.7)
                            )
                            Text(asset.displayLabel(in: bucket.group))
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(palette.inkPrimary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.82)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        } else if activeKind == .icon {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 66), spacing: 9)], spacing: 9) {
                ForEach(bucket.items) { asset in
                    let isChosen = (selectedFilename != nil && asset.filename == selectedFilename)
                    Button {
                        onSelect(asset)
                        dismiss()
                    } label: {
                        VStack(spacing: 5) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(isChosen ? palette.accent.opacity(0.14) : palette.cardElevated)
                                if let filename = asset.filename, !filename.isEmpty {
                                    ThemeAssetThumbnailView(
                                        filename: filename,
                                        assetStore: themeManager.assetStore,
                                        maxPixelSize: 128,
                                        contentMode: .fit,
                                        placeholderColor: .clear
                                    )
                                    .frame(width: 30, height: 30)
                                }
                            }
                            .frame(width: 54, height: 54)
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(isChosen ? palette.accent : .clear, lineWidth: 1.5)
                            )
                            Text(asset.displayLabel(in: bucket.group))
                                .font(.caption2)
                                .foregroundStyle(palette.inkPrimary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.82)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        } else if activeKind == .css {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(bucket.items) { asset in
                    Button {
                        onSelect(asset)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            ZStack(alignment: .topLeading) {
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(palette.cardElevated)
                                Text((asset.cssContent ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(palette.inkSecondary)
                                    .lineLimit(3)
                                    .multilineTextAlignment(.leading)
                                    .padding(7)
                            }
                            .frame(height: 62)
                            HStack(spacing: 4) {
                                Text(asset.displayLabel(in: bucket.group))
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(palette.inkPrimary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                                Spacer(minLength: 2)
                                Text(asset.cssScopeLabel)
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(palette.accent)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(palette.accent.opacity(0.12), in: Capsule())
                            }
                        }
                        .padding(8)
                        .background(palette.cardElevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .strokeBorder(palette.cardBorder, lineWidth: 0.6)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        } else {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(bucket.items) { asset in
                    Button {
                        onSelect(asset)
                        dismiss()
                    } label: {
                        VStack(spacing: 6) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(palette.cardElevated)
                                if let svg = asset.svgContent {
                                    ThemeLibrarySVGPreview(svgXML: svg, palette: palette, size: CGSize(width: 108, height: 46))
                                }
                            }
                            .frame(height: 62)
                            Text(asset.displayLabel(in: bucket.group))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(palette.inkPrimary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .padding(8)
                        .background(palette.cardElevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .strokeBorder(palette.cardBorder, lineWidth: 0.6)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if supportsBackdropCrossPick {
                        HStack(spacing: 4) {
                            ForEach([ThemeAssetKind.texture, ThemeAssetKind.wallpaper], id: \.self) { option in
                                let selected = (activeKind == option)
                                Button {
                                    withAnimation(.easeInOut(duration: 0.16)) {
                                        activeKind = option
                                    }
                                } label: {
                                    Text(option.displayName)
                                        .font(.caption.weight(selected ? .semibold : .medium))
                                        .foregroundStyle(selected ? palette.accent : palette.inkSecondary)
                                        .frame(maxWidth: .infinity, minHeight: 34)
                                        .contentShape(Capsule())
                                        .background(selected ? palette.cardSurface : .clear, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(4)
                        .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                    }

                    if let importError {
                        Text(importError)
                            .font(.caption)
                            .foregroundStyle(palette.destructiveInk)
                    }

                    if buckets.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: activeKind.systemImage)
                                .font(.title2)
                                .foregroundStyle(palette.inkMuted)
                            Text("素材库暂无「\(activeKind.displayName)」，点右上角「现场导入」即可入库并立即调用")
                                .font(.caption)
                                .foregroundStyle(palette.inkMuted)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 36)
                        .studyCard(palette, cornerRadius: 16)
                    } else {
                        ForEach(Array(buckets.enumerated()), id: \.element.id) { idx, bucket in
                            let expanded = isPickerBucketExpanded(bucket, index: idx)
                            let key = "\(activeKind.rawValue)|\(bucket.group.id)"
                            VStack(alignment: .leading, spacing: 0) {
                                Button {
                                    withAnimation(AppMotion.snappy) {
                                        groupExpansionOverrides[key] = !expanded
                                    }
                                } label: {
                                    HStack(spacing: 9) {
                                        ZStack {
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .fill(bucket.group == .builtIn ? palette.cardElevated : palette.accent.opacity(0.12))
                                            Image(systemName: bucket.group.systemImage)
                                                .font(.system(size: 12, weight: .semibold))
                                                .foregroundStyle(bucket.group == .builtIn ? palette.inkSecondary : palette.accent)
                                        }
                                        .frame(width: 26, height: 26)

                                        Text(bucket.group.title)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(palette.inkPrimary)
                                            .lineLimit(1)

                                        Text("\(bucket.items.count) 项")
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(palette.inkMuted)

                                        Spacer()

                                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(palette.inkMuted)
                                    }
                                    .padding(.horizontal, 12)
                                    .frame(minHeight: 46)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if expanded {
                                    Divider()
                                        .overlay(palette.cardBorder)
                                        .padding(.horizontal, 12)
                                    pickerGrid(for: bucket)
                                        .padding(12)
                                }
                            }
                            .studyCard(palette, cornerRadius: 16)
                        }
                    }
                }
                .padding(16)
            }
            .groupedStudyCanvas(palette)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(palette.inkSecondary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("+ 现场导入") {
                        if kind == .svg {
                            showSVGImport = true
                        } else if kind == .css {
                            showCSSImport = true
                        } else {
                            showPhotoPicker = true
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                }
            }
            .photosPicker(isPresented: $showPhotoPicker, selection: $photoItem, matching: .images)
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task {
                    importError = nil
                    do {
                        guard let data = try await item.loadTransferable(type: Data.self) else { return }
                        let created: ThemeLibraryAsset
                        switch activeKind {
                        case .wallpaper:
                            created = try themeManager.assetStore.importLibraryWallpaper(from: data)
                        case .texture:
                            created = try themeManager.assetStore.importLibraryTexture(from: data)
                        default:
                            created = try themeManager.assetStore.importLibraryIcon(from: data)
                        }
                        themeManager.bumpAssetLibraryRevision()
                        photoItem = nil
                        onSelect(created)
                        dismiss()
                    } catch {
                        importError = error.localizedDescription
                        photoItem = nil
                    }
                }
            }
            .sheet(isPresented: $showSVGImport) {
                ThemeLibrarySVGImportSheet(palette: palette) { name, rawSVG in
                    do {
                        let created = try themeManager.assetStore.saveLibrarySVG(name: name, rawSVG: rawSVG)
                        themeManager.bumpAssetLibraryRevision()
                        onSelect(created)
                        dismiss()
                        return nil
                    } catch {
                        return error.localizedDescription
                    }
                }
            }
            .sheet(isPresented: $showCSSImport) {
                ThemeLibraryCSSImportSheet(palette: palette, defaultScope: preferredCSSScope) { name, rawCSS, scope in
                    do {
                        let created = try themeManager.assetStore.saveLibraryCSS(name: name, rawCSS: rawCSS, scope: scope)
                        themeManager.bumpAssetLibraryRevision()
                        onSelect(created)
                        dismiss()
                        return nil
                    } catch {
                        return error.localizedDescription
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
