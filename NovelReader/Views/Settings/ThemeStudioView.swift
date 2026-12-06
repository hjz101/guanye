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
    @State private var previewingPack: ThemePack?
    @State private var statusBanner: String?
    @State private var exportItem: ShareableURL?
    @State private var packPendingDelete: ThemePack?
    @State private var storageBytes: Int64 = 0
    @State private var currentAlternateIconName: String? = UIApplication.shared.alternateIconName

    init(initialExportURL: URL? = nil, editorPresentation: ThemeEditorPresentation = ThemeEditorPresentation()) {
        _exportItem = State(initialValue: initialExportURL.map { ShareableURL(url: $0) })
        _editorPresentation = State(initialValue: editorPresentation)
    }

    private let galleryColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var activePack: ThemePack {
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

                // 4. Built-in Curated Themes (2-Column Gallery)
                VStack(alignment: .leading, spacing: 10) {
                    sectionHeader(
                        title: "典藏主题",
                        count: ThemePack.builtInPacks.count,
                        trailingHint: "可随时复制改造"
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
        .studyCanvas(palette)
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

    private func openEditor(_ pack: ThemePack) {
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

    // MARK: - Section Header & Banner

    private func sectionHeader(title: String, count: Int?, trailingHint: String?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.bookSerif(size: 16, weight: .semibold))
                    .foregroundStyle(palette.inkPrimary)
                if let count {
                    Text("\(count)")
                        .font(.caption.monospacedDigit().weight(.medium))
                        .foregroundStyle(palette.inkMuted)
                }
            }
            Spacer()
            if let trailingHint {
                Text(trailingHint)
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            }
        }
        .padding(.horizontal, 4)
    }

    private func statusNoticeBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(palette.accent)
            Text(message)
                .font(.caption)
                .foregroundStyle(palette.inkPrimary)
            Spacer()
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    statusBanner = nil
                }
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

    // MARK: - 1. Active Theme Hero Stage

    private var activeThemeHeroCard: some View {
        let pack = activePack
        return HStack(spacing: 14) {
            // Live miniature book-page specimen
            ThemePaperSpecimenView(
                pack: pack,
                colorScheme: colorScheme,
                assetStore: themeManager.assetStore,
                compact: false
            )
            .frame(width: 96, height: 122)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(palette.cardBorder, lineWidth: 0.8)
            )
            .shadow(color: palette.shelfShadow.opacity(0.35), radius: 6, y: 3)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    StudyBadge(text: "当前主题", palette: palette)
                    if themeManager.autoSwitchDayNightPacks {
                        Text(colorScheme == .dark ? "☾ 夜间自动" : "☀︎ 日间自动")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(palette.inkSecondary)
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(pack.name)
                        .font(.bookSerif(size: 20, weight: .bold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)
                    Text(pack.tagline)
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 2)

                HStack(spacing: 8) {
                    Button {
                        if pack.isBuiltIn {
                            cloneAndEdit(pack)
                        } else {
                            openEditor(pack)
                        }
                    } label: {
                        Label(pack.isBuiltIn ? "复制定制" : "定制编辑", systemImage: "slider.horizontal.3")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.primaryButtonFg)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(palette.primaryButtonBg, in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        previewingPack = pack
                    } label: {
                        Label("全屏预览", systemImage: "eye")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(palette.cardElevated, in: Capsule())
                            .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: 0.7))
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 20)
    }

    // MARK: - 2. Compact Appearance Switcher

    private var compactAppearanceBar: some View {
        @Bindable var tm = themeManager
        return HStack(spacing: 10) {
            Text("外观")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkSecondary)

            Picker("外观模式", selection: $tm.appearanceMode) {
                ForEach(AppAppearanceMode.allCases) { mode in
                    Text(mode.shortName).tag(mode)
                }
            }
            .pickerStyle(.segmented)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .studyCard(palette, cornerRadius: 14)
    }

    // MARK: - 3 & 4. Unified 2-Column Visual Gallery Card

    private func galleryCard(for pack: ThemePack) -> some View {
        let isActive = (activePack.id == pack.id)
        let isDayBound = themeManager.autoSwitchDayNightPacks && themeManager.dayPackID == pack.id
        let isNightBound = themeManager.autoSwitchDayNightPacks && themeManager.nightPackID == pack.id
        let packPreviewPalette = AppSkinPalette.palette(for: pack, colorScheme: colorScheme)

        return VStack(alignment: .leading, spacing: 0) {
            // Top visual specimen window (tapping card activates this theme)
            Button {
                activatePack(pack)
            } label: {
                ZStack(alignment: .topTrailing) {
                    ThemePaperSpecimenView(
                        pack: pack,
                        colorScheme: colorScheme,
                        assetStore: themeManager.assetStore,
                        compact: true
                    )
                    .frame(height: 112)
                    .frame(maxWidth: .infinity)
                    .clipped()

                    // Status badges overlay
                    HStack(spacing: 4) {
                        if isDayBound {
                            specimenChip("☀︎", palette: palette)
                        }
                        if isNightBound {
                            specimenChip("☾", palette: palette)
                        }
                        if isActive {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(palette.accent)
                                .background(Circle().fill(palette.cardSurface).padding(2))
                        }
                    }
                    .padding(8)

                    // Bottom-right 3-dot palette signature
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            HStack(spacing: 3) {
                                Circle().fill(packPreviewPalette.accent).frame(width: 8, height: 8)
                                Circle().fill(packPreviewPalette.canvasTop).frame(width: 8, height: 8)
                                    .overlay(Circle().strokeBorder(packPreviewPalette.cardBorder, lineWidth: 0.5))
                                Circle().fill(packPreviewPalette.inkPrimary).frame(width: 8, height: 8)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                            .background(.ultraThinMaterial, in: Capsule())
                        }
                    }
                    .padding(7)
                }
            }
            .buttonStyle(.plain)

            Divider().opacity(0.25)

            // Uniform bottom title & action footer (always uses active study palette so cards stay visually cohesive)
            HStack(spacing: 6) {
                Button {
                    activatePack(pack)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pack.name)
                            .font(.bookSerif(size: 14.5, weight: .semibold))
                            .foregroundStyle(isActive ? palette.accent : palette.inkPrimary)
                            .lineLimit(1)
                        Text(pack.tagline)
                            .font(.system(size: 10.5))
                            .foregroundStyle(palette.inkMuted)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)

                Menu {
                    Button {
                        previewingPack = pack
                    } label: {
                        Label("全屏预览", systemImage: "eye")
                    }

                    if !pack.isBuiltIn {
                        Button {
                            openEditor(pack)
                        } label: {
                            Label("定制编辑", systemImage: "slider.horizontal.3")
                        }
                    }

                    Button {
                        cloneAndEdit(pack)
                    } label: {
                        Label(pack.isBuiltIn ? "复制改造" : "复制副本", systemImage: "doc.on.doc")
                    }

                    Divider()

                    Button {
                        exportPack(pack)
                    } label: {
                        Label("导出 .qtheme 主题包", systemImage: "archivebox")
                    }

                    Button {
                        copyShareCode(pack)
                    } label: {
                        Label("复制轻量主题口令", systemImage: "doc.on.clipboard")
                    }

                    if !pack.isBuiltIn {
                        Divider()
                        Button(role: .destructive) {
                            packPendingDelete = pack
                        } label: {
                            Label("删除主题", systemImage: "trash")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.inkSecondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("更多操作")
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .background(palette.cardSurface)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    isActive ? palette.accent : palette.cardBorder,
                    lineWidth: isActive ? 2 : 0.8
                )
        )
        .shadow(color: palette.shelfShadow.opacity(isActive ? 0.45 : 0.2), radius: isActive ? 7 : 3, y: 2)
        .contextMenu {
            Button {
                previewingPack = pack
            } label: {
                Label("全屏预览", systemImage: "eye")
            }
            if !pack.isBuiltIn {
                Button {
                    openEditor(pack)
                } label: {
                    Label("定制编辑", systemImage: "slider.horizontal.3")
                }
            }
            Button {
                cloneAndEdit(pack)
            } label: {
                Label(pack.isBuiltIn ? "复制改造" : "复制副本", systemImage: "doc.on.doc")
            }
            Button {
                copyShareCode(pack)
            } label: {
                Label("复制轻量主题口令", systemImage: "doc.on.clipboard")
            }
            Button {
                exportPack(pack)
            } label: {
                Label("导出 .qtheme 主题包", systemImage: "archivebox")
            }
            if !pack.isBuiltIn {
                Button(role: .destructive) {
                    packPendingDelete = pack
                } label: {
                    Label("删除主题", systemImage: "trash")
                }
            }
        }
    }

    private func specimenChip(_ text: String, palette: AppSkinPalette) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(palette.inkPrimary)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(.ultraThinMaterial, in: Capsule())
    }

    // MARK: - 5. Secondary Preferences & Maintenance Card

    private var preferencesAndMaintenanceCard: some View {
        @Bindable var tm = themeManager
        return VStack(alignment: .leading, spacing: 14) {
            // Day / Night Auto-Switch
            VStack(alignment: .leading, spacing: 10) {
                Toggle(isOn: $tm.autoSwitchDayNightPacks) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("随日夜自动切换主题")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                        Text("浅色与深色外观分别绑定独立主题，支持按时间段定时切换")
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
                                Text("在设定时段自动切换夜间主题，不依赖系统深色模式")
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

            Divider().opacity(0.3)

            // App Icon Switcher
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("应用桌面图标")
                        .font(.subheadline.weight(.medium))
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
                            VStack(spacing: 5) {
                                Image(option.previewAssetName)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 48, height: 48)
                                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                            .strokeBorder(isSelected ? palette.accent : palette.cardBorder, lineWidth: isSelected ? 2 : 0.7)
                                    )
                                    .shadow(color: palette.shelfShadow.opacity(0.35), radius: 4, y: 2)

                                Text(option.displayName)
                                    .font(.system(size: 10.5, weight: isSelected ? .semibold : .regular))
                                    .foregroundStyle(isSelected ? palette.accent : palette.inkSecondary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Divider().opacity(0.3)

            // Storage & Orphan Asset Cleanup
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("本地主题素材存储")
                        .font(.subheadline.weight(.medium))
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
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18)
    }

    // MARK: - App Icon Option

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

    // MARK: - Helpers & Actions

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

    private func activatePack(_ pack: ThemePack) {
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
    }

    private func createCustomPackFromActive() {
        do {
            let created = try themeManager.duplicatePack(
                activePack,
                name: "我的书房主题 \(themeManager.customPacks.count + 1)"
            )
            settings.appSkin = created.baseSkin
            storageBytes = themeManager.assetStorageBytes()
            openEditor(created)
        } catch {
            statusBanner = error.localizedDescription
        }
    }

    private func cloneAndEdit(_ pack: ThemePack) {
        do {
            let cloned = try themeManager.duplicatePack(pack)
            settings.appSkin = cloned.baseSkin
            storageBytes = themeManager.assetStorageBytes()
            openEditor(cloned)
        } catch {
            statusBanner = error.localizedDescription
        }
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
            statusBanner = "已复制「\(pack.name)」主题口令到剪贴板"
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
            if let preset = imported.typographyPreset {
                settings.applyTypographyPreset(preset)
            }
            statusBanner = "已导入并启用主题「\(imported.name)」"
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
                if let preset = imported.typographyPreset {
                    settings.applyTypographyPreset(preset)
                }
                storageBytes = themeManager.assetStorageBytes()
                statusBanner = "已导入并启用主题包「\(imported.name)」"
            } catch {
                statusBanner = "主题包解析失败：\(error.localizedDescription)"
            }
        }
    }
}

// MARK: - Miniature Paper & Title Specimen Thumbnail

/// Visual book-page thumbnail showing a theme pack's actual paper color, texture,
/// vector backdrop artwork, wallpaper, chapter title decoration, and ink contrast.
private struct ThemePaperSpecimenView: View {
    let pack: ThemePack
    let colorScheme: ColorScheme
    let assetStore: ThemeAssetStore
    let compact: Bool

    private var isDark: Bool { colorScheme == .dark }

    private var previewPalette: AppSkinPalette {
        AppSkinPalette.palette(for: pack, colorScheme: colorScheme)
    }

    private var paperBackground: Color {
        if let pair = pack.readerPaper.resolvedPaperHexPair(isDark: isDark),
           let ui = UIColor(hexString: pair.backgroundHex) {
            return Color(uiColor: ui)
        }
        return previewPalette.canvasTop
    }

    private var paperInk: Color {
        if let pair = pack.readerPaper.resolvedPaperHexPair(isDark: isDark),
           let ui = UIColor(hexString: pair.textHex) {
            return Color(uiColor: ui)
        }
        return previewPalette.inkPrimary
    }

    private var titleColor: Color {
        pack.chapterTitle.colorHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) } ?? paperInk
    }

    var body: some View {
        let accent = previewPalette.accent
        let bgFilename = pack.readerPaper.resolvedBackgroundImageFilename(isDark: isDark)
            ?? pack.chrome.backgroundImageFilename

        ZStack {
            paperBackground

            if let img = assetStore.image(named: bgFilename) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .opacity(1.0 - min(max(pack.readerPaper.backgroundOverlayOpacity * 0.65, 0.12), 0.72))
            }

            if pack.readerPaper.texture != .none {
                ProceduralPaperTextureView(
                    texture: pack.readerPaper.texture,
                    intensity: pack.readerPaper.textureIntensity,
                    isDark: isDark
                )
            }

            if pack.readerPaper.backdropArtwork != .none {
                ReaderBackdropArtworkView(
                    artwork: pack.readerPaper.backdropArtwork,
                    accentColor: accent,
                    inkColor: paperInk,
                    isDark: isDark
                )
            }

            VStack(alignment: pack.chapterTitle.alignment == .center ? .center : .leading, spacing: compact ? 5 : 6) {
                // Miniature chapter title with decoration
                VStack(alignment: pack.chapterTitle.alignment == .center ? .center : .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        if pack.chapterTitle.decoration == .cinnabarStamp {
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(accent)
                                .frame(width: 2.5, height: compact ? 11 : 13)
                        }
                        Text("第一章 暮色")
                            .font(.bookSerif(size: compact ? 11.5 : 12.5, weight: pack.chapterTitle.isBold ? .bold : .regular))
                            .foregroundStyle(titleColor)
                            .lineLimit(1)
                    }

                    switch pack.chapterTitle.decoration {
                    case .thinLine:
                        Rectangle().fill(accent.opacity(0.6)).frame(width: 44, height: 1)
                    case .doubleBookLine:
                        VStack(spacing: 1.5) {
                            Rectangle().fill(accent.opacity(0.6)).frame(width: 58, height: 1)
                            Rectangle().fill(accent.opacity(0.3)).frame(width: 58, height: 0.6)
                        }
                    case .diamondOrnament:
                        HStack(spacing: 4) {
                            Rectangle().fill(accent.opacity(0.45)).frame(width: 18, height: 0.8)
                            Rectangle().fill(accent.opacity(0.85)).frame(width: 3.5, height: 3.5).rotationEffect(.degrees(45))
                            Rectangle().fill(accent.opacity(0.45)).frame(width: 18, height: 0.8)
                        }
                    default:
                        EmptyView()
                    }
                }
                .padding(.horizontal, pack.chapterTitle.decoration == .bannerTint ? 6 : 0)
                .padding(.vertical, pack.chapterTitle.decoration == .bannerTint ? 3 : 0)
                .background(
                    pack.chapterTitle.decoration == .bannerTint ? accent.opacity(isDark ? 0.2 : 0.12) : .clear,
                    in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                )

                // Crisp prose sample + comment bubble hint
                VStack(alignment: .leading, spacing: 3.5) {
                    Text("立秋后的长安城，")
                        .font(.bookSerif(size: compact ? 9.5 : 10, weight: .regular))
                        .foregroundStyle(paperInk.opacity(0.85))
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        Text("灯笼亮了，书页微暖。")
                            .font(.bookSerif(size: compact ? 9.5 : 10, weight: .regular))
                            .foregroundStyle(
                                pack.readerPaper.dialogueColorHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) }
                                    ?? paperInk.opacity(0.72)
                            )
                            .lineLimit(1)

                        Text(pack.commentStyle.bubbleStyle == .brackets ? "〔12〕" : "12")
                            .font(.system(size: 7.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(accent)
                            .padding(.horizontal, pack.commentStyle.bubbleStyle == .brackets ? 0 : 4)
                            .padding(.vertical, 1)
                            .background(
                                pack.commentStyle.bubbleStyle == .capsule || pack.commentStyle.bubbleStyle == .stamp
                                    ? accent.opacity(0.14)
                                    : .clear,
                                in: RoundedRectangle(cornerRadius: pack.commentStyle.bubbleStyle == .stamp ? 2.5 : 5)
                            )
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Spacer(minLength: 0)
            }
            .padding(compact ? 11 : 10)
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
