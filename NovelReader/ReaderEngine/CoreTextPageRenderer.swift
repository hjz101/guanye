import CoreText
import UIKit

/// Stateless, thread-safe CoreText decoration renderer and hit-tester shared between
/// background pre-rendering (`ReaderPageRenderCache`) and live page interaction.
enum CoreTextPageRenderer {
    nonisolated static func drawCustomDecorations(
        for frame: CTFrame,
        in ctx: CGContext,
        drawWidth: CGFloat,
        config: ReaderTypographyConfig,
        highlightedParagraphIndex: Int?,
        paragraphHighlights: [Int: String],
        ttsSpokenParagraphIndex: Int?
    ) {
        let lines = CTFrameGetLines(frame) as NSArray
        let lineCount = lines.count
        guard lineCount > 0 else { return }

        var origins = [CGPoint](repeating: .zero, count: lineCount)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)

        let defaultAccent = config.resolvedIsDark
            ? UIColor(red: 0.88, green: 0.44, blue: 0.36, alpha: 1)
            : UIColor(red: 0.72, green: 0.24, blue: 0.17, alpha: 1)
        let cStyle = config.commentStyle
        let bubbleAlpha = CGFloat(min(max(cStyle.bubbleOpacity, 0.35), 1.0))
        let accentText = (cStyle.bubbleTextHex.flatMap { UIColor(hexString: $0) } ?? defaultAccent)
            .withAlphaComponent(bubbleAlpha)
        let bubbleFill = (cStyle.bubbleFillHex.flatMap { UIColor(hexString: $0) } ?? accentText.withAlphaComponent(0.14))
            .withAlphaComponent(cStyle.bubbleFillHex != nil ? bubbleAlpha : 0.14 * bubbleAlpha)
        let bubbleBorder = (cStyle.bubbleBorderHex.flatMap { UIColor(hexString: $0) } ?? accentText.withAlphaComponent(0.55))
            .withAlphaComponent(0.55 * bubbleAlpha)
        let ttsAccent = config.ttsHighlightHex.flatMap { UIColor(hexString: $0) } ?? defaultAccent

        func lineHasAttribute(_ line: CTLine, key: NSAttributedString.Key, equals expected: String? = nil) -> Bool {
            let runs = CTLineGetGlyphRuns(line) as NSArray
            for r in 0..<runs.count {
                let run = runs[r] as! CTRun
                let attrs = CTRunGetAttributes(run) as NSDictionary
                if let val = attrs[key] {
                    if let expected {
                        if let str = val as? String, str == expected { return true }
                    } else {
                        return true
                    }
                }
            }
            return false
        }

        func lineParagraphIndex(_ line: CTLine) -> Int? {
            let runs = CTLineGetGlyphRuns(line) as NSArray
            for r in 0..<runs.count {
                let run = runs[r] as! CTRun
                let attrs = CTRunGetAttributes(run) as NSDictionary
                if let idx = attrs[NSAttributedString.Key.novelParagraphIndex] as? Int {
                    return idx
                }
            }
            return nil
        }

        for i in 0..<lineCount {
            let line = lines[i] as! CTLine
            let origin = origins[i]
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            let lineWidth = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)

            let pIdx = lineParagraphIndex(line)

            // 0a. Permanent user multi-color highlights (soft ink tint + classic underline)
            if let pIdx, let hex = paragraphHighlights[pIdx], let hiColor = UIColor(hexString: hex) {
                let hiRect = CGRect(
                    x: origin.x - 2,
                    y: origin.y - descent - 1.5,
                    width: min(drawWidth - origin.x + 4, lineWidth + 4),
                    height: ascent + descent + 3
                )
                ctx.setFillColor(hiColor.withAlphaComponent(config.resolvedIsDark ? 0.22 : 0.14).cgColor)
                ctx.addPath(UIBezierPath(roundedRect: hiRect, cornerRadius: 4).cgPath)
                ctx.fillPath()

                ctx.setStrokeColor(hiColor.withAlphaComponent(config.resolvedIsDark ? 0.78 : 0.65).cgColor)
                ctx.setLineWidth(1.4)
                let ulY = origin.y - descent - 1.0
                ctx.move(to: CGPoint(x: origin.x, y: ulY))
                ctx.addLine(to: CGPoint(x: min(drawWidth, origin.x + lineWidth), y: ulY))
                ctx.strokePath()
            }

            // 0b. Live TTS spoken paragraph highlight (auto-follow reading cursor with configurable style & color)
            if let ttsIdx = ttsSpokenParagraphIndex, pIdx == ttsIdx {
                switch config.ttsHighlightStyle {
                case .tintPill:
                    let ttsRect = CGRect(
                        x: origin.x - 4,
                        y: origin.y - descent - 2,
                        width: min(drawWidth - origin.x + 8, lineWidth + 8),
                        height: ascent + descent + 4
                    )
                    ctx.setFillColor(ttsAccent.withAlphaComponent(config.resolvedIsDark ? 0.28 : 0.18).cgColor)
                    ctx.addPath(UIBezierPath(roundedRect: ttsRect, cornerRadius: 5).cgPath)
                    ctx.fillPath()
                case .underline:
                    let ulY = origin.y - descent - 1.5
                    ctx.setStrokeColor(ttsAccent.withAlphaComponent(config.resolvedIsDark ? 0.85 : 0.72).cgColor)
                    ctx.setLineWidth(1.8)
                    ctx.move(to: CGPoint(x: origin.x, y: ulY))
                    ctx.addLine(to: CGPoint(x: min(drawWidth, origin.x + lineWidth), y: ulY))
                    ctx.strokePath()
                case .leftBar:
                    let barRect = CGRect(x: -7, y: origin.y - descent - 1, width: 3.0, height: ascent + descent + 2)
                    ctx.setFillColor(ttsAccent.withAlphaComponent(0.88).cgColor)
                    ctx.addPath(UIBezierPath(roundedRect: barRect, cornerRadius: 1.5).cgPath)
                    ctx.fillPath()
                }
            }

            // 0c. Active long-pressed paragraph warm highlight
            if let targetPara = highlightedParagraphIndex, pIdx == targetPara {
                let hiRect = CGRect(
                    x: origin.x - 4,
                    y: origin.y - descent - 2,
                    width: min(drawWidth - origin.x + 8, lineWidth + 8),
                    height: ascent + descent + 4
                )
                let hiPath = UIBezierPath(roundedRect: hiRect, cornerRadius: 5)
                ctx.setFillColor(defaultAccent.withAlphaComponent(config.resolvedIsDark ? 0.24 : 0.14).cgColor)
                ctx.addPath(hiPath.cgPath)
                ctx.fillPath()
            }

            // 1. Chapter title decorative rules & banners
            let isTitleLine = lineHasAttribute(line, key: .novelChapterTitleLine)
            let nextIsTitleLine = (i + 1 < lineCount) && lineHasAttribute(lines[i + 1] as! CTLine, key: .novelChapterTitleLine)
            if isTitleLine && config.chapterTitleStyle.decoration == .bannerTint {
                let band = CGRect(
                    x: -6,
                    y: origin.y - descent - 4,
                    width: drawWidth + 12,
                    height: ascent + descent + 8
                )
                ctx.setFillColor(defaultAccent.withAlphaComponent(config.resolvedIsDark ? 0.16 : 0.09).cgColor)
                ctx.addPath(UIBezierPath(roundedRect: band, cornerRadius: 8).cgPath)
                ctx.fillPath()
            }
            if isTitleLine && !nextIsTitleLine {
                let ruleY = origin.y - descent - 7
                switch config.chapterTitleStyle.decoration {
                case .thinLine:
                    let w = min(drawWidth * 0.42, 128)
                    let x = config.chapterTitleStyle.alignment == .center ? (drawWidth - w) * 0.5 : 0
                    ctx.setFillColor(defaultAccent.withAlphaComponent(0.55).cgColor)
                    ctx.fill(CGRect(x: x, y: ruleY, width: w, height: 1.2))
                case .doubleBookLine:
                    ctx.setFillColor(defaultAccent.withAlphaComponent(0.52).cgColor)
                    ctx.fill(CGRect(x: 0, y: ruleY, width: drawWidth, height: 1.2))
                    ctx.setFillColor(defaultAccent.withAlphaComponent(0.28).cgColor)
                    ctx.fill(CGRect(x: 0, y: ruleY - 3.2, width: drawWidth, height: 0.7))
                case .diamondOrnament:
                    let cx = config.chapterTitleStyle.alignment == .center ? drawWidth * 0.5 : min(drawWidth * 0.28, 64)
                    let arm: CGFloat = min(drawWidth * 0.22, 54)
                    ctx.setFillColor(defaultAccent.withAlphaComponent(0.42).cgColor)
                    ctx.fill(CGRect(x: max(0, cx - arm - 8), y: ruleY, width: arm, height: 0.9))
                    ctx.fill(CGRect(x: cx + 8, y: ruleY, width: min(arm, drawWidth - cx - 8), height: 0.9))
                    let d = UIBezierPath()
                    d.move(to: CGPoint(x: cx, y: ruleY + 3.6))
                    d.addLine(to: CGPoint(x: cx + 3.6, y: ruleY + 0.4))
                    d.addLine(to: CGPoint(x: cx, y: ruleY - 2.8))
                    d.addLine(to: CGPoint(x: cx - 3.6, y: ruleY + 0.4))
                    d.close()
                    ctx.setFillColor(defaultAccent.withAlphaComponent(0.75).cgColor)
                    ctx.addPath(d.cgPath)
                    ctx.fillPath()
                case .none, .cinnabarStamp, .bannerTint:
                    break
                }
            }

            // 2. God comment line visual framing
            if lineHasAttribute(line, key: .novelCommentBubbleKind, equals: "god") {
                let box = CGRect(x: 0, y: origin.y - descent - 2.5, width: drawWidth, height: ascent + descent + 5)
                switch cStyle.godCommentStyle {
                case .accentBar:
                    let barPath = UIBezierPath(roundedRect: CGRect(x: 2, y: box.minY + 1, width: 2.6, height: max(8, box.height - 2)), cornerRadius: 1.3)
                    ctx.setFillColor(accentText.withAlphaComponent(0.85).cgColor)
                    ctx.addPath(barPath.cgPath)
                    ctx.fillPath()
                case .tintedCard:
                    let bgPath = UIBezierPath(roundedRect: box, cornerRadius: 6)
                    ctx.setFillColor(accentText.withAlphaComponent(0.08).cgColor)
                    ctx.addPath(bgPath.cgPath)
                    ctx.fillPath()
                case .classicBox:
                    let bgPath = UIBezierPath(roundedRect: box, cornerRadius: 4)
                    ctx.setFillColor(accentText.withAlphaComponent(0.04).cgColor)
                    ctx.addPath(bgPath.cgPath)
                    ctx.fillPath()
                    ctx.setStrokeColor(accentText.withAlphaComponent(0.32).cgColor)
                    ctx.setLineWidth(0.75)
                    ctx.addPath(bgPath.cgPath)
                    ctx.strokePath()
                }
            }

            // 2b. Custom HighlightRule soft rounded background tint runs
            if !config.highlightRules.isEmpty {
                let runs = CTLineGetGlyphRuns(line) as NSArray
                for r in 0..<runs.count {
                    let run = runs[r] as! CTRun
                    let attrs = CTRunGetAttributes(run) as NSDictionary
                    guard let hiColor = attrs[NSAttributedString.Key.novelRuleHighlightBackgroundColor] as? UIColor else {
                        continue
                    }
                    let runRange = CTRunGetStringRange(run)
                    guard runRange.length > 0 else { continue }
                    let startX = origin.x + CTLineGetOffsetForStringIndex(line, runRange.location, nil)
                    let endX = origin.x + CTLineGetOffsetForStringIndex(line, runRange.location + runRange.length, nil)
                    var rAscent: CGFloat = 0
                    var rDescent: CGFloat = 0
                    var rLeading: CGFloat = 0
                    _ = CTRunGetTypographicBounds(run, CFRange(location: 0, length: 0), &rAscent, &rDescent, &rLeading)
                    let pill = CGRect(
                        x: startX - 1.5,
                        y: origin.y - rDescent - 1.0,
                        width: max(4, (endX - startX) + 3.0),
                        height: rAscent + rDescent + 2.5
                    )
                    ctx.setFillColor(hiColor.withAlphaComponent(config.resolvedIsDark ? 0.28 : 0.20).cgColor)
                    ctx.addPath(UIBezierPath(roundedRect: pill, cornerRadius: 4).cgPath)
                    ctx.fillPath()
                }
            }

            // 3. Paragraph comment bubble framing (capsule / stamp)
            if cStyle.bubbleStyle == .capsule || cStyle.bubbleStyle == .stamp {
                let runs = CTLineGetGlyphRuns(line) as NSArray
                for r in 0..<runs.count {
                    let run = runs[r] as! CTRun
                    let attrs = CTRunGetAttributes(run) as NSDictionary
                    guard (attrs[NSAttributedString.Key.novelCommentBubbleKind] as? String) == "paragraph" else {
                        continue
                    }
                    let runRange = CTRunGetStringRange(run)
                    guard runRange.length > 0 else { continue }
                    let startX = origin.x + CTLineGetOffsetForStringIndex(line, runRange.location, nil)
                    let endX = origin.x + CTLineGetOffsetForStringIndex(line, runRange.location + runRange.length, nil)
                    var rAscent: CGFloat = 0
                    var rDescent: CGFloat = 0
                    var rLeading: CGFloat = 0
                    _ = CTRunGetTypographicBounds(run, CFRange(location: 0, length: 0), &rAscent, &rDescent, &rLeading)

                    let insetX: CGFloat = cStyle.bubbleStyle == .capsule ? 2.5 : 1.5
                    let bRect = CGRect(
                        x: startX + insetX,
                        y: origin.y - rDescent - 1.5,
                        width: max(16, (endX - startX) - insetX * 2),
                        height: rAscent + rDescent + 3.5
                    )
                    let cornerRadius: CGFloat = cStyle.bubbleStyle == .stamp
                        ? CGFloat(min(cStyle.bubbleCornerRadius, 4))
                        : CGFloat(min(max(cStyle.bubbleCornerRadius, 4), bRect.height * 0.5))
                    let path = UIBezierPath(roundedRect: bRect, cornerRadius: cornerRadius)

                    if cStyle.bubbleStyle == .capsule {
                        ctx.setFillColor(bubbleFill.cgColor)
                        ctx.addPath(path.cgPath)
                        ctx.fillPath()
                    } else {
                        ctx.setFillColor(bubbleFill.withAlphaComponent(0.08).cgColor)
                        ctx.addPath(path.cgPath)
                        ctx.fillPath()
                    }
                    ctx.setStrokeColor(bubbleBorder.cgColor)
                    ctx.setLineWidth(cStyle.bubbleStyle == .stamp ? 1.1 : 0.75)
                    ctx.addPath(path.cgPath)
                    ctx.strokePath()
                }
            }
        }
    }

    static func commentAnchorID(
        at point: CGPoint,
        frame: CTFrame,
        attributedText: NSAttributedString,
        drawRect: CGRect,
        safeTop: CGFloat
    ) -> String? {
        guard attributedText.length > 0 else { return nil }
        let localX = point.x - drawRect.minX
        let localY = (safeTop + drawRect.minY + drawRect.height) - point.y
        guard localX >= -12, localX <= drawRect.width + 24,
              localY >= -12, localY <= drawRect.height + 12 else {
            return nil
        }

        let lines = CTFrameGetLines(frame) as NSArray
        let lineCount = lines.count
        guard lineCount > 0 else { return nil }

        var origins = [CGPoint](repeating: .zero, count: lineCount)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)

        for i in 0..<lineCount {
            let line = lines[i] as! CTLine
            let origin = origins[i]
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            let lineWidth = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)

            let minY = origin.y - descent - 8
            let maxY = origin.y + ascent + 8
            guard localY >= minY && localY <= maxY else { continue }
            guard localX >= origin.x - 10 && localX <= origin.x + lineWidth + 24 else { continue }

            let lineRange = CTLineGetStringRange(line)
            guard lineRange.length > 0 else { continue }
            let rawIdx = CTLineGetStringIndexForPosition(line, CGPoint(x: max(0, localX - origin.x), y: 0))
            let minIdx = max(0, lineRange.location)
            let maxIdx = min(attributedText.length - 1, lineRange.location + lineRange.length - 1)
            guard minIdx <= maxIdx else { continue }

            let baseIdx = min(max(rawIdx, minIdx), maxIdx)
            for delta in [0, -1, 1, -2, 2, -3, 3, -4, 4] {
                let candidate = baseIdx + delta
                guard candidate >= minIdx && candidate <= maxIdx else { continue }
                if let anchorID = attributedText.attribute(.novelCommentAnchorID, at: candidate, effectiveRange: nil) as? String {
                    return anchorID
                }
            }
        }
        return nil
    }

    /// Maps a point to a UTF-16 character index in the page's attributed string.
    ///
    /// Uses the same coordinate convention as `paragraphIndex` (CoreText's Y is flipped via
    /// `safeTop + drawRect.minY + height`) and `CTLineGetStringIndexForPosition` for sub-line
    /// precision. Returns nil outside the drawn text so a tap in the margin never selects text.
    static func characterIndex(
        at point: CGPoint,
        frame: CTFrame,
        attributedText: NSAttributedString,
        drawRect: CGRect,
        safeTop: CGFloat
    ) -> Int? {
        guard attributedText.length > 0 else { return nil }
        let localX = point.x - drawRect.minX
        let localY = (safeTop + drawRect.minY + drawRect.height) - point.y
        guard localX >= -12, localX <= drawRect.width + 12,
              localY >= -12, localY <= drawRect.height + 12 else { return nil }

        let lines = CTFrameGetLines(frame) as NSArray
        let lineCount = lines.count
        guard lineCount > 0 else { return nil }
        var origins = [CGPoint](repeating: .zero, count: lineCount)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)

        for i in 0..<lineCount {
            let line = lines[i] as! CTLine
            let origin = origins[i]
            var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
            _ = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
            let minY = origin.y - descent - 10
            let maxY = origin.y + ascent + 10
            guard localY >= minY, localY <= maxY else { continue }

            // CTLineGetStringIndexForPosition expects a point in line-local coordinates (relative
            // to the line origin), not global page coordinates.
            let linePoint = CGPoint(x: localX - origin.x, y: localY - origin.y)
            let index = CTLineGetStringIndexForPosition(line, linePoint)
            guard index != kCFNotFound else { return nil }
            return min(max(0, index), attributedText.length)
        }
        return nil
    }

    static func paragraphIndex(
        at point: CGPoint,
        frame: CTFrame,
        attributedText: NSAttributedString,
        drawRect: CGRect,
        safeTop: CGFloat
    ) -> Int? {
        guard attributedText.length > 0 else { return nil }
        let localX = point.x - drawRect.minX
        let localY = (safeTop + drawRect.minY + drawRect.height) - point.y
        guard localX >= -12, localX <= drawRect.width + 12,
              localY >= -12, localY <= drawRect.height + 12 else {
            return nil
        }

        let lines = CTFrameGetLines(frame) as NSArray
        let lineCount = lines.count
        guard lineCount > 0 else { return nil }

        var origins = [CGPoint](repeating: .zero, count: lineCount)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)

        for i in 0..<lineCount {
            let line = lines[i] as! CTLine
            let origin = origins[i]
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            _ = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)

            let minY = origin.y - descent - 10
            let maxY = origin.y + ascent + 10
            guard localY >= minY && localY <= maxY else { continue }

            let runs = CTLineGetGlyphRuns(line) as NSArray
            for r in 0..<runs.count {
                let run = runs[r] as! CTRun
                let attrs = CTRunGetAttributes(run) as NSDictionary
                if let paraIdx = attrs[NSAttributedString.Key.novelParagraphIndex] as? Int {
                    return paraIdx
                }
            }
        }
        return nil
    }
}
