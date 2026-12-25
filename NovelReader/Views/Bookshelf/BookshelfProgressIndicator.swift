import SwiftUI

/// Snapshot of a book's graphical reading progress for 120Hz shelf rendering.
struct BookshelfReadingProgressInfo: Equatable, Sendable {
    let progress: Double
    let hasChapters: Bool

    init(progress: Double, hasChapters: Bool = true) {
        self.progress = min(max(progress.isFinite ? progress : 0, 0), 1)
        self.hasChapters = hasChapters
    }

    init(book: Book) {
        self.init(progress: book.shelfReadingProgress, hasChapters: book.totalChapters > 0)
    }

    var isUnread: Bool {
        progress <= 0.0001
    }

    var isFinished: Bool {
        progress >= 0.999
    }

    var percentInt: Int {
        if isUnread { return 0 }
        if isFinished { return 100 }
        return max(1, min(99, Int((progress * 100).rounded())))
    }

    var shortLabel: String {
        if isUnread { return "未读" }
        if isFinished { return "已读完" }
        return "\(percentInt)%"
    }
}

// MARK: - Cover Overlay Progress Patterns (Plans A / C / D)

struct BookshelfCoverProgressOverlay: View {
    let info: BookshelfReadingProgressInfo
    let style: BookshelfProgressStyle
    let palette: AppSkinPalette

    var body: some View {
        switch style {
        case .glassRing:
            glassRingOverlay
        case .bottomBarPie:
            bottomBarOverlay
        case .moonPhase:
            moonPhaseOverlay
        case .pageEdgeGauge, .fiveNodeBamboo, .none:
            EmptyView()
        }
    }

    // Plan A: Frosted Liquid Glass circular ring orb at bottom-right of cover
    private var glassRingOverlay: some View {
        VStack {
            Spacer(minLength: 0)
            HStack {
                Spacer(minLength: 0)
                if info.isUnread {
                    Text("新")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(palette.inkSecondary)
                        .frame(width: 22, height: 22)
                        .background(palette.cardSurface.opacity(0.86), in: Circle())
                        .overlay(Circle().strokeBorder(palette.cardBorder, lineWidth: 0.6))
                        .shadow(color: palette.shelfShadow.opacity(0.35), radius: 3, y: 1.5)
                        .padding(6)
                } else {
                    ZStack {
                        Circle()
                            .fill(palette.cardSurface.opacity(0.88))
                        Circle()
                            .stroke(palette.inkMuted.opacity(0.22), lineWidth: 2.3)
                            .padding(2.5)
                        Circle()
                            .trim(from: 0, to: info.progress)
                            .stroke(
                                palette.accent,
                                style: StrokeStyle(lineWidth: 2.3, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))
                            .padding(2.5)

                        if info.isFinished {
                            Image(systemName: "checkmark")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(palette.accent)
                        } else {
                            Text("\(info.percentInt)%")
                                .font(.system(size: 7.5, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(palette.inkPrimary)
                                .minimumScaleFactor(0.75)
                                .lineLimit(1)
                        }
                    }
                    .frame(width: 29, height: 29)
                    .overlay(Circle().strokeBorder(palette.cardBorder.opacity(0.85), lineWidth: 0.5))
                    .shadow(color: palette.shelfShadow.opacity(0.42), radius: 4, y: 2)
                    .padding(6)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("阅读进度 \(info.shortLabel)")
    }

    // Plan C (Cover portion): Recessed slim frosted progress bar hugging bottom edge of cover
    private var bottomBarOverlay: some View {
        VStack {
            Spacer(minLength: 0)
            Canvas { ctx, size in
                let fullRect = CGRect(origin: .zero, size: size)
                let radius = size.height * 0.5
                let trackPath = Path(roundedRect: fullRect, cornerRadius: radius)
                ctx.fill(trackPath, with: .color(palette.cardSurface.opacity(0.68)))
                if !info.isUnread {
                    let fillW = min(size.width, max(4, size.width * info.progress))
                    let fillRect = CGRect(x: 0, y: 0, width: fillW, height: size.height)
                    ctx.fill(Path(roundedRect: fillRect, cornerRadius: radius), with: .color(palette.accent))
                }
                ctx.stroke(trackPath, with: .color(palette.cardBorder.opacity(0.45)), lineWidth: 0.4)
            }
            .frame(height: 4)
            .padding(.horizontal, 7)
            .padding(.bottom, 6)
        }
        .allowsHitTesting(false)
    }

    // Plan D: Frosted Liquid Glass lunar-phase medallion at bottom-right of cover
    private var moonPhaseOverlay: some View {
        VStack {
            Spacer(minLength: 0)
            HStack {
                Spacer(minLength: 0)
                HStack(spacing: 3.5) {
                    BookshelfMoonPhaseGlyph(
                        progress: info.progress,
                        accent: palette.accent,
                        muted: palette.inkMuted,
                        surface: palette.cardSurface
                    )
                    .frame(width: 12, height: 12)

                    Text(info.isFinished ? "完" : (info.isUnread ? "未读" : "\(info.percentInt)%"))
                        .font(.system(size: 8.5, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(info.isFinished ? palette.accent : (info.isUnread ? palette.inkMuted : palette.inkPrimary))
                        .lineLimit(1)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(palette.cardSurface.opacity(0.88), in: Capsule())
                .overlay(Capsule().strokeBorder(palette.cardBorder.opacity(0.85), lineWidth: 0.5))
                .shadow(color: palette.shelfShadow.opacity(0.38), radius: 3, y: 1.5)
                .padding(5)
            }
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("阅读进度 \(info.shortLabel)")
    }
}

// MARK: - Plan E: 3D Book Paper-Edge Vertical Progress Gauge & Side Tab

struct BookshelfPageEdgeGaugeOverlay: View {
    let info: BookshelfReadingProgressInfo
    let palette: AppSkinPalette
    let cornerRadius: CGFloat

    var body: some View {
        Canvas { ctx, size in
            guard !info.isUnread, size.height > 0 else { return }
            let fillHeight = min(size.height, max(6, size.height * info.progress))
            let gaugeRect = CGRect(x: size.width - 3.5, y: 0, width: 3.5, height: fillHeight)
            let gaugePath = Path(roundedRect: gaugeRect, cornerRadius: max(1.5, cornerRadius * 0.25))
            ctx.fill(gaugePath, with: .color(palette.accent.opacity(info.isFinished ? 0.92 : 0.78)))

            if !info.isFinished {
                let tabY = min(max(fillHeight - 4, 3), max(3, size.height - 10))
                let tabRect = CGRect(x: size.width - 3.5, y: tabY, width: 6, height: 7)
                ctx.fill(Path(roundedRect: tabRect, cornerRadius: 3), with: .color(palette.accent))
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Below-Title Caption Progress Row (Plans C / E / H)

struct BookshelfCaptionProgressRow: View {
    let info: BookshelfReadingProgressInfo
    let style: BookshelfProgressStyle
    let palette: AppSkinPalette

    var body: some View {
        switch style {
        case .bottomBarPie:
            HStack(spacing: 4) {
                BookshelfPieSectorGlyph(
                    progress: info.progress,
                    isFinished: info.isFinished,
                    accent: palette.accent,
                    muted: palette.inkMuted
                )
                .frame(width: 11, height: 11)

                Text(info.shortLabel)
                    .font(.system(size: 10, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(info.isFinished ? palette.accent : palette.inkMuted)
                    .lineLimit(1)
            }

        case .fiveNodeBamboo:
            HStack(spacing: 5) {
                BookshelfFiveNodeBambooBar(
                    progress: info.progress,
                    accent: palette.accent,
                    track: palette.inkMuted.opacity(0.22)
                )
                .frame(height: 4.5)

                Text(info.isFinished ? "完" : (info.isUnread ? "未读" : "\(info.percentInt)%"))
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(info.isFinished ? palette.accent : palette.inkMuted)
                    .lineLimit(1)
                    .fixedSize()
            }

        case .pageEdgeGauge:
            HStack(spacing: 3.5) {
                Image(systemName: info.isFinished ? "bookmark.fill" : (info.isUnread ? "bookmark" : "bookmark.fill"))
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(info.isUnread ? palette.inkMuted.opacity(0.65) : palette.accent)
                Text(info.shortLabel)
                    .font(.system(size: 10, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(info.isFinished ? palette.accent : palette.inkMuted)
                    .lineLimit(1)
            }

        case .glassRing, .moonPhase, .none:
            EmptyView()
        }
    }
}

// MARK: - Compact List Row Graphical Indicator (All 5 Styles)

struct BookshelfListProgressGlyph: View {
    let info: BookshelfReadingProgressInfo
    let style: BookshelfProgressStyle
    let palette: AppSkinPalette

    var body: some View {
        switch style {
        case .glassRing:
            ZStack {
                Circle()
                    .stroke(palette.inkMuted.opacity(0.24), lineWidth: 2)
                if !info.isUnread {
                    Circle()
                        .trim(from: 0, to: info.progress)
                        .stroke(palette.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
            }
            .frame(width: 13, height: 13)

        case .bottomBarPie:
            BookshelfPieSectorGlyph(
                progress: info.progress,
                isFinished: info.isFinished,
                accent: palette.accent,
                muted: palette.inkMuted
            )
            .frame(width: 13, height: 13)

        case .moonPhase:
            BookshelfMoonPhaseGlyph(
                progress: info.progress,
                accent: palette.accent,
                muted: palette.inkMuted,
                surface: palette.cardSurface
            )
            .frame(width: 13, height: 13)

        case .pageEdgeGauge:
            Image(systemName: info.isUnread ? "bookmark" : "bookmark.fill")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(info.isUnread ? palette.inkMuted : palette.accent)

        case .fiveNodeBamboo:
            BookshelfFiveNodeBambooBar(
                progress: info.progress,
                accent: palette.accent,
                track: palette.inkMuted.opacity(0.22)
            )
            .frame(width: 46, height: 4.5)

        case .none:
            EmptyView()
        }
    }
}

// MARK: - Pure SwiftUI Vector Glyphs (120Hz, Zero Bitmap Overhead)

/// Pie-chart sector glyph (Plan C).
struct BookshelfPieSectorGlyph: View {
    let progress: Double
    let isFinished: Bool
    let accent: Color
    let muted: Color

    var body: some View {
        if isFinished {
            Image(systemName: "checkmark.circle.fill")
                .resizable()
                .scaledToFit()
                .foregroundStyle(accent)
        } else {
            ZStack {
                Circle()
                    .stroke(muted.opacity(0.45), lineWidth: 1.1)
                if progress > 0.001 {
                    PieWedgeShape(fraction: progress)
                        .fill(accent)
                        .padding(1.2)
                }
            }
        }
    }
}

private struct PieWedgeShape: Shape {
    let fraction: Double

    func path(in rect: CGRect) -> Path {
        let clamped = min(max(fraction, 0), 1)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) * 0.5
        var path = Path()
        path.move(to: center)
        path.addArc(
            center: center,
            radius: radius,
            startAngle: .degrees(-90),
            endAngle: .degrees(-90 + 360 * clamped),
            clockwise: false
        )
        path.closeSubpath()
        return path
    }
}

/// Waxing lunar phase glyph (Plan D): 0% new moon -> 50% first quarter -> 100% full moon.
struct BookshelfMoonPhaseGlyph: View {
    let progress: Double
    let accent: Color
    let muted: Color
    let surface: Color

    var body: some View {
        let clamped = min(max(progress, 0), 1)
        ZStack {
            if clamped <= 0.001 {
                Circle()
                    .stroke(muted.opacity(0.55), lineWidth: 1.2)
            } else if clamped >= 0.999 {
                Circle()
                    .fill(accent)
                    .overlay(Circle().strokeBorder(accent.opacity(0.35), lineWidth: 1.5).scaleEffect(1.22))
            } else {
                Circle()
                    .fill(muted.opacity(0.18))
                WaxingMoonLitShape(fraction: clamped)
                    .fill(accent)
                Circle()
                    .stroke(accent.opacity(0.45), lineWidth: 0.7)
            }
        }
    }
}

/// Geometrically exact waxing moon lit region: right limb semicircle + elliptical terminator.
private struct WaxingMoonLitShape: Shape {
    let fraction: Double

    func path(in rect: CGRect) -> Path {
        let f = min(max(fraction, 0), 1)
        let cx = rect.midX
        let cy = rect.midY
        let r = min(rect.width, rect.height) * 0.5
        // rx = +r at f=0 (crescent hugs right edge), 0 at f=0.5 (half moon), -r at f=1 (full moon)
        let rx = r * (1.0 - 2.0 * f)
        var path = Path()
        let steps = 24
        // Right limb from top (-pi/2) to bottom (+pi/2)
        for i in 0...steps {
            let theta = -Double.pi / 2.0 + Double.pi * Double(i) / Double(steps)
            let x = cx + r * CGFloat(cos(theta))
            let y = cy + r * CGFloat(sin(theta))
            if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
            else { path.addLine(to: CGPoint(x: x, y: y)) }
        }
        // Terminator curve back from bottom (+pi/2) to top (-pi/2)
        for i in 0...steps {
            let theta = Double.pi / 2.0 - Double.pi * Double(i) / Double(steps)
            let x = cx + rx * CGFloat(cos(theta))
            let y = cy + r * CGFloat(sin(theta))
            path.addLine(to: CGPoint(x: x, y: y))
        }
        path.closeSubpath()
        return path
    }
}

/// Five segmented bamboo/ink micro-capsules (Plan H), each segment representing 20%.
struct BookshelfFiveNodeBambooBar: View {
    let progress: Double
    let accent: Color
    let track: Color

    var body: some View {
        let clamped = min(max(progress, 0), 1)
        Canvas { ctx, size in
            let count = 5
            let spacing: CGFloat = 2.5
            let segWidth = max(1, (size.width - spacing * CGFloat(count - 1)) / CGFloat(count))
            let radius = size.height * 0.5
            for index in 0..<count {
                let x = CGFloat(index) * (segWidth + spacing)
                let segRect = CGRect(x: x, y: 0, width: segWidth, height: size.height)
                ctx.fill(Path(roundedRect: segRect, cornerRadius: radius), with: .color(track))
                let localFill = min(max((clamped - Double(index) * 0.2) / 0.2, 0), 1)
                if localFill > 0.01 {
                    let fillW = min(segWidth, max(2.5, segWidth * localFill))
                    let fillRect = CGRect(x: x, y: 0, width: fillW, height: size.height)
                    ctx.fill(Path(roundedRect: fillRect, cornerRadius: radius), with: .color(accent))
                }
            }
        }
    }
}
