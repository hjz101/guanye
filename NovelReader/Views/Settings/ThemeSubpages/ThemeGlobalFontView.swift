import SwiftUI
import UniformTypeIdentifiers

/// Dedicated Global UI Font picker under 「外观与主题」.
/// Strictly separated from the Reader prose font configured inside `ReaderSettingsSheet`.
struct ThemeGlobalFontView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager
    @Environment(ReaderSettingsStore.self) private var settings

    @State private var globalFont = AppGlobalFontStore.shared
    @State private var statusBanner: String?

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        AnyView(
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    livePreviewCard
                    if let activeBanner = globalFont.downloadStatusMessage ?? statusBanner {
                        HStack(spacing: 8) {
                            if globalFont.isDownloadingSystemFont {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(palette.accent)
                            }
                            Text(activeBanner)
                                .font(.caption)
                                .foregroundStyle(palette.accent)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .studyCard(palette, cornerRadius: 12, showOrnament: false)
                    }
                    builtInPresetsSection
                    importedFontsSection
                    separationNoteCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 32)
            }
        )
        .studyCanvas(palette)
        .navigationTitle("全局字体")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .onAppear {
            globalFont.refreshImportedFonts()
        }
    }

    private var livePreviewCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("界面字体实时预览")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                Spacer()
                Text("当前：\(globalFont.currentDisplayName)")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(palette.accent.opacity(0.12), in: Capsule())
            }

            VStack(alignment: .leading, spacing: 5) {
                Text("观页 · 书架与发现")
                    .font(.appTitle(size: 20, weight: .bold, palette: palette))
                    .foregroundStyle(palette.inkPrimary)
                Text("此处字体应用于导航栏、书架卡片、发现与设置界面，不影响阅读器正文字体。")
                    .font(globalFont.previewFont(for: globalFont.preset, size: 13))
                    .foregroundStyle(palette.inkSecondary)
                    .lineSpacing(3)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18, showOrnament: false)
    }

    private var builtInPresetsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("内置全局字体")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkMuted)
                .padding(.leading, 6)

            VStack(spacing: 0) {
                ForEach(Array(AppGlobalFontPreset.builtInChoices.enumerated()), id: \.element.id) { idx, item in
                    let isSelected = (globalFont.preset == item)
                    Button {
                        withAnimation(AppMotion.snappy) {
                            globalFont.selectPreset(item)
                        }
                        statusBanner = "已将软件全局字体切换为「\(item.displayName)」"
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(item.displayName)
                                        .font(globalFont.previewFont(for: item, size: 15, weight: .semibold))
                                        .foregroundStyle(palette.inkPrimary)
                                    if !item.downloadableAppleFontNames.isEmpty && !globalFont.isBuiltInPresetInstalledLocally(item) {
                                        Text("联网下载")
                                            .font(.caption2)
                                            .foregroundStyle(palette.inkMuted)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(palette.cardElevated, in: Capsule())
                                    }
                                }
                                Text(item.previewSubtitle)
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                                    .lineLimit(1)
                            }
                            Spacer()
                            if isSelected {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(palette.accent)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if idx < AppGlobalFontPreset.builtInChoices.count - 1 {
                        Divider().opacity(0.24).padding(.leading, 14)
                    }
                }
            }
            .studyCard(palette, cornerRadius: 18, showOrnament: false)
        }
    }

    private var importedFontsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("已导入 / 主题自带字体")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkMuted)
                    .padding(.leading, 6)
                Spacer()
                Button {
                    importFontFile()
                } label: {
                    Label("导入字体", systemImage: "plus.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                }
                .buttonStyle(.plain)
            }

            if globalFont.importedFonts.isEmpty {
                VStack(spacing: 8) {
                    Text("尚未导入外部字体")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.inkSecondary)
                    Text("支持 .ttf / .otf / .ttc 字体文件，导入含字体的 .qtheme 主题包也会自动出现在这里。")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .multilineTextAlignment(.center)
                }
                .padding(18)
                .frame(maxWidth: .infinity)
                .studyCard(palette, cornerRadius: 16, showOrnament: false)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(globalFont.importedFonts.enumerated()), id: \.element.id) { idx, font in
                        let isSelected = (globalFont.preset == .custom && globalFont.customFontPostScriptName == font.postScriptName)
                        Button {
                            withAnimation(AppMotion.snappy) {
                                globalFont.selectCustomFont(postScriptName: font.postScriptName)
                            }
                            statusBanner = "已将软件全局字体切换为「\(font.displayName)」"
                        } label: {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(font.displayName)
                                        .font(.custom(font.postScriptName, size: 15))
                                        .foregroundStyle(palette.inkPrimary)
                                    Text(font.postScriptName)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(palette.inkMuted)
                                        .lineLimit(1)
                                }
                                Spacer()
                                if isSelected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(palette.accent)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if idx < globalFont.importedFonts.count - 1 {
                            Divider().opacity(0.24).padding(.leading, 14)
                        }
                    }
                }
                .studyCard(palette, cornerRadius: 18, showOrnament: false)
            }
        }
    }

    private var separationNoteCard: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle.fill")
                .font(.caption)
                .foregroundStyle(palette.accent)
                .padding(.top, 2)
            Text("全局字体与阅读字体完全独立：在此修改不会影响电子书正文排版；阅读器内更换阅读主题也不会重置你的阅读字体。")
                .font(.caption2)
                .foregroundStyle(palette.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studyCard(palette, cornerRadius: 14, showOrnament: false)
    }

    private func importFontFile() {
        SystemFilePicker.present(contentTypes: [.font, .item], allowsMultipleSelection: false) { urls in
            guard let url = urls.first else { return }
            do {
                let imported = try CustomFontManager.importFont(from: url)
                globalFont.selectCustomFont(postScriptName: imported.postScriptName)
                settings.refreshImportedFonts()
                statusBanner = "已导入并应用全局字体「\(imported.displayName)」"
            } catch {
                statusBanner = "字体导入失败：\(error.localizedDescription)"
            }
        }
    }
}
