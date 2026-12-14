import SwiftUI
import UIKit

/// Side-by-side A/B visual comparison sheet for any two themes in Theme Studio.
struct ThemeABCompareSheet: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(ThemeManager.self) private var themeManager

    let initialLeftID: String
    let initialRightID: String
    let onApply: (ThemePack) -> Void

    @State private var leftID: String
    @State private var rightID: String
    @State private var previewDark: Bool
    @State private var initializedScheme = false

    init(initialLeftID: String, initialRightID: String, onApply: @escaping (ThemePack) -> Void) {
        self.initialLeftID = initialLeftID
        self.initialRightID = initialRightID
        self.onApply = onApply
        _leftID = State(initialValue: initialLeftID)
        _rightID = State(initialValue: initialRightID)
        _previewDark = State(initialValue: false)
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var previewScheme: ColorScheme {
        previewDark ? .dark : .light
    }

    private var leftPack: ThemePack {
        themeManager.allPacks.first(where: { $0.id == leftID }) ?? themeManager.allPacks.first ?? ThemePack.builtInPacks[0]
    }

    private var rightPack: ThemePack {
        themeManager.allPacks.first(where: { $0.id == rightID })
            ?? themeManager.allPacks.dropFirst().first
            ?? leftPack
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                // Top Mode Bar: Day/Night synced toggle + Swap button
                HStack(spacing: 10) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            previewDark.toggle()
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: previewDark ? "moon.stars.fill" : "sun.max.fill")
                                .font(.caption.weight(.semibold))
                            Text(previewDark ? "夜间对比中" : "日间对比中")
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 34)
                        .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                            let tmp = leftID
                            leftID = rightID
                            rightID = tmp
                        }
                    } label: {
                        Label("左右互换", systemImage: "arrow.left.arrow.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 34)
                            .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)

                // Side-by-Side Columns
                HStack(spacing: 10) {
                    compareColumn(title: "方案 A", selection: $leftID, pack: leftPack)
                    compareColumn(title: "方案 B", selection: $rightID, pack: rightPack)
                }
                .padding(.horizontal, 12)
                .frame(maxHeight: .infinity)
            }
            .padding(.bottom, 16)
            .groupedStudyCanvas(palette)
            .navigationTitle("双主题 A/B 对比")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(palette.inkSecondary)
                }
            }
            .onAppear {
                if !initializedScheme {
                    initializedScheme = true
                    previewDark = (colorScheme == .dark)
                }
            }
        }
    }

    private func compareColumn(title: String, selection: Binding<String>, pack: ThemePack) -> some View {
        let p = AppSkinPalette.palette(for: pack, colorScheme: previewScheme)
        let audit = ThemeContrastAuditor.audit(pack: pack)
        let modeAudit = audit.filter { $0.isDark == previewDark }
        let minRatio = modeAudit.map(\.ratio).min() ?? 7.0
        let healthy = minRatio >= 4.5

        return VStack(spacing: 10) {
            // Theme Picker Header
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(palette.inkMuted)
                Picker(title, selection: selection) {
                    ForEach(themeManager.allPacks) { candidate in
                        Text(candidate.name).tag(candidate.id)
                    }
                }
                .pickerStyle(.menu)
                .tint(palette.accent)
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .studyCard(palette, cornerRadius: 14)

            // Live Reader Paper Specimen
            ThemePaperSpecimenView(
                pack: pack,
                colorScheme: previewScheme,
                assetStore: themeManager.assetStore,
                compact: false
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(p.cardBorder, lineWidth: 0.8)
            )

            // Color Swatches & WCAG Contrast Score
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Circle().fill(p.accent).frame(width: 12, height: 12)
                    Circle().fill(p.canvasTop).frame(width: 12, height: 12)
                        .overlay(Circle().strokeBorder(p.cardBorder, lineWidth: 0.6))
                    Circle().fill(p.cardSurface).frame(width: 12, height: 12)
                        .overlay(Circle().strokeBorder(p.cardBorder, lineWidth: 0.6))
                    Circle().fill(p.inkPrimary).frame(width: 12, height: 12)
                    Spacer()
                    Text(pack.chrome.glassStyle.displayName)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                }

                HStack(spacing: 4) {
                    Image(systemName: healthy ? "checkmark.shield.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(healthy ? .green : .orange)
                    Text("最低对比度 \(String(format: "%.1f", minRatio)):1")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(healthy ? palette.inkSecondary : .orange)
                }
            }
            .padding(9)
            .studyCard(palette, cornerRadius: 12)

            // One-Tap Apply Button
            Button {
                onApply(pack)
                dismiss()
            } label: {
                Text("选用此主题")
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 38)
            }
            .buttonStyle(LiquidGlassProminentButtonStyle(palette: p))
        }
    }
}
