import SwiftUI
import UIKit

// MARK: - Miniature Paper & Title Specimen Thumbnail

/// Visual book-page thumbnail showing a theme pack's actual paper color, texture,
/// wallpaper, chapter title decoration, and ink contrast.
struct ThemePaperSpecimenView: View {
    let pack: ThemePack
    let colorScheme: ColorScheme
    let assetStore: ThemeAssetStore
    let compact: Bool

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        let compiled = ThemeManager.shared.compiledSnapshot(for: pack).appearance(for: colorScheme)
        let previewPalette = compiled.palette
        let paperPair = pack.readerPaper.resolvedPaperHexPair(isDark: isDark)
        let paperBackground = paperPair.flatMap { UIColor(hexString: $0.backgroundHex) }.map(Color.init(uiColor:))
            ?? previewPalette.canvasTop
        let paperInk = paperPair.flatMap { UIColor(hexString: $0.textHex) }.map(Color.init(uiColor:))
            ?? previewPalette.inkPrimary
        let accent = previewPalette.accent
        let accentUI = UIColor(accent)
        let paperBgUI = UIColor(paperBackground)
        let paperInkUI = UIColor(paperInk)
        let css = compiled.readerCSS
        let bgFilename = pack.readerPaper.resolvedBackgroundImageFilename(isDark: isDark)
            ?? pack.chrome.resolvedBackgroundImageFilename(isDark: isDark)

        ZStack {
            paperBackground

            if let bgFilename, !bgFilename.isEmpty {
                ThemeAssetThumbnailView(
                    filename: bgFilename,
                    assetStore: assetStore,
                    maxPixelSize: compact ? 300 : 480,
                    contentMode: .fill,
                    placeholderColor: .clear
                )
                .opacity(1.0 - min(max(pack.readerPaper.backgroundOverlayOpacity * 0.65, 0.12), 0.72))
            }

            if pack.readerPaper.texture != .none {
                ProceduralPaperTextureView(
                    texture: pack.readerPaper.texture,
                    intensity: pack.readerPaper.textureIntensity,
                    isDark: isDark
                )
            }

            LinearGradient(
                colors: [
                    Color.clear,
                    paperBackground.opacity(isDark ? 0.35 : 0.28)
                ],
                startPoint: .center,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            VStack(alignment: .leading, spacing: compact ? 5 : 6) {
                ReaderCSSChapterTitleView(
                    rawTitle: "第一章 暮色",
                    splitChapterNumber: false,
                    titleBlock: css.chapterTitle,
                    kickerBlock: css.chapterKicker,
                    baseFont: UIFont.systemFont(ofSize: 14),
                    fallbackTitleSize: 18,
                    accent: accentUI,
                    ink: paperInkUI,
                    secondaryInk: paperInkUI.withAlphaComponent(0.65),
                    paper: paperBgUI,
                    compact: true
                )

                VStack(alignment: .leading, spacing: 3.5) {
                    Text("立秋后的长安城，")
                        .font(.literalSerif(size: compact ? 9.5 : 10, weight: .regular))
                        .foregroundStyle(paperInk.opacity(0.85))
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        Text("灯笼亮了，书页微暖。")
                            .font(.literalSerif(size: compact ? 9.5 : 10, weight: .regular))
                            .foregroundStyle(
                                pack.readerPaper.dialogueColorHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) }
                                    ?? paperInk.opacity(0.72)
                            )
                            .lineLimit(1)

                        ReaderCSSCommentBubbleView(
                            count: 12,
                            block: css.commentBubble,
                            baseFont: UIFont.systemFont(ofSize: 12),
                            accent: accentUI,
                            ink: paperInkUI,
                            secondaryInk: paperInkUI.withAlphaComponent(0.65),
                            paper: paperBgUI,
                            compact: true
                        )
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Spacer(minLength: 0)
            }
            .padding(compact ? 11 : 10)
        }
    }
}
