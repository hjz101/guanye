import SwiftUI
import UIKit

// MARK: - Pure 360° Circular Ring Math (Testable, Seamless Across 0 / 2π)

struct Bookshelf3DRingPlacement: Equatable, Sendable {
    let slot: Int
    let bookIndex: Int
    /// Signed orbit angle in [-π, +π], where 0 is front-center and ±π is rear apex.
    let orbitTheta: Double
    /// Box orientation angle (orbitTheta + subtle resting yaw) for solid 3D front/back/side faces.
    let boxTheta: Double
    let xOffset: CGFloat
    let yOffset: CGFloat
    let scale: CGFloat
    let opacity: Double
    let zIndex: Double
    let isCenter: Bool
    /// Normalized depth in [0, 1] (1 = front center, 0 = far back).
    let depthNormalized: Double
}

enum Bookshelf3DRingLayout {
    /// Caps simultaneous views on the 360° ring for steady 120fps even with large libraries.
    static let maxVisibleRingSlots = 16
    /// Subtle resting yaw so even the front-center book reveals sculptural 3D spine depth.
    static let restingYawRadians: Double = 12.0 * .pi / 180.0

    static func wrappedIndex(_ raw: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        let mod = raw % count
        return mod >= 0 ? mod : mod + count
    }

    static func activeIndex(scrollPosition: CGFloat, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return wrappedIndex(Int(scrollPosition.rounded()), count: count)
    }

    /// Shortest signed angular step on the ring from `scrollPosition` to bring `bookIndex` to front.
    static func shortestTargetScrollPosition(
        forBookIndex bookIndex: Int,
        from scrollPosition: CGFloat,
        count: Int
    ) -> CGFloat {
        guard count > 1 else { return 0 }
        let currentIndex = wrappedIndex(Int(scrollPosition.rounded()), count: count)
        var delta = bookIndex - currentIndex
        let half = count / 2
        if delta > half {
            delta -= count
        } else if delta < -half {
            delta += count
        }
        return scrollPosition.rounded() + CGFloat(delta)
    }

    /// Produces placements for all visible ring items.
    /// - When `count <= maxVisibleRingSlots`, every book stays permanently mounted on the closed 360° circle.
    /// - When `count > maxVisibleRingSlots`, a 16-slot virtual ring wraps seamlessly through all `count` books
    ///   with invisible handoff at the rear apex (`|θ| -> π`).
    static func placements(
        scrollPosition: CGFloat,
        totalCount: Int,
        stageWidth: CGFloat,
        isFullscreen: Bool
    ) -> [Bookshelf3DRingPlacement] {
        guard totalCount > 0 else { return [] }

        let radiusX: CGFloat = totalCount == 1
            ? 0
            : min(max(96, stageWidth * 0.37), isFullscreen ? 168 : 148)
        let radiusY: CGFloat = totalCount == 1 ? 0 : (isFullscreen ? 54 : 42)
        let focusLift: CGFloat = isFullscreen ? 14 : 10

        let usesVirtualWindow = totalCount > maxVisibleRingSlots
        let ringSlots = usesVirtualWindow ? maxVisibleRingSlots : totalCount
        let stepAngle = (2.0 * .pi) / Double(ringSlots)

        let slots: [Int]
        if usesVirtualWindow {
            let center = Int(scrollPosition.rounded())
            slots = Array((center - 7)...(center + 8))
        } else {
            slots = Array(0..<totalCount)
        }

        return slots.map { slot in
            let bookIdx = wrappedIndex(slot, count: totalCount)
            let rawDelta = Double(CGFloat(slot) - scrollPosition)
            let rawTheta = rawDelta * stepAngle
            let sinT = sin(rawTheta)
            let cosT = cos(rawTheta)
            let orbitTheta = atan2(sinT, cosT)
            let boxTheta = rawTheta + restingYawRadians

            let depthNormalized = (cosT + 1.0) * 0.5
            let focusFactor = pow(max(0.0, cosT), 6.0)

            let x = CGFloat(sinT) * radiusX
            let y = CGFloat(cosT) * radiusY - CGFloat(focusFactor) * focusLift
            let scale = CGFloat(0.56 + 0.44 * depthNormalized + 0.04 * focusFactor)

            var opacity = 0.48 + 0.52 * pow(depthNormalized, 0.7)
            if usesVirtualWindow {
                // Ramp down to 0 before |rawDelta| reaches 7.5 (where the virtual window advances),
                // guaranteeing completely invisible slot handoff at the rear apex.
                let absRawTheta = abs(rawTheta)
                let fadeStart = 0.72 * .pi
                let fadeEnd = 0.93 * .pi
                if absRawTheta > fadeStart {
                    let t = min(1.0, (absRawTheta - fadeStart) / (fadeEnd - fadeStart))
                    opacity *= (1.0 - t)
                }
            }

            let isCenter = totalCount == 1 || abs(orbitTheta) < (stepAngle * 0.42)

            return Bookshelf3DRingPlacement(
                slot: slot,
                bookIndex: bookIdx,
                orbitTheta: orbitTheta,
                boxTheta: boxTheta,
                xOffset: x,
                yOffset: y,
                scale: scale,
                opacity: max(0.0, min(1.0, opacity)),
                zIndex: cosT * 1000.0 + (isCenter ? 20.0 : 0.0),
                isCenter: isCenter,
                depthNormalized: depthNormalized
            )
        }
    }
}

// MARK: - 360° Orbital 3D Archival Bookshelf ("万花筒")

/// 360° circular 3D archival bookshelf carousel ("万花筒").
/// Books orbit around a closed 360° tilted ring with real front, back, spine, and page-block faces;
/// swiping continuously in either direction loops seamlessly from book 1 through N and back to 1
/// with zero seam or dead end.
struct BookshelfKaleidoscopeCarouselView<MenuContent: View>: View {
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

    /// Continuous scroll position in book-index units (unbounded for seamless infinite 360° rotation).
    @State private var scrollPosition: CGFloat = 0
    @State private var dragStartPosition: CGFloat? = nil
    @State private var dragOriginX: CGFloat = 0
    @State private var lastHapticIndex: Int = 0

    private var count: Int { books.count }

    private var activeIndex: Int {
        Bookshelf3DRingLayout.activeIndex(scrollPosition: scrollPosition, count: count)
    }

    private var activeBook: Book? {
        guard books.indices.contains(activeIndex) else { return nil }
        return books[activeIndex]
    }

    private var dragPointsPerBook: CGFloat {
        // Keep one smooth horizontal swipe feeling consistent regardless of library size.
        count >= 12 ? 56 : 68
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            GeometryReader { proxy in
                let stageWidth = proxy.size.width
                let ringItems = Bookshelf3DRingLayout.placements(
                    scrollPosition: scrollPosition,
                    totalCount: count,
                    stageWidth: stageWidth,
                    isFullscreen: isFullscreen
                )

                ZStack {
                    // Subtle elliptical turntable track reinforces the 360° circular ring geometry.
                    if count > 1 {
                        OrbitRingFloorGuide(
                            stageWidth: stageWidth,
                            isFullscreen: isFullscreen,
                            palette: palette
                        )
                        .zIndex(-2000)
                    }

                    ForEach(ringItems, id: \.slot) { item in
                        let book = books[item.bookIndex]
                        let isOpeningThis = item.isCenter && openingBookID == book.id
                        let isClosingHidden = item.isCenter && closingHiddenBookID == book.id
                        let extraLift: CGFloat = isOpeningThis ? 18 : 0

                        Orbit3DArchivalBook(
                            book: book,
                            displayNumber: item.bookIndex + 1,
                            boxTheta: item.boxTheta,
                            isFocused: item.isCenter,
                            depthNormalized: item.depthNormalized,
                            palette: palette,
                            isDark: colorScheme == .dark
                        )
                        .background {
                            if item.isCenter && dragStartPosition == nil && !isOpeningThis && !isClosingHidden {
                                Color.clear
                                    .onGeometryChange(for: CGRect.self) { proxy in
                                        proxy.frame(in: .global)
                                    } action: { rect in
                                        BookTransitionOverlayStore.shared.registerSlotAnchor(
                                            sourceID: "kaleidoscope-\(book.id)",
                                            bookID: book.id,
                                            frame: rect,
                                            displayNumber: item.bookIndex + 1,
                                            landingStyle: .kaleidoscope
                                        )
                                    }
                            }
                        }
                        .scaleEffect(item.scale)
                        .opacity((isOpeningThis || isClosingHidden) ? 0.0 : item.opacity)
                        .offset(x: item.xOffset, y: item.yOffset - extraLift)
                        .zIndex(item.zIndex)
                        .animation(.easeOut(duration: 0.14), value: isOpeningThis)
                        .ipadHoverLift()
                        .onTapGesture {
                            if item.isCenter {
                                onOpenBook(book)
                            } else if count > Bookshelf3DRingLayout.maxVisibleRingSlots {
                                snap(to: CGFloat(item.slot))
                            } else {
                                let target = Bookshelf3DRingLayout.shortestTargetScrollPosition(
                                    forBookIndex: item.bookIndex,
                                    from: scrollPosition,
                                    count: count
                                )
                                snap(to: target)
                            }
                        }
                        .bookshelfBookLongPress(for: book) {
                            contextMenuBuilder(book)
                        }
                    }
                }
                .frame(width: stageWidth, height: proxy.size.height)
            }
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
                            guard abs(value.translation.width) >= abs(value.translation.height) * 0.75 else { return }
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
                        let clampedBoost = min(max(velocityDelta * 0.35, -3.0), 3.0)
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

            // Active Book Caption Bar + Fullscreen Toggle + Open Arrow + Seamless 360° Stepper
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
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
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

// MARK: - Subtle 360° Orbit Floor Ring

private struct OrbitRingFloorGuide: View {
    let stageWidth: CGFloat
    let isFullscreen: Bool
    let palette: AppSkinPalette

    var body: some View {
        let radiusX = min(max(96, stageWidth * 0.37), isFullscreen ? 168 : 148)
        let radiusY: CGFloat = isFullscreen ? 54 : 42

        ZStack {
            Ellipse()
                .strokeBorder(
                    palette.inkMuted.opacity(0.13),
                    style: StrokeStyle(lineWidth: 1, dash: [3, 5])
                )
                .frame(width: radiusX * 2.08, height: radiusY * 2.08)

            Ellipse()
                .fill(
                    RadialGradient(
                        colors: [
                            palette.shelfShadow.opacity(0.16),
                            palette.shelfShadow.opacity(0.0)
                        ],
                        center: .center,
                        startRadius: 8,
                        endRadius: 92
                    )
                )
                .frame(width: 184, height: 40)
                .offset(y: radiusY + 8)
        }
        .offset(y: isFullscreen ? 94 : 84)
        .allowsHitTesting(false)
    }
}

// MARK: - Solid 3D Archival Book Prism (Front, Back, Spine, Page-Block)

struct Orbit3DArchivalBook: View {
    let book: Book
    let displayNumber: Int
    let boxTheta: Double
    let isFocused: Bool
    let depthNormalized: Double
    let palette: AppSkinPalette
    let isDark: Bool

    static let intrinsicCoverWidth: CGFloat = 128
    static let intrinsicBookHeight: CGFloat = 198

    private let coverWidth: CGFloat = Orbit3DArchivalBook.intrinsicCoverWidth
    private let bookHeight: CGFloat = Orbit3DArchivalBook.intrinsicBookHeight
    private let spineThickness: CGFloat = 24

    private var spineFill: Color {
        palette.cardSurface
    }

    private var coverFrameFill: Color {
        isDark ? palette.canvasTop : palette.cardElevated
    }

    private var edgeStroke: Color {
        let alpha = isFocused ? (isDark ? 0.30 : 0.24) : (isDark ? 0.16 : 0.13)
        return palette.inkPrimary.opacity(alpha)
    }

    private var verticalTitleText: String {
        let chars = Array(book.title)
        let maxChars = 8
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
        let sinT = sin(boxTheta)
        let cosT = cos(boxTheta)
        let showsBack = cosT < 0
        let showsSpine = sinT >= 0

        // Exact orthographic 3D prism seam equations:
        // Front face sits at z = +T/2, back face at z = -T/2, spine at x = -W/2, pages at x = +W/2.
        let mainFaceAngleDeg = showsBack
            ? atan2(-sinT, -cosT) * 180.0 / .pi
            : atan2(sinT, cosT) * 180.0 / .pi
        let mainFaceOffsetX = (showsBack ? -1.0 : 1.0) * (spineThickness * 0.5) * CGFloat(sinT)

        let sideAngleDeg = showsSpine
            ? atan2(-cosT, sinT) * 180.0 / .pi
            : atan2(cosT, -sinT) * 180.0 / .pi
        let sideOffsetX = (showsSpine ? -1.0 : 1.0) * (coverWidth * 0.5) * CGFloat(cosT)

        // Atmospheric dimming on angled/rear faces adds natural 3D lighting cues.
        let mainShadeOpacity = (1.0 - abs(cosT)) * 0.14 + (1.0 - depthNormalized) * 0.08
        let sideShadeOpacity = (1.0 - abs(sinT)) * 0.16 + 0.04

        ZStack {
            // Side face: Left Archival Spine (when sinT >= 0) or Right Page-Block (when sinT < 0)
            if abs(sinT) > 0.015 {
                Group {
                    if showsSpine {
                        spineFace
                    } else {
                        pageBlockFace
                    }
                }
                .overlay(palette.inkPrimary.opacity(sideShadeOpacity).allowsHitTesting(false))
                .frame(width: spineThickness, height: bookHeight)
                .rotation3DEffect(.degrees(sideAngleDeg), axis: (x: 0, y: 1, z: 0), perspective: 0)
                .offset(x: sideOffsetX)
            }

            // Main face: Archival Front Cover (front half) or Archival Back Cover (rear half, never mirrored)
            if abs(cosT) > 0.015 {
                Group {
                    if showsBack {
                        backCoverFace
                    } else {
                        frontCoverFace
                    }
                }
                .overlay(palette.inkPrimary.opacity(mainShadeOpacity).allowsHitTesting(false))
                .frame(width: coverWidth, height: bookHeight)
                .rotation3DEffect(.degrees(mainFaceAngleDeg), axis: (x: 0, y: 1, z: 0), perspective: 0)
                .offset(x: mainFaceOffsetX)
            }
        }
        .frame(width: coverWidth + spineThickness, height: bookHeight)
        .shadow(
            color: isFocused ? palette.shelfShadow.opacity(0.28) : .clear,
            radius: isFocused ? 14 : 0,
            x: 0,
            y: isFocused ? 12 : 0
        )
    }

    private var frontCoverFace: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text(String(format: "NO.%03d", displayNumber))
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(isFocused ? palette.accent : palette.inkSecondary)
                Spacer(minLength: 0)
                if book.unreadUpdateCount > 0 {
                    Circle()
                        .fill(palette.accent)
                        .frame(width: 6, height: 6)
                }
            }

            OrbitMemoizedCoverArt(book: book, palette: palette)
                .equatable()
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

    private var backCoverFace: some View {
        VStack(spacing: 8) {
            HStack {
                Text(String(format: "NO.%03d", displayNumber))
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundStyle(palette.inkMuted)
                Spacer(minLength: 0)
                Circle()
                    .stroke(palette.inkMuted.opacity(0.45), lineWidth: 0.8)
                    .frame(width: 6, height: 6)
            }

            Spacer(minLength: 4)

            VStack(spacing: 5) {
                Text(book.title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(palette.inkSecondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)

                if !book.author.isEmpty {
                    Text(book.author)
                        .font(.system(size: 9.5))
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 6)

            Spacer(minLength: 4)

            HStack {
                Spacer(minLength: 0)
                Text(archiveFooterCode)
                    .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(palette.inkMuted.opacity(0.85))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(spineFill)
        .overlay(
            Rectangle()
                .stroke(edgeStroke, lineWidth: 0.85)
        )
    }

    private var spineFace: some View {
        VStack(spacing: 0) {
            Text(String(format: "%02d", displayNumber))
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .foregroundStyle(isFocused ? palette.accent : palette.inkMuted)
                .padding(.top, 9)

            Spacer(minLength: 6)

            Text(verticalTitleText)
                .font(.system(size: 10, weight: isFocused ? .semibold : .medium))
                .foregroundStyle(isFocused ? palette.inkPrimary : palette.inkSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(1)
                .padding(.horizontal, 2)

            Spacer(minLength: 6)

            Circle()
                .stroke(palette.inkMuted.opacity(isFocused ? 0.7 : 0.42), lineWidth: 0.9)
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

    private var pageBlockFace: some View {
        ZStack {
            coverFrameFill

            HStack(spacing: 2.5) {
                ForEach(0..<6, id: \.self) { _ in
                    Rectangle()
                        .fill(palette.inkMuted.opacity(0.18))
                        .frame(width: 0.6)
                }
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 3)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(
            Rectangle()
                .stroke(edgeStroke, lineWidth: 0.85)
        )
    }
}

private struct OrbitMemoizedCoverArt: View, Equatable {
    let book: Book
    let palette: AppSkinPalette

    nonisolated static func == (lhs: OrbitMemoizedCoverArt, rhs: OrbitMemoizedCoverArt) -> Bool {
        MainActor.assumeIsolated {
            lhs.book.id == rhs.book.id
                && lhs.book.title == rhs.book.title
                && lhs.book.author == rhs.book.author
                && lhs.book.coverLocalPath == rhs.book.coverLocalPath
                && lhs.book.coverRemoteURL == rhs.book.coverRemoteURL
                && lhs.palette.isDarkAppearance == rhs.palette.isDarkAppearance
                && lhs.palette.accent == rhs.palette.accent
        }
    }

    var body: some View {
        HardcoverBookView(book: book, showBellyBand: false, cornerRadius: 3, showShadow: false, palette: palette)
    }
}
