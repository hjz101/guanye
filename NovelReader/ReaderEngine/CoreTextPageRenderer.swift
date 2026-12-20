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

        let defaultAccent = config.resolvedAccentUIColor
        let inkColor = config.resolvedTextUIColor
        let secondaryInk = config.resolvedSecondaryUIColor
        let paperColor = config.resolvedBackgroundUIColor
        let css = config.resolvedCSS
        let ttsAccent = config.ttsHighlightHex.flatMap { UIColor(hexString: $0) } ?? defaultAccent

        // Pre-pass: draw unified multi-line CSS/SVG boxes for Chapter Title and God Comment blocks
        // so wrapped multi-line titles & god comments render as ONE cohesive card instead of split per-line strips.
        var idx = 0
        while idx < lineCount {
            let line = lines[idx] as! CTLine
            if lineHasAttribute(line, key: .novelChapterTitleLine) && css.chapterTitle.hasBoxDecoration {
                let startIdx = idx
                var endIdx = idx
                while endIdx + 1 < lineCount && lineHasAttribute(lines[endIdx + 1] as! CTLine, key: .novelChapterTitleLine) {
                    endIdx += 1
                }
                var topAscent: CGFloat = 0, topDescent: CGFloat = 0, topLeading: CGFloat = 0
                _ = CTLineGetTypographicBounds(lines[startIdx] as! CTLine, &topAscent, &topDescent, &topLeading)
                var botAscent: CGFloat = 0, botDescent: CGFloat = 0, botLeading: CGFloat = 0
                _ = CTLineGetTypographicBounds(lines[endIdx] as! CTLine, &botAscent, &botDescent, &botLeading)

                let pad = css.chapterTitle.padding
                let boxMinY = origins[endIdx].y - botDescent - max(2, pad.bottom)
                let boxMaxY = origins[startIdx].y + topAscent + max(2, pad.top)
                let titleBox = CGRect(x: 0, y: boxMinY, width: drawWidth, height: max(8, boxMaxY - boxMinY))
                ReaderCSSBoxRenderer.drawInCoreTextContext(
                    ctx,
                    block: css.chapterTitle,
                    rect: titleBox,
                    accent: defaultAccent,
                    ink: inkColor,
                    secondaryInk: secondaryInk,
                    paper: paperColor
                )
                idx = endIdx + 1
                continue
            }

            if lineHasAttribute(line, key: .novelCommentBubbleKind, equals: "god") && (css.godComment.hasBoxDecoration || css.godCommentTag.hasBoxDecoration) {
                let anchorID = lineAttributeString(line, key: .novelCommentAnchorID)
                let startIdx = idx
                var endIdx = idx
                while endIdx + 1 < lineCount {
                    let nextLine = lines[endIdx + 1] as! CTLine
                    guard lineHasAttribute(nextLine, key: .novelCommentBubbleKind, equals: "god"),
                          lineAttributeString(nextLine, key: .novelCommentAnchorID) == anchorID else { break }
                    endIdx += 1
                }
                if css.godComment.hasBoxDecoration {
                    var topAscent: CGFloat = 0, topDescent: CGFloat = 0, topLeading: CGFloat = 0
                    _ = CTLineGetTypographicBounds(lines[startIdx] as! CTLine, &topAscent, &topDescent, &topLeading)
                    var botAscent: CGFloat = 0, botDescent: CGFloat = 0, botLeading: CGFloat = 0
                    _ = CTLineGetTypographicBounds(lines[endIdx] as! CTLine, &botAscent, &botDescent, &botLeading)

                    let pad = css.godComment.padding
                    let boxMinY = origins[endIdx].y - botDescent - max(3, pad.bottom)
                    let boxMaxY = origins[startIdx].y + topAscent + max(3, pad.top)
                    let godBox = CGRect(x: 0, y: boxMinY, width: drawWidth, height: max(12, boxMaxY - boxMinY))
                    ReaderCSSBoxRenderer.drawInCoreTextContext(
                        ctx,
                        block: css.godComment,
                        rect: godBox,
                        accent: defaultAccent,
                        ink: inkColor,
                        secondaryInk: secondaryInk,
                        paper: paperColor
                    )
                }
                if css.godCommentTag.hasBoxDecoration {
                    drawGodCommentTagBox(
                        in: ctx,
                        line: lines[startIdx] as! CTLine,
                        origin: origins[startIdx],
                        block: css.godCommentTag,
                        accent: defaultAccent,
                        ink: inkColor,
                        secondaryInk: secondaryInk,
                        paper: paperColor
                    )
                }
                idx = endIdx + 1
                continue
            }

            if lineHasAttribute(line, key: .novelCommentBubbleKind, equals: "chapter") && config.commentStyle.chapterBar.isEnabled {
                let startIdx = idx
                var endIdx = idx
                var headerEndIdx: Int?
                while endIdx + 1 < lineCount {
                    let nextLine = lines[endIdx + 1] as! CTLine
                    guard lineHasAttribute(nextLine, key: .novelCommentBubbleKind, equals: "chapter") else { break }
                    endIdx += 1
                }
                for k in startIdx...endIdx {
                    if lineHasAttribute(lines[k] as! CTLine, key: .novelChapterBarRole, equals: "header") {
                        headerEndIdx = k
                    }
                }
                var topAscent: CGFloat = 0, topDescent: CGFloat = 0, topLeading: CGFloat = 0
                _ = CTLineGetTypographicBounds(lines[startIdx] as! CTLine, &topAscent, &topDescent, &topLeading)
                var botAscent: CGFloat = 0, botDescent: CGFloat = 0, botLeading: CGFloat = 0
                _ = CTLineGetTypographicBounds(lines[endIdx] as! CTLine, &botAscent, &botDescent, &botLeading)

                let bar = config.commentStyle.chapterBar
                let padV: CGFloat = bar.style == .minimalBanner ? 9 : 13
                let boxMinY = origins[endIdx].y - botDescent - padV
                let boxMaxY = origins[startIdx].y + topAscent + padV
                let chapterBox = CGRect(x: 0, y: boxMinY, width: drawWidth, height: max(44, boxMaxY - boxMinY))

                let dividerY: CGFloat? = {
                    guard let hIdx = headerEndIdx, hIdx < endIdx else { return nil }
                    var hAscent: CGFloat = 0, hDescent: CGFloat = 0, hLeading: CGFloat = 0
                    _ = CTLineGetTypographicBounds(lines[hIdx] as! CTLine, &hAscent, &hDescent, &hLeading)
                    var nextAscent: CGFloat = 0, nextDescent: CGFloat = 0, nextLeading: CGFloat = 0
                    _ = CTLineGetTypographicBounds(lines[hIdx + 1] as! CTLine, &nextAscent, &nextDescent, &nextLeading)
                    let headerBottom = origins[hIdx].y - hDescent
                    let nextTop = origins[hIdx + 1].y + nextAscent
                    return (headerBottom + nextTop) * 0.5
                }()

                drawChapterCommentGlassBar(
                    in: ctx,
                    rect: chapterBox,
                    dividerY: dividerY,
                    bar: bar,
                    isDark: config.resolvedIsDark,
                    accent: bar.accentColorHex.flatMap { UIColor(hexString: $0) } ?? defaultAccent,
                    ink: bar.textColorHex.flatMap { UIColor(hexString: $0) } ?? inkColor,
                    secondaryInk: secondaryInk,
                    paper: paperColor
                )

                idx = endIdx + 1
                continue
            }

            if let bubbleSide = lineDialogueBubbleSide(line) {
                let targetParaIdx = lineParagraphIndexStatic(line)
                let targetSegID = lineDialogueBubbleSegmentID(line)
                let speakerName = lineAttributeString(line, key: .novelDialogueSpeakerName)
                let startIdx = idx
                var endIdx = idx
                while endIdx + 1 < lineCount {
                    let nextLine = lines[endIdx + 1] as! CTLine
                    guard lineDialogueBubbleSide(nextLine) == bubbleSide,
                          lineParagraphIndexStatic(nextLine) == targetParaIdx,
                          lineDialogueBubbleSegmentID(nextLine) == targetSegID else { break }
                    endIdx += 1
                }
                var topAscent: CGFloat = 0, topDescent: CGFloat = 0, topLeading: CGFloat = 0
                _ = CTLineGetTypographicBounds(lines[startIdx] as! CTLine, &topAscent, &topDescent, &topLeading)
                var botAscent: CGFloat = 0, botDescent: CGFloat = 0, botLeading: CGFloat = 0
                _ = CTLineGetTypographicBounds(lines[endIdx] as! CTLine, &botAscent, &botDescent, &botLeading)

                var minLineX = drawWidth
                var maxLineRight: CGFloat = 0
                for k in startIdx...endIdx {
                    let kLine = lines[k] as! CTLine
                    let kWidth = CGFloat(CTLineGetTypographicBounds(kLine, nil, nil, nil))
                    minLineX = min(minLineX, origins[k].x)
                    maxLineRight = max(maxLineRight, origins[k].x + kWidth)
                }

                let textMinY = origins[endIdx].y - botDescent
                let textMaxY = origins[startIdx].y + topAscent
                drawStyledDialogueBlock(
                    in: ctx,
                    style: config.dialogueHighlightStyle,
                    side: bubbleSide,
                    speaker: speakerName,
                    textMinY: textMinY,
                    textMaxY: textMaxY,
                    firstLineBaselineY: origins[startIdx].y,
                    minLineX: minLineX,
                    maxLineRight: maxLineRight,
                    drawWidth: drawWidth,
                    config: config
                )
                idx = endIdx + 1
                continue
            }

            if let blockKind = lineAttributeString(line, key: .novelImmersiveBlockKind), blockKind != "dialogue" {
                let targetParaIdx = lineParagraphIndexStatic(line)
                let startIdx = idx
                var endIdx = idx
                while endIdx + 1 < lineCount {
                    let nextLine = lines[endIdx + 1] as! CTLine
                    guard lineAttributeString(nextLine, key: .novelImmersiveBlockKind) == blockKind,
                          lineParagraphIndexStatic(nextLine) == targetParaIdx else { break }
                    endIdx += 1
                }
                var topAscent: CGFloat = 0, topDescent: CGFloat = 0, topLeading: CGFloat = 0
                _ = CTLineGetTypographicBounds(lines[startIdx] as! CTLine, &topAscent, &topDescent, &topLeading)
                var botAscent: CGFloat = 0, botDescent: CGFloat = 0, botLeading: CGFloat = 0
                _ = CTLineGetTypographicBounds(lines[endIdx] as! CTLine, &botAscent, &botDescent, &botLeading)

                var minLineX = drawWidth
                var maxLineRight: CGFloat = 0
                for k in startIdx...endIdx {
                    let kLine = lines[k] as! CTLine
                    let kWidth = CGFloat(CTLineGetTypographicBounds(kLine, nil, nil, nil))
                    minLineX = min(minLineX, origins[k].x)
                    maxLineRight = max(maxLineRight, origins[k].x + kWidth)
                }

                let textMinY = origins[endIdx].y - botDescent
                let textMaxY = origins[startIdx].y + topAscent
                drawImmersiveGlassBlock(
                    in: ctx,
                    kind: blockKind,
                    textMinY: textMinY,
                    textMaxY: textMaxY,
                    minLineX: minLineX,
                    maxLineRight: maxLineRight,
                    drawWidth: drawWidth,
                    config: config
                )
                idx = endIdx + 1
                continue
            }
            idx += 1
        }

        // Pre-pass 2: Leading Liquid Glass luminous heat bar for high-comment paragraphs
        if config.immersiveEffects.hotParagraphGlowBarEnabled {
            var hIdx = 0
            while hIdx < lineCount {
                let line = lines[hIdx] as! CTLine
                guard let intensity = lineHotCommentIntensity(line), intensity > 0.01 else {
                    hIdx += 1
                    continue
                }
                let targetParaIdx = lineParagraphIndexStatic(line)
                let startIdx = hIdx
                var endIdx = hIdx
                while endIdx + 1 < lineCount {
                    let nextLine = lines[endIdx + 1] as! CTLine
                    guard lineParagraphIndexStatic(nextLine) == targetParaIdx,
                          (lineHotCommentIntensity(nextLine) ?? 0) > 0.01 else { break }
                    endIdx += 1
                }
                var topAscent: CGFloat = 0, topDescent: CGFloat = 0, topLeading: CGFloat = 0
                _ = CTLineGetTypographicBounds(lines[startIdx] as! CTLine, &topAscent, &topDescent, &topLeading)
                var botAscent: CGFloat = 0, botDescent: CGFloat = 0, botLeading: CGFloat = 0
                _ = CTLineGetTypographicBounds(lines[endIdx] as! CTLine, &botAscent, &botDescent, &botLeading)

                let barMinY = origins[endIdx].y - botDescent - 1
                let barMaxY = origins[startIdx].y + topAscent + 1
                let barRect = CGRect(x: -8.5, y: barMinY, width: 3.0, height: max(12, barMaxY - barMinY))
                drawHotParagraphGlowBar(in: ctx, rect: barRect, intensity: intensity, config: config)
                hIdx = endIdx + 1
            }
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

            // 0d. Highlighter-band dialogue brushstroke (lower-half translucent wash, zero reflow)
            if config.dialogueHighlightStyle == .highlighterBand {
                let hiRuns = CTLineGetGlyphRuns(line) as NSArray
                for r in 0..<hiRuns.count {
                    let run = hiRuns[r] as! CTRun
                    let attrs = CTRunGetAttributes(run) as NSDictionary
                    guard let hiColor = attrs[NSAttributedString.Key.novelDialogueHighlighterColor] as? UIColor else { continue }
                    let runRange = CTRunGetStringRange(run)
                    guard runRange.length > 0 else { continue }
                    let startX = origin.x + CTLineGetOffsetForStringIndex(line, runRange.location, nil)
                    let endX = origin.x + CTLineGetOffsetForStringIndex(line, runRange.location + runRange.length, nil)
                    var rAscent: CGFloat = 0, rDescent: CGFloat = 0, rLeading: CGFloat = 0
                    _ = CTRunGetTypographicBounds(run, CFRange(location: 0, length: 0), &rAscent, &rDescent, &rLeading)
                    let bandHeight = max(6, (rAscent + rDescent) * 0.56)
                    let bandRect = CGRect(
                        x: startX - 1.5,
                        y: origin.y - rDescent - 1.0,
                        width: max(4, (endX - startX) + 3.0),
                        height: bandHeight
                    )
                    ctx.setFillColor(hiColor.withAlphaComponent(config.resolvedIsDark ? 0.28 : 0.34).cgColor)
                    ctx.addPath(UIBezierPath(roundedRect: bandRect, cornerRadius: 3.0).cgPath)
                    ctx.fillPath()
                }
            }

            // 1. Custom HighlightRule soft rounded tint, highlighter stroke & Liquid Glass micro-pill runs
            if !config.highlightRules.isEmpty {
                let runs = CTLineGetGlyphRuns(line) as NSArray
                for r in 0..<runs.count {
                    let run = runs[r] as! CTRun
                    let attrs = CTRunGetAttributes(run) as NSDictionary
                    let bgColor = attrs[NSAttributedString.Key.novelRuleHighlightBackgroundColor] as? UIColor
                    let glassPillColor = attrs[NSAttributedString.Key.novelRuleHighlightGlassPillColor] as? UIColor
                    let strokeColor = attrs[NSAttributedString.Key.novelRuleHighlightStrokeColor] as? UIColor
                    guard bgColor != nil || glassPillColor != nil || strokeColor != nil else { continue }
                    let runRange = CTRunGetStringRange(run)
                    guard runRange.length > 0 else { continue }
                    let startX = origin.x + CTLineGetOffsetForStringIndex(line, runRange.location, nil)
                    let endX = origin.x + CTLineGetOffsetForStringIndex(line, runRange.location + runRange.length, nil)
                    var rAscent: CGFloat = 0
                    var rDescent: CGFloat = 0
                    var rLeading: CGFloat = 0
                    _ = CTRunGetTypographicBounds(run, CFRange(location: 0, length: 0), &rAscent, &rDescent, &rLeading)
                    if let glassColor = glassPillColor {
                        let pill = CGRect(
                            x: startX - 3.0,
                            y: origin.y - rDescent - 1.5,
                            width: max(8, (endX - startX) + 6.0),
                            height: rAscent + rDescent + 3.2
                        )
                        let radius = min(pill.height * 0.48, 10)
                        let pillPath = UIBezierPath(roundedRect: pill, cornerRadius: radius).cgPath
                        ctx.saveGState()
                        ctx.addPath(pillPath)
                        ctx.setFillColor(glassColor.withAlphaComponent(config.resolvedIsDark ? 0.24 : 0.16).cgColor)
                        ctx.fillPath()

                        ctx.saveGState()
                        ctx.addPath(pillPath)
                        ctx.clip()
                        let topSheen = UIColor.white.withAlphaComponent(config.resolvedIsDark ? 0.16 : 0.46).cgColor
                        let clearCol = UIColor.clear.cgColor
                        if let grad = CGGradient(
                            colorsSpace: CGColorSpaceCreateDeviceRGB(),
                            colors: [topSheen, clearCol] as CFArray,
                            locations: [0.0, 0.55]
                        ) {
                            ctx.drawLinearGradient(
                                grad,
                                start: CGPoint(x: pill.midX, y: pill.maxY),
                                end: CGPoint(x: pill.midX, y: pill.minY),
                                options: []
                            )
                        }
                        ctx.restoreGState()

                        ctx.setStrokeColor(glassColor.withAlphaComponent(config.resolvedIsDark ? 0.52 : 0.38).cgColor)
                        ctx.setLineWidth(0.75)
                        ctx.addPath(pillPath)
                        ctx.strokePath()
                        ctx.restoreGState()
                    } else if let hiStroke = strokeColor {
                        let bandHeight = max(6, (rAscent + rDescent) * 0.54)
                        let bandRect = CGRect(
                            x: startX - 1.5,
                            y: origin.y - rDescent - 1.0,
                            width: max(4, (endX - startX) + 3.0),
                            height: bandHeight
                        )
                        ctx.setFillColor(hiStroke.withAlphaComponent(config.resolvedIsDark ? 0.30 : 0.34).cgColor)
                        ctx.addPath(UIBezierPath(roundedRect: bandRect, cornerRadius: 3.0).cgPath)
                        ctx.fillPath()
                    } else if let hiColor = bgColor {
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
            }

            // 2. Paragraph comment inline bubble framing + positioned label (CSS box / SVG / custom offset)
            let runs = CTLineGetGlyphRuns(line) as NSArray
            for r in 0..<runs.count {
                let run = runs[r] as! CTRun
                let attrs = CTRunGetAttributes(run) as NSDictionary
                guard (attrs[NSAttributedString.Key.novelCommentBubbleKind] as? String) == "paragraph",
                      let payload = attrs[NSAttributedString.Key.novelCommentBubblePayload] as? ParagraphBubbleRunPayload else {
                    continue
                }
                let runRange = CTRunGetStringRange(run)
                guard runRange.length > 0 else { continue }
                // Only draw once on the non-zero-width head run, ignoring zero-width tail runs.
                let runWidth = CGFloat(CTRunGetTypographicBounds(run, CFRange(location: 0, length: 0), nil, nil, nil))
                guard runWidth > 0.5 else { continue }
                let startX = origin.x + CTLineGetOffsetForStringIndex(line, runRange.location, nil)
                let bRect = CGRect(
                    x: startX,
                    y: origin.y + payload.bubbleBottomFromBaseline,
                    width: payload.bubbleWidth,
                    height: payload.bubbleHeight
                )

                if payload.hasBoxDecoration {
                    ReaderCSSBoxRenderer.drawInCoreTextContext(
                        ctx,
                        block: css.commentBubble,
                        rect: bRect,
                        accent: defaultAccent,
                        ink: inkColor,
                        secondaryInk: secondaryInk,
                        paper: paperColor
                    )
                }

                let badgeLine = CTLineCreateWithAttributedString(payload.badgeAttributedText)
                var textAscent: CGFloat = 0
                var textDescent: CGFloat = 0
                var textLeading: CGFloat = 0
                let textWidth = CGFloat(CTLineGetTypographicBounds(badgeLine, &textAscent, &textDescent, &textLeading))
                let textX = bRect.midX - textWidth * 0.5 + payload.textShiftX
                // CoreText is Y-up while positive `textShiftY` moves visually downward (matching SwiftUI).
                let textBaselineY = bRect.midY - (textAscent - textDescent) * 0.5 - payload.textShiftY

                ctx.saveGState()
                ctx.textMatrix = .identity
                ctx.textPosition = CGPoint(x: textX, y: textBaselineY)
                CTLineDraw(badgeLine, ctx)
                ctx.restoreGState()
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

        let lines = CTFrameGetLines(frame) as? [CTLine] ?? []
        let lineCount = lines.count
        guard lineCount > 0 else { return nil }

        var origins = [CGPoint](repeating: .zero, count: lineCount)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)

        // Full-width hit zone for the chapter-end glass bar so tapping anywhere inside the card expands comments.
        var chapterStart: Int?
        var chapterEnd: Int?
        var chapterAnchorID: String?
        for i in 0..<lineCount {
            let line = lines[i]
            if lineHasAttribute(line, key: .novelCommentBubbleKind, equals: "chapter") {
                if chapterStart == nil {
                    chapterStart = i
                    chapterAnchorID = lineAttributeString(line, key: .novelCommentAnchorID)
                }
                chapterEnd = i
            }
        }
        if let start = chapterStart, let end = chapterEnd, let chapterAnchorID,
           start < lineCount, end < lineCount {
            var topAscent: CGFloat = 0, topDescent: CGFloat = 0, topLeading: CGFloat = 0
            _ = CTLineGetTypographicBounds(lines[start], &topAscent, &topDescent, &topLeading)
            var botAscent: CGFloat = 0, botDescent: CGFloat = 0, botLeading: CGFloat = 0
            _ = CTLineGetTypographicBounds(lines[end], &botAscent, &botDescent, &botLeading)
            let boxMinY = origins[end].y - botDescent - 16
            let boxMaxY = origins[start].y + topAscent + 16
            if localX >= -6 && localX <= drawRect.width + 6 && localY >= boxMinY && localY <= boxMaxY {
                return chapterAnchorID
            }
        }

        for i in 0..<lineCount {
            let line = lines[i]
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
                if let anchorID = (attributedText.attribute(.novelCommentAnchorID, at: candidate, effectiveRange: nil) as? String)
                    ?? (attributedText.attribute(.novelCommentBubblePayload, at: candidate, effectiveRange: nil) as? ParagraphBubbleRunPayload)?.anchorID {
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
