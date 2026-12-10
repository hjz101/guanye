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
        case launchAnimation = "动效"
        var id: String { rawValue }

        var assetKind: ThemeAssetKind? {
            switch self {
            case .all, .launchAnimation: return nil
            case .wallpaper: return .wallpaper
            case .texture: return .texture
            case .icon: return .icon
            case .svg: return .svg
            }
        }
    }

    @State private var launchStore = LaunchAnimationStore.shared
    @State private var loaderStore = LoadingAnimationStore.shared
    @State private var selectedFilter: FilterTab = .all
    @State private var wallpaperPickerItems: [PhotosPickerItem] = []
    @State private var texturePickerItems: [PhotosPickerItem] = []
    @State private var iconPickerItems: [PhotosPickerItem] = []
    @State private var showWallpaperPicker = false
    @State private var showTexturePicker = false
    @State private var showIconPicker = false
    @State private var showSVGImportSheet = false
    @State private var showLaunchFileImporter = false
    @State private var showLoaderFileImporter = false
    @State private var previewLaunchItem: LaunchAnimationItem?
    @State private var launchExportURL: URL?
    @State private var renamingAsset: ThemeLibraryAsset?
    @State private var renameDraft = ""
    @State private var statusMessage: String?
    @State private var storageBytes: Int64 = 0

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var allAssets: [ThemeLibraryAsset] {
        _ = themeManager.assetLibraryRevision
        return themeManager.assetStore.libraryAssets(kind: nil, includeBuiltInSVG: true)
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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let statusMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "sparkles")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                        Text(statusMessage)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                        Spacer()
                        Button {
                            withAnimation(AppMotion.snappy) {
                                self.statusMessage = nil
                            }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(12)
                    .studyCard(palette, cornerRadius: 14)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }

                // Segmented Filter Capsule (horizontally scrollable for compact screens)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(FilterTab.allCases) { tab in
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

                if selectedFilter == .all || selectedFilter == .wallpaper {
                    wallpaperSection
                        .transition(.opacity)
                }

                if selectedFilter == .all || selectedFilter == .texture {
                    textureSection
                        .transition(.opacity)
                }

                if selectedFilter == .all || selectedFilter == .icon {
                    iconSection
                        .transition(.opacity)
                }

                if selectedFilter == .all || selectedFilter == .svg {
                    svgSection
                        .transition(.opacity)
                }

                if selectedFilter == .all || selectedFilter == .launchAnimation {
                    launchAnimationSection
                        .transition(.opacity)
                    loadingAnimationSection
                        .transition(.opacity)
                }

                storageSummaryBar
            }
            .animation(AppMotion.snappy, value: selectedFilter)
            .animation(AppMotion.gentle, value: statusMessage)
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 32)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("主题素材库")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        showWallpaperPicker = true
                    } label: {
                        Label("导入壁纸（相册多选）", systemImage: "photo.on.rectangle.angled")
                    }
                    Button {
                        showTexturePicker = true
                    } label: {
                        Label("导入底纹（卡片 / 纸纹）", systemImage: "square.grid.3x3.fill")
                    }
                    Button {
                        showIconPicker = true
                    } label: {
                        Label("导入图标（透明 PNG）", systemImage: "app.grid")
                    }
                    Button {
                        showSVGImportSheet = true
                    } label: {
                        Label("导入 SVG 装饰（文件 / 代码）", systemImage: "scribble.variable")
                    }
                    Button {
                        showLaunchFileImporter = true
                    } label: {
                        Label("导入启动动画（视频 / GIF / .guanyesplash）", systemImage: "sparkles.tv")
                    }
                    Button {
                        showLoaderFileImporter = true
                    } label: {
                        Label("导入加载动画（GIF / 贴纸 / .guanyeloader）", systemImage: "rays")
                    }
                    Divider()
                    Button(action: collectFromCustomThemes) {
                        Label("从现有主题一键收录", systemImage: "tray.and.arrow.down.fill")
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .bold))
                        Text("导入素材")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 34)
                    .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                }
                .accessibilityLabel("导入主题素材")
            }
        }
        .photosPicker(isPresented: $showWallpaperPicker, selection: $wallpaperPickerItems, maxSelectionCount: 8, matching: .images)
        .photosPicker(isPresented: $showTexturePicker, selection: $texturePickerItems, maxSelectionCount: 8, matching: .images)
        .photosPicker(isPresented: $showIconPicker, selection: $iconPickerItems, maxSelectionCount: 12, matching: .images)
        .onChange(of: wallpaperPickerItems) { _, items in
            guard !items.isEmpty else { return }
            Task { await importPhotoItems(items, kind: .wallpaper) }
        }
        .onChange(of: texturePickerItems) { _, items in
            guard !items.isEmpty else { return }
            Task { await importPhotoItems(items, kind: .texture) }
        }
        .onChange(of: iconPickerItems) { _, items in
            guard !items.isEmpty else { return }
            Task { await importPhotoItems(items, kind: .icon) }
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
        .fileImporter(
            isPresented: $showLaunchFileImporter,
            allowedContentTypes: Self.launchImportTypes,
            allowsMultipleSelection: false,
            onCompletion: handleLaunchAnimationImport
        )
        .fileImporter(
            isPresented: $showLoaderFileImporter,
            allowedContentTypes: LaunchAnimationSettingsView.supportedLoaderImportTypes,
            allowsMultipleSelection: false,
            onCompletion: handleLoadingAnimationImport
        )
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
        .onAppear {
            storageBytes = themeManager.assetStore.totalStorageBytes()
        }
    }

    // MARK: - Sections

    private var wallpaperSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("壁纸", count: wallpapers.count, actionTitle: "+ 选图") {
                showWallpaperPicker = true
            }

            if wallpapers.isEmpty {
                emptyPlaceholder(
                    icon: "photo.on.rectangle.angled",
                    text: "暂无入库壁纸，点击右上角导入后可在任意主题一键调用"
                )
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    ForEach(wallpapers) { asset in
                        wallpaperCard(asset)
                    }
                }
            }
        }
    }

    private var textureSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("卡片与纸张底纹", count: textures.count, actionTitle: "+ 选图") {
                showTexturePicker = true
            }

            if textures.isEmpty {
                emptyPlaceholder(
                    icon: "square.grid.3x3.fill",
                    text: "暂无入库底纹，导入后可用于栏目卡片底纹，也可与壁纸互选复用"
                )
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    ForEach(textures) { asset in
                        wallpaperCard(asset)
                    }
                }
            }
        }
    }

    private func wallpaperCard(_ asset: ThemeLibraryAsset) -> some View {
        let refs = themeManager.referenceCount(for: asset)
        return VStack(alignment: .leading, spacing: 8) {
            ZStack {
                palette.cardElevated
                if let img = themeManager.assetStore.image(named: asset.filename) {
                    GeometryReader { geo in
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                    }
                } else {
                    Image(systemName: "photo")
                        .foregroundStyle(palette.inkMuted)
                }
            }
            .frame(height: 108)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(asset.name)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(1)
                Text(refs > 0 ? "\(refs) 个主题引用" : "待调用")
                    .font(.caption2)
                    .foregroundStyle(refs > 0 ? palette.accent : palette.inkMuted)
            }
            .padding(.horizontal, 4)
        }
        .padding(8)
        .studyCard(palette, cornerRadius: 16)
        .contextMenu {
            assetContextMenu(for: asset)
        }
    }

    private var iconSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("自定义图标", count: icons.count, actionTitle: "+ 选图") {
                showIconPicker = true
            }

            if icons.isEmpty {
                emptyPlaceholder(
                    icon: "app.grid",
                    text: "导入透明 PNG 图标后，编辑全局图标槽位时可直接复用"
                )
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 74), spacing: 10)], spacing: 10) {
                    ForEach(icons) { asset in
                        let refs = themeManager.referenceCount(for: asset)
                        VStack(spacing: 6) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(palette.cardElevated)
                                if let img = themeManager.assetStore.image(named: asset.filename) {
                                    Image(uiImage: img)
                                        .resizable()
                                        .scaledToFit()
                                        .frame(width: 34, height: 34)
                                }
                            }
                            .frame(width: 58, height: 58)

                            Text(asset.name)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(palette.inkPrimary)
                                .lineLimit(1)

                            if refs > 0 {
                                Text("\(refs) 引用")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(palette.accent)
                            }
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity)
                        .studyCard(palette, cornerRadius: 14)
                        .contextMenu {
                            assetContextMenu(for: asset)
                        }
                    }
                }
            }
        }
    }

    private var svgSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("SVG 气泡与章头装饰", count: svgs.count, actionTitle: "+ 导入 SVG") {
                showSVGImportSheet = true
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(svgs) { asset in
                    VStack(alignment: .leading, spacing: 8) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(palette.cardElevated)
                            if let svg = asset.svgContent {
                                ThemeLibrarySVGPreview(svgXML: svg, palette: palette, size: CGSize(width: 112, height: 52))
                            }
                        }
                        .frame(height: 72)

                        HStack(spacing: 4) {
                            Text(asset.name)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                                .lineLimit(1)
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
                    .padding(10)
                    .studyCard(palette, cornerRadius: 16)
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
                            assetContextMenu(for: asset)
                        }
                    }
                }
            }
        }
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
    private func assetContextMenu(for asset: ThemeLibraryAsset) -> some View {
        if !asset.isBuiltIn {
            Button {
                renameDraft = asset.name
                renamingAsset = asset
            } label: {
                Label("重命名", systemImage: "pencil")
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

    private var launchAnimationSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("自定义启动动画", count: launchStore.customItems.count, actionTitle: "+ 导入") {
                showLaunchFileImporter = true
            }

            if launchStore.customItems.isEmpty {
                emptyPlaceholder(
                    icon: "sparkles.tv",
                    text: "暂无第三方启动动画，支持导入 MP4/MOV、GIF/APNG、HTML/SVG 与 .guanyesplash"
                )
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    ForEach(launchStore.customItems) { item in
                        launchAnimationCard(item)
                    }
                }
            }
        }
    }

    private func launchAnimationCard(_ item: LaunchAnimationItem) -> some View {
        let isActive = (launchStore.activeAnimationID == item.id)
        return VStack(alignment: .leading, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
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
            .frame(height: 84)
            .onTapGesture {
                previewLaunchItem = item
            }

            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)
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
        .studyCard(palette, cornerRadius: 16)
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
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("自定义加载动画", count: loaderStore.customItems.count, actionTitle: "+ 导入") {
                showLoaderFileImporter = true
            }

            if loaderStore.customItems.isEmpty {
                emptyPlaceholder(
                    icon: "rays",
                    text: "暂无第三方加载动画，支持导入 GIF/APNG、透明 PNG 贴纸、HTML/SVG 与 .guanyeloader"
                )
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    ForEach(loaderStore.customItems) { item in
                        loadingAnimationCard(item)
                    }
                }
            }
        }
    }

    private func loadingAnimationCard(_ item: LoadingAnimationItem) -> some View {
        let isActive = (loaderStore.activeAnimationID == item.id)
        return VStack(alignment: .leading, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isActive ? palette.accent.opacity(0.14) : palette.cardElevated)
                AppLoadingIndicator(compact: false, explicitItem: item)
            }
            .frame(height: 84)

            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)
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
        .studyCard(palette, cornerRadius: 16)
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

    private func collectFromCustomThemes() {
        var totalAdded = 0
        for pack in themeManager.customPacks {
            totalAdded += themeManager.collectAssetsIntoLibrary(from: pack)
        }
        storageBytes = themeManager.assetStore.totalStorageBytes()
        statusMessage = totalAdded > 0
            ? "已从现有自定义主题收录 \(totalAdded) 项壁纸、图标与 SVG"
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
        wallpaperPickerItems = []
        texturePickerItems = []
        iconPickerItems = []
        if success > 0 {
            themeManager.bumpAssetLibraryRevision()
            storageBytes = themeManager.assetStore.totalStorageBytes()
            statusMessage = "已导入 \(success) 项\(kind.displayName)到主题素材库"
        }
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

// MARK: - One-Tap Asset Picker Sheet (Called Directly Inside ThemeEditorView)

struct ThemeAssetLibraryPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(ThemeManager.self) private var themeManager

    let kind: ThemeAssetKind
    let palette: AppSkinPalette
    var selectedFilename: String? = nil
    var title: String = "从素材库调用"
    let onSelect: (ThemeLibraryAsset) -> Void

    @State private var activeKind: ThemeAssetKind
    @State private var photoItem: PhotosPickerItem?
    @State private var showPhotoPicker = false
    @State private var showSVGImport = false
    @State private var importError: String?

    init(
        kind: ThemeAssetKind,
        palette: AppSkinPalette,
        selectedFilename: String? = nil,
        title: String = "从素材库调用",
        onSelect: @escaping (ThemeLibraryAsset) -> Void
    ) {
        self.kind = kind
        self.palette = palette
        self.selectedFilename = selectedFilename
        self.title = title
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

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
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

                    if assets.isEmpty {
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
                    } else if activeKind == .wallpaper || activeKind == .texture {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                            ForEach(assets) { asset in
                                let isChosen = (selectedFilename != nil && asset.filename == selectedFilename)
                                Button {
                                    onSelect(asset)
                                    dismiss()
                                } label: {
                                    VStack(spacing: 5) {
                                        ZStack(alignment: .topTrailing) {
                                            if let img = themeManager.assetStore.image(named: asset.filename) {
                                                GeometryReader { geo in
                                                    Image(uiImage: img)
                                                        .resizable()
                                                        .scaledToFill()
                                                        .frame(width: geo.size.width, height: geo.size.height)
                                                        .clipped()
                                                }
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
                                        .frame(height: 88)
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .strokeBorder(isChosen ? palette.accent : palette.cardBorder, lineWidth: isChosen ? 2 : 0.7)
                                        )
                                        Text(asset.name)
                                            .font(.caption2.weight(.medium))
                                            .foregroundStyle(palette.inkPrimary)
                                            .lineLimit(1)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    } else if activeKind == .icon {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 68), spacing: 10)], spacing: 10) {
                            ForEach(assets) { asset in
                                let isChosen = (selectedFilename != nil && asset.filename == selectedFilename)
                                Button {
                                    onSelect(asset)
                                    dismiss()
                                } label: {
                                    VStack(spacing: 5) {
                                        ZStack {
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .fill(isChosen ? palette.accent.opacity(0.14) : palette.cardElevated)
                                            if let img = themeManager.assetStore.image(named: asset.filename) {
                                                Image(uiImage: img)
                                                    .resizable()
                                                    .scaledToFit()
                                                    .frame(width: 30, height: 30)
                                            }
                                        }
                                        .frame(width: 56, height: 56)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .strokeBorder(isChosen ? palette.accent : .clear, lineWidth: 1.5)
                                        )
                                        Text(asset.name)
                                            .font(.caption2)
                                            .foregroundStyle(palette.inkPrimary)
                                            .lineLimit(1)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    } else {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                            ForEach(assets) { asset in
                                Button {
                                    onSelect(asset)
                                    dismiss()
                                } label: {
                                    VStack(spacing: 6) {
                                        ZStack {
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .fill(palette.cardElevated)
                                            if let svg = asset.svgContent {
                                                ThemeLibrarySVGPreview(svgXML: svg, palette: palette, size: CGSize(width: 112, height: 48))
                                            }
                                        }
                                        .frame(height: 64)
                                        Text(asset.name)
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(palette.inkPrimary)
                                            .lineLimit(1)
                                    }
                                    .padding(8)
                                    .studyCard(palette, cornerRadius: 14)
                                }
                                .buttonStyle(.plain)
                            }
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
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
