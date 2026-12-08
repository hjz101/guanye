import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ThemeStudioView: View {
    @Environment(\.colorScheme) var colorScheme
    @Environment(ReaderSettingsStore.self) var settings
    @Environment(ThemeManager.self) var themeManager

    struct ShareableURL: Identifiable, Equatable {
        let id = UUID()
        let url: URL
    }

    @State private var editorPresentation: ThemeEditorPresentation
    @State var previewingPack: ThemePack?
    @State var statusBanner: String?
    @State var exportItem: ShareableURL?
    @State var packPendingDelete: ThemePack?
    @State var storageBytes: Int64 = 0
    @State var currentAlternateIconName: String? = UIApplication.shared.alternateIconName

    init(initialExportURL: URL? = nil, editorPresentation: ThemeEditorPresentation = ThemeEditorPresentation()) {
        _exportItem = State(initialValue: initialExportURL.map { ShareableURL(url: $0) })
        _editorPresentation = State(initialValue: editorPresentation)
    }

    private let galleryColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var activePack: ThemePack {
        themeManager.effectivePack(for: colorScheme)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let statusBanner {
                    statusNoticeBanner(statusBanner)
                }

                if let warning = themeManager.storageError ?? themeManager.storageWarning {
                    Label(warning, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(palette.inkPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .studyCard(palette, cornerRadius: 14)
                }

                // 1. Active Theme Hero Stage
                activeThemeHeroCard

                // 2. Compact Appearance Mode Bar
                compactAppearanceBar

                // 3. My Custom Themes (2-Column Gallery)
                if !themeManager.customPacks.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        sectionHeader(
                            title: "我的主题",
                            count: themeManager.customPacks.count,
                            trailingHint: "点按切换 · 长按或点 ⋯ 管理"
                        )

                        LazyVGrid(columns: galleryColumns, spacing: 12) {
                            ForEach(themeManager.customPacks) { pack in
                                galleryCard(for: pack)
                            }
                        }
                    }
                }

                // 4. Built-in Official Liquid Glass Themes (2-Column Gallery)
                VStack(alignment: .leading, spacing: 10) {
                    sectionHeader(
                        title: "官方主题",
                        count: ThemePack.builtInPacks.count,
                        trailingHint: "原生液态玻璃 · 可复制定制"
                    )

                    LazyVGrid(columns: galleryColumns, spacing: 12) {
                        ForEach(ThemePack.builtInPacks) { pack in
                            galleryCard(for: pack)
                        }
                    }
                }

                // 5. Secondary Preferences (Day/Night Schedule, App Icon, Storage)
                VStack(alignment: .leading, spacing: 10) {
                    sectionHeader(title: "外观偏好与维护", count: nil, trailingHint: nil)
                    preferencesAndMaintenanceCard
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 32)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("主题工坊")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        createCustomPackFromActive()
                    } label: {
                        Label("基于当前主题新建", systemImage: "plus.circle")
                    }

                    Divider()

                    Button {
                        SystemFilePicker.present(contentTypes: [.item], allowsMultipleSelection: false) { urls in
                            handleImport(.success(urls))
                        }
                    } label: {
                        Label("导入 .qtheme / JSON 文件", systemImage: "square.and.arrow.down")
                    }

                    Button {
                        importFromClipboardCode()
                    } label: {
                        Label("粘贴主题口令 / JSON", systemImage: "doc.on.clipboard")
                    }
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(palette.accent)
                }
                .accessibilityLabel("新建或导入主题")
            }
        }
        .hidesMainDock()
        .onAppear {
            storageBytes = themeManager.assetStorageBytes()
        }
        .navigationDestination(item: $editorPresentation.pack) { pack in
            if let session = editorPresentation.session {
                ThemeEditorView(pack: pack, session: session)
            }
        }
        .onChange(of: editorPresentation.pack?.id) { _, id in
            if id == nil { finishEditing() }
        }
        .fullScreenCover(item: $previewingPack) { pack in
            ThemeFullscreenReaderPreview(
                pack: pack,
                initialIsDark: colorScheme == .dark
            )
        }
        .sheet(item: $exportItem) { item in
            ShareActivitySheet(activityItems: [item.url]) {
                if exportItem?.id == item.id { exportItem = nil }
            }
        }
        .onChange(of: exportItem) { previous, current in
            if let previous, previous.id != current?.id {
                ThemeArchiveService.cleanupExportedArchive(at: previous.url)
            }
        }
        .alert(
            "删除自定义主题？",
            isPresented: Binding(
                get: { packPendingDelete != nil },
                set: { if !$0 { packPendingDelete = nil } }
            ),
            presenting: packPendingDelete
        ) { target in
            Button("删除", role: .destructive) {
                if themeManager.deletePack(target.id) {
                    storageBytes = themeManager.assetStorageBytes()
                    statusBanner = "已删除主题「\(target.name)」"
                } else {
                    statusBanner = themeManager.storageError
                }
                packPendingDelete = nil
            }
            Button("取消", role: .cancel) {
                packPendingDelete = nil
            }
        } message: { target in
            Text("「\(target.name)」及其专属壁纸、自定义图标将被永久移除，无法撤销。")
        }
    }

    // MARK: - Editing Session Lifecycle

    func openEditor(_ pack: ThemePack) {
        editorPresentation.open(pack)
    }

    private func finishEditing() {
        guard let session = editorPresentation.session else { return }
        if editorPresentation.finish(using: themeManager) {
            statusBanner = nil
            if themeManager.activePackID == session.draft.id {
                settings.appSkin = session.draft.baseSkin
            }
        } else {
            statusBanner = themeManager.storageError
        }
        storageBytes = themeManager.assetStorageBytes()
    }

}

struct ShareActivitySheet: UIViewControllerRepresentable {
    let activityItems: [Any]
    let onComplete: () -> Void

    @MainActor final class Coordinator {
        let urls: [URL]
        let onComplete: () -> Void
        private var finished = false

        init(urls: [URL], onComplete: @escaping () -> Void) {
            self.urls = urls
            self.onComplete = onComplete
        }

        func finish(updatePresentation: Bool) {
            guard !finished else { return }
            finished = true
            for url in urls { ThemeArchiveService.cleanupExportedArchive(at: url) }
            if updatePresentation { onComplete() }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(urls: activityItems.compactMap { $0 as? URL }, onComplete: onComplete)
    }

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let vc = UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
        let coordinator = context.coordinator
        vc.completionWithItemsHandler = { _, _, _, _ in coordinator.finish(updatePresentation: true) }
        return vc
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}

    static func dismantleUIViewController(_ controller: UIActivityViewController, coordinator: Coordinator) {
        controller.completionWithItemsHandler = nil
        coordinator.finish(updatePresentation: false)
    }
}
