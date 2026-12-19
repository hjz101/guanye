import SwiftUI
import UIKit

enum EditorialPostcardFormat: String, CaseIterable, Identifiable, Sendable {
    case xiaohongshu3x4 = "3:4 精装明信片"
    case reviewPoster = "书籍评测长图"

    var id: String { rawValue }

    /// Logical point size rendered at `scale = 3.0` (`360×480` -> `1080×1440` exact 3:4).
    var canvasPointSize: CGSize {
        switch self {
        case .xiaohongshu3x4: return CGSize(width: 360, height: 480)
        case .reviewPoster: return CGSize(width: 360, height: 640)
        }
    }
}

struct EditorialPostcardPayload: Sendable {
    let bookTitle: String
    let author: String
    let chapterTitle: String
    let excerpt: String
    let shortReview: String
    let starRating: Int
    let readingMinutes: Int
    let highlights: [String]
    let date: Date

    init(
        bookTitle: String,
        author: String,
        chapterTitle: String = "",
        excerpt: String,
        shortReview: String = "",
        starRating: Int = 0,
        readingMinutes: Int = 0,
        highlights: [String] = [],
        date: Date = .now
    ) {
        self.bookTitle = bookTitle
        self.author = author
        self.chapterTitle = chapterTitle
        self.excerpt = excerpt
        self.shortReview = shortReview
        self.starRating = min(max(starRating, 0), 5)
        self.readingMinutes = max(0, readingMinutes)
        self.highlights = highlights
        self.date = date
    }
}

/// Editorial 3:4 hardcover postcard & long-form book review poster view honoring `AppSkinPalette`.
struct EditorialPostcardView: View {
    let payload: EditorialPostcardPayload
    let format: EditorialPostcardFormat
    let palette: AppSkinPalette

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy.MM.dd"
        return f
    }()

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [palette.canvasTop, palette.canvasBottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            // Outer editorial frame
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(palette.inkPrimary.opacity(0.16), lineWidth: 1)
                .padding(14)

            VStack(alignment: .leading, spacing: 14) {
                topHeaderRow

                if format == .xiaohongshu3x4 {
                    postcardMainBody
                } else {
                    reviewPosterMainBody
                }

                Spacer(minLength: 4)

                Rectangle()
                    .fill(palette.inkPrimary.opacity(0.12))
                    .frame(height: 0.7)

                footerRow
            }
            .padding(26)
        }
        .frame(width: format.canvasPointSize.width, height: format.canvasPointSize.height)
        .clipped()
    }

    private var topHeaderRow: some View {
        HStack(alignment: .top, spacing: 12) {
            // Hardcover miniature spine card
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(palette.cardElevated)
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(palette.cardBorder, lineWidth: 0.8)
                    )
                Rectangle()
                    .fill(palette.accent.opacity(0.75))
                    .frame(width: 4)
                    .clipShape(RoundedRectangle(cornerRadius: 2))
                    .padding(.vertical, 5)
                    .padding(.leading, 4)

                VStack(alignment: .leading, spacing: 2) {
                    Text(payload.bookTitle)
                        .font(.bookSerif(size: 10, weight: .bold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                    Text(payload.author.isEmpty ? "佚名" : payload.author)
                        .font(.system(size: 7.5))
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                }
                .padding(.leading, 11)
                .padding(.trailing, 5)
                .padding(.vertical, 6)
            }
            .frame(width: 52, height: 70)

            VStack(alignment: .leading, spacing: 4) {
                Text("《\(payload.bookTitle)》")
                    .font(.bookSerif(size: 16, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(1)

                Text(payload.author.isEmpty ? "佚名" : payload.author)
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    if payload.starRating > 0 {
                        HStack(spacing: 2) {
                            ForEach(1...5, id: \.self) { star in
                                Image(systemName: star <= payload.starRating ? "star.fill" : "star")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(star <= payload.starRating ? palette.accent : palette.inkMuted.opacity(0.4))
                            }
                        }
                    }
                    if payload.readingMinutes > 0 {
                        Text("已读 \(payload.readingMinutes) 分钟")
                            .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(palette.inkMuted)
                    }
                }
            }

            Spacer(minLength: 4)

            // Hand-stamped corner seal following active theme accent
            Text(format == .xiaohongshu3x4 ? "藏书\n摘记" : "书评\n手札")
                .font(.bookSerif(size: 9.5, weight: .bold))
                .multilineTextAlignment(.center)
                .foregroundStyle(palette.primaryButtonFg)
                .padding(.horizontal, 6)
                .padding(.vertical, 5)
                .background(palette.accent, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
    }

    private var postcardMainBody: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("「\(payload.excerpt)」")
                .font(.literalSerif(size: 16.5, weight: .regular))
                .lineSpacing(8)
                .foregroundStyle(palette.inkPrimary)
                .lineLimit(10)
                .frame(maxWidth: .infinity, alignment: .leading)

            if !payload.shortReview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(palette.accent)
                        .frame(width: 2.5)
                    Text(payload.shortReview)
                        .font(.caption)
                        .lineSpacing(4)
                        .foregroundStyle(palette.inkSecondary)
                        .lineLimit(4)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.cardElevated.opacity(0.8), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    private var reviewPosterMainBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !payload.shortReview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("个人短评")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.accent)
                    Text(payload.shortReview)
                        .font(.subheadline)
                        .lineSpacing(5)
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(5)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.cardElevated.opacity(0.85), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            let items = payload.highlights.isEmpty ? [payload.excerpt] : Array(payload.highlights.prefix(4))
            VStack(alignment: .leading, spacing: 8) {
                Text("高光摘录（\(items.count)）")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.accent)

                ForEach(Array(items.enumerated()), id: \.offset) { idx, quote in
                    HStack(alignment: .top, spacing: 8) {
                        Text(String(format: "%02d", idx + 1))
                            .font(.system(size: 10, weight: .bold).monospacedDigit())
                            .foregroundStyle(palette.accent)
                            .padding(.top, 2)
                        Text(quote)
                            .font(.literalSerif(size: 13.5, weight: .regular))
                            .lineSpacing(5)
                            .foregroundStyle(palette.inkPrimary)
                            .lineLimit(4)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(10)
                    .background(palette.cardSurface.opacity(0.9), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
        }
    }

    private var footerRow: some View {
        HStack {
            Text(payload.chapterTitle.isEmpty ? "观页 · 书房藏签" : payload.chapterTitle)
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)
                .lineLimit(1)
            Spacer()
            Text(Self.dateFormatter.string(from: payload.date))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(palette.inkMuted)
        }
    }
}

/// Off-screen 3× Retina PNG renderer (`ImageRenderer`, `@MainActor`) for 3:4 postcards & review posters.
@MainActor
enum EditorialPostcardRenderer {
    static func renderPNGImage(
        payload: EditorialPostcardPayload,
        format: EditorialPostcardFormat,
        palette: AppSkinPalette,
        scale: CGFloat = 3.0
    ) -> UIImage? {
        let view = EditorialPostcardView(
            payload: payload,
            format: format,
            palette: palette
        )
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        renderer.proposedSize = ProposedViewSize(format.canvasPointSize)
        return renderer.uiImage
    }
}
