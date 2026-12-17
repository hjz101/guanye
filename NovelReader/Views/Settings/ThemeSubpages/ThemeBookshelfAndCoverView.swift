import PhotosUI
import SwiftUI

/// Dedicated Bookshelf & Default Cover Pool subpage (Leaflow-inspired single-focus page).
struct ThemeBookshelfAndCoverView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    @State private var lightCoverItem: PhotosPickerItem?
    @State private var darkCoverItem: PhotosPickerItem?
    @State private var notice: String?

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var activePack: ThemePack {
        themeManager.effectivePack(for: colorScheme)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let notice {
                    Text(notice)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.accent)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .groupedStudyCard(palette)
                }

                AnyView(coverSpecimenCard)
                AnyView(coverPoolCard)
                AnyView(bookshelfTypographyCard)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("书架与默认封面")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .onChange(of: lightCoverItem) { _, item in importCover(item, isDark: false) }
        .onChange(of: darkCoverItem) { _, item in importCover(item, isDark: true) }
    }

    private var coverSpecimenCard: some View {
        let sampleBooks = ["剑来", "诡秘之主", "长安十二时辰"]
        return VStack(alignment: .leading, spacing: 10) {
            Text("默认封面效果预览")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkSecondary)

            HStack(spacing: 12) {
                ForEach(sampleBooks, id: \.self) { title in
                    let filename = activePack.chrome.resolvedDefaultCoverFilename(
                        forBookKey: title,
                        isDark: colorScheme == .dark
                    )
                    Color.clear
                        .frame(maxWidth: .infinity)
                        .frame(height: 120)
                        .overlay {
                            if let filename {
                                ThemeAssetThumbnailView(
                                    filename: filename,
                                    assetStore: themeManager.assetStore,
                                    maxPixelSize: 320,
                                    contentMode: .fill,
                                    placeholderColor: palette.cardElevated
                                )
                            } else {
                                let cloth = AppSkinPalette.covers.cloth(for: title)
                                LinearGradient(
                                    colors: [cloth.top, cloth.bottom],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            }
                        }
                        .overlay(alignment: .bottomLeading) {
                            LinearGradient(
                                colors: [.clear, Color.black.opacity(0.45)],
                                startPoint: .center,
                                endPoint: .bottom
                            )
                            Text(title)
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.white)
                                .lineLimit(2)
                                .padding(8)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(palette.cardBorder, lineWidth: 0.7)
                        )
                }
            }
        }
        .padding(14)
        .groupedStudyCard(palette)
    }

    private var coverPoolCard: some View {
        let lightPool = activePack.chrome.defaultCoverLightFilenames
        let darkPool = activePack.chrome.defaultCoverDarkFilenames
        let forceBinding = Binding<Bool>(
            get: { activePack.chrome.forceDefaultCover },
            set: { val in
                ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
                    pack.chrome.forceDefaultCover = val
                }
            }
        )

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("默认封面池（按书名稳定分配）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                Spacer()
                if !lightPool.isEmpty || !darkPool.isEmpty {
                    Button("清空") {
                        ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
                            pack.chrome.defaultCoverLightFilenames.removeAll()
                            pack.chrome.defaultCoverDarkFilenames.removeAll()
                        }
                        notice = "已清空默认封面池"
                    }
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(palette.destructiveInk)
                    .buttonStyle(.plain)
                }
            }

            let inkPrimary = palette.inkPrimary
            let cardElevated = palette.cardElevated
            let lightCount = lightPool.count
            let darkCount = darkPool.count

            HStack(spacing: 10) {
                PhotosPicker(selection: $lightCoverItem, matching: .images) {
                    Label("添加浅色封面 (\(lightCount))", systemImage: "sun.max")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(inkPrimary)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(cardElevated, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }

                PhotosPicker(selection: $darkCoverItem, matching: .images) {
                    Label("添加深色封面 (\(darkCount))", systemImage: "moon")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(inkPrimary)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(cardElevated, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
            }

            if !lightPool.isEmpty {
                thumbnailStrip(title: "浅色封面池", filenames: lightPool, isDark: false)
            }
            if !darkPool.isEmpty {
                thumbnailStrip(title: "深色封面池", filenames: darkPool, isDark: true)
            }

            Divider().opacity(0.28)

            Toggle(isOn: forceBinding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("强制覆盖已有封面")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                    Text("关闭时仅用于无封面的本地/在线书籍")
                        .font(.caption2)
                        .foregroundStyle(palette.inkSecondary)
                }
            }
            .tint(palette.accent)
        }
        .padding(14)
        .groupedStudyCard(palette)
    }

    private func thumbnailStrip(title: String, filenames: [String], isDark: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(filenames.enumerated()), id: \.offset) { idx, name in
                        ZStack(alignment: .topTrailing) {
                            ThemeAssetThumbnailView(
                                filename: name,
                                assetStore: themeManager.assetStore,
                                maxPixelSize: 160,
                                contentMode: .fill,
                                placeholderColor: palette.cardElevated
                            )
                            .frame(width: 48, height: 66)
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                            Button {
                                ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
                                    if isDark, idx < pack.chrome.defaultCoverDarkFilenames.count {
                                        pack.chrome.defaultCoverDarkFilenames.remove(at: idx)
                                    } else if !isDark, idx < pack.chrome.defaultCoverLightFilenames.count {
                                        pack.chrome.defaultCoverLightFilenames.remove(at: idx)
                                    }
                                }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 14))
                                    .foregroundStyle(palette.destructiveInk)
                                    .background(Circle().fill(palette.cardSurface))
                            }
                            .buttonStyle(.plain)
                            .offset(x: 4, y: -4)
                        }
                    }
                }
                .padding(.top, 4)
                .padding(.trailing, 6)
            }
        }
    }

    private var bookshelfTypographyCard: some View {
        let titleFontBinding = Binding<ThemeTitleFontStyle>(
            get: { activePack.chrome.titleFontStyle },
            set: { val in
                ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
                    pack.chrome.titleFontStyle = val
                }
            }
        )
        let densityBinding = Binding<ThemeListDensity>(
            get: { activePack.chrome.listDensity },
            set: { val in
                ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
                    pack.chrome.listDensity = val
                }
            }
        )

        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text("界面标题字体风格")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                Picker("标题字体", selection: titleFontBinding) {
                    ForEach(ThemeTitleFontStyle.allCases) { item in
                        Text(item.displayName).tag(item)
                    }
                }
                .pickerStyle(.segmented)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("列表行高密度")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                Picker("列表密度", selection: densityBinding) {
                    ForEach(ThemeListDensity.allCases) { item in
                        Text(item.displayName).tag(item)
                    }
                }
                .pickerStyle(.segmented)
            }
        }
        .padding(14)
        .groupedStudyCard(palette)
    }

    private func importCover(_ item: PhotosPickerItem?, isDark: Bool) {
        guard let item else { return }
        Task { @MainActor in
            defer {
                if isDark { darkCoverItem = nil } else { lightCoverItem = nil }
            }
            guard let data = try? await item.loadTransferable(type: Data.self), !data.isEmpty,
                  let saved = try? themeManager.assetStore.saveImage(from: data) else { return }
            ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
                if isDark {
                    pack.chrome.defaultCoverDarkFilenames.append(saved)
                } else {
                    pack.chrome.defaultCoverLightFilenames.append(saved)
                }
            }
            notice = isDark ? "已添加深色默认封面" : "已添加浅色默认封面"
        }
    }
}
