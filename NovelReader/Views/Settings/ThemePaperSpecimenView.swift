import SwiftUI
import UIKit

// MARK: - Miniature Paper & Title Specimen Thumbnail

/// Visual book-page thumbnail showing a theme pack's actual paper color, texture,
/// vector backdrop artwork, wallpaper, chapter title decoration, and ink contrast.
struct ThemePaperSpecimenView: View {
    let pack: ThemePack
    let colorScheme: ColorScheme
    let assetStore: ThemeAssetStore
    let compact: Bool

    private var isDark: Bool { colorScheme == .dark }

    private var previewPalette: AppSkinPalette {
        AppSkinPalette.palette(for: pack, colorScheme: colorScheme)
    }

    private var paperBackground: Color {
        if let pair = pack.readerPaper.resolvedPaperHexPair(isDark: isDark),
           let ui = UIColor(hexString: pair.backgroundHex) {
            return Color(uiColor: ui)
        }
        return previewPalette.canvasTop
    }

    private var paperInk: Color {
        if let pair = pack.readerPaper.resolvedPaperHexPair(isDark: isDark),
           let ui = UIColor(hexString: pair.textHex) {
            return Color(uiColor: ui)
        }
        return previewPalette.inkPrimary
    }

    private var titleColor: Color {
        pack.chapterTitle.colorHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) } ?? paperInk
    }

    var body: some View {
        let accent = previewPalette.accent
        let bgFilename = pack.readerPaper.resolvedBackgroundImageFilename(isDark: isDark)
            ?? pack.chrome.backgroundImageFilename

        ZStack {
            paperBackground

            if let img = assetStore.image(named: bgFilename) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .opacity(1.0 - min(max(pack.readerPaper.backgroundOverlayOpacity * 0.65, 0.12), 0.72))
            }

            if pack.readerPaper.texture != .none {
                ProceduralPaperTextureView(
                    texture: pack.readerPaper.texture,
                    intensity: pack.readerPaper.textureIntensity,
                    isDark: isDark
                )
            }

            if pack.readerPaper.backdropArtwork != .none {
                ReaderBackdropArtworkView(
                    artwork: pack.readerPaper.backdropArtwork,
                    accentColor: accent,
                    inkColor: paperInk,
                    isDark: isDark
                )
            }

            VStack(alignment: pack.chapterTitle.alignment == .center ? .center : .leading, spacing: compact ? 5 : 6) {
                // Miniature chapter title with decoration
                VStack(alignment: pack.chapterTitle.alignment == .center ? .center : .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        if pack.chapterTitle.decoration == .cinnabarStamp {
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(accent)
                                .frame(width: 2.5, height: compact ? 11 : 13)
                        }
                        Text("第一章 暮色")
                            .font(.bookSerif(size: compact ? 11.5 : 12.5, weight: pack.chapterTitle.isBold ? .bold : .regular))
                            .foregroundStyle(titleColor)
                            .lineLimit(1)
                    }

                    switch pack.chapterTitle.decoration {
                    case .thinLine:
                        Rectangle().fill(accent.opacity(0.6)).frame(width: 44, height: 1)
                    case .doubleBookLine:
                        VStack(spacing: 1.5) {
                            Rectangle().fill(accent.opacity(0.6)).frame(width: 58, height: 1)
                            Rectangle().fill(accent.opacity(0.3)).frame(width: 58, height: 0.6)
                        }
                    case .diamondOrnament:
                        HStack(spacing: 4) {
                            Rectangle().fill(accent.opacity(0.45)).frame(width: 18, height: 0.8)
                            Rectangle().fill(accent.opacity(0.85)).frame(width: 3.5, height: 3.5).rotationEffect(.degrees(45))
                            Rectangle().fill(accent.opacity(0.45)).frame(width: 18, height: 0.8)
                        }
                    default:
                        EmptyView()
                    }
                }
                .padding(.horizontal, pack.chapterTitle.decoration == .bannerTint ? 6 : 0)
                .padding(.vertical, pack.chapterTitle.decoration == .bannerTint ? 3 : 0)
                .background(
                    pack.chapterTitle.decoration == .bannerTint ? accent.opacity(isDark ? 0.2 : 0.12) : .clear,
                    in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                )

                // Crisp prose sample + comment bubble hint
                VStack(alignment: .leading, spacing: 3.5) {
                    Text("立秋后的长安城，")
                        .font(.bookSerif(size: compact ? 9.5 : 10, weight: .regular))
                        .foregroundStyle(paperInk.opacity(0.85))
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        Text("灯笼亮了，书页微暖。")
                            .font(.bookSerif(size: compact ? 9.5 : 10, weight: .regular))
                            .foregroundStyle(
                                pack.readerPaper.dialogueColorHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) }
                                    ?? paperInk.opacity(0.72)
                            )
                            .lineLimit(1)

                        Text(pack.commentStyle.bubbleStyle == .brackets ? "〔12〕" : "12")
                            .font(.system(size: 7.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(accent)
                            .padding(.horizontal, pack.commentStyle.bubbleStyle == .brackets ? 0 : 4)
                            .padding(.vertical, 1)
                            .background(
                                pack.commentStyle.bubbleStyle == .capsule || pack.commentStyle.bubbleStyle == .stamp
                                    ? accent.opacity(0.14)
                                    : .clear,
                                in: RoundedRectangle(cornerRadius: pack.commentStyle.bubbleStyle == .stamp ? 2.5 : 5)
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
