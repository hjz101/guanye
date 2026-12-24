import SwiftUI

/// Leaflow-inspired 4-column compact theme switcher with dual Day/Night independent theme slots,
/// reader theme binding, search, and long-press actions.
struct ThemeSwitcherGridView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager

    let onOpenCanvas: (ThemePack) -> Void
    let onCreateFromWallpaper: () -> Void
    let onImportFiles: () -> Void
    let onExportPack: (ThemePack) -> Void
    let onExportPreset: (ThemePack) -> Void
    let onDeletePack: (ThemePack) -> Void

    @State private var searchText = ""
    @State private var editingDarkSlot = false
    @State private var isManaging = false
    @State private var packPendingDelete: ThemePack?
    @State private var statusBanner: String?

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var orderedPacks: [ThemePack] {
        let combined = themeManager.customPacks + ThemePack.builtInPacks
        let pinned = combined.filter { themeManager.isPackPinned($0.id) }
        let rest = combined.filter { !themeManager.isPackPinned($0.id) }
        let all = pinned + rest
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return all }
        return all.filter {
            $0.name.localizedCaseInsensitiveContains(q) || $0.tagline.localizedCaseInsensitiveContains(q)
        }
    }

    private var activeSlotPackID: String {
        if themeManager.autoSwitchDayNightPacks {
            return editingDarkSlot ? themeManager.nightPackID : themeManager.dayPackID
        }
        return themeManager.activePackID
    }

    private var previewDark: Bool {
        themeManager.autoSwitchDayNightPacks ? editingDarkSlot : (colorScheme == .dark)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let statusBanner {
                    Text(statusBanner)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.accent)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .groupedStudyCard(palette)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                if themeManager.autoSwitchDayNightPacks {
                    Picker("编辑槽位", selection: $editingDarkSlot) {
                        Text("☀️ 亮色主题").tag(false)
                        Text("🌙 深色主题").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }

                swatchGridCard
                switchingBehaviorCard
                readerBindingCard
            }
            .animation(AppMotion.snappy, value: statusBanner)
            .animation(AppMotion.snappy, value: themeManager.autoSwitchDayNightPacks)
            .animation(AppMotion.gentle, value: editingDarkSlot)
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
        .groupedStudyCanvas(palette)
        .searchable(text: $searchText, prompt: "搜索主题名称或风格")
        .navigationTitle("主题切换")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !themeManager.customPacks.isEmpty {
                    Button(isManaging ? "完成" : "管理") {
                        withAnimation(AppMotion.snappy) {
                            isManaging.toggle()
                        }
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.accent)
                }

                Menu {
                    Button("从照片提取主题", systemImage: "photo.badge.plus", action: onCreateFromWallpaper)
                    Button("导入主题文件 (.qtheme / .red / .qitheme)", systemImage: "square.and.arrow.down", action: onImportFiles)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.accent)
                }
            }
        }
        .confirmationDialog(
            "删除主题「\(packPendingDelete?.name ?? "")」",
            isPresented: Binding(
                get: { packPendingDelete != nil },
                set: { if !$0 { packPendingDelete = nil } }
            ),
            titleVisibility: .visible,
            presenting: packPendingDelete
        ) { pack in
            let assetCount = themeManager.associatedAssetsSummary(for: pack).totalCount
            if assetCount > 0 {
                Button("仅删除主题（保留 \(assetCount) 项素材）") {
                    performDelete(pack, deleteImportedAssets: false, assetCount: assetCount)
                }
                Button("删除主题并清理 \(assetCount) 项素材", role: .destructive) {
                    performDelete(pack, deleteImportedAssets: true, assetCount: assetCount)
                }
            } else {
                Button("删除主题", role: .destructive) {
                    performDelete(pack, deleteImportedAssets: false, assetCount: 0)
                }
            }
            Button("取消", role: .cancel) { packPendingDelete = nil }
        } message: { pack in
            let assetCount = themeManager.associatedAssetsSummary(for: pack).totalCount
            if assetCount > 0 {
                Text("主题「\(pack.name)」关联了 \(assetCount) 项导入素材（壁纸、图标、样式或动效）。可选择是否一并删除；被其他主题引用的素材会自动保留。")
            } else {
                Text("主题「\(pack.name)」将被永久移除。")
            }
        }
        .onAppear {
            editingDarkSlot = (colorScheme == .dark)
        }
    }

    private func performDelete(_ pack: ThemePack, deleteImportedAssets: Bool, assetCount: Int) {
        if themeManager.deletePack(pack.id, deleteImportedAssets: deleteImportedAssets) {
            if deleteImportedAssets && assetCount > 0 {
                statusBanner = "已删除主题「\(pack.name)」并清理 \(assetCount) 项关联素材"
            } else {
                statusBanner = "已删除主题「\(pack.name)」"
            }
            onDeletePack(pack)
            if themeManager.customPacks.isEmpty {
                isManaging = false
            }
        } else {
            statusBanner = themeManager.storageError ?? "删除主题失败"
        }
        packPendingDelete = nil
    }

    private var swatchGridCard: some View {
        let cols = [GridItem(.adaptive(minimum: 82, maximum: 118), spacing: 12)]
        return VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: cols, spacing: 14) {
                ForEach(orderedPacks) { pack in
                    swatchTile(pack)
                }

                if searchText.isEmpty {
                    Button(action: onCreateFromWallpaper) {
                        VStack(spacing: 6) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(palette.accent.opacity(0.10))
                                    .frame(height: 50)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(palette.accent.opacity(0.32), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                                    )
                                Image(systemName: "plus")
                                    .font(.title3.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                            }
                            Text("新建")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(palette.inkSecondary)
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }

            Text("轻点卡片切换主题 · 长按可画布直改、置顶、导出或删除")
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .padding(14)
        .groupedStudyCard(palette)
    }

    private func swatchTile(_ pack: ThemePack) -> some View {
        let isSelected = (activeSlotPackID == pack.id)
        let tilePalette = AppSkinPalette.lightweightSwatchColors(for: pack, isDark: previewDark)
        let isReaderBound = (themeManager.readerPackID == pack.id)
        let isPinned = themeManager.isPackPinned(pack.id)

        return Button {
            if isManaging && !pack.isBuiltIn {
                packPendingDelete = pack
            } else {
                selectPack(pack)
            }
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [tilePalette.canvasTop, tilePalette.cardSurface],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(height: 50)

                    HStack(spacing: 6) {
                        Circle()
                            .fill(tilePalette.accent)
                            .frame(width: 12, height: 12)
                        VStack(alignment: .leading, spacing: 4) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(tilePalette.inkPrimary.opacity(0.85))
                                .frame(width: 30, height: 3)
                            RoundedRectangle(cornerRadius: 2)
                                .fill(tilePalette.inkSecondary.opacity(0.65))
                                .frame(width: 22, height: 3)
                            RoundedRectangle(cornerRadius: 2)
                                .fill(tilePalette.inkMuted.opacity(0.45))
                                .frame(width: 15, height: 3)
                        }
                    }
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)

                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            isSelected ? palette.accent : tilePalette.cardBorder,
                            lineWidth: isSelected ? 2.4 : 0.8
                        )
                        .frame(height: 50)

                    if isManaging && !pack.isBuiltIn {
                        Image(systemName: "minus.circle.fill")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(palette.primaryButtonFg, palette.destructiveInk)
                            .padding(3)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }

                    if isReaderBound || isPinned {
                        HStack(spacing: 3) {
                            if isPinned {
                                Image(systemName: "pin.fill")
                                    .font(.system(size: 7.5, weight: .bold))
                                    .foregroundStyle(palette.primaryButtonFg)
                                    .frame(width: 15, height: 15)
                                    .background(palette.accent.opacity(0.9), in: Circle())
                            }
                            if isReaderBound {
                                Image(systemName: "link")
                                    .font(.system(size: 7.5, weight: .bold))
                                    .foregroundStyle(palette.primaryButtonFg)
                                    .frame(width: 15, height: 15)
                                    .background(palette.accent, in: Circle())
                            }
                        }
                        .padding(4)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    }
                }

                Text(pack.name)
                    .font(.caption2.weight(isSelected ? .bold : .regular))
                    .foregroundStyle(isSelected ? palette.accent : palette.inkPrimary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("画布直改", systemImage: "sparkles") { onOpenCanvas(pack) }
            Button(isPinned ? "取消置顶" : "置顶主题", systemImage: isPinned ? "pin.slash" : "pin") {
                themeManager.togglePinPack(pack.id)
            }
            Button("设为仅阅读页主题", systemImage: "book") {
                themeManager.selectReaderPack(pack.id)
                statusBanner = "阅读页已独立绑定「\(pack.name)」"
            }
            Button("复制为新主题", systemImage: "doc.on.doc") {
                if let copy = try? themeManager.duplicatePack(pack, name: "\(pack.name) 副本", activateGlobal: false) {
                    statusBanner = "已复制「\(copy.name)」"
                }
            }
            Divider()
            Button("导出 .qtheme 一体包", systemImage: "square.and.arrow.up") { onExportPack(pack) }
            Button("导出排版预设 (.qipreset)", systemImage: "textformat.size") { onExportPreset(pack) }
            if !pack.isBuiltIn {
                Divider()
                Button("删除主题", systemImage: "trash", role: .destructive) { packPendingDelete = pack }
            }
        }
    }

    private var switchingBehaviorCard: some View {
        @Bindable var tm = themeManager
        @Bindable var rs = settings

        return ThemeDirectoryGroupCard(palette: palette) {
            VStack(spacing: 0) {
                Toggle(isOn: $tm.autoSwitchDayNightPacks) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("单独设置深色主题")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                        Text("可设白天一套主题、夜间自动切另一套独立主题")
                            .font(.caption2)
                            .foregroundStyle(palette.inkSecondary)
                    }
                }
                .tint(palette.accent)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)

                Divider().opacity(0.28).padding(.leading, 14)

                HStack {
                    Text("外观模式")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                    Spacer()
                    Picker("外观模式", selection: $tm.appearanceMode) {
                        ForEach(AppAppearanceMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.menu)
                    .tint(palette.accent)
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 48)

                if themeManager.autoSwitchDayNightPacks {
                    Divider().opacity(0.28).padding(.leading, 14)
                    Toggle("跟随当地日出日落自动切换", isOn: $tm.useSolarDayNight)
                        .font(.subheadline)
                        .foregroundStyle(palette.inkPrimary)
                        .tint(palette.accent)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 48)
                }

                Divider().opacity(0.28).padding(.leading, 14)

                Toggle(isOn: $rs.applyThemeTypographyOnSwitch) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("切主题时同步正文排版")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                        Text("关闭时仅换配色与装饰，保留你当前的字号和行距")
                            .font(.caption2)
                            .foregroundStyle(palette.inkSecondary)
                    }
                }
                .tint(palette.accent)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
        }
    }

    private var readerBindingCard: some View {
        let readerSelection = Binding<String>(
            get: { themeManager.readerPackID ?? "" },
            set: { newVal in
                themeManager.selectReaderPack(newVal.isEmpty ? nil : newVal)
            }
        )

        return ThemeDirectoryGroupCard(palette: palette) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("绑定独立阅读主题")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                    Text("阅读页可使用与全局书架不同的专属主题")
                        .font(.caption2)
                        .foregroundStyle(palette.inkSecondary)
                }
                Spacer(minLength: 8)
                Picker("阅读主题", selection: readerSelection) {
                    Text("跟随全局").tag("")
                    ForEach(themeManager.allPacks) { pack in
                        Text(pack.name).tag(pack.id)
                    }
                }
                .pickerStyle(.menu)
                .tint(palette.accent)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
    }

    private func selectPack(_ pack: ThemePack) {
        withAnimation(AppMotion.gentle) {
            if themeManager.autoSwitchDayNightPacks {
                if editingDarkSlot {
                    themeManager.nightPackID = pack.id
                    statusBanner = "已将深色主题设为「\(pack.name)」"
                } else {
                    themeManager.dayPackID = pack.id
                    statusBanner = "已将亮色主题设为「\(pack.name)」"
                }
            } else {
                themeManager.selectPack(pack.id)
                settings.appSkin = pack.baseSkin
                settings.applyTypographyPresetIfAllowed(pack.typographyPreset, includeFont: false)
                statusBanner = "已应用全局主题「\(pack.name)」"
            }
        }
    }
}
