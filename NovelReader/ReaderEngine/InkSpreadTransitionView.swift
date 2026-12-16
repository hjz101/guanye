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
}

private struct InkSpreadUniforms {
    var origin: SIMD2<Float>
    var progress: Float
    var aspect: Float
    var feather: Float
    var noiseAmp: Float
    var seed: Float
    var rimStrength: Float
}

/// Lazily compiled, shared Metal pipeline for 120Hz organic ink-bleed page turns.
@MainActor
private final class InkSpreadMetalContext {
    static let shared = InkSpreadMetalContext()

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
        float4 oldCol = oldTex.sample(s, uv);
        float4 newCol = newTex.sample(s, uv);

        float2 scale = float2(u.aspect, 1.0);
        float d = length((uv - u.origin) * scale);

        float d00 = length((float2(0.0, 0.0) - u.origin) * scale);
        float d10 = length((float2(1.0, 0.0) - u.origin) * scale);
        float d01 = length((float2(0.0, 1.0) - u.origin) * scale);
        float d11 = length((float2(1.0, 1.0) - u.origin) * scale);
        float maxR = max(max(d00, d10), max(d01, d11));

        float p = clamp(u.progress, 0.0, 1.0);
        float2 noiseCoord = uv * float2(u.aspect * 5.2, 5.2) + float2(u.seed, u.seed * 0.71);
        float n = inkFbm(noiseCoord);
        float activeNoise = n * u.noiseAmp * sin(p * 3.14159265);

        float pad = u.feather + u.noiseAmp * 0.85;
        float radius = mix(-pad, maxR + pad, p);
        float signedDist = d + activeNoise - radius;

        float mask = 1.0 - smoothstep(-u.feather, u.feather, signedDist);
        float4 blended = mix(oldCol, newCol, mask);

        if (u.rimStrength > 0.001) {
            float rim = 4.0 * mask * (1.0 - mask);
            float inkDiff = length(newCol.rgb - oldCol.rgb);
            blended.rgb *= (1.0 - rim * u.rimStrength * clamp(inkDiff * 1.4, 0.0, 1.0));
        }
        return blended;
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
    private let origin: CGPoint
    private let seed: Float

    // Metal path
    private var metalLayer: CAMetalLayer?
    private var oldTexture: MTLTexture?
    private var newTexture: MTLTexture?

    // Core Animation radial-mask fallback path (used if Metal is unavailable)
    private var fallbackNewImageView: UIImageView?
    private var fallbackMaskLayer: CAGradientLayer?

    init(frame: CGRect, oldView: UIView, newView: UIView, origin: CGPoint) {
        self.origin = origin
        self.seed = Float.random(in: 0.0...40.0)
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        clipsToBounds = true

        let scale = oldView.window?.screen.scale
            ?? (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.screen.scale
            ?? 2.0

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
            ml.isOpaque = true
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
        var uniforms = InkSpreadUniforms(
            origin: SIMD2<Float>(Float(origin.x), Float(origin.y)),
            progress: progress,
            aspect: aspect,
            feather: 0.085,
            noiseAmp: 0.048,
            seed: seed,
            rimStrength: 0.045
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

        self.fallbackNewImageView = newIV
        self.fallbackMaskLayer = mask
    }

    private func renderFallbackFrame(progress p: CGFloat) {
        guard let mask = fallbackMaskLayer else { return }
        let w = max(1, bounds.width)
        let h = max(1, bounds.height)
        let aspect = w / h
        let maxDist = InkSpreadGeometry.maxCornerDistance(from: origin, aspect: aspect)
        let feather: CGFloat = 0.10
        let radius = -feather + (maxDist + feather * 2) * p
        let rx = max(0.001, radius / aspect)
        let ry = max(0.001, radius)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.startPoint = origin
        mask.endPoint = CGPoint(x: origin.x + rx, y: origin.y + ry)
        let innerStop = max(0, min(0.95, 1.0 - (feather / max(radius, 0.001))))
        mask.locations = [0.0, NSNumber(value: Double(innerStop)), 1.0]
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
