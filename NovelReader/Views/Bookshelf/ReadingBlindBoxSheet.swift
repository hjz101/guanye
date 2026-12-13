import SwiftUI
import UIKit

/// "书荒盲盒" Daily Book Picker: interactive 3D flip-card draw from Want-to-Read,
/// Ripe Fattening Pool, Neglected Books, or All Shelf Books with tactile haptics.
struct ReadingBlindBoxSheet: View {
    enum PoolFilter: String, CaseIterable, Identifiable {
        case all = "全部藏书"
        case wantToRead = "想读清单"
        case ripeFattening = "养肥已满"
        case neglected = "久未翻开"

        var id: String { rawValue }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let books: [Book]
    let onOpenBook: (Book) -> Void

    @State private var selectedPool: PoolFilter = .all
    @State private var drawnBook: Book? = nil
    @State private var isFlipped = false
    @State private var flipRotation: Double = 0
    @State private var drawCount = 0

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var candidates: [Book] {
        let shelf = books.filter(\.isInBookshelf)
        let cutoff = Calendar.current.date(byAdding: .day, value: -14, to: .now) ?? .distantPast
        switch selectedPool {
        case .all:
            return shelf
        case .wantToRead:
            return shelf.filter { $0.readingStatus == .wantToRead || $0.currentChapterIndex == 0 }
        case .ripeFattening:
            return shelf.filter { $0.isFattenGoalReached || $0.readingStatus == .fattening }
        case .neglected:
            return shelf.filter { $0.lastReadAt < cutoff }
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                poolFilterBar

                Spacer(minLength: 4)

                ZStack {
                    if isFlipped, let book = drawnBook {
                        revealedCard(book: book)
                            .rotation3DEffect(.degrees(180), axis: (x: 0, y: 1, z: 0))
                    } else {
                        mysteryFrontCard
                    }
                }
                .rotation3DEffect(
                    .degrees(flipRotation),
                    axis: (x: 0, y: 1, z: 0),
                    perspective: 0.65
                )
                .frame(maxWidth: 320, maxHeight: 410)
                .onTapGesture {
                    if !isFlipped { drawRandomBook() }
                }

                Spacer(minLength: 4)

                actionButtons
            }
            .padding(20)
            .studyCanvas(palette)
            .navigationTitle("书荒盲盒 · 今日抽书")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private var poolFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(PoolFilter.allCases) { pool in
                    let active = (selectedPool == pool)
                    Button {
                        withAnimation(AppMotion.snappy) {
                            selectedPool = pool
                            isFlipped = false
                            flipRotation = 0
                            drawnBook = nil
                        }
                    } label: {
                        Text(pool.rawValue)
                            .font(.caption.weight(active ? .semibold : .regular))
                            .foregroundStyle(active ? palette.primaryButtonFg : palette.inkPrimary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(active ? palette.primaryButtonBg : palette.cardSurface, in: Capsule())
                            .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: active ? 0 : 0.7))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var mysteryFrontCard: some View {
        VStack(spacing: 16) {
            Image(systemName: "sparkles")
                .font(.system(size: 42, weight: .medium))
                .foregroundStyle(palette.accent)
                .symbolEffect(.pulse)

            Text("观页 · 书房盲盒")
                .font(.bookSerif(size: 22, weight: .bold))
                .foregroundStyle(palette.inkPrimary)

            Text(candidates.isEmpty
                 ? "当前筛选池里暂无符合条件的藏书"
                 : "池中共有 \(candidates.count) 册候选，轻点卡片抽取今日书缘")
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)

            if !candidates.isEmpty {
                Text("轻点翻牌")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(palette.accent.opacity(0.12), in: Capsule())
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
        .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(palette.accent.opacity(0.35), style: StrokeStyle(lineWidth: 1.2, dash: [6, 5]))
                .padding(10)
        )
        .shadow(color: palette.shelfShadow, radius: 18, y: 10)
    }

    private func revealedCard(book: Book) -> some View {
        VStack(spacing: 14) {
            Text("今日书缘 · 第 \(drawCount) 签")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(palette.accent)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(palette.accent.opacity(0.12), in: Capsule())

            HardcoverBookView(book: book, showBellyBand: false, cornerRadius: 10)
                .frame(width: 112, height: 156)
                .shadow(color: palette.shelfShadow, radius: 12, y: 6)

            VStack(spacing: 4) {
                Text(book.title)
                    .font(.bookSerif(size: 19, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)

                Text("\(book.author.isEmpty ? "佚名" : book.author) · 已读 \(Int(book.readingProgress * 100))%")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
            }

            if !book.intro.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(book.intro.trimmingCharacters(in: .whitespacesAndNewlines))
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
                    .lineLimit(3)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(22)
        .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .shadow(color: palette.shelfShadow, radius: 18, y: 10)
    }

    private var actionButtons: some View {
        HStack(spacing: 12) {
            if isFlipped, let book = drawnBook {
                Button {
                    drawRandomBook()
                } label: {
                    Label("再抽一张", systemImage: "dice")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(palette.cardSurface, in: Capsule())
                        .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: 0.8))
                }
                .buttonStyle(.plain)

                Button {
                    dismiss()
                    onOpenBook(book)
                } label: {
                    Label("立即开读", systemImage: "book.pages.fill")
                        .frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
            } else {
                Button {
                    drawRandomBook()
                } label: {
                    Label("抽取今日书缘", systemImage: "sparkles")
                        .frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                .disabled(candidates.isEmpty)
            }
        }
    }

    private func drawRandomBook() {
        let pool = candidates
        guard !pool.isEmpty else { return }

        let nextBook: Book
        if pool.count > 1, let current = drawnBook {
            let others = pool.filter { $0.id != current.id }
            nextBook = others.randomElement() ?? pool[0]
        } else {
            nextBook = pool.randomElement() ?? pool[0]
        }

        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        drawCount += 1

        if isFlipped {
            withAnimation(.easeIn(duration: 0.16)) {
                flipRotation = 90
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                drawnBook = nextBook
                withAnimation(.spring(response: 0.45, dampingFraction: 0.78)) {
                    flipRotation = 180
                }
            }
        } else {
            withAnimation(.easeIn(duration: 0.16)) {
                flipRotation = 90
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                drawnBook = nextBook
                isFlipped = true
                withAnimation(.spring(response: 0.45, dampingFraction: 0.78)) {
                    flipRotation = 180
                }
            }
        }
    }
}
