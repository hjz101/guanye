import SwiftUI

/// Lets the user cherry-pick individual modules (colors, wallpapers, typography, CSS, cards, icons)
/// from any existing theme pack and merge them into the current `ThemeEditingSession` draft.
struct ThemeModuleRemixSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(ThemeManager.self) private var themeManager

    let currentPackID: String
    let palette: AppSkinPalette
    let onApply: (ThemePack, Set<ThemeRemixModule>) -> Void

    @State private var selectedSourceID: String = ""
    @State private var selectedModules: Set<ThemeRemixModule> = [.colorsAndGlass]

    private var candidatePacks: [ThemePack] {
        themeManager.allPacks.filter { $0.id != currentPackID }
    }

    private var selectedSource: ThemePack? {
        candidatePacks.first(where: { $0.id == selectedSourceID }) ?? candidatePacks.first
    }

    var body: some View {
        NavigationStack {
            List {
                Section("1. 选择来源主题") {
                    if candidatePacks.isEmpty {
                        Text("暂无其他可参考的主题")
                            .font(.caption)
                            .foregroundStyle(palette.inkMuted)
                            .studyListRow(palette)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(candidatePacks) { pack in
                                    let selected = (selectedSource?.id == pack.id)
                                    let preview = AppSkinPalette.palette(for: pack, colorScheme: .light)
                                    Button {
                                        selectedSourceID = pack.id
                                    } label: {
                                        HStack(spacing: 6) {
                                            Circle()
                                                .fill(preview.accent)
                                                .frame(width: 10, height: 10)
                                            Text(pack.name)
                                                .font(.caption.weight(selected ? .semibold : .medium))
                                                .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                                                .lineLimit(1)
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .background(
                                            selected ? palette.primaryButtonBg : palette.cardElevated,
                                            in: Capsule()
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .studyListRow(palette)
                    }
                }

                Section("2. 勾选要吸取的模块（支持撤销）") {
                    ForEach(ThemeRemixModule.allCases) { module in
                        let isOn = selectedModules.contains(module)
                        Button {
                            if isOn {
                                selectedModules.remove(module)
                            } else {
                                selectedModules.insert(module)
                            }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: module.systemImage)
                                    .font(.subheadline)
                                    .foregroundStyle(isOn ? palette.accent : palette.inkMuted)
                                    .frame(width: 24)
                                Text(module.rawValue)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(palette.inkPrimary)
                                Spacer()
                                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(isOn ? palette.accent : palette.inkMuted)
                            }
                            .padding(.vertical, 2)
                        }
                        .buttonStyle(.plain)
                        .studyListRow(palette)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .studyCanvas(palette)
            .navigationTitle("跨主题局部混搭")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(palette.inkSecondary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("应用所选") {
                        if let src = selectedSource, !selectedModules.isEmpty {
                            onApply(src, selectedModules)
                            dismiss()
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .disabled(selectedSource == nil || selectedModules.isEmpty)
                }
            }
            .onAppear {
                if selectedSourceID.isEmpty, let first = candidatePacks.first {
                    selectedSourceID = first.id
                }
            }
        }
    }
}
