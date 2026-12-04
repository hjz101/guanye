import SwiftUI
import UniformTypeIdentifiers

struct ThemeStudioView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager

    @State private var editingPack: ThemePack?
    @State private var isImportingJSON = false
    @State private var statusBanner: String?
    @State private var exportURL: URL?

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Header Actions
                HStack(spacing: 10) {
                    Button {
                        let created = themeManager.duplicatePack(themeManager.activePack, name: "我的书房主题 \(themeManager.customPacks.count + 1)")
                        settings.appSkin = created.baseSkin
                        editingPack = created
                    } label: {
                        Label("新建自定义主题", systemImage: "plus")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))

                    Button {
                        isImportingJSON = true
                    } label: {
                        Label("导入 JSON", systemImage: "square.and.arrow.down")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 11)
                            .studyCard(palette, cornerRadius: 999)
                    }
                    .buttonStyle(.plain)
                }

                if let statusBanner {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(palette.accent)
                        Text(statusBanner)
                            .font(.caption)
                            .foregroundStyle(palette.inkPrimary)
                        Spacer()
                        Button {
                            self.statusBanner = nil
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(12)
                    .studyCard(palette, cornerRadius: 14, elevated: true)
                }

                // Custom Theme Packs
                if !themeManager.customPacks.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("我的自定义主题（\(themeManager.customPacks.count)）")
                            .font(.bookSerif(size: 16, weight: .semibold))
                            .foregroundStyle(palette.inkSecondary)
                            .padding(.leading, 4)

                        ForEach(themeManager.customPacks) { pack in
                            themePackCard(pack)
                        }
                    }
                }

                // Built-in Packs (Cloneable)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("内置典藏主题")
                            .font(.bookSerif(size: 16, weight: .semibold))
                            .foregroundStyle(palette.inkSecondary)
                        Spacer()
                        Text("可复制后任意改造")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }
                    .padding(.horizontal, 4)

                    ForEach(ThemePack.builtInPacks) { pack in
                        themePackCard(pack)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 32)
        }
        .studyCanvas(palette)
        .navigationTitle("主题工坊")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $editingPack) { pack in
            ThemeEditorView(pack: pack)
        }
        .fileImporter(
            isPresented: $isImportingJSON,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            handleImport(result)
        }
        .sheet(item: $exportURL) { url in
            ShareActivitySheet(activityItems: [url])
        }
    }

    private func themePackCard(_ pack: ThemePack) -> some View {
        let preview = AppSkinPalette.palette(for: pack, colorScheme: colorScheme)
        let isActive = (themeManager.activePackID == pack.id)

        return VStack(alignment: .leading, spacing: 12) {
            // Tap body to activate
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    themeManager.selectPack(pack.id)
                    settings.appSkin = pack.baseSkin
                }
            } label: {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        // Color swatch pill
                        HStack(spacing: 0) {
                            preview.accent
                            preview.cardElevated
                            preview.canvasTop
                        }
                        .frame(width: 44, height: 22)
                        .clipShape(Capsule())
                        .overlay(Capsule().strokeBorder(preview.cardBorder, lineWidth: 0.6))

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(pack.name)
                                    .font(.bookSerif(size: 16, weight: .bold))
                                    .foregroundStyle(preview.inkPrimary)
                                if isActive {
                                    StudyBadge(text: "使用中", palette: preview)
                                }
                            }
                            Text(pack.tagline)
                                .font(.caption2)
                                .foregroundStyle(preview.inkMuted)
                                .lineLimit(1)
                        }

                        Spacer()

                        Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(isActive ? preview.accent : preview.inkMuted.opacity(0.5))
                    }

                    // Compact feature summary pills
                    HStack(spacing: 6) {
                        miniTag("标题：\(pack.chapterTitle.decoration.displayName)", palette: preview)
                        miniTag("气泡：\(pack.commentStyle.bubbleStyle.displayName)", palette: preview)
                        if pack.chrome.backgroundImageFilename != nil || pack.readerPaper.backgroundImageFilename != nil {
                            miniTag("含壁纸", palette: preview)
                        }
                    }
                }
            }
            .buttonStyle(.plain)

            Divider().opacity(0.3)

            // Action footer
            HStack(spacing: 14) {
                if !pack.isBuiltIn {
                    Button {
                        editingPack = pack
                    } label: {
                        Label("定制编辑", systemImage: "slider.horizontal.3")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(preview.accent)
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    let cloned = themeManager.duplicatePack(pack)
                    settings.appSkin = cloned.baseSkin
                    editingPack = cloned
                } label: {
                    Label(pack.isBuiltIn ? "复制改造" : "复制副本", systemImage: "doc.on.doc")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(preview.inkSecondary)
                }
                .buttonStyle(.plain)

                Button {
                    exportPack(pack)
                } label: {
                    Label("导出", systemImage: "square.and.arrow.up")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(preview.inkSecondary)
                }
                .buttonStyle(.plain)

                Spacer()

                if !pack.isBuiltIn {
                    Button(role: .destructive) {
                        withAnimation {
                            themeManager.deletePack(pack.id)
                        }
                    } label: {
                        Image(systemName: "trash")
                            .font(.caption)
                            .foregroundStyle(preview.inkMuted)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("删除主题")
                }
            }
        }
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: preview.cardCornerRadius, style: .continuous)
                .fill(preview.cardSurface)
                .shadow(
                    color: preview.usesHardShadow ? preview.shelfShadow : .clear,
                    radius: 0,
                    x: preview.usesHardShadow ? 2.5 : 0,
                    y: preview.usesHardShadow ? 2.5 : 0
                )
        }
        .overlay(
            RoundedRectangle(cornerRadius: preview.cardCornerRadius, style: .continuous)
                .strokeBorder(
                    isActive ? preview.accent : preview.cardBorder,
                    lineWidth: isActive ? 2 : preview.cardBorderWidth
                )
        )
    }

    private func miniTag(_ text: String, palette: AppSkinPalette) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(palette.inkSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(palette.cardElevated, in: Capsule())
    }

    private func exportPack(_ pack: ThemePack) {
        do {
            let data = try themeManager.exportPackJSON(pack)
            let safeName = pack.name.replacingOccurrences(of: "/", with: "_")
            let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeName).qtheme.json")
            try data.write(to: tempURL, options: .atomic)
            exportURL = tempURL
        } catch {
            statusBanner = "导出失败：\(error.localizedDescription)"
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            statusBanner = "导入失败：\(error.localizedDescription)"
        case .success(let urls):
            guard let url = urls.first else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                let imported = try themeManager.importPackJSON(data)
                settings.appSkin = imported.baseSkin
                statusBanner = "已导入并启用主题「\(imported.name)」"
            } catch {
                statusBanner = "主题 JSON 解析失败：\(error.localizedDescription)"
            }
        }
    }
}

extension URL: @retroactive Identifiable {
    public var id: String { absoluteString }
}

private struct ShareActivitySheet: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
