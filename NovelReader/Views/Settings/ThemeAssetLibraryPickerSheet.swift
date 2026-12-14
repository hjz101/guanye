import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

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
