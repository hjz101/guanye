import AppKit
import CoreGraphics
import CoreText
import Foundation

private let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .appendingPathComponent("Themes/LittleCarpAdventure", isDirectory: true)
private let assets = root.appendingPathComponent("assets", isDirectory: true)

private struct Ink {
    let r: CGFloat
    let g: CGFloat
    let b: CGFloat
    let a: CGFloat

    init(_ hex: UInt32, alpha: CGFloat = 1) {
        r = CGFloat((hex >> 16) & 0xFF) / 255
        g = CGFloat((hex >> 8) & 0xFF) / 255
        b = CGFloat(hex & 0xFF) / 255
        a = alpha
    }

    var cg: CGColor { CGColor(red: r, green: g, blue: b, alpha: a) }

    func withAlphaComponent(_ alpha: CGFloat) -> Ink {
        Ink(red: r, green: g, blue: b, alpha: self.a * alpha)
    }

    private init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        r = red
        g = green
        b = blue
        a = alpha
    }
}

private func makeContext(width: Int, height: Int) -> CGContext {
    let context = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    )!
    context.translateBy(x: 0, y: CGFloat(height))
    context.scaleBy(x: 1, y: -1)
    return context
}

private func savePNG(_ context: CGContext, to url: URL) throws {
    guard let image = context.makeImage() else { throw NSError(domain: "CarpArt", code: 1) }
    let rep = NSBitmapImageRep(cgImage: image)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "CarpArt", code: 2)
    }
    try data.write(to: url, options: .atomic)
}

private func gradient(_ context: CGContext, rect: CGRect, colors: [Ink], vertical: Bool = true) {
    let cgColors = colors.map(\.cg) as CFArray
    let stops = colors.indices.map { CGFloat($0) / CGFloat(max(1, colors.count - 1)) }
    let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: cgColors, locations: stops)!
    context.saveGState()
    context.clip(to: rect)
    context.drawLinearGradient(
        g,
        start: vertical ? CGPoint(x: rect.midX, y: rect.minY) : CGPoint(x: rect.minX, y: rect.midY),
        end: vertical ? CGPoint(x: rect.midX, y: rect.maxY) : CGPoint(x: rect.maxX, y: rect.midY),
        options: []
    )
    context.restoreGState()
}

private func oval(_ context: CGContext, _ rect: CGRect, fill: Ink, stroke: Ink? = nil, lineWidth: CGFloat = 1) {
    context.setFillColor(fill.cg)
    context.fillEllipse(in: rect)
    if let stroke {
        context.setStrokeColor(stroke.cg)
        context.setLineWidth(lineWidth)
        context.strokeEllipse(in: rect.insetBy(dx: lineWidth / 2, dy: lineWidth / 2))
    }
}

private func stroke(_ context: CGContext, points: [CGPoint], color: Ink, width: CGFloat, cap: CGLineCap = .round) {
    guard let first = points.first else { return }
    let path = CGMutablePath()
    path.move(to: first)
    for point in points.dropFirst() { path.addLine(to: point) }
    context.addPath(path)
    context.setStrokeColor(color.cg)
    context.setLineWidth(width)
    context.setLineCap(cap)
    context.setLineJoin(.round)
    context.strokePath()
}

private func addBubble(_ context: CGContext, x: CGFloat, y: CGFloat, radius: CGFloat, dark: Bool) {
    let rim = dark ? Ink(0xA1F2F4, alpha: 0.36) : Ink(0xFFFFFF, alpha: 0.76)
    let glow = dark ? Ink(0x62C6D2, alpha: 0.07) : Ink(0xFFFFFF, alpha: 0.18)
    oval(context, CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2), fill: glow, stroke: rim, lineWidth: max(1, radius * 0.035))
    stroke(context, points: [CGPoint(x: x - radius * 0.42, y: y - radius * 0.18), CGPoint(x: x - radius * 0.25, y: y - radius * 0.42)], color: dark ? Ink(0xE4FFFF, alpha: 0.55) : Ink(0xFFFFFF, alpha: 0.95), width: max(1, radius * 0.045))
}

private func drawFish(_ context: CGContext, center: CGPoint, scale: CGFloat, dark: Bool, celebratory: Bool = false) {
    context.saveGState()
    context.translateBy(x: center.x, y: center.y)
    context.scaleBy(x: scale, y: scale)

    let orange = dark ? Ink(0xFF9A55) : Ink(0xE86D3B)
    let gold = dark ? Ink(0xFFD987) : Ink(0xF2B94B)
    let cream = dark ? Ink(0xFFE8C5) : Ink(0xFFF3D7)
    let outline = dark ? Ink(0x4A2635, alpha: 0.9) : Ink(0x8B4030, alpha: 0.85)

    let tail = CGMutablePath()
    tail.move(to: CGPoint(x: -42, y: 0))
    tail.addCurve(to: CGPoint(x: -91, y: -31), control1: CGPoint(x: -64, y: -5), control2: CGPoint(x: -76, y: -31))
    tail.addCurve(to: CGPoint(x: -80, y: 1), control1: CGPoint(x: -108, y: -18), control2: CGPoint(x: -105, y: -4))
    tail.addCurve(to: CGPoint(x: -91, y: 31), control1: CGPoint(x: -105, y: 5), control2: CGPoint(x: -108, y: 19))
    tail.addCurve(to: CGPoint(x: -42, y: 0), control1: CGPoint(x: -76, y: 31), control2: CGPoint(x: -63, y: 5))
    tail.closeSubpath()
    context.addPath(tail)
    context.setFillColor(gold.cg)
    context.fillPath()
    context.addPath(tail)
    context.setStrokeColor(outline.cg)
    context.setLineWidth(3)
    context.strokePath()

    let body = CGRect(x: -60, y: -39, width: 126, height: 78)
    oval(context, body, fill: orange, stroke: outline, lineWidth: 3)

    // Soft golden back and cream belly keep the fish friendly and readable at icon size.
    let dorsal = CGMutablePath()
    dorsal.move(to: CGPoint(x: -28, y: -31))
    dorsal.addCurve(to: CGPoint(x: 31, y: -29), control1: CGPoint(x: -7, y: -60), control2: CGPoint(x: 11, y: -57))
    dorsal.addCurve(to: CGPoint(x: 44, y: -23), control1: CGPoint(x: 37, y: -31), control2: CGPoint(x: 41, y: -28))
    dorsal.closeSubpath()
    context.addPath(dorsal)
    context.setFillColor(gold.cg)
    context.fillPath()

    oval(context, CGRect(x: -5, y: 3, width: 64, height: 33), fill: cream.withAlphaComponent(0.92))
    stroke(context, points: [CGPoint(x: 2, y: -18), CGPoint(x: 13, y: -4), CGPoint(x: 25, y: -14)], color: gold.withAlphaComponent(0.94), width: 3)
    stroke(context, points: [CGPoint(x: 19, y: -20), CGPoint(x: 31, y: -6), CGPoint(x: 43, y: -15)], color: gold.withAlphaComponent(0.94), width: 3)

    oval(context, CGRect(x: 36, y: -16, width: 14, height: 14), fill: Ink(0xFFFFFF), stroke: outline, lineWidth: 1)
    oval(context, CGRect(x: 43, y: -12, width: 6, height: 7), fill: Ink(0x17313B))
    stroke(context, points: [CGPoint(x: 57, y: 6), CGPoint(x: 70, y: 7), CGPoint(x: 77, y: 4)], color: outline, width: 2)
    stroke(context, points: [CGPoint(x: 57, y: 10), CGPoint(x: 70, y: 12), CGPoint(x: 76, y: 10)], color: outline.withAlphaComponent(0.78), width: 1.5)
    stroke(context, points: [CGPoint(x: 53, y: 15), CGPoint(x: 65, y: 20)], color: cream.withAlphaComponent(0.9), width: 2)

    // Two whiskers make this an original, storybook carp rather than a generic tropical fish.
    stroke(context, points: [CGPoint(x: 56, y: -4), CGPoint(x: 68, y: -11), CGPoint(x: 79, y: -11)], color: cream, width: 2)
    stroke(context, points: [CGPoint(x: 57, y: 1), CGPoint(x: 71, y: -1), CGPoint(x: 82, y: 2)], color: cream, width: 2)

    if celebratory {
        oval(context, CGRect(x: 27, y: -47, width: 13, height: 13), fill: gold)
        oval(context, CGRect(x: 42, y: -53, width: 7, height: 7), fill: cream)
    }
    context.restoreGState()
}

private func drawDragonGate(_ context: CGContext, center: CGPoint, scale: CGFloat, dark: Bool) {
    context.saveGState()
    context.translateBy(x: center.x, y: center.y)
    context.scaleBy(x: scale, y: scale)
    let stone = dark ? Ink(0xE6BC77, alpha: 0.76) : Ink(0xA8743E, alpha: 0.66)
    let shade = dark ? Ink(0x97D7D5, alpha: 0.35) : Ink(0x538B85, alpha: 0.3)
    let arch = CGMutablePath()
    arch.move(to: CGPoint(x: -128, y: 51))
    arch.addLine(to: CGPoint(x: -128, y: -9))
    arch.addCurve(to: CGPoint(x: 0, y: -82), control1: CGPoint(x: -124, y: -93), control2: CGPoint(x: -73, y: -82))
    arch.addCurve(to: CGPoint(x: 128, y: -9), control1: CGPoint(x: 73, y: -82), control2: CGPoint(x: 124, y: -93))
    arch.addLine(to: CGPoint(x: 128, y: 51))
    context.addPath(arch)
    context.setStrokeColor(stone.cg)
    context.setLineWidth(17)
    context.setLineCap(.round)
    context.strokePath()
    stroke(context, points: [CGPoint(x: -155, y: 53), CGPoint(x: -101, y: 53)], color: stone, width: 13)
    stroke(context, points: [CGPoint(x: 101, y: 53), CGPoint(x: 155, y: 53)], color: stone, width: 13)
    stroke(context, points: [CGPoint(x: -110, y: 25), CGPoint(x: -110, y: 50)], color: shade, width: 4)
    stroke(context, points: [CGPoint(x: 110, y: 25), CGPoint(x: 110, y: 50)], color: shade, width: 4)
    oval(context, CGRect(x: -18, y: -43, width: 36, height: 36), fill: dark ? Ink(0xFFF0BF, alpha: 0.88) : Ink(0xE9BA5E, alpha: 0.88))
    context.restoreGState()
}

private func drawSeaweed(_ context: CGContext, at x: CGFloat, bottom: CGFloat, height: CGFloat, color: Ink, lean: CGFloat) {
    for index in 0..<4 {
        let offset = CGFloat(index) * 11 - 16
        let curve = CGMutablePath()
        curve.move(to: CGPoint(x: x + offset, y: bottom))
        curve.addCurve(
            to: CGPoint(x: x + offset + lean * 0.7, y: bottom - height),
            control1: CGPoint(x: x + offset - lean, y: bottom - height * 0.36),
            control2: CGPoint(x: x + offset + lean * 0.9, y: bottom - height * 0.68)
        )
        context.addPath(curve)
        context.setStrokeColor(color.cg)
        context.setLineWidth(index == 0 ? 5 : 3.2)
        context.setLineCap(.round)
        context.strokePath()
    }
}

private func drawWaterScene(dark: Bool, width: Int = 1200, height: Int = 1800) -> CGContext {
    let c = makeContext(width: width, height: height)
    let w = CGFloat(width), h = CGFloat(height)
    let water = dark
        ? [Ink(0x071B2A), Ink(0x0B3144), Ink(0x102C43), Ink(0x081B2A)]
        : [Ink(0xDDF7F8), Ink(0xA8E5E7), Ink(0x8BD5DC), Ink(0xD5F1E9)]
    gradient(c, rect: CGRect(x: 0, y: 0, width: w, height: h), colors: water)

    // Sunbeams are broad and soft so UI text remains legible over the art.
    let ray = dark ? Ink(0x79D8E4, alpha: 0.075) : Ink(0xFFFFFF, alpha: 0.22)
    for index in 0..<6 {
        let x = CGFloat(index) * 225 - 80
        let path = CGMutablePath()
        path.move(to: CGPoint(x: x, y: 0))
        path.addLine(to: CGPoint(x: x + 68, y: 0))
        path.addLine(to: CGPoint(x: x + 290, y: h * 0.72))
        path.addLine(to: CGPoint(x: x + 148, y: h * 0.72))
        path.closeSubpath()
        c.addPath(path)
        c.setFillColor(ray.cg)
        c.fillPath()
    }

    // Distant reef shelves.
    let reef = dark ? Ink(0x102F3D, alpha: 0.88) : Ink(0x5BB7AE, alpha: 0.42)
    let reefPath = CGMutablePath()
    reefPath.move(to: CGPoint(x: 0, y: h * 0.84))
    reefPath.addCurve(to: CGPoint(x: w * 0.5, y: h * 0.86), control1: CGPoint(x: w * 0.16, y: h * 0.76), control2: CGPoint(x: w * 0.32, y: h * 0.91))
    reefPath.addCurve(to: CGPoint(x: w, y: h * 0.8), control1: CGPoint(x: w * 0.7, y: h * 0.82), control2: CGPoint(x: w * 0.84, y: h * 0.74))
    reefPath.addLine(to: CGPoint(x: w, y: h))
    reefPath.addLine(to: CGPoint(x: 0, y: h))
    reefPath.closeSubpath()
    c.addPath(reefPath)
    c.setFillColor(reef.cg)
    c.fillPath()

    drawDragonGate(c, center: CGPoint(x: w * 0.73, y: h * 0.54), scale: 1.1, dark: dark)
    drawFish(c, center: CGPoint(x: w * 0.43, y: h * 0.61), scale: 1.2, dark: dark, celebratory: true)

    let plant = dark ? Ink(0x45A59A, alpha: 0.64) : Ink(0x178B7D, alpha: 0.55)
    drawSeaweed(c, at: w * 0.12, bottom: h * 0.96, height: h * 0.22, color: plant, lean: 23)
    drawSeaweed(c, at: w * 0.88, bottom: h * 0.97, height: h * 0.24, color: plant, lean: -23)
    drawSeaweed(c, at: w * 0.52, bottom: h * 0.97, height: h * 0.12, color: plant.withAlphaComponent(0.55), lean: 11)

    for bubble in [
        (CGFloat(0.15), CGFloat(0.32), CGFloat(21)), (CGFloat(0.86), CGFloat(0.25), CGFloat(34)),
        (CGFloat(0.78), CGFloat(0.72), CGFloat(19)), (CGFloat(0.23), CGFloat(0.75), CGFloat(13)),
        (CGFloat(0.91), CGFloat(0.48), CGFloat(11)), (CGFloat(0.36), CGFloat(0.42), CGFloat(8)),
        (CGFloat(0.61), CGFloat(0.34), CGFloat(12)), (CGFloat(0.1), CGFloat(0.58), CGFloat(8))
    ] {
        addBubble(c, x: w * bubble.0, y: h * bubble.1, radius: bubble.2, dark: dark)
    }

    // Fine horizontal caustic arcs add movement without becoming visual noise.
    for index in 0..<7 {
        let y = h * (0.12 + CGFloat(index) * 0.085)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: -20, y: y))
        path.addCurve(to: CGPoint(x: w + 20, y: y + 24), control1: CGPoint(x: w * 0.32, y: y + 38), control2: CGPoint(x: w * 0.67, y: y - 29))
        c.addPath(path)
        c.setStrokeColor((dark ? Ink(0x72D3DE, alpha: 0.09) : Ink(0xFFFFFF, alpha: 0.19)).cg)
        c.setLineWidth(2)
        c.strokePath()
    }
    return c
}

private func drawTexture(dark: Bool) -> CGContext {
    let c = makeContext(width: 512, height: 512)
    let bg = dark ? Ink(0x0A2230) : Ink(0xF5FBFC)
    c.setFillColor(bg.cg)
    c.fill(CGRect(x: 0, y: 0, width: 512, height: 512))
    let detail = dark ? Ink(0x7CCBD3, alpha: 0.105) : Ink(0x4C9FA5, alpha: 0.10)
    for row in 0..<6 {
        for col in 0..<6 {
            let x = CGFloat(col) * 104 + (row.isMultiple(of: 2) ? 15 : 61)
            let y = CGFloat(row) * 96 + 20
            addBubble(c, x: x, y: y, radius: 7 + CGFloat((row + col) % 3) * 2, dark: dark)
            let path = CGMutablePath()
            path.move(to: CGPoint(x: x - 18, y: y + 24))
            path.addCurve(to: CGPoint(x: x + 26, y: y + 24), control1: CGPoint(x: x - 6, y: y + 31), control2: CGPoint(x: x + 11, y: y + 17))
            c.addPath(path)
            c.setStrokeColor(detail.cg)
            c.setLineWidth(1)
            c.strokePath()
        }
    }
    return c
}

private func drawIcon(kind: String) -> CGContext {
    let c = makeContext(width: 256, height: 256)
    switch kind {
    case "carp":
        drawFish(c, center: CGPoint(x: 128, y: 130), scale: 1.02, dark: false, celebratory: true)
    case "gate":
        drawDragonGate(c, center: CGPoint(x: 128, y: 140), scale: 0.68, dark: false)
        oval(c, CGRect(x: 112, y: 165, width: 32, height: 24), fill: Ink(0xE86D3B))
        oval(c, CGRect(x: 132, y: 171, width: 5, height: 5), fill: Ink(0x193844))
    case "bubble":
        addBubble(c, x: 108, y: 145, radius: 42, dark: false)
        addBubble(c, x: 168, y: 104, radius: 19, dark: false)
        addBubble(c, x: 70, y: 86, radius: 12, dark: false)
    case "wave":
        for row in 0..<3 {
            let y = CGFloat(92 + row * 34)
            let path = CGMutablePath()
            path.move(to: CGPoint(x: 34, y: y))
            path.addCurve(to: CGPoint(x: 222, y: y), control1: CGPoint(x: 82, y: y - 42), control2: CGPoint(x: 160, y: y + 42))
            c.addPath(path)
            c.setStrokeColor([Ink(0x0D7C88), Ink(0x37A8A5), Ink(0x85CFBF)][row].cg)
            c.setLineWidth(12 - CGFloat(row) * 2)
            c.setLineCap(.round)
            c.strokePath()
        }
    case "coral":
        stroke(c, points: [CGPoint(x: 126, y: 222), CGPoint(x: 126, y: 104), CGPoint(x: 97, y: 78), CGPoint(x: 96, y: 54)], color: Ink(0xD86E54), width: 17)
        stroke(c, points: [CGPoint(x: 126, y: 146), CGPoint(x: 164, y: 118), CGPoint(x: 169, y: 83)], color: Ink(0xE58D5D), width: 14)
        stroke(c, points: [CGPoint(x: 126, y: 174), CGPoint(x: 86, y: 154), CGPoint(x: 64, y: 126)], color: Ink(0xC85A52), width: 12)
        oval(c, CGRect(x: 82, y: 39, width: 28, height: 28), fill: Ink(0xE58D5D))
        oval(c, CGRect(x: 154, y: 68, width: 30, height: 30), fill: Ink(0xD86E54))
    default:
        drawFish(c, center: CGPoint(x: 128, y: 130), scale: 0.9, dark: false)
    }
    return c
}

private func drawPreview() throws {
    let c = makeContext(width: 1200, height: 1520)
    let scene = drawWaterScene(dark: false)
    if let sceneImage = scene.makeImage() {
        c.saveGState()
        c.translateBy(x: 0, y: 910)
        c.scaleBy(x: 1, y: -1)
        c.draw(sceneImage, in: CGRect(x: 0, y: 0, width: 1200, height: 910))
        c.restoreGState()
    }
    c.setFillColor(Ink(0xF5FBFC).cg)
    c.fill(CGRect(x: 0, y: 910, width: 1200, height: 610))

    let title = "小鲤鱼历险记"
    let subtitle = "泡泡逐浪寻龙门 · 珊瑚与星光相伴"
    let titleFont = CTFontCreateWithName("PingFangSC-Semibold" as CFString, 68, nil)
    let subtitleFont = CTFontCreateWithName("PingFangSC-Regular" as CFString, 29, nil)
    let titleLine = CTLineCreateWithAttributedString(NSAttributedString(string: title, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): titleFont, NSAttributedString.Key(kCTForegroundColorAttributeName as String): Ink(0x143746).cg]))
    let subtitleLine = CTLineCreateWithAttributedString(NSAttributedString(string: subtitle, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): subtitleFont, NSAttributedString.Key(kCTForegroundColorAttributeName as String): Ink(0x3D6871).cg]))
    drawText(titleLine, on: c, x: 144, baselineFromTop: 184)
    drawText(subtitleLine, on: c, x: 148, baselineFromTop: 234)

    let swatches: [(String, Ink)] = [
        ("珊瑚橘", Ink(0xE86D3B)), ("海藻青", Ink(0x0D7C88)), ("泡沫白", Ink(0xF5FBFC)),
        ("深海蓝", Ink(0x071B2A)), ("龙门金", Ink(0xE9BA5E))
    ]
    for (index, swatch) in swatches.enumerated() {
        let x = CGFloat(176 + index * 178)
        oval(c, CGRect(x: x, y: 1084, width: 70, height: 70), fill: swatch.1, stroke: Ink(0xFFFFFF, alpha: 0.88), lineWidth: 4)
        let font = CTFontCreateWithName("PingFangSC-Medium" as CFString, 20, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: swatch.0, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): Ink(0x234652).cg]))
        drawText(line, on: c, x: x - 4, baselineFromTop: 1180)
    }

    let caption = "自绘鱼灵角色 · 水下壁纸 · 氛围声 · 动效 · 主题图标"
    let captionFont = CTFontCreateWithName("PingFangSC-Regular" as CFString, 21, nil)
    let captionLine = CTLineCreateWithAttributedString(NSAttributedString(string: caption, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): captionFont, NSAttributedString.Key(kCTForegroundColorAttributeName as String): Ink(0x47737B).cg]))
    drawText(captionLine, on: c, x: 176, baselineFromTop: 1265)
    try savePNG(c, to: root.appendingPathComponent("主题展示.png"))
}

private func drawText(_ line: CTLine, on context: CGContext, x: CGFloat, baselineFromTop y: CGFloat) {
    context.saveGState()
    context.translateBy(x: x, y: y)
    context.scaleBy(x: 1, y: -1)
    context.textMatrix = .identity
    context.textPosition = .zero
    CTLineDraw(line, context)
    context.restoreGState()
}

private func writeAmbientWave() throws {
    let sampleRate: UInt32 = 22_050
    let seconds = 18
    let samples = Int(sampleRate) * seconds
    var pcm = Data(capacity: samples * 2)
    var seed: UInt32 = 0xA17E_2C91
    var filteredNoise: Double = 0
    for i in 0..<samples {
        let t = Double(i) / Double(sampleRate)
        seed ^= seed << 13
        seed ^= seed >> 17
        seed ^= seed << 5
        let white = (Double(seed) / Double(UInt32.max) * 2 - 1)
        filteredNoise = filteredNoise * 0.992 + white * 0.008
        let swell = 0.62 + 0.38 * sin(2 * .pi * t / 9.0)
        let low = sin(2 * .pi * 54 * t) * 0.075 + sin(2 * .pi * 81 * t + 0.4) * 0.042
        let water = filteredNoise * 0.34 + sin(2 * .pi * 0.22 * t) * 0.035
        var bubbles = 0.0
        for event in 0..<6 {
            let start = Double(event) * 2.8 + 0.8
            let dt = t - start
            if dt >= 0 && dt < 0.42 {
                let envelope = exp(-dt * 7.0)
                let frequency = 420 + 460 * dt
                bubbles += sin(2 * .pi * frequency * dt) * envelope * 0.12
            }
        }
        // Periodic envelope reaches zero at both ends for a clean loop point.
        let edge = min(1.0, min(t / 0.22, (Double(seconds) - t) / 0.22))
        let value = (low + water * swell + bubbles) * max(0, edge) * 0.56
        var sample = Int16(max(-1, min(1, value)) * Double(Int16.max)).littleEndian
        withUnsafeBytes(of: &sample) { pcm.append(contentsOf: $0) }
    }

    var header = Data()
    func appendASCII(_ text: String) { header.append(contentsOf: text.utf8) }
    func appendLE<T: FixedWidthInteger>(_ value: T) {
        var little = value.littleEndian
        withUnsafeBytes(of: &little) { header.append(contentsOf: $0) }
    }
    appendASCII("RIFF")
    appendLE(UInt32(36 + pcm.count))
    appendASCII("WAVE")
    appendASCII("fmt ")
    appendLE(UInt32(16))
    appendLE(UInt16(1))
    appendLE(UInt16(1))
    appendLE(sampleRate)
    appendLE(sampleRate * 2)
    appendLE(UInt16(2))
    appendLE(UInt16(16))
    appendASCII("data")
    appendLE(UInt32(pcm.count))
    header.append(pcm)
    try header.write(to: root.appendingPathComponent("ambient/underwater_glimmer.wav"), options: .atomic)
}

do {
    try savePNG(drawWaterScene(dark: false), to: assets.appendingPathComponent("ocean_light.png"))
    try savePNG(drawWaterScene(dark: true), to: assets.appendingPathComponent("ocean_dark.png"))
    try savePNG(drawTexture(dark: false), to: assets.appendingPathComponent("paper_light.png"))
    try savePNG(drawTexture(dark: true), to: assets.appendingPathComponent("paper_dark.png"))
    try savePNG(drawIcon(kind: "carp"), to: assets.appendingPathComponent("icon_carp.png"))
    try savePNG(drawIcon(kind: "gate"), to: assets.appendingPathComponent("icon_dragon_gate.png"))
    try savePNG(drawIcon(kind: "bubble"), to: assets.appendingPathComponent("icon_bubbles.png"))
    try savePNG(drawIcon(kind: "wave"), to: assets.appendingPathComponent("icon_wave.png"))
    try savePNG(drawIcon(kind: "coral"), to: assets.appendingPathComponent("icon_coral.png"))
    try drawPreview()
    try writeAmbientWave()
    print("Generated 9 original PNG assets, a looping underwater WAV, and the theme preview.")
} catch {
    fputs("Asset generation failed: \(error)\n", stderr)
    exit(1)
}
