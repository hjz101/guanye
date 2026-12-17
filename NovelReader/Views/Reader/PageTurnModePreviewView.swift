import SwiftUI

/// Live animated miniature book-page stage demonstrating each `PageTurnMode` with
/// real, physically accurate motion using the user's current reader paper & ink colors.
struct PageTurnModePreviewStage: View {
    let mode: PageTurnMode
    let palette: AppSkinPalette
    let paperColor: Color
    let inkColor: Color
    let isDark: Bool

    @State private var progress: CGFloat = 0
    @State private var replayToken: Int = 0
    @State private var eInkFlashAlpha: CGFloat = 0
    @State private var showingSecondPageInstant: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: mode.systemIcon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.accent)
                Text(mode.displayName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Text("·")
                    .foregroundStyle(palette.inkMuted)
                Text(mode.shortDescription)
                    .font(.caption2)
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button {
                    replayToken &+= 1
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10, weight: .semibold))
                        Text("重播")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(palette.accent.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("重播翻页动画预览")
            }

            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                ZStack {
                    animatedStage(width: w, height: h)
                }
                .frame(width: w, height: h)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(palette.cardBorder, lineWidth: 0.85)
                )
                .contentShape(Rectangle())
                .onTapGesture {
                    replayToken &+= 1
                }
            }
            .frame(height: 112)
        }
        .padding(12)
        .studyCard(palette, cornerRadius: 16)
        .task(id: "\(mode.rawValue)-\(replayToken)") {
            await runPreviewLoop()
        }
    }

    @MainActor
    private func runPreviewLoop() async {
        while !Task.isCancelled {
            progress = 0
            eInkFlashAlpha = 0
            showingSecondPageInstant = false

            try? await Task.sleep(for: .milliseconds(360))
            guard !Task.isCancelled else { return }

            switch mode {
            case .none:
                showingSecondPageInstant = true
                try? await Task.sleep(for: .milliseconds(900))
                guard !Task.isCancelled else { return }
                showingSecondPageInstant = false
                try? await Task.sleep(for: .milliseconds(550))

            case .eInkFlash:
                withAnimation(.easeIn(duration: 0.06)) {
                    eInkFlashAlpha = 0.28
                }
                try? await Task.sleep(for: .milliseconds(65))
                guard !Task.isCancelled else { return }
                showingSecondPageInstant = true
                withAnimation(.easeOut(duration: 0.08)) {
                    eInkFlashAlpha = 0
                }
                try? await Task.sleep(for: .milliseconds(1050))

            case .vertical:
                withAnimation(.linear(duration: 1.55)) {
                    progress = 1.0
                }
                try? await Task.sleep(for: .milliseconds(1650))
                guard !Task.isCancelled else { return }
                try? await Task.sleep(for: .milliseconds(250))

            default:
                let duration: Double = switch mode {
                case .fade: 0.55
                case .inkSpread: 0.78
                case .customCurl, .curl, .flip3D: 0.72
                default: 0.60
                }
                withAnimation(.easeInOut(duration: duration)) {
                    progress = 1.0
                }
                try? await Task.sleep(for: .milliseconds(Int((duration + 0.85) * 1000)))
            }
        }
    }

    @ViewBuilder
    private func animatedStage(width w: CGFloat, height h: CGFloat) -> some View {
        let p = min(max(progress, 0), 1)
        let shadowIntensity = sin(p * .pi)

        switch mode {
        case .cover:
            ZStack {
                miniPage(number: 2, title: "第二页 · 檐下灯火", lines: [0.84, 0.92, 0.72, 0.88])
                miniPage(number: 1, title: "第一页 · 长安暮色", lines: [0.90, 0.78, 0.95, 0.64])
                    .offset(x: -w * p)
                edgeShadow(vertical: false, thickness: 18, intensity: shadowIntensity)
                    .frame(width: 18, height: h)
                    .position(x: w * (1 - p) + 9, y: h * 0.5)
            }

        case .depth:
            ZStack {
                miniPage(number: 2, title: "第二页 · 檐下灯火", lines: [0.84, 0.92, 0.72, 0.88])
                    .scaleEffect(0.90 + 0.10 * p)
                    .overlay(Color.black.opacity(0.24 * (1 - p)))
                miniPage(number: 1, title: "第一页 · 长安暮色", lines: [0.90, 0.78, 0.95, 0.64])
                    .offset(x: -w * p)
                edgeShadow(vertical: false, thickness: 18, intensity: shadowIntensity)
                    .frame(width: 18, height: h)
                    .position(x: w * (1 - p) + 9, y: h * 0.5)
            }

        case .wipe:
            let cutX = w * (1 - p)
            ZStack(alignment: .leading) {
                miniPage(number: 2, title: "第二页 · 檐下灯火", lines: [0.84, 0.92, 0.72, 0.88])
                miniPage(number: 1, title: "第一页 · 长安暮色", lines: [0.90, 0.78, 0.95, 0.64])
                    .frame(width: w, height: h)
                    .mask(alignment: .leading) {
                        Rectangle().frame(width: max(0, cutX), height: h)
                    }
                edgeShadow(vertical: false, thickness: 16, intensity: shadowIntensity * 0.9)
                    .frame(width: 16, height: h)
                    .position(x: cutX + 8, y: h * 0.5)
            }

        case .customCurl, .curl:
            let cutX = w * (1 - p)
            let pulled = w - cutX
            let foldW = min(cutX, min(w * 0.32, pulled * 0.48))
            ZStack(alignment: .leading) {
                miniPage(number: 2, title: "第二页 · 檐下灯火", lines: [0.84, 0.92, 0.72, 0.88])
                miniPage(number: 1, title: "第一页 · 长安暮色", lines: [0.90, 0.78, 0.95, 0.64])
                    .frame(width: w, height: h)
                    .mask(alignment: .leading) {
                        Rectangle().frame(width: max(0, cutX), height: h)
                    }
                if foldW > 0.5 {
                    let foldX = max(0, cutX - foldW)
                    ZStack {
                        paperColor.opacity(isDark ? 0.92 : 0.96)
                        LinearGradient(
                            stops: [
                                .init(color: Color.black.opacity(isDark ? 0.42 : 0.18), location: 0.0),
                                .init(color: paperColor.opacity(isDark ? 0.55 : 0.70), location: 0.24),
                                .init(color: Color.white.opacity(isDark ? 0.12 : 0.42), location: 0.76),
                                .init(color: Color.black.opacity(isDark ? 0.45 : 0.22), location: 1.0)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    }
                    .frame(width: foldW, height: h)
                    .rotationEffect(
                        mode == .curl ? .degrees(-4.5 * shadowIntensity) : .zero,
                        anchor: .bottomTrailing
                    )
                    .shadow(color: Color.black.opacity(0.22 * shadowIntensity), radius: 5, x: -3, y: 0)
                    .position(x: foldX + foldW * 0.5, y: h * 0.5)
                }
                edgeShadow(vertical: false, thickness: 18, intensity: shadowIntensity)
                    .frame(width: 18, height: h)
                    .position(x: cutX + 9, y: h * 0.5)
            }

        case .inkSpread:
            let maxR = hypot(w, h) * 1.05
            let feather: CGFloat = 24
            let radius = max(0.01, (maxR + feather) * p)
            let innerStop = max(0, min(0.92, (radius - feather) / max(radius, 0.01)))
            let haloAlpha = sin(p * .pi)
            let center = UnitPoint(x: 0.76, y: 0.58)
            ZStack {
                miniPage(number: 1, title: "第一页 · 长安暮色", lines: [0.90, 0.78, 0.95, 0.64])
                miniPage(number: 2, title: "第二页 · 檐下灯火", lines: [0.84, 0.92, 0.72, 0.88])
                    .mask {
                        RadialGradient(
                            stops: [
                                .init(color: .white, location: 0.0),
                                .init(color: .white, location: innerStop),
                                .init(color: .clear, location: 1.0)
                            ],
                            center: center,
                            startRadius: 0,
                            endRadius: radius
                        )
                    }
                // Visible ink-wash wavefront ring matching the Metal shader halo
                RadialGradient(
                    stops: [
                        .init(color: .clear, location: max(0, innerStop - 0.16)),
                        .init(color: palette.inkPrimary.opacity(0.32 * haloAlpha), location: min(0.95, innerStop + 0.04)),
                        .init(color: palette.accent.opacity(0.22 * haloAlpha), location: min(0.98, innerStop + 0.14)),
                        .init(color: .clear, location: 1.0)
                    ],
                    center: center,
                    startRadius: 0,
                    endRadius: radius + feather * 0.55
                )
                .allowsHitTesting(false)
            }

        case .fade:
            ZStack {
                miniPage(number: 2, title: "第二页 · 檐下灯火", lines: [0.84, 0.92, 0.72, 0.88])
                    .opacity(p)
                miniPage(number: 1, title: "第一页 · 长安暮色", lines: [0.90, 0.78, 0.95, 0.64])
                    .opacity(1 - p)
            }

        case .flip3D:
            ZStack {
                miniPage(number: 2, title: "第二页 · 檐下灯火", lines: [0.84, 0.92, 0.72, 0.88])
                    .overlay(Color.black.opacity(0.28 * (1 - p)))
                miniPage(number: 1, title: "第一页 · 长安暮色", lines: [0.90, 0.78, 0.95, 0.64])
                    .overlay(Color.black.opacity(0.30 * p))
                    .rotation3DEffect(
                        .degrees(-90 * p),
                        axis: (x: 0, y: 1, z: 0),
                        anchor: .leading,
                        perspective: 0.42
                    )
            }

        case .slide:
            let gap: CGFloat = 8
            ZStack {
                palette.cardBorder.opacity(0.45)
                miniPage(number: 1, title: "第一页 · 长安暮色", lines: [0.90, 0.78, 0.95, 0.64])
                    .offset(x: -(w + gap) * p)
                miniPage(number: 2, title: "第二页 · 檐下灯火", lines: [0.84, 0.92, 0.72, 0.88])
                    .offset(x: (w + gap) * (1 - p))
            }

        case .verticalCover:
            ZStack {
                miniPage(number: 2, title: "第二页 · 檐下灯火", lines: [0.84, 0.92, 0.72, 0.88])
                miniPage(number: 1, title: "第一页 · 长安暮色", lines: [0.90, 0.78, 0.95, 0.64])
                    .offset(y: -h * p)
                edgeShadow(vertical: true, thickness: 16, intensity: shadowIntensity)
                    .frame(width: w, height: 16)
                    .position(x: w * 0.5, y: h * (1 - p) + 8)
            }

        case .verticalSlide:
            ZStack {
                miniPage(number: 1, title: "第一页 · 长安暮色", lines: [0.90, 0.78, 0.95, 0.64])
                    .offset(y: -h * p)
                miniPage(number: 2, title: "第二页 · 檐下灯火", lines: [0.84, 0.92, 0.72, 0.88])
                    .offset(y: h * (1 - p))
                edgeShadow(vertical: true, thickness: 12, intensity: shadowIntensity * 0.7)
                    .frame(width: w, height: 12)
                    .position(x: w * 0.5, y: h * (1 - p) + 6)
            }

        case .vertical:
            ZStack(alignment: .top) {
                paperColor
                VStack(alignment: .leading, spacing: 9) {
                    miniParagraphBlock(title: "第一章 · 长安暮色", lines: [0.92, 0.80, 0.96, 0.68])
                    miniParagraphBlock(title: "檐下烛火轻晃", lines: [0.86, 0.94, 0.74, 0.88])
                    miniParagraphBlock(title: "翻开书页即是远方", lines: [0.90, 0.76, 0.84])
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .offset(y: -h * 0.85 * p)
            }

        case .eInkFlash:
            ZStack {
                if showingSecondPageInstant {
                    miniPage(number: 2, title: "第二页 · 檐下灯火", lines: [0.84, 0.92, 0.72, 0.88])
                } else {
                    miniPage(number: 1, title: "第一页 · 长安暮色", lines: [0.90, 0.78, 0.95, 0.64])
                }
                inkColor.opacity(eInkFlashAlpha)
            }

        case .none:
            if showingSecondPageInstant {
                miniPage(number: 2, title: "第二页 · 檐下灯火", lines: [0.84, 0.92, 0.72, 0.88])
            } else {
                miniPage(number: 1, title: "第一页 · 长安暮色", lines: [0.90, 0.78, 0.95, 0.64])
            }
        }
    }

    private func miniPage(number: Int, title: String, lines: [CGFloat]) -> some View {
        ZStack {
            paperColor
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text(title)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(inkColor.opacity(0.9))
                        .lineLimit(1)
                    Spacer()
                    Text("\(number) / 2")
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(number == 2 ? palette.accent : inkColor.opacity(0.48))
                }

                VStack(alignment: .leading, spacing: 5.5) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { idx, ratio in
                        GeometryReader { lineGeo in
                            Capsule()
                                .fill(inkColor.opacity(idx == 0 ? 0.34 : 0.24))
                                .frame(width: max(24, lineGeo.size.width * ratio), height: 4.5)
                        }
                        .frame(height: 4.5)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
        }
    }

    private func miniParagraphBlock(title: String, lines: [CGFloat]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(inkColor.opacity(0.85))
            ForEach(Array(lines.enumerated()), id: \.offset) { _, ratio in
                GeometryReader { lineGeo in
                    Capsule()
                        .fill(inkColor.opacity(0.24))
                        .frame(width: max(24, lineGeo.size.width * ratio), height: 4)
                }
                .frame(height: 4)
            }
        }
    }

    private func edgeShadow(vertical: Bool, thickness: CGFloat, intensity: CGFloat) -> some View {
        LinearGradient(
            colors: [
                Color.black.opacity(0.24 * intensity),
                Color.black.opacity(0.08 * intensity),
                Color.clear
            ],
            startPoint: vertical ? .top : .leading,
            endPoint: vertical ? .bottom : .trailing
        )
        .allowsHitTesting(false)
    }
}
