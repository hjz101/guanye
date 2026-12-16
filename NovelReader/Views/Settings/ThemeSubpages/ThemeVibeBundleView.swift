import SwiftUI

/// Dedicated Vibe & Companion Assets subpage consolidating Launch/Loading animations,
/// per-theme Ambient Soundscapes, and App Icon / Day-Night schedule preferences.
struct ThemeVibeBundleView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    @State private var launchStore = LaunchAnimationStore.shared
    @State private var ambientStore = AmbientSoundStore.shared
    @State private var storageBytes: Int64 = 0

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var activePack: ThemePack {
        themeManager.effectivePack(for: colorScheme)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                AnyView(animationsAndSystemCard)
                AnyView(ambientBindingCard)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("启动、加载与白噪音")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            let store = themeManager.assetStore
            storageBytes = await Task.detached(priority: .utility) { store.totalStorageBytes() }.value
        }
    }

    private var animationsAndSystemCard: some View {
        ThemeDirectoryGroupCard(palette: palette) {
            NavigationLink {
                LaunchAnimationSettingsView()
            } label: {
                ThemeDirectoryNavRow(
                    palette: palette,
                    systemImage: "sparkles.tv",
                    title: "启动动画与加载动效",
                    summary: launchStore.statusBadgeText(forThemePackID: activePack.id),
                    accentSummary: launchStore.isEnabled
                )
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

            Divider().opacity(0.28).padding(.leading, 56)

            NavigationLink {
                ThemePreferencesMaintenanceView(storageBytes: $storageBytes)
            } label: {
                ThemeDirectoryNavRow(
                    palette: palette,
                    systemImage: "app.badge",
                    title: "桌面 App 图标与日夜定时",
                    summary: themeManager.autoSwitchDayNightPacks ? "自动切换" : "默认"
                )
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))
        }
    }

    private var ambientBindingCard: some View {
        let boundID = ambientStore.boundSoundID(forThemePackID: activePack.id)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("为「\(activePack.name)」绑定伴读白噪音")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Text("切到此主题时自动切换对应环境音（不强行打开总开关）")
                        .font(.caption2)
                        .foregroundStyle(palette.inkSecondary)
                }
                Spacer()
            }

            VStack(spacing: 8) {
                ambientOptionRow(id: nil, title: "不绑定（跟随全局白噪音）", subtitle: "保持你手动选择的环境音", isSelected: boundID == nil)

                ForEach(ambientStore.allItems) { item in
                    ambientOptionRow(
                        id: item.id,
                        title: item.name,
                        subtitle: item.subtitle,
                        isSelected: boundID == item.id
                    )
                }
            }
        }
        .padding(14)
        .groupedStudyCard(palette)
    }

    private func ambientOptionRow(id: String?, title: String, subtitle: String, isSelected: Bool) -> some View {
        Button {
            ambientStore.bindSound(id, forThemePackID: activePack.id)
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
        .buttonStyle(.plain)
    }
}
