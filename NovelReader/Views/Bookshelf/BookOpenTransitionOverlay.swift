import Observation
import SwiftUI
import UIKit

/// Physical shelving trajectory matched to each bookshelf layout's geometry.
enum BookShelfLandingStyle: Equatable, Sendable {
    /// 立体书脊: glide poised in front of slot (+14, -14), morph into `Archive3DBookBox`, push smoothly inward.
    case spine3D
    /// 万花筒: glide poised in front of focused ring slot (0, -14), morph into `Orbit3DArchivalBook`, settle into ring.
    case kaleidoscope
    /// 黑胶唱片箱 / 索引卡盒: hover above slot (0, -28) tilted back slightly, then slide smoothly down into slot.
    case dropIntoSlot
    /// 实木书架立放书脊: turn upright toward narrow spine angle (-34°) and slide back into standing row.
    case standingSpine
    /// 弧形书廊 / 折页屏风 / 旋转书塔 / 书海星轨 / 封面网格 / 实木网格 / 时间轴 / 列表 / 顶部阅读卡:
    /// poise gently in front of exact cover frame (1.07×, -10pt Y), then push smoothly flat onto exact cover rect.
    case pushForward
}

/// Measured global screen placement for a book card or 3D slipcase on the bookshelf.
struct BookSlotAnchor: Equatable {
    let sourceID: String
    let bookID: UUID
    let frame: CGRect
    let displayNumber: Int?
    let landingStyle: BookShelfLandingStyle

    var is3DSpine: Bool { landingStyle == .spine3D }
}

/// Describes an in-flight 3D physical book-opening transition from the bookshelf into the reader.
struct BookOpeningRequest: Identifiable, Equatable {
    let id = UUID()
    let book: Book
    let zoomSourceID: String
    let isManga: Bool
    let from3DSpine: Bool
    let anchor: BookSlotAnchor?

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
    let landingStyle: BookShelfLandingStyle
    let anchor: BookSlotAnchor?
    let readerSnapshot: UIImage?

    static func == (lhs: BookClosingRequest, rhs: BookClosingRequest) -> Bool {
        lhs.id == rhs.id
    }
}

/// Shared coordinator that hosts full-screen 3D book open/close transitions above the floating tab dock
/// and caches each shelf book's resting global frame without triggering SwiftUI invalidations on scroll.
@Observable
@MainActor
final class BookTransitionOverlayStore {
    static let shared = BookTransitionOverlayStore()

    var openingRequest: BookOpeningRequest?
    var closingRequest: BookClosingRequest?

    /// Book currently hidden on the shelf while lifting open.
    var hiddenOpeningBookID: UUID?
    var hiddenOpeningSourceID: String?
    /// Book currently hidden on the shelf while closing back into its slot (reveals instantaneously on landing).
    var hiddenClosingBookID: UUID?
    /// Exact `sourceID` hidden on the shelf during closing (so Grid/Plank/Hero/Showcase hide only the matching slot).
    var hiddenClosingSourceID: String?

    @ObservationIgnored private var slotAnchorsBySource: [String: BookSlotAnchor] = [:]
    @ObservationIgnored private var slotAnchorsByBookID: [UUID: BookSlotAnchor] = [:]
    @ObservationIgnored private var onPresentReaderAction: (() -> Void)?
    @ObservationIgnored private var onDismissReaderAction: (() -> Void)?

    var isTransitionActive: Bool {
        openingRequest != nil || closingRequest != nil
    }

    func registerSlotAnchor(
        sourceID: String,
        bookID: UUID,
        frame: CGRect,
        displayNumber: Int? = nil,
        landingStyle: BookShelfLandingStyle = .pushForward
    ) {
        guard frame.width > 12, frame.height > 12, frame.minX.isFinite, frame.minY.isFinite else { return }
        let anchor = BookSlotAnchor(
            sourceID: sourceID,
            bookID: bookID,
            frame: frame,
            displayNumber: displayNumber,
            landingStyle: landingStyle
        )
        slotAnchorsBySource[sourceID] = anchor
        slotAnchorsByBookID[bookID] = anchor
    }

    func resolvedAnchor(for sourceID: String, bookID: UUID) -> BookSlotAnchor? {
        if !sourceID.isEmpty, let exact = slotAnchorsBySource[sourceID] {
            return exact
        }
        return slotAnchorsByBookID[bookID]
    }

    static func inferredLandingStyle(for sourceID: String, anchor: BookSlotAnchor?) -> BookShelfLandingStyle {
        if let anchor {
            return anchor.landingStyle
        }
        if sourceID.hasPrefix("spine-") { return .spine3D }
        if sourceID.hasPrefix("kaleidoscope-") { return .kaleidoscope }
        if sourceID.hasPrefix("crate-") || sourceID.hasPrefix("card-") { return .dropIntoSlot }
        if sourceID.hasPrefix("plank-spine-") { return .standingSpine }
        return .pushForward
    }

    func startOpening(
        book: Book,
        zoomSourceID: String,
        isManga: Bool,
        from3DSpine: Bool,
        onPresentReader: @escaping () -> Void
    ) {
        guard !isTransitionActive else { return }
        let anchor = resolvedAnchor(for: zoomSourceID, bookID: book.id)
        onPresentReaderAction = onPresentReader
        hiddenOpeningBookID = book.id
        hiddenOpeningSourceID = anchor?.sourceID ?? zoomSourceID
        openingRequest = BookOpeningRequest(
            book: book,
            zoomSourceID: zoomSourceID,
            isManga: isManga,
            from3DSpine: from3DSpine || (anchor?.is3DSpine == true),
            anchor: anchor
        )
    }

    func startClosing(
        book: Book,
        zoomSourceID: String,
        isManga: Bool,
        to3DSpine: Bool,
        onDismissReader: @escaping () -> Void
    ) {
        guard closingRequest == nil else { return }
        let snapshot = Self.captureKeyWindowSnapshot()
        let anchor = resolvedAnchor(for: zoomSourceID, bookID: book.id)
        let style = to3DSpine ? .spine3D : Self.inferredLandingStyle(for: zoomSourceID, anchor: anchor)
        onDismissReaderAction = onDismissReader
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            hiddenOpeningBookID = nil
            hiddenOpeningSourceID = nil
            hiddenClosingBookID = book.id
            hiddenClosingSourceID = anchor?.sourceID ?? zoomSourceID
            closingRequest = BookClosingRequest(
                book: book,
                zoomSourceID: zoomSourceID,
                isManga: isManga,
                landingStyle: style,
                anchor: anchor,
                readerSnapshot: snapshot
            )
        }
    }

    func triggerPresentReader(for requestID: UUID) {
        guard openingRequest?.id == requestID else { return }
        let action = onPresentReaderAction
        onPresentReaderAction = nil
        action?()
    }

    func completeOpening(for requestID: UUID) {
        guard openingRequest?.id == requestID else { return }
        openingRequest = nil
        hiddenOpeningBookID = nil
        hiddenOpeningSourceID = nil
        onPresentReaderAction = nil
    }

    func triggerDismissReader(for requestID: UUID) {
        guard closingRequest?.id == requestID else { return }
        let action = onDismissReaderAction
        onDismissReaderAction = nil
        action?()
    }

    func revealShelfBook(for requestID: UUID) {
        guard closingRequest?.id == requestID else { return }
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            hiddenClosingBookID = nil
            hiddenClosingSourceID = nil
        }
    }

    func completeClosing(for requestID: UUID) {
        guard closingRequest?.id == requestID else { return }
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            hiddenClosingBookID = nil
            hiddenClosingSourceID = nil
            closingRequest = nil
        }
        onDismissReaderAction = nil
    }

    /// Captures the live active UIWindow (including the fullScreenCover ReaderView) before dismissal
    /// so the closing transition starts from the exact pixels the user is reading.
    static func captureKeyWindowSnapshot() -> UIImage? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        guard let window = activeScene?.windows.first(where: \.isKeyWindow) ?? activeScene?.windows.first,
              window.bounds.width > 0, window.bounds.height > 0 else {
            return nil
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(window.screen.scale, 2.0)
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(bounds: window.bounds, format: format)
        return renderer.image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
        }
    }
}

/// Top-level host mounted inside `MainTabView.mainLayeredStage` so open/close transitions render
/// cleanly ABOVE the floating bottom dock & mini-player without invalidating `MainTabView.body`.
struct BookTransitionOverlayHostView: View {
    let palette: AppSkinPalette
    let paperBackground: Color
    let paperInk: Color

    @State private var store = BookTransitionOverlayStore.shared

    var body: some View {
        ZStack {
            if let request = store.openingRequest {
                BookOpenTransitionOverlay(
                    request: request,
                    paperBackground: paperBackground,
                    paperInk: paperInk,
                    palette: palette,
                    onPresentReader: {
                        store.triggerPresentReader(for: request.id)
                    },
                    onComplete: {
                        store.completeOpening(for: request.id)
                    }
                )
            }
            if let closeRequest = store.closingRequest {
                BookCloseTransitionOverlay(
                    request: closeRequest,
                    paperBackground: paperBackground,
                    paperInk: paperInk,
                    palette: palette,
                    onDismissReader: {
                        store.triggerDismissReader(for: closeRequest.id)
                    },
                    onRevealShelfBook: {
                        store.revealShelfBook(for: closeRequest.id)
                    },
                    onComplete: {
                        store.completeClosing(for: closeRequest.id)
                    }
                )
            }
        }
        .allowsHitTesting(store.isTransitionActive)
    }
}

/// Records a shelf book's resting global frame (zero redraws on scroll) and hides that specific slot
/// while the open/close overlay is flying out of or back into it.
private struct BookTransitionAnchorModifier: ViewModifier {
    let sourceID: String
    let bookID: UUID
    let displayNumber: Int?
    let landingStyle: BookShelfLandingStyle
    let isActive: Bool
    let hideDuringTransition: Bool

    @State private var store = BookTransitionOverlayStore.shared

    private var isHiddenForOpen: Bool {
        guard isActive, hideDuringTransition, store.hiddenOpeningBookID == bookID else { return false }
        if let hiddenSource = store.hiddenOpeningSourceID, !hiddenSource.isEmpty {
            return hiddenSource == sourceID
        }
        return true
    }

    private var isHiddenForClose: Bool {
        guard isActive, hideDuringTransition, store.hiddenClosingBookID == bookID else { return false }
        if let hiddenSource = store.hiddenClosingSourceID, !hiddenSource.isEmpty {
            return hiddenSource == sourceID
        }
        return true
    }

    func body(content: Content) -> some View {
        let isHidden = isHiddenForOpen || isHiddenForClose
        content
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { rect in
                guard isActive, !isHidden else { return }
                store.registerSlotAnchor(
                    sourceID: sourceID,
                    bookID: bookID,
                    frame: rect,
                    displayNumber: displayNumber,
                    landingStyle: landingStyle
                )
            }
            .opacity(isHidden ? 0.0 : 1.0)
    }
}

extension View {
    func bookTransitionAnchor(
        sourceID: String,
        bookID: UUID,
        displayNumber: Int? = nil,
        landingStyle: BookShelfLandingStyle = .pushForward,
        isActive: Bool = true,
        hideDuringTransition: Bool = true
    ) -> some View {
        modifier(BookTransitionAnchorModifier(
            sourceID: sourceID,
            bookID: bookID,
            displayNumber: displayNumber,
            landingStyle: landingStyle,
            isActive: isActive,
            hideDuringTransition: hideDuringTransition
        ))
    }
}

// MARK: - 3D Book Opening Transition

/// Full-screen 3D hardcover book opening animation:
/// 1. Book lifts from its exact shelf slot, straightens, and centers.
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
            let overlayOrigin = geo.frame(in: .global).origin
            let screenCenter = CGPoint(x: fullWidth / 2, y: fullHeight / 2)
            let expandScale = max(fullWidth / baseBookWidth, fullHeight / baseBookHeight) * 1.06

            let usableStartFrame: CGRect? = {
                guard let frame = request.anchor?.frame else { return nil }
                let localFrame = frame.offsetBy(dx: -overlayOrigin.x, dy: -overlayOrigin.y)
                let bounds = CGRect(x: -80, y: -80, width: fullWidth + 160, height: fullHeight + 160)
                return localFrame.intersects(bounds) ? localFrame : nil
            }()

            let initialCenter: CGPoint = {
                if let start = usableStartFrame {
                    return CGPoint(x: start.midX, y: start.midY)
                }
                return CGPoint(x: screenCenter.x, y: screenCenter.y + (request.from3DSpine ? -38 : 24))
            }()

            let initialScale: CGFloat = {
                if let start = usableStartFrame {
                    return max(0.24, min(0.92, start.height / baseBookHeight))
                }
                return request.from3DSpine ? 0.62 : 0.56
            }()

            let bookCenter: CGPoint = {
                switch phase {
                case .initial: return initialCenter
                case .centered, .opening: return screenCenter
                }
            }()

            let bookScale: CGFloat = {
                switch phase {
                case .initial: return initialScale
                case .centered: return 1.0
                case .opening: return expandScale
                }
            }()

            let stageYaw: Double = {
                switch phase {
                case .initial:
                    switch request.anchor?.landingStyle {
                    case .spine3D: return -22
                    case .standingSpine: return -34
                    case .kaleidoscope: return -12
                    case .dropIntoSlot: return -6
                    default: return request.from3DSpine ? -22 : -8
                    }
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
                (phase == .opening ? paperBackground : palette.canvasTop)
                    .opacity(scrimOpacity)
                    .ignoresSafeArea()

                ZStack {
                    innerPaperPage(cornerRadius: phase == .opening ? 0 : 10)
                        .frame(width: baseBookWidth, height: baseBookHeight)

                    AnimatableBookCoverLeaf(
                        book: request.book,
                        angle: coverAngle,
                        palette: palette
                    )
                    .frame(width: baseBookWidth, height: baseBookHeight)
                }
                .rotation3DEffect(
                    .degrees(stageYaw),
                    axis: (x: 0, y: 1, z: 0),
                    perspective: 0.45
                )
                .scaleEffect(bookScale)
                .position(bookCenter)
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
        // Smoothly fades cover leaf in/out near the fully-open extreme (-154° → -136°) frame-by-frame.
        let edgeVisibility = min(1.0, max(0.0, (angle + 154.0) / 18.0))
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
        .opacity(edgeVisibility)
        .rotation3DEffect(
            .degrees(angle),
            axis: (x: 0, y: 1, z: 0),
            anchor: .leading,
            anchorZ: 0,
            perspective: 0.42
        )
    }
}

// MARK: - Continuous 3-Stage 3D Book Closing Transition

/// Continuous physical book-closing transition from live reading back into the exact bookshelf slot:
/// 1. Starts 1:1 with a live snapshot of `ReaderView` above the floating tab dock (zero cut when cover dismisses).
/// 2. Live reading page visibly pulls back from fullscreen into an open physical book (`fullWidth×fullHeight → 216×304`),
///    while the hinged 3D front cover swings smoothly shut (`-154° → 0°`) into a solid hardcover book.
/// 3. The closed book unhurriedly glides poised in front of its measured bookshelf slot (morphing into `Archive3DBookBox`
///    for 3D Spine or `Orbit3DArchivalBook` for Kaleidoscope, dropping down into crate/card slots, or sliding into
///    wooden-plank spines) and slowly pushes into place, revealing the real shelf book underneath before unmounting (zero gap).
struct BookCloseTransitionOverlay: View {
    let request: BookClosingRequest
    let paperBackground: Color
    let paperInk: Color
    let palette: AppSkinPalette
    let onDismissReader: () -> Void
    let onRevealShelfBook: () -> Void
    let onComplete: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    @State private var phase: Phase = .fullscreenReading
    @State private var coverAngle: Double = -154
    @State private var morphToShelfForm = false
    @State private var fallbackFadeOut = false

    private enum Phase {
        case fullscreenReading
        case pullingBack
        case poisedForShelf
        case shelved
    }

    private let baseBookWidth: CGFloat = 216
    private let baseBookHeight: CGFloat = 304

    var body: some View {
        GeometryReader { geo in
            let fullWidth = max(1, geo.size.width)
            let fullHeight = max(1, geo.size.height)
            let overlayOrigin = geo.frame(in: .global).origin
            let screenCenter = CGPoint(x: fullWidth / 2, y: fullHeight / 2)

            let targetLocalFrame: CGRect? = {
                guard let frame = request.anchor?.frame else { return nil }
                let local = frame.offsetBy(dx: -overlayOrigin.x, dy: -overlayOrigin.y)
                let visibleBounds = CGRect(x: -60, y: -60, width: fullWidth + 120, height: fullHeight + 120)
                return local.intersects(visibleBounds) ? local : nil
            }()

            let style = request.landingStyle
            let use3DSpineMorph = (style == .spine3D) && targetLocalFrame != nil
            let useKaleidoscopeMorph = (style == .kaleidoscope) && targetLocalFrame != nil
            let usesCustomShelfMorph = use3DSpineMorph || useKaleidoscopeMorph

            let resolvedTargetCenter: CGPoint = {
                if let target = targetLocalFrame {
                    return CGPoint(x: target.midX, y: target.midY)
                }
                return CGPoint(x: screenCenter.x, y: screenCenter.y + (style == .spine3D ? -36 : 24))
            }()

            let targetSpineScale: CGFloat = {
                if let target = targetLocalFrame {
                    return max(0.55, target.height / Archive3DBookBox.intrinsicHeight)
                }
                return 1.035
            }()

            let targetKaleidoscopeScale: CGFloat = {
                if let target = targetLocalFrame {
                    return max(0.55, target.height / Orbit3DArchivalBook.intrinsicBookHeight)
                }
                return 1.0
            }()

            let poisedOffset: CGSize = {
                switch style {
                case .spine3D: return CGSize(width: 14, height: -14)
                case .kaleidoscope: return CGSize(width: 0, height: -16)
                case .dropIntoSlot: return CGSize(width: 0, height: -30)
                case .standingSpine: return CGSize(width: 0, height: -22)
                case .pushForward: return CGSize(width: 0, height: -12)
                }
            }()

            let poisedCenter = CGPoint(
                x: resolvedTargetCenter.x + poisedOffset.width,
                y: resolvedTargetCenter.y + poisedOffset.height
            )

            let bookCenter: CGPoint = {
                switch phase {
                case .fullscreenReading, .pullingBack:
                    return screenCenter
                case .poisedForShelf:
                    return poisedCenter
                case .shelved:
                    return resolvedTargetCenter
                }
            }()

            let targetFlatWidth = targetLocalFrame?.width ?? (baseBookWidth * 0.58)
            let targetFlatHeight = targetLocalFrame?.height ?? (baseBookHeight * 0.58)
            let poisedSizeMultiplier: CGFloat = (style == .standingSpine) ? 1.12 : 1.08

            let flatWidth: CGFloat = {
                switch phase {
                case .fullscreenReading:
                    return fullWidth
                case .pullingBack:
                    return baseBookWidth
                case .poisedForShelf:
                    if style == .standingSpine {
                        return max(targetFlatWidth * 1.35, 58)
                    }
                    return targetFlatWidth * poisedSizeMultiplier
                case .shelved:
                    return targetFlatWidth
                }
            }()

            let flatHeight: CGFloat = {
                switch phase {
                case .fullscreenReading:
                    return fullHeight
                case .pullingBack:
                    return baseBookHeight
                case .poisedForShelf:
                    return targetFlatHeight * poisedSizeMultiplier
                case .shelved:
                    return targetFlatHeight
                }
            }()

            let flatYaw: Double = {
                switch phase {
                case .fullscreenReading, .pullingBack:
                    return 0
                case .poisedForShelf:
                    switch style {
                    case .spine3D: return -16
                    case .kaleidoscope: return -10
                    case .standingSpine: return -24
                    case .dropIntoSlot, .pushForward: return 0
                    }
                case .shelved:
                    switch style {
                    case .spine3D: return -20
                    case .kaleidoscope: return 0
                    case .standingSpine: return -34
                    case .dropIntoSlot, .pushForward: return 0
                    }
                }
            }()

            let flatPitchX: Double = {
                guard style == .dropIntoSlot else { return 0 }
                switch phase {
                case .poisedForShelf: return -8
                default: return 0
                }
            }()

            let spineBoxScale: CGFloat = {
                switch phase {
                case .fullscreenReading, .pullingBack:
                    return targetSpineScale * 1.24
                case .poisedForShelf:
                    return targetSpineScale * 1.09
                case .shelved:
                    return targetSpineScale
                }
            }()

            let kaleidoscopeScale: CGFloat = {
                switch phase {
                case .fullscreenReading, .pullingBack:
                    return targetKaleidoscopeScale * 1.22
                case .poisedForShelf:
                    return targetKaleidoscopeScale * 1.08
                case .shelved:
                    return targetKaleidoscopeScale
                }
            }()

            let scrimOpacity: Double = {
                switch phase {
                case .fullscreenReading: return 1.0
                case .pullingBack: return 0.34
                case .poisedForShelf: return 0.08
                case .shelved: return 0.0
                }
            }()

            let cornerRadius: CGFloat = phase == .fullscreenReading ? 0 : (phase == .shelved && targetFlatWidth < 80 ? 6 : 10)

            ZStack {
                (phase == .fullscreenReading ? paperBackground : palette.canvasTop)
                    .opacity(scrimOpacity)
                    .ignoresSafeArea()

                ZStack {
                    ZStack {
                        innerReadingPage(cornerRadius: cornerRadius)
                            .frame(width: flatWidth, height: flatHeight)

                        AnimatableBookCoverLeaf(
                            book: request.book,
                            angle: coverAngle,
                            palette: palette
                        )
                        .frame(width: flatWidth, height: flatHeight)
                    }
                    .rotation3DEffect(
                        .degrees(flatYaw),
                        axis: (x: 0, y: 1, z: 0),
                        perspective: 0.45
                    )
                    .rotation3DEffect(
                        .degrees(flatPitchX),
                        axis: (x: 1, y: 0, z: 0),
                        perspective: 0.5
                    )
                    .shadow(
                        color: palette.shelfShadow.opacity(phase == .fullscreenReading ? 0.0 : (phase == .pullingBack ? 0.40 : 0.22)),
                        radius: phase == .pullingBack ? 24 : 12,
                        x: 0,
                        y: phase == .pullingBack ? 16 : 8
                    )
                    .opacity(usesCustomShelfMorph && morphToShelfForm ? 0 : 1)

                    if use3DSpineMorph {
                        Archive3DBookBox(
                            book: request.book,
                            displayNumber: request.anchor?.displayNumber ?? 1,
                            isLifted: true,
                            palette: palette,
                            isDark: colorScheme == .dark
                        )
                        .scaleEffect(spineBoxScale)
                        .opacity(morphToShelfForm ? 1 : 0)
                    } else if useKaleidoscopeMorph {
                        Orbit3DArchivalBook(
                            book: request.book,
                            displayNumber: request.anchor?.displayNumber ?? 1,
                            boxTheta: 0,
                            isFocused: true,
                            depthNormalized: 1.0,
                            palette: palette,
                            isDark: colorScheme == .dark
                        )
                        .scaleEffect(kaleidoscopeScale)
                        .opacity(morphToShelfForm ? 1 : 0)
                    }
                }
                .position(bookCenter)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .opacity(fallbackFadeOut ? 0 : 1)
            .allowsHitTesting(true)
            .task(id: request.id) {
                await runChoreography(
                    hasMeasuredTarget: targetLocalFrame != nil,
                    usesCustomShelfMorph: usesCustomShelfMorph
                )
            }
        }
        .ignoresSafeArea()
    }

    private func innerReadingPage(cornerRadius: CGFloat) -> some View {
        let isFullscreen = phase == .fullscreenReading
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: isFullscreen ? 0 : 3,
            bottomLeadingRadius: isFullscreen ? 0 : 3,
            bottomTrailingRadius: cornerRadius,
            topTrailingRadius: cornerRadius
        )
        let gutterShadowOpacity: Double = isFullscreen ? 0.0 : 0.22

        return ZStack(alignment: .topLeading) {
            shape.fill(paperBackground)

            if let snapshot = request.readerSnapshot {
                Image(uiImage: snapshot)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Text(request.book.title)
                        .font(.bookSerif(size: 13, weight: .semibold))
                        .foregroundStyle(paperInk.opacity(isFullscreen ? 0.0 : 0.45))
                        .lineLimit(2)

                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(0..<4, id: \.self) { idx in
                            Capsule()
                                .fill(paperInk.opacity(isFullscreen ? 0.0 : 0.12))
                                .frame(width: idx == 3 ? 96 : 156, height: 3.5)
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 36)
            }

            HStack(spacing: 0) {
                LinearGradient(
                    colors: [Color.black.opacity(gutterShadowOpacity), .clear],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: 26)
                Spacer(minLength: 0)
            }
        }
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(palette.cardBorder.opacity(isFullscreen ? 0 : 0.45), lineWidth: 0.7)
        )
    }

    @MainActor
    private func runChoreography(hasMeasuredTarget: Bool, usesCustomShelfMorph: Bool) async {
        defer { onComplete() }

        // 1. Paint full-screen snapshot for 1 frame above the tab dock, then instantaneously dismiss ReaderView.
        try? await Task.sleep(for: .milliseconds(22))
        guard !Task.isCancelled else {
            onDismissReader()
            return
        }
        onDismissReader()

        try? await Task.sleep(for: .milliseconds(16))
        guard !Task.isCancelled else { return }

        // 2A. Pull reading page smoothly back from fullscreen into an open physical book.
        withAnimation(.timingCurve(0.28, 0.06, 0.22, 1.0, duration: 0.36)) {
            phase = .pullingBack
        }

        // Wait until the page has visibly detached from screen edges before swinging the cover across.
        try? await Task.sleep(for: .milliseconds(115))
        guard !Task.isCancelled else { return }

        // 2B. Visibly swing front cover shut along the left spine (-154° → 0°) into a closed book.
        withAnimation(.timingCurve(0.36, 0.04, 0.24, 1.0, duration: 0.38)) {
            coverAngle = 0
        }

        try? await Task.sleep(for: .milliseconds(355))
        guard !Task.isCancelled else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.65)

        // Tiny natural poise so the eye clearly registers the closed book before shelving.
        try? await Task.sleep(for: .milliseconds(45))
        guard !Task.isCancelled else { return }

        // 3A. Glide closed book to poised position in front of / above its shelf slot (morphing if 3D archival box).
        withAnimation(.timingCurve(0.30, 0.06, 0.24, 1.0, duration: 0.28)) {
            phase = .poisedForShelf
            if usesCustomShelfMorph {
                morphToShelfForm = true
            }
        }

        try? await Task.sleep(for: .milliseconds(225))
        guard !Task.isCancelled else { return }

        // 3B. Slowly push / drop the book into its exact shelf slot.
        withAnimation(.timingCurve(0.22, 0.08, 0.20, 1.0, duration: 0.26)) {
            phase = .shelved
        }

        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.55)

        // 4. Pixel-locked zero-gap handoff: reveal real shelf book FIRST, then unmount overlay.
        onRevealShelfBook()
        if hasMeasuredTarget {
            try? await Task.sleep(for: .milliseconds(34))
        } else {
            withAnimation(.easeOut(duration: 0.14)) {
                fallbackFadeOut = true
            }
            try? await Task.sleep(for: .milliseconds(145))
        }
    }
}
