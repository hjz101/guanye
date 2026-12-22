import SwiftUI
import UIKit
import WebKit

/// Global theme-linked & user-customizable loading indicator.
/// Replaces indeterminate `ProgressView` across Reader, Discover, Search, and Bookshelf.
struct AppLoadingIndicator: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager
    @State private var store = LoadingAnimationStore.shared

    var text: String? = nil
    var compact: Bool = false
    var tint: Color? = nil
    var useReaderTheme: Bool = false
    /// Optional explicit item override (used inside Settings / Asset Library preview tiles).
    var explicitItem: LoadingAnimationItem? = nil

    private var palette: AppSkinPalette {
        useReaderTheme
            ? themeManager.resolvedReaderPalette(colorScheme: colorScheme)
            : themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var activePackID: String {
        useReaderTheme
            ? themeManager.effectiveReaderPack(for: colorScheme).id
            : themeManager.effectivePack(for: colorScheme).id
    }

    private var activeItem: LoadingAnimationItem {
        explicitItem ?? store.resolvedAnimation(forThemePackID: activePackID)
    }

    private var effectiveAccent: Color {
        tint ?? palette.accent
    }

    private var indicatorDimension: CGFloat {
        if compact {
            return min(store.indicatorSize.dimension * 0.56, 26)
        }
        return store.indicatorSize.dimension
    }

    var body: some View {
        let caption = compact ? text : store.resolvedLoadingCaption(fallback: text)

        VStack(spacing: compact ? 4 : 10) {
            indicatorGraphic
                .frame(width: indicatorDimension, height: indicatorDimension)
                .clipped()

            if let caption, !caption.isEmpty {
                Text(caption)
                    .font(compact ? .caption2.weight(.medium) : .subheadline.weight(.medium))
                    .foregroundStyle(palette.inkSecondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
        }
    }

    @ViewBuilder
    private var indicatorGraphic: some View {
        let item = activeItem
        switch item.kind {
        case .systemSpinner:
            ProgressView()
                .tint(effectiveAccent)
                .scaleEffect(compact ? 0.85 : 1.1)

        case .builtInFlipBook:
            BuiltInFlipBookLoader(accent: effectiveAccent, palette: palette, size: indicatorDimension)

        case .builtInInkDots:
            BuiltInInkDotsLoader(accent: effectiveAccent, size: indicatorDimension)

        case .builtInOrbitRing:
            BuiltInOrbitRingLoader(accent: effectiveAccent, size: indicatorDimension)

        case .animatedImage:
            if let img = store.cachedMediaImage(for: item) {
                CachedAnimatedUIImageView(image: img, size: indicatorDimension)
            } else {
                BuiltInOrbitRingLoader(accent: effectiveAccent, size: indicatorDimension)
            }

        case .customSticker:
            if let img = store.cachedMediaImage(for: item) {
                let motion = item.stickerMotion ?? .bounce
                StickerMotionLoader(image: img, motion: motion, size: indicatorDimension)
                    .id("\(item.id)-\(motion.rawValue)")
            } else {
                BuiltInOrbitRingLoader(accent: effectiveAccent, size: indicatorDimension)
            }

        case .htmlBundle:
            // Avoid spawning multiple WKWebView WebContent processes for compact list loaders.
            if !compact, let html = item.htmlContent, !html.isEmpty {
                CompactLoaderHTMLWebView(
                    rawHTML: html,
                    palette: palette,
                    isDark: colorScheme == .dark
                )
            } else {
                BuiltInOrbitRingLoader(accent: effectiveAccent, size: indicatorDimension)
            }
        }
    }
}

// MARK: - Official Native Looping Loaders (120Hz Pure SwiftUI)

private struct BuiltInFlipBookLoader: View {
    let accent: Color
    let palette: AppSkinPalette
    let size: CGFloat

    @State private var flipped = false

    var body: some View {
        let pageW = size * 0.42
        let pageH = size * 0.62

        ZStack {
            // Left static page
            RoundedRectangle(cornerRadius: max(2, size * 0.08), style: .continuous)
                .fill(accent.opacity(0.18))
                .overlay(
                    RoundedRectangle(cornerRadius: max(2, size * 0.08), style: .continuous)
                        .strokeBorder(accent.opacity(0.55), lineWidth: max(1, size * 0.035))
                )
                .frame(width: pageW, height: pageH)
                .offset(x: -pageW * 0.48)

            // Right static page
            RoundedRectangle(cornerRadius: max(2, size * 0.08), style: .continuous)
                .fill(palette.cardSurface)
                .overlay(
                    RoundedRectangle(cornerRadius: max(2, size * 0.08), style: .continuous)
                        .strokeBorder(accent.opacity(0.55), lineWidth: max(1, size * 0.035))
                )
                .frame(width: pageW, height: pageH)
                .offset(x: pageW * 0.48)

            // Turning middle page
            RoundedRectangle(cornerRadius: max(2, size * 0.08), style: .continuous)
                .fill(accent.opacity(0.85))
                .frame(width: pageW, height: pageH)
                .offset(x: pageW * 0.48)
                .rotation3DEffect(
                    .degrees(flipped ? -180 : 0),
                    axis: (x: 0, y: 1, z: 0),
                    anchor: .leading,
                    perspective: 0.45
                )
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 0.85).repeatForever(autoreverses: false)) {
                flipped = true
            }
        }
    }
}

private struct BuiltInInkDotsLoader: View {
    let accent: Color
    let size: CGFloat

    @State private var animate = false

    var body: some View {
        let dotSize = max(5, size * 0.21)
        HStack(spacing: max(3, size * 0.11)) {
            ForEach(0..<3, id: \.self) { idx in
                Circle()
                    .fill(accent)
                    .frame(width: dotSize, height: dotSize)
                    .scaleEffect(animate ? 1.05 : 0.48)
                    .opacity(animate ? 1.0 : 0.30)
                    .animation(
                        .easeInOut(duration: 0.62)
                            .repeatForever(autoreverses: true)
                            .delay(Double(idx) * 0.16),
                        value: animate
                    )
            }
        }
        .onAppear {
            animate = true
        }
    }
}

private struct BuiltInOrbitRingLoader: View {
    let accent: Color
    let size: CGFloat

    @State private var rotating = false

    var body: some View {
        let stroke = max(2.2, size * 0.085)
        ZStack {
            Circle()
                .stroke(accent.opacity(0.18), lineWidth: stroke)
            Circle()
                .trim(from: 0.05, to: 0.68)
                .stroke(
                    AngularGradient(
                        colors: [accent.opacity(0.1), accent],
                        center: .center
                    ),
                    style: StrokeStyle(lineWidth: stroke, lineCap: .round)
                )
                .rotationEffect(.degrees(rotating ? 360 : 0))
        }
        .padding(stroke)
        .onAppear {
            withAnimation(.linear(duration: 0.95).repeatForever(autoreverses: false)) {
                rotating = true
            }
        }
    }
}

// MARK: - Sticker Motion & Cached Animated Image Renderers

private struct StickerMotionLoader: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let image: UIImage
    let motion: LoadingStickerMotion
    let size: CGFloat

    @State private var active = false

    var body: some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
            .offset(y: (!reduceMotion && motion == .bounce) ? (active ? -size * 0.12 : size * 0.06) : 0)
            .scaleEffect((!reduceMotion && motion == .pulse) ? (active ? 1.08 : 0.86) : 1.0)
            .rotationEffect((!reduceMotion && motion == .spin) ? .degrees(active ? 360 : 0) : .zero)
            .opacity(reduceMotion ? (active ? 1.0 : 0.55) : 1.0)
            .onAppear {
                if reduceMotion {
                    withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                        active = true
                    }
                    return
                }
                switch motion {
                case .bounce:
                    withAnimation(.easeInOut(duration: 0.55).repeatForever(autoreverses: true)) {
                        active = true
                    }
                case .pulse:
                    withAnimation(.easeInOut(duration: 0.72).repeatForever(autoreverses: true)) {
                        active = true
                    }
                case .spin:
                    withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) {
                        active = true
                    }
                }
            }
    }
}

struct CachedAnimatedUIImageView: UIViewRepresentable {
    let image: UIImage
    let size: CGFloat

    func makeUIView(context: Context) -> UIImageView {
        let view = UIImageView(image: image)
        view.contentMode = .scaleAspectFit
        view.clipsToBounds = true
        view.backgroundColor = .clear
        // Prevent UIImageView's native pixel intrinsicContentSize from overflowing SwiftUI .frame(...)
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.defaultLow, for: .vertical)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return view
    }

    func updateUIView(_ uiView: UIImageView, context: Context) {
        if uiView.image !== image {
            uiView.image = image
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIImageView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? size, height: proposal.height ?? size)
    }
}

// MARK: - Sandboxed Offline HTML / CSS / SVG Compact Loader

private struct CompactLoaderHTMLWebView: UIViewRepresentable {
    let rawHTML: String
    let palette: AppSkinPalette
    let isDark: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.isUserInteractionEnabled = false
        loadDocument(into: webView, coordinator: context.coordinator)
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        loadDocument(into: uiView, coordinator: context.coordinator)
    }

    private func loadDocument(into webView: WKWebView, coordinator: Coordinator) {
        let trait = UITraitCollection(userInterfaceStyle: isDark ? .dark : .light)
        let accentHex = UIColor(palette.accent).resolvedColor(with: trait).hexString
        let bgHex = UIColor(palette.canvasTop).resolvedColor(with: trait).hexString
        let inkHex = UIColor(palette.inkPrimary).resolvedColor(with: trait).hexString
        let signature = "\(rawHTML.hashValue)|\(accentHex)|\(inkHex)"
        guard coordinator.lastSignature != signature else { return }
        coordinator.lastSignature = signature

        let resolvedBody = rawHTML
            .replacingOccurrences(of: "{{accent}}", with: accentHex)
            .replacingOccurrences(of: "{{bg}}", with: bgHex)
            .replacingOccurrences(of: "{{ink}}", with: inkHex)
        let doc = """
        <!doctype html><html><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; connect-src 'none'; form-action 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:; script-src 'unsafe-inline';">
        <style>:root{--accent:\(accentHex);--bg:\(bgHex);--ink:\(inkHex);}html,body{margin:0;padding:0;width:100%;height:100%;overflow:hidden;background:transparent;}</style>
        </head><body>\(resolvedBody)</body></html>
        """
        webView.loadHTMLString(doc, baseURL: nil)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var lastSignature: String = ""

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
        ) {
            if let scheme = navigationAction.request.url?.scheme?.lowercased(), scheme == "about" {
                decisionHandler(.allow)
            } else {
                decisionHandler(.cancel)
            }
        }
    }
}
