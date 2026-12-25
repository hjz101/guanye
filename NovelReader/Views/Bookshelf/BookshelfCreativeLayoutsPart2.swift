import SwiftUI
import UIKit

// MARK: - 8. 折页屏风书册 (Oriental Folding Screen Accordion)

struct BookshelfFoldingScreenView<MenuContent: View>: View {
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
    @State private var dragX: CGFloat = 0

    private var isWide: Bool { horizontalSizeClass == .regular }
    private var featured: [Book] { isFullscreen ? books : Array(books.prefix(isWide ? 16 : 12)) }
    private var safeIndex: Int {
        guard !featured.isEmpty else { return 0 }
        return min(max(0, activeIndex), featured.count - 1)
    }

    var body: some View {
        let list = featured
        let count = list.count
        let stageScale: CGFloat = isWide ? (isFullscreen ? 1.24 : 1.14) : (isFullscreen ? 1.12 : 1.0)
        let stageHeight: CGFloat = isWide ? (isFullscreen ? 510 : 396) : (isFullscreen ? 446 : 318)

        VStack(alignment: .leading, spacing: 14) {
            ZStack {
                HStack(spacing: -4) {
                    if isWide && count > 4 {
                        wingPanel(
                            book: list[(safeIndex - 3 + count) % count],
                            angle: -38,
                            width: 36,
                            dim: 0.32
                        ) { selectIndex((safeIndex - 3 + count) % count) }
                    }
                    if count > 2 {
                        wingPanel(
                            book: list[(safeIndex - 2 + count) % count],
                            angle: 34,
                            width: isWide ? 46 : 34,
                            dim: 0.24
                        ) { selectIndex((safeIndex - 2 + count) % count) }
                    }
                    if count > 1 {
                        wingPanel(
                            book: list[(safeIndex - 1 + count) % count],
                            angle: -28,
                            width: isWide ? 56 : 44,
                            dim: 0.12
                        ) { selectIndex((safeIndex - 1 + count) % count) }
                    }

                    if list.indices.contains(safeIndex) {
                        centerScreenPanel(book: list[safeIndex])
                            .id(list[safeIndex].id)
                            .offset(x: min(max(dragX * 0.42, -52), 52))
                            .rotation3DEffect(
                                .degrees(Double(min(max(dragX / 8.0, -14), 14))),
                                axis: (x: 0, y: 1, z: 0),
                                perspective: 0.45
                            )
                            .transition(.opacity.combined(with: .scale(scale: 0.96)))
                            .onTapGesture { onOpenBook(list[safeIndex]) }
                            .bookshelfBookLongPress(for: list[safeIndex]) { contextMenuBuilder(list[safeIndex]) }
                            .zIndex(5)
                    }

                    if count > 1 {
                        wingPanel(
                            book: list[(safeIndex + 1) % count],
                            angle: 28,
                            width: isWide ? 56 : 44,
                            dim: 0.12
                        ) { selectIndex((safeIndex + 1) % count) }
                    }
                    if count > 2 {
                        wingPanel(
                            book: list[(safeIndex + 2) % count],
                            angle: -34,
                            width: isWide ? 46 : 34,
                            dim: 0.24
                        ) { selectIndex((safeIndex + 2) % count) }
                    }
                    if isWide && count > 4 {
                        wingPanel(
                            book: list[(safeIndex + 3) % count],
                            angle: 38,
                            width: 36,
                            dim: 0.32
                        ) { selectIndex((safeIndex + 3) % count) }
                    }
                }
            }
            .scaleEffect(stageScale)
            .frame(maxWidth: .infinity)
            .frame(height: stageHeight)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 10)
                    .onChanged { value in
                        guard count > 1, abs(value.translation.width) >= abs(value.translation.height) * 0.8 else { return }
                        var tx = Transaction()
                        tx.disablesAnimations = true
                        tx.isContinuous = true
                        withTransaction(tx) {
                            dragX = value.translation.width
                        }
                    }
                    .onEnded { value in
                        let effectiveX = value.translation.width + (value.predictedEndTranslation.width - value.translation.width) * 0.32
                        withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                            dragX = 0
                        }
                        guard count > 1, abs(value.translation.width) >= abs(value.translation.height) * 0.8 else { return }
                        if effectiveX < -28 {
                            selectIndex((safeIndex + 1) % count)
                        } else if effectiveX > 28 {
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
                    zoomSourceID: "screen-\(list[safeIndex].id)",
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

    private func centerScreenPanel(book: Book) -> some View {
        let frameBorder = palette.accent.opacity(colorScheme == .dark ? 0.55 : 0.42)
        return VStack(spacing: 10) {
            HardcoverBookView(book: book, showBellyBand: false, cornerRadius: 5, showShadow: true)
                .frame(width: 112, height: 158)
                .bookTransitionAnchor(
                    sourceID: "screen-\(book.id)",
                    bookID: book.id,
                    landingStyle: .pushForward
                )

            VStack(spacing: 4) {
                Text("《\(book.title)》")
                    .font(.bookSerif(size: 13.5, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(1)
                Text(BookshelfShowcaseMeta.currentChapterLine(for: book))
                    .font(.system(size: 10))
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
        }
        .padding(.vertical, 16)
        .frame(width: 176, height: 286)
        .background(
            LinearGradient(
                colors: [palette.cardSurface, palette.cardElevated],
                startPoint: .top,
                endPoint: .bottom
            ),
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(frameBorder, lineWidth: 2.2)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .strokeBorder(frameBorder.opacity(0.45), lineWidth: 0.8)
                .padding(6)
        )
        .shadow(color: palette.shelfShadow.opacity(0.36), radius: 14, y: 10)
    }

    private func wingPanel(book: Book, angle: Double, width: CGFloat, dim: Double, onTap: @escaping () -> Void) -> some View {
        let chars = Array(book.title.prefix(7)).map(String.init)
        let frameBorder = palette.accent.opacity(colorScheme == .dark ? 0.36 : 0.28)
        return ZStack {
            VStack(spacing: 2) {
                ForEach(Array(chars.enumerated()), id: \.offset) { _, ch in
                    Text(ch)
                        .font(.bookSerif(size: 12, weight: .medium))
                        .foregroundStyle(palette.inkSecondary)
                }
            }
            .frame(width: width, height: 268)
            .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay(palette.shelfShadow.opacity(colorScheme == .dark ? dim * 1.15 : dim * 0.55).clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous)))
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(frameBorder, lineWidth: 1.4)
            )
        }
        .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0), perspective: 0.45)
        .onTapGesture(perform: onTap)
        .bookshelfBookLongPress(for: book) { contextMenuBuilder(book) }
    }

    private func selectIndex(_ target: Int) {
        withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
            activeIndex = target
        }
        AppHaptics.light(intensity: 0.55)
    }
}

// MARK: - 9. 书店旋转书塔 (Rotating Bookstore Tower)

struct BookshelfRotatingTowerView<MenuContent: View>: View {
    let books: [Book]
    let palette: AppSkinPalette
    let shelfNamespace: Namespace.ID
    var isFullscreen: Bool = false
    var onToggleFullscreen: (() -> Void)? = nil
    let onOpenBook: (Book) -> Void
    @ViewBuilder let contextMenuBuilder: (Book) -> MenuContent

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var rotationAngle: Double = 0
    @State private var dragStartAngle: Double? = nil
    @State private var dragOriginX: CGFloat = 0
    @State private var lastHapticSector: Int = 0

    private var isWide: Bool { horizontalSizeClass == .regular }
    private var perTier: Int { isWide ? 6 : 4 }
    private var featured: [Book] {
        if isWide {
            return isFullscreen ? Array(books.prefix(30)) : Array(books.prefix(18))
        }
        return isFullscreen ? Array(books.prefix(20)) : Array(books.prefix(12))
    }
    private var tiers: [[Book]] {
        let list = featured
        let step = perTier
        return stride(from: 0, to: list.count, by: step).map {
            Array(list[$0..<min($0 + step, list.count)])
        }
    }

    private var stepDegrees: Double {
        let slotsPerTier = max(1, min(perTier, featured.count))
        return 360.0 / Double(slotsPerTier)
    }

    private var frontBookIndex: Int {
        guard !featured.isEmpty else { return 0 }
        let slotsPerTier = min(perTier, featured.count)
        guard slotsPerTier > 0 else { return 0 }
        let stepDeg = 360.0 / Double(slotsPerTier)
        let normalized = ((-rotationAngle).truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        return Int((normalized / stepDeg).rounded()) % slotsPerTier
    }

    var body: some View {
        let list = featured
        let allTiers = tiers
        let stageScale: CGFloat = isWide ? (isFullscreen ? 1.18 : 1.08) : (isFullscreen ? 1.10 : 1.0)
        let stageHeight: CGFloat = isWide ? (isFullscreen ? 520 : 410) : (isFullscreen ? 452 : 332)

        VStack(alignment: .leading, spacing: 14) {
            ZStack {
                // Central vertical spindle pole
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [palette.cardBorder, palette.cardElevated, palette.cardBorder],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: 12, height: 300)
                    .zIndex(0)

                // Circular pedestal base
                Ellipse()
                    .fill(palette.cardElevated)
                    .overlay(Ellipse().strokeBorder(palette.cardBorder, lineWidth: 1))
                    .frame(width: isWide ? 268 : 176, height: isWide ? 34 : 28)
                    .shadow(color: palette.shelfShadow.opacity(0.3), radius: 10, y: 6)
                    .offset(y: isWide ? 164 : 146)
                    .zIndex(-1)

                // Stacked rotating tiers
                VStack(spacing: isWide ? 18 : 14) {
                    ForEach(Array(allTiers.enumerated()), id: \.offset) { tierIdx, tierBooks in
                        towerTier(tierBooks: tierBooks, tierOffsetAngle: Double(tierIdx) * 18)
                    }
                }
                .offset(y: -8)
            }
            .scaleEffect(stageScale)
            .frame(maxWidth: .infinity)
            .frame(height: stageHeight)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { value in
                        if dragStartAngle == nil {
                            guard abs(value.translation.width) >= abs(value.translation.height) * 0.8 else { return }
                            dragStartAngle = rotationAngle
                            dragOriginX = value.translation.width
                        }
                        guard let start = dragStartAngle else { return }
                        var tx = Transaction()
                        tx.disablesAnimations = true
                        tx.isContinuous = true
                        withTransaction(tx) {
                            rotationAngle = start + Double(value.translation.width - dragOriginX) * 0.72
                        }
                        let sector = Int((rotationAngle / 45.0).rounded())
                        if sector != lastHapticSector {
                            lastHapticSector = sector
                            AppHaptics.light(intensity: 0.45)
                        }
                    }
                    .onEnded { value in
                        guard let start = dragStartAngle else { return }
                        let originX = dragOriginX
                        dragStartAngle = nil
                        dragOriginX = 0
                        let predicted = start + Double(value.predictedEndTranslation.width - originX) * 0.72
                        let step = stepDegrees
                        let snapped = (predicted / step).rounded() * step
                        withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
                            rotationAngle = snapped
                        }
                    }
            )

            if list.indices.contains(frontBookIndex) {
                BookshelfShowcaseCaptionBar(
                    book: list[frontBookIndex],
                    activeIndex: frontBookIndex,
                    totalCount: list.count,
                    canStepBackward: list.count > 1,
                    canStepForward: list.count > 1,
                    palette: palette,
                    zoomSourceID: "tower-\(list[frontBookIndex].id)",
                    shelfNamespace: shelfNamespace,
                    isFullscreen: isFullscreen,
                    attachZoomSource: false,
                    onToggleFullscreen: onToggleFullscreen,
                    onOpenBook: onOpenBook,
                    onStep: { delta in
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.85)) {
                            rotationAngle -= Double(delta) * stepDegrees
                        }
                        AppHaptics.light(intensity: 0.55)
                    },
                    contextMenuBuilder: contextMenuBuilder
                )
            }
        }
    }

    private func towerTier(tierBooks: [Book], tierOffsetAngle: Double) -> some View {
        let slotCount = max(1, tierBooks.count)
        let radiusX: CGFloat = isWide ? 156 : 92
        let coverW: CGFloat = isWide ? 72 : 60
        let coverH: CGFloat = isWide ? 100 : 84

        return ZStack {
            // Wire rack ring
            Ellipse()
                .strokeBorder(palette.cardBorder.opacity(0.75), lineWidth: 1.5)
                .frame(width: radiusX * 2 + 34, height: isWide ? 28 : 22)
                .offset(y: isWide ? 34 : 28)

            ForEach(Array(tierBooks.enumerated()), id: \.element.id) { idx, book in
                let deg = rotationAngle + tierOffsetAngle + Double(idx) * (360.0 / Double(slotCount))
                let rad = deg * .pi / 180.0
                let sinVal = sin(rad)
                let cosVal = cos(rad) // +1 front, -1 back
                let xPos = CGFloat(sinVal) * radiusX
                let yPos = CGFloat(cosVal) * (isWide ? 10 : 8)
                let scale = CGFloat(0.74 + 0.26 * (cosVal + 1) * 0.5)
                let opacity = max(0.32, 0.35 + 0.65 * (cosVal + 1) * 0.5)

                HardcoverBookView(book: book, showBellyBand: false, cornerRadius: 5, showShadow: cosVal > 0.3)
                    .frame(width: coverW, height: coverH)
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(palette.inkPrimary.opacity(0.18), lineWidth: 0.7)
                    )
                    .matchedTransitionSource(id: "tower-\(book.id)", in: shelfNamespace)
                    .bookTransitionAnchor(
                        sourceID: "tower-\(book.id)",
                        bookID: book.id,
                        landingStyle: .pushForward,
                        isActive: cosVal > 0.25
                    )
                    .scaleEffect(scale)
                    .rotation3DEffect(.degrees(-sinVal * 26), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
                    .offset(x: xPos, y: yPos)
                    .opacity(opacity)
                    .zIndex(cosVal * 10)
                    .onTapGesture { onOpenBook(book) }
                    .bookshelfBookLongPress(for: book) { contextMenuBuilder(book) }
            }
        }
        .frame(height: isWide ? 104 : 88)
    }
}

// MARK: - 10. 阅读时间轴胶片 (Reading Timeline Filmstrip)

private enum BookshelfTimelineFormatters {
    static let monthDay: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM月dd日"
        return f
    }()
}

struct BookshelfReadingTimelineView<MenuContent: View>: View {
    let books: [Book]
    let palette: AppSkinPalette
    let isBatchEditing: Bool
    let selectedBookIDs: Set<UUID>
    let shelfNamespace: Namespace.ID
    let onToggleSelection: (Book) -> Void
    let onOpenBook: (Book) -> Void
    @ViewBuilder let contextMenuBuilder: (Book) -> MenuContent

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    private var isWide: Bool { horizontalSizeClass == .regular }

    private func dateLabel(for date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "今日" }
        if Calendar.current.isDateInYesterday(date) { return "昨日" }
        return BookshelfTimelineFormatters.monthDay.string(from: date)
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(books.enumerated()), id: \.element.id) { idx, book in
                let isSelected = selectedBookIDs.contains(book.id)
                let isLast = (idx == books.count - 1)

                HStack(alignment: .top, spacing: 12) {
                    // Left timeline rail + date stamp
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(dateLabel(for: book.lastReadAt))
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(idx == 0 ? palette.accent : palette.inkPrimary)
                        Text(book.readingStatus.displayName)
                            .font(.system(size: 9.5))
                            .foregroundStyle(palette.inkMuted)
                    }
                    .frame(width: 56, alignment: .trailing)
                    .padding(.top, 14)

                    VStack(spacing: 0) {
                        Circle()
                            .fill(idx == 0 ? palette.accent : palette.inkMuted.opacity(0.65))
                            .frame(width: 9, height: 9)
                            .overlay(
                                Circle()
                                    .strokeBorder(palette.accent.opacity(idx == 0 ? 0.35 : 0), lineWidth: 4)
                                    .frame(width: 17, height: 17)
                            )
                            .padding(.top, 16)

                        if !isLast {
                            Rectangle()
                                .fill(palette.cardBorder)
                                .frame(width: 1.5)
                                .frame(maxHeight: .infinity)
                        }
                    }
                    .frame(width: 14)

                    // Right filmstrip card
                    Button {
                        if isBatchEditing {
                            onToggleSelection(book)
                        } else {
                            onOpenBook(book)
                        }
                    } label: {
                        VStack(spacing: 0) {
                            sprocketRow

                            HStack(spacing: 12) {
                                if isBatchEditing {
                                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 18, weight: .semibold))
                                        .foregroundStyle(isSelected ? palette.accent : palette.inkMuted)
                                }

                                HardcoverBookView(book: book, showBellyBand: false, cornerRadius: 5, showShadow: false)
                                    .frame(width: isWide ? 68 : 56, height: isWide ? 94 : 78)
                                    .matchedTransitionSource(id: "timeline-\(book.id)", in: shelfNamespace)
                                    .bookTransitionAnchor(
                                        sourceID: "timeline-\(book.id)",
                                        bookID: book.id,
                                        landingStyle: .pushForward
                                    )

                                VStack(alignment: .leading, spacing: 5) {
                                    HStack(spacing: 6) {
                                        Text(book.title)
                                            .font(.bookSerif(size: 15.5, weight: .bold))
                                            .foregroundStyle(palette.inkPrimary)
                                            .lineLimit(1)
                                        Spacer(minLength: 4)
                                        if let badge = BookshelfShowcaseMeta.unreadBadgeText(for: book) {
                                            Text("+\(badge)")
                                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                                .foregroundStyle(palette.primaryButtonFg)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(palette.accent, in: Capsule())
                                        }
                                    }

                                    Text(BookshelfShowcaseMeta.currentChapterLine(for: book))
                                        .font(.caption2)
                                        .foregroundStyle(palette.inkSecondary)
                                        .lineLimit(1)

                                    Canvas { ctx, size in
                                        let r = size.height * 0.5
                                        ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: r), with: .color(palette.inkMuted.opacity(0.18)))
                                        let w = min(size.width, max(5, size.width * book.readingProgress))
                                        ctx.fill(Path(roundedRect: CGRect(x: 0, y: 0, width: w, height: size.height), cornerRadius: r), with: .color(palette.accent))
                                    }
                                    .frame(height: 3.5)
                                    .padding(.top, 2)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)

                            sprocketRow
                        }
                        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(isSelected ? palette.accent : palette.cardBorder, lineWidth: isSelected ? 1.4 : 0.85)
                        )
                    }
                    .buttonStyle(.plain)
                    .ipadHoverLift()
                    .bookshelfBookLongPress(for: book) { contextMenuBuilder(book) }
                    .padding(.bottom, 14)
                }
            }
        }
        .adaptiveCenteredContent(maxWidth: 760)
    }

    private var sprocketRow: some View {
        HStack(spacing: 10) {
            ForEach(0..<(isWide ? 16 : 10), id: \.self) { _ in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(palette.canvasTop.opacity(0.75))
                    .frame(width: 10, height: 5)
            }
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity)
        .background(palette.cardElevated.opacity(0.55))
    }
}

// MARK: - 11. 书海星轨 (Orbital Bookshelf)

struct BookshelfOrbitalView<MenuContent: View>: View {
    let books: [Book]
    let palette: AppSkinPalette
    let shelfNamespace: Namespace.ID
    var isFullscreen: Bool = false
    var onToggleFullscreen: (() -> Void)? = nil
    let onOpenBook: (Book) -> Void
    @ViewBuilder let contextMenuBuilder: (Book) -> MenuContent

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var activeIndex: Int = 0
    @State private var orbitPhase: Double = 0
    @State private var dragStartPhase: Double? = nil
    @State private var dragOriginX: CGFloat = 0

    private var isWide: Bool { horizontalSizeClass == .regular }
    private var featured: [Book] { isFullscreen ? books : Array(books.prefix(isWide ? 16 : 12)) }
    private var safeIndex: Int {
        guard !featured.isEmpty else { return 0 }
        return min(max(0, activeIndex), featured.count - 1)
    }

    var body: some View {
        let list = featured
        let count = list.count
        let orbiters: [(bookIndex: Int, book: Book)] = (0..<count)
            .filter { $0 != safeIndex }
            .prefix(isWide ? 10 : 7)
            .map { ($0, list[$0]) }
        let stageScale: CGFloat = isWide ? (isFullscreen ? 1.18 : 1.08) : (isFullscreen ? 1.12 : 1.0)
        let stageHeight: CGFloat = isWide ? (isFullscreen ? 520 : 400) : (isFullscreen ? 448 : 326)

        VStack(alignment: .leading, spacing: 14) {
            ZStack {
                // Soft deep-space radial aura
                RadialGradient(
                    colors: [palette.accent.opacity(0.16), .clear],
                    center: .center,
                    startRadius: 12,
                    endRadius: isWide ? 240 : 155
                )

                // Concentric glowing orbit rings
                Ellipse()
                    .strokeBorder(palette.inkMuted.opacity(0.22), style: StrokeStyle(lineWidth: 0.9, dash: [4, 4]))
                    .frame(width: isWide ? 360 : 244, height: isWide ? 190 : 146)
                    .rotationEffect(.degrees(-14))

                Ellipse()
                    .strokeBorder(palette.accent.opacity(0.24), lineWidth: 0.85)
                    .frame(width: isWide ? 484 : 318, height: isWide ? 268 : 212)
                    .rotationEffect(.degrees(10))

                // Orbiting books along outer & inner ellipses
                ForEach(Array(orbiters.enumerated()), id: \.element.book.id) { slot, item in
                    let isOuter = (slot % 2 == 0)
                    let rx: CGFloat = isWide ? (isOuter ? 210 : 156) : (isOuter ? 132 : 108)
                    let ry: CGFloat = isWide ? (isOuter ? 122 : 84) : (isOuter ? 98 : 68)
                    let baseAngle = Double(slot) * (360.0 / Double(max(1, orbiters.count))) + orbitPhase
                    let rad = baseAngle * .pi / 180.0
                    let x = CGFloat(cos(rad)) * rx
                    let y = CGFloat(sin(rad)) * ry
                    let depthFactor = (sin(rad) + 1) * 0.5 // 0 top/back, 1 bottom/front
                    let scale = CGFloat(0.76 + 0.22 * depthFactor)

                    VStack(spacing: 3) {
                        HardcoverBookView(book: item.book, showBellyBand: false, cornerRadius: 5, showShadow: false)
                            .frame(width: isWide ? 62 : 52, height: isWide ? 86 : 72)
                            .overlay(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .strokeBorder(palette.inkPrimary.opacity(0.2), lineWidth: 0.7)
                            )
                        Text(item.book.title)
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(palette.inkSecondary)
                            .lineLimit(1)
                            .frame(maxWidth: isWide ? 76 : 64)
                    }
                    .scaleEffect(scale)
                    .opacity(0.55 + 0.45 * depthFactor)
                    .offset(x: x, y: y)
                    .zIndex(depthFactor > 0.65 ? 12 : 2)
                    .onTapGesture {
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.85)) {
                            activeIndex = item.bookIndex
                        }
                        AppHaptics.light(intensity: 0.6)
                    }
                    .bookshelfBookLongPress(for: item.book) { contextMenuBuilder(item.book) }
                }

                // Center hero star book
                if list.indices.contains(safeIndex) {
                    let centerBook = list[safeIndex]
                    HardcoverBookView(book: centerBook, showBellyBand: false, cornerRadius: 8, showShadow: true)
                        .frame(width: isWide ? 132 : 112, height: isWide ? 186 : 158)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(palette.accent.opacity(0.45), lineWidth: 1.2)
                        )
                        .shadow(color: palette.accent.opacity(0.28), radius: 18, y: 4)
                        .bookTransitionAnchor(
                            sourceID: "orbit-\(centerBook.id)",
                            bookID: centerBook.id,
                            landingStyle: .pushForward
                        )
                        .id(centerBook.id)
                        .transition(.scale(scale: 0.88).combined(with: .opacity))
                        .zIndex(8)
                        .onTapGesture { onOpenBook(centerBook) }
                        .bookshelfBookLongPress(for: centerBook) { contextMenuBuilder(centerBook) }
                }
            }
            .scaleEffect(stageScale)
            .frame(maxWidth: .infinity)
            .frame(height: stageHeight)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { value in
                        if dragStartPhase == nil {
                            guard abs(value.translation.width) >= abs(value.translation.height) * 0.7 else { return }
                            dragStartPhase = orbitPhase
                            dragOriginX = value.translation.width
                        }
                        guard let start = dragStartPhase else { return }
                        var tx = Transaction()
                        tx.disablesAnimations = true
                        tx.isContinuous = true
                        withTransaction(tx) {
                            orbitPhase = start + Double(value.translation.width - dragOriginX) * 0.55
                        }
                    }
                    .onEnded { value in
                        if let start = dragStartPhase {
                            let originX = dragOriginX
                            let current = start + Double(value.translation.width - originX) * 0.55
                            let inertia = Double(value.predictedEndTranslation.width - value.translation.width) * 0.18
                            withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
                                orbitPhase = current + min(max(inertia, -72), 72)
                            }
                        }
                        dragStartPhase = nil
                        dragOriginX = 0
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
                    zoomSourceID: "orbit-\(list[safeIndex].id)",
                    shelfNamespace: shelfNamespace,
                    isFullscreen: isFullscreen,
                    onToggleFullscreen: onToggleFullscreen,
                    onOpenBook: onOpenBook,
                    onStep: { delta in
                        guard count > 1 else { return }
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
                            activeIndex = (safeIndex + delta + count) % count
                            orbitPhase += Double(delta) * 42
                        }
                        AppHaptics.light(intensity: 0.55)
                    },
                    contextMenuBuilder: contextMenuBuilder
                )
            }
        }
    }
}
