import SwiftUI
import UIKit

/// Renders a high-resolution vertical preview color-card poster for any `ThemePack`
/// showing Day & Night reader specimens, key palette hex swatches, glass style, and app colophon.
@MainActor
enum ThemePosterRenderer {

    /// Generates a temporary PNG file URL suitable for `ShareActivitySheet` / system share sheet.
    static func renderPosterPNGURL(for pack: ThemePack, assetStore: ThemeAssetStore) -> URL? {
        guard let image = renderPosterImage(for: pack, assetStore: assetStore),
              let pngData = image.pngData() else { return nil }
        let safeName = pack.name
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let filename = "\(safeName.isEmpty ? "GuanyeTheme" : safeName)-色卡海报.png"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
        do {
            try pngData.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    static func renderPosterImage(for pack: ThemePack, assetStore: ThemeAssetStore) -> UIImage? {
        let view = ThemeColorCardPosterView(pack: pack, assetStore: assetStore)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 3.0
        return renderer.uiImage
    }
}

private struct ThemeColorCardPosterView: View {
    let pack: ThemePack
    let assetStore: ThemeAssetStore

    private var lightPalette: AppSkinPalette {
        AppSkinPalette.palette(for: pack, colorScheme: .light)
    }

    private var darkPalette: AppSkinPalette {
        AppSkinPalette.palette(for: pack, colorScheme: .dark)
    }

    private var swatches: [(label: String, color: Color, hex: String)] {
        let lp = lightPalette
        let dp = darkPalette
        return [
            ("强调色", lp.accent, UIColor(lp.accent).hexString),
            ("日间画布", lp.canvasTop, UIColor(lp.canvasTop).hexString),
            ("日间卡片", lp.cardSurface, UIColor(lp.cardSurface).hexString),
            ("夜间画布", dp.canvasTop, UIColor(dp.canvasTop).hexString),
            ("夜间强调", dp.accent, UIColor(dp.accent).hexString)
        ]
    }

    var body: some View {
        let p = lightPalette
        VStack(alignment: .leading, spacing: 18) {
            // Top Header
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("GUANYE THEME SPECIMEN")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .tracking(1.6)
                        .foregroundStyle(p.accent)

                    Text(pack.name)
                        .font(.system(size: 28, weight: .bold, design: .serif))
                        .foregroundStyle(p.inkPrimary)
                        .lineLimit(2)

                    if !pack.tagline.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(pack.tagline)
                            .font(.system(size: 12.5, weight: .regular))
                            .foregroundStyle(p.inkSecondary)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 10)
                VStack(alignment: .trailing, spacing: 4) {
                    Text(pack.chrome.glassStyle.displayName)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(p.primaryButtonFg)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(p.accent, in: Capsule())

                    Text(pack.baseSkin.displayName)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(p.inkMuted)
                }
            }

            // Dual Day / Night Reader Specimens Side-by-Side
            HStack(spacing: 12) {
                specimenColumn(title: "日间阅读", scheme: .light, border: lightPalette.cardBorder)
                specimenColumn(title: "夜间阅读", scheme: .dark, border: darkPalette.cardBorder)
            }

            // Color Swatches Strip with HEX Codes
            VStack(alignment: .leading, spacing: 8) {
                Text("主题色卡")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(p.inkSecondary)

                HStack(spacing: 8) {
                    ForEach(swatches, id: \.label) { item in
                        VStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(item.color)
                                .frame(height: 36)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(p.cardBorder, lineWidth: 0.7)
                                )
                            Text(item.label)
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(p.inkPrimary)
                                .lineLimit(1)
                            Text(item.hex)
                                .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(p.inkMuted)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(12)
            .background(p.cardSurface.opacity(0.92), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(p.cardBorder, lineWidth: 0.7)
            )

            // Colophon Footer
            HStack {
                Text("观页 · 书房主题工坊")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(p.inkSecondary)
                Spacer()
                Text("支持导出 .qtheme 完整主题包与口令分享")
                    .font(.system(size: 10))
                    .foregroundStyle(p.inkMuted)
            }
        }
        .padding(22)
        .frame(width: 420)
        .background(
            LinearGradient(
                colors: [p.canvasTop, p.canvasBottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
    }

    private func specimenColumn(title: String, scheme: ColorScheme, border: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(lightPalette.inkSecondary)
            ThemePaperSpecimenView(
                pack: pack,
                colorScheme: scheme,
                assetStore: assetStore,
                compact: false
            )
            .frame(height: 220)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(border, lineWidth: 0.8)
            )
        }
        .frame(maxWidth: .infinity)
    }
}
