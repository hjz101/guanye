import SwiftUI

/// Standalone Cross-Theme Visual Remix Studio ("跨主题自由混搭").
/// Lets users independently pick different source themes for each visual module
/// (colors/glass, wallpaper/paper, cards, icons, typography, reader CSS, book detail)
/// and synthesize them into a brand-new `ThemePack` in one tap.
struct ThemeVisualRemixComposerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    @State private var newThemeName: String = "我的混搭主题"
    @State private var moduleSources: [ThemeRemixModule: String] = [:]
    @State private var bookDetailSourceID: String = ""
    @State private var activateAfterCreate: Bool = true
    @State private var statusMessage: String?

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var allPacks: [ThemePack] {
        themeManager.allPacks
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headerCard
                modulesCard
                bookDetailCard
                actionCard
                if let statusMessage {
                    Text(statusMessage)
                        .font(.caption)
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 4)
                }
            }
            .padding(16)
        }
        .studyCanvas(palette)
        .navigationTitle("跨主题自由混搭")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            seedDefaultsIfNeeded()
        }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("自由组合不同主题的配色、壁纸、卡片、图标与阅读装饰，合成一套全新自定义主题。")
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)

            TextField("新主题名称（如：东雪松 × 荷风混搭）", text: $newThemeName)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)
                .padding(10)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18)
    }

    private var modulesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("按模块选择来源主题")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)

            ForEach(ThemeRemixModule.allCases) { module in
                let selectedID = moduleSources[module] ?? themeManager.activePack.id
                let selectedPack = allPacks.first(where: { $0.id == selectedID }) ?? themeManager.activePack
                let preview = AppSkinPalette.palette(for: selectedPack, colorScheme: colorScheme)

                HStack(spacing: 10) {
                    Image(systemName: module.systemImage)
                        .font(.subheadline)
                        .foregroundStyle(palette.accent)
                        .frame(width: 28, height: 28)
                        .background(palette.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                    Text(module.rawValue)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)

                    Spacer(minLength: 8)

                    Menu {
                        ForEach(allPacks) { pack in
                            Button {
                                moduleSources[module] = pack.id
                            } label: {
                                HStack {
                                    Text(pack.name)
                                    if pack.id == selectedPack.id {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(preview.accent)
                                .frame(width: 9, height: 9)
                            Text(selectedPack.name)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                                .lineLimit(1)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 9))
                                .foregroundStyle(palette.inkMuted)
                        }
                        .padding(.horizontal, 10)
                        .frame(minHeight: 34)
                        .background(palette.cardElevated, in: Capsule())
                    }
                }
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18)
    }

    private var bookDetailCard: some View {
        let selectedPack = allPacks.first(where: { $0.id == bookDetailSourceID }) ?? themeManager.activePack
        return HStack(spacing: 10) {
            Image(systemName: "book.pages")
                .font(.subheadline)
                .foregroundStyle(palette.accent)
                .frame(width: 28, height: 28)
                .background(palette.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            Text("书籍详情页布局与 CSS")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(palette.inkPrimary)
            Spacer()
            Menu {
                ForEach(allPacks) { pack in
                    Button {
                        bookDetailSourceID = pack.id
                    } label: {
                        HStack {
                            Text(pack.name)
                            if pack.id == selectedPack.id {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(selectedPack.name)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9))
                        .foregroundStyle(palette.inkMuted)
                }
                .padding(.horizontal, 10)
                .frame(minHeight: 34)
                .background(palette.cardElevated, in: Capsule())
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18)
    }

    private var actionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("合成后立即设为当前主题", isOn: $activateAfterCreate)
                .font(.subheadline)
                .foregroundStyle(palette.inkPrimary)
                .tint(palette.accent)

            Button {
                synthesizePack()
            } label: {
                Label("合成新主题", systemImage: "wand.and.stars")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.primaryButtonFg)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(palette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18)
    }

    private func seedDefaultsIfNeeded() {
        guard moduleSources.isEmpty else { return }
        let baseID = themeManager.activePack.id
        for mod in ThemeRemixModule.allCases {
            moduleSources[mod] = baseID
        }
        bookDetailSourceID = baseID
    }

    private func synthesizePack() {
        let baseID = moduleSources[.colorsAndGlass] ?? themeManager.activePack.id
        let basePack = allPacks.first(where: { $0.id == baseID }) ?? themeManager.activePack
        let trimmedName = newThemeName.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmedName.isEmpty ? "混搭主题" : trimmedName

        do {
            let duplicated = try themeManager.duplicatePack(basePack, name: finalName)
            let session = ThemeEditingSession(pack: duplicated)
            for module in ThemeRemixModule.allCases {
                let srcID = moduleSources[module] ?? basePack.id
                guard srcID != basePack.id,
                      let sourcePack = allPacks.first(where: { $0.id == srcID }) else { continue }
                session.remix(from: sourcePack, modules: [module], assetStore: themeManager.assetStore)
            }
            if let bdPack = allPacks.first(where: { $0.id == bookDetailSourceID }) {
                session.draft.bookDetail = bdPack.bookDetail
            }
            session.draft.name = finalName
            session.draft.tagline = "由跨主题自由混搭生成"
            if themeManager.updatePack(session.draft) {
                if activateAfterCreate {
                    themeManager.selectPack(session.draft.id)
                }
                statusMessage = "已成功合成主题「\(finalName)」"
                dismiss()
            } else {
                statusMessage = "保存混搭主题失败，请稍后重试"
            }
        } catch {
            statusMessage = "合成失败：\(error.localizedDescription)"
        }
    }
}
