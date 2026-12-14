import SwiftUI
import UIKit
import UniformTypeIdentifiers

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

