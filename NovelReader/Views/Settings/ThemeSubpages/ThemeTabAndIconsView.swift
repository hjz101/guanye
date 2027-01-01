import SwiftUI

/// Dedicated Tab Bar & 40-Slot Icon subpage with live 4-state dock preview (Light/Dark × Normal/Selected).
struct ThemeTabAndIconsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager

    @State private var previewSelectedIndex: Int = 0
    @State private var selectedGroup: ThemeIconGroup = .tabBar
    @State private var editingSlot: ThemeIconSlot?

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var activePack: ThemePack {
        themeManager.effectivePack(for: colorScheme)
    }

    private var dockPreviewSlots: [(slot: ThemeIconSlot, title: String)] {
        settings.visiblePrimaryTabs.map { ($0.iconSlot, $0.title) }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                AnyView(liveDockPreviewCard)
                AnyView(tabVisibilityConfigCard)
                AnyView(iconSlotsGridCard)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("Tab 栏与全站图标")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .onChange(of: dockPreviewSlots.count) { _, newCount in
            let maxValidIndex = max(0, newCount - 1)
            if previewSelectedIndex > maxValidIndex {
                previewSelectedIndex = maxValidIndex
            }
        }
        .sheet(item: $editingSlot) { slot in
            IconSlotPickerSheet(
                slot: slot,
                palette: palette,
                currentOverride: activePack.iconOverrides[slot.rawValue],
                assetStore: themeManager.assetStore,
                onCreatedAsset: { _ in themeManager.bumpAssetLibraryRevision() }
            ) { newOverride in
                ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
                    if let newOverride {
                        pack.iconOverrides[slot.rawValue] = newOverride
                    } else {
                        pack.iconOverrides.removeValue(forKey: slot.rawValue)
                    }
                }
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
    }

    private var liveDockPreviewCard: some View {
        let slots = dockPreviewSlots
        let safeCount = max(1, slots.count)
        let clampedSelection = min(max(0, previewSelectedIndex), safeCount - 1)

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("底栏实时预览（\(slots.count)+1 · 点图标体验选中态）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                Spacer()
                Text(colorScheme == .dark ? "深色态" : "浅色态")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.accent)
            }

            HStack(spacing: 10) {
                HStack(spacing: 4) {
                    ForEach(Array(slots.enumerated()), id: \.element.slot) { idx, item in
                        let isSelected = clampedSelection == idx
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                previewSelectedIndex = idx
                            }
                        } label: {
                            VStack(spacing: 3) {
                                ThemeSlotIconView(
                                    slot: item.slot,
                                    size: 20,
                                    weight: isSelected ? .semibold : .medium,
                                    customImageSize: 27,
                                    isSelected: isSelected,
                                    explicitPack: activePack
                                )
                                .foregroundStyle(isSelected ? palette.accent : palette.inkMuted)
                                .frame(height: 26)
                                Text(item.title)
                                    .font(.system(size: 10, weight: isSelected ? .semibold : .regular))
                                    .foregroundStyle(isSelected ? palette.accent : palette.inkMuted)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .padding(.vertical, 4)
                            .background(
                                isSelected ? palette.accent.opacity(0.12) : Color.clear,
                                in: Capsule()
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .liquidGlassSurface(palette, in: Capsule())
                .animation(AppMotion.snappy, value: slots.count)

                Button {
                    editingSlot = .tabSearch
                } label: {
                    ThemeSlotIconView(
                        slot: .tabSearch,
                        size: 20,
                        weight: .semibold,
                        customImageSize: 28,
                        explicitPack: activePack
                    )
                    .foregroundStyle(palette.inkPrimary)
                    .frame(width: 52, height: 52)
                    .liquidGlassSurface(palette, in: Circle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .groupedStudyCard(palette)
    }

    private var tabVisibilityConfigCard: some View {
        let allTabs = MainTabView.RootTab.allCases
        let hasHiddenTabs = !settings.hiddenOptionalTabRawValues.isEmpty

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("底栏栏目显示")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkSecondary)
                    Text("书架、设置与最右侧搜索常驻；其余三项可按需开关")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }

                Spacer(minLength: 6)

                if hasHiddenTabs {
                    Button {
                        withAnimation(AppMotion.snappy) {
                            settings.resetOptionalTabsVisibility()
                        }
                    } label: {
                        Text("恢复默认")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 10)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else {
                    Text("\(settings.visiblePrimaryTabs.count)+1")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(palette.inkMuted)
                }
            }

            VStack(spacing: 0) {
                ForEach(Array(allTabs.enumerated()), id: \.element) { idx, tab in
                    tabVisibilityRow(for: tab)
                    if idx < allTabs.count - 1 {
                        Rectangle()
                            .fill(palette.cardBorder.opacity(0.45))
                            .frame(height: 0.5)
                            .padding(.leading, 38)
                    }
                }
            }
        }
        .padding(14)
        .groupedStudyCard(palette)
    }

    private func tabVisibilityRow(for tab: MainTabView.RootTab) -> some View {
        let isVisible = settings.isTabVisibleInDock(tab)
        let rowTitle = (tab == .search) ? "右侧搜索按钮" : tab.title

        return HStack(spacing: 12) {
            ThemeSlotIconView(
                slot: tab.iconSlot,
                size: 18,
                weight: .medium,
                customImageSize: 24,
                isSelected: isVisible,
                explicitPack: activePack
            )
            .foregroundStyle(isVisible ? palette.accent : palette.inkMuted)
            .frame(width: 26, height: 26)

            VStack(alignment: .leading, spacing: 2) {
                Text(rowTitle)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(isVisible ? palette.inkPrimary : palette.inkSecondary)
                Text(tabVisibilitySubtitle(for: tab))
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if tab.isCustomizableVisibility {
                Toggle(
                    rowTitle,
                    isOn: Binding(
                        get: { settings.isTabVisibleInDock(tab) },
                        set: { newValue in
                            withAnimation(AppMotion.snappy) {
                                settings.setTabVisibleInDock(newValue, for: tab)
                            }
                        }
                    )
                )
                .labelsHidden()
                .tint(palette.accent)
                .frame(minWidth: 44, minHeight: 44)
            } else {
                Text("常驻")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.inkMuted)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(palette.cardElevated, in: Capsule())
                    .overlay(
                        Capsule()
                            .strokeBorder(palette.cardBorder.opacity(0.6), lineWidth: 0.75)
                    )
            }
        }
        .frame(minHeight: 48)
    }

    private func tabVisibilitySubtitle(for tab: MainTabView.RootTab) -> String {
        switch tab {
        case .bookshelf:
            return "核心阅读书库入口"
        case .discover:
            return "在线书源榜单（关闭后仍可在「书源与书库」打开）"
        case .aiCompanion:
            return "角色与伴读档案（关闭后仍可在「听书与 AI 伴读」打开）"
        case .journal:
            return "阅读时长统计（关闭后仍可在书架右上角打开）"
        case .settings:
            return "全局偏好与外观设置入口"
        case .search:
            return "底栏最右侧独立液态玻璃搜索按键"
        }
    }

    private var iconSlotsGridCard: some View {
        let slots = ThemeIconSlot.allCases.filter { $0.group == selectedGroup }
        let cols = [GridItem(.adaptive(minimum: 98, maximum: 140), spacing: 10)]

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("图标分组（共 \(ThemeIconSlot.allCases.count) 槽）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                Spacer()
                Text("\(slots.count) 项")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(palette.inkMuted)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(ThemeIconGroup.allCases) { group in
                        let isSelected = (selectedGroup == group)
                        Button {
                            withAnimation(AppMotion.snappy) {
                                selectedGroup = group
                            }
                        } label: {
                            Text(group.rawValue)
                                .font(.caption.weight(isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? palette.primaryButtonFg : palette.inkPrimary)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 32)
                                .background(
                                    isSelected ? palette.accent : palette.cardElevated,
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            LazyVGrid(columns: cols, spacing: 10) {
                ForEach(slots) { slot in
                    let hasOverride = activePack.iconOverrides[slot.rawValue] != nil
                    Button {
                        editingSlot = slot
                    } label: {
                        VStack(spacing: 6) {
                            ThemeSlotIconView(
                                slot: slot,
                                size: 22,
                                customImageSize: 28,
                                explicitPack: activePack
                            )
                            .foregroundStyle(hasOverride ? palette.accent : palette.inkPrimary)
                            .frame(height: 30)

                            Text(slot.displayName)
                                .font(.caption2.weight(hasOverride ? .semibold : .regular))
                                .foregroundStyle(hasOverride ? palette.accent : palette.inkSecondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .padding(.horizontal, 6)
                        .background(
                            hasOverride ? palette.accent.opacity(0.10) : palette.cardElevated,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(hasOverride ? palette.accent.opacity(0.45) : palette.cardBorder.opacity(0.5), lineWidth: 0.8)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .groupedStudyCard(palette)
    }
}
