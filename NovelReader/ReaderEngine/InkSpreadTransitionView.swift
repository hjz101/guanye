import Metal
import UIKit
import simd

/// Pure geometry helpers for the radial ink-spread page turn (unit-testable without Metal).
enum InkSpreadGeometry {
    /// Converts a UIKit tap/drag point into a clamped `[0.04, 0.96]` normalized UV origin.
    /// Falls back to a natural reading-thumb spot when triggered programmatically (e.g. volume keys).
    static func normalizedOrigin(
        from point: CGPoint?,
        in size: CGSize,
        isForward: Bool
    ) -> CGPoint {
        guard let point, size.width > 1, size.height > 1 else {
            return isForward ? CGPoint(x: 0.82, y: 0.62) : CGPoint(x: 0.18, y: 0.62)
        }
        let u = min(max(point.x / size.width, 0.04), 0.96)
        let v = min(max(point.y / size.height, 0.04), 0.96)
        return CGPoint(x: u, y: v)
    }

    /// Aspect-corrected distance from `origin` to the farthest screen corner.
    static func maxCornerDistance(from origin: CGPoint, aspect: CGFloat) -> CGFloat {
        let corners = [
            CGPoint(x: 0, y: 0),
            CGPoint(x: 1, y: 0),
            CGPoint(x: 0, y: 1),
            CGPoint(x: 1, y: 1)
        ]
        var maxDist: CGFloat = 0
        for corner in corners {
            let dx = (corner.x - origin.x) * aspect
            let dy = corner.y - origin.y
            let dist = hypot(dx, dy)
            if dist > maxDist {
                maxDist = dist
            }
        }
        return maxDist
    }

    /// Maps raw drag/animation progress `[0, 1]` to a capillary ink-bloom curve so the wavefront
    /// blooms right under the finger on the first few points of drag (zero dead zone), while
    /// remaining strictly `0` at `p == 0` and reaching full coverage at `p == 1`.
    static func spreadProgress(_ rawProgress: CGFloat) -> CGFloat {
        let p = min(max(rawProgress, 0), 1)
        return p * 0.62 + sqrt(p) * 0.38
    }

    /// Effective wavefront radius (in aspect-normalized UV space) matching `inkSpreadFragment`.
    static func effectiveRadius(
        progress rawProgress: CGFloat,
        maxCornerDistance maxR: CGFloat,
        feather: CGFloat,
        noiseAmp: CGFloat
    ) -> CGFloat {
        let spreadT = spreadProgress(rawProgress)
        let endPad = feather + noiseAmp * 0.65 + 0.04
        return (maxR + endPad) * spreadT
    }

    /// Resolves a crisp, atmospheric ink-wash tint (pine-soot ink on light paper,
    /// moonlit silver-indigo mist on dark paper) gently harmonized with the active theme accent.
    static func resolvedInkTint(paperColor: UIColor, accentHex: String?) -> UIColor {
        var pr: CGFloat = 1, pg: CGFloat = 1, pb: CGFloat = 1, pa: CGFloat = 1
        paperColor.getRed(&pr, green: &pg, blue: &pb, alpha: &pa)
        let luminance = 0.299 * pr + 0.587 * pg + 0.114 * pb
        return resolvedInkTint(isDark: luminance < 0.45, accentHex: accentHex)
    }

    static func resolvedInkTint(isDark: Bool, accentHex: String?) -> UIColor {
        let base = isDark
            ? UIColor(red: 0.56, green: 0.68, blue: 0.82, alpha: 1.0)
            : UIColor(red: 0.11, green: 0.14, blue: 0.18, alpha: 1.0)
        guard let accentHex, let accent = UIColor(hexString: accentHex) else {
            return base
        }
        var br: CGFloat = 0, bg: CGFloat = 0, bb: CGFloat = 0, ba: CGFloat = 0
        var ar: CGFloat = 0, ag: CGFloat = 0, ab: CGFloat = 0, aa: CGFloat = 0
        guard base.getRed(&br, green: &bg, blue: &bb, alpha: &ba),
              accent.getRed(&ar, green: &ag, blue: &ab, alpha: &aa) else {
            return base
        }
        let mixRatio: CGFloat = isDark ? 0.34 : 0.24
        return UIColor(
            red: br * (1 - mixRatio) + ar * mixRatio,
            green: bg * (1 - mixRatio) + ag * mixRatio,
            blue: bb * (1 - mixRatio) + ab * mixRatio,
            alpha: 1.0
        )
    }
}

private struct InkSpreadUniforms {
    var origin: SIMD2<Float>
    var progress: Float
    var aspect: Float
    var feather: Float
    var noiseAmp: Float
    var seed: Float
    var rimStrength: Float
    var inkColor: SIMD4<Float>
}

/// Lazily compiled, shared Metal pipeline for 120Hz organic ink-bleed page turns.
private final class InkSpreadMetalContext: @unchecked Sendable {
    static let shared = InkSpreadMetalContext()
    private static let prewarmQueue = DispatchQueue(label: "com.novelreader.ink-metal-prewarm", qos: .utility)

    @MainActor private static var didSchedulePrewarm = false

    @MainActor
    static func prewarmInBackground() {
        guard !didSchedulePrewarm else { return }
        didSchedulePrewarm = true
        prewarmQueue.async {
            _ = InkSpreadMetalContext.shared.isAvailable
        }
    }

    let device: MTLDevice?
    let commandQueue: MTLCommandQueue?
    let pipelineState: MTLRenderPipelineState?
    let samplerState: MTLSamplerState?

    private static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct VertexOut {
        float4 position [[position]];
        float2 uv;
    };

    struct InkSpreadUniforms {
        float2 origin;
        float progress;
        float aspect;
        float feather;
        float noiseAmp;
        float seed;
        float rimStrength;
        float4 inkColor;
    };

    vertex VertexOut inkSpreadVertex(uint vid [[vertex_id]]) {
        float2 pos[3] = {
            float2(-1.0, -1.0),
            float2( 3.0, -1.0),
            float2(-1.0,  3.0)
        };
        VertexOut out;
        out.position = float4(pos[vid], 0.0, 1.0);
        out.uv = float2((pos[vid].x + 1.0) * 0.5, (1.0 - pos[vid].y) * 0.5);
        return out;
    }

    float inkHash21(float2 p) {
        p = fract(p * float2(123.34, 456.21));
        p += dot(p, p + 45.32);
        return fract(p.x * p.y);
    }

    float inkValueNoise(float2 p) {
        float2 i = floor(p);
        float2 f = fract(p);
        f = f * f * (3.0 - 2.0 * f);
        float a = inkHash21(i);
        float b = inkHash21(i + float2(1.0, 0.0));
        float c = inkHash21(i + float2(0.0, 1.0));
        float d = inkHash21(i + float2(1.0, 1.0));
        return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
    }

    float inkFbm(float2 p) {
        float v = 0.0;
        float amp = 0.55;
        float2 shift = float2(19.7, 37.3);
        for (int i = 0; i < 4; ++i) {
            v += amp * inkValueNoise(p);
            p = p * 2.07 + shift;
            amp *= 0.5;
        }
        return v - 0.5;
    }

    fragment float4 inkSpreadFragment(
        VertexOut in [[stage_in]],
        texture2d<float> oldTex [[texture(0)]],
        texture2d<float> newTex [[texture(1)]],
        sampler s [[sampler(0)]],
        constant InkSpreadUniforms& u [[buffer(0)]]
    ) {
        float2 uv = in.uv;
        float2 scale = float2(u.aspect, 1.0);
        float2 delta = (uv - u.origin) * scale;
        float d = length(delta);
        float2 radialDir = (d > 0.0001) ? (delta / d) : float2(1.0, 0.0);

        float d00 = length((float2(0.0, 0.0) - u.origin) * scale);
        float d10 = length((float2(1.0, 0.0) - u.origin) * scale);
        float d01 = length((float2(0.0, 1.0) - u.origin) * scale);
        float d11 = length((float2(1.0, 1.0) - u.origin) * scale);
        float maxR = max(max(d00, d10), max(d01, d11));

        float p = clamp(u.progress, 0.0, 1.0);
        // Immediate capillary bloom with zero negative-radius dead zone, strictly 0 at p == 0
        float spreadT = mix(p, sqrt(p), 0.38);
        float startGate = smoothstep(0.0, 0.018, p);
        float endGate = smoothstep(0.0, 0.12, 1.0 - p);
        float noiseEnvelope = smoothstep(0.0, 0.12, p) * smoothstep(0.0, 0.10, 1.0 - p);
        float rimEnvelope = smoothstep(0.0, 0.025, p) * endGate;

        // Dual-layer domain-warped FBM for organic xuan-paper ink bleeding & fiber tendrils
        float2 seedOffset = float2(u.seed, u.seed * 0.71);
        float2 baseCoord = uv * float2(u.aspect * 4.4, 4.4) + seedOffset;
        float coarse = inkFbm(baseCoord);
        float2 warpedCoord = uv * float2(u.aspect * 10.5, 10.5) + float2(coarse * 1.45, -coarse * 1.15) + seedOffset * 1.3;
        float fine = inkFbm(warpedCoord);
        float organic = coarse * 0.72 + fine * 0.36;

        float localFeather = u.feather * (0.45 + 0.55 * smoothstep(0.0, 0.12, p));
        float activeNoise = organic * u.noiseAmp * (0.22 + 0.78 * noiseEnvelope);
        float endPad = u.feather + u.noiseAmp * 0.65 + 0.04;
        float radius = (maxR + endPad) * spreadT;
        float signedDist = d + activeNoise - radius;

        // Primary transition mask from old page to new page (strictly 0 at p == 0)
        float mask = (1.0 - smoothstep(-localFeather, localFeather, signedDist)) * startGate;

        // Subtle wet-paper ripple refraction along the active ink wavefront
        float waveBand = exp(-pow(signedDist / max(localFeather * 1.15, 0.01), 2.0)) * rimEnvelope;
        float2 uvOffset = (radialDir * (0.0075 * waveBand) + float2(fine, -coarse) * (0.0045 * waveBand)) / scale;
        float4 oldCol = oldTex.sample(s, clamp(uv + uvOffset * (1.0 - mask), 0.0, 1.0));
        float4 newCol = newTex.sample(s, clamp(uv - uvOffset * mask, 0.0, 1.0));
        float4 blended = mix(oldCol, newCol, mask);

        // Multi-layer xuan-paper ink wash wavefront:
        // 1. Capillary dark ink ring right at the advancing front (organic浓淡 variation)
        float frontCore = exp(-pow((signedDist + localFeather * 0.12) / max(localFeather * 0.62, 0.01), 2.0));
        // 2. Leading damp-paper water halo slightly ahead of the front
        float outerHalo = exp(-pow((signedDist - localFeather * 0.95) / max(localFeather * 1.45, 0.01), 2.0));
        // 3. Soft trailing ink mist behind the front
        float innerWash = exp(-pow((signedDist + localFeather * 1.05) / max(localFeather * 1.35, 0.01), 2.0));

        float grain = clamp(0.68 + fine * 0.95 + coarse * 0.45, 0.30, 1.35);
        float inkAlpha = clamp(
            (frontCore * 0.62 + outerHalo * 0.24 + innerWash * 0.20) * grain * u.rimStrength * rimEnvelope,
            0.0,
            0.68
        );

        // Porter-Duff Source-Over in premultiplied RGBA so opaque paper and transparent layers both composite cleanly
        float3 inkRGB = u.inkColor.rgb * inkAlpha;
        float3 outRGB = inkRGB + blended.rgb * (1.0 - inkAlpha);
        float outA = inkAlpha + blended.a * (1.0 - inkAlpha);
        return float4(outRGB, outA);
    }
    """

    private init() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else {
            self.device = nil
            self.commandQueue = nil
            self.pipelineState = nil
            self.samplerState = nil
            return
        }

        self.device = device
        self.commandQueue = queue

        do {
            let library = try device.makeLibrary(source: Self.shaderSource, options: nil)
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = library.makeFunction(name: "inkSpreadVertex")
            desc.fragmentFunction = library.makeFunction(name: "inkSpreadFragment")
            desc.colorAttachments[0].pixelFormat = .bgra8Unorm
            self.pipelineState = try device.makeRenderPipelineState(descriptor: desc)
        } catch {
            self.pipelineState = nil
        }

        let samplerDesc = MTLSamplerDescriptor()
        samplerDesc.minFilter = .linear
        samplerDesc.magFilter = .linear
        samplerDesc.sAddressMode = .clampToEdge
        samplerDesc.tAddressMode = .clampToEdge
        self.samplerState = device.makeSamplerState(descriptor: samplerDesc)
    }

    var isAvailable: Bool {
        device != nil && commandQueue != nil && pipelineState != nil && samplerState != nil
    }
}

/// GPU-composited organic ink-spread transition overlay with automatic Core Animation radial fallback.
@MainActor
final class InkSpreadTransitionView: UIView {
    /// Compiles the Metal ink-spread pipeline off the Main Thread when the mode becomes active
    /// so the very first page turn never stalls on runtime MSL compilation.
    static func prewarmMetalPipelineIfNeeded() {
        InkSpreadMetalContext.prewarmInBackground()
    }

    private let origin: CGPoint
    private let seed: Float
    private let inkTint: UIColor
    private let inkColorVec: SIMD4<Float>
    private let intensity: CGFloat

    // Metal path
    private var metalLayer: CAMetalLayer?
    private var oldTexture: MTLTexture?
    private var newTexture: MTLTexture?

    // Core Animation radial-mask fallback path (used if Metal is unavailable)
    private var fallbackNewImageView: UIImageView?
    private var fallbackMaskLayer: CAGradientLayer?
    private var fallbackHaloLayer: CAGradientLayer?

    init(
        frame: CGRect,
        oldView: UIView,
        newView: UIView,
        origin: CGPoint,
        inkTint: UIColor = InkSpreadGeometry.resolvedInkTint(isDark: false, accentHex: nil),
        intensity: CGFloat = 1.0
    ) {
        self.origin = origin
        self.seed = Float.random(in: 0.0...40.0)
        self.inkTint = inkTint
        self.intensity = min(max(intensity, 0.3), 1.6)

        var r: CGFloat = 0.12, g: CGFloat = 0.15, b: CGFloat = 0.20, a: CGFloat = 1.0
        inkTint.getRed(&r, green: &g, blue: &b, alpha: &a)
        self.inkColorVec = SIMD4<Float>(Float(r), Float(g), Float(b), Float(a))

        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        clipsToBounds = true

        let screenScale = oldView.window?.screen.scale
            ?? (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.screen.scale
            ?? 2.0
        // Cap transition snapshot capture at 2x (matching ReaderPageBackdropCache) to cut
        // Frame-1 CPU layer-render + texture upload work by ~56% on 3x ProMotion displays.
        let scale = min(screenScale, 2.0)

        let ctx = InkSpreadMetalContext.shared
        if ctx.isAvailable,
           let device = ctx.device,
           let oldTex = Self.makeTexture(from: oldView, device: device, scale: scale),
           let newTex = Self.makeTexture(from: newView, device: device, scale: scale) {
            self.oldTexture = oldTex
            self.newTexture = newTex

            let ml = CAMetalLayer()
            ml.device = device
            ml.pixelFormat = .bgra8Unorm
            ml.framebufferOnly = true
            ml.isOpaque = false
            ml.contentsScale = scale
            ml.frame = bounds
            ml.drawableSize = CGSize(
                width: max(1, round(bounds.width * scale)),
                height: max(1, round(bounds.height * scale))
            )
            layer.addSublayer(ml)
            self.metalLayer = ml
        } else {
            setupRadialFallback(oldView: oldView, newView: newView, scale: scale)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if let ml = metalLayer {
            ml.frame = bounds
            let scale = ml.contentsScale
            ml.drawableSize = CGSize(
                width: max(1, round(bounds.width * scale)),
                height: max(1, round(bounds.height * scale))
            )
        }
        fallbackNewImageView?.frame = bounds
        fallbackMaskLayer?.frame = bounds
        fallbackHaloLayer?.frame = bounds
    }

    func render(progress rawProgress: CGFloat) {
        let p = min(max(rawProgress, 0), 1)
        if let ml = metalLayer {
            renderMetalFrame(layer: ml, progress: Float(p))
        } else {
            renderFallbackFrame(progress: p)
        }
    }

    private func renderMetalFrame(layer ml: CAMetalLayer, progress: Float) {
        let ctx = InkSpreadMetalContext.shared
        guard let queue = ctx.commandQueue,
              let pipeline = ctx.pipelineState,
              let sampler = ctx.samplerState,
              let oldTex = oldTexture,
              let newTex = newTexture,
              let drawable = ml.nextDrawable(),
              let commandBuffer = queue.makeCommandBuffer() else {
            return
        }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store

        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(oldTex, index: 0)
        encoder.setFragmentTexture(newTex, index: 1)
        encoder.setFragmentSamplerState(sampler, index: 0)

        let aspect = Float(max(0.1, bounds.width / max(1, bounds.height)))
        let amp = Float(intensity)
        var uniforms = InkSpreadUniforms(
            origin: SIMD2<Float>(Float(origin.x), Float(origin.y)),
            progress: progress,
            aspect: aspect,
            feather: 0.068 * (0.65 + 0.35 * amp),
            noiseAmp: 0.135 * (0.55 + 0.45 * amp),
            seed: seed,
            rimStrength: min(1.0, 0.62 * amp),
            inkColor: inkColorVec
        )
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<InkSpreadUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()

        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    private func setupRadialFallback(oldView: UIView, newView: UIView, scale: CGFloat) {
        let oldImage = Self.snapshotImage(from: oldView, scale: scale)
        let newImage = Self.snapshotImage(from: newView, scale: scale)

        let oldIV = UIImageView(image: oldImage)
        oldIV.frame = bounds
        oldIV.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(oldIV)

        let newIV = UIImageView(image: newImage)
        newIV.frame = bounds
        newIV.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        let mask = CAGradientLayer()
        mask.type = .radial
        mask.frame = bounds
        mask.colors = [UIColor.white.cgColor, UIColor.white.cgColor, UIColor.clear.cgColor]
        mask.startPoint = origin
        mask.endPoint = origin
        newIV.layer.mask = mask
        addSubview(newIV)

        let halo = CAGradientLayer()
        halo.type = .radial
        halo.frame = bounds
        halo.colors = [
            UIColor.clear.cgColor,
            inkTint.withAlphaComponent(0.32).cgColor,
            inkTint.withAlphaComponent(0.14).cgColor,
            UIColor.clear.cgColor
        ]
        halo.startPoint = origin
        halo.endPoint = origin
        halo.opacity = 0
        layer.addSublayer(halo)

        self.fallbackNewImageView = newIV
        self.fallbackMaskLayer = mask
        self.fallbackHaloLayer = halo
    }

    private func renderFallbackFrame(progress p: CGFloat) {
        guard let mask = fallbackMaskLayer else { return }
        let w = max(1, bounds.width)
        let h = max(1, bounds.height)
        let aspect = w / h
        let maxDist = InkSpreadGeometry.maxCornerDistance(from: origin, aspect: aspect)
        let feather: CGFloat = 0.12 * (0.65 + 0.35 * intensity)
        let spreadT = InkSpreadGeometry.spreadProgress(p)
        let radius = (maxDist + feather) * spreadT
        let rx = max(0.001, radius / aspect)
        let ry = max(0.001, radius)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fallbackNewImageView?.alpha = min(1.0, p / 0.018)
        mask.startPoint = origin
        mask.endPoint = CGPoint(x: origin.x + rx, y: origin.y + ry)
        let innerStop = max(0, min(0.95, 1.0 - (feather / max(radius, 0.001))))
        mask.locations = [0.0, NSNumber(value: Double(innerStop)), 1.0]

        if let halo = fallbackHaloLayer {
            let haloRadius = max(0.001, radius + feather * 0.65)
            halo.startPoint = origin
            halo.endPoint = CGPoint(x: origin.x + haloRadius / aspect, y: origin.y + haloRadius)
            let ringStart = max(0, min(0.85, (radius - feather * 0.9) / haloRadius))
            let ringPeak = max(ringStart + 0.02, min(0.92, radius / haloRadius))
            let ringOuter = max(ringPeak + 0.02, min(0.98, (radius + feather * 0.35) / haloRadius))
            halo.locations = [
                NSNumber(value: Double(ringStart)),
                NSNumber(value: Double(ringPeak)),
                NSNumber(value: Double(ringOuter)),
                1.0
            ]
            let attack = min(1.0, p / 0.025)
            let release = min(1.0, (1.0 - p) / 0.12)
            halo.opacity = Float(min(1.0, attack * release * intensity))
        }
        CATransaction.commit()
    }

    private static func makeTexture(from sourceView: UIView, device: MTLDevice, scale: CGFloat) -> MTLTexture? {
        let bounds = sourceView.bounds
        let pixelW = max(1, Int(round(bounds.width * scale)))
        let pixelH = max(1, Int(round(bounds.height * scale)))
        let bytesPerRow = pixelW * 4
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

        guard let rawData = calloc(pixelH * bytesPerRow, 1) else { return nil }
        defer { free(rawData) }

        guard let cgCtx = CGContext(
            data: rawData,
            width: pixelW,
            height: pixelH,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else { return nil }

        cgCtx.translateBy(x: 0, y: CGFloat(pixelH))
        cgCtx.scaleBy(x: scale, y: -scale)
        sourceView.layer.render(in: cgCtx)

        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: pixelW,
            height: pixelH,
            mipmapped: false
        )
        desc.usage = [.shaderRead]
        desc.storageMode = .shared

        guard let texture = device.makeTexture(descriptor: desc) else { return nil }
        texture.replace(
            region: MTLRegionMake2D(0, 0, pixelW, pixelH),
            mipmapLevel: 0,
            withBytes: rawData,
            bytesPerRow: bytesPerRow
        )
        return texture
    }

    private static func snapshotImage(from sourceView: UIView, scale: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(bounds: sourceView.bounds, format: format)
        return renderer.image { ctx in
            sourceView.layer.render(in: ctx.cgContext)
        }
    }
}
