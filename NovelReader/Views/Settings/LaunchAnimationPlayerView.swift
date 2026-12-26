import AVFoundation
import ImageIO
import SwiftSoup
import SwiftUI
import UIKit
import WebKit

/// Full-screen launch animation overlay used on app startup and inside Settings / Asset Library preview.
struct LaunchAnimationOverlayView: View {
    @Environment(\.colorScheme) private var colorScheme

    let item: LaunchAnimationItem
    let store: LaunchAnimationStore
    let palette: AppSkinPalette
    let duration: Double
    let allowSkip: Bool
    let muteVideo: Bool
    var onWillFadeOut: (() -> Void)? = nil
    let onFinish: () -> Void

    @State private var finished = false
    @State private var isFadingOut = false
    @State private var didStartActiveCountdown = false
    @State private var contentReady = false
    @State private var timerTask: Task<Void, Never>?

    var body: some View {
        ZStack {
            backdropView
                .ignoresSafeArea()

            contentView
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea()

            if allowSkip {
                VStack {
                    HStack {
                        Spacer()
                        Button {
                            complete(immediate: true)
                        } label: {
                            Text("跳过")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                                .padding(.horizontal, 14)
                                .frame(minWidth: 44, minHeight: 36)
                                .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                        }
                        .buttonStyle(.plain)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                        .padding(.trailing, 18)
                        .padding(.top, 8)
                    }
                    Spacer()
                }
                .opacity((contentReady || !requiresAsyncContentReady) ? 1 : 0)
                .animation(.easeOut(duration: 0.2), value: contentReady)
            }
        }
        .opacity(isFadingOut ? 0 : 1)
        .onAppear {
            if requiresAsyncContentReady {
                startReadyFallbackTimer()
            } else {
                contentReady = true
                startAutoDismissTimer()
            }
        }
        .onDisappear {
            timerTask?.cancel()
            timerTask = nil
        }
    }

    @ViewBuilder
    private var backdropView: some View {
        switch item.kind {
        case .htmlBundle:
            if let html = item.htmlContent, !html.isEmpty {
                Color(
                    SplashHTMLSandboxRepresentable.extractBackdropColor(
                        from: html,
                        palette: palette,
                        isDark: colorScheme == .dark
                    )
                )
            } else {
                LinearGradient(
                    colors: [palette.canvasTop, palette.canvasBottom],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        case .video:
            Color.black
        case .builtInPageTurn, .builtInLiquidRipple, .builtInInkWash, .animatedImage:
            LinearGradient(
                colors: [palette.canvasTop, palette.canvasBottom],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }

    @ViewBuilder
    private var contentView: some View {
        switch item.kind {
        case .builtInPageTurn:
            BuiltInPageTurnSplash(palette: palette)
        case .builtInLiquidRipple:
            BuiltInLiquidRippleSplash(palette: palette)
        case .builtInInkWash:
            BuiltInInkWashSplash(palette: palette)
        case .video:
            if let url = store.mediaURL(for: item) {
                SplashVideoPlayerRepresentable(
                    url: url,
                    isMuted: muteVideo,
                    onReady: { handleContentReady() },
                    onEnded: { complete(immediate: false) }
                )
            } else {
                BuiltInPageTurnSplash(palette: palette)
            }
        case .animatedImage:
            if let url = store.mediaURL(for: item), let filename = item.mediaFilename {
                SplashAnimatedImageRepresentable(url: url, filename: filename, store: store)
            } else {
                BuiltInPageTurnSplash(palette: palette)
            }
        case .htmlBundle:
            if let html = item.htmlContent, !html.isEmpty {
                SplashHTMLSandboxRepresentable(
                    rawHTML: html,
                    palette: palette,
                    isDark: colorScheme == .dark,
                    onReady: { handleContentReady() }
                )
            } else {
                BuiltInPageTurnSplash(palette: palette)
            }
        }
    }

    private var requiresAsyncContentReady: Bool {
        switch item.kind {
        case .video:
            return store.mediaURL(for: item) != nil
        case .htmlBundle:
            return !(item.htmlContent?.isEmpty ?? true)
        default:
            return false
        }
    }

    private func handleContentReady() {
        contentReady = true
        guard !finished, !didStartActiveCountdown else { return }
        startAutoDismissTimer()
    }

    /// Waits up to 1.2s for WebView/AVPlayer first frame before starting the full splash duration,
    /// guaranteeing the countdown never hangs even if media fails to decode.
    private func startReadyFallbackTimer() {
        timerTask?.cancel()
        timerTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, !finished else { return }
            contentReady = true
            try? await Task.sleep(for: .milliseconds(850))
            guard !Task.isCancelled, !finished, !didStartActiveCountdown else { return }
            startAutoDismissTimer()
        }
    }

    private func startAutoDismissTimer() {
        didStartActiveCountdown = true
        timerTask?.cancel()
        let clamped = min(max(duration, 1.0), 5.0)
        timerTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(clamped))
            guard !Task.isCancelled else { return }
            complete(immediate: false)
        }
    }

    private func complete(immediate: Bool) {
        guard !finished else { return }
        finished = true
        timerTask?.cancel()
        timerTask = nil
        onWillFadeOut?()
        withAnimation(.easeOut(duration: immediate ? 0.18 : 0.30)) {
            isFadingOut = true
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(immediate ? 180 : 300))
            onFinish()
        }
    }
}

// MARK: - Official Built-In Native Animations (Theme-Linked)

/// 1. 书页启幕: 3D hardcover book opening + title typography reveal.
private struct BuiltInPageTurnSplash: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let palette: AppSkinPalette

    @State private var opened = false
    @State private var showTitle = false

    var body: some View {
        VStack(spacing: 24) {
            ZStack {
                // Soft ambient halo
                Circle()
                    .fill(palette.accent.opacity(opened ? 0.16 : 0.05))
                    .frame(width: 170, height: 170)
                    .blur(radius: 26)
                    .scaleEffect(opened ? 1.08 : 0.8)

                // Back right page stack
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(palette.cardSurface)
                    .frame(width: 72, height: 96)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(palette.cardBorder, lineWidth: 1)
                    )
                    .offset(x: opened ? 28 : 4)
                    .opacity(opened ? 1 : 0.4)

                // Turning front hardcover page
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [palette.accent, palette.accent.opacity(0.76)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    VStack(spacing: 6) {
                        Image(systemName: "book.pages.fill")
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(palette.primaryButtonFg)
                        Capsule()
                            .fill(palette.primaryButtonFg.opacity(0.65))
                            .frame(width: 24, height: 2.5)
                    }
                }
                .frame(width: 74, height: 98)
                .shadow(color: palette.shelfShadow, radius: 14, x: 0, y: 8)
                .rotation3DEffect(
                    .degrees(opened ? -28 : 0),
                    axis: (x: 0, y: 1, z: 0),
                    anchor: .leading,
                    perspective: 0.55
                )
                .offset(x: opened ? -14 : 0)
            }
            .frame(height: 140)

            VStack(spacing: 8) {
                Text("观 页")
                    .font(.appTitle(size: 32, weight: .bold, palette: palette))
                    .foregroundStyle(palette.inkPrimary)
                    .tracking(8)
                    .opacity(showTitle ? 1 : 0)
                    .offset(y: showTitle ? 0 : 12)

                Text("静 读 万 卷 · 落 墨 生 光")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.inkSecondary)
                    .tracking(3)
                    .opacity(showTitle ? 0.82 : 0)
                    .offset(y: showTitle ? 0 : 8)
            }
        }
        .onAppear {
            if reduceMotion {
                opened = true
                withAnimation(.easeOut(duration: 0.35)) { showTitle = true }
            } else {
                withAnimation(.spring(response: 0.72, dampingFraction: 0.78)) {
                    opened = true
                }
                withAnimation(.easeOut(duration: 0.55).delay(0.24)) {
                    showTitle = true
                }
            }
        }
    }
}

/// 2. 液态波纹: iOS 27 Liquid Glass concentric light-refraction ripple + glass orb emblem.
private struct BuiltInLiquidRippleSplash: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let palette: AppSkinPalette

    @State private var expanded = false
    @State private var settled = false

    var body: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { idx in
                let delay = Double(idx) * 0.14
                let targetScale: CGFloat = 1.0 + CGFloat(idx) * 0.55
                Circle()
                    .strokeBorder(
                        palette.accent.opacity(expanded ? (0.28 - Double(idx) * 0.08) : 0.02),
                        lineWidth: 1.4
                    )
                    .frame(width: 112, height: 112)
                    .scaleEffect(expanded ? targetScale : 0.45)
                    .animation(.easeOut(duration: 1.05).delay(delay), value: expanded)
            }

            VStack(spacing: 22) {
                ZStack {
                    Circle()
                        .fill(palette.accent.opacity(0.14))
                        .frame(width: 96, height: 96)
                        .liquidGlassSurface(palette, in: Circle(), interactive: false)

                    Image(systemName: "sparkles")
                        .font(.system(size: 32, weight: .medium))
                        .foregroundStyle(palette.accent)
                        .scaleEffect(settled ? 1.0 : 0.65)
                        .rotationEffect(.degrees(settled ? 0 : -24))
                }
                .scaleEffect(expanded ? 1.0 : 0.72)

                VStack(spacing: 6) {
                    Text("观页")
                        .font(.appTitle(size: 30, weight: .bold, palette: palette))
                        .foregroundStyle(palette.inkPrimary)
                        .tracking(6)

                    Text("清朗如纸 · 轻盈如镜")
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                        .tracking(2.5)
                }
                .opacity(settled ? 1 : 0)
                .offset(y: settled ? 0 : 10)
            }
        }
        .onAppear {
            if reduceMotion {
                expanded = true
                withAnimation(.easeOut(duration: 0.35)) { settled = true }
            } else {
                withAnimation(.spring(response: 0.78, dampingFraction: 0.82)) {
                    expanded = true
                }
                withAnimation(.easeOut(duration: 0.52).delay(0.22)) {
                    settled = true
                }
            }
        }
    }
}

/// 3. 极简墨韵: Minimalist calligraphy brush sweep + vertical accent stamp seal.
private struct BuiltInInkWashSplash: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let palette: AppSkinPalette

    @State private var brushProgress: CGFloat = 0
    @State private var showSeal = false

    var body: some View {
        VStack(spacing: 20) {
            HStack(alignment: .center, spacing: 14) {
                Text("观")
                    .font(.bookSerif(size: 40, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                    .opacity(showSeal ? 1 : 0)
                    .offset(x: showSeal ? 0 : -8)

                // Accent stamp seal
                Text("书\n房")
                    .font(.system(size: 11, weight: .bold, design: .serif))
                    .lineSpacing(1)
                    .foregroundStyle(palette.primaryButtonFg)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 6)
                    .background(palette.accent, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .scaleEffect(showSeal ? 1.0 : 1.35)
                    .opacity(showSeal ? 1 : 0)

                Text("页")
                    .font(.bookSerif(size: 40, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                    .opacity(showSeal ? 1 : 0)
                    .offset(x: showSeal ? 0 : 8)
            }

            // Ink brush horizontal stroke
            Capsule()
                .fill(
                    LinearGradient(
                        colors: [.clear, palette.inkPrimary.opacity(0.65), palette.accent.opacity(0.8), .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(width: 180 * brushProgress, height: 2)

            Text("开 卷 有 益")
                .font(.caption.weight(.medium))
                .foregroundStyle(palette.inkSecondary)
                .tracking(6)
                .opacity(showSeal ? 0.75 : 0)
        }
        .onAppear {
            if reduceMotion {
                brushProgress = 1
                withAnimation(.easeOut(duration: 0.35)) { showSeal = true }
            } else {
                withAnimation(.easeInOut(duration: 0.7)) {
                    brushProgress = 1
                }
                withAnimation(.spring(response: 0.62, dampingFraction: 0.80).delay(0.18)) {
                    showSeal = true
                }
            }
        }
    }
}

// MARK: - Video Player (MP4 / MOV via AVPlayerLayer)

private struct SplashVideoPlayerRepresentable: UIViewRepresentable {
    let url: URL
    let isMuted: Bool
    let onReady: () -> Void
    let onEnded: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onReady: onReady, onEnded: onEnded)
    }

    func makeUIView(context: Context) -> PlayerContainerView {
        if isMuted {
            // Mix silently with user's background music/podcasts so muted launch videos never interrupt audio.
            try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
        }
        let view = PlayerContainerView()
        view.backgroundColor = .black
        let videoURL = url
        Task.detached(priority: .userInitiated) { [weak view] in
            guard let poster = await Self.loadOrGeneratePoster(for: videoURL) else { return }
            await MainActor.run {
                view?.setPoster(poster)
            }
        }
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        player.isMuted = isMuted
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.actionAtItemEnd = .pause
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspectFill
        context.coordinator.observe(item: item, player: player, container: view)
        player.play()
        return view
    }

    nonisolated private static func loadOrGeneratePoster(for videoURL: URL) async -> UIImage? {
        let posterDir = videoURL.deletingLastPathComponent().appendingPathComponent("posters", isDirectory: true)
        let posterURL = posterDir.appendingPathComponent(videoURL.lastPathComponent + ".jpg")
        if let data = try? Data(contentsOf: posterURL), let cached = UIImage(data: data) {
            return cached
        }
        let asset = AVURLAsset(url: videoURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1200, height: 1200)
        guard let cgImage = try? await generator.image(at: .zero).image else { return nil }
        let image = UIImage(cgImage: cgImage)
        if let jpeg = image.jpegData(compressionQuality: 0.85) {
            try? FileManager.default.createDirectory(at: posterDir, withIntermediateDirectories: true)
            try? jpeg.write(to: posterURL, options: .atomic)
        }
        return image
    }

    func updateUIView(_ uiView: PlayerContainerView, context: Context) {
        uiView.playerLayer.player?.isMuted = isMuted
    }

    static func dismantleUIView(_ uiView: PlayerContainerView, coordinator: Coordinator) {
        coordinator.teardown()
        uiView.playerLayer.player?.pause()
        uiView.playerLayer.player = nil
    }

    final class PlayerContainerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
        private let posterImageView: UIImageView = {
            let iv = UIImageView()
            iv.contentMode = .scaleAspectFill
            iv.clipsToBounds = true
            iv.backgroundColor = .black
            return iv
        }()

        override init(frame: CGRect) {
            super.init(frame: frame)
            addSubview(posterImageView)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func layoutSubviews() {
            super.layoutSubviews()
            posterImageView.frame = bounds
        }

        func setPoster(_ image: UIImage?) {
            posterImageView.image = image
            posterImageView.isHidden = (image == nil)
            posterImageView.alpha = 1
        }

        func hidePoster() {
            guard !posterImageView.isHidden else { return }
            UIView.animate(withDuration: 0.14) {
                self.posterImageView.alpha = 0
            } completion: { _ in
                self.posterImageView.isHidden = true
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        private var observer: NSObjectProtocol?
        private var statusObservation: NSKeyValueObservation?
        private weak var player: AVPlayer?
        private weak var container: PlayerContainerView?
        private let onReady: () -> Void
        private let onEnded: () -> Void
        private var didSignalReady = false

        init(onReady: @escaping () -> Void, onEnded: @escaping () -> Void) {
            self.onReady = onReady
            self.onEnded = onEnded
        }

        private nonisolated static func observeReadyStatus(
            _ item: AVPlayerItem,
            coordinator: Coordinator
        ) -> NSKeyValueObservation {
            item.observe(\.status, options: [.initial, .new]) { [weak coordinator] observedItem, _ in
                let status = observedItem.status
                guard status == .readyToPlay || status == .failed else { return }
                Task { @MainActor [weak coordinator] in
                    guard let coordinator, !coordinator.didSignalReady else { return }
                    coordinator.didSignalReady = true
                    coordinator.container?.hidePoster()
                    coordinator.onReady()
                }
            }
        }

        func observe(item: AVPlayerItem, player: AVPlayer, container: PlayerContainerView) {
            self.player = player
            self.container = container
            statusObservation = Self.observeReadyStatus(item, coordinator: self)
            observer = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime,
                object: item,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.onEnded()
                }
            }
        }

        func teardown() {
            statusObservation?.invalidate()
            statusObservation = nil
            if let observer {
                NotificationCenter.default.removeObserver(observer)
                self.observer = nil
            }
            player?.pause()
            player = nil
        }
    }
}

// MARK: - Animated Image Player (GIF / APNG / WebP via ImageIO)

private struct SplashAnimatedImageRepresentable: UIViewRepresentable {
    let url: URL
    let filename: String
    let store: LaunchAnimationStore

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIImageView {
        let imageView = UIImageView()
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.backgroundColor = .clear
        imageView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        imageView.setContentHuggingPriority(.defaultLow, for: .vertical)
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        if let cached = store.cachedAnimatedImage(forFilename: filename) {
            imageView.image = cached
            return imageView
        }

        // Paint frame 0 immediately (<10ms) and decode remaining frames off MainActor within a safe RAM budget.
        let targetURL = url
        let key = filename
        context.coordinator.decodeTask = Task.detached(priority: .userInitiated) { [weak imageView, store] in
            if let first = Self.decodeFirstFrame(at: targetURL, maxPixelSize: 540), !Task.isCancelled {
                await MainActor.run {
                    if imageView?.image == nil {
                        imageView?.image = first
                    }
                }
            }
            guard let full = Self.decodeAnimatedImage(at: targetURL, maxPixelSize: 540) else { return }
            guard !Task.isCancelled else { return }
            await MainActor.run {
                store.storeCachedAnimatedImage(full, forFilename: key)
                imageView?.image = full
            }
        }
        return imageView
    }

    func updateUIView(_ uiView: UIImageView, context: Context) {}

    static func dismantleUIView(_ uiView: UIImageView, coordinator: Coordinator) {
        coordinator.decodeTask?.cancel()
        coordinator.decodeTask = nil
    }

    final class Coordinator {
        var decodeTask: Task<Void, Never>?
        deinit { decodeTask?.cancel() }
    }

    nonisolated static func decodeFirstFrame(at url: URL, maxPixelSize: CGFloat) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) > 0 else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }

    nonisolated static func decodeAnimatedImage(at url: URL, maxPixelSize: CGFloat) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { return nil }

        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ]

        if count == 1 {
            guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary) else { return nil }
            return UIImage(cgImage: cg)
        }

        // Use ceiling stride so frame count is strictly bounded (<= maxFrames) to prevent Jetsam OOM.
        let maxFrames = 30
        let strideStep = max(1, (count + maxFrames - 1) / maxFrames)
        var frames: [UIImage] = []
        var totalDuration: Double = 0

        for idx in Swift.stride(from: 0, to: count, by: strideStep) {
            guard let cg = CGImageSourceCreateThumbnailAtIndex(source, idx, thumbOpts as CFDictionary) else { continue }
            frames.append(UIImage(cgImage: cg))
            totalDuration += frameDelay(source: source, index: idx) * Double(strideStep)
        }
        guard !frames.isEmpty else { return nil }
        return UIImage.animatedImage(with: frames, duration: max(totalDuration, 0.4))
    }

    nonisolated private static func frameDelay(source: CGImageSource, index: Int) -> Double {
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] else {
            return 0.08
        }
        if let gif = props[kCGImagePropertyGIFDictionary] as? [CFString: Any] {
            if let unclamped = gif[kCGImagePropertyGIFUnclampedDelayTime] as? Double, unclamped > 0.01 {
                return unclamped
            }
            if let delay = gif[kCGImagePropertyGIFDelayTime] as? Double, delay > 0.01 {
                return delay
            }
        }
        if let png = props[kCGImagePropertyPNGDictionary] as? [CFString: Any] {
            if let delay = png[kCGImagePropertyAPNGDelayTime] as? Double, delay > 0.01 {
                return delay
            }
        }
        if let webp = props[kCGImagePropertyWebPDictionary] as? [CFString: Any] {
            if let delay = webp[kCGImagePropertyWebPDelayTime] as? Double, delay > 0.01 {
                return delay
            }
        }
        return 0.08
    }
}

// MARK: - Strictly Offline Sandboxed HTML / CSS / SVG Splash Renderer

// MARK: - Unified Offline HTML / CSS / WKWebView Sandbox

enum OfflineHTMLSandbox {
    @MainActor static var cachedRuleList: WKContentRuleList?
    private static let ruleIdentifier = "com.novelreader.offline.sandbox.v3"
    private static let rulesJSON = """
    [
      {"trigger":{"url-filter":"^http://.*"},"action":{"type":"block"}},
      {"trigger":{"url-filter":"^https://.*"},"action":{"type":"block"}},
      {"trigger":{"url-filter":"^ws://.*"},"action":{"type":"block"}},
      {"trigger":{"url-filter":"^wss://.*"},"action":{"type":"block"}},
      {"trigger":{"url-filter":"^ftp://.*"},"action":{"type":"block"}}
    ]
    """

    static let disableWebRTCScript = """
    (function(){
      try {
        Object.defineProperty(window, 'RTCPeerConnection', { value: undefined, configurable: false, writable: false });
        Object.defineProperty(window, 'webkitRTCPeerConnection', { value: undefined, configurable: false, writable: false });
      } catch (_) {
        window.RTCPeerConnection = undefined;
        window.webkitRTCPeerConnection = undefined;
      }
    })();
    """

    @MainActor
    static func ensureRuleList() async -> WKContentRuleList? {
        if let cached = cachedRuleList { return cached }
        guard let store = WKContentRuleListStore.default() else { return nil }
        if let existing = try? await store.contentRuleList(forIdentifier: ruleIdentifier) {
            cachedRuleList = existing
            return existing
        }
        if let compiled = try? await store.compileContentRuleList(
            forIdentifier: ruleIdentifier,
            encodedContentRuleList: rulesJSON
        ) {
            cachedRuleList = compiled
            return compiled
        }
        return nil
    }

    static func removeHTMLComments(from root: Node) {
        var queue: [Node] = [root]
        var comments: [Node] = []
        while let current = queue.popLast() {
            if current is Comment {
                comments.append(current)
            } else {
                queue.append(contentsOf: current.getChildNodes())
            }
        }
        for c in comments {
            try? c.remove()
        }
    }

    /// Loop-strips `</style`, `<style`, and `@import` until fixed point so nested payloads like `</sty</stylele>` never escape `<style>`.
    static func sanitizeCSS(_ css: String) -> String {
        var current = css
        for _ in 0..<16 {
            let next = current
                .replacingOccurrences(of: "</style", with: "", options: .caseInsensitive)
                .replacingOccurrences(of: "<style", with: "", options: .caseInsensitive)
                .replacingOccurrences(of: "@import", with: "/*blocked*/", options: .caseInsensitive)
            if next == current { break }
            current = next
        }
        return current
    }

    /// DOM-based sanitizer for zero-JS HTML fragments (preserves `{{token}}` placeholders and `data:image/` URIs).
    static func sanitizeStaticFragment(_ rawHTML: String) -> String {
        guard let doc = try? SwiftSoup.parseBodyFragment(rawHTML) else {
            return rawHTML
                .replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
        }
        removeHTMLComments(from: doc)
        _ = try? doc.select("script, noscript, iframe, object, embed, applet, frame, frameset, meta, link, base, form").remove()
        if let allElements = try? doc.getAllElements() {
            for el in allElements.array() {
                guard let attrs = el.getAttributes() else { continue }
                var toRemove: [String] = []
                for attr in attrs {
                    let key = attr.getKey().lowercased()
                    let val = attr.getValue().trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if key.hasPrefix("on") || key == "srcdoc" || key == "ping" {
                        toRemove.append(attr.getKey())
                    } else if ["src", "href", "xlink:href", "action", "formaction", "poster", "background"].contains(key) {
                        if val.hasPrefix("javascript:")
                            || val.hasPrefix("vbscript:")
                            || val.hasPrefix("http://")
                            || val.hasPrefix("https://")
                            || val.hasPrefix("ws://")
                            || val.hasPrefix("wss://")
                            || val.hasPrefix("ftp://")
                            || val.hasPrefix("file://")
                            || val.hasPrefix("//") {
                            toRemove.append(attr.getKey())
                        } else if val.hasPrefix("data:") && !val.hasPrefix("data:image/") {
                            toRemove.append(attr.getKey())
                        }
                    }
                }
                for k in toRemove {
                    _ = try? el.removeAttr(k)
                }
            }
        }
        return (try? doc.body()?.html()) ?? ""
    }
}

struct SplashHTMLSandboxRepresentable: UIViewRepresentable {
    let rawHTML: String
    let palette: AppSkinPalette
    let isDark: Bool
    var onReady: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(onReady: onReady)
    }

    func makeUIView(context: Context) -> WKWebView {
        let backdrop = Self.extractBackdropColor(from: rawHTML, palette: palette, isDark: isDark)
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = .all
        config.userContentController.addUserScript(
            WKUserScript(source: OfflineHTMLSandbox.disableWebRTCScript, injectionTime: .atDocumentStart, forMainFrameOnly: false)
        )
        if let cached = OfflineHTMLSandbox.cachedRuleList {
            config.userContentController.add(cached)
        }
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = backdrop
        webView.underPageBackgroundColor = backdrop
        webView.alpha = 0
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.automaticallyAdjustsScrollIndicatorInsets = false
        webView.isUserInteractionEnabled = false
        context.coordinator.attach(webView: webView)

        let wrapped = Self.buildSandboxedDocument(rawHTML: rawHTML, palette: palette, isDark: isDark)
        if OfflineHTMLSandbox.cachedRuleList != nil {
            webView.loadHTMLString(wrapped, baseURL: nil)
        } else {
            Task { @MainActor in
                if let ruleList = await OfflineHTMLSandbox.ensureRuleList() {
                    webView.configuration.userContentController.add(ruleList)
                }
                webView.loadHTMLString(wrapped, baseURL: nil)
            }
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    /// Extracts an explicit CSS background color from `html`/`body` (or first `background` declaration)
    /// so frame 0 behind `WKWebView` matches dark or themed HTML splashes without a white/cream flash.
    static func extractBackdropColor(from rawHTML: String, palette: AppSkinPalette, isDark: Bool) -> UIColor {
        let trait = UITraitCollection(userInterfaceStyle: isDark ? .dark : .light)
        let fallback = UIColor(palette.canvasTop).resolvedColor(with: trait)
        let bgHex = fallback.hexString
        let accentHex = UIColor(palette.accent).resolvedColor(with: trait).hexString
        let inkHex = UIColor(palette.inkPrimary).resolvedColor(with: trait).hexString
        let secHex = UIColor(palette.inkSecondary).resolvedColor(with: trait).hexString

        let resolved = rawHTML
            .replacingOccurrences(of: "{{bg}}", with: bgHex)
            .replacingOccurrences(of: "{{accent}}", with: accentHex)
            .replacingOccurrences(of: "{{ink}}", with: inkHex)
            .replacingOccurrences(of: "{{inkSecondary}}", with: secHex)

        let patterns = [
            #"(?:^|[}\s,])(?:html\s*,\s*body|body|html)\s*\{([^}]*)\}"#,
            #"<body\b[^>]*style\s*=\s*["']([^"']*)["']"#,
            #"background(?:-color)?\s*:\s*([^;}\n]+)"#
        ]
        let ns = resolved as NSString
        let fullRange = NSRange(location: 0, length: ns.length)

        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .anchorsMatchLines]) else {
                continue
            }
            let matches = regex.matches(in: resolved, options: [], range: fullRange)
            for match in matches {
                guard match.numberOfRanges > 1 else { continue }
                let block = ns.substring(with: match.range(at: 1))
                if let bgMatch = firstBackgroundDeclarationColor(in: block) {
                    return bgMatch
                }
            }
        }
        return fallback
    }

    private static func firstBackgroundDeclarationColor(in cssText: String) -> UIColor? {
        let ns = cssText as NSString
        let range = NSRange(location: 0, length: ns.length)
        let bgRegex = try? NSRegularExpression(
            pattern: #"background(?:-color)?\s*:\s*([^;}\n]+)"#,
            options: [.caseInsensitive]
        )
        let candidateValues: [String]
        if let matches = bgRegex?.matches(in: cssText, options: [], range: range), !matches.isEmpty {
            candidateValues = matches.compactMap { m in
                m.numberOfRanges > 1 ? ns.substring(with: m.range(at: 1)) : nil
            }
        } else {
            candidateValues = [cssText]
        }

        for value in candidateValues {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if trimmed == "transparent" || trimmed == "none" { continue }
            if let color = parseFirstCSSColor(in: value) {
                return color
            }
        }
        return nil
    }

    private static func parseFirstCSSColor(in value: String) -> UIColor? {
        let ns = value as NSString
        let range = NSRange(location: 0, length: ns.length)

        if let hexRegex = try? NSRegularExpression(pattern: #"#([0-9a-fA-F]{8}|[0-9a-fA-F]{6}|[0-9a-fA-F]{3})\b"#),
           let match = hexRegex.firstMatch(in: value, options: [], range: range),
           match.numberOfRanges > 1 {
            let hex = ns.substring(with: match.range(at: 1))
            if let color = uiColorFromHex(hex) {
                return color
            }
        }

        if let rgbRegex = try? NSRegularExpression(
            pattern: #"rgba?\(\s*(\d{1,3})\s*,\s*(\d{1,3})\s*,\s*(\d{1,3})(?:\s*,\s*([0-9.]+))?\s*\)"#,
            options: [.caseInsensitive]
        ),
           let match = rgbRegex.firstMatch(in: value, options: [], range: range),
           match.numberOfRanges >= 4 {
            let r = CGFloat(min(255, Int(ns.substring(with: match.range(at: 1))) ?? 0)) / 255.0
            let g = CGFloat(min(255, Int(ns.substring(with: match.range(at: 2))) ?? 0)) / 255.0
            let b = CGFloat(min(255, Int(ns.substring(with: match.range(at: 3))) ?? 0)) / 255.0
            var a: CGFloat = 1.0
            if match.numberOfRanges > 4, match.range(at: 4).location != NSNotFound,
               let parsedAlpha = Double(ns.substring(with: match.range(at: 4))) {
                a = CGFloat(min(max(parsedAlpha, 0), 1))
            }
            if a >= 0.5 {
                return UIColor(red: r, green: g, blue: b, alpha: 1.0)
            }
        }
        return nil
    }

    private static func uiColorFromHex(_ raw: String) -> UIColor? {
        let hex: String
        if raw.count == 3 {
            hex = raw.map { "\($0)\($0)" }.joined()
        } else {
            hex = raw
        }
        var value: UInt64 = 0
        guard Scanner(string: hex).scanHexInt64(&value) else { return nil }
        if hex.count == 6 {
            return UIColor(
                red: CGFloat((value >> 16) & 0xFF) / 255.0,
                green: CGFloat((value >> 8) & 0xFF) / 255.0,
                blue: CGFloat(value & 0xFF) / 255.0,
                alpha: 1.0
            )
        }
        if hex.count == 8 {
            let alpha = CGFloat(value & 0xFF) / 255.0
            guard alpha >= 0.5 else { return nil }
            return UIColor(
                red: CGFloat((value >> 24) & 0xFF) / 255.0,
                green: CGFloat((value >> 16) & 0xFF) / 255.0,
                blue: CGFloat((value >> 8) & 0xFF) / 255.0,
                alpha: 1.0
            )
        }
        return nil
    }

    static func buildSandboxedDocument(rawHTML: String, palette: AppSkinPalette, isDark: Bool) -> String {
        let trait = UITraitCollection(userInterfaceStyle: isDark ? .dark : .light)
        let accentHex = UIColor(palette.accent).resolvedColor(with: trait).hexString
        let bgHex = UIColor(palette.canvasTop).resolvedColor(with: trait).hexString
        let inkHex = UIColor(palette.inkPrimary).resolvedColor(with: trait).hexString
        let secHex = UIColor(palette.inkSecondary).resolvedColor(with: trait).hexString

        let resolvedBody = rawHTML
            .replacingOccurrences(of: "{{accent}}", with: accentHex)
            .replacingOccurrences(of: "{{bg}}", with: bgHex)
            .replacingOccurrences(of: "{{ink}}", with: inkHex)
            .replacingOccurrences(of: "{{inkSecondary}}", with: secHex)
            .replacingOccurrences(of: "{{appName}}", with: "观页")

        let injectedHeadTags = """
          <meta charset="utf-8">
          <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no,viewport-fit=cover">
          <meta http-equiv="Content-Security-Policy" content="default-src 'none'; connect-src 'none'; form-action 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:; script-src 'unsafe-inline';">
          <style>
            :root {
              --accent: \(accentHex);
              --bg: \(bgHex);
              --ink: \(inkHex);
              --ink-secondary: \(secHex);
            }
            html, body {
              margin: 0; padding: 0; width: 100%; height: 100%;
              min-height: 100vh; min-height: 100dvh;
              overflow: hidden; background: transparent;
            }
          </style>
        """

        // Full HTML documents from third-party/AI splash bundles often include their own
        // `<meta name="viewport">` without `viewport-fit=cover`. Inject into `<head>` cleanly
        // instead of nesting `<html>` inside `<body>`, so the animation fills under status bar & home indicator.
        let strippedForDetection = resolvedBody.replacingOccurrences(
            of: #"(?s)<!--.*?-->"#,
            with: "",
            options: .regularExpression
        )
        if strippedForDetection.range(of: #"(?i)<\s*(?:!doctype|html|head)\b"#, options: .regularExpression) != nil {
            // Parse with HTML5 DOM parser and strip comments so tricks like `<!-- <head> -->` or `<title><head></title>` cannot trap CSP.
            if let parsed = try? SwiftSoup.parse(resolvedBody) {
                OfflineHTMLSandbox.removeHTMLComments(from: parsed)
                _ = try? parsed.select("base, link").remove()
                if let metas = try? parsed.select("meta") {
                    for meta in metas.array() {
                        let httpEquiv = ((try? meta.attr("http-equiv")) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                        let nameAttr = ((try? meta.attr("name")) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                        if httpEquiv == "content-security-policy" || httpEquiv == "refresh" || nameAttr == "viewport" {
                            try? meta.remove()
                        }
                    }
                }
                if let head = parsed.head() {
                    _ = try? head.prepend(injectedHeadTags)
                    if let html = try? parsed.outerHtml() {
                        return "<!doctype html>\n" + html
                    }
                }
            }
        }

        let cleanFragment = strippedForDetection

        return """
        <!doctype html>
        <html lang="zh-CN">
        <head>
        \(injectedHeadTags)
        </head>
        <body>
        \(cleanFragment)
        </body>
        </html>
        """
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        private let onReady: (() -> Void)?
        private weak var webView: WKWebView?
        private var revealFallbackTask: Task<Void, Never>?
        private var didSignalReady = false

        init(onReady: (() -> Void)?) {
            self.onReady = onReady
        }

        deinit {
            revealFallbackTask?.cancel()
        }

        func attach(webView: WKWebView) {
            self.webView = webView
            revealFallbackTask?.cancel()
            revealFallbackTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(260))
                guard let self, !Task.isCancelled else { return }
                self.revealWebViewIfNeeded()
            }
        }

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

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            signalReadyOnce()
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            signalReadyOnce()
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            signalReadyOnce()
        }

        private func revealWebViewIfNeeded() {
            guard let webView, webView.alpha < 1 else { return }
            UIView.animate(withDuration: 0.14) {
                webView.alpha = 1
            }
        }

        private func signalReadyOnce() {
            revealFallbackTask?.cancel()
            revealWebViewIfNeeded()
            guard !didSignalReady else { return }
            didSignalReady = true
            onReady?()
        }
    }
}
