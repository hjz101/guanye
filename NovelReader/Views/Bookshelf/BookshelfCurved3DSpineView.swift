import SwiftUI
import UIKit

// MARK: - Pure Curved-Arc 3D Spine Layout Math (Testable, Seamless Infinite Loop)

struct BookshelfCurved3DSpinePlacement: Equatable, Sendable {
    let slot: Int
    let bookIndex: Int
    let xOffset: CGFloat
    let yOffset: CGFloat
    let scale: CGFloat
    let yawDegrees: Double
    let opacity: Double
    let zIndex: Double
    let isCenter: Bool
    let waveLift: CGFloat
}

enum BookshelfCurved3DSpineLayout {
    static let visibleHalfSpan = 7

    static func wrappedIndex(_ raw: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        let mod = raw % count
        return mod >= 0 ? mod : mod + count
    }

    static func activeIndex(scrollPosition: CGFloat, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return wrappedIndex(Int(scrollPosition.rounded()), count: count)
    }

    /// Computes curved-arc 3D spine shelf geometry:
    /// - Cylindrical X foreshortening so outer spines curve gently along an arc instead of a stiff ruler
    /// - Convex arch + subtle isometric diagonal perspective sweep on Y
    /// - Smooth Gaussian multi-book wave lift so adjacent books undulate organically while swiping
    /// - Gentle 3D fanning yaw (`rotation3DEffect`) + depth scaling + soft edge dimming
    /// - Seamless infinite looping for any `totalCount >= 2`
    static func placements(
        scrollPosition: CGFloat,
        totalCount: Int
    ) -> [BookshelfCurved3DSpinePlacement] {
        guard totalCount > 0 else { return [] }

        let baseStepX: CGFloat = 30
        let extraRightSpread: CGFloat = 102
        let leftParting: CGFloat = 6
        let baselineYOffset: CGFloat = 34
        let liftHeight: CGFloat = 48

        let slots: [Int]
        if totalCount > 1 {
            let center = Int(scrollPosition.rounded())
            slots = Array((center - visibleHalfSpan)...(center + visibleHalfSpan))
        } else {
            slots = [0]
        }

        return slots.map { slot in
            let bookIdx = wrappedIndex(slot, count: totalCount)
            let signedDelta = CGFloat(slot) - scrollPosition
            let absDelta = abs(signedDelta)
            let clampedDelta = min(max(signedDelta, -6.5), 6.5)
            let clampedAbs = abs(clampedDelta)

            // Smooth Gaussian multi-book ripple wave (lifted hero + poised adjacent neighbor)
            let waveLift = CGFloat(exp(-Double(absDelta * absDelta) / 0.85))

            // Cylindrical arc foreshortening on X + smooth parting around the lifted book's cover
            let arcAngle = Double(clampedDelta) * 0.145
            let curvedBaseX = CGFloat(sin(arcAngle)) * (baseStepX / 0.145)
            let rightT = min(max((signedDelta + 0.08) / 1.08, 0), 1)
            let smoothRight = rightT * rightT * (3 - 2 * rightT)
            let leftT = min(max((-signedDelta) / 1.0, 0), 1)
            let smoothLeft = leftT * leftT * (3 - 2 * leftT)
            let xOffset = curvedBaseX + smoothRight * extraRightSpread - smoothLeft * leftParting - 50

            // Curved convex arc + gentle diagonal perspective slope (matching the 3/4 isometric camera)
            let arcY = 0.85 * clampedAbs * clampedAbs + 2.2 * clampedDelta
            let yOffset = baselineYOffset + arcY - waveLift * liftHeight

            // Subtle 3D perspective scale & inward fanning yaw along the curved rail
            let scale = 1.0 + 0.035 * waveLift - min(absDelta, 6.0) * 0.022
            let yawDegrees = Double(clampedDelta) * -3.0

            // Soft atmospheric dimming toward far ends of the arc
            let opacity = max(0.38, 1.0 - max(0.0, Double(absDelta) - 2.2) * 0.12)
            let isCenter = absDelta < 0.36

            return BookshelfCurved3DSpinePlacement(
                slot: slot,
                bookIndex: bookIdx,
                xOffset: xOffset,
                yOffset: yOffset,
                scale: scale,
                yawDegrees: yawDegrees,
                opacity: opacity,
                zIndex: Double(slot),
                isCenter: isCenter,
                waveLift: waveLift
            )
        }
    }
}

// MARK: - Curved-Arc 3D Archival Spine Bookshelf ("立体书脊")

/// Curved-arc 3D isometric archival slipcase bookshelf carousel ("立体书脊").
/// Books stand shoulder-to-shoulder as matte 3D slipcases along a graceful perspective arc;
/// swiping ripples books along a Gaussian wave, fanning gently in 3D space with seamless
/// continuous looping from book 1 through N and back to 1.
struct Bookshelf3DSpineCarouselView<MenuContent: View>: View {
    let books: [Book]
    let palette: AppSkinPalette
    let shelfNamespace: Namespace.ID
    var openingBookID: UUID? = nil
    var closingHiddenBookID: UUID? = nil
    var isFullscreen: Bool = false
    var onToggleFullscreen: (() -> Void)? = nil
    let onOpenBook: (Book) -> Void
    @ViewBuilder let contextMenuBuilder: (Book) -> MenuContent

    @Environment(\.colorScheme) private var colorScheme

    /// Continuous unbounded scroll position in book-index units for seamless infinite looping.
    @State private var scrollPosition: CGFloat = 0
    @State private var dragStartPosition: CGFloat? = nil
    @State private var dragOriginX: CGFloat = 0
    @State private var lastHapticIndex: Int = 0

    private let dragPointsPerBook: CGFloat = 68

    private var count: Int { books.count }

    private var activeIndex: Int {
        BookshelfCurved3DSpineLayout.activeIndex(scrollPosition: scrollPosition, count: count)
    }

    private var activeBook: Book? {
        guard books.indices.contains(activeIndex) else { return nil }
        return books[activeIndex]
    }

    var body: some View {
        let items = BookshelfCurved3DSpineLayout.placements(
            scrollPosition: scrollPosition,
            totalCount: count
        )

        VStack(alignment: .leading, spacing: 14) {
            ZStack {
                // Soft ambient shelf shadow grounding the curved 3D spine arc
                if count > 0 {
                    Ellipse()
                        .fill(
                            RadialGradient(
                                colors: [
                                    palette.shelfShadow.opacity(colorScheme == .dark ? 0.34 : 0.15),
                                    palette.shelfShadow.opacity(0.0)
                                ],
                                center: .center,
                                startRadius: 12,
                                endRadius: 165
                            )
                        )
                        .frame(width: 330, height: 52)
                        .offset(y: 138)
                        .allowsHitTesting(false)
                        .zIndex(-9999)
                }

                ForEach(items, id: \.slot) { item in
                    let book = books[item.bookIndex]
                    let isOpeningThis = item.isCenter && openingBookID == book.id
                    let isClosingHidden = item.isCenter && closingHiddenBookID == book.id
                    let extraLift: CGFloat = isOpeningThis ? 16 : 0

                    Archive3DBookBox(
                        book: book,
                        displayNumber: item.bookIndex + 1,
                        isLifted: item.isCenter,
                        palette: palette,
                        isDark: colorScheme == .dark
                    )
                    .equatable()
                    .background {
                        if item.isCenter && dragStartPosition == nil && !isOpeningThis && !isClosingHidden {
                            Color.clear
                                .onGeometryChange(for: CGRect.self) { proxy in
                                    proxy.frame(in: .global)
                                } action: { rect in
                                    BookTransitionOverlayStore.shared.registerSlotAnchor(
                                        sourceID: "spine-\(book.id)",
                                        bookID: book.id,
                                        frame: rect,
                                        displayNumber: item.bookIndex + 1,
                                        landingStyle: .spine3D
                                    )
                                }
                        }
                    }
                    .scaleEffect(item.scale)
                    .rotation3DEffect(
                        .degrees(item.yawDegrees),
                        axis: (x: 0, y: 1, z: 0),
                        perspective: 0.45
                    )
                    .opacity((isOpeningThis || isClosingHidden) ? 0.0 : item.opacity)
                    .offset(x: item.xOffset, y: item.yOffset - extraLift)
                    // Strict left -> right painter's order so each slipcase frames cleanly behind its right neighbor
                    .zIndex(item.zIndex)
                    .animation(.easeOut(duration: 0.14), value: isOpeningThis)
                    .ipadHoverLift()
                    .onTapGesture {
                        if item.isCenter {
                            onOpenBook(book)
                        } else {
                            snap(to: CGFloat(item.slot))
                        }
                    }
                    .bookshelfBookLongPress(for: book) {
                        contextMenuBuilder(book)
                    }
                }
            }
            .scaleEffect(isFullscreen ? 1.12 : 1.0)
            .frame(maxWidth: .infinity)
            .frame(height: isFullscreen ? 500 : 376)
            .background {
                if count > 1 {
                    Group {
                        Button("") { snap(to: scrollPosition - 1) }
                            .keyboardShortcut(.leftArrow, modifiers: [])
                        Button("") { snap(to: scrollPosition + 1) }
                            .keyboardShortcut(.rightArrow, modifiers: [])
                    }
                    .opacity(0.001)
                    .frame(width: 1, height: 1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
            .padding(.horizontal, -18)
            .highPriorityGesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { value in
                        guard count > 1 else { return }
                        if dragStartPosition == nil {
                            guard abs(value.translation.width) >= abs(value.translation.height) * 0.78 else { return }
                            dragStartPosition = scrollPosition
                            dragOriginX = value.translation.width
                        }
                        guard let start = dragStartPosition else { return }
                        let deltaBooks = -(value.translation.width - dragOriginX) / dragPointsPerBook
                        var tx = Transaction()
                        tx.disablesAnimations = true
                        tx.isContinuous = true
                        withTransaction(tx) {
                            scrollPosition = start + deltaBooks
                        }
                        fireHapticIfIndexChanged()
                    }
                    .onEnded { value in
                        guard let start = dragStartPosition else { return }
                        let originX = dragOriginX
                        dragStartPosition = nil
                        dragOriginX = 0
                        guard count > 1 else { return }
                        let currentDelta = -(value.translation.width - originX) / dragPointsPerBook
                        let velocityDelta = (-(value.predictedEndTranslation.width - originX) / dragPointsPerBook) - currentDelta
                        let clampedBoost = min(max(velocityDelta * 0.35, -2.5), 2.5)
                        let target = (start + currentDelta + clampedBoost).rounded()
                        snap(to: target)
                    }
            )
            .onChange(of: books.count) { _, newCount in
                if newCount <= 1 {
                    scrollPosition = 0
                    lastHapticIndex = 0
                }
            }

            // Active Book Caption Bar + Fullscreen Toggle + Open Arrow + Seamless Stepper
            if let book = activeBook {
                BookshelfShowcaseCaptionBar(
                    book: book,
                    activeIndex: activeIndex,
                    totalCount: count,
                    canStepBackward: count > 1,
                    canStepForward: count > 1,
                    palette: palette,
                    zoomSourceID: "spine-\(book.id)",
                    shelfNamespace: shelfNamespace,
                    isFullscreen: isFullscreen,
                    enableStepKeyboardShortcuts: false,
                    onToggleFullscreen: onToggleFullscreen,
                    onOpenBook: onOpenBook,
                    onStep: { delta in step(by: delta) },
                    contextMenuBuilder: contextMenuBuilder
                )
            }
        }
    }

    private func step(by delta: Int) {
        guard count > 1 else { return }
        snap(to: scrollPosition.rounded() + CGFloat(delta))
    }

    private func snap(to target: CGFloat) {
        withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
            scrollPosition = target
        }
        fireHapticIfIndexChanged()
    }

    private func fireHapticIfIndexChanged() {
        let idx = activeIndex
        guard idx != lastHapticIndex else { return }
        lastHapticIndex = idx
        AppHaptics.light(intensity: 0.55)
    }
}

// MARK: - Single 3D Isometric Archival Book Slipcase

struct Archive3DBookBox: View, Equatable {
    let book: Book
    let displayNumber: Int
    let isLifted: Bool
    let palette: AppSkinPalette
    let isDark: Bool

    nonisolated static func == (lhs: Archive3DBookBox, rhs: Archive3DBookBox) -> Bool {
        MainActor.assumeIsolated {
            lhs.book.id == rhs.book.id
                && lhs.displayNumber == rhs.displayNumber
                && lhs.isLifted == rhs.isLifted
                && lhs.isDark == rhs.isDark
                && lhs.book.title == rhs.book.title
                && lhs.book.coverLocalPath == rhs.book.coverLocalPath
                && lhs.book.coverRemoteURL == rhs.book.coverRemoteURL
                && lhs.book.unreadUpdateCount == rhs.book.unreadUpdateCount
                && lhs.book.totalChapters == rhs.book.totalChapters
                && lhs.book.currentChapterIndex == rhs.book.currentChapterIndex
                && lhs.palette.accent == rhs.palette.accent
                && lhs.palette.cardSurface == rhs.palette.cardSurface
        }
    }

    static let intrinsicSpineWidth: CGFloat = 26
    static let intrinsicCoverRawWidth: CGFloat = 122
    static let intrinsicShearXScale: CGFloat = 0.84
    static let intrinsicWidth: CGFloat = intrinsicSpineWidth + intrinsicCoverRawWidth * intrinsicShearXScale
    static let intrinsicHeight: CGFloat = 216

    private let spineWidth: CGFloat = Archive3DBookBox.intrinsicSpineWidth
    private let coverRawWidth: CGFloat = Archive3DBookBox.intrinsicCoverRawWidth
    private let boxHeight: CGFloat = Archive3DBookBox.intrinsicHeight
    private let shearXScale: CGFloat = Archive3DBookBox.intrinsicShearXScale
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

    private var verticalTitleText: String {
        let chars = Array(book.title)
        let maxChars = 9
        if chars.count > maxChars {
            return (chars.prefix(maxChars).map(String.init) + ["⋮"]).joined(separator: "\n")
        }
        return chars.map(String.init).joined(separator: "\n")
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

            Text(verticalTitleText)
                .font(.system(size: 10.5, weight: isLifted ? .semibold : .medium))
                .foregroundStyle(isLifted ? palette.inkPrimary : palette.inkSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(1)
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

            HardcoverBookView(book: book, showBellyBand: false, cornerRadius: 3, showShadow: false, palette: palette)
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
