import SwiftUI
import UIKit

/// Editorial vertical Bookcraft quote-card generator (`ImageRenderer` 3× Retina PNG) for sharing book excerpts.
struct QuoteCardSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let excerpt: String
    let noteText: String
    let bookTitle: String
    let author: String
    let chapterTitle: String
    var date: Date = .now

    enum CardStyle: String, CaseIterable, Identifiable {
        case currentTheme = "当前主题"
        case warmLinen = "暖麻宣纸"
        case parchment = "羊皮古卷"
        case celadon = "青瓷竹纸"
        case walnutNight = "深夜胡桃"

        var id: String { rawValue }
    }

    private struct ResolvedCardPalette {
        let bg: Color
        let ink: Color
        let muted: Color
        let accent: Color
        let texture: ReaderPaperTexture
        let isDark: Bool
    }

    private func resolvedPalette(for style: CardStyle) -> ResolvedCardPalette {
        switch style {
        case .currentTheme:
            let pack = themeManager.effectiveReaderPack(for: colorScheme)
            let isDark = (colorScheme == .dark)
            let linked = pack.readerPaper.resolvedPaperHexPair(isDark: isDark)
            let bg = linked.flatMap { UIColor(hexString: $0.backgroundHex) }.map { Color(uiColor: $0) }
                ?? palette.canvasTop
            let ink = linked.flatMap { UIColor(hexString: $0.textHex) }.map { Color(uiColor: $0) }
                ?? palette.inkPrimary
            let tex = pack.readerPaper.texture == .none ? .xuanPaper : pack.readerPaper.texture
            return ResolvedCardPalette(
                bg: bg,
                ink: ink,
                muted: ink.opacity(0.58),
                accent: palette.accent,
                texture: tex,
                isDark: isDark
            )
        case .warmLinen:
            let material = AppSkinPalette.QuotePaperColors.warmLinen
            return ResolvedCardPalette(bg: material.paper, ink: material.ink, muted: material.ink.opacity(0.56), accent: material.accent, texture: .xuanPaper, isDark: false)
        case .parchment:
            let material = AppSkinPalette.QuotePaperColors.parchment
            return ResolvedCardPalette(bg: material.paper, ink: material.ink, muted: material.ink.opacity(0.56), accent: material.accent, texture: .parchment, isDark: false)
        case .celadon:
            let material = AppSkinPalette.QuotePaperColors.celadon
            return ResolvedCardPalette(bg: material.paper, ink: material.ink, muted: material.ink.opacity(0.56), accent: material.accent, texture: .xuanPaper, isDark: false)
        case .walnutNight:
            let material = AppSkinPalette.QuotePaperColors.walnutNight
            return ResolvedCardPalette(bg: material.paper, ink: material.ink, muted: material.ink.opacity(0.56), accent: material.accent, texture: .kraft, isDark: true)
        }
    }

    @State private var selectedStyle: CardStyle = .currentTheme
    @State private var useEditorialPostcard = false
    @State private var postcardFormat: EditorialPostcardFormat = .xiaohongshu3x4
    @State private var shareImage: UIImage?
    @State private var showShareSheet = false
    @State private var feedbackText: String?

    init(excerpt: String, noteText: String, bookTitle: String, author: String, chapterTitle: String, date: Date = .now, initialStyle: CardStyle = .currentTheme) {
        self.excerpt = excerpt
        self.noteText = noteText
        self.bookTitle = bookTitle
        self.author = author
        self.chapterTitle = chapterTitle
        self.date = date
        _selectedStyle = State(initialValue: initialStyle)
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    Picker("卡片类型", selection: $useEditorialPostcard) {
                        Text("书房金句卡").tag(false)
                        Text("出版级明信片").tag(true)
                    }
                    .pickerStyle(.segmented)

                    if useEditorialPostcard {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(EditorialPostcardFormat.allCases) { fmt in
                                    let selected = (postcardFormat == fmt)
                                    Button {
                                        withAnimation(.easeInOut(duration: 0.18)) {
                                            postcardFormat = fmt
                                        }
                                    } label: {
                                        Text(fmt.rawValue)
                                            .font(.caption.weight(selected ? .semibold : .regular))
                                            .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                                            .padding(.horizontal, 12)
                                            .frame(minHeight: 44)
                                            .background(
                                                selected ? palette.primaryButtonBg : palette.cardElevated,
                                                in: Capsule()
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        EditorialPostcardView(
                            payload: postcardPayload,
                            format: postcardFormat,
                            palette: palette
                        )
                        .frame(maxWidth: 360)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .shadow(color: palette.shelfShadow.opacity(0.8), radius: 16, y: 8)
                    } else {
                        // Style switcher pills
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(CardStyle.allCases) { style in
                                    let selected = (selectedStyle == style)
                                    Button {
                                        withAnimation(.easeInOut(duration: 0.18)) {
                                            selectedStyle = style
                                        }
                                    } label: {
                                        Text(style.rawValue)
                                            .font(.caption.weight(selected ? .semibold : .regular))
                                            .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                                            .padding(.horizontal, 12)
                                            .frame(minHeight: 44)
                                            .background(
                                                selected ? palette.primaryButtonBg : palette.cardElevated,
                                                in: Capsule()
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        // Live Editorial Bookmark Card
                        cardCanvas(style: selectedStyle)
                            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                            .shadow(color: palette.shelfShadow.opacity(0.8), radius: 16, y: 8)
                    }

                    if let feedbackText {
                        Text(feedbackText)
                            .font(.caption)
                            .foregroundStyle(palette.accent)
                    }

                    // Share & Copy Buttons
                    HStack(spacing: 12) {
                        Button {
                            var plain = "「\(excerpt)」\n—— 《\(bookTitle)》"
                            if !author.isEmpty { plain += " · \(author)" }
                            if !noteText.isEmpty { plain += "\n批注：\(noteText)" }
                            UIPasteboard.general.string = plain
                            feedbackText = "已复制金句文字到剪贴板"
                        } label: {
                            Label("复制文字", systemImage: "doc.on.doc")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.inkPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .studyCard(palette, cornerRadius: 999)
                        }
                        .buttonStyle(.plain)

                        Button {
                            if let rendered = renderCardImage() {
                                shareImage = rendered
                                showShareSheet = true
                            }
                        } label: {
                            Label("生成并分享卡片", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                    }
                }
                .padding(18)
            }
            .studyCanvas(palette)
            .navigationTitle("书房金句卡片")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(palette.accent)
                }
            }
            .sheet(isPresented: $showShareSheet) {
                if let shareImage {
                    QuoteShareSheet(items: [shareImage])
                }
            }
        }
    }

    private static let cardDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy · MM · dd"
        return f
    }()

    private func cardCanvas(style: CardStyle) -> some View {
        let resolved = resolvedPalette(for: style)
        let dateStr = Self.cardDateFormatter.string(from: date)

        return ZStack {
            resolved.bg
            ProceduralPaperTextureView(texture: resolved.texture, intensity: 0.55, isDark: resolved.isDark)

            // Double classic bookcraft inner border
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(resolved.ink.opacity(0.18), lineWidth: 1.0)
                .padding(12)
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(resolved.ink.opacity(0.09), lineWidth: 0.6)
                .padding(16)

            VStack(alignment: .leading, spacing: 18) {
                // Header mark + seal
                HStack {
                    Text("「摘录」")
                        .font(.bookSerif(size: 13, weight: .semibold))
                        .foregroundStyle(resolved.accent)
                    Spacer()
                    Text(dateStr)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(resolved.muted)
                }

                // Main Quote Excerpt
                Text(excerpt)
                    .font(.literalSerif(size: 18, weight: .regular))
                    .lineSpacing(9)
                    .foregroundStyle(resolved.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if !noteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    HStack(alignment: .top, spacing: 8) {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(resolved.accent.opacity(0.75))
                            .frame(width: 2.5)
                        Text(noteText)
                            .font(.caption)
                            .lineSpacing(5)
                            .foregroundStyle(resolved.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 4)
                }

                Rectangle()
                    .fill(resolved.ink.opacity(0.14))
                    .frame(height: 0.7)

                // Footer book attribution + Cinnabar Stamp
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("《\(bookTitle)》")
                            .font(.bookSerif(size: 15, weight: .bold))
                            .foregroundStyle(resolved.ink)
                        let sub = [author, chapterTitle].filter { !$0.isEmpty }.joined(separator: " · ")
                        if !sub.isEmpty {
                            Text(sub)
                                .font(.caption2)
                                .foregroundStyle(resolved.muted)
                                .lineLimit(1)
                        }
                    }

                    Spacer()

                    if StudySealAchievementStore.shared.stampOnCardsEnabled {
                        let stamp = StudySealAchievementStore.shared.activeStampDescriptor
                        StudySealStampView(sealText: stamp.text, style: stamp.style, size: 38)
                    } else {
                        Text("观页")
                            .font(.bookSerif(size: 11, weight: .bold))
                            .foregroundStyle(AppSkinPalette.covers.highlight)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 5)
                            .background(resolved.accent, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                }
            }
            .padding(28)
        }
        .frame(maxWidth: .infinity)
    }

    private var postcardPayload: EditorialPostcardPayload {
        EditorialPostcardPayload(
            bookTitle: bookTitle,
            author: author,
            chapterTitle: chapterTitle,
            excerpt: excerpt,
            shortReview: noteText,
            date: date
        )
    }

    @MainActor
    private func renderCardImage() -> UIImage? {
        if useEditorialPostcard {
            return EditorialPostcardRenderer.renderPNGImage(
                payload: postcardPayload,
                format: postcardFormat,
                palette: palette,
                scale: 3.0
            )
        }
        let renderer = ImageRenderer(content: cardCanvas(style: selectedStyle).frame(width: 390))
        renderer.scale = 3.0
        return renderer.uiImage
    }
}

private struct QuoteShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
