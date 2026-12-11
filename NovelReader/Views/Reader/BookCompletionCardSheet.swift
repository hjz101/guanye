import SwiftData
import SwiftUI
import UIKit

/// Snapshot of a book's reading statistics for the completion bookmark card.
struct BookCompletionSummary: Equatable, Sendable {
    let bookTitle: String
    let author: String
    let totalChapters: Int
    let totalReadingSeconds: Int
    let readingDays: Int
    let wordCount: Int
    let isWordCountEstimated: Bool
    let notesCount: Int
    let featuredQuote: String?
    let completedAt: Date
    let isCompletedBook: Bool

    var formattedDuration: String {
        let mins = max(1, totalReadingSeconds / 60)
        if totalReadingSeconds < 60 {
            return totalReadingSeconds > 0 ? "< 1 分钟" : "刚刚读完"
        }
        let hours = mins / 60
        let remMins = mins % 60
        if hours > 0 {
            return remMins > 0 ? "\(hours) 小时 \(remMins) 分" : "\(hours) 小时"
        }
        return "\(mins) 分钟"
    }

    var formattedWordCount: String {
        guard wordCount > 0 else { return "—" }
        let prefix = isWordCountEstimated ? "约 " : ""
        if wordCount >= 10_000 {
            return String(format: "%@%.1f 万字", prefix, Double(wordCount) / 10_000.0)
        }
        return "\(prefix)\(wordCount) 字"
    }

    /// Distinguishes local / completed books (auto-show completion card at book end)
    /// from ongoing online serial web novels (show unobtrusive bottom glass pill instead).
    static func isLikelyCompletedBook(_ book: Book) -> Bool {
        if book.readingStatus == .finished {
            return true
        }
        if !book.sourceType.isLegadoBacked && book.sourceType != .customAPI {
            return true
        }
        let completionMarkers = ["已完结", "完本", "全书完", "大结局", "终章", "完结"]
        let lastTitle = book.sortedChapters.last?.title ?? ""
        let haystack = "\(book.title) \(book.intro) \(lastTitle)"
        return completionMarkers.contains(where: { haystack.contains($0) })
    }

    @MainActor
    static func build(for book: Book, modelContext: ModelContext, now: Date = .now) -> BookCompletionSummary {
        let targetBookID = book.id
        let sessionDesc = FetchDescriptor<ReadingSession>(
            predicate: #Predicate { $0.bookID == targetBookID }
        )
        let sessions = (try? modelContext.fetch(sessionDesc)) ?? []
        let totalSeconds = sessions.reduce(0) { $0 + max(0, $1.durationSeconds) }
        let distinctDays = Set(sessions.map(\.dayKey).filter { !$0.isEmpty }).count

        let noteDesc = FetchDescriptor<LocalReaderNote>(
            predicate: #Predicate { $0.bookID == targetBookID },
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        let notes = (try? modelContext.fetch(noteDesc)) ?? []
        let featuredQuote = notes
            .first(where: { !$0.paragraphExcerpt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })?
            .paragraphExcerpt
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let orderedChapters = book.sortedChapters
        let cachedChars = orderedChapters.reduce(0) { acc, ch in
            acc + (ch.cachedContent?.count ?? 0)
        }
        let resolvedChapters = max(book.totalChapters, orderedChapters.count)
        let estimated = cachedChars == 0 && resolvedChapters > 0
        let finalWordCount = cachedChars > 0 ? cachedChars : resolvedChapters * 2800

        return BookCompletionSummary(
            bookTitle: book.title,
            author: book.author,
            totalChapters: resolvedChapters,
            totalReadingSeconds: totalSeconds,
            readingDays: max(distinctDays, totalSeconds > 0 ? 1 : 0),
            wordCount: finalWordCount,
            isWordCountEstimated: estimated,
            notesCount: notes.count,
            featuredQuote: featuredQuote.map { String($0.prefix(90)) },
            completedAt: now,
            isCompletedBook: isLikelyCompletedBook(book)
        )
    }
}

/// Shareable 3× Retina editorial Bookcraft bookmark card celebrating finishing a book
/// (or reaching the latest chapter of an ongoing serial).
struct BookCompletionCardSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext
    @Environment(ThemeManager.self) private var themeManager

    let book: Book
    @State private var summary: BookCompletionSummary? = nil
    @State private var selectedStyle: QuoteCardSheet.CardStyle = .currentTheme
    @State private var shareImage: UIImage? = nil
    @State private var showShareSheet = false
    @State private var feedbackText: String? = nil

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private struct ResolvedCardColors {
        let bg: Color
        let ink: Color
        let muted: Color
        let accent: Color
        let texture: ReaderPaperTexture
        let isDark: Bool
    }

    private func resolveColors(for style: QuoteCardSheet.CardStyle) -> ResolvedCardColors {
        switch style {
        case .currentTheme:
            let pack = themeManager.effectiveReaderPack(for: colorScheme)
            let isDark = (colorScheme == .dark)
            let linked = pack.readerPaper.resolvedPaperHexPair(isDark: isDark)
            let bg = linked.flatMap { UIColor(hexString: $0.backgroundHex) }.map { Color(uiColor: $0) } ?? palette.canvasTop
            let ink = linked.flatMap { UIColor(hexString: $0.textHex) }.map { Color(uiColor: $0) } ?? palette.inkPrimary
            let tex = pack.readerPaper.texture == .none ? .xuanPaper : pack.readerPaper.texture
            return ResolvedCardColors(bg: bg, ink: ink, muted: ink.opacity(0.58), accent: palette.accent, texture: tex, isDark: isDark)
        case .warmLinen:
            let m = AppSkinPalette.QuotePaperColors.warmLinen
            return ResolvedCardColors(bg: m.paper, ink: m.ink, muted: m.ink.opacity(0.56), accent: m.accent, texture: .xuanPaper, isDark: false)
        case .parchment:
            let m = AppSkinPalette.QuotePaperColors.parchment
            return ResolvedCardColors(bg: m.paper, ink: m.ink, muted: m.ink.opacity(0.56), accent: m.accent, texture: .parchment, isDark: false)
        case .celadon:
            let m = AppSkinPalette.QuotePaperColors.celadon
            return ResolvedCardColors(bg: m.paper, ink: m.ink, muted: m.ink.opacity(0.56), accent: m.accent, texture: .xuanPaper, isDark: false)
        case .walnutNight:
            let m = AppSkinPalette.QuotePaperColors.walnutNight
            return ResolvedCardColors(bg: m.paper, ink: m.ink, muted: m.ink.opacity(0.56), accent: m.accent, texture: .kraft, isDark: true)
        }
    }

    var body: some View {
        let activeSummary = summary ?? BookCompletionSummary.build(for: book, modelContext: modelContext)
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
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

                    cardCanvas(summary: activeSummary, style: selectedStyle)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .shadow(color: palette.shelfShadow.opacity(0.8), radius: 16, y: 8)

                    if let feedbackText {
                        Text(feedbackText)
                            .font(.caption)
                            .foregroundStyle(palette.accent)
                    }

                    HStack(spacing: 12) {
                        Button {
                            if let img = renderCardImage(summary: activeSummary) {
                                UIImageWriteToSavedPhotosAlbum(img, nil, nil, nil)
                                feedbackText = "已保存阅读纪念书签卡到相册"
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
                            if let img = renderCardImage(summary: activeSummary) {
                                shareImage = img
                                showShareSheet = true
                            }
                        } label: {
                            Label("分享纪念卡", systemImage: "square.and.arrow.up")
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
            .navigationTitle(activeSummary.isCompletedBook ? "完结纪念书签卡" : "阅读纪念书签卡")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.accent)
                }
            }
            .onAppear {
                summary = BookCompletionSummary.build(for: book, modelContext: modelContext)
            }
            .sheet(isPresented: $showShareSheet) {
                if let img = shareImage {
                    NotesActivityShareSheet(items: [img])
                }
            }
        }
    }

    private func cardCanvas(summary: BookCompletionSummary, style: QuoteCardSheet.CardStyle) -> some View {
        let resolved = resolveColors(for: style)
        let dateStr = DateFormatter.localizedString(from: summary.completedAt, dateStyle: .long, timeStyle: .none)

        return ZStack {
            resolved.bg
            ProceduralPaperTextureView(texture: resolved.texture, intensity: 0.52, isDark: resolved.isDark)

            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(summary.isCompletedBook ? "展卷终章 · 完结留念" : "已追至最新章 · 阶段留念")
                            .font(.caption2.weight(.semibold))
                            .tracking(1.6)
                            .foregroundStyle(resolved.accent)
                        Text(dateStr)
                            .font(.caption2)
                            .foregroundStyle(resolved.muted)
                    }
                    Spacer()
                    Text(summary.isCompletedBook ? "阅毕" : "追更")
                        .font(.bookSerif(size: 12, weight: .bold))
                        .foregroundStyle(AppSkinPalette.covers.highlight)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(resolved.accent, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }

                HStack(alignment: .top, spacing: 14) {
                    HardcoverBookView(book: book, showBellyBand: false, cornerRadius: 7)
                        .frame(width: 64, height: 88)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("《\(summary.bookTitle)》")
                            .font(.bookSerif(size: 19, weight: .bold))
                            .foregroundStyle(resolved.ink)
                            .lineLimit(2)
                        if !summary.author.isEmpty {
                            Text(summary.author)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(resolved.muted)
                                .lineLimit(1)
                        }
                        Text("共 \(summary.totalChapters) 章 · \(summary.formattedWordCount)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(resolved.muted)
                            .padding(.top, 2)
                    }
                    Spacer(minLength: 0)
                }

                // 3-Column Metrics Grid
                HStack(spacing: 10) {
                    metricBox(value: summary.formattedDuration, label: "累计阅读", colors: resolved)
                    metricBox(value: summary.readingDays > 0 ? "\(summary.readingDays) 天" : "1 天", label: "相伴天数", colors: resolved)
                    metricBox(value: "\(summary.notesCount) 条", label: "划线摘录", colors: resolved)
                }

                if let quote = summary.featuredQuote, !quote.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("书中拾句")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(resolved.accent)
                        HStack(alignment: .top, spacing: 8) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(resolved.accent.opacity(0.75))
                                .frame(width: 2.5)
                            Text(quote)
                                .font(.bookSerif(size: 13.5, weight: .regular))
                                .lineSpacing(5)
                                .foregroundStyle(resolved.ink.opacity(0.9))
                                .lineLimit(3)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(resolved.ink.opacity(0.055), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                Rectangle()
                    .fill(resolved.ink.opacity(0.14))
                    .frame(height: 0.7)

                HStack {
                    Text("一卷既终，余韵犹存")
                        .font(.bookSerif(size: 12, weight: .regular))
                        .foregroundStyle(resolved.muted)
                    Spacer()
                    Text("观页书房")
                        .font(.bookSerif(size: 11, weight: .bold))
                        .foregroundStyle(resolved.accent)
                }
            }
            .padding(24)
        }
        .frame(maxWidth: .infinity)
    }

    private func metricBox(value: String, label: String, colors: ResolvedCardColors) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value)
                .font(.system(size: 14, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(colors.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(label)
                .font(.caption2)
                .foregroundStyle(colors.muted)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(colors.ink.opacity(0.055), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @MainActor
    private func renderCardImage(summary: BookCompletionSummary) -> UIImage? {
        let renderer = ImageRenderer(content: cardCanvas(summary: summary, style: selectedStyle).frame(width: 390))
        renderer.scale = 3.0
        return renderer.uiImage
    }
}
