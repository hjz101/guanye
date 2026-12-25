import SwiftUI
import UIKit
import WebKit

// MARK: - Unified Custom / Third-Party Widget Renderer

struct JournalWidgetCardView: View {
    let definition: JournalWidgetDefinition
    let size: JournalWidgetSize
    let snapshot: JournalStatsSnapshot
    let recentBooks: [Book]
    let palette: AppSkinPalette
    var customTitleOverride: String? = nil

    @Environment(\.colorScheme) private var colorScheme

    private var resolvedAccent: Color {
        if let hex = definition.accentHex, let ui = UIColor(hexString: hex) {
            return Color(uiColor: ui)
        }
        return palette.accent
    }

    private var resolvedTintOverride: Color? {
        guard let hex = definition.backgroundHex, let ui = UIColor(hexString: hex) else {
            return nil
        }
        return Color(uiColor: ui).opacity(definition.useLiquidGlass ? 0.24 : 1.0)
    }

    var body: some View {
        let resolvedSize = definition.normalizedSize(size)
        Group {
            switch definition.engine {
            case .declarative:
                DeclarativeJournalWidgetView(
                    definition: definition,
                    size: resolvedSize,
                    snapshot: snapshot,
                    recentBooks: recentBooks,
                    palette: palette,
                    accent: resolvedAccent,
                    titleOverride: customTitleOverride
                )
            case .html:
                SandboxedHTMLWidgetView(
                    definition: definition,
                    size: resolvedSize,
                    snapshot: snapshot,
                    palette: palette,
                    accent: resolvedAccent,
                    isDark: colorScheme == .dark
                )
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: resolvedSize.preferredHeight)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .background {
            if !definition.useLiquidGlass, let hex = definition.backgroundHex, let ui = UIColor(hexString: hex) {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color(uiColor: ui))
            }
        }
        .modifier(JournalWidgetSurfaceModifier(
            useLiquidGlass: definition.useLiquidGlass,
            palette: palette,
            tintOverride: resolvedTintOverride
        ))
    }
}

private struct JournalWidgetSurfaceModifier: ViewModifier {
    let useLiquidGlass: Bool
    let palette: AppSkinPalette
    let tintOverride: Color?

    func body(content: Content) -> some View {
        if useLiquidGlass {
            content.liquidGlassSurface(
                palette,
                in: RoundedRectangle(cornerRadius: 22, style: .continuous),
                tintOverride: tintOverride
            )
        } else {
            content.overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(palette.cardBorder, lineWidth: max(0.8, palette.cardBorderWidth))
            )
        }
    }
}

// MARK: - Engine 1: Native SwiftUI Declarative Renderer

struct DeclarativeJournalWidgetView: View {
    let definition: JournalWidgetDefinition
    let size: JournalWidgetSize
    let snapshot: JournalStatsSnapshot
    let recentBooks: [Book]
    let palette: AppSkinPalette
    let accent: Color
    var titleOverride: String? = nil

    private var displayTitle: String {
        titleOverride ?? definition.name
    }

    var body: some View {
        VStack(alignment: .leading, spacing: size == .small ? 8 : 10) {
            HStack(spacing: 6) {
                Text(displayTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if size != .small, !definition.author.isEmpty, definition.author != "我" {
                    Text(definition.author)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                }
            }

            switch size {
            case .small:
                smallLayout
            case .medium:
                mediumLayout
            case .large:
                largeLayout
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private var smallLayout: some View {
        let blocks = Array(definition.blocks.prefix(2))
        if let first = blocks.first {
            blockView(first, compact: true)
            if blocks.count > 1 {
                Spacer(minLength: 0)
                blockView(blocks[1], compact: true)
            } else {
                Spacer(minLength: 0)
            }
        } else {
            Spacer()
            Text("空组件")
                .font(.caption)
                .foregroundStyle(palette.inkMuted)
            Spacer()
        }
    }

    @ViewBuilder
    private var mediumLayout: some View {
        let blocks = Array(definition.blocks.prefix(3))
        if blocks.isEmpty {
            Spacer()
            Text("空组件")
                .font(.caption)
                .foregroundStyle(palette.inkMuted)
            Spacer()
        } else if blocks.count == 1, let first = blocks.first {
            blockView(first, compact: false)
            Spacer(minLength: 0)
        } else if blocks.count == 2 {
            HStack(alignment: .center, spacing: 12) {
                blockView(blocks[0], compact: false)
                    .frame(maxWidth: .infinity, alignment: .leading)
                blockView(blocks[1], compact: false)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Spacer(minLength: 0)
        } else if blocks.count >= 3 {
            HStack(alignment: .center, spacing: 12) {
                blockView(blocks[0], compact: true)
                VStack(alignment: .leading, spacing: 6) {
                    blockView(blocks[1], compact: true)
                    blockView(blocks[2], compact: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private var largeLayout: some View {
        let blocks = Array(definition.blocks.prefix(5))
        VStack(alignment: .leading, spacing: 10) {
            ForEach(blocks) { block in
                blockView(block, compact: false)
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func blockView(_ block: JournalDeclarativeBlock, compact: Bool) -> some View {
        switch block.kind {
        case .metric:
            let field = block.field ?? .todayMinutes
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: block.icon ?? field.defaultIcon)
                    .font(.system(size: compact ? 12 : 14, weight: .semibold))
                    .foregroundStyle(accent)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(snapshot.valueString(for: field))
                            .font(.system(size: compact ? 20 : 26, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(palette.inkPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        if !field.unit.isEmpty {
                            Text(field.unit)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(palette.inkMuted)
                        }
                    }
                    Text(block.title ?? field.displayName)
                        .font(.caption2)
                        .foregroundStyle(palette.inkSecondary)
                        .lineLimit(1)
                }
            }

        case .progressRing:
            let ringSize: CGFloat = compact ? 58 : 74
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .stroke(accent.opacity(0.16), lineWidth: compact ? 6 : 8)
                    Circle()
                        .trim(from: 0, to: snapshot.goalProgressRatio)
                        .stroke(accent, style: StrokeStyle(lineWidth: compact ? 6 : 8, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(snapshot.goalProgressPercent)%")
                        .font(.system(size: compact ? 12 : 15, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(palette.inkPrimary)
                }
                .frame(width: ringSize, height: ringSize)

                if !compact {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(block.title ?? "今日目标")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                        Text("\(snapshot.todayMinutes) / \(snapshot.goalMinutes) 分钟")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(palette.inkSecondary)
                    }
                }
            }

        case .progressBar:
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(block.title ?? "目标完成度")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(palette.inkSecondary)
                    Spacer()
                    Text("\(snapshot.goalProgressPercent)%")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(accent)
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(accent.opacity(0.15))
                        Capsule()
                            .fill(accent)
                            .frame(width: max(6, geo.size.width * snapshot.goalProgressRatio))
                    }
                }
                .frame(height: 7)
            }

        case .sparkline:
            let values = snapshot.weekDays.isEmpty ? [0, 0, 0, 0, 0, 0, 0] : Array(snapshot.weekDays.suffix(7))
            let maxVal = max(1, values.max() ?? 1)
            VStack(alignment: .leading, spacing: 4) {
                if let title = block.title, !title.isEmpty {
                    Text(title)
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
                HStack(alignment: .bottom, spacing: 5) {
                    ForEach(Array(values.enumerated()), id: \.offset) { idx, mins in
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(idx == values.count - 1 ? accent : accent.opacity(0.32))
                            .frame(maxWidth: .infinity)
                            .frame(height: max(4, CGFloat(mins) / CGFloat(maxVal) * (compact ? 28 : 42)))
                    }
                }
                .frame(height: compact ? 30 : 44, alignment: .bottom)
            }

        case .miniHeatmap:
            let levels = snapshot.heatmapLevels.isEmpty ? Array(repeating: 0, count: 28) : Array(snapshot.heatmapLevels.suffix(28))
            let cols = Array(repeating: GridItem(.flexible(), spacing: 3), count: 7)
            VStack(alignment: .leading, spacing: 4) {
                if let title = block.title, !title.isEmpty {
                    Text(title)
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
                LazyVGrid(columns: cols, spacing: 3) {
                    ForEach(Array(levels.enumerated()), id: \.offset) { _, level in
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(level == 0 ? palette.inkPrimary.opacity(0.08) : accent.opacity(0.24 + Double(min(level, 4)) * 0.19))
                            .aspectRatio(1, contentMode: .fit)
                    }
                }
            }

        case .bookCovers:
            let shown = Array(recentBooks.prefix(compact ? 2 : 3))
            if shown.isEmpty {
                Text("暂无在读书目")
                    .font(.caption)
                    .foregroundStyle(palette.inkMuted)
            } else {
                HStack(spacing: 8) {
                    ForEach(shown) { book in
                        HardcoverBookView(book: book, showBellyBand: false, cornerRadius: 6)
                            .frame(width: compact ? 32 : 42, height: compact ? 44 : 58)
                    }
                    if !compact, let first = shown.first {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(first.title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                                .lineLimit(2)
                            Text("共 \(snapshot.booksCount) 本藏书")
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }

        case .quote:
            Text("“\(snapshot.valueString(for: .latestQuote))”")
                .font(.bookSerif(size: compact ? 12.5 : 14, weight: .regular))
                .foregroundStyle(palette.inkPrimary)
                .lineLimit(compact ? 3 : 4)
                .fixedSize(horizontal: false, vertical: true)

        case .text:
            let rendered = snapshot.interpolatePlain(block.text ?? block.title ?? "")
            Text(rendered)
                .font(compact ? .caption : .subheadline)
                .foregroundStyle(palette.inkSecondary)
                .lineLimit(compact ? 2 : 4)
        }
    }
}

// MARK: - Engine 2: Strictly Sandboxed Offline HTML/CSS Snapshot Renderer

struct SandboxedHTMLWidgetView: View {
    let definition: JournalWidgetDefinition
    let size: JournalWidgetSize
    let snapshot: JournalStatsSnapshot
    let palette: AppSkinPalette
    let accent: Color
    let isDark: Bool

    @State private var renderedImage: UIImage?
    @State private var renderFailed = false
    @State private var retryNonce = 0

    var body: some View {
        GeometryReader { geo in
            let targetSize = CGSize(
                width: max(120, floor(geo.size.width)),
                height: max(100, floor(geo.size.height))
            )
            let renderKey = HTMLWidgetSnapshotEngine.RenderRequest(
                widgetID: definition.id,
                htmlTemplate: definition.htmlTemplate ?? "",
                cssTemplate: definition.cssTemplate ?? "",
                snapshot: snapshot,
                size: targetSize,
                isDark: isDark,
                accentHex: resolvedHex(accent),
                inkHex: resolvedHex(palette.inkPrimary),
                inkSecondaryHex: resolvedHex(palette.inkSecondary),
                borderHex: resolvedHex(palette.cardBorder),
                scale: UITraitCollection.current.displayScale
            )
            let taskID = "\(renderKey.cacheKey)#\(retryNonce)"

            ZStack {
                if let renderedImage {
                    Image(uiImage: renderedImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: geo.size.width, height: geo.size.height)
                } else if renderFailed {
                    VStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(palette.inkMuted)
                        Text(definition.name)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.inkSecondary)
                            .lineLimit(1)
                        Button {
                            renderFailed = false
                            retryNonce += 1
                        } label: {
                            Label("重试加载", systemImage: "arrow.clockwise")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(accent)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(accent.opacity(0.14), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(12)
                } else {
                    ProgressView()
                        .tint(accent)
                        .scaleEffect(0.8)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .task(id: taskID) {
                renderFailed = false
                if let cached = HTMLWidgetSnapshotEngine.shared.cachedImage(for: renderKey.cacheKey) {
                    renderedImage = cached
                    return
                }
                let image = await HTMLWidgetSnapshotEngine.shared.render(renderKey)
                guard !Task.isCancelled else { return }
                renderedImage = image
                renderFailed = (image == nil)
            }
        }
    }

    private func resolvedHex(_ color: Color) -> String {
        let trait = UITraitCollection(userInterfaceStyle: isDark ? .dark : .light)
        return UIColor(color).resolvedColor(with: trait).hexString
    }
}

/// Shared single-instance offscreen WKWebView renderer with strict network & JS blocking
/// and NSCache-backed snapshots so 10+ third-party HTML/CSS widgets scroll at 120fps.
///
/// Key iOS WebKit requirement: `WKWebView` MUST live inside an active `UIWindow` hierarchy
/// (invisible via low alpha, behind the root view) so CoreAnimation composites tiles and
/// `takeSnapshot` completes reliably instead of hanging indefinitely on a windowless view.
@MainActor
final class HTMLWidgetSnapshotEngine: NSObject, WKNavigationDelegate {
    static let shared = HTMLWidgetSnapshotEngine()

    struct RenderRequest: Sendable {
        let widgetID: String
        let htmlTemplate: String
        let cssTemplate: String
        let snapshot: JournalStatsSnapshot
        let size: CGSize
        let isDark: Bool
        let accentHex: String
        let inkHex: String
        let inkSecondaryHex: String
        let borderHex: String
        let scale: CGFloat

        var cacheKey: String {
            "\(widgetID)|\(Int(size.width))x\(Int(size.height))|\(isDark ? 1 : 0)|\(accentHex)|\(inkHex)|\(snapshot.dataHash)|\(htmlTemplate.hashValue)|\(cssTemplate.hashValue)"
        }
    }

    private final class SendableImageCacheBox: @unchecked Sendable {
        let storage: NSCache<NSString, UIImage>
        init(_ storage: NSCache<NSString, UIImage>) {
            self.storage = storage
        }
    }

    private let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 24
        c.totalCostLimit = 24 * 1024 * 1024
        let box = SendableImageCacheBox(c)
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { _ in
            box.storage.removeAllObjects()
        }
        NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: nil
        ) { _ in
            box.storage.removeAllObjects()
        }
        return c
    }()

    private static func imageByteCost(_ image: UIImage) -> Int {
        if let cg = image.cgImage {
            return max(1, cg.bytesPerRow * cg.height)
        }
        let w = Int(image.size.width * image.scale)
        let h = Int(image.size.height * image.scale)
        return max(1, w * h * 4)
    }

    private var webView: WKWebView?
    private var hostContainer: UIView?
    private var fallbackWindow: UIWindow?
    private var offlineRuleList: WKContentRuleList?
    private var activeNavigationContinuation: CheckedContinuation<Bool, Never>?
    private var queueTail: Task<Void, Never>?

    private override init() {
        super.init()
    }

    func cachedImage(for key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    func invalidateAll() {
        cache.removeAllObjects()
    }

    func render(_ request: RenderRequest) async -> UIImage? {
        if let hit = cachedImage(for: request.cacheKey) {
            return hit
        }

        // Serialize offscreen WKWebView snapshots cleanly without spawning multiple WebContent processes.
        // Check cancellation once our turn arrives so stale layout passes don't clog the queue.
        let previous = queueTail
        let task = Task<UIImage?, Never> { @MainActor in
            await previous?.value
            if Task.isCancelled { return nil }
            if let hit = self.cachedImage(for: request.cacheKey) {
                return hit
            }
            let image = await self.performRender(request)
            if let image {
                self.cache.setObject(image, forKey: request.cacheKey as NSString, cost: Self.imageByteCost(image))
            }
            return image
        }
        queueTail = Task { _ = await task.value }
        return await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    /// Renders a self-contained sandboxed HTML document (e.g. a custom Monthly Report poster)
    /// into a crisp Retina UIImage, auto-sizing its height from WebKit's native scrollView contentSize.
    func renderFullHTMLDocument(
        cacheKey: String,
        document: String,
        width: CGFloat = 390,
        minHeight: CGFloat = 480,
        maxHeight: CGFloat = 1500,
        isDark: Bool
    ) async -> UIImage? {
        if let hit = cachedImage(for: cacheKey) {
            return hit
        }

        let previous = queueTail
        let task = Task<UIImage?, Never> { @MainActor in
            await previous?.value
            if Task.isCancelled { return nil }
            if let hit = self.cachedImage(for: cacheKey) {
                return hit
            }
            let image = await self.performFullDocumentRender(
                document: document,
                width: width,
                minHeight: minHeight,
                maxHeight: maxHeight,
                isDark: isDark
            )
            if let image {
                self.cache.setObject(image, forKey: cacheKey as NSString, cost: Self.imageByteCost(image))
            }
            return image
        }
        queueTail = Task { _ = await task.value }
        return await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private func performFullDocumentRender(
        document: String,
        width: CGFloat,
        minHeight: CGFloat,
        maxHeight: CGFloat,
        isDark: Bool
    ) async -> UIImage? {
        let wv = await ensureWebView()
        wv.overrideUserInterfaceStyle = isDark ? .dark : .light
        wv.frame = CGRect(x: 0, y: 0, width: width, height: minHeight)
        wv.scrollView.contentInsetAdjustmentBehavior = .never
        wv.scrollView.contentInset = .zero
        wv.scrollView.scrollIndicatorInsets = .zero
        wv.scrollView.contentOffset = .zero
        let safeTop = max(hostContainer?.superview?.safeAreaInsets.top ?? 0, 88)
        hostContainer?.frame = CGRect(x: 0, y: safeTop, width: max(width, 420), height: maxHeight)
        wv.setNeedsLayout()
        wv.layoutIfNeeded()

        var loadTimeoutTask: Task<Void, Never>?
        let loaded = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            self.activeNavigationContinuation?.resume(returning: false)
            self.activeNavigationContinuation = continuation
            loadTimeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled, let self, let pending = self.activeNavigationContinuation else { return }
                self.activeNavigationContinuation = nil
                self.resetWebView()
                pending.resume(returning: false)
            }
            wv.loadHTMLString(document, baseURL: nil)
        }
        loadTimeoutTask?.cancel()
        guard loaded else { return nil }

        // Allow layout pass so CSS grid/flex/SVG settle before reading natural document height.
        try? await Task.sleep(for: .milliseconds(80))
        wv.layoutIfNeeded()

        let rawHeight = wv.scrollView.contentSize.height
        let finalHeight = min(maxHeight, max(minHeight, ceil(rawHeight > 40 ? rawHeight : 680)))
        let finalSize = CGSize(width: width, height: finalHeight)
        wv.frame = CGRect(origin: .zero, size: finalSize)
        wv.scrollView.contentOffset = .zero
        wv.layoutIfNeeded()
        try? await Task.sleep(for: .milliseconds(50))

        if let snap = await captureSnapshot(from: wv, size: finalSize, afterScreenUpdates: true, timeoutSeconds: 4.0) {
            return snap
        }
        if let snap = await captureSnapshot(from: wv, size: finalSize, afterScreenUpdates: false, timeoutSeconds: 2.5) {
            return snap
        }
        resetWebView()
        return nil
    }

    private func ensureWebView() async -> WKWebView {
        if let existing = webView {
            attachToHostWindowIfNeeded(existing)
            return existing
        }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        // Strictly disable JavaScript in third-party HTML/CSS widgets
        config.defaultWebpagePreferences.allowsContentJavaScript = false

        // Strictly block all outbound network protocols at WebKit content-rule level (valid WebKit regex without `|`)
        if offlineRuleList == nil {
            let identifier = "guanye.journalWidget.offlineSandbox.v2"
            let rulesJSON = """
            [
              { "trigger": { "url-filter": "^http://.*" }, "action": { "type": "block" } },
              { "trigger": { "url-filter": "^https://.*" }, "action": { "type": "block" } },
              { "trigger": { "url-filter": "^ws://.*" }, "action": { "type": "block" } },
              { "trigger": { "url-filter": "^wss://.*" }, "action": { "type": "block" } },
              { "trigger": { "url-filter": "^ftp://.*" }, "action": { "type": "block" } }
            ]
            """
            if let existing = try? await WKContentRuleListStore.default().contentRuleList(forIdentifier: identifier) {
                offlineRuleList = existing
            } else if let compiled = try? await WKContentRuleListStore.default().compileContentRuleList(
                forIdentifier: identifier,
                encodedContentRuleList: rulesJSON
            ) {
                offlineRuleList = compiled
            }
        }
        if let list = offlineRuleList {
            config.userContentController.add(list)
        }

        let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 164), configuration: config)
        wv.isOpaque = false
        wv.backgroundColor = .clear
        wv.insetsLayoutMarginsFromSafeArea = false
        wv.scrollView.backgroundColor = .clear
        wv.scrollView.isScrollEnabled = false
        wv.scrollView.contentInsetAdjustmentBehavior = .never
        wv.scrollView.automaticallyAdjustsScrollIndicatorInsets = false
        wv.scrollView.contentInset = .zero
        wv.scrollView.scrollIndicatorInsets = .zero
        wv.scrollView.contentOffset = .zero
        wv.isUserInteractionEnabled = false
        wv.navigationDelegate = self
        self.webView = wv
        attachToHostWindowIfNeeded(wv)
        return wv
    }

    /// Mounts the offscreen `WKWebView` behind the active key window with non-zero alpha (0.01) so
    /// WebKit keeps its tile compositor active instead of stalling `takeSnapshot` on a detached view.
    private func attachToHostWindowIfNeeded(_ wv: WKWebView) {
        let activeWindow: UIWindow? = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: { $0.isKeyWindow })
            ?? UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows)
                .first

        let targetWindow: UIWindow
        if let activeWindow {
            targetWindow = activeWindow
        } else {
            let win = fallbackWindow ?? {
                let w = UIWindow(frame: CGRect(x: 0, y: 0, width: 420, height: 420))
                w.windowLevel = .normal - 100
                w.isHidden = false
                w.alpha = 0.01
                w.isUserInteractionEnabled = false
                return w
            }()
            fallbackWindow = win
            targetWindow = win
        }

        let container: UIView
        let safeTop = max(targetWindow.safeAreaInsets.top, 88)
        if let existing = hostContainer {
            container = existing
        } else {
            // Place below top safe area so WebKit never inherits Dynamic Island / status-bar safeAreaInsets.
            let view = UIView(frame: CGRect(x: 0, y: safeTop, width: 420, height: 420))
            view.backgroundColor = .clear
            view.alpha = 0.01
            view.isUserInteractionEnabled = false
            view.accessibilityElementsHidden = true
            view.insetsLayoutMarginsFromSafeArea = false
            view.clipsToBounds = false
            hostContainer = view
            container = view
        }

        if container.superview !== targetWindow {
            container.removeFromSuperview()
            targetWindow.insertSubview(container, at: 0)
        }
        if container.frame.origin.y < safeTop {
            container.frame.origin.y = safeTop
        }
        if wv.superview !== container {
            wv.removeFromSuperview()
            container.addSubview(wv)
        }
    }

    private func resetWebView() {
        webView?.navigationDelegate = nil
        webView?.removeFromSuperview()
        webView = nil
    }

    private func performRender(_ request: RenderRequest) async -> UIImage? {
        let wv = await ensureWebView()
        wv.overrideUserInterfaceStyle = request.isDark ? .dark : .light
        wv.frame = CGRect(origin: .zero, size: request.size)
        wv.scrollView.contentInsetAdjustmentBehavior = .never
        wv.scrollView.contentInset = .zero
        wv.scrollView.scrollIndicatorInsets = .zero
        wv.scrollView.contentOffset = .zero
        let safeTop = max(hostContainer?.superview?.safeAreaInsets.top ?? 0, 88)
        hostContainer?.frame = CGRect(x: 0, y: safeTop, width: max(request.size.width, 420), height: max(request.size.height, 420))
        wv.setNeedsLayout()
        wv.layoutIfNeeded()

        let document = Self.buildSandboxedDocument(for: request)
        var loadTimeoutTask: Task<Void, Never>?
        let loaded = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            self.activeNavigationContinuation?.resume(returning: false)
            self.activeNavigationContinuation = continuation
            loadTimeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled, let self, let pending = self.activeNavigationContinuation else { return }
                self.activeNavigationContinuation = nil
                self.resetWebView()
                pending.resume(returning: false)
            }
            wv.loadHTMLString(document, baseURL: nil)
        }
        loadTimeoutTask?.cancel()
        guard loaded else { return nil }

        // Allow one layout & paint pass so CSS flex/grid & SVG finish rendering
        try? await Task.sleep(for: .milliseconds(50))
        wv.scrollView.contentInset = .zero
        wv.scrollView.contentOffset = .zero
        wv.layoutIfNeeded()

        if let snap = await captureSnapshot(from: wv, size: request.size, afterScreenUpdates: true, timeoutSeconds: 3.5) {
            return snap
        }
        // Fallback pass without waiting for another display sync, then recycle WebView if still stuck
        if let snap = await captureSnapshot(from: wv, size: request.size, afterScreenUpdates: false, timeoutSeconds: 2.0) {
            return snap
        }
        resetWebView()
        return nil
    }

    private func captureSnapshot(
        from webView: WKWebView,
        size: CGSize,
        afterScreenUpdates: Bool,
        timeoutSeconds: Double
    ) async -> UIImage? {
        let snapConfig = WKSnapshotConfiguration()
        snapConfig.rect = CGRect(origin: .zero, size: size)
        snapConfig.snapshotWidth = NSNumber(value: Double(size.width))
        snapConfig.afterScreenUpdates = afterScreenUpdates

        return await withCheckedContinuation { (continuation: CheckedContinuation<UIImage?, Never>) in
            var resumed = false
            let finish: @MainActor (UIImage?) -> Void = { image in
                guard !resumed else { return }
                resumed = true
                continuation.resume(returning: image)
            }

            let timeoutTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(timeoutSeconds))
                guard !Task.isCancelled else { return }
                finish(nil)
            }

            webView.takeSnapshot(with: snapConfig) { image, _ in
                Task { @MainActor in
                    timeoutTask.cancel()
                    finish(image)
                }
            }
        }
    }

    static func buildSandboxedDocument(for request: RenderRequest) -> String {
        let safeBody = request.snapshot.interpolateHTML(
            JournalWidgetStore.stripScriptTags(from: request.htmlTemplate)
        )
        let safeCSS = request.cssTemplate
            .replacingOccurrences(of: "</style", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "@import", with: "/*blocked*/", options: .caseInsensitive)

        let ringTrack = request.isDark ? "rgba(255,255,255,0.14)" : "rgba(0,0,0,0.10)"
        let barMuted = request.isDark ? "rgba(255,255,255,0.20)" : "rgba(0,0,0,0.14)"

        return """
        <!doctype html>
        <html lang="zh-CN">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no,viewport-fit=cover">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:;">
        <style>
          :root {
            --accent: \(request.accentHex);
            --ink: \(request.inkHex);
            --ink-secondary: \(request.inkSecondaryHex);
            --border: \(request.borderHex);
            --ring-track: \(ringTrack);
            --bar-muted: \(barMuted);
          }
          html, body {
            margin: 0; padding: 0; width: 100%; height: 100%;
            overflow: hidden; background: transparent;
            -webkit-font-smoothing: antialiased;
          }
          .gy-heatmap {
            display: grid; grid-template-columns: repeat(7, 1fr); gap: 3px;
          }
          .gy-cell {
            aspect-ratio: 1; border-radius: 3px; background: var(--ring-track); display: block;
          }
          .gy-cell.lv-1 { background: color-mix(in srgb, var(--accent) 30%, transparent); }
          .gy-cell.lv-2 { background: color-mix(in srgb, var(--accent) 52%, transparent); }
          .gy-cell.lv-3 { background: color-mix(in srgb, var(--accent) 76%, transparent); }
          .gy-cell.lv-4 { background: var(--accent); }
          \(safeCSS)
        </style>
        </head>
        <body>\(safeBody)</body>
        </html>
        """
    }

    // MARK: - WKNavigationDelegate (Strict Offline Fence)

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        let url = navigationAction.request.url
        if url == nil || url?.scheme?.lowercased() == "about" {
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        activeNavigationContinuation?.resume(returning: true)
        activeNavigationContinuation = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        activeNavigationContinuation?.resume(returning: false)
        activeNavigationContinuation = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        activeNavigationContinuation?.resume(returning: false)
        activeNavigationContinuation = nil
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        activeNavigationContinuation?.resume(returning: false)
        activeNavigationContinuation = nil
        if self.webView === webView {
            self.webView = nil
        }
    }
}
