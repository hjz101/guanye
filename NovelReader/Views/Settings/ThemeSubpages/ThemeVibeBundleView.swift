import SwiftUI

/// Dedicated Vibe & Companion Assets subpage consolidating Launch/Loading animations,
/// per-theme Ambient Soundscapes, and App Icon / Day-Night schedule preferences.
struct ThemeVibeBundleView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    @State private var launchStore = LaunchAnimationStore.shared
    @State private var soundPlayer = AmbientSoundPlayer.shared
    @State private var storageBytes: Int64 = 0

    private var ambientStore: AmbientSoundStore { soundPlayer.store }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var activePack: ThemePack {
        themeManager.effectivePack(for: colorScheme)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                animationsAndSystemCard
                ambientBindingCard
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("启动、加载与白噪音")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .task {
            let store = themeManager.assetStore
            storageBytes = await Task.detached(priority: .utility) { store.totalStorageBytes() }.value
        }
        .onDisappear {
            soundPlayer.cancelPreview()
            soundPlayer.syncPlayback(fadeDuration: 0.25)
        }
    }

    private let twoColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    private var animationsAndSystemCard: some View {
        LazyVGrid(columns: twoColumns, spacing: 12) {
            NavigationLink {
                LaunchAnimationSettingsView()
            } label: {
                PorcelainHubTileLabel(
                    palette: palette,
                    glaze: .roseAccent,
                    title: "启动与加载动效",
                    subtitle: launchStore.statusBadgeText(forThemePackID: activePack.id),
                    symbolName: "sparkles.tv",
                    isActive: launchStore.isEnabled
                )
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.975))

            NavigationLink {
                ThemePreferencesMaintenanceView(storageBytes: $storageBytes)
            } label: {
                PorcelainHubTileLabel(
                    palette: palette,
                    glaze: .roseAccent,
                    title: "桌面图标与日夜",
                    subtitle: themeManager.autoSwitchDayNightPacks ? "日夜自动切换" : "默认桌面图标",
                    symbolName: "app.badge",
                    isActive: themeManager.autoSwitchDayNightPacks ? true : nil
                )
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.975))
        }
    }

    private var ambientBindingCard: some View {
        let boundID = ambientStore.boundSoundID(forThemePackID: activePack.id)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("伴读白噪音总开关")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Text("开启后进入阅读页或听书时自动混音播放")
                        .font(.caption2)
                        .foregroundStyle(palette.inkSecondary)
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { ambientStore.isEnabled },
                    set: { enabled in
                        soundPlayer.setActiveThemePackID(activePack.id)
                        soundPlayer.setEnabled(enabled)
                        if enabled {
                            soundPlayer.previewSound(ambientStore.resolvedSound(forThemePackID: activePack.id))
                        }
                    }
                ))
                .labelsHidden()
                .tint(palette.accent)
            }

            Divider().opacity(0.28)

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("为「\(activePack.name)」绑定伴读白噪音")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Text("切到此主题时自动切换对应环境音 · 点右侧喇叭可试听")
                        .font(.caption2)
                        .foregroundStyle(palette.inkSecondary)
                }
                Spacer()
            }

            VStack(spacing: 8) {
                ambientOptionRow(id: nil, item: nil, title: "不绑定（跟随全局白噪音）", subtitle: "保持你手动选择的环境音", isSelected: boundID == nil)

                ForEach(ambientStore.allItems) { item in
                    ambientOptionRow(
                        id: item.id,
                        item: item,
                        title: item.name,
                        subtitle: item.subtitle,
                        isSelected: boundID == item.id
                    )
                }
            }
        }
        .padding(16)
        .porcelainBentoCard(palette, glaze: .roseAccent)
    }

    private func ambientOptionRow(id: String?, item: AmbientSoundItem?, title: String, subtitle: String, isSelected: Bool) -> some View {
        let isPreviewing = (item != nil && soundPlayer.previewingSoundID == item?.id)
        return HStack(spacing: 10) {
            Button {
                ambientStore.bindSound(id, forThemePackID: activePack.id)
                soundPlayer.syncPlayback(fadeDuration: 0.25)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.subheadline)
                        .foregroundStyle(isSelected ? palette.accent : palette.inkMuted)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.subheadline.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(palette.inkPrimary)
                        Text(subtitle)
                            .font(.caption2)
                            .foregroundStyle(palette.inkSecondary)
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if let item {
                Button {
                    soundPlayer.previewSound(item)
                } label: {
                    Image(systemName: isPreviewing ? "stop.circle.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(isPreviewing ? palette.primaryButtonFg : palette.accent)
                        .frame(width: 32, height: 32)
                        .background(
                            isPreviewing ? palette.accent : palette.accent.opacity(0.12),
                            in: Circle()
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isPreviewing ? "停止试听" : "试听\(item.name)")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            isSelected ? palette.accent.opacity(0.10) : palette.cardElevated,
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(isSelected ? palette.accent.opacity(0.45) : palette.cardBorder.opacity(0.4), lineWidth: 0.8)
        )
    }
}
