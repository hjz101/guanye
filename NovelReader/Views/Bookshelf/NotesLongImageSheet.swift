import SwiftUI
import UIKit

/// Multi-quote vertical Bookcraft long-image generator (`ImageRenderer` 2.5× Retina PNG)
/// rendering up to 15 curated highlights & notes into a single shareable book-digest scroll.
struct NotesLongImageSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let entries: [NotesExportEntry]
    let title: String

    static let maxRenderedEntries = 15

    @State private var selectedStyle: QuoteCardSheet.CardStyle = .currentTheme
    @State private var renderedImage: UIImage? = nil
    @State private var showShareSheet = false
    @State private var feedbackText: String? = nil

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var displayedEntries: [NotesExportEntry] {
        Array(entries.prefix(Self.maxRenderedEntries))
    }

    private struct ResolvedStyle {
        let bg: Color
        let ink: Color
        let muted: Color
        let accent: Color
        let texture: ReaderPaperTexture
        let isDark: Bool
    }

    private func resolveStyle(_ style: QuoteCardSheet.CardStyle) -> ResolvedStyle {
        switch style {
        case .currentTheme:
            let pack = themeManager.effectiveReaderPack(for: colorScheme)
            let isDark = (colorScheme == .dark)
            let linked = pack.readerPaper.resolvedPaperHexPair(isDark: isDark)
            let bg = linked.flatMap { UIColor(hexString: $0.backgroundHex) }.map { Color(uiColor: $0) } ?? palette.canvasTop
            let ink = linked.flatMap { UIColor(hexString: $0.textHex) }.map { Color(uiColor: $0) } ?? palette.inkPrimary
            let tex = pack.readerPaper.texture == .none ? .xuanPaper : pack.readerPaper.texture
            return ResolvedStyle(bg: bg, ink: ink, muted: ink.opacity(0.58), accent: palette.accent, texture: tex, isDark: isDark)
        case .warmLinen:
            let m = AppSkinPalette.QuotePaperColors.warmLinen
            return ResolvedStyle(bg: m.paper, ink: m.ink, muted: m.ink.opacity(0.56), accent: m.accent, texture: .xuanPaper, isDark: false)
        case .parchment:
            let m = AppSkinPalette.QuotePaperColors.parchment
            return ResolvedStyle(bg: m.paper, ink: m.ink, muted: m.ink.opacity(0.56), accent: m.accent, texture: .parchment, isDark: false)
        case .celadon:
            let m = AppSkinPalette.QuotePaperColors.celadon
            return ResolvedStyle(bg: m.paper, ink: m.ink, muted: m.ink.opacity(0.56), accent: m.accent, texture: .xuanPaper, isDark: false)
        case .walnutNight:
            let m = AppSkinPalette.QuotePaperColors.walnutNight
            return ResolvedStyle(bg: m.paper, ink: m.ink, muted: m.ink.opacity(0.56), accent: m.accent, texture: .kraft, isDark: true)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(QuoteCardSheet.CardStyle.allCases) { style in
                                let selected = (selectedStyle == style)
                                Button {
                                    withAnimation(AppMotion.snappy) { selectedStyle = style }
                                } label: {
                                    Text(style.rawValue)
                                        .font(.caption.weight(selected ? .semibold : .regular))
                                        .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                                        .padding(.horizontal, 12)
                                        .frame(minHeight: 34)
                                        .background(selected ? palette.primaryButtonBg : palette.cardElevated, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    longScrollCanvas(style: selectedStyle)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .shadow(color: palette.shelfShadow.opacity(0.75), radius: 14, y: 6)

                    if let feedbackText {
                        Text(feedbackText)
                            .font(.caption)
                            .foregroundStyle(palette.accent)
                    }

                    HStack(spacing: 12) {
                        Button {
                            if let image = renderLongImage() {
                                UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
                                feedbackText = "已保存长图书摘到相册"
                            } else {
                                feedbackText = "图片生成失败，请减少筛选条数后重试"
                            }
                        } label: {
                            Label("存至相册", systemImage: "photo.badge.arrow.down")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.inkPrimary)
                                .frame(maxWidth: .infinity, minHeight: 46)
                                .studyCard(palette, cornerRadius: 14)
                        }
                        .buttonStyle(.plain)

                        Button {
                            if let image = renderLongImage() {
                                renderedImage = image
                                showShareSheet = true
                            } else {
                                feedbackText = "图片生成失败，请重试"
                            }
                        } label: {
                            Label("分享长图", systemImage: "square.and.arrow.up")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.primaryButtonFg)
                                .frame(maxWidth: .infinity, minHeight: 46)
                                .background(palette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(18)
            }
            .studyCanvas(palette)
            .navigationTitle("长图书摘")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.accent)
                }
            }
            .sheet(isPresented: $showShareSheet) {
                if let image = renderedImage {
                    NotesActivityShareSheet(items: [image])
                }
            }
        }
    }

    private func longScrollCanvas(style: QuoteCardSheet.CardStyle) -> some View {
        let resolved = resolveStyle(style)
        let dateText = DateFormatter.localizedString(from: .now, dateStyle: .medium, timeStyle: .none)

        return ZStack {
            resolved.bg
            ProceduralPaperTextureView(texture: resolved.texture, intensity: 0.5, isDark: resolved.isDark)

            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("观页书房 · 读书摘录长卷")
                        .font(.caption2.weight(.semibold))
                        .tracking(1.5)
                        .foregroundStyle(resolved.accent)
                    Text(title)
                        .font(.bookSerif(size: 21, weight: .bold))
                        .foregroundStyle(resolved.ink)
                    Text("精选 \(displayedEntries.count) 条 · \(dateText)")
                        .font(.caption2)
                        .foregroundStyle(resolved.muted)
                }

                Rectangle()
                    .fill(resolved.ink.opacity(0.14))
                    .frame(height: 0.7)

                VStack(alignment: .leading, spacing: 16) {
                    ForEach(displayedEntries) { entry in
                        let barColor: Color = UIColor(hexString: entry.highlightColorHex)
                            .map { Color(uiColor: $0) } ?? resolved.accent
                        VStack(alignment: .leading, spacing: 7) {
                            if !entry.excerpt.isEmpty {
                                HStack(alignment: .top, spacing: 10) {
                                    RoundedRectangle(cornerRadius: 2)
                                        .fill(barColor)
                                        .frame(width: 3)
                                    Text(entry.excerpt)
                                        .font(.bookSerif(size: 14.5, weight: .regular))
                                        .lineSpacing(5.5)
                                        .foregroundStyle(resolved.ink)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            if !entry.note.isEmpty {
                                Text("批注：\(entry.note)")
                                    .font(.caption)
                                    .lineSpacing(3.5)
                                    .foregroundStyle(resolved.muted)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(resolved.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                            let attribution = ["《\(entry.bookTitle)》", entry.chapterTitle].filter { !$0.isEmpty }.joined(separator: " · ")
                            Text(attribution)
                                .font(.caption2)
                                .foregroundStyle(resolved.muted)
                        }

                        if entry.id != displayedEntries.last?.id {
                            Rectangle()
                                .fill(resolved.ink.opacity(0.08))
                                .frame(height: 0.5)
                        }
                    }
                }

                if entries.count > Self.maxRenderedEntries {
                    Text("其余 \(entries.count - Self.maxRenderedEntries) 条摘录可使用 Markdown / HTML 完整导出")
                        .font(.caption2)
                        .foregroundStyle(resolved.muted)
                }

                Rectangle()
                    .fill(resolved.ink.opacity(0.14))
                    .frame(height: 0.7)

                HStack {
                    Text("纸墨留痕 · 观页书房")
                        .font(.caption2)
                        .foregroundStyle(resolved.muted)
                    Spacer()
                    Text("观页")
                        .font(.bookSerif(size: 11, weight: .bold))
                        .foregroundStyle(AppSkinPalette.covers.highlight)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .background(resolved.accent, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
            }
            .padding(24)
        }
        .frame(maxWidth: .infinity)
    }

    @MainActor
    private func renderLongImage() -> UIImage? {
        let renderer = ImageRenderer(content: longScrollCanvas(style: selectedStyle).frame(width: 390))
        renderer.scale = 2.5
        return renderer.uiImage
    }
}

struct NotesActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
