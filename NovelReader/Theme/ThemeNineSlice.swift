import PhotosUI
import SwiftUI
import UIKit

// MARK: - Card Nine-Slice Background Model

enum CardNineSliceMode: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case nineSlice
    case stretch
    case cover

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .nineSlice: return "九宫格拉伸"
        case .stretch: return "整图拉伸"
        case .cover: return "等比铺满"
        }
    }
}

struct CardNineSliceInsets: Codable, Hashable, Sendable {
    var top: Double
    var left: Double
    var bottom: Double
    var right: Double

    init(top: Double = 16, left: Double = 16, bottom: Double = 16, right: Double = 16) {
        self.top = top
        self.left = left
        self.bottom = bottom
        self.right = right
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        top = clampedThemeDouble(c, key: .top, fallback: 16, min: 0, max: 512)
        left = clampedThemeDouble(c, key: .left, fallback: 16, min: 0, max: 512)
        bottom = clampedThemeDouble(c, key: .bottom, fallback: 16, min: 0, max: 512)
        right = clampedThemeDouble(c, key: .right, fallback: 16, min: 0, max: 512)
    }

    /// Clamps cap insets so the stretchable center region is always at least 1×1 pt.
    func clampedCapInsets(for imageSize: CGSize) -> UIEdgeInsets {
        guard imageSize.width > 1, imageSize.height > 1 else { return .zero }
        let w = imageSize.width
        let h = imageSize.height
        var t = max(0, min(CGFloat(top), h))
        var b = max(0, min(CGFloat(bottom), h))
        var l = max(0, min(CGFloat(left), w))
        var r = max(0, min(CGFloat(right), w))

        let maxVertical = max(h - 1, 0)
        if t + b > maxVertical, (t + b) > 0 {
            let scale = maxVertical / (t + b)
            t *= scale
            b *= scale
        }
        let maxHorizontal = max(w - 1, 0)
        if l + r > maxHorizontal, (l + r) > 0 {
            let scale = maxHorizontal / (l + r)
            l *= scale
            r *= scale
        }
        return UIEdgeInsets(top: t, left: l, bottom: b, right: r)
    }

    static let `default` = CardNineSliceInsets()
}

/// Optional nine-slice / stretchable card background image configuration stored inside `SettingsCardThemeConfig`.
/// Fully optional and backward-compatible with existing `.qtheme` manifests.
struct CardNineSliceConfig: Codable, Hashable, Sendable {
    var isEnabled: Bool
    var lightImageFilename: String?
    var darkImageFilename: String?
    var mode: CardNineSliceMode
    var sliceInsets: CardNineSliceInsets
    var opacity: Double

    init(
        isEnabled: Bool = false,
        lightImageFilename: String? = nil,
        darkImageFilename: String? = nil,
        mode: CardNineSliceMode = .nineSlice,
        sliceInsets: CardNineSliceInsets = .default,
        opacity: Double = 0.85
    ) {
        self.isEnabled = isEnabled
        self.lightImageFilename = lightImageFilename
        self.darkImageFilename = darkImageFilename
        self.mode = mode
        self.sliceInsets = sliceInsets
        self.opacity = min(max(opacity, 0.05), 1.0)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        lightImageFilename = try c.decodeIfPresent(String.self, forKey: .lightImageFilename)
        darkImageFilename = try c.decodeIfPresent(String.self, forKey: .darkImageFilename)
        mode = decodeLenientEnum(CardNineSliceMode.self, c, key: .mode, fallback: .nineSlice)
        sliceInsets = (try? c.decodeIfPresent(CardNineSliceInsets.self, forKey: .sliceInsets)) ?? .default
        opacity = clampedThemeDouble(c, key: .opacity, fallback: 0.85, min: 0.05, max: 1.0)
    }

    func resolvedImageFilename(isDark: Bool) -> String? {
        if isDark, let dark = darkImageFilename, !dark.isEmpty { return dark }
        if let light = lightImageFilename, !light.isEmpty { return light }
        if let dark = darkImageFilename, !dark.isEmpty { return dark }
        return nil
    }

    var hasAnyImage: Bool {
        (lightImageFilename?.isEmpty == false) || (darkImageFilename?.isEmpty == false)
    }
}

// MARK: - Nine-Slice Image Cache

enum CardNineSliceImageCache {
    nonisolated(unsafe) private static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 48
        c.totalCostLimit = 16 * 1024 * 1024
        nonisolated(unsafe) let cacheRef = c
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { _ in
            cacheRef.removeAllObjects()
        }
        return c
    }()

    /// Memory-only lookup safe for SwiftUI `body` (never decodes from disk on MainActor).
    static func cachedResizableImage(
        filename: String,
        insets: CardNineSliceInsets,
        assetStore: ThemeAssetStore = .shared
    ) -> UIImage? {
        let key = "\(filename)|\(Int(insets.top.rounded()))_\(Int(insets.left.rounded()))_\(Int(insets.bottom.rounded()))_\(Int(insets.right.rounded()))" as NSString
        if let hit = cache.object(forKey: key) {
            return hit
        }
        guard let base = assetStore.cachedThumbnail(named: filename, maxPixelSize: 720) else {
            return nil
        }
        let cap = insets.clampedCapInsets(for: base.size)
        let resizable = base.resizableImage(withCapInsets: cap, resizingMode: .stretch)
        let byteCost = resizable.cgImage.map { max(1, $0.bytesPerRow * $0.height) }
            ?? max(1, Int(resizable.size.width * resizable.scale * resizable.size.height * resizable.scale * 4))
        cache.setObject(resizable, forKey: key, cost: byteCost)
        return resizable
    }

    static func resizableImage(
        filename: String,
        insets: CardNineSliceInsets,
        assetStore: ThemeAssetStore = .shared
    ) -> UIImage? {
        let key = "\(filename)|\(Int(insets.top.rounded()))_\(Int(insets.left.rounded()))_\(Int(insets.bottom.rounded()))_\(Int(insets.right.rounded()))" as NSString
        if let hit = cache.object(forKey: key) {
            return hit
        }
        guard let base = assetStore.cachedThumbnail(named: filename, maxPixelSize: 720)
            ?? assetStore.image(named: filename) else {
            return nil
        }
        let cap = insets.clampedCapInsets(for: base.size)
        let resizable = base.resizableImage(withCapInsets: cap, resizingMode: .stretch)
        let byteCost = resizable.cgImage.map { max(1, $0.bytesPerRow * $0.height) }
            ?? max(1, Int(resizable.size.width * resizable.scale * resizable.size.height * resizable.scale * 4))
        cache.setObject(resizable, forKey: key, cost: byteCost)
        return resizable
    }

    static func clear() {
        cache.removeAllObjects()
    }
}

// MARK: - Card Nine-Slice Renderer View

/// Renders a nine-slice, stretched, or aspect-fill card background from `ThemeAssetStore`.
struct CardNineSliceBackgroundView: View {
    let config: CardNineSliceConfig
    let isDark: Bool
    var assetStore: ThemeAssetStore = .shared

    @State private var loadedImage: UIImage?

    private var activeFilename: String? {
        config.resolvedImageFilename(isDark: isDark)
    }

    private var cacheKey: String {
        "\(activeFilename ?? "")|\(config.mode.rawValue)|\(Int(config.sliceInsets.top))_\(Int(config.sliceInsets.left))_\(Int(config.sliceInsets.bottom))_\(Int(config.sliceInsets.right))"
    }

    private var displayImage: UIImage? {
        if let loadedImage { return loadedImage }
        guard let filename = activeFilename else { return nil }
        if config.mode == .nineSlice {
            return CardNineSliceImageCache.cachedResizableImage(filename: filename, insets: config.sliceInsets, assetStore: assetStore)
        }
        return assetStore.cachedThumbnail(named: filename, maxPixelSize: 720)
    }

    var body: some View {
        ZStack {
            Color.clear
            if let img = displayImage {
                switch config.mode {
                case .nineSlice:
                    let cap = config.sliceInsets.clampedCapInsets(for: img.size)
                    Image(uiImage: img)
                        .resizable(
                            capInsets: EdgeInsets(top: cap.top, leading: cap.left, bottom: cap.bottom, trailing: cap.right),
                            resizingMode: .stretch
                        )
                        .opacity(config.opacity)
                case .stretch:
                    Image(uiImage: img)
                        .resizable()
                        .opacity(config.opacity)
                case .cover:
                    Color.clear
                        .overlay {
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFill()
                        }
                        .clipped()
                        .opacity(config.opacity)
                }
            }
        }
        .task(id: cacheKey) {
            guard let filename = activeFilename else {
                loadedImage = nil
                return
            }
            if config.mode == .nineSlice {
                if let cached = CardNineSliceImageCache.cachedResizableImage(filename: filename, insets: config.sliceInsets, assetStore: assetStore) {
                    loadedImage = cached
                    return
                }
            }
            let decoded = await assetStore.loadThumbnail(named: filename, maxPixelSize: 720)
            guard !Task.isCancelled else { return }
            if config.mode == .nineSlice, let decoded {
                let cap = config.sliceInsets.clampedCapInsets(for: decoded.size)
                loadedImage = decoded.resizableImage(withCapInsets: cap, resizingMode: .stretch)
            } else {
                loadedImage = decoded
            }
        }
    }
}

// MARK: - Interactive Nine-Slice Editor Sheet

struct CardNineSliceEditorSheet: View {
    @Binding var config: CardNineSliceConfig
    let palette: AppSkinPalette
    var isDarkPreview: Bool = false
    var assetStore: ThemeAssetStore = .shared
    var onCreatedAsset: ((String) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var lightPhotoItem: PhotosPickerItem?
    @State private var darkPhotoItem: PhotosPickerItem?

    private var previewImage: UIImage? {
        guard let filename = config.resolvedImageFilename(isDark: isDarkPreview) else { return nil }
        return assetStore.image(named: filename)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    // Enable toggle & image pickers
                    AnyView(
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle("启用卡片九宫格背景", isOn: $config.isEnabled)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                            .tint(palette.accent)

                        let lightPickerTitle = config.lightImageFilename == nil ? "选浅色底图" : "换浅色底图"
                        let darkPickerTitle = config.darkImageFilename == nil ? "选深色底图" : "换深色底图"
                        let inkPrimary = palette.inkPrimary
                        let cardElevated = palette.cardElevated
                        HStack(spacing: 8) {
                            PhotosPicker(selection: $lightPhotoItem, matching: .images) {
                                Label(lightPickerTitle, systemImage: "sun.max")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(inkPrimary)
                                    .frame(maxWidth: .infinity, minHeight: 38)
                                    .background(cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }

                            PhotosPicker(selection: $darkPhotoItem, matching: .images) {
                                Label(darkPickerTitle, systemImage: "moon")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(inkPrimary)
                                    .frame(maxWidth: .infinity, minHeight: 38)
                                    .background(cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                        }

                        if config.hasAnyImage {
                            Button("清除九宫格底图") {
                                config.lightImageFilename = nil
                                config.darkImageFilename = nil
                                config.isEnabled = false
                            }
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.destructiveInk)
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(14)
                    .studyCard(palette)
                    )

                    // Live stretch preview card
                    AnyView(
                    VStack(alignment: .leading, spacing: 8) {
                        Text("拉伸效果预览")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkSecondary)

                        ZStack {
                            RoundedRectangle(cornerRadius: palette.cardCornerRadius, style: .continuous)
                                .fill(palette.cardSurface)
                            CardNineSliceBackgroundView(config: config, isDark: isDarkPreview, assetStore: assetStore)
                                .clipShape(RoundedRectangle(cornerRadius: palette.cardCornerRadius, style: .continuous))
                            if config.mode == .nineSlice, let img = previewImage {
                                sliceGuideOverlay(imageSize: img.size)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text("九宫格卡片效果")
                                    .font(.headline)
                                    .foregroundStyle(palette.inkPrimary)
                                Text("四角区域保持原比例，中间区域平滑拉伸")
                                    .font(.caption)
                                    .foregroundStyle(palette.inkSecondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(18)
                        }
                        .frame(height: 112)
                        .clipShape(RoundedRectangle(cornerRadius: palette.cardCornerRadius, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: palette.cardCornerRadius, style: .continuous)
                                .strokeBorder(palette.cardBorder, lineWidth: 0.8)
                        )
                    }
                    )

                    // Mode selector
                    AnyView(
                    VStack(alignment: .leading, spacing: 10) {
                        Text("铺展模式")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkSecondary)
                        Picker("铺展模式", selection: $config.mode) {
                            ForEach(CardNineSliceMode.allCases) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                    }
                    .padding(14)
                    .studyCard(palette)
                    )

                    // Opacity & Slice Inset Sliders
                    AnyView(
                    VStack(spacing: 14) {
                        sliderRow(title: "背景不透明度", value: $config.opacity, range: 0.05...1.0, format: "%.0f%%", multiplier: 100)

                        if config.mode == .nineSlice {
                            let maxH = Double(max(previewImage?.size.height ?? 160, 32)) / 2
                            let maxW = Double(max(previewImage?.size.width ?? 160, 32)) / 2
                            Divider()
                            sliderRow(title: "顶部保护边", value: $config.sliceInsets.top, range: 0...maxH, format: "%.0f pt")
                            sliderRow(title: "底部保护边", value: $config.sliceInsets.bottom, range: 0...maxH, format: "%.0f pt")
                            sliderRow(title: "左侧保护边", value: $config.sliceInsets.left, range: 0...maxW, format: "%.0f pt")
                            sliderRow(title: "右侧保护边", value: $config.sliceInsets.right, range: 0...maxW, format: "%.0f pt")
                        }
                    }
                    .padding(14)
                    .studyCard(palette)
                    )
                }
                .padding(18)
            }
            .studyCanvas(palette)
            .navigationTitle("九宫格卡片背景")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(palette.accent)
                }
            }
            .onChange(of: lightPhotoItem) { _, item in
                importPickedPhoto(item, isDark: false)
            }
            .onChange(of: darkPhotoItem) { _, item in
                importPickedPhoto(item, isDark: true)
            }
        }
    }

    private func importPickedPhoto(_ item: PhotosPickerItem?, isDark: Bool) {
        guard let item else { return }
        Task { @MainActor in
            defer {
                if isDark { darkPhotoItem = nil } else { lightPhotoItem = nil }
            }
            guard let data = try? await item.loadTransferable(type: Data.self), !data.isEmpty,
                  let saved = try? assetStore.saveImage(from: data) else { return }
            onCreatedAsset?(saved)
            if isDark {
                config.darkImageFilename = saved
            } else {
                config.lightImageFilename = saved
            }
            config.isEnabled = true
        }
    }

    private func sliceGuideOverlay(imageSize: CGSize) -> some View {
        GeometryReader { geo in
            let cap = config.sliceInsets.clampedCapInsets(for: imageSize)
            let topY = min(cap.top, geo.size.height * 0.45)
            let bottomY = max(geo.size.height - cap.bottom, geo.size.height * 0.55)
            let leftX = min(cap.left, geo.size.width * 0.45)
            let rightX = max(geo.size.width - cap.right, geo.size.width * 0.55)

            Path { path in
                path.move(to: CGPoint(x: 0, y: topY))
                path.addLine(to: CGPoint(x: geo.size.width, y: topY))
                path.move(to: CGPoint(x: 0, y: bottomY))
                path.addLine(to: CGPoint(x: geo.size.width, y: bottomY))
                path.move(to: CGPoint(x: leftX, y: 0))
                path.addLine(to: CGPoint(x: leftX, y: geo.size.height))
                path.move(to: CGPoint(x: rightX, y: 0))
                path.addLine(to: CGPoint(x: rightX, y: geo.size.height))
            }
            .stroke(palette.accent.opacity(0.65), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        }
        .allowsHitTesting(false)
    }

    private func sliderRow(
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        format: String,
        multiplier: Double = 1
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text(String(format: format, value.wrappedValue * multiplier))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(palette.inkSecondary)
            }
            Slider(value: value, in: range)
                .tint(palette.accent)
        }
    }
}
