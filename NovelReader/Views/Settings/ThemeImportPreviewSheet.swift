import SwiftUI
import UIKit

/// Preview-before-save sheet displayed when importing a `.qtheme` archive, JSON file, or share code.
/// Lets the user inspect Day/Night appearance, rename the theme, and confirm or cancel before saving.
struct ThemeImportPreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let staged: ThemeManager.StagedThemeImport
    let onCommit: (String) -> Void
    let onCancel: () -> Void

    @State private var draftName: String
    @State private var previewScheme: ColorScheme = .light
    @State private var handledDecision = false

    init(
        staged: ThemeManager.StagedThemeImport,
        onCommit: @escaping (String) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.staged = staged
        self.onCommit = onCommit
        self.onCancel = onCancel
        _draftName = State(initialValue: staged.pack.name)
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var previewPalette: AppSkinPalette {
        AppSkinPalette.palette(for: staged.pack, colorScheme: previewScheme)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Source & Extras Summary Card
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
                            Text("包含完整配色、玻璃风格与阅读纸张配置，取消后不会写入本地主题库。")
                                .font(.caption)
                                .foregroundStyle(palette.inkMuted)
                        }
                    }
                    .padding(14)
                    .studyCard(palette, cornerRadius: 16)

                    // Editable Name
                    VStack(alignment: .leading, spacing: 6) {
                        Text("入库主题名称")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkSecondary)
                        TextField("主题名称", text: $draftName)
                            .font(.subheadline)
                            .padding(10)
                            .studyCard(palette, cornerRadius: 12)
                    }

                    // Live Day / Night Preview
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

                    // Palette Swatch Summary
                    HStack(spacing: 10) {
                        swatchPill("强调色", color: previewPalette.accent)
                        swatchPill("画布色", color: previewPalette.canvasTop)
                        swatchPill("卡片面", color: previewPalette.cardSurface)
                        swatchPill("墨色", color: previewPalette.inkPrimary)
                    }
                    .padding(12)
                    .studyCard(palette, cornerRadius: 14)

                    // Action Buttons
                    HStack(spacing: 10) {
                        Button {
                            handledDecision = true
                            onCancel()
                            dismiss()
                        } label: {
                            Text("放弃导入")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.inkSecondary)
                                .frame(maxWidth: .infinity, minHeight: 46)
                                .background(palette.cardElevated, in: Capsule())
                        }
                        .buttonStyle(.plain)

                        Button {
                            handledDecision = true
                            onCommit(draftName)
                            dismiss()
                        } label: {
                            Label("保存并应用", systemImage: "checkmark.circle.fill")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 46)
                        }
                        .buttonStyle(LiquidGlassProminentButtonStyle(palette: palette))
                    }
                }
                .padding(16)
            }
            .groupedStudyCanvas(palette)
            .navigationTitle("试看导入主题")
            .navigationBarTitleDisplayMode(.inline)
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
