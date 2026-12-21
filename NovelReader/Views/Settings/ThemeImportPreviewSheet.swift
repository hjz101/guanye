import SwiftUI
import UIKit

/// User decisions captured from `ThemeImportPreviewSheet` before committing a staged theme import.
struct ThemeImportCommitOptions: Sendable {
    var customName: String
    var applyThemeNow: Bool
    var applyFontToReaderPSName: String?
    var applyFontToGlobalPSName: String?
}

/// Preview-before-save sheet displayed when importing a `.qtheme` archive, JSON file, or share code.
/// Lets the user inspect Day/Night appearance, rename the theme, optionally switch reading/global
/// fonts to bundled fonts, and either import-only or import-and-apply.
struct ThemeImportPreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let staged: ThemeManager.StagedThemeImport
    let onCommit: (ThemeImportCommitOptions) -> Void
    let onCancel: () -> Void

    @State private var draftName: String
    @State private var previewScheme: ColorScheme = .light
    @State private var handledDecision = false
    @State private var selectedFontPSName: String
    @State private var applyFontToReader: Bool
    @State private var applyFontToGlobal: Bool = false

    private let bundledFonts: [ImportedFont]

    init(
        staged: ThemeManager.StagedThemeImport,
        onCommit: @escaping (ThemeImportCommitOptions) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.staged = staged
        self.onCommit = onCommit
        self.onCancel = onCancel
        _draftName = State(initialValue: staged.pack.name)

        var fonts = staged.importedFonts
        if fonts.isEmpty,
           let presetPS = staged.pack.typographyPreset?.customFontPostScriptName,
           !presetPS.isEmpty,
           let matched = CustomFontManager.listImportedFonts().first(where: { $0.postScriptName == presetPS }) {
            fonts = [matched]
        }
        self.bundledFonts = fonts
        _selectedFontPSName = State(initialValue: fonts.first?.postScriptName ?? "")
        _applyFontToReader = State(initialValue: !fonts.isEmpty)
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var previewPalette: AppSkinPalette {
        AppSkinPalette.palette(for: staged.pack, colorScheme: previewScheme)
    }

    var body: some View {
        AnyView(
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        summaryCard
                        nameFieldSection
                        if !bundledFonts.isEmpty {
                            bundledFontsSection
                        }
                        livePreviewSection
                        swatchSummaryBar
                        actionButtonsBar
                    }
                    .padding(16)
                }
                .groupedStudyCanvas(palette)
                .navigationTitle("试看导入主题")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("取消") {
                            handledDecision = true
                            onCancel()
                            dismiss()
                        }
                        .foregroundStyle(palette.inkSecondary)
                    }
                }
                .onAppear {
                    previewScheme = colorScheme
                }
                .onDisappear {
                    if !handledDecision {
                        onCancel()
                    }
                }
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        )
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "eye.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.accent)
                Text("先试看，确认后再入库")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text(staged.sourceLabel)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(palette.accent.opacity(0.12), in: Capsule())
            }

            if let extras = staged.extrasSummaryText, !extras.isEmpty {
                Text("附加资源：\(extras)")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
            } else {
                Text("包含完整配色、玻璃风格与阅读纸张配置；可选择仅入库或立即应用。")
                    .font(.caption)
                    .foregroundStyle(palette.inkMuted)
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }

    private var nameFieldSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("入库主题名称")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkSecondary)
            TextField("主题名称", text: $draftName)
                .font(.subheadline)
                .padding(10)
                .studyCard(palette, cornerRadius: 12)
        }
    }

    private var bundledFontsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "textformat")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.accent)
                Text("主题自带字体")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text("\(bundledFonts.count) 款")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(palette.accent.opacity(0.12), in: Capsule())
            }

            if bundledFonts.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(bundledFonts) { font in
                            let isSelected = font.postScriptName == selectedFontPSName
                            Button {
                                selectedFontPSName = font.postScriptName
                            } label: {
                                Text(font.displayName)
                                    .font(.caption.weight(isSelected ? .semibold : .medium))
                                    .foregroundStyle(isSelected ? palette.accent : palette.inkSecondary)
                                    .padding(.horizontal, 12)
                                    .frame(minHeight: 36)
                                    .background(
                                        isSelected ? palette.accent.opacity(0.14) : palette.cardElevated,
                                        in: Capsule()
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            } else if let only = bundledFonts.first {
                Text(only.displayName)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.inkSecondary)
            }

            if !selectedFontPSName.isEmpty {
                Text("观页之间，墨韵流转 · Typography 123")
                    .font(.custom(selectedFontPSName, size: 15))
                    .foregroundStyle(palette.inkPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            Toggle(isOn: $applyFontToReader) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("直接设为阅读字体")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                    Text("仅替换正文阅读字体，不影响软件界面")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
            }
            .tint(palette.accent)

            Toggle(isOn: $applyFontToGlobal) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("直接设为全局字体")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                    Text("替换软件界面字体，与阅读字体相互独立")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
            }
            .tint(palette.accent)
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }

    private var livePreviewSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("实时阅读与界面预览")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                Spacer()
                Picker("模式", selection: $previewScheme) {
                    Text("日间").tag(ColorScheme.light)
                    Text("夜间").tag(ColorScheme.dark)
                }
                .pickerStyle(.segmented)
                .frame(width: 130)
            }

            ThemePaperSpecimenView(
                pack: staged.pack,
                colorScheme: previewScheme,
                assetStore: themeManager.assetStore,
                compact: false
            )
            .frame(height: 240)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(previewPalette.cardBorder, lineWidth: 0.9)
            )
        }
    }

    private var swatchSummaryBar: some View {
        HStack(spacing: 10) {
            swatchPill("强调色", color: previewPalette.accent)
            swatchPill("画布色", color: previewPalette.canvasTop)
            swatchPill("卡片面", color: previewPalette.cardSurface)
            swatchPill("墨色", color: previewPalette.inkPrimary)
        }
        .padding(12)
        .studyCard(palette, cornerRadius: 14)
    }

    private var actionButtonsBar: some View {
        HStack(spacing: 10) {
            Button {
                commit(applyThemeNow: false)
            } label: {
                Label("仅导入", systemImage: "tray.and.arrow.down")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(palette.cardElevated, in: Capsule())
                    .overlay(
                        Capsule()
                            .strokeBorder(palette.cardBorder, lineWidth: 0.8)
                    )
            }
            .buttonStyle(.plain)

            Button {
                commit(applyThemeNow: true)
            } label: {
                Label("导入并应用", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 46)
            }
            .buttonStyle(LiquidGlassProminentButtonStyle(palette: palette))
        }
    }

    private func commit(applyThemeNow: Bool) {
        handledDecision = true
        let readerFontPS = (!selectedFontPSName.isEmpty && applyFontToReader) ? selectedFontPSName : nil
        let globalFontPS = (!selectedFontPSName.isEmpty && applyFontToGlobal) ? selectedFontPSName : nil
        onCommit(
            ThemeImportCommitOptions(
                customName: draftName,
                applyThemeNow: applyThemeNow,
                applyFontToReaderPSName: readerFontPS,
                applyFontToGlobalPSName: globalFontPS
            )
        )
        dismiss()
    }

    private func swatchPill(_ label: String, color: Color) -> some View {
        VStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(color)
                .frame(height: 26)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(palette.cardBorder, lineWidth: 0.6)
                )
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(palette.inkSecondary)
            Text(UIColor(color).hexString)
                .font(.system(size: 8.5, design: .monospaced))
                .foregroundStyle(palette.inkMuted)
        }
        .frame(maxWidth: .infinity)
    }
}
