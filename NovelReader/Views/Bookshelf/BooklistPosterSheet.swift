import SwiftUI
import UIKit

/// Curated Booklist Poster Generator (2-9 shelf books + custom title + 1-line blurbs -> 3× Retina PNG).
struct BooklistPosterSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let books: [Book]

    @State private var posterTitle: String = "观页私人书单"
    @State private var posterSubtitle: String = "字句之间，自有山河"
    @State private var selectedBookIDs: [UUID] = []
    @State private var blurbsByBookID: [UUID: String] = [:]
    @State private var selectedStyle: QuoteCardSheet.CardStyle = .currentTheme
    @State private var shareImage: UIImage? = nil
    @State private var showShareSheet = false
    @State private var feedbackText: String? = nil

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var selectedBooks: [Book] {
        let lookup = Dictionary(uniqueKeysWithValues: books.map { ($0.id, $0) })
        return selectedBookIDs.compactMap { lookup[$0] }
    }

    private struct ResolvedPosterColors {
        let bg: Color
        let ink: Color
        let muted: Color
        let accent: Color
        let texture: ReaderPaperTexture
        let isDark: Bool
    }

    private func resolveColors(for style: QuoteCardSheet.CardStyle) -> ResolvedPosterColors {
        switch style {
        case .currentTheme:
            let pack = themeManager.effectiveReaderPack(for: colorScheme)
            let isDark = (colorScheme == .dark)
            let linked = pack.readerPaper.resolvedPaperHexPair(isDark: isDark)
            let bg = linked.flatMap { UIColor(hexString: $0.backgroundHex) }.map { Color(uiColor: $0) } ?? palette.canvasTop
            let ink = linked.flatMap { UIColor(hexString: $0.textHex) }.map { Color(uiColor: $0) } ?? palette.inkPrimary
            let tex = pack.readerPaper.texture == .none ? .xuanPaper : pack.readerPaper.texture
            return ResolvedPosterColors(bg: bg, ink: ink, muted: ink.opacity(0.58), accent: palette.accent, texture: tex, isDark: isDark)
        case .warmLinen:
            let m = AppSkinPalette.QuotePaperColors.warmLinen
            return ResolvedPosterColors(bg: m.paper, ink: m.ink, muted: m.ink.opacity(0.56), accent: m.accent, texture: .xuanPaper, isDark: false)
        case .parchment:
            let m = AppSkinPalette.QuotePaperColors.parchment
            return ResolvedPosterColors(bg: m.paper, ink: m.ink, muted: m.ink.opacity(0.56), accent: m.accent, texture: .parchment, isDark: false)
        case .celadon:
            let m = AppSkinPalette.QuotePaperColors.celadon
            return ResolvedPosterColors(bg: m.paper, ink: m.ink, muted: m.ink.opacity(0.56), accent: m.accent, texture: .xuanPaper, isDark: false)
        case .walnutNight:
            let m = AppSkinPalette.QuotePaperColors.walnutNight
            return ResolvedPosterColors(bg: m.paper, ink: m.ink, muted: m.ink.opacity(0.56), accent: m.accent, texture: .kraft, isDark: true)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // 1. Poster Title & Paper Style
                    VStack(alignment: .leading, spacing: 10) {
                        TextField("书单标题（如：2026 必看网文书单）", text: $posterTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                        TextField("一句话副标题 / 推荐语", text: $posterSubtitle)
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(QuoteCardSheet.CardStyle.allCases) { style in
                                    let active = (selectedStyle == style)
                                    Button {
                                        withAnimation(AppMotion.snappy) { selectedStyle = style }
                                    } label: {
                                        Text(style.rawValue)
                                            .font(.caption.weight(active ? .semibold : .regular))
                                            .foregroundStyle(active ? palette.primaryButtonFg : palette.inkPrimary)
                                            .padding(.horizontal, 12)
                                            .frame(minHeight: 32)
                                            .background(active ? palette.primaryButtonBg : palette.cardElevated, in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(14)
                    .studyCard(palette, cornerRadius: 16)

                    // 2. Book Picker (2-9 books)
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("挑选书单书籍（已选 \(selectedBookIDs.count)/9）")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkSecondary)
                            Spacer()
                            if selectedBookIDs.count > 0 {
                                Button("清空") {
                                    selectedBookIDs.removeAll()
                                }
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(palette.inkMuted)
                                .buttonStyle(.plain)
                            }
                        }

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(books.prefix(30)) { book in
                                    let isPicked = selectedBookIDs.contains(book.id)
                                    Button {
                                        toggleSelection(book.id)
                                    } label: {
                                        VStack(spacing: 4) {
                                            ZStack(alignment: .topTrailing) {
                                                HardcoverBookView(book: book, showBellyBand: false, cornerRadius: 5, showShadow: false)
                                                    .frame(width: 52, height: 72)
                                                if isPicked {
                                                    Image(systemName: "checkmark.circle.fill")
                                                        .font(.caption)
                                                        .foregroundStyle(palette.accent)
                                                        .background(Circle().fill(palette.canvasTop))
                                                        .offset(x: 4, y: -4)
                                                }
                                            }
                                            Text(book.title)
                                                .font(.system(size: 10, weight: isPicked ? .semibold : .regular))
                                                .foregroundStyle(isPicked ? palette.accent : palette.inkPrimary)
                                                .lineLimit(1)
                                                .frame(width: 58)
                                        }
                                        .padding(6)
                                        .background(
                                            isPicked ? palette.accent.opacity(0.12) : palette.cardElevated,
                                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        if !selectedBooks.isEmpty {
                            Divider().opacity(0.3)
                            ForEach(selectedBooks) { book in
                                HStack(spacing: 8) {
                                    Text("《\(book.title)》")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(palette.inkPrimary)
                                        .lineLimit(1)
                                        .frame(width: 96, alignment: .leading)
                                    TextField("一句话短评（可选）", text: Binding(
                                        get: { blurbsByBookID[book.id] ?? "" },
                                        set: { blurbsByBookID[book.id] = $0 }
                                    ))
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkSecondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                }
                            }
                        }
                    }
                    .padding(14)
                    .studyCard(palette, cornerRadius: 16)

                    // 3. Live Poster Preview
                    if !selectedBooks.isEmpty {
                        posterCanvas(style: selectedStyle)
                            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                            .shadow(color: palette.shelfShadow.opacity(0.8), radius: 14, y: 6)

                        if let feedbackText {
                            Text(feedbackText)
                                .font(.caption)
                                .foregroundStyle(palette.accent)
                        }

                        HStack(spacing: 12) {
                            Button {
                                if let img = renderPoster() {
                                    UIImageWriteToSavedPhotosAlbum(img, nil, nil, nil)
                                    feedbackText = "已保存高清书单海报到相册"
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
                                if let img = renderPoster() {
                                    shareImage = img
                                    showShareSheet = true
                                }
                            } label: {
                                Label("分享书单海报", systemImage: "square.and.arrow.up")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.primaryButtonFg)
                                    .frame(maxWidth: .infinity, minHeight: 46)
                                    .background(palette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(18)
            }
            .studyCanvas(palette)
            .navigationTitle("书单海报工坊")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.accent)
                }
            }
            .onAppear {
                if selectedBookIDs.isEmpty {
                    selectedBookIDs = books.prefix(min(4, books.count)).map(\.id)
                }
            }
            .sheet(isPresented: $showShareSheet) {
                if let img = shareImage {
                    NotesActivityShareSheet(items: [img])
                }
            }
        }
    }

    private func toggleSelection(_ id: UUID) {
        if let idx = selectedBookIDs.firstIndex(of: id) {
            selectedBookIDs.remove(at: idx)
        } else if selectedBookIDs.count < 9 {
            selectedBookIDs.append(id)
        }
    }

    private func posterCanvas(style: QuoteCardSheet.CardStyle) -> some View {
        let resolved = resolveColors(for: style)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: selectedBooks.count <= 2 ? 2 : 3)
        let dateText = DateFormatter.localizedString(from: .now, dateStyle: .medium, timeStyle: .none)

        return ZStack {
            resolved.bg
            ProceduralPaperTextureView(texture: resolved.texture, intensity: 0.5, isDark: resolved.isDark)

            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("观页书单 · CURATED SHELF")
                            .font(.system(size: 10, weight: .bold))
                            .tracking(1.6)
                            .foregroundStyle(resolved.accent)
                        Text(posterTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "观页私人书单" : posterTitle)
                            .font(.bookSerif(size: 22, weight: .bold))
                            .foregroundStyle(resolved.ink)
                        if !posterSubtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text(posterSubtitle)
                                .font(.caption)
                                .foregroundStyle(resolved.muted)
                        }
                    }
                    Spacer()
                    Text("荐")
                        .font(.bookSerif(size: 13, weight: .bold))
                        .foregroundStyle(AppSkinPalette.covers.highlight)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(resolved.accent, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }

                Rectangle()
                    .fill(resolved.ink.opacity(0.14))
                    .frame(height: 0.7)

                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(selectedBooks) { book in
                        VStack(alignment: .leading, spacing: 6) {
                            HardcoverBookView(book: book, showBellyBand: false, cornerRadius: 6)
                                .aspectRatio(0.70, contentMode: .fit)
                            Text(book.title)
                                .font(.bookSerif(size: 12.5, weight: .bold))
                                .foregroundStyle(resolved.ink)
                                .lineLimit(1)
                            let blurb = (blurbsByBookID[book.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                            Text(blurb.isEmpty ? (book.author.isEmpty ? "好书推荐" : book.author) : blurb)
                                .font(.system(size: 10.5))
                                .foregroundStyle(resolved.muted)
                                .lineLimit(2)
                        }
                    }
                }

                Rectangle()
                    .fill(resolved.ink.opacity(0.14))
                    .frame(height: 0.7)

                HStack {
                    Text("共收录 \(selectedBooks.count) 本 · \(dateText)")
                        .font(.caption2)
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

    @MainActor
    private func renderPoster() -> UIImage? {
        let renderer = ImageRenderer(content: posterCanvas(style: selectedStyle).frame(width: 390))
        renderer.scale = 3.0
        return renderer.uiImage
    }
}
