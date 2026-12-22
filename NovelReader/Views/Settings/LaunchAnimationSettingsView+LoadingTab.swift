import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

extension LaunchAnimationSettingsView {
    static var supportedLoaderImportTypes: [UTType] {
        var types: [UTType] = [.gif, .png, .jpeg, .webP, .html, .svg, .json, .data]
        if let custom = UTType(filenameExtension: "guanyeloader") {
            types.insert(custom, at: 0)
        }
        return types
    }

    @ViewBuilder
    var loadingAnimationTabBody: some View {
        loadingLivePreviewCard
        loadingAppearanceControlsCard
        loadingBuiltInSection
        loadingCustomSection
        loadingThemeBindingsSection
    }

    // MARK: - 1. Live Preview

    private var loadingLivePreviewCard: some View {
        let current = loaderStore.resolvedAnimation(forThemePackID: activeThemePack.id)
        let hasThemeOverride = loaderStore.boundAnimationID(forThemePackID: activeThemePack.id) != nil

        return VStack(spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(current.name)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(palette.settingsTitleColor)
                        Text(current.kind.badgeTitle)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(palette.accent.opacity(0.12), in: Capsule())
                    }
                    Text(hasThemeOverride ? "当前主题「\(activeThemePack.name)」专属绑定" : "全局生效 · 阅读器 / 发现 / 搜索同步切换")
                        .font(.caption2)
                        .foregroundStyle(palette.settingsSubtitleColor)
                }
                Spacer()
            }

            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(palette.cardElevated.opacity(0.65))
                AppLoadingIndicator(text: "正在加载章节内容…")
                    .padding(.vertical, 20)
            }
            .frame(minHeight: 118)
        }
        .padding(14)
        .groupedStudyCard(palette)
    }

    // MARK: - 2. Size & Custom Caption

    private var loadingAppearanceControlsCard: some View {
        @Bindable var loaderStore = loaderStore

        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("动效尺寸")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.settingsTitleColor)
                Spacer()
                Picker("动效尺寸", selection: $loaderStore.indicatorSize) {
                    ForEach(LoadingIndicatorSize.allCases) { sz in
                        Text(sz.displayName).tag(sz)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 176)
            }
            .padding(.vertical, 10)

            Divider().opacity(0.28)

            HStack(spacing: 8) {
                TextField("自定义加载提示语（留空跟随页面默认）", text: $loaderStore.customLoadingText)
                    .font(.subheadline)
                    .foregroundStyle(palette.settingsTitleColor)
                if !loaderStore.customLoadingText.isEmpty {
                    Button("清除") {
                        loaderStore.customLoadingText = ""
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 10)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .groupedStudyCard(palette)
    }

    // MARK: - 3. Official Built-In 4 Loaders

    private var loadingBuiltInSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("官方主题联动加载动效")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)
                .padding(.horizontal, 2)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(LoadingAnimationItem.builtInItems) { item in
                    let isSelected = (loaderStore.activeAnimationID == item.id)
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            loaderStore.activeAnimationID = item.id
                        }
                    } label: {
                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(isSelected ? palette.accent.opacity(0.14) : palette.cardElevated)
                                AppLoadingIndicator(compact: true, explicitItem: item)
                            }
                            .frame(width: 44, height: 44)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.settingsTitleColor)
                                    .lineLimit(1)
                                Text(isSelected ? "当前默认" : item.kind.badgeTitle)
                                    .font(.caption2)
                                    .foregroundStyle(isSelected ? palette.accent : palette.settingsSubtitleColor)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(10)
                        .groupedStudyCard(palette)
                        .overlay(
                            RoundedRectangle(cornerRadius: palette.cardCornerRadius, style: .continuous)
                                .strokeBorder(isSelected ? palette.accent : .clear, lineWidth: 1.5)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - 4. Third-Party & Custom Loaders

    private var loadingCustomSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("第三方与自定义加载动画 (\(loaderStore.customItems.count))")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Button("示例包") {
                    if let url = try? loaderStore.exportStarterTemplateFile() {
                        exportURL = url
                    }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.accent)
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 2)

            let loaderPickerFg = palette.primaryButtonFg
            let loaderPickerBg = palette.primaryButtonBg
            HStack(spacing: 8) {
                PhotosPicker(selection: $pickedLoaderPhotoItem, matching: .images) {
                    Label("动图/贴纸", systemImage: "photo.badge.plus")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(loaderPickerFg)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(loaderPickerBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                Button {
                    showLoaderIconLibraryPicker = true
                } label: {
                    Label("素材库图标", systemImage: "square.stack.3d.up")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    SystemFilePicker.present(contentTypes: Self.supportedLoaderImportTypes, allowsMultipleSelection: false) { urls in
                        guard let first = urls.first else { return }
                        handleLoaderFileImport(.success([first]))
                    }
                } label: {
                    Image(systemName: "folder.badge.plus")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(palette.accent)
                        .frame(width: 42, height: 40)
                        .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("导入 .guanyeloader 或动图文件")

                Button {
                    showLoaderHTMLImportSheet = true
                } label: {
                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(palette.accent)
                        .frame(width: 42, height: 40)
                        .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("粘贴 HTML/SVG 加载动画代码")
            }

            if loaderStore.customItems.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("支持导入 GIF/APNG/WebP 动图、透明 PNG 贴纸（可直接从主题素材库挑图标做弹跳/旋转加载动效），以及第三方 .guanyeloader / HTML / SVG 文件。")
                        .font(.caption)
                        .foregroundStyle(palette.settingsSubtitleColor)
                        .lineSpacing(3)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .groupedStudyCard(palette)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(loaderStore.customItems.enumerated()), id: \.element.id) { idx, item in
                        let isSelected = (loaderStore.activeAnimationID == item.id)
                        HStack(spacing: 12) {
                            Button {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    loaderStore.activeAnimationID = item.id
                                }
                            } label: {
                                HStack(spacing: 12) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(isSelected ? palette.accent.opacity(0.14) : palette.cardElevated)
                                        AppLoadingIndicator(compact: true, explicitItem: item)
                                    }
                                    .frame(width: 42, height: 42)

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
                                        Text("\(item.kind.badgeTitle)\(item.stickerMotion.map { " · \($0.displayName)" } ?? "")")
                                            .font(.caption2)
                                            .foregroundStyle(palette.settingsSubtitleColor)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 4)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if item.kind == .customSticker {
                                Menu {
                                    ForEach(LoadingStickerMotion.allCases) { motion in
                                        Button {
                                            loaderStore.updateStickerMotion(id: item.id, motion: motion)
                                        } label: {
                                            if item.stickerMotion == motion {
                                                Label(motion.displayName, systemImage: "checkmark")
                                            } else {
                                                Text(motion.displayName)
                                            }
                                        }
                                    }
                                } label: {
                                    Text(item.stickerMotion?.displayName ?? "动效")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(palette.accent)
                                        .padding(.horizontal, 8)
                                        .frame(minHeight: 30)
                                        .background(palette.accent.opacity(0.11), in: Capsule())
                                }
                            }
                        }
                        .padding(.vertical, 8)
                        .contextMenu {
                            Button {
                                renameLoaderDraft = item.name
                                renamingLoaderItem = item
                            } label: {
                                Label("重命名", systemImage: "pencil")
                            }
                            Button {
                                if let url = try? loaderStore.exportPackageFile(for: item) {
                                    exportURL = url
                                }
                            } label: {
                                Label("导出 .guanyeloader 包", systemImage: "square.and.arrow.up")
                            }
                            Button(role: .destructive) {
                                loaderStore.deleteCustomItem(id: item.id)
                                statusMessage = "已删除加载动画「\(item.name)」"
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }

                        if idx < loaderStore.customItems.count - 1 {
                            Divider().opacity(0.28).padding(.leading, 54)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 4)
                .groupedStudyCard(palette)
            }
        }
    }

    // MARK: - 5. Per-Theme Loader Bindings

    private var loadingThemeBindingsSection: some View {
        let packs = themeManager.allPacks

        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("按主题绑定专属加载动画")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Text("切换主题时自动切换该主题专属的加载动效")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            }
            .padding(.horizontal, 2)

            VStack(spacing: 0) {
                ForEach(Array(packs.enumerated()), id: \.element.id) { idx, pack in
                    let boundID = loaderStore.boundAnimationID(forThemePackID: pack.id)
                    let boundTitle = boundID.flatMap { loaderStore.item(forID: $0)?.name } ?? "跟随全局默认"

                    HStack(spacing: 10) {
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

                        Spacer(minLength: 8)

                        Menu {
                            Button {
                                loaderStore.bindAnimation(nil, forThemePackID: pack.id)
                            } label: {
                                if boundID == nil {
                                    Label("跟随全局默认", systemImage: "checkmark")
                                } else {
                                    Text("跟随全局默认")
                                }
                            }
                            Divider()
                            ForEach(loaderStore.allItems) { anim in
                                Button {
                                    loaderStore.bindAnimation(anim.id, forThemePackID: pack.id)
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

    // MARK: - Loader Import Helpers

    func handleLoaderFileImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let err):
            statusMessage = "导入加载动画失败：\(err.localizedDescription)"
        case .success(let urls):
            guard let url = urls.first else { return }
            do {
                let imported = try loaderStore.importFile(from: url)
                loaderStore.activeAnimationID = imported.id
                statusMessage = "已导入并启用加载动画「\(imported.name)」"
            } catch {
                statusMessage = error.localizedDescription
            }
        }
    }

    func importLoaderFromPhotos(_ item: PhotosPickerItem) async {
        defer { pickedLoaderPhotoItem = nil }
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else { return }
            let ext = Self.detectImageExtension(from: data)
            let isAnimated = (CGImageSourceCreateWithData(data as CFData, nil).map { CGImageSourceGetCount($0) > 1 }) ?? false
            let imported: LoadingAnimationItem
            if isAnimated || ext == "gif" {
                imported = try loaderStore.importAnimatedImageData(data, fileExtension: ext, name: "相册动图加载")
            } else {
                imported = try loaderStore.importStickerImageData(data, fileExtension: ext, name: "相册贴纸加载", motion: .bounce)
            }
            loaderStore.activeAnimationID = imported.id
            statusMessage = "已导入并启用加载动画「\(imported.name)」"
        } catch {
            statusMessage = "相册导入失败：\(error.localizedDescription)"
        }
    }

    func importLoaderFromIconAsset(_ asset: ThemeLibraryAsset) {
        guard let url = themeManager.assetStore.fileURL(for: asset.filename),
              let data = try? Data(contentsOf: url) else {
            statusMessage = "无法读取素材库图标文件"
            return
        }
        do {
            let ext = url.pathExtension.isEmpty ? "png" : url.pathExtension.lowercased()
            let imported = try loaderStore.importStickerImageData(data, fileExtension: ext, name: "\(asset.name) · 加载", motion: .bounce)
            loaderStore.activeAnimationID = imported.id
            statusMessage = "已用素材库图标「\(asset.name)」生成弹跳加载动画"
        } catch {
            statusMessage = error.localizedDescription
        }
    }
}

struct LoadingAnimationHTMLImportSheet: View {
    @Environment(\.dismiss) private var dismiss

    let palette: AppSkinPalette
    let onSave: (String, String?, String) -> String?

    @State private var name = ""
    @State private var author = ""
    @State private var htmlCode = LoadingAnimationStore.starterThirdPartyPackage.htmlContent ?? ""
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

                    TextField("加载动画名称（如：星轨旋转）", text: $name)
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
                            .frame(minHeight: 200)
                            .padding(8)
                            .scrollContentBackground(.hidden)
                            .groupedStudyCard(palette)

                        Text("支持 var(--accent) / var(--ink) 主题色变量，透明背景自适应小尺寸容器。")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }
                }
                .padding(16)
            }
            .groupedStudyCanvas(palette)
            .navigationTitle("导入 HTML/SVG 加载动画")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(palette.inkSecondary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("导入") {
                        let cleanAuthor = author.trimmingCharacters(in: .whitespacesAndNewlines)
                        if let err = onSave(name.isEmpty ? "自定义 HTML 加载" : name, cleanAuthor.isEmpty ? nil : cleanAuthor, htmlCode) {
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
