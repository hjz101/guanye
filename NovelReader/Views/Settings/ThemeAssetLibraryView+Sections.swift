import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

extension ThemeAssetLibraryView {
    // MARK: - Sections

    var wallpaperSection: some View {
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

    var textureSection: some View {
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

    var iconSection: some View {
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
                                let isSelected = selectedAssetIDs.contains(asset.id)
                                VStack(spacing: 5) {
                                    ZStack(alignment: .topTrailing) {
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

                                        if isMultiSelectMode && !asset.isBuiltIn {
                                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                                .font(.system(size: 16, weight: .semibold))
                                                .foregroundStyle(isSelected ? palette.accent : palette.inkMuted)
                                                .background(Circle().fill(palette.cardSurface.opacity(0.9)))
                                                .offset(x: 4, y: -4)
                                        }
                                    }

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
                                        .strokeBorder(isSelected ? palette.accent : palette.cardBorder, lineWidth: isSelected ? 2 : 0.6)
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                                .onTapGesture {
                                    if isMultiSelectMode { toggleAssetSelection(asset) }
                                }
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

    var svgSection: some View {
        let buckets = assetBuckets(for: svgs)
        return VStack(alignment: .leading, spacing: 10) {
            sectionTitle("SVG 气泡与章头装饰", count: svgs.count, actionTitle: "+ 导入 SVG") {
                showSVGImportSheet = true
            }

            ForEach(Array(buckets.enumerated()), id: \.element.id) { idx, bucket in
                collapsibleAssetGroupCard(sectionKey: "svg", bucket: bucket, bucketIndex: idx) {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(bucket.items) { asset in
                            let isSelected = selectedAssetIDs.contains(asset.id)
                            VStack(alignment: .leading, spacing: 7) {
                                ZStack(alignment: .topTrailing) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                            .fill(palette.cardElevated)
                                        if let svg = asset.svgContent {
                                            ThemeLibrarySVGPreview(svgXML: svg, palette: palette, size: CGSize(width: 108, height: 48))
                                        }
                                    }
                                    if isMultiSelectMode && !asset.isBuiltIn {
                                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                            .font(.system(size: 17, weight: .semibold))
                                            .foregroundStyle(isSelected ? palette.accent : palette.inkMuted)
                                            .padding(6)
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
                                    .strokeBorder(isSelected ? palette.accent : palette.cardBorder, lineWidth: isSelected ? 2 : 0.6)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .onTapGesture {
                                if isMultiSelectMode { toggleAssetSelection(asset) }
                            }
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

    var cssSection: some View {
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
                                let isSelected = selectedAssetIDs.contains(asset.id)
                                VStack(alignment: .leading, spacing: 7) {
                                    ZStack(alignment: .topTrailing) {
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
                                        if isMultiSelectMode && !asset.isBuiltIn {
                                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                                .font(.system(size: 17, weight: .semibold))
                                                .foregroundStyle(isSelected ? palette.accent : palette.inkMuted)
                                                .padding(6)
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
                                        .strokeBorder(isSelected ? palette.accent : palette.cardBorder, lineWidth: isSelected ? 2 : 0.6)
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .onTapGesture {
                                    if isMultiSelectMode { toggleAssetSelection(asset) }
                                }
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

    var sizeSortedAssetsSection: some View {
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

    var batchActionBar: some View {
        let selectableAssetIDs = Set(filteredVisibleAssets.filter { !$0.isBuiltIn }.map(\.id))
        let selectableLaunchIDs = Set(visibleLaunchItems.map(\.id))
        let selectableLoaderIDs = Set(visibleLoaderItems.map(\.id))
        let totalSelectable = selectableAssetIDs.count + selectableLaunchIDs.count + selectableLoaderIDs.count
        let allSelected = totalSelectable > 0
            && selectableAssetIDs.isSubset(of: selectedAssetIDs)
            && selectableLaunchIDs.isSubset(of: selectedLaunchIDs)
            && selectableLoaderIDs.isSubset(of: selectedLoaderIDs)

        return HStack(spacing: 10) {
            Button(allSelected ? "取消全选" : "全选") {
                if allSelected {
                    selectedAssetIDs.subtract(selectableAssetIDs)
                    selectedLaunchIDs.subtract(selectableLaunchIDs)
                    selectedLoaderIDs.subtract(selectableLoaderIDs)
                } else {
                    selectedAssetIDs.formUnion(selectableAssetIDs)
                    selectedLaunchIDs.formUnion(selectableLaunchIDs)
                    selectedLoaderIDs.formUnion(selectableLoaderIDs)
                }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(palette.accent)
            .buttonStyle(.plain)
            .disabled(totalSelectable == 0)

            Text("已选 \(totalSelectedCount)")
                .font(.caption.monospacedDigit().weight(.medium))
                .foregroundStyle(palette.inkSecondary)

            Spacer(minLength: 4)

            if selectedFilter != .launchAnimation {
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
            }

            Button {
                showBatchDeleteConfirm = true
            } label: {
                Label("删除", systemImage: "trash")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.primaryButtonFg)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 34)
                    .background(totalSelectedCount == 0 ? palette.inkMuted.opacity(0.4) : palette.destructiveInk, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(totalSelectedCount == 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .liquidGlassSurface(palette, in: Capsule(), interactive: true)
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
    }

    func performBatchDelete() {
        var removed = 0
        if !selectedAssetIDs.isEmpty {
            removed += (try? themeManager.assetStore.deleteLibraryAssets(
                ids: selectedAssetIDs,
                referencedByPacks: themeManager.allReferencedAssetFilenames
            )) ?? 0
        }
        if !selectedLaunchIDs.isEmpty {
            removed += launchStore.deleteCustomAttachments(ids: Array(selectedLaunchIDs))
        }
        if !selectedLoaderIDs.isEmpty {
            removed += loaderStore.deleteCustomAttachments(ids: Array(selectedLoaderIDs))
        }
        clearAllSelections()
        isMultiSelectMode = false
        themeManager.bumpAssetLibraryRevision()
        storageBytes = themeManager.assetStore.totalStorageBytes()
        statusMessage = "已批量移除 \(removed) 项素材"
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

    var storageSummaryBar: some View {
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
        isGroupAllSelected: Bool,
        onToggleGroupSelect: @escaping () -> Void,
        onDeleteGroup: @escaping () -> Void,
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
            HStack(spacing: 0) {
                if isMultiSelectMode && !bucket.items.isEmpty {
                    Button(action: onToggleGroupSelect) {
                        Image(systemName: isGroupAllSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(isGroupAllSelected ? palette.accent : palette.inkMuted)
                            .frame(width: 44, height: 48)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isGroupAllSelected ? "取消全选\(bucket.group.title)" : "全选\(bucket.group.title)")
                }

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
                    .padding(.leading, (isMultiSelectMode && !bucket.items.isEmpty) ? 2 : 12)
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
                if !bucket.items.isEmpty {
                    Divider()
                    Button(role: .destructive, action: onDeleteGroup) {
                        Label("删除本组全部动效（\(bucket.items.count) 项）", systemImage: "trash")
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

    var launchAnimationSection: some View {
        let buckets = groupedCustomItems(
            visibleLaunchItems,
            nameOf: \.name,
            idOf: \.id,
            themeBindings: launchStore.themeBindings
        )
        return VStack(alignment: .leading, spacing: 10) {
            sectionTitle("自定义启动动画", count: visibleLaunchItems.count, actionTitle: "+ 导入") {
                presentLaunchFilePicker()
            }

            if buckets.isEmpty {
                emptyPlaceholder(
                    icon: "sparkles.tv",
                    text: "暂无第三方启动动画，支持导入 MP4/MOV、GIF/APNG、HTML/SVG 与 .guanyesplash"
                )
            } else {
                ForEach(Array(buckets.enumerated()), id: \.element.id) { idx, bucket in
                    let groupIDs = Set(bucket.items.map(\.id))
                    let allPicked = !groupIDs.isEmpty && groupIDs.isSubset(of: selectedLaunchIDs)
                    collapsibleAnimationGroupCard(
                        sectionKey: "launch",
                        bucket: bucket,
                        bucketIndex: idx,
                        isGroupAllSelected: allPicked,
                        onToggleGroupSelect: {
                            if allPicked { selectedLaunchIDs.subtract(groupIDs) }
                            else { selectedLaunchIDs.formUnion(groupIDs) }
                        },
                        onDeleteGroup: {
                            let removed = launchStore.deleteCustomAttachments(ids: Array(groupIDs))
                            selectedLaunchIDs.subtract(groupIDs)
                            statusMessage = "已删除「\(bucket.group.title)」中的 \(removed) 项启动动画"
                        }
                    ) {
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
        let isSelected = selectedLaunchIDs.contains(item.id)
        return VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topTrailing) {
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
                if isMultiSelectMode {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(isSelected ? palette.accent : palette.inkMuted)
                        .padding(6)
                }
            }
            .frame(height: 82)
            .onTapGesture {
                if isMultiSelectMode {
                    toggleLaunchSelection(item)
                } else {
                    previewLaunchItem = item
                }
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
                .disabled(isMultiSelectMode)
            }
            .padding(.horizontal, 2)
        }
        .padding(8)
        .background(palette.cardElevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(isSelected ? palette.accent : palette.cardBorder, lineWidth: isSelected ? 2 : 0.6)
        )
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onTapGesture {
            if isMultiSelectMode { toggleLaunchSelection(item) }
        }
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

    var loadingAnimationSection: some View {
        let buckets = groupedCustomItems(
            visibleLoaderItems,
            nameOf: \.name,
            idOf: \.id,
            themeBindings: loaderStore.themeBindings
        )
        return VStack(alignment: .leading, spacing: 10) {
            sectionTitle("自定义加载动画", count: visibleLoaderItems.count, actionTitle: "+ 导入") {
                presentLoaderFilePicker()
            }

            if buckets.isEmpty {
                emptyPlaceholder(
                    icon: "rays",
                    text: "暂无第三方加载动画，支持导入 GIF/APNG、透明 PNG 贴纸、HTML/SVG 与 .guanyeloader"
                )
            } else {
                ForEach(Array(buckets.enumerated()), id: \.element.id) { idx, bucket in
                    let groupIDs = Set(bucket.items.map(\.id))
                    let allPicked = !groupIDs.isEmpty && groupIDs.isSubset(of: selectedLoaderIDs)
                    collapsibleAnimationGroupCard(
                        sectionKey: "loader",
                        bucket: bucket,
                        bucketIndex: idx,
                        isGroupAllSelected: allPicked,
                        onToggleGroupSelect: {
                            if allPicked { selectedLoaderIDs.subtract(groupIDs) }
                            else { selectedLoaderIDs.formUnion(groupIDs) }
                        },
                        onDeleteGroup: {
                            let removed = loaderStore.deleteCustomAttachments(ids: Array(groupIDs))
                            selectedLoaderIDs.subtract(groupIDs)
                            statusMessage = "已删除「\(bucket.group.title)」中的 \(removed) 项加载动画"
                        }
                    ) {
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
        let isSelected = selectedLoaderIDs.contains(item.id)
        return VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topTrailing) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(isActive ? palette.accent.opacity(0.14) : palette.cardElevated)
                    AppLoadingIndicator(compact: false, explicitItem: item)
                }
                if isMultiSelectMode {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(isSelected ? palette.accent : palette.inkMuted)
                        .padding(6)
                }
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
                .disabled(isMultiSelectMode)
            }
            .padding(.horizontal, 2)
        }
        .padding(8)
        .background(palette.cardElevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(isSelected ? palette.accent : palette.cardBorder, lineWidth: isSelected ? 2 : 0.6)
        )
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onTapGesture {
            if isMultiSelectMode { toggleLoaderSelection(item) }
        }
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

    func presentStylesPackageImporter() {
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

    func collectFromCustomThemes() {
        var totalAdded = 0
        for pack in themeManager.customPacks {
            totalAdded += themeManager.collectAssetsIntoLibrary(from: pack)
        }
        storageBytes = themeManager.assetStore.totalStorageBytes()
        statusMessage = totalAdded > 0
            ? "已从现有自定义主题收录 \(totalAdded) 项壁纸、图标、SVG 与 CSS"
            : "现有自定义主题中的资源均已在素材库中"
    }

    func importPhotoItems(_ items: [PhotosPickerItem], kind: ThemeAssetKind) async {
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

    func presentPhotoPicker(for kind: ThemeAssetKind) {
        activePhotoImportKind = kind
        photoPickerItems = []
        showPhotoPicker = true
    }

    func presentLaunchFilePicker() {
        SystemFilePicker.present(contentTypes: Self.launchImportTypes, allowsMultipleSelection: false) { urls in
            guard let first = urls.first else { return }
            handleLaunchAnimationImport(.success([first]))
        }
    }

    func presentLoaderFilePicker() {
        SystemFilePicker.present(
            contentTypes: LaunchAnimationSettingsView.supportedLoaderImportTypes,
            allowsMultipleSelection: false
        ) { urls in
            guard let first = urls.first else { return }
            handleLoadingAnimationImport(.success([first]))
        }
    }
}
