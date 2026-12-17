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
        if settings.tabBarFourPlusOneEnabled {
            return [
                (.tabBookshelf, "书架"),
                (.tabDiscover, "发现"),
                (.tabJournal, "手账"),
                (.tabSettings, "设置")
            ]
        }
        return [
            (.tabBookshelf, "书架"),
            (.tabDiscover, "发现"),
            (.tabSettings, "设置")
        ]
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                AnyView(liveDockPreviewCard)
                AnyView(dockModeCard)
                AnyView(iconSlotsGridCard)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("Tab 栏与全站图标")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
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
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("底栏实时预览（点图标体验选中态）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                Spacer()
                Text(colorScheme == .dark ? "深色态" : "浅色态")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.accent)
            }

            HStack(spacing: 10) {
                HStack(spacing: 4) {
                    ForEach(Array(dockPreviewSlots.enumerated()), id: \.offset) { idx, item in
                        let isSelected = (previewSelectedIndex % dockPreviewSlots.count) == idx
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
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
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

    private var dockModeCard: some View {
        ThemeDirectoryGroupCard(palette: palette) {
            Toggle(isOn: Binding(
                get: { settings.tabBarFourPlusOneEnabled },
                set: { settings.tabBarFourPlusOneEnabled = $0 }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("4+1 底栏模式（显示阅读手账）")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                    Text(settings.tabBarFourPlusOneEnabled
                         ? "书架 · 发现 · 手账 · 设置 + 搜索"
                         : "精简 3+1 模式（书架 · 发现 · 设置 + 搜索）")
                        .font(.caption2)
                        .foregroundStyle(palette.inkSecondary)
                }
            }
            .tint(palette.accent)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
    }

    private var iconSlotsGridCard: some View {
        let slots = ThemeIconSlot.allCases.filter { $0.group == selectedGroup }
        let cols = Array(repeating: GridItem(.flexible(), spacing: 10), count: 3)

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
