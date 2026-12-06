import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ThemeStudioView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager

    private struct ShareableURL: Identifiable, Equatable {
        let id = UUID()
        let url: URL
    }

    @State private var editorPresentation: ThemeEditorPresentation
    @State private var statusBanner: String?
    @State private var exportItem: ShareableURL?
    @State private var packPendingDelete: ThemePack?
    @State private var storageBytes: Int64 = 0
    @State private var currentAlternateIconName: String? = UIApplication.shared.alternateIconName

    init(initialExportURL: URL? = nil, editorPresentation: ThemeEditorPresentation = ThemeEditorPresentation()) {
        _exportItem = State(initialValue: initialExportURL.map { ShareableURL(url: $0) })
        _editorPresentation = State(initialValue: editorPresentation)
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // 1. Appearance Mode & Day/Night Auto-Switch Card
                appearanceAndScheduleCard

                // 1b. Alternate App Icon Picker Card
                appIconSwitcherCard

                // 2. Primary Action Strip (New / Import Archive / Paste Share Code)
                VStack(spacing: 10) {
                    Button {
                        let basePack = themeManager.effectivePack(for: colorScheme)
                        do {
                            let created = try themeManager.duplicatePack(basePack, name: "我的书房主题 \(themeManager.customPacks.count + 1)")
                            settings.appSkin = created.baseSkin
                            openEditor(created)
                        } catch { statusBanner = error.localizedDescription }
                    } label: {
                        Label("新建自定义主题", systemImage: "plus")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))

                    HStack(spacing: 10) {
                        Button {
                            SystemFilePicker.present(contentTypes: [.item], allowsMultipleSelection: false) { urls in
                                handleImport(.success(urls))
                            }
                        } label: {
                            Label("导入 .qtheme", systemImage: "square.and.arrow.down")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.inkPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .studyCard(palette, cornerRadius: 999)
                        }
                        .buttonStyle(.plain)

                        Button {
                            importFromClipboardCode()
                        } label: {
                            Label("粘贴主题口令", systemImage: "doc.on.clipboard")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.inkPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .studyCard(palette, cornerRadius: 999)
                        }
                        .buttonStyle(.plain)
                    }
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

                if let warning = themeManager.storageError ?? themeManager.storageWarning {
                    Label(warning, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(palette.inkPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .studyCard(palette, cornerRadius: 14)
                }

                // 3. Custom Theme Packs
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

                // 4. Built-in Curated Packs (Cloneable)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("内置典藏主题（\(ThemePack.builtInPacks.count)）")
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

                // 5. Theme Asset Storage & Garbage Collection Footer
                storageMaintenanceCard
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 32)
        }
        .studyCanvas(palette)
        .navigationTitle("主题工坊")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .onAppear {
            storageBytes = themeManager.assetStorageBytes()
        }
        .navigationDestination(item: $editorPresentation.pack) { pack in
            if let session = editorPresentation.session { ThemeEditorView(pack: pack, session: session) }
        }
        .onChange(of: editorPresentation.pack?.id) { _, id in
            if id == nil { finishEditing() }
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

    private func openEditor(_ pack: ThemePack) {
        editorPresentation.open(pack)
    }

    private func finishEditing() {
        guard let session = editorPresentation.session else { return }
        if editorPresentation.finish(using: themeManager) {
            statusBanner = nil
            if themeManager.activePackID == session.draft.id { settings.appSkin = session.draft.baseSkin }
        } else {
            statusBanner = themeManager.storageError
        }
        storageBytes = themeManager.assetStorageBytes()
    }

    // MARK: - Appearance & Day/Night Auto-Switch Card

    private var appearanceAndScheduleCard: some View {
        @Bindable var tm = themeManager
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("外观模式与日夜联动")
                    .font(.bookSerif(size: 15, weight: .semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text(themeManager.appearanceMode.displayName)
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            }

            Picker("外观模式", selection: $tm.appearanceMode) {
                ForEach(AppAppearanceMode.allCases) { mode in
                    Text(mode.shortName).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            Divider().opacity(0.3)

            Toggle(isOn: $tm.autoSwitchDayNightPacks) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("随日夜自动切换主题")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                    Text("浅色与深色外观分别绑定独立主题包")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
            }
            .tint(palette.accent)

            if themeManager.autoSwitchDayNightPacks {
                VStack(spacing: 8) {
                    HStack {
                        Label("日间主题", systemImage: "sun.max.fill")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.inkSecondary)
                        Spacer()
                        Picker("日间主题", selection: $tm.dayPackID) {
                            ForEach(themeManager.allPacks) { pack in
                                Text(pack.name).tag(pack.id)
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(palette.accent)
                    }

                    Divider().opacity(0.25)

                    HStack {
                        Label("夜间主题", systemImage: "moon.stars.fill")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.inkSecondary)
                        Spacer()
                        Picker("夜间主题", selection: $tm.nightPackID) {
                            ForEach(themeManager.allPacks) { pack in
                                Text(pack.name).tag(pack.id)
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(palette.accent)
                    }

                    Divider().opacity(0.25)

                    Toggle(isOn: $tm.useScheduledDayNight) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("按时间段定时切换")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                            Text("在设定夜间时段自动切换夜间主题，无需依赖系统外观")
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                        }
                    }
                    .tint(palette.accent)
                    .onChange(of: themeManager.useScheduledDayNight) { _, _ in
                        themeManager.refreshScheduleTick()
                    }

                    if themeManager.useScheduledDayNight {
                        HStack(spacing: 12) {
                            DatePicker(
                                "夜间开始",
                                selection: minutesBinding(
                                    get: { themeManager.nightStartMinutes },
                                    set: {
                                        themeManager.nightStartMinutes = $0
                                        themeManager.refreshScheduleTick()
                                    }
                                ),
                                displayedComponents: .hourAndMinute
                            )
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)

                            DatePicker(
                                "日间恢复",
                                selection: minutesBinding(
                                    get: { themeManager.nightEndMinutes },
                                    set: {
                                        themeManager.nightEndMinutes = $0
                                        themeManager.refreshScheduleTick()
                                    }
                                ),
                                displayedComponents: .hourAndMinute
                            )
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)
                        }
                        .tint(palette.accent)
                    }
                }
                .padding(10)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .padding(14)
        .studyCard(palette)
    }

    private func minutesBinding(get: @escaping () -> Int, set: @escaping (Int) -> Void) -> Binding<Date> {
        Binding<Date>(
            get: {
                let mins = get()
                var comps = Calendar.current.dateComponents([.year, .month, .day], from: .now)
                comps.hour = mins / 60
                comps.minute = mins % 60
                return Calendar.current.date(from: comps) ?? .now
            },
            set: { newDate in
                let comps = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                let total = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
                set(total)
            }
        )
    }

    // MARK: - Alternate App Icon Switcher

    private enum AppIconOption: String, CaseIterable, Identifiable {
        case primary
        case linen = "AppIconLinen"
        case walnut = "AppIconWalnut"
        case celadon = "AppIconCeladon"

        var id: String { rawValue }

        var alternateIconName: String? {
            self == .primary ? nil : rawValue
        }

        var displayName: String {
            switch self {
            case .primary: return "默认观页"
            case .linen: return "暖麻宣纸"
            case .walnut: return "深夜胡桃"
            case .celadon: return "青瓷竹韵"
            }
        }

        var previewAssetName: String {
            switch self {
            case .primary: return "IconPreviewDefault"
            case .linen: return "IconPreviewLinen"
            case .walnut: return "IconPreviewWalnut"
            case .celadon: return "IconPreviewCeladon"
            }
        }
    }

    private var appIconSwitcherCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("应用桌面图标")
                    .font(.bookSerif(size: 15, weight: .semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text("与书房皮肤呼应")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            }

            HStack(spacing: 10) {
                ForEach(AppIconOption.allCases) { option in
                    let isSelected = (currentAlternateIconName == option.alternateIconName)
                    Button {
                        switchAppIcon(to: option)
                    } label: {
                        VStack(spacing: 6) {
                            Image(option.previewAssetName)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 54, height: 54)
                                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                                        .strokeBorder(isSelected ? palette.accent : palette.cardBorder, lineWidth: isSelected ? 2.2 : 0.7)
                                )
                                .shadow(color: palette.shelfShadow.opacity(0.45), radius: 5, y: 2)

                            Text(option.displayName)
                                .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                                .foregroundStyle(isSelected ? palette.accent : palette.inkPrimary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .studyCard(palette)
    }

    private func switchAppIcon(to option: AppIconOption) {
        guard UIApplication.shared.supportsAlternateIcons else {
            statusBanner = "当前设备不支持更换桌面图标"
            return
        }
        UIApplication.shared.setAlternateIconName(option.alternateIconName) { error in
            Task { @MainActor in
                if let error {
                    statusBanner = "图标切换失败：\(error.localizedDescription)"
                } else {
                    currentAlternateIconName = option.alternateIconName
                    statusBanner = "桌面图标已切换为「\(option.displayName)」"
                }
            }
        }
    }

    // MARK: - Theme Pack Card

    private func themePackCard(_ pack: ThemePack) -> some View {
        let preview = AppSkinPalette.palette(for: pack, colorScheme: colorScheme)
        let currentEffectiveID = themeManager.effectivePack(for: colorScheme).id
        let isActive = (currentEffectiveID == pack.id)
        let isDayBound = themeManager.autoSwitchDayNightPacks && themeManager.dayPackID == pack.id
        let isNightBound = themeManager.autoSwitchDayNightPacks && themeManager.nightPackID == pack.id

        return VStack(alignment: .leading, spacing: 12) {
            // Tap body to activate
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    if themeManager.autoSwitchDayNightPacks {
                        if colorScheme == .dark {
                            themeManager.nightPackID = pack.id
                        } else {
                            themeManager.dayPackID = pack.id
                        }
                    }
                    themeManager.selectPack(pack.id)
                    settings.appSkin = pack.baseSkin
                    if pack.readerPaper.linkPaperColors {
                        settings.followThemePaperColors = true
                    }
                    if let preset = pack.typographyPreset {
                        settings.applyTypographyPreset(preset)
                    }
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
                                if isDayBound {
                                    miniTag("☀︎ 日", palette: preview)
                                }
                                if isNightBound {
                                    miniTag("☾ 夜", palette: preview)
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
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            if pack.readerPaper.linkPaperColors {
                                miniTag("联动纸色", palette: preview)
                            }
                            if pack.readerPaper.texture != .none {
                                miniTag(pack.readerPaper.texture.displayName, palette: preview)
                            }
                            miniTag("标题：\(pack.chapterTitle.decoration.displayName)", palette: preview)
                            miniTag("气泡：\(pack.commentStyle.bubbleStyle.displayName)", palette: preview)
                            if !pack.iconOverrides.isEmpty {
                                miniTag("\(pack.iconOverrides.count) 图标", palette: preview)
                            }
                            if pack.chrome.backgroundImageFilename != nil
                                || pack.readerPaper.backgroundImageFilename != nil
                                || pack.readerPaper.darkBackgroundImageFilename != nil {
                                miniTag("壁纸", palette: preview)
                            }
                            if pack.typographyPreset != nil {
                                miniTag("绑定排版", palette: preview)
                            }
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
                        openEditor(pack)
                    } label: {
                        Label("定制编辑", systemImage: "slider.horizontal.3")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(preview.accent)
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    do {
                        let cloned = try themeManager.duplicatePack(pack)
                        settings.appSkin = cloned.baseSkin
                        if cloned.readerPaper.linkPaperColors {
                            settings.followThemePaperColors = true
                        }
                        storageBytes = themeManager.assetStorageBytes()
                        openEditor(cloned)
                    } catch { statusBanner = error.localizedDescription }
                } label: {
                    Label(pack.isBuiltIn ? "复制改造" : "复制副本", systemImage: "doc.on.doc")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(preview.inkSecondary)
                }
                .buttonStyle(.plain)

                Menu {
                    Button {
                        exportPack(pack)
                    } label: {
                        Label("导出 .qtheme 完整主题包（含壁纸/图标）", systemImage: "archivebox")
                    }
                    Button {
                        copyShareCode(pack)
                    } label: {
                        Label("复制轻量主题口令（不含图片）", systemImage: "doc.on.clipboard")
                    }
                } label: {
                    Label("分享导出", systemImage: "square.and.arrow.up")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(preview.inkSecondary)
                }

                Spacer()

                if !pack.isBuiltIn {
                    Button(role: .destructive) {
                        packPendingDelete = pack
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

    private var storageMaintenanceCard: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("主题本地素材存储")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Text("壁纸与自定义图标共占用 \(ByteCountFormatter.string(fromByteCount: storageBytes, countStyle: .file))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(palette.inkMuted)
            }
            Spacer()
            Button("清理冗余") {
                let removed = themeManager.pruneUnreferencedAssets()
                storageBytes = themeManager.assetStorageBytes()
                statusBanner = removed > 0
                    ? "已清理 \(removed) 个未被引用的冗余图片文件"
                    : "当前无冗余主题素材文件"
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(palette.accent)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(palette.accent.opacity(0.10), in: Capsule())
            .buttonStyle(.plain)
        }
        .padding(14)
        .studyCard(palette)
    }

    private func miniTag(_ text: String, palette: AppSkinPalette) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(palette.inkSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(palette.cardElevated, in: Capsule())
    }

    // MARK: - Actions

    private func exportPack(_ pack: ThemePack) {
        do {
            exportItem = ShareableURL(url: try themeManager.exportPackArchive(pack))
        } catch {
            statusBanner = "导出失败：\(error.localizedDescription)"
        }
    }

    private func copyShareCode(_ pack: ThemePack) {
        do {
            let code = try themeManager.exportShareCode(pack)
            UIPasteboard.general.string = code
            statusBanner = "已复制「\(pack.name)」主题口令到剪贴板，可直接发送给好友"
        } catch {
            statusBanner = "生成口令失败：\(error.localizedDescription)"
        }
    }

    private func importFromClipboardCode() {
        let raw = UIPasteboard.general.string ?? ""
        do {
            let imported = try themeManager.importShareCode(raw)
            settings.appSkin = imported.baseSkin
            if imported.readerPaper.linkPaperColors {
                settings.followThemePaperColors = true
            }
            statusBanner = "已通过口令导入并启用主题「\(imported.name)」"
        } catch {
            statusBanner = error.localizedDescription
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            statusBanner = "导入失败：\(error.localizedDescription)"
        case .success(let urls):
            guard let url = urls.first else { return }
            do {
                let imported = try themeManager.importPackArchive(from: url)
                settings.appSkin = imported.baseSkin
                if imported.readerPaper.linkPaperColors {
                    settings.followThemePaperColors = true
                }
                storageBytes = themeManager.assetStorageBytes()
                statusBanner = "已导入并启用主题包「\(imported.name)」"
            } catch {
                statusBanner = "主题包解析失败：\(error.localizedDescription)"
            }
        }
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
