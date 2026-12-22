import SwiftUI
import UIKit

// MARK: - Shared Showcase Helpers

enum BookshelfShowcaseMeta {
    static func subtitle(for book: Book) -> (primary: String, accentText: String?) {
        let author = book.author.isEmpty ? book.sourceType.mediaCategory.label : book.author
        if book.unreadUpdateCount > 0 {
            return (author, "更新 \(book.unreadUpdateCount) 章")
        }
        if book.totalChapters > 0 {
            return (author, "已读 \(Int((book.readingProgress * 100).rounded()))%")
        }
        return (author, book.sourceType.mediaCategory.label)
    }

    static func currentChapterLine(for book: Book) -> String {
        let idx = book.currentChapterIndex
        if book.totalChapters > 0 {
            return "第 \(idx + 1) / \(book.totalChapters) 章 · 已读 \(Int((book.readingProgress * 100).rounded()))%"
        }
        return book.readingStatus.displayName
    }

    static func unreadBadgeText(for book: Book) -> String? {
        guard book.unreadUpdateCount > 0 else { return nil }
        return book.unreadUpdateCount > 99 ? "99+" : "\(book.unreadUpdateCount)"
    }
}

private struct ConditionalZoomTransitionSource: ViewModifier {
    let enabled: Bool
    let id: String
    let namespace: Namespace.ID

    func body(content: Content) -> some View {
        if enabled {
            content.matchedTransitionSource(id: id, in: namespace)
        } else {
            content
        }
    }
}

/// Shared active-book caption bar + open button + fullscreen/grid toggle + `< 03 / 12 >` pager stepper used across all 8 showcase layouts.
struct BookshelfShowcaseCaptionBar<MenuContent: View>: View {
    let book: Book
    let activeIndex: Int
    let totalCount: Int
    let canStepBackward: Bool
    let canStepForward: Bool
    let palette: AppSkinPalette
    let zoomSourceID: String
    let shelfNamespace: Namespace.ID
    var isFullscreen: Bool = false
    var attachZoomSource: Bool = true
    var enableStepKeyboardShortcuts: Bool = true
    var onToggleFullscreen: (() -> Void)? = nil
    let onOpenBook: (Book) -> Void
    let onStep: (Int) -> Void
    @ViewBuilder let contextMenuBuilder: (Book) -> MenuContent

    var body: some View {
        let meta = BookshelfShowcaseMeta.subtitle(for: book)
        VStack(spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                Button {
                    onOpenBook(book)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(book.title)
                            .font(.appTitle(size: 19, weight: .bold, palette: palette))
                            .foregroundStyle(palette.inkPrimary)
                            .lineLimit(1)

                        HStack(spacing: 6) {
                            Text(meta.primary)
                                .lineLimit(1)
                            if let accent = meta.accentText {
                                Text("·")
                                Text(accent)
                                    .foregroundStyle(book.unreadUpdateCount > 0 ? palette.accent : palette.inkSecondary)
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    onOpenBook(book)
                } label: {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .frame(width: 44, height: 44)
                        .liquidGlassSurface(palette, in: Circle(), interactive: true)
                }
                .buttonStyle(.plain)
                .ipadHoverLift()
                .keyboardShortcut(.return, modifiers: [])
                .accessibilityLabel("打开阅读《\(book.title)》")
            }
            .modifier(ConditionalZoomTransitionSource(enabled: attachZoomSource, id: zoomSourceID, namespace: shelfNamespace))
            .bookshelfBookLongPress(for: book) {
                contextMenuBuilder(book)
            }

            if totalCount > 1 || onToggleFullscreen != nil {
                HStack(spacing: 10) {
                    if let onToggleFullscreen {
                        Button {
                            onToggleFullscreen()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: isFullscreen ? "rectangle.split.1x2" : "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: 11, weight: .semibold))
                                Text(isFullscreen ? "显示网格" : "全屏展区")
                                    .font(.caption2.weight(.semibold))
                            }
                            .foregroundStyle(isFullscreen ? palette.accent : palette.inkSecondary)
                            .padding(.horizontal, 12)
                            .frame(height: 34)
                            .contentShape(Capsule())
                            .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(isFullscreen ? "切换为展区加藏书网格" : "切换为全屏沉浸展区")
                    }

                    Spacer(minLength: 4)

                    if totalCount > 1 {
                        HStack(spacing: 4) {
                            Button {
                                onStep(-1)
                            } label: {
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(canStepBackward ? palette.inkSecondary : palette.inkMuted)
                                    .frame(width: 36, height: 34)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(!canStepBackward)
                            .ipadHoverHighlight()
                            .modifier(ConditionalKeyShortcut(enabled: enableStepKeyboardShortcuts && canStepBackward, key: .leftArrow))
                            .accessibilityLabel("上一本书")

                            Text(String(format: "%02d / %02d", activeIndex + 1, totalCount))
                                .font(.caption.monospacedDigit().weight(.medium))
                                .foregroundStyle(palette.inkSecondary)
                                .frame(minWidth: 52)

                            Button {
                                onStep(1)
                            } label: {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(canStepForward ? palette.inkSecondary : palette.inkMuted)
                                    .frame(width: 36, height: 34)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(!canStepForward)
                            .ipadHoverHighlight()
                            .modifier(ConditionalKeyShortcut(enabled: enableStepKeyboardShortcuts && canStepForward, key: .rightArrow))
                            .accessibilityLabel("下一本书")
                        }
                        .padding(.horizontal, 4)
                        .liquidGlassSurface(palette, in: Capsule())
                    }
                }
            }
        }
        .padding(.horizontal, 2)
        .adaptiveCenteredContent(maxWidth: 680)
    }
}

private struct ConditionalKeyShortcut: ViewModifier {
    let enabled: Bool
    let key: KeyEquivalent

    func body(content: Content) -> some View {
        if enabled {
            content.keyboardShortcut(key, modifiers: [])
        } else {
            content
        }
    }
}

// MARK: - 1. 黑胶唱片箱 (Vinyl Crate Digging)

struct BookshelfVinylCrateView<MenuContent: View>: View {
    let books: [Book]
    let palette: AppSkinPalette
    let shelfNamespace: Namespace.ID
    var isFullscreen: Bool = false
    var onToggleFullscreen: (() -> Void)? = nil
    let onOpenBook: (Book) -> Void
    @ViewBuilder let contextMenuBuilder: (Book) -> MenuContent

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var activeIndex: Int = 0
    @State private var dragOffset: CGFloat = 0

    private var isWide: Bool { horizontalSizeClass == .regular }
    private var featured: [Book] { isFullscreen ? books : Array(books.prefix(isWide ? 16 : 12)) }
    private var safeIndex: Int {
        guard !featured.isEmpty else { return 0 }
        return min(max(0, activeIndex), featured.count - 1)
    }

    var body: some View {
        let list = featured
        let count = list.count
        let visibleDepth = min(isWide ? 8 : 6, count)
        let stageScale: CGFloat = isWide ? (isFullscreen ? 1.24 : 1.15) : (isFullscreen ? 1.10 : 1.0)
        let stageHeight: CGFloat = isWide ? (isFullscreen ? 510 : 400) : (isFullscreen ? 448 : 326)

        VStack(alignment: .leading, spacing: 14) {
            ZStack(alignment: .bottom) {
                // Back crate wall
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(palette.cardSurface.opacity(colorScheme == .dark ? 0.55 : 0.72))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(palette.cardBorder, lineWidth: 1)
                    )
                    .frame(width: 268, height: 156)
                    .offset(x: 16, y: -38)

                // Stacked books receding from front (depth 0) to back (depth 5)
                ForEach((0..<visibleDepth).reversed(), id: \.self) { depth in
                    let idx = (safeIndex + depth) % count
                    let book = list[idx]
                    let isFront = (depth == 0)
                    let pullProgress = isFront ? min(max(-dragOffset / 120, -0.35), 1.0) : 0
                    let xShift = CGFloat(depth) * 14 - 22
                    let yShift = -CGFloat(depth) * 18 - 22 + (isFront ? pullProgress * -26 : 0)
                    let scale = max(0.78, 1.0 - CGFloat(depth) * 0.036)

                    ZStack(alignment: .topTrailing) {
                        HStack(spacing: 0) {
                            HardcoverBookView(book: book, showBellyBand: false, cornerRadius: 8, showShadow: isFront)
                                .frame(width: 158, height: 214)

                            // Staggered right-side index spine strip for back books
                            if !isFront {
                                VStack(spacing: 4) {
                                    Text(String(format: "%02d", idx + 1))
                                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                        .foregroundStyle(palette.inkMuted)
                                    Text(book.title)
                                        .font(.system(size: 9.5, weight: .medium))
                                        .foregroundStyle(palette.inkSecondary)
                                        .lineLimit(5)
                                        .multilineTextAlignment(.center)
                                        .frame(width: 16)
                                    Spacer(minLength: 0)
                                }
                                .padding(.vertical, 8)
                                .frame(width: 24, height: 214)
                                .background(palette.cardElevated)
                                .overlay(Rectangle().stroke(palette.cardBorder, lineWidth: 0.6))
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(palette.inkPrimary.opacity(isFront ? 0.22 : 0.12), lineWidth: 0.8)
                        )
                        .shadow(color: palette.shelfShadow.opacity(isFront ? 0.36 : 0.18), radius: isFront ? 14 : 6, y: 8)

                        if let badge = BookshelfShowcaseMeta.unreadBadgeText(for: book) {
                            Text(badge)
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .foregroundStyle(palette.primaryButtonFg)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(palette.accent, in: Capsule())
                                .offset(x: 6, y: -6)
                        }
                    }
                    .scaleEffect(scale)
                    .rotation3DEffect(
                        .degrees(isFront ? Double(pullProgress) * -14 : -4),
                        axis: (x: 1, y: 0, z: 0),
                        perspective: 0.5
                    )
                    .offset(x: xShift, y: yShift)
                    .opacity(isFront ? Double(1.0 - max(0, pullProgress) * 0.35) : Double(1.0 - CGFloat(depth) * 0.08))
                    .zIndex(Double(visibleDepth - depth))
                    .onTapGesture {
                        if isFront {
                            onOpenBook(book)
                        } else {
                            step(to: idx)
                        }
                    }
                    .bookshelfBookLongPress(for: book) { contextMenuBuilder(book) }
                }

                // Translucent frosted acrylic crate front wall with handle cutout
                ZStack {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    palette.cardSurface.opacity(colorScheme == .dark ? 0.72 : 0.82),
                                    palette.cardElevated.opacity(colorScheme == .dark ? 0.86 : 0.90)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(palette.inkPrimary.opacity(0.18), lineWidth: 1)
                        )
                        .shadow(color: palette.shelfShadow.opacity(0.28), radius: 14, y: 8)

                    // Crate hand cutout slot
                    Capsule()
                        .fill(palette.canvasTop.opacity(0.85))
                        .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: 0.9))
                        .frame(width: 56, height: 14)
                        .offset(y: -4)
                }
                .frame(width: 248, height: 92)
                .offset(x: -10, y: -2)
                .allowsHitTesting(false)
                .zIndex(20)
            }
            .scaleEffect(stageScale)
            .frame(maxWidth: .infinity)
            .frame(height: stageHeight)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 12)
                    .onChanged { value in
                        let primary = abs(value.translation.width) > abs(value.translation.height)
                            ? value.translation.width
                            : value.translation.height
                        dragOffset = primary
                    }
                    .onEnded { value in
                        let primary = abs(value.translation.width) > abs(value.translation.height)
                            ? value.translation.width
                            : value.translation.height
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                            dragOffset = 0
                            if count > 1 {
                                if primary < -36 {
                                    activeIndex = (safeIndex + 1) % count
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
                                } else if primary > 36 {
                                    activeIndex = (safeIndex - 1 + count) % count
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
                                }
                            }
                        }
                    }
            )

            if list.indices.contains(safeIndex) {
                BookshelfShowcaseCaptionBar(
                    book: list[safeIndex],
                    activeIndex: safeIndex,
                    totalCount: count,
                    canStepBackward: count > 1,
                    canStepForward: count > 1,
                    palette: palette,
                    zoomSourceID: "crate-\(list[safeIndex].id)",
                    shelfNamespace: shelfNamespace,
                    isFullscreen: isFullscreen,
                    onToggleFullscreen: onToggleFullscreen,
                    onOpenBook: onOpenBook,
                    onStep: { delta in
                        guard count > 1 else { return }
                        step(to: (safeIndex + delta + count) % count)
                    },
                    contextMenuBuilder: contextMenuBuilder
                )
            }
        }
    }

    private func step(to target: Int) {
        withAnimation(.spring(response: 0.34, dampingFraction: 0.85)) {
            activeIndex = target
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
    }
}

// MARK: - 2. 俯视书桌摊开式 (Desk Flat-Lay)

struct BookshelfDeskFlatLayView<MenuContent: View>: View {
    let books: [Book]
    let palette: AppSkinPalette
    let shelfNamespace: Namespace.ID
    var isFullscreen: Bool = false
    var onToggleFullscreen: (() -> Void)? = nil
    let onOpenBook: (Book) -> Void
    @ViewBuilder let contextMenuBuilder: (Book) -> MenuContent

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var activeIndex: Int = 0

    private var isWide: Bool { horizontalSizeClass == .regular }
    private var featured: [Book] { isFullscreen ? books : Array(books.prefix(isWide ? 16 : 12)) }
    private var safeIndex: Int {
        guard !featured.isEmpty else { return 0 }
        return min(max(0, activeIndex), featured.count - 1)
    }

    var body: some View {
        let list = featured
        let count = list.count
        let cornerX: CGFloat = isWide ? 226 : 124
        let cornerY: CGFloat = isWide ? 128 : 116
        let stageHeight: CGFloat = isWide ? (isFullscreen ? 520 : 410) : (isFullscreen ? 454 : 332)

        VStack(alignment: .leading, spacing: 14) {
            ZStack {
                // Warm dark wood / matte study desk surface
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                palette.cardSurface,
                                palette.canvasTop.opacity(colorScheme == .dark ? 0.96 : 0.85)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .strokeBorder(palette.cardBorder, lineWidth: 0.9)
                    )

                // Surrounding angled books resting on the desk corners
                if count > 1 {
                    let neighbor1 = list[(safeIndex + 1) % count]
                    deskCornerBook(neighbor1, angle: -13, offset: CGSize(width: -cornerX, height: -cornerY)) {
                        selectIndex((safeIndex + 1) % count)
                    }
                }
                if count > 2 {
                    let neighbor2 = list[(safeIndex + 2) % count]
                    deskCornerBook(neighbor2, angle: 11, offset: CGSize(width: -cornerX + 12, height: cornerY)) {
                        selectIndex((safeIndex + 2) % count)
                    }
                }
                if count > 3 {
                    let neighbor3 = list[(safeIndex + 3) % count]
                    deskCornerBook(neighbor3, angle: -9, offset: CGSize(width: cornerX - 4, height: cornerY - 4)) {
                        selectIndex((safeIndex + 3) % count)
                    }
                }
                if isWide && count > 4 {
                    let neighbor4 = list[(safeIndex + 4) % count]
                    deskCornerBook(neighbor4, angle: 14, offset: CGSize(width: cornerX + 4, height: -cornerY + 18)) {
                        selectIndex((safeIndex + 4) % count)
                    }
                }

                // Minimalist desk clock ornament in top-right corner
                deskClockOrnament
                    .offset(x: isWide ? cornerX - 58 : 114, y: -cornerY + 2)

                // Centerpiece: Open Book Spread
                if list.indices.contains(safeIndex) {
                    let current = list[safeIndex]
                    openBookSpread(book: current)
                        .id(current.id)
                        .transition(.asymmetric(
                            insertion: .scale(scale: 0.92).combined(with: .opacity),
                            removal: .scale(scale: 1.04).combined(with: .opacity)
                        ))
                        .onTapGesture { onOpenBook(current) }
                        .bookshelfBookLongPress(for: current) { contextMenuBuilder(current) }
                }
            }
            .frame(maxWidth: isWide ? 820 : .infinity)
            .frame(height: stageHeight)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .frame(maxWidth: .infinity)
            .highPriorityGesture(
                DragGesture(minimumDistance: 16)
                    .onEnded { value in
                        guard count > 1, abs(value.translation.width) > abs(value.translation.height) else { return }
                        if value.translation.width < -35 {
                            selectIndex((safeIndex + 1) % count)
                        } else if value.translation.width > 35 {
                            selectIndex((safeIndex - 1 + count) % count)
                        }
                    }
            )

            if list.indices.contains(safeIndex) {
                BookshelfShowcaseCaptionBar(
                    book: list[safeIndex],
                    activeIndex: safeIndex,
                    totalCount: count,
                    canStepBackward: count > 1,
                    canStepForward: count > 1,
                    palette: palette,
                    zoomSourceID: "desk-\(list[safeIndex].id)",
                    shelfNamespace: shelfNamespace,
                    isFullscreen: isFullscreen,
                    onToggleFullscreen: onToggleFullscreen,
                    onOpenBook: onOpenBook,
                    onStep: { delta in
                        guard count > 1 else { return }
                        selectIndex((safeIndex + delta + count) % count)
                    },
                    contextMenuBuilder: contextMenuBuilder
                )
            }
        }
    }

    private func deskCornerBook(_ book: Book, angle: Double, offset: CGSize, onTap: @escaping () -> Void) -> some View {
        HardcoverBookView(book: book, showBellyBand: false, cornerRadius: 6, showShadow: true)
            .frame(width: 74, height: 102)
            .rotationEffect(.degrees(angle))
            .offset(offset)
            .opacity(0.88)
            .onTapGesture(perform: onTap)
            .bookshelfBookLongPress(for: book) { contextMenuBuilder(book) }
    }

    private var deskClockOrnament: some View {
        ZStack {
            Circle()
                .fill(palette.cardElevated)
                .frame(width: 44, height: 44)
                .overlay(Circle().strokeBorder(palette.accent.opacity(0.45), lineWidth: 1.8))
                .shadow(color: palette.shelfShadow.opacity(0.25), radius: 6, y: 4)
            Rectangle()
                .fill(palette.inkPrimary)
                .frame(width: 1.5, height: 11)
                .offset(y: -4.5)
                .rotationEffect(.degrees(35))
            Rectangle()
                .fill(palette.accent)
                .frame(width: 1.2, height: 14)
                .offset(y: -6)
                .rotationEffect(.degrees(-55))
            Circle()
                .fill(palette.accent)
                .frame(width: 4, height: 4)
        }
        .allowsHitTesting(false)
    }

    private func openBookSpread(book: Book) -> some View {
        let paperBg = colorScheme == .dark ? palette.cardElevated : palette.cardSurface
        let creaseOpacity = colorScheme == .dark ? 0.24 : 0.14
        return ZStack(alignment: .bottom) {
            HStack(spacing: 0) {
                // Left page: Cover + subtle inner crease shadow
                ZStack(alignment: .trailing) {
                    HardcoverBookView(book: book, showBellyBand: false, cornerRadius: 4, showShadow: false)
                        .frame(width: 122, height: 174)
                        .padding(6)
                        .background(paperBg)
                    LinearGradient(
                        colors: [.clear, palette.shelfShadow.opacity(creaseOpacity)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: 16)
                }

                // Right page: Current reading progress & chapter card
                ZStack(alignment: .leading) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(book.readingStatus.displayName)
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(palette.accent)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(palette.accent.opacity(0.12), in: Capsule())
                            Spacer()
                            if let badge = BookshelfShowcaseMeta.unreadBadgeText(for: book) {
                                Text("+\(badge)")
                                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                                    .foregroundStyle(palette.accent)
                            }
                        }

                        Text(book.title)
                            .font(.bookSerif(size: 14, weight: .bold))
                            .foregroundStyle(palette.inkPrimary)
                            .lineLimit(2)

                        Text(BookshelfShowcaseMeta.currentChapterLine(for: book))
                            .font(.system(size: 10.5))
                            .foregroundStyle(palette.inkSecondary)
                            .lineLimit(2)

                        Spacer(minLength: 4)

                        // Progress bar
                        VStack(alignment: .leading, spacing: 4) {
                            GeometryReader { g in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(palette.inkMuted.opacity(0.2))
                                    Capsule()
                                        .fill(palette.accent)
                                        .frame(width: max(6, g.size.width * book.readingProgress))
                                }
                            }
                            .frame(height: 3.5)

                            HStack {
                                Text("点击继续阅读")
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(palette.inkMuted)
                                Spacer()
                                Image(systemName: "arrow.right")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(palette.accent)
                            }
                        }
                    }
                    .padding(12)
                    .frame(width: 134, height: 186)
                    .background(paperBg)

                    LinearGradient(
                        colors: [palette.shelfShadow.opacity(creaseOpacity), .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: 14)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(palette.inkPrimary.opacity(0.18), lineWidth: 0.9)
            )
            .shadow(color: palette.shelfShadow.opacity(0.42), radius: 18, y: 10)

            // Silk bookmark ribbon hanging from spine
            Rectangle()
                .fill(palette.accent)
                .frame(width: 6, height: 22)
                .offset(x: -1, y: 18)
                .shadow(color: palette.shelfShadow.opacity(0.28), radius: 2, y: 2)
        }
        .scaleEffect(isWide ? (isFullscreen ? 1.24 : 1.15) : (isFullscreen ? 1.12 : 1.0))
    }

    private func selectIndex(_ target: Int) {
        withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
            activeIndex = target
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
    }
}

// MARK: - 3. 弧形旋转书廊 (Cover Flow 2.0)

struct BookshelfCoverFlowArcView<MenuContent: View>: View {
    let books: [Book]
    let palette: AppSkinPalette
    let shelfNamespace: Namespace.ID
    var isFullscreen: Bool = false
    var onToggleFullscreen: (() -> Void)? = nil
    let onOpenBook: (Book) -> Void
    @ViewBuilder let contextMenuBuilder: (Book) -> MenuContent

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var scrollPosition: CGFloat = 0
    @State private var dragStart: CGFloat? = nil
    @State private var lastHaptic: Int = 0

    private var isWide: Bool { horizontalSizeClass == .regular }
    private var featured: [Book] { isFullscreen ? books : Array(books.prefix(isWide ? 18 : 12)) }
    private var isLooping: Bool { featured.count >= 5 }

    private func wrapped(_ raw: Int) -> Int {
        let count = featured.count
        guard count > 0 else { return 0 }
        let mod = raw % count
        return mod >= 0 ? mod : mod + count
    }

    private var activeIndex: Int {
        let count = featured.count
        guard count > 0 else { return 0 }
        let r = Int(scrollPosition.rounded())
        return isLooping ? wrapped(r) : min(max(0, r), count - 1)
    }

    private var visibleSlots: [Int] {
        let count = featured.count
        guard count > 0 else { return [] }
        let span = isWide ? 5 : 3
        if isLooping {
            let c = Int(scrollPosition.rounded())
            return Array((c - span)...(c + span))
        }
        return Array(0..<count)
    }

    var body: some View {
        let list = featured
        let count = list.count
        let slotSpacing: CGFloat = isWide ? 104 : 86
        let stageScale: CGFloat = isWide ? (isFullscreen ? 1.22 : 1.12) : (isFullscreen ? 1.10 : 1.0)
        let stageHeight: CGFloat = isWide ? (isFullscreen ? 500 : 386) : (isFullscreen ? 444 : 310)

        VStack(alignment: .leading, spacing: 14) {
            ZStack {
                ForEach(visibleSlots, id: \.self) { slot in
                    let idx = isLooping ? wrapped(slot) : slot
                    let book = list[idx]
                    let delta = CGFloat(slot) - scrollPosition
                    let absDelta = abs(delta)
                    let isCenter = absDelta < 0.35
                    let angle = max(-52, min(52, Double(-delta) * 28))
                    let xOffset = delta * slotSpacing + (delta == 0 ? 0 : (delta > 0 ? 18 : -18) * min(1, absDelta))
                    let yOffset = absDelta * absDelta * 7
                    let scale = max(0.72, 1.0 - absDelta * 0.13)
                    let thickness = min(14, max(6, CGFloat(book.totalChapters) / 80.0 + 6))

                    ZStack(alignment: .bottomLeading) {
                        HStack(spacing: 0) {
                            HardcoverBookView(book: book, showBellyBand: false, cornerRadius: 8, showShadow: isCenter)
                                .frame(width: 144, height: 204)

                            // Realistic page-block edge thickness
                            RoundedRectangle(cornerRadius: 2)
                                .fill(palette.cardElevated)
                                .overlay(
                                    VStack(spacing: 2) {
                                        ForEach(0..<14, id: \.self) { _ in
                                            Rectangle().fill(palette.inkMuted.opacity(0.18)).frame(height: 0.5)
                                        }
                                    }
                                    .padding(.vertical, 6)
                                )
                                .frame(width: thickness, height: 196)
                                .offset(x: -2)
                        }

                        // Silk bookmark ribbon peeking out at bottom
                        if book.readingProgress > 0.01 {
                            Rectangle()
                                .fill(palette.accent)
                                .frame(width: 6, height: 14)
                                .offset(x: 18, y: 10)
                        }
                    }
                    .scaleEffect(scale)
                    .rotation3DEffect(
                        .degrees(angle),
                        axis: (x: 0, y: 1, z: 0),
                        perspective: 0.48
                    )
                    .offset(x: xOffset, y: yOffset - 12)
                    .opacity(Double(max(0.35, 1.0 - absDelta * 0.22)))
                    .zIndex(Double(100 - Int(absDelta * 10)))
                    .onTapGesture {
                        if isCenter {
                            onOpenBook(book)
                        } else {
                            snap(to: CGFloat(slot))
                        }
                    }
                    .bookshelfBookLongPress(for: book) { contextMenuBuilder(book) }
                }

                // Floating Continue Reading Glass Pill
                if list.indices.contains(activeIndex) {
                    let current = list[activeIndex]
                    Button {
                        onOpenBook(current)
                    } label: {
                        HStack(spacing: 6) {
                            Text("继续阅读")
                                .font(.caption.weight(.semibold))
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 11, weight: .bold))
                        }
                        .foregroundStyle(palette.inkPrimary)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 9)
                        .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                    }
                    .buttonStyle(.plain)
                    .offset(y: 126)
                    .zIndex(200)
                }
            }
            .scaleEffect(stageScale)
            .frame(maxWidth: .infinity)
            .frame(height: stageHeight)
            .padding(.horizontal, -18)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 10)
                    .onChanged { value in
                        guard count > 1 else { return }
                        if dragStart == nil {
                            guard abs(value.translation.width) >= abs(value.translation.height) * 0.85 else { return }
                            dragStart = scrollPosition
                        }
                        guard let start = dragStart else { return }
                        let delta = min(max(-value.translation.width / 88, -3.5), 3.5)
                        var next = start + delta
                        if !isLooping {
                            next = min(max(-0.25, next), CGFloat(count - 1) + 0.25)
                        }
                        scrollPosition = next
                        fireHapticIfChanged()
                    }
                    .onEnded { value in
                        guard let start = dragStart else { return }
                        dragStart = nil
                        guard count > 1 else { return }
                        let delta = min(max(-value.translation.width / 88, -3.5), 3.5)
                        let boost = min(max(((-value.predictedEndTranslation.width / 88) - delta) * 0.3, -1.2), 1.2)
                        let raw = (start + delta + boost).rounded()
                        let target = isLooping ? raw : min(max(0, raw), CGFloat(count - 1))
                        snap(to: target)
                    }
            )

            if list.indices.contains(activeIndex) {
                BookshelfShowcaseCaptionBar(
                    book: list[activeIndex],
                    activeIndex: activeIndex,
                    totalCount: count,
                    canStepBackward: isLooping || activeIndex > 0,
                    canStepForward: isLooping || activeIndex + 1 < count,
                    palette: palette,
                    zoomSourceID: "arc-\(list[activeIndex].id)",
                    shelfNamespace: shelfNamespace,
                    isFullscreen: isFullscreen,
                    onToggleFullscreen: onToggleFullscreen,
                    onOpenBook: onOpenBook,
                    onStep: { delta in
                        guard count > 1 else { return }
                        let next = isLooping
                            ? scrollPosition.rounded() + CGFloat(delta)
                            : min(max(0, scrollPosition.rounded() + CGFloat(delta)), CGFloat(count - 1))
                        snap(to: next)
                    },
                    contextMenuBuilder: contextMenuBuilder
                )
            }
        }
    }

    private func snap(to target: CGFloat) {
        withAnimation(.spring(response: 0.34, dampingFraction: 0.85)) {
            scrollPosition = target
        }
        fireHapticIfChanged()
    }

    private func fireHapticIfChanged() {
        let idx = activeIndex
        guard idx != lastHaptic else { return }
        lastHaptic = idx
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.55)
    }
}

// MARK: - 7. 图书馆索引卡盒 (Library Index Card Box)

struct BookshelfIndexCardBoxView<MenuContent: View>: View {
    let books: [Book]
    let palette: AppSkinPalette
    let shelfNamespace: Namespace.ID
    var isFullscreen: Bool = false
    var onToggleFullscreen: (() -> Void)? = nil
    let onOpenBook: (Book) -> Void
    @ViewBuilder let contextMenuBuilder: (Book) -> MenuContent

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var activeIndex: Int = 0
    @State private var dragY: CGFloat = 0

    private var isWide: Bool { horizontalSizeClass == .regular }
    private var featured: [Book] { isFullscreen ? books : Array(books.prefix(isWide ? 16 : 12)) }
    private var safeIndex: Int {
        guard !featured.isEmpty else { return 0 }
        return min(max(0, activeIndex), featured.count - 1)
    }

    var body: some View {
        let list = featured
        let count = list.count
        let visibleCount = min(isWide ? 7 : 6, count)
        let stageHeight: CGFloat = isWide ? (isFullscreen ? 500 : 390) : (isFullscreen ? 448 : 326)

        VStack(alignment: .leading, spacing: 14) {
            ZStack(alignment: .bottom) {
                // Archival drawer interior box
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(palette.canvasTop.opacity(colorScheme == .dark ? 0.92 : 0.72))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(palette.cardBorder, lineWidth: 1.1)
                    )
                    .shadow(color: palette.shelfShadow.opacity(0.26), radius: 14, y: 8)

                // Stacked archival index cards
                ForEach((0..<visibleCount).reversed(), id: \.self) { depth in
                    let idx = (safeIndex + depth) % count
                    let book = list[idx]
                    let isFront = (depth == 0)
                    let yOffset = -CGFloat(depth) * 28 - 18 + (isFront ? min(max(dragY * 0.45, -24), 48) : 0)
                    let widthShrink = CGFloat(depth) * 10
                    let cardBg = isFront ? palette.cardSurface : palette.cardElevated

                    VStack(alignment: .leading, spacing: 0) {
                        // Top protruding index tab
                        HStack(spacing: 6) {
                            Text(String(format: "NO.%03d", idx + 1))
                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(isFront ? palette.accent : palette.inkMuted)
                            Text(book.title)
                                .font(.system(size: 11, weight: isFront ? .bold : .medium))
                                .foregroundStyle(isFront ? palette.inkPrimary : palette.inkSecondary)
                                .lineLimit(1)
                            if let badge = BookshelfShowcaseMeta.unreadBadgeText(for: book) {
                                Text(badge)
                                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(palette.primaryButtonFg)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(palette.accent, in: Capsule())
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(
                            cardBg,
                            in: UnevenRoundedRectangle(topLeadingRadius: 10, bottomLeadingRadius: 0, bottomTrailingRadius: 0, topTrailingRadius: 10)
                        )
                        .overlay(
                            UnevenRoundedRectangle(topLeadingRadius: 10, bottomLeadingRadius: 0, bottomTrailingRadius: 0, topTrailingRadius: 10)
                                .strokeBorder(palette.cardBorder, lineWidth: 0.8)
                        )
                        .padding(.leading, CGFloat((idx % 3) * 14))

                        // Main archival card body
                        HStack(spacing: 12) {
                            HardcoverBookView(book: book, showBellyBand: false, cornerRadius: 6, showShadow: false)
                                .frame(width: isWide ? 84 : 72, height: isWide ? 116 : 100)

                            VStack(alignment: .leading, spacing: 6) {
                                Text(book.title)
                                    .font(.bookSerif(size: 16, weight: .bold))
                                    .foregroundStyle(palette.inkPrimary)
                                    .lineLimit(1)

                                Text(book.author.isEmpty ? book.sourceType.mediaCategory.label : book.author)
                                    .font(.caption)
                                    .foregroundStyle(palette.inkSecondary)
                                    .lineLimit(1)

                                Text(BookshelfShowcaseMeta.currentChapterLine(for: book))
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                                    .lineLimit(2)

                                Spacer(minLength: 0)

                                HStack(spacing: 8) {
                                    GeometryReader { g in
                                        ZStack(alignment: .leading) {
                                            Capsule().fill(palette.inkMuted.opacity(0.18))
                                            Capsule()
                                                .fill(palette.accent)
                                                .frame(width: max(6, g.size.width * book.readingProgress))
                                        }
                                    }
                                    .frame(height: 3.5)

                                    Text(book.readingStatus.displayName)
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(palette.accent)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 4)
                                                .strokeBorder(palette.accent.opacity(0.55), lineWidth: 0.8)
                                        )
                                }
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity)
                        .frame(height: isWide ? 142 : 126)
                        .background(cardBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(palette.cardBorder, lineWidth: 0.9)
                        )
                        .shadow(color: palette.shelfShadow.opacity(isFront ? 0.30 : 0.14), radius: isFront ? 10 : 4, y: 5)
                    }
                    .padding(.horizontal, 12 + widthShrink * 0.5)
                    .offset(y: yOffset)
                    .opacity(isFront ? 1.0 : Double(max(0.58, 1.0 - CGFloat(depth) * 0.08)))
                    .zIndex(Double(visibleCount - depth))
                    .onTapGesture {
                        if isFront {
                            onOpenBook(book)
                        } else {
                            step(to: idx)
                        }
                    }
                    .bookshelfBookLongPress(for: book) { contextMenuBuilder(book) }
                }
            }
            .frame(maxWidth: isWide ? 640 : .infinity)
            .frame(height: stageHeight)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 12)
                    .onChanged { value in
                        dragY = value.translation.height
                    }
                    .onEnded { value in
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                            dragY = 0
                            if count > 1 {
                                if value.translation.height > 32 || value.translation.width < -36 {
                                    activeIndex = (safeIndex + 1) % count
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
                                } else if value.translation.height < -32 || value.translation.width > 36 {
                                    activeIndex = (safeIndex - 1 + count) % count
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
                                }
                            }
                        }
                    }
            )

            if list.indices.contains(safeIndex) {
                BookshelfShowcaseCaptionBar(
                    book: list[safeIndex],
                    activeIndex: safeIndex,
                    totalCount: count,
                    canStepBackward: count > 1,
                    canStepForward: count > 1,
                    palette: palette,
                    zoomSourceID: "card-\(list[safeIndex].id)",
                    shelfNamespace: shelfNamespace,
                    isFullscreen: isFullscreen,
                    onToggleFullscreen: onToggleFullscreen,
                    onOpenBook: onOpenBook,
                    onStep: { delta in
                        guard count > 1 else { return }
                        step(to: (safeIndex + delta + count) % count)
                    },
                    contextMenuBuilder: contextMenuBuilder
                )
            }
        }
    }

    private func step(to target: Int) {
        withAnimation(.spring(response: 0.34, dampingFraction: 0.85)) {
            activeIndex = target
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
    }
}
