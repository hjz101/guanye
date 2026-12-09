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

    enum ThemeTargetScope: String, CaseIterable, Identifiable {
        case global = "全局界面"
        case reader = "阅读专属"
        var id: String { rawValue }
    }

    @State private var editorPresentation: ThemeEditorPresentation
    @State var selectedScope: ThemeTargetScope = .global
    @State var previewingPack: ThemePack?
    @State var statusBanner: String?
    @State var exportItem: ShareableURL?
    @State var packPendingDelete: ThemePack?
    @State var storageBytes: Int64 = 0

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

    var activeGlobalPack: ThemePack {
        themeManager.effectivePack(for: colorScheme)
    }

    var activeReaderPack: ThemePack {
        themeManager.effectiveReaderPack(for: colorScheme)
    }

    var focusedPack: ThemePack {
        selectedScope == .global ? activeGlobalPack : activeReaderPack
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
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

                // 1. Scope Switcher: Global App Theme vs Independent Reader Theme
                scopeSelectorBar

                // 2. Focused Active Theme Stage (Live Native Liquid Glass Preview)
                activeThemeHeroCard

                // 3. Compact Appearance Mode Strip (System / Light / Dark)
                compactAppearanceBar

                // 4. My Custom Themes (2-Column Gallery)
                if !themeManager.customPacks.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        sectionHeader(
                            title: "我的主题",
                            count: themeManager.customPacks.count,
                            trailingHint: selectedScope == .global ? "点按设为全局 · ⋯ 管理" : "点按设为阅读主题 · ⋯ 管理"
                        )

                        LazyVGrid(columns: galleryColumns, spacing: 12) {
                            ForEach(themeManager.customPacks) { pack in
                                galleryCard(for: pack)
                            }
                        }
                    }
                }

                // 5. Official Built-in Themes (2-Column Gallery)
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

                // 6. Single Level-2 Hub Row: Day/Night Schedule, App Icon & Asset Maintenance
                NavigationLink {
                    ThemePreferencesMaintenanceView(storageBytes: $storageBytes)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(palette.accent)
                            .frame(width: 36, height: 36)
                            .background(palette.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 11, style: .continuous))

                        VStack(alignment: .leading, spacing: 2) {
                            Text("外观偏好、定时与素材维护")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                            Text(maintenanceSummarySubtitle)
                                .font(.caption)
                                .foregroundStyle(palette.inkMuted)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 8)

                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkMuted)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .frame(minHeight: 56)
                    .studyCard(palette, cornerRadius: 18)
                }
                .buttonStyle(.plain)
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
                        createCustomPackFromFocused()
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
        .sheet(item: $editorPresentation.pack, onDismiss: {
            finishEditing()
        }) { pack in
            NavigationStack {
                if let session = editorPresentation.session {
                    ThemeEditorView(
                        pack: pack,
                        session: session,
                        initialSection: selectedScope == .reader ? .paper : .chrome
                    )
                }
            }
            .presentationDragIndicator(.visible)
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
        let controller = UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in
            Task { @MainActor in context.coordinator.finish(updatePresentation: true) }
        }
        return controller
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}

    static func dismantleUIViewController(_ controller: UIActivityViewController, coordinator: Coordinator) {
        coordinator.finish(updatePresentation: false)
    }
}
