import SwiftUI
import UIKit

/// Realistic 3D cloth-bound hardcover book casing with spine crease, stacked paper edge thickness,
/// cinnabar publisher seal, vertical serif typography for coverless books, and ivory belly-band progress.
struct HardcoverBookView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager
    let book: Book
    var showBellyBand: Bool = true
    var cornerRadius: CGFloat = 8
    var explicitCoverStyle: CoverlessBookStyle? = nil

    private var activeCoverStyle: CoverlessBookStyle {
        explicitCoverStyle ?? themeManager.effectivePack(for: colorScheme).chrome.coverlessBookStyle
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            // Stacked paper page-edge depth peeking out on the right side
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.93, green: 0.90, blue: 0.84),
                            Color(red: 0.84, green: 0.80, blue: 0.73),
                            Color(red: 0.92, green: 0.89, blue: 0.83)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5)
                )
                .padding(.vertical, 3)
                .offset(x: 4.5)

            // Main front cover surface: lock layout strictly to proposed bounds via Color.clear.overlay
            // so high-res remote/local `.scaledToFill()` images NEVER expand HStack/ScrollView wider than screen.
            Color.clear
                .overlay {
                    coverContent
                }
                .clipped()
                .clipShape(
                    UnevenRoundedRectangle(
                        topLeadingRadius: 3,
                        bottomLeadingRadius: 3,
                        bottomTrailingRadius: cornerRadius,
                        topTrailingRadius: cornerRadius
                    )
                )
                .overlay(alignment: .leading) {
                    // Book spine bevel & hinge groove
                    HStack(spacing: 0) {
                        LinearGradient(
                            colors: [Color.black.opacity(0.32), Color.clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: 7)

                        Rectangle()
                            .fill(Color.white.opacity(0.22))
                            .frame(width: 1)

                        Rectangle()
                            .fill(Color.black.opacity(0.22))
                            .frame(width: 1.2)
                    }
                }
                .overlay {
                    UnevenRoundedRectangle(
                        topLeadingRadius: 3,
                        bottomLeadingRadius: 3,
                        bottomTrailingRadius: cornerRadius,
                        topTrailingRadius: cornerRadius
                    )
                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.6)
                }
                .overlay(alignment: .bottomLeading) {
                    if let badgeIcon = mediaOverlayIcon {
                        Image(systemName: badgeIcon)
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(5)
                            .background(.black.opacity(0.55), in: Circle())
                            .padding(.leading, 10)
                            .padding(.bottom, 6)
                    }
                }
        }
        .padding(.trailing, 4.5)
        .shadow(color: Color(red: 0.16, green: 0.11, blue: 0.06).opacity(0.24), radius: 8, x: 3, y: 6)
    }

    @ViewBuilder
    private var coverContent: some View {
        if let localRel = book.coverLocalPath,
           let uiImage = loadLocalCover(bookID: book.id, relativePath: localRel) {
            Image(uiImage: uiImage)
                .resizable()
                .scaledToFill()
        } else if let remoteStr = book.coverRemoteURL, !remoteStr.isEmpty {
            CachedCoverImage(urlString: remoteStr, referer: book.sourceIdentifier) {
                clothEditionCover
            }
        } else {
            clothEditionCover
        }
    }

    @ViewBuilder
    private var clothEditionCover: some View {
        switch activeCoverStyle {
        case .clothHardcover:
            classicClothCover
        case .threadBound:
            threadBoundAncientCover
        case .modernMinimal:
            modernEditorialCover
        }
    }

    private var threadBoundAncientCover: some View {
        let indigoTop = Color(red: 0.14, green: 0.22, blue: 0.34)
        let indigoBottom = Color(red: 0.09, green: 0.14, blue: 0.23)
        let slipBg = Color(red: 0.965, green: 0.94, blue: 0.88)
        let inkColor = Color(red: 0.17, green: 0.14, blue: 0.11)

        return ZStack(alignment: .leading) {
            LinearGradient(colors: [indigoTop, indigoBottom], startPoint: .topLeading, endPoint: .bottomTrailing)

            // 4 traditional white thread-binding stitches along left spine
            VStack(spacing: 0) {
                Spacer(minLength: 10)
                ForEach(0..<4, id: \.self) { idx in
                    HStack(spacing: 0) {
                        Rectangle()
                            .fill(Color.white.opacity(0.65))
                            .frame(width: 11, height: 1.2)
                        Circle()
                            .fill(Color.white.opacity(0.82))
                            .frame(width: 2.5, height: 2.5)
                    }
                    if idx < 3 {
                        Spacer(minLength: 8)
                    }
                }
                Spacer(minLength: 10)
            }
            .padding(.leading, 2)

            // Vertical paper stitch seam line
            Rectangle()
                .fill(Color.white.opacity(0.32))
                .frame(width: 0.9)
                .padding(.leading, 13.5)
                .padding(.vertical, 6)

            // Classic ivory title slip (`签条`) on upper-right
            HStack {
                Spacer()
                VStack(spacing: 4) {
                    VStack(spacing: 1.5) {
                        let chars = Array(book.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(6))
                        ForEach(Array(chars.enumerated()), id: \.offset) { _, ch in
                            Text(String(ch))
                                .font(.bookSerif(size: chars.count > 4 ? 10.5 : 12, weight: .bold))
                                .foregroundStyle(inkColor)
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 8)
                    .background(slipBg, in: RoundedRectangle(cornerRadius: 2))
                    .overlay(
                        RoundedRectangle(cornerRadius: 2)
                            .strokeBorder(inkColor.opacity(0.45), lineWidth: 0.7)
                            .padding(2)
                    )
                    Spacer()
                }
                .padding(.top, 11)
                .padding(.trailing, 10)
            }
        }
    }

    private var modernEditorialCover: some View {
        let style = clothPalette(for: book.title)
        let paperBg = Color(red: 0.965, green: 0.945, blue: 0.905)
        let inkPrimary = Color(red: 0.16, green: 0.13, blue: 0.10)
        let inkMuted = Color(red: 0.45, green: 0.39, blue: 0.32)

        return ZStack {
            paperBg
            VStack(alignment: .leading, spacing: 6) {
                Rectangle()
                    .fill(style.accent)
                    .frame(height: 4)

                Text(shortSourceBadge)
                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                    .foregroundStyle(style.accent)
                    .padding(.top, 2)

                Text(book.title)
                    .font(.bookSerif(size: 13.5, weight: .bold))
                    .foregroundStyle(inkPrimary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)

                Spacer(minLength: 4)

                Text(book.author)
                    .font(.system(size: 9))
                    .foregroundStyle(inkMuted)
                    .lineLimit(1)

                if showBellyBand {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(inkPrimary.opacity(0.10))
                            Capsule()
                                .fill(style.accent)
                                .frame(width: max(4, geo.size.width * book.readingProgress))
                        }
                    }
                    .frame(height: 2.5)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 10)
            .padding(.leading, 4)
        }
    }

    private var classicClothCover: some View {
        let style = clothPalette(for: book.title)
        let sealChar = String(book.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1))

        return ZStack {
            LinearGradient(
                colors: [style.top, style.bottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            // Subtle diagonal sheen evoking woven bookcloth
            LinearGradient(
                colors: [Color.white.opacity(0.08), Color.clear, Color.black.opacity(0.12)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            VStack(spacing: 0) {
                // Top metadata & cinnabar seal
                HStack(alignment: .top) {
                    Text(shortSourceBadge)
                        .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.82))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.14), in: Capsule())

                    Spacer(minLength: 2)

                    Text(sealChar.isEmpty ? "书" : sealChar)
                        .font(.bookSerif(size: 9.5, weight: .bold))
                        .foregroundStyle(Color(red: 0.99, green: 0.96, blue: 0.92))
                        .frame(width: 17, height: 17)
                        .background(Color(red: 0.72, green: 0.23, blue: 0.17), in: RoundedRectangle(cornerRadius: 2.5))
                }
                .padding(.top, 9)
                .padding(.leading, 14)
                .padding(.trailing, 8)

                Spacer(minLength: 4)

                // Classic vertical Chinese title layout
                VerticalChineseTitle(title: book.title)
                    .padding(.leading, 10)
                    .padding(.trailing, 4)

                Spacer(minLength: 4)

                // Ivory paper belly-band (书腰) showing reading percentage
                if showBellyBand {
                    VStack(spacing: 3) {
                        HStack {
                            Text("\(Int(book.readingProgress * 100))%")
                                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Color(red: 0.24, green: 0.19, blue: 0.14))
                            Spacer(minLength: 4)
                            Text(book.author)
                                .font(.system(size: 8.5))
                                .foregroundStyle(Color(red: 0.45, green: 0.38, blue: 0.31))
                                .lineLimit(1)
                        }
                        GeometryReader { barGeo in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(Color(red: 0.24, green: 0.19, blue: 0.14).opacity(0.14))
                                Capsule()
                                    .fill(style.accent)
                                    .frame(width: max(3, barGeo.size.width * book.readingProgress))
                            }
                        }
                        .frame(height: 2.5)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .padding(.leading, 4)
                    .background(Color(red: 0.97, green: 0.945, blue: 0.90).opacity(0.94))
                }
            }
        }
    }

    private var mediaOverlayIcon: String? {
        switch book.resolvedMediaCategory {
        case .novel: return nil
        case .audio: return "headphones"
        case .manga: return "photo.on.rectangle.angled"
        case .video: return "play.fill"
        }
    }

    private var shortSourceBadge: String {
        switch book.resolvedMediaCategory {
        case .audio: return "听书"
        case .manga: return "漫画"
        case .video: return "短剧"
        case .novel:
            switch book.sourceType {
            case .localTXT: return "TXT"
            case .localEPUB: return "EPUB"
            case .customAPI: return "API"
            default: return "书源"
            }
        }
    }

    private func loadLocalCover(bookID: UUID, relativePath: String) -> UIImage? {
        let dir = LocalFileStorage.booksRootDirectory.appendingPathComponent(bookID.uuidString, isDirectory: true)
        let url = dir.appendingPathComponent(relativePath)
        return UIImage(contentsOfFile: url.path)
    }

    private func clothPalette(for seed: String) -> (top: Color, bottom: Color, accent: Color) {
        let palettes: [(Color, Color, Color)] = [
            (Color(red: 0.18, green: 0.27, blue: 0.39), Color(red: 0.11, green: 0.17, blue: 0.27), Color(red: 0.77, green: 0.36, blue: 0.24)),
            (Color(red: 0.15, green: 0.31, blue: 0.29), Color(red: 0.09, green: 0.20, blue: 0.19), Color(red: 0.27, green: 0.62, blue: 0.56)),
            (Color(red: 0.48, green: 0.27, blue: 0.20), Color(red: 0.31, green: 0.16, blue: 0.12), Color(red: 0.83, green: 0.49, blue: 0.27)),
            (Color(red: 0.31, green: 0.25, blue: 0.41), Color(red: 0.19, green: 0.14, blue: 0.27), Color(red: 0.62, green: 0.49, blue: 0.79)),
            (Color(red: 0.36, green: 0.32, blue: 0.23), Color(red: 0.23, green: 0.20, blue: 0.14), Color(red: 0.78, green: 0.56, blue: 0.28)),
            (Color(red: 0.22, green: 0.28, blue: 0.24), Color(red: 0.14, green: 0.18, blue: 0.15), Color(red: 0.52, green: 0.65, blue: 0.49))
        ]
        var hash = 5381
        for byte in seed.utf8 {
            hash = ((hash << 5) &+ hash) &+ Int(byte)
        }
        return palettes[abs(hash) % palettes.count]
    }
}

/// Renders up to 7 characters vertically in classic Chinese book spine rhythm, falling back cleanly for English titles.
private struct VerticalChineseTitle: View {
    let title: String

    private var containsCJK: Bool {
        title.unicodeScalars.contains { $0.value >= 0x4E00 && $0.value <= 0x9FFF }
    }

    var body: some View {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if containsCJK {
            let chars = Array(trimmed.prefix(7))
            VStack(spacing: chars.count > 5 ? 1 : 2) {
                ForEach(Array(chars.enumerated()), id: \.offset) { _, ch in
                    Text(String(ch))
                        .font(.bookSerif(size: chars.count > 5 ? 12.5 : 14.5, weight: .semibold))
                        .foregroundStyle(Color(red: 0.98, green: 0.955, blue: 0.91))
                        .shadow(color: .black.opacity(0.32), radius: 1, y: 1)
                }
            }
        } else {
            Text(trimmed)
                .font(.bookSerif(size: 13, weight: .semibold))
                .foregroundStyle(Color(red: 0.98, green: 0.955, blue: 0.91))
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .padding(.horizontal, 6)
        }
    }
}

struct BookCardView: View {
    let book: Book
    let palette: AppSkinPalette

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .topTrailing) {
                HardcoverBookView(book: book)
                    .aspectRatio(0.70, contentMode: .fit)

                if book.unreadUpdateCount > 0 {
                    Text(book.unreadUpdateCount > 99 ? "99+" : "+\(book.unreadUpdateCount)")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color(red: 0.78, green: 0.22, blue: 0.16), in: Capsule())
                        .offset(x: -2, y: -4)
                }
            }

            HStack(spacing: 3) {
                if book.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(palette.accent)
                }
                Text(book.title)
                    .font(.bookSerif(size: 13.5, weight: .semibold))
                    .lineLimit(1)
                    .foregroundStyle(palette.inkPrimary)
            }
        }
    }
}

struct BookListRowView: View {
    let book: Book
    let palette: AppSkinPalette

    var body: some View {
        HStack(spacing: 14) {
            HardcoverBookView(book: book, showBellyBand: false, cornerRadius: 5)
                .frame(width: 52, height: 74)

            VStack(alignment: .leading, spacing: 5) {
                Text(book.title)
                    .font(.bookSerif(size: 16, weight: .semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(1)

                Text(book.author)
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)

                HStack(spacing: 8) {
                    let category = book.resolvedMediaCategory
                    Text(category == .novel ? book.sourceType.displayName : category.label)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(palette.accent.opacity(0.12), in: Capsule())

                    if book.totalChapters > 0 {
                        Text("第 \(book.currentChapterIndex + 1)/\(book.totalChapters) \(category.unitLabel) · \(Int(book.readingProgress * 100))%")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(palette.inkMuted)
                    }
                }
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(palette.inkMuted)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(palette.cardBorder, lineWidth: 0.8)
        )
    }
}
