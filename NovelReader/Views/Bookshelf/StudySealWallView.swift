import SwiftUI

/// Achievement wall displaying carved Chinese study seals (朱文 / 白文) and letting users
/// choose which unlocked seal to stamp onto Quote Cards & Completion Cards.
struct StudySealWallView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let sessions: [ReadingSessionSnapshot]
    let books: [Book]
    let notesCount: Int

    @State private var store = StudySealAchievementStore.shared

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        let seals = store.evaluate(sessions: sessions, books: books, notesCount: notesCount)
        let unlockedCount = seals.filter(\.isUnlocked).count

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Header summary + card stamping toggle
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 14) {
                            let active = store.activeStampDescriptor
                            StudySealStampView(sealText: active.text, style: active.style, size: 54)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("已解锁 \(unlockedCount) / \(seals.count) 方书房印章")
                                    .font(.bookSerif(size: 18, weight: .bold))
                                    .foregroundStyle(palette.inkPrimary)
                                Text("轻点已解锁印章即可设为金句书签卡与完本纪念卡的专属落款印")
                                    .font(.caption)
                                    .foregroundStyle(palette.inkSecondary)
                            }
                            Spacer()
                        }

                        Divider().opacity(0.3)

                        Toggle("在金句卡与纪念卡上自动加盖选中印章", isOn: $store.stampOnCardsEnabled)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                            .tint(palette.accent)
                    }
                    .padding(16)
                    .studyCard(palette, cornerRadius: 18)

                    // 2-Column Seal Wall Grid
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        ForEach(seals) { seal in
                            sealTile(seal)
                        }
                    }
                }
                .padding(16)
            }
            .studyCanvas(palette)
            .navigationTitle("书房篆刻成就印章")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func sealTile(_ seal: StudySealAchievement) -> some View {
        let isSelected = (store.selectedSealID == seal.id && seal.isUnlocked)
        return Button {
            guard seal.isUnlocked else { return }
            store.selectedSealID = seal.id
        } label: {
            VStack(spacing: 10) {
                HStack {
                    Spacer()
                    if isSelected {
                        Text("正在使用")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(palette.primaryButtonFg)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(palette.accent, in: Capsule())
                    } else if seal.isUnlocked {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.caption)
                            .foregroundStyle(palette.accent)
                    } else {
                        Image(systemName: "lock.fill")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }
                }

                StudySealStampView(
                    sealText: seal.sealText,
                    style: seal.style,
                    size: 56,
                    locked: !seal.isUnlocked
                )

                Text(seal.title)
                    .font(.bookSerif(size: 15, weight: .bold))
                    .foregroundStyle(seal.isUnlocked ? palette.inkPrimary : palette.inkMuted)

                Text(seal.requirement)
                    .font(.caption2)
                    .foregroundStyle(palette.inkSecondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)

                ProgressView(value: seal.progress)
                    .tint(seal.isUnlocked ? palette.accent : palette.inkMuted)
            }
            .padding(14)
            .frame(maxWidth: .infinity)
            .studyCard(palette, cornerRadius: 16)
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(isSelected ? palette.accent : Color.clear, lineWidth: 1.5)
            )
        }
        .buttonStyle(.plain)
    }
}
