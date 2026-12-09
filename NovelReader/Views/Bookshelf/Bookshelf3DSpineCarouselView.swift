import SwiftUI
import UIKit

/// 3D isometric archive-box bookshelf carousel ("立体书脊书架").
/// Books stand shoulder-to-shoulder as solid matte 3D archival slipcases; dragging horizontally
/// (or tapping any spine / `< 06 / 10 >`) glides the row smoothly with calibrated inertia and
/// lifts the centered book upward while parting neighboring books to reveal its full angled cover.
struct Bookshelf3DSpineCarouselView<MenuContent: View>: View {
    let books: [Book]
    let palette: AppSkinPalette
    let shelfNamespace: Namespace.ID
    var openingBookID: UUID? = nil
    let onOpenBook: (Book) -> Void
    @ViewBuilder let contextMenuBuilder: (Book) -> MenuContent

    @Environment(\.colorScheme) private var colorScheme

    /// Continuous scroll position in book-index units (can move past bounds when looping).
    @State private var scrollPosition: CGFloat = 0
    @State private var dragStartPosition: CGFloat? = nil
    @State private var lastHapticIndex: Int = 0

    private let maxFeaturedCount = 12
    private let baseStepX: CGFloat = 29
    /// Slightly wider than projected cover width (~102.5pt) so the right neighbor frames the lifted
    /// book's edge cleanly without ever clipping its cover.
    private let extraRightSpread: CGFloat = 104
    private let liftHeight: CGFloat = 56
    /// Baseline Y offset places tucked books comfortably low so the lifted book's top-right isometric
    /// corner (`-108 - 37 - 2 = -147pt`) has >26pt of headroom inside the 348pt stage.
    private let baselineYOffset: CGFloat = 54
    private let dragPointsPerBook: CGFloat = 78

    private var featuredBooks: [Book] {
        Array(books.prefix(maxFeaturedCount))
    }

    private var isLooping: Bool {
        featuredBooks.count >= 5
    }

    private func wrappedIndex(_ raw: Int) -> Int {
        let count = featuredBooks.count
        guard count > 0 else { return 0 }
        let mod = raw % count
        return mod >= 0 ? mod : mod + count
    }

    private var activeIndex: Int {
        let count = featuredBooks.count
        guard count > 0 else { return 0 }
        let rounded = Int(scrollPosition.rounded())
        return isLooping ? wrappedIndex(rounded) : min(max(0, rounded), count - 1)
    }

    private var activeBook: Book? {
        guard featuredBooks.indices.contains(activeIndex) else { return nil }
        return featuredBooks[activeIndex]
    }

    private var visibleSlots: [Int] {
        let count = featuredBooks.count
        guard count > 0 else { return [] }
        if isLooping {
            let center = Int(scrollPosition.rounded())
            return Array((center - 7)...(center + 7))
        } else {
            return Array(0..<count)
        }
    }

    var body: some View {
        let count = featuredBooks.count
        VStack(alignment: .leading, spacing: 14) {
            // 3D Isometric Archive Shelf Stage (edge-to-edge with soft horizontal mask, generous top headroom)
            ZStack {
                ForEach(visibleSlots, id: \.self) { slot in
                    let bookIdx = isLooping ? wrappedIndex(slot) : slot
                    let book = featuredBooks[bookIdx]
                    let signedDelta = CGFloat(slot) - scrollPosition
                    let absDelta = abs(signedDelta)
                    let liftFactor: CGFloat = absDelta < 1.0 ? 0.5 * (1.0 + cos(absDelta * .pi)) : 0.0
                    let rightT = min(max(signedDelta, 0), 1)
                    let smoothRight = rightT * rightT * (3 - 2 * rightT)
                    let xOffset = signedDelta * baseStepX + smoothRight * extraRightSpread - 52
                    let yOffset = baselineYOffset - liftFactor * liftHeight
                    let isCenter = absDelta < 0.35
                    let isOpeningThis = isCenter && openingBookID == book.id
                    let extraLift: CGFloat = isOpeningThis ? 16 : 0

                    Archive3DBookBox(
                        book: book,
                        displayNumber: bookIdx + 1,
                        isLifted: isCenter,
                        palette: palette,
                        isDark: colorScheme == .dark
                    )
                    .opacity(isOpeningThis ? 0.0 : 1.0)
                    .offset(x: xOffset, y: yOffset - extraLift)
                    // Strict monotonic painter's order (left -> right): every book sits cleanly in front of
                    // the book to its left, while `extraRightSpread` parts the right neighbor past the cover.
                    .zIndex(Double(slot))
                    .animation(.easeOut(duration: 0.14), value: isOpeningThis)
                    .onTapGesture {
                        if isCenter {
                            onOpenBook(book)
                        } else {
                            snap(to: CGFloat(slot))
                        }
                    }
                    .contextMenu {
                        contextMenuBuilder(book)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 348)
            .mask {
                // Fade only the far left/right stage edges cleanly so solid boxes never x-ray through each other
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: .black, location: 0.06),
                        .init(color: .black, location: 0.94),
                        .init(color: .clear, location: 1.0)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            }
            .contentShape(Rectangle())
            .padding(.horizontal, -18)
            .highPriorityGesture(
                DragGesture(minimumDistance: 10)
                    .onChanged { value in
                        guard count > 1 else { return }
                        if dragStartPosition == nil {
                            guard abs(value.translation.width) >= abs(value.translation.height) * 0.85 else { return }
                            dragStartPosition = scrollPosition
                        }
                        guard let start = dragStartPosition else { return }
                        let rawDelta = -value.translation.width / dragPointsPerBook
                        // Cap single continuous drag to prevent rapid multi-lap jumps that disorient the eye
                        let deltaBooks = min(max(rawDelta, -4.5), 4.5)
                        var nextPos = start + deltaBooks
                        if !isLooping {
                            let maxIdx = CGFloat(max(0, count - 1))
                            if nextPos < 0 { nextPos *= 0.35 }
                            if nextPos > maxIdx { nextPos = maxIdx + (nextPos - maxIdx) * 0.35 }
                        }
                        scrollPosition = nextPos
                        fireHapticIfIndexChanged()
                    }
                    .onEnded { value in
                        guard let start = dragStartPosition else { return }
                        dragStartPosition = nil
                        guard count > 1 else { return }
                        let currentDelta = min(max(-value.translation.width / dragPointsPerBook, -4.5), 4.5)
                        let velocityDelta = (-value.predictedEndTranslation.width / dragPointsPerBook) - (-value.translation.width / dragPointsPerBook)
                        // Gentle, predictable flick momentum (at most ±1.5 extra books) for crisp control
                        let clampedBoost = min(max(velocityDelta * 0.35, -1.5), 1.5)
                        let rawTarget = (start + currentDelta + clampedBoost).rounded()
                        let target: CGFloat = isLooping
                            ? rawTarget
                            : min(max(0, rawTarget), CGFloat(count - 1))
                        snap(to: target)
                    }
            )
            .onChange(of: featuredBooks.map(\.id)) { _, _ in
                if !isLooping {
                    let maxIdx = CGFloat(max(0, featuredBooks.count - 1))
                    scrollPosition = min(max(0, scrollPosition), maxIdx)
                }
            }

            // Active Book Caption Bar + Open Arrow + Pager Stepper
            if let book = activeBook {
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
                                    Text(book.author.isEmpty ? book.sourceType.mediaCategory.label : book.author)
                                        .lineLimit(1)
                                    Text("·")
                                    if book.unreadUpdateCount > 0 {
                                        Text("更新 \(book.unreadUpdateCount) 章")
                                            .foregroundStyle(palette.accent)
                                    } else if book.totalChapters > 0 {
                                        Text("已读 \(Int((book.readingProgress * 100).rounded()))%")
                                    } else {
                                        Text(book.sourceType.mediaCategory.label)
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
                        .accessibilityLabel("打开阅读《\(book.title)》")
                    }
                    .matchedTransitionSource(id: "spine-\(book.id)", in: shelfNamespace)
                    .contextMenu {
                        contextMenuBuilder(book)
                    }

                    // Compact Pager Stepper: < 06 / 10 >
                    if count > 1 {
                        HStack {
                            Spacer()
                            HStack(spacing: 4) {
                                Button {
                                    step(by: -1)
                                } label: {
                                    Image(systemName: "chevron.left")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(!isLooping && activeIndex == 0 ? palette.inkMuted : palette.inkSecondary)
                                        .frame(width: 36, height: 34)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .disabled(!isLooping && activeIndex == 0)
                                .accessibilityLabel("上一本书")

                                Text(String(format: "%02d / %02d", activeIndex + 1, count))
                                    .font(.caption.monospacedDigit().weight(.medium))
                                    .foregroundStyle(palette.inkSecondary)
                                    .frame(minWidth: 52)

                                Button {
                                    step(by: 1)
                                } label: {
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(!isLooping && activeIndex + 1 >= count ? palette.inkMuted : palette.inkSecondary)
                                        .frame(width: 36, height: 34)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .disabled(!isLooping && activeIndex + 1 >= count)
                                .accessibilityLabel("下一本书")
                            }
                            .padding(.horizontal, 4)
                            .liquidGlassSurface(palette, in: Capsule())
                        }
                    }
                }
                .padding(.horizontal, 2)
            }
        }
    }

    private func step(by delta: Int) {
        let count = featuredBooks.count
        guard count > 1 else { return }
        let current = scrollPosition.rounded()
        let next: CGFloat = isLooping
            ? current + CGFloat(delta)
            : min(max(0, current + CGFloat(delta)), CGFloat(count - 1))
        snap(to: next)
    }

    private func snap(to target: CGFloat) {
        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
            scrollPosition = target
        }
        fireHapticIfIndexChanged()
    }

    private func fireHapticIfIndexChanged() {
        let idx = activeIndex
        guard idx != lastHapticIndex else { return }
        lastHapticIndex = idx
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.55)
    }
}

// MARK: - Single 3D Isometric Archival Book Slipcase

private struct Archive3DBookBox: View {
    let book: Book
    let displayNumber: Int
    let isLifted: Bool
    let palette: AppSkinPalette
    let isDark: Bool

    private let spineWidth: CGFloat = 26
    private let coverRawWidth: CGFloat = 122
    private let boxHeight: CGFloat = 216
    private let shearXScale: CGFloat = 0.84
    private let shearYSlope: CGFloat = -0.30

    private var projectedCoverWidth: CGFloat { coverRawWidth * shearXScale }
    private var projectedRiseY: CGFloat { coverRawWidth * abs(shearYSlope) }

    /// Solid matte archival box fills derived from `AppSkinPalette` & current Light/Dark mode.
    private var spineFill: Color {
        palette.cardSurface
    }

    private var coverFrameFill: Color {
        isDark ? palette.canvasTop : palette.cardElevated
    }

    private var topCapFill: Color {
        isDark ? palette.cardElevated : palette.cardBorder.opacity(0.45)
    }

    private var edgeStroke: Color {
        isDark ? palette.inkPrimary.opacity(isLifted ? 0.28 : 0.14) : palette.inkPrimary.opacity(isLifted ? 0.24 : 0.12)
    }

    private var verticalTitleChars: [String] {
        let chars = Array(book.title)
        let maxChars = 9
        if chars.count > maxChars {
            return chars.prefix(maxChars).map(String.init) + ["⋮"]
        }
        return chars.map(String.init)
    }

    private var archiveFooterCode: String {
        let pct = Int((book.readingProgress * 100).rounded())
        if book.totalChapters > 0 && pct > 0 {
            return String(format: "P%02d · %03d", pct, displayNumber)
        }
        return String(format: "GY-%04d", displayNumber)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            // 1. Top Isometric Thickness Cap (Parallelogram)
            Path { path in
                let p0 = CGPoint(x: 0, y: 0)
                let p1 = CGPoint(x: spineWidth, y: 0)
                let p2 = CGPoint(x: spineWidth + projectedCoverWidth, y: -projectedRiseY)
                let p3 = CGPoint(x: projectedCoverWidth, y: -projectedRiseY)
                path.move(to: p0)
                path.addLine(to: p1)
                path.addLine(to: p2)
                path.addLine(to: p3)
                path.closeSubpath()
            }
            .fill(topCapFill)
            .overlay {
                Path { path in
                    path.move(to: CGPoint(x: 0, y: 0))
                    path.addLine(to: CGPoint(x: projectedCoverWidth, y: -projectedRiseY))
                    path.addLine(to: CGPoint(x: spineWidth + projectedCoverWidth, y: -projectedRiseY))
                    path.addLine(to: CGPoint(x: spineWidth, y: 0))
                    path.closeSubpath()
                }
                .stroke(edgeStroke, lineWidth: 0.8)
            }

            // 2. Angled Isometric Cover Face (Right Side, anchored flush to Spine's right edge)
            coverFace
                .frame(width: coverRawWidth, height: boxHeight)
                .transformEffect(CGAffineTransform(
                    a: shearXScale,
                    b: shearYSlope,
                    c: 0,
                    d: 1,
                    tx: spineWidth,
                    ty: 0
                ))

            // 3. Front-Left Vertical Spine Face
            spineFace
                .frame(width: spineWidth, height: boxHeight)
        }
        .frame(width: spineWidth + projectedCoverWidth, height: boxHeight, alignment: .topLeading)
        .shadow(
            color: isLifted ? palette.shelfShadow.opacity(0.32) : .clear,
            radius: isLifted ? 14 : 0,
            x: isLifted ? 3 : 0,
            y: isLifted ? 12 : 0
        )
    }

    private var spineFace: some View {
        VStack(spacing: 0) {
            Text(String(format: "%02d", displayNumber))
                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(isLifted ? palette.accent : palette.inkMuted)
                .padding(.top, 9)

            Spacer(minLength: 8)

            VStack(spacing: 1) {
                ForEach(Array(verticalTitleChars.enumerated()), id: \.offset) { _, ch in
                    Text(ch)
                        .font(.system(size: 10.5, weight: isLifted ? .semibold : .medium))
                        .foregroundStyle(isLifted ? palette.inkPrimary : palette.inkSecondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 2)

            Spacer(minLength: 8)

            Circle()
                .stroke(palette.inkMuted.opacity(isLifted ? 0.7 : 0.42), lineWidth: 0.9)
                .frame(width: 6, height: 6)
                .padding(.bottom, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(spineFill)
        .overlay(
            Rectangle()
                .stroke(edgeStroke, lineWidth: 0.85)
        )
    }

    private var coverFace: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text(String(format: "NO.%03d", displayNumber))
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(palette.inkSecondary)
                Spacer(minLength: 0)
                if book.unreadUpdateCount > 0 {
                    Circle()
                        .fill(palette.accent)
                        .frame(width: 6, height: 6)
                }
            }

            HardcoverBookView(book: book, showBellyBand: false, cornerRadius: 3, showShadow: false)
                .padding(.trailing, -4.5)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .strokeBorder(edgeStroke.opacity(0.6), lineWidth: 0.6)
                )

            HStack {
                Spacer(minLength: 0)
                Text(archiveFooterCode)
                    .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(palette.inkMuted)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(coverFrameFill)
        .overlay(
            Rectangle()
                .stroke(edgeStroke, lineWidth: 0.85)
        )
    }
}
