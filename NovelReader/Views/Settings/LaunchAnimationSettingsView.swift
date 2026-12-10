import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Dedicated Settings page to manage built-in & third-party launch animations,
/// full-screen preview, playback options, `.guanyesplash` import/export, and per-theme bindings.
struct LaunchAnimationSettingsView: View {
    enum TabMode: String, CaseIterable, Identifiable {
        case launch = "启动动画"
        case loading = "加载动画"
        var id: String { rawValue }
    }

    @Environment(\.colorScheme) var colorScheme
    @Environment(ThemeManager.self) var themeManager
    @State var store = LaunchAnimationStore.shared
    @State var loaderStore = LoadingAnimationStore.shared

    @State private var selectedTab: TabMode = .launch
    @State private var previewItem: LaunchAnimationItem?
    @State private var showFileImporter = false
    @State private var showHTMLImportSheet = false
    @State private var pickedPhotoItem: PhotosPickerItem?
    @State var showLoaderFileImporter = false
    @State var showLoaderHTMLImportSheet = false
    @State var showLoaderIconLibraryPicker = false
    @State var pickedLoaderPhotoItem: PhotosPickerItem?
    @State var exportURL: URL?
    @State private var renamingItem: LaunchAnimationItem?
    @State private var renameDraft = ""
    @State var renamingLoaderItem: LoadingAnimationItem?
    @State var renameLoaderDraft = ""
    @State var statusMessage: String?

    var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var activeThemePack: ThemePack {
        themeManager.effectivePack(for: colorScheme)
    }

    private var effectiveCurrentItem: LaunchAnimationItem {
        store.resolvedAnimation(forThemePackID: activeThemePack.id)
    }

    private static var supportedImportTypes: [UTType] {
        var types: [UTType] = [.movie, .mpeg4Movie, .quickTimeMovie, .gif, .png, .webP, .html, .svg, .json, .data]
        if let custom = UTType(filenameExtension: "guanyesplash") {
            types.insert(custom, at: 0)
        }
        return types
    }

    var body: some View {
        @Bindable var store = store

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Top Segmented Switcher: 启动动画 | 加载动画
                HStack(spacing: 4) {
                    ForEach(TabMode.allCases) { tab in
                        let selected = (selectedTab == tab)
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                selectedTab = tab
                            }
                        } label: {
                            Text(tab.rawValue)
                                .font(.caption.weight(selected ? .semibold : .medium))
                                .foregroundStyle(selected ? palette.accent : palette.inkSecondary)
                                .frame(maxWidth: .infinity, minHeight: 36)
                                .contentShape(Capsule())
                                .background(selected ? palette.cardSurface : .clear, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(4)
                .liquidGlassSurface(palette, in: Capsule(), interactive: true)

                if let statusMessage {
                    statusBanner(statusMessage)
                }

                if selectedTab == .launch {
                    // 1. Active Launch Animation Hero + Fullscreen Preview
                    activeHeroCard

                    // 2. Playback & Behavior Controls
                    playbackControlsCard

                    // 3. Official Built-in 3 Animations
                    builtInSection

                    // 4. Third-Party Imported Animations + Import/Export Bar
                    customSection

                    // 5. Per-Theme Binding Section
                    themeBindingsSection
                } else {
                    loadingAnimationTabBody
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 32)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("启动与加载动画")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .fullScreenCover(item: $previewItem) { item in
            LaunchAnimationOverlayView(
                item: item,
                store: store,
                palette: palette,
                duration: store.durationSeconds,
                allowSkip: true,
                muteVideo: store.muteVideoAudio
            ) {
                previewItem = nil
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: Self.supportedImportTypes,
            allowsMultipleSelection: false
        ) { result in
            handleFileImport(result)
        }
        .fileImporter(
            isPresented: $showLoaderFileImporter,
            allowedContentTypes: Self.supportedLoaderImportTypes,
            allowsMultipleSelection: false,
            onCompletion: handleLoaderFileImport
        )
        .onChange(of: pickedPhotoItem) { _, item in
            guard let item else { return }
            Task { await importFromPhotos(item) }
        }
        .onChange(of: pickedLoaderPhotoItem) { _, item in
            guard let item else { return }
            Task { await importLoaderFromPhotos(item) }
        }
        .sheet(isPresented: $showLoaderIconLibraryPicker) {
            ThemeAssetLibraryPickerSheet(
                kind: .icon,
                palette: palette,
                title: "从素材库选图标做加载动效",
                onSelect: importLoaderFromIconAsset
            )
        }
        .sheet(isPresented: $showLoaderHTMLImportSheet) {
            LoadingAnimationHTMLImportSheet(palette: palette) { name, author, html in
                do {
                    let created = try loaderStore.importHTMLAnimation(name: name, author: author, htmlContent: html)
                    loaderStore.activeAnimationID = created.id
                    statusMessage = "已导入并启用加载动画「\(created.name)」"
                    return nil
                } catch {
                    return error.localizedDescription
                }
            }
        }
        .sheet(isPresented: $showHTMLImportSheet) {
            LaunchAnimationHTMLImportSheet(palette: palette) { name, author, html in
                do {
                    let created = try store.importHTMLAnimation(name: name, author: author, htmlContent: html)
                    store.activeAnimationID = created.id
                    store.isEnabled = true
                    statusMessage = "已导入并启用第三方 HTML/SVG 启动动画「\(created.name)」"
                    return nil
                } catch {
                    return error.localizedDescription
                }
            }
        }
        .sheet(isPresented: Binding(
            get: { exportURL != nil },
            set: { if !$0 { exportURL = nil } }
        )) {
            if let exportURL {
                ShareActivitySheet(activityItems: [exportURL]) {
                    self.exportURL = nil
                }
            }
        }
        .alert("重命名启动动画", isPresented: Binding(
            get: { renamingItem != nil },
            set: { if !$0 { renamingItem = nil } }
        )) {
            TextField("名称", text: $renameDraft)
            Button("取消", role: .cancel) { renamingItem = nil }
            Button("保存") {
                if let target = renamingItem {
                    store.renameCustomItem(id: target.id, newName: renameDraft)
                }
                renamingItem = nil
            }
        }
        .alert("重命名加载动画", isPresented: Binding(
            get: { renamingLoaderItem != nil },
            set: { if !$0 { renamingLoaderItem = nil } }
        )) {
            TextField("名称", text: $renameLoaderDraft)
            Button("取消", role: .cancel) { renamingLoaderItem = nil }
            Button("保存") {
                if let target = renamingLoaderItem {
                    loaderStore.renameCustomItem(id: target.id, newName: renameLoaderDraft)
                }
                renamingLoaderItem = nil
            }
        }
    }

    // MARK: - Sections

    private func statusBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.accent)
            Text(message)
                .font(.caption.weight(.medium))
                .foregroundStyle(palette.settingsTitleColor)
            Spacer()
            Button {
                statusMessage = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2)
                    .foregroundStyle(palette.settingsSubtitleColor)
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .groupedStudyCard(palette)
    }

    private var activeHeroCard: some View {
        let current = effectiveCurrentItem
        let hasThemeOverride = store.boundAnimationID(forThemePackID: activeThemePack.id) != nil

        return HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(palette.accent.opacity(0.14))
                Image(systemName: current.kind.systemImage)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(palette.accent)
            }
            .frame(width: 56, height: 56)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(current.name)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(palette.settingsTitleColor)
                        .lineLimit(1)
                    Text(current.kind.badgeTitle)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(palette.accent.opacity(0.12), in: Capsule())
                }
                Text(hasThemeOverride ? "当前主题「\(activeThemePack.name)」专属绑定" : "全局默认 · \(String(format: "%.1f", store.durationSeconds)) 秒")
                    .font(.caption)
                    .foregroundStyle(palette.settingsSubtitleColor)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            Button {
                previewItem = current
            } label: {
                Label("预览", systemImage: "play.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.primaryButtonFg)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 38)
                    .background(palette.primaryButtonBg, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .groupedStudyCard(palette)
    }

    private var playbackControlsCard: some View {
        VStack(spacing: 0) {
            Toggle(isOn: $store.isEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("开启启动动画")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.settingsTitleColor)
                    Text("冷启动进入观页时播放，隐私锁开启时自动避让")
                        .font(.caption2)
                        .foregroundStyle(palette.settingsSubtitleColor)
                }
            }
            .tint(palette.accent)
            .padding(.vertical, 8)

            Divider().opacity(0.28)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("播放时长")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.settingsTitleColor)
                    Spacer()
                    Text(String(format: "%.1f 秒", store.durationSeconds))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(palette.accent)
                }
                Slider(value: $store.durationSeconds, in: 1.0...5.0, step: 0.2)
                    .tint(palette.accent)
            }
            .padding(.vertical, 10)

            Divider().opacity(0.28)

            Toggle(isOn: $store.allowSkip) {
                Text("右上角显示「跳过」按钮")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.settingsTitleColor)
            }
            .tint(palette.accent)
            .padding(.vertical, 8)

            Divider().opacity(0.28)

            Toggle(isOn: $store.playOnWarmResume) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("后台返回重播（热启动）")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.settingsTitleColor)
                    Text("离开应用超过 30 秒后切回时再次播放")
                        .font(.caption2)
                        .foregroundStyle(palette.settingsSubtitleColor)
                }
            }
            .tint(palette.accent)
            .padding(.vertical, 8)

            Divider().opacity(0.28)

            Toggle(isOn: $store.muteVideoAudio) {
                Text("视频启动动画静音播放")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.settingsTitleColor)
            }
            .tint(palette.accent)
            .padding(.vertical, 8)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .groupedStudyCard(palette)
    }

    private var builtInSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("官方主题联动动效")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)
                .padding(.horizontal, 2)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(LaunchAnimationItem.builtInItems) { item in
                    let isSelected = (store.activeAnimationID == item.id)
                    VStack(spacing: 8) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                store.activeAnimationID = item.id
                                store.isEnabled = true
                            }
                        } label: {
                            VStack(spacing: 8) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(isSelected ? palette.accent.opacity(0.16) : palette.cardElevated)
                                    Image(systemName: item.kind.systemImage)
                                        .font(.system(size: 20, weight: .semibold))
                                        .foregroundStyle(isSelected ? palette.accent : palette.inkPrimary)
                                }
                                .frame(height: 54)

                                Text(item.name)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.settingsTitleColor)
                                    .lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)

                        Button("预览") {
                            previewItem = item
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .background(palette.accent.opacity(0.10), in: Capsule())
                        .buttonStyle(.plain)
                    }
                    .padding(10)
                    .groupedStudyCard(palette)
                    .overlay(
                        RoundedRectangle(cornerRadius: palette.cardCornerRadius, style: .continuous)
                            .strokeBorder(isSelected ? palette.accent : .clear, lineWidth: 1.5)
                    )
                }
            }
        }
    }

    private var customSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("第三方与自定义动画 (\(store.customItems.count))")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Button("示例包") {
                    if let url = try? store.exportStarterTemplateFile() {
                        exportURL = url
                    }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.accent)
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 2)

            // Import Action Strip
            HStack(spacing: 8) {
                PhotosPicker(selection: $pickedPhotoItem, matching: .any(of: [.videos, .images])) {
                    Label("相册视频/动图", systemImage: "photo.on.rectangle.angled")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(palette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                Button {
                    showFileImporter = true
                } label: {
                    Label("导入文件/包", systemImage: "folder.badge.plus")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    showHTMLImportSheet = true
                } label: {
                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(palette.accent)
                        .frame(width: 44, height: 40)
                        .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("粘贴 HTML/SVG 启动动画代码")
            }

            if store.customItems.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("支持导入 MP4/MOV 短视频、GIF/APNG/WebP 动图，以及第三方作者制作的 .guanyesplash 或离线 HTML/CSS/SVG 文件。")
                        .font(.caption)
                        .foregroundStyle(palette.settingsSubtitleColor)
                        .lineSpacing(3)
                    Text("提示：右上角「示例包」可导出完整 .guanyesplash 模板给第三方作者修改，且同时可在「主题素材库 -> 启动动画」管理。")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .groupedStudyCard(palette)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(store.customItems.enumerated()), id: \.element.id) { idx, item in
                        let isSelected = (store.activeAnimationID == item.id)
                        HStack(spacing: 12) {
                            Button {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    store.activeAnimationID = item.id
                                    store.isEnabled = true
                                }
                            } label: {
                                HStack(spacing: 12) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(isSelected ? palette.accent.opacity(0.16) : palette.cardElevated)
                                        Image(systemName: item.kind.systemImage)
                                            .font(.system(size: 16, weight: .semibold))
                                            .foregroundStyle(isSelected ? palette.accent : palette.inkPrimary)
                                    }
                                    .frame(width: 40, height: 40)

                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(item.name)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(palette.settingsTitleColor)
                                                .lineLimit(1)
                                            if isSelected {
                                                Image(systemName: "checkmark.circle.fill")
                                                    .font(.caption)
                                                    .foregroundStyle(palette.accent)
                                            }
                                        }
                                        Text("\(item.kind.badgeTitle)\(item.author.map { " · \($0)" } ?? "")")
                                            .font(.caption2)
                                            .foregroundStyle(palette.settingsSubtitleColor)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 4)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Button {
                                previewItem = item
                            } label: {
                                Image(systemName: "play.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(palette.accent)
                                    .frame(width: 36, height: 36)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.vertical, 8)
                        .contextMenu {
                            Button {
                                previewItem = item
                            } label: {
                                Label("全屏预览", systemImage: "play.fill")
                            }
                            Button {
                                renameDraft = item.name
                                renamingItem = item
                            } label: {
                                Label("重命名", systemImage: "pencil")
                            }
                            Button {
                                if let url = try? store.exportPackageFile(for: item) {
                                    exportURL = url
                                }
                            } label: {
                                Label("导出 .guanyesplash 包", systemImage: "square.and.arrow.up")
                            }
                            Button(role: .destructive) {
                                store.deleteCustomItem(id: item.id)
                                statusMessage = "已删除启动动画「\(item.name)」"
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }

                        if idx < store.customItems.count - 1 {
                            Divider().opacity(0.28).padding(.leading, 52)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 4)
                .groupedStudyCard(palette)
            }
        }
    }

    private var themeBindingsSection: some View {
        let packs = themeManager.allPacks

        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("按主题绑定专属启动动画")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Text("切换全局主题时，可自动切换为该主题绑定的专属开屏动画")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            }
            .padding(.horizontal, 2)

            VStack(spacing: 0) {
                ForEach(Array(packs.enumerated()), id: \.element.id) { idx, pack in
                    let boundID = store.boundAnimationID(forThemePackID: pack.id)
                    let boundTitle = boundID.flatMap { store.item(forID: $0)?.name } ?? "跟随全局默认"

                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text(pack.name)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(palette.settingsTitleColor)
                                    .lineLimit(1)
                                if pack.id == activeThemePack.id {
                                    Text("当前")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(palette.accent)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(palette.accent.opacity(0.12), in: Capsule())
                                }
                            }
                        }

                        Spacer(minLength: 8)

                        Menu {
                            Button {
                                store.bindAnimation(nil, forThemePackID: pack.id)
                            } label: {
                                if boundID == nil {
                                    Label("跟随全局默认", systemImage: "checkmark")
                                } else {
                                    Text("跟随全局默认")
                                }
                            }
                            Divider()
                            ForEach(store.allItems) { anim in
                                Button {
                                    store.bindAnimation(anim.id, forThemePackID: pack.id)
                                } label: {
                                    if boundID == anim.id {
                                        Label(anim.name, systemImage: "checkmark")
                                    } else {
                                        Text(anim.name)
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(boundTitle)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(boundID != nil ? palette.accent : palette.settingsSubtitleColor)
                                    .lineLimit(1)
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(palette.settingsSubtitleColor)
                            }
                            .padding(.horizontal, 10)
                            .frame(minHeight: 34)
                            .background(palette.cardElevated, in: Capsule())
                        }
                    }
                    .padding(.vertical, 8)

                    if idx < packs.count - 1 {
                        Divider().opacity(0.28)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 4)
            .groupedStudyCard(palette)
        }
    }

    // MARK: - Import Handlers

    private func handleFileImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let err):
            statusMessage = "导入失败：\(err.localizedDescription)"
        case .success(let urls):
            guard let url = urls.first else { return }
            do {
                let imported = try store.importFile(from: url)
                store.activeAnimationID = imported.id
                store.isEnabled = true
                statusMessage = "已导入并启用启动动画「\(imported.name)」"
            } catch {
                statusMessage = error.localizedDescription
            }
        }
    }

    private func importFromPhotos(_ item: PhotosPickerItem) async {
        defer { pickedPhotoItem = nil }
        do {
            if let movie = try? await item.loadTransferable(type: PickedSplashMovieFile.self) {
                defer { try? FileManager.default.removeItem(at: movie.url) }
                let data = try Data(contentsOf: movie.url)
                let imported = try store.importVideoData(data, fileExtension: movie.url.pathExtension, name: "相册视频启动")
                store.activeAnimationID = imported.id
                store.isEnabled = true
                statusMessage = "已导入并启用视频启动动画「\(imported.name)」"
                return
            }
            if let data = try await item.loadTransferable(type: Data.self) {
                let ext = Self.detectImageExtension(from: data)
                let imported = try store.importAnimatedImageData(data, fileExtension: ext, name: "相册动图启动")
                store.activeAnimationID = imported.id
                store.isEnabled = true
                statusMessage = "已导入并启用动图启动动画「\(imported.name)」"
            }
        } catch {
            statusMessage = "相册导入失败：\(error.localizedDescription)"
        }
    }

    static func detectImageExtension(from data: Data) -> String {
        let bytes = [UInt8](data.prefix(12))
        if bytes.count >= 3 && bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46 {
            return "gif"
        }
        if bytes.count >= 4 && bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47 {
            return "png"
        }
        if bytes.count >= 12 && bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[8] == 0x57 && bytes[9] == 0x45 {
            return "webp"
        }
        return "gif"
    }
}

/// File-backed Transferable helper so `PhotosPicker` imports MP4/MOV videos cleanly without OOM.
struct PickedSplashMovieFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mp4" : received.file.pathExtension
            let copy = FileManager.default.temporaryDirectory
                .appendingPathComponent("picked_splash_\(UUID().uuidString).\(ext)")
            try FileManager.default.copyItem(at: received.file, to: copy)
            return Self(url: copy)
        }
    }
}

// MARK: - Inline HTML / CSS / SVG Authoring & Paste Sheet

private struct LaunchAnimationHTMLImportSheet: View {
    @Environment(\.dismiss) private var dismiss

    let palette: AppSkinPalette
    let onSave: (String, String?, String) -> String?

    @State private var name = ""
    @State private var author = ""
    @State private var htmlCode = LaunchAnimationStore.starterThirdPartyPackage.htmlContent ?? ""
    @State private var errorMsg: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let errorMsg {
                        Text(errorMsg)
                            .font(.caption)
                            .foregroundStyle(palette.destructiveInk)
                    }

                    TextField("动画名称（如：星辰书页）", text: $name)
                        .padding(12)
                        .groupedStudyCard(palette)

                    TextField("作者署名（可选）", text: $author)
                        .padding(12)
                        .groupedStudyCard(palette)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("HTML / CSS / SVG 代码（离线沙盒运行）")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.settingsSubtitleColor)

                        TextEditor(text: $htmlCode)
                            .font(.system(size: 11.5, design: .monospaced))
                            .frame(minHeight: 220)
                            .padding(8)
                            .scrollContentBackground(.hidden)
                            .groupedStudyCard(palette)

                        Text("支持 CSS 变量 var(--accent) / var(--bg) / var(--ink) 及占位符 {{accent}} / {{appName}}，严禁外网请求。")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }
                }
                .padding(16)
            }
            .groupedStudyCanvas(palette)
            .navigationTitle("导入 HTML/SVG 启动动画")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(palette.inkSecondary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("导入") {
                        let cleanAuthor = author.trimmingCharacters(in: .whitespacesAndNewlines)
                        if let err = onSave(name.isEmpty ? "自定义 HTML 启动" : name, cleanAuthor.isEmpty ? nil : cleanAuthor, htmlCode) {
                            errorMsg = err
                        } else {
                            dismiss()
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .disabled(htmlCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
