import SwiftUI
import UIKit

/// Describes an in-flight 3D physical book-opening transition from the bookshelf into the reader.
struct BookOpeningRequest: Identifiable, Equatable {
    let id = UUID()
    let book: Book
    let zoomSourceID: String
    let isManga: Bool
    let from3DSpine: Bool

    static func == (lhs: BookOpeningRequest, rhs: BookOpeningRequest) -> Bool {
        lhs.id == rhs.id
    }
}

/// Describes an in-flight 3D physical book-closing transition from the reader back into the bookshelf.
struct BookClosingRequest: Identifiable, Equatable {
    let id = UUID()
    let book: Book
    let zoomSourceID: String
    let isManga: Bool
    let to3DSpine: Bool

    static func == (lhs: BookClosingRequest, rhs: BookClosingRequest) -> Bool {
        lhs.id == rhs.id
    }
}

/// Full-screen 3D hardcover book opening animation:
/// 1. Book lifts from the shelf, straightens, and centers.
/// 2. Front cover swings open along the left spine hinge (`0° → -168°`), revealing the reader's
///    actual paper color (`paperBackground`) underneath.
/// 3. The revealed paper page seamlessly expands to full screen and hands off to `ReaderView`.
struct BookOpenTransitionOverlay: View {
    let request: BookOpeningRequest
    let paperBackground: Color
    let paperInk: Color
    let palette: AppSkinPalette
    let onPresentReader: () -> Void
    let onComplete: () -> Void

    @State private var phase: Phase = .initial
    @State private var coverAngle: Double = 0
    @State private var overlayOpacity: Double = 1

    private enum Phase {
        case initial
        case centered
        case opening
    }

    private let baseBookWidth: CGFloat = 216
    private let baseBookHeight: CGFloat = 304

    var body: some View {
        GeometryReader { geo in
            let fullWidth = max(1, geo.size.width)
            let fullHeight = max(1, geo.size.height)
            let expandScale = max(fullWidth / baseBookWidth, fullHeight / baseBookHeight) * 1.06

            let bookScale: CGFloat = {
                switch phase {
                case .initial: return request.from3DSpine ? 0.62 : 0.56
                case .centered: return 1.0
                case .opening: return expandScale
                }
            }()

            let bookOffsetY: CGFloat = {
                switch phase {
                case .initial: return request.from3DSpine ? -38 : 24
                case .centered: return 0
                case .opening: return 0
                }
            }()

            let stageYaw: Double = {
                switch phase {
                case .initial: return request.from3DSpine ? -22 : -8
                case .centered, .opening: return 0
                }
            }()

            let scrimOpacity: Double = {
                switch phase {
                case .initial: return 0
                case .centered: return 0.42
                case .opening: return 0.92
                }
            }()

            ZStack {
                // Soft dimming backdrop transitioning into the reader paper tone
                (phase == .opening ? paperBackground : palette.canvasTop)
                    .opacity(scrimOpacity)
                    .ignoresSafeArea()

                // 3D Physical Hardcover Book
                ZStack {
                    // Inner Paper Page Block (revealed as cover swings open)
                    innerPaperPage(cornerRadius: phase == .opening ? 0 : 10)
                        .frame(width: baseBookWidth, height: baseBookHeight)

                    // Hinged Front Cover Leaf (swings around left spine edge)
                    AnimatableBookCoverLeaf(
                        book: request.book,
                        angle: coverAngle,
                        palette: palette
                    )
                    .frame(width: baseBookWidth, height: baseBookHeight)
                    .opacity(phase == .opening && coverAngle < -145 ? 0 : 1)
                }
                .rotation3DEffect(
                    .degrees(stageYaw),
                    axis: (x: 0, y: 1, z: 0),
                    perspective: 0.45
                )
                .scaleEffect(bookScale)
                .offset(y: bookOffsetY)
                .shadow(
                    color: palette.shelfShadow.opacity(phase == .opening ? 0.12 : 0.42),
                    radius: phase == .opening ? 8 : 22,
                    x: 0,
                    y: phase == .opening ? 4 : 16
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .opacity(overlayOpacity)
            .allowsHitTesting(true)
            .task(id: request.id) {
                await runChoreography()
            }
        }
        .ignoresSafeArea()
    }

    private func innerPaperPage(cornerRadius: CGFloat) -> some View {
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: phase == .opening ? 0 : 3,
            bottomLeadingRadius: phase == .opening ? 0 : 3,
            bottomTrailingRadius: cornerRadius,
            topTrailingRadius: cornerRadius
        )
        let gutterShadowOpacity: Double = {
            switch phase {
            case .initial: return 0.25
            case .centered: return 0.22
            case .opening: return 0.0
            }
        }()

        return ZStack(alignment: .topLeading) {
            shape.fill(paperBackground)

            // Subtle opening chapter header watermark on the inner page
            VStack(alignment: .leading, spacing: 10) {
                Text(request.book.title)
                    .font(.bookSerif(size: 13, weight: .semibold))
                    .foregroundStyle(paperInk.opacity(phase == .opening ? 0.0 : 0.45))
                    .lineLimit(2)

                VStack(alignment: .leading, spacing: 6) {
                    ForEach(0..<4, id: \.self) { idx in
                        Capsule()
                            .fill(paperInk.opacity(phase == .opening ? 0.0 : 0.12))
                            .frame(width: idx == 3 ? 96 : 156, height: 3.5)
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 36)

            // Left spine fold shadow that clears as cover swings past 90°
            HStack(spacing: 0) {
                LinearGradient(
                    colors: [Color.black.opacity(gutterShadowOpacity), .clear],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: 28)
                Spacer(minLength: 0)
            }
        }
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(palette.cardBorder.opacity(phase == .opening ? 0 : 0.45), lineWidth: 0.7)
        )
    }

    @MainActor
    private func runChoreography() async {
        defer { onComplete() }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: 0.7)

        // Beat 1: Lift book from shelf to center & straighten
        withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
            phase = .centered
        }

        try? await Task.sleep(for: .milliseconds(135))
        guard !Task.isCancelled else { return }

        // Beat 2: Swing front cover open in 3D along left spine + expand inner paper to fullscreen
        withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.34)) {
            phase = .opening
            coverAngle = -168
        }

        try? await Task.sleep(for: .milliseconds(305))
        guard !Task.isCancelled else { return }

        // Beat 3: Hand off seamlessly onto live ReaderView (same paper backdrop, zero slide-up jump)
        onPresentReader()

        try? await Task.sleep(for: .milliseconds(70))
        guard !Task.isCancelled else { return }

        withAnimation(.easeOut(duration: 0.12)) {
            overlayOpacity = 0
        }

        try? await Task.sleep(for: .milliseconds(125))
    }
}

/// Animatable front cover leaf that smoothly swaps from the outer artwork to a matte inner lining
/// once rotated past -90° so the inside of the cover never shows mirrored text.
private struct AnimatableBookCoverLeaf: View, @preconcurrency Animatable {
    let book: Book
    var angle: Double
    let palette: AppSkinPalette

    var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    var body: some View {
        let isBackSideVisible = angle < -90
        let coverShape = UnevenRoundedRectangle(
            topLeadingRadius: 3,
            bottomLeadingRadius: 3,
            bottomTrailingRadius: 10,
            topTrailingRadius: 10
        )

        ZStack {
            if isBackSideVisible {
                coverShape
                    .fill(palette.cardElevated)
                    .overlay(
                        coverShape.strokeBorder(palette.cardBorder.opacity(0.6), lineWidth: 0.8)
                    )
            } else {
                HardcoverBookView(book: book, showBellyBand: false, cornerRadius: 10)
                    .padding(.trailing, -4.5)
                    .clipShape(coverShape)
            }
        }
        .rotation3DEffect(
            .degrees(angle),
            axis: (x: 0, y: 1, z: 0),
            anchor: .leading,
            anchorZ: 0,
            perspective: 0.42
        )
    }
}

/// Full-screen 3D hardcover book closing animation (exact physical mirror of `BookOpenTransitionOverlay`):
/// 1. Starts as the full-screen open paper canvas so the live `ReaderView` hands off seamlessly without sliding down.
/// 2. Paper shrinks to hardcover size while the 3D front cover swings shut (`-168° → 0°`) with a crisp tactile snap.
/// 3. The closed hardcover tilts (`0° → -24°` / `-8°`) and slides smoothly back into the bookshelf slot.
struct BookCloseTransitionOverlay: View {
    let request: BookClosingRequest
    let paperBackground: Color
    let paperInk: Color
    let palette: AppSkinPalette
    let onDismissReader: () -> Void
    let onComplete: () -> Void

    @State private var phase: Phase = .openFullscreen
    @State private var coverAngle: Double = -168
    @State private var overlayOpacity: Double = 1

    private enum Phase {
        case openFullscreen
        case closedCentered
        case shelved
    }

    private let baseBookWidth: CGFloat = 216
    private let baseBookHeight: CGFloat = 304

    var body: some View {
        GeometryReader { geo in
            let fullWidth = max(1, geo.size.width)
            let fullHeight = max(1, geo.size.height)
            let expandScale = max(fullWidth / baseBookWidth, fullHeight / baseBookHeight) * 1.06

            let bookScale: CGFloat = {
                switch phase {
                case .openFullscreen: return expandScale
                case .closedCentered: return 1.0
                case .shelved: return request.to3DSpine ? 0.60 : 0.54
                }
            }()

            let bookOffsetY: CGFloat = {
                switch phase {
                case .openFullscreen, .closedCentered: return 0
                case .shelved: return request.to3DSpine ? -36 : 26
                }
            }()

            let stageYaw: Double = {
                switch phase {
                case .openFullscreen, .closedCentered: return 0
                case .shelved: return request.to3DSpine ? -24 : -8
                }
            }()

            let scrimOpacity: Double = {
                switch phase {
                case .openFullscreen: return 0.96
                case .closedCentered: return 0.36
                case .shelved: return 0
                }
            }()

            ZStack {
                (phase == .openFullscreen ? paperBackground : palette.canvasTop)
                    .opacity(scrimOpacity)
                    .ignoresSafeArea()

                ZStack {
                    innerPaperPage(cornerRadius: phase == .openFullscreen ? 0 : 10)
                        .frame(width: baseBookWidth, height: baseBookHeight)

                    AnimatableBookCoverLeaf(
                        book: request.book,
                        angle: coverAngle,
                        palette: palette
                    )
                    .frame(width: baseBookWidth, height: baseBookHeight)
                    .opacity(phase == .openFullscreen && coverAngle < -145 ? 0 : 1)
                }
                .rotation3DEffect(
                    .degrees(stageYaw),
                    axis: (x: 0, y: 1, z: 0),
                    perspective: 0.45
                )
                .scaleEffect(bookScale)
                .offset(y: bookOffsetY)
                .shadow(
                    color: palette.shelfShadow.opacity(phase == .openFullscreen ? 0.10 : (phase == .closedCentered ? 0.42 : 0.24)),
                    radius: phase == .openFullscreen ? 8 : (phase == .closedCentered ? 22 : 12),
                    x: 0,
                    y: phase == .openFullscreen ? 4 : (phase == .closedCentered ? 16 : 8)
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .opacity(overlayOpacity)
            .allowsHitTesting(true)
            .task(id: request.id) {
                await runChoreography()
            }
        }
        .ignoresSafeArea()
    }

    private func innerPaperPage(cornerRadius: CGFloat) -> some View {
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: phase == .openFullscreen ? 0 : 3,
            bottomLeadingRadius: phase == .openFullscreen ? 0 : 3,
            bottomTrailingRadius: cornerRadius,
            topTrailingRadius: cornerRadius
        )
        let gutterShadowOpacity: Double = phase == .openFullscreen ? 0.0 : 0.24

        return ZStack(alignment: .topLeading) {
            shape.fill(paperBackground)

            VStack(alignment: .leading, spacing: 10) {
                Text(request.book.title)
                    .font(.bookSerif(size: 13, weight: .semibold))
                    .foregroundStyle(paperInk.opacity(phase == .openFullscreen ? 0.0 : 0.45))
                    .lineLimit(2)

                VStack(alignment: .leading, spacing: 6) {
                    ForEach(0..<4, id: \.self) { idx in
                        Capsule()
                            .fill(paperInk.opacity(phase == .openFullscreen ? 0.0 : 0.12))
                            .frame(width: idx == 3 ? 96 : 156, height: 3.5)
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 36)

            HStack(spacing: 0) {
                LinearGradient(
                    colors: [Color.black.opacity(gutterShadowOpacity), .clear],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: 28)
                Spacer(minLength: 0)
            }
        }
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(palette.cardBorder.opacity(phase == .openFullscreen ? 0 : 0.45), lineWidth: 0.7)
        )
    }

    @MainActor
    private func runChoreography() async {
        defer { onComplete() }

        // Ensure fullscreen paper is painted underneath for 1 frame, then dismiss the live cover without slide-down.
        try? await Task.sleep(for: .milliseconds(28))
        guard !Task.isCancelled else {
            onDismissReader()
            return
        }
        onDismissReader()

        try? await Task.sleep(for: .milliseconds(20))
        guard !Task.isCancelled else { return }

        // Beat 1: Shrink page back to hardcover book and swing front cover shut (-168° → 0°)
        withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.34)) {
            phase = .closedCentered
            coverAngle = 0
        }

        try? await Task.sleep(for: .milliseconds(270))
        guard !Task.isCancelled else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.65)

        try? await Task.sleep(for: .milliseconds(90))
        guard !Task.isCancelled else { return }

        // Beat 2: Tilt closed book and push smoothly back into the bookshelf slot
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            phase = .shelved
        }

        try? await Task.sleep(for: .milliseconds(160))
        guard !Task.isCancelled else { return }
        UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.5)

        withAnimation(.easeOut(duration: 0.13)) {
            overlayOpacity = 0
        }

        try? await Task.sleep(for: .milliseconds(135))
    }
}
