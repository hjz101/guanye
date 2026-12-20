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

    private static func lineAttributeString(_ line: CTLine, key: NSAttributedString.Key) -> String? {
        let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
        for run in runs {
            let attrs = CTRunGetAttributes(run) as NSDictionary
            if let str = attrs[key] as? String { return str }
        }
        return nil
    }

    private static func lineHasAttribute(_ line: CTLine, key: NSAttributedString.Key, equals expected: String? = nil) -> Bool {
        let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
        for run in runs {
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

    private static func lineDialogueBubbleSide(_ line: CTLine) -> DialogueBubbleSide? {
        let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
        for run in runs {
            let attrs = CTRunGetAttributes(run) as NSDictionary
            if let raw = attrs[NSAttributedString.Key.novelDialogueBubbleSide] as? Int,
               let side = DialogueBubbleSide(rawValue: raw) {
                return side
            }
        }
        return nil
    }

    private static func lineDialogueBubbleSegmentID(_ line: CTLine) -> Int? {
        let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
        for run in runs {
            let attrs = CTRunGetAttributes(run) as NSDictionary
            if let segID = attrs[NSAttributedString.Key.novelDialogueBubbleSegmentID] as? Int {
                return segID
            }
        }
        return nil
    }

    private static func lineParagraphIndexStatic(_ line: CTLine) -> Int? {
        let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
        for run in runs {
            let attrs = CTRunGetAttributes(run) as NSDictionary
            if let idx = attrs[NSAttributedString.Key.novelParagraphIndex] as? Int {
                return idx
            }
        }
        return nil
    }

    private static func makeDialogueBubblePath(in rect: CGRect, side: DialogueBubbleSide) -> CGPath {
        let maxR = min(rect.width * 0.45, rect.height * 0.45)
        let largeR = min(15, maxR)
        let tailR = min(5, maxR)
        // CoreText Y-up: maxY is visual top, minY is visual bottom.
        let topLeftR = (side == .left) ? tailR : largeR
        let topRightR = (side == .right) ? tailR : largeR
        let botLeftR = largeR
        let botRightR = largeR

        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.minX + botLeftR, y: rect.minY))
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: botRightR)
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY), radius: topRightR)
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.minY), radius: topLeftR)
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY), radius: botLeftR)
        path.closeSubpath()
        return path
    }

    private static func drawStyledDialogueBlock(
        in ctx: CGContext,
        style: DialogueHighlightStyle,
        side: DialogueBubbleSide,
        speaker: String?,
        textMinY: CGFloat,
        textMaxY: CGFloat,
        firstLineBaselineY: CGFloat,
        minLineX: CGFloat,
        maxLineRight: CGFloat,
        drawWidth: CGFloat,
        config: ReaderTypographyConfig
    ) {
        let isDark = config.resolvedIsDark
        let ink = config.resolvedTextUIColor
        let accent = config.dialogueColorHex.flatMap { UIColor(hexString: $0) } ?? config.resolvedAccentUIColor
        let secondarySpeaker = isDark
            ? UIColor(red: 0.44, green: 0.66, blue: 0.78, alpha: 1)
            : UIColor(red: 0.28, green: 0.48, blue: 0.58, alpha: 1)
        let vermilion = isDark
            ? UIColor(red: 0.84, green: 0.33, blue: 0.25, alpha: 1)
            : UIColor(red: 0.72, green: 0.22, blue: 0.16, alpha: 1)

        switch style {
        case .liquidGlassBubbles:
            let padH: CGFloat = 13
            let padV: CGFloat = 8.5
            let boxMinY = textMinY - padV
            let boxMaxY = textMaxY + padV
            let minOppositeGap: CGFloat = min(44, drawWidth * 0.16)
            let boxLeft: CGFloat = (side == .right)
                ? max(minOppositeGap, min(drawWidth - 44, minLineX - padH))
                : 0
            let boxRight: CGFloat = (side == .right)
                ? drawWidth
                : min(drawWidth - minOppositeGap, max(44, maxLineRight + padH))
            let bubbleRect = CGRect(x: boxLeft, y: boxMinY, width: max(36, boxRight - boxLeft), height: max(28, boxMaxY - boxMinY))
            drawDialogueLiquidGlassBubble(in: ctx, rect: bubbleRect, side: side, config: config)

        case .bookQuoteBar:
            let padV: CGFloat = 6.5
            let rect = CGRect(x: 0, y: textMinY - padV, width: drawWidth, height: max(24, (textMaxY - textMinY) + padV * 2))
            ctx.saveGState()
            ctx.addPath(UIBezierPath(roundedRect: rect, cornerRadius: 7).cgPath)
            ctx.setFillColor(accent.withAlphaComponent(isDark ? 0.09 : 0.055).cgColor)
            ctx.fillPath()
            let barRect = CGRect(x: 1, y: rect.minY + 3.5, width: 2.8, height: max(10, rect.height - 7))
            ctx.addPath(UIBezierPath(roundedRect: barRect, cornerRadius: 1.4).cgPath)
            let barColor = (side == .right ? accent : accent.withAlphaComponent(0.62))
            ctx.setFillColor(barColor.withAlphaComponent(isDark ? 0.84 : 0.78).cgColor)
            ctx.fillPath()
            ctx.restoreGState()

        case .lightNovelBox:
            let padV: CGFloat = 9.5
            let hasSpeaker = !(speaker ?? "").isEmpty
            let topPad: CGFloat = hasSpeaker ? 12.5 : padV
            let rect = CGRect(x: 0, y: textMinY - padV, width: drawWidth, height: max(28, (textMaxY - textMinY) + padV + topPad))
            let tint = (side == .right ? accent : secondarySpeaker)
            let cardPath = UIBezierPath(roundedRect: rect, cornerRadius: 14).cgPath
            ctx.saveGState()
            ctx.addPath(cardPath)
            ctx.setFillColor((isDark ? UIColor(white: 0.16, alpha: 0.56) : UIColor.white.withAlphaComponent(0.66)).cgColor)
            ctx.fillPath()
            ctx.addPath(cardPath)
            ctx.setFillColor(tint.withAlphaComponent(isDark ? 0.12 : 0.045).cgColor)
            ctx.fillPath()
            ctx.setStrokeColor(tint.withAlphaComponent(isDark ? 0.36 : 0.28).cgColor)
            ctx.setLineWidth(0.9)
            ctx.addPath(cardPath)
            ctx.strokePath()
            if let speaker, !speaker.isEmpty {
                let badgeFont = UIFont.systemFont(ofSize: 10.5, weight: .semibold)
                let badgeText = NSAttributedString(string: speaker, attributes: [
                    .font: badgeFont,
                    .foregroundColor: isDark ? UIColor.white.withAlphaComponent(0.94) : tint
                ])
                let badgeLine = CTLineCreateWithAttributedString(badgeText)
                var bAsc: CGFloat = 0, bDesc: CGFloat = 0, bLead: CGFloat = 0
                let bW = CGFloat(CTLineGetTypographicBounds(badgeLine, &bAsc, &bDesc, &bLead))
                let pillW = bW + 16
                let pillH = max(17, bAsc + bDesc + 6)
                let pillRect = CGRect(x: rect.minX + 12, y: rect.maxY - pillH * 0.48, width: pillW, height: pillH)
                let pillPath = UIBezierPath(roundedRect: pillRect, cornerRadius: pillH * 0.5).cgPath
                ctx.addPath(pillPath)
                ctx.setFillColor((isDark ? UIColor(white: 0.18, alpha: 0.92) : UIColor.white.withAlphaComponent(0.92)).cgColor)
                ctx.fillPath()
                ctx.addPath(pillPath)
                ctx.setFillColor(tint.withAlphaComponent(isDark ? 0.32 : 0.14).cgColor)
                ctx.fillPath()
                ctx.setStrokeColor(tint.withAlphaComponent(isDark ? 0.48 : 0.34).cgColor)
                ctx.setLineWidth(0.75)
                ctx.addPath(pillPath)
                ctx.strokePath()
                ctx.textMatrix = .identity
                ctx.textPosition = CGPoint(x: pillRect.minX + 8, y: pillRect.midY - (bAsc - bDesc) * 0.5)
                CTLineDraw(badgeLine, ctx)
            }
            ctx.restoreGState()

        case .stageScript:
            let roleColor = (side == .right ? accent : secondarySpeaker)
            let hasSpeaker = !(speaker ?? "").isEmpty
            let dividerX: CGFloat = hasSpeaker ? 50 : 18
            ctx.saveGState()
            ctx.setStrokeColor(roleColor.withAlphaComponent(isDark ? 0.34 : 0.24).cgColor)
            ctx.setLineWidth(1.0)
            ctx.move(to: CGPoint(x: dividerX, y: textMinY))
            ctx.addLine(to: CGPoint(x: dividerX, y: textMaxY))
            ctx.strokePath()
            let labelStr = (hasSpeaker ? speaker! : "「")
            let labelFont = UIFont.systemFont(ofSize: hasSpeaker ? 11.5 : 13.5, weight: .semibold)
            let labelAttr = NSAttributedString(string: labelStr, attributes: [
                .font: labelFont,
                .foregroundColor: roleColor.withAlphaComponent(hasSpeaker ? 1.0 : 0.78)
            ])
            let labelLine = CTLineCreateWithAttributedString(labelAttr)
            let labelW = CGFloat(CTLineGetTypographicBounds(labelLine, nil, nil, nil))
            ctx.textMatrix = .identity
            ctx.textPosition = CGPoint(x: max(0, dividerX - 6 - labelW), y: firstLineBaselineY)
            CTLineDraw(labelLine, ctx)
            ctx.restoreGState()

        case .magazineInterview:
            let padV: CGFloat = 7.5
            let leftX: CGFloat = (side == .right) ? 14 : 2
            let rightX: CGFloat = (side == .right) ? (drawWidth - 2) : (drawWidth - 14)
            let rect = CGRect(x: leftX, y: textMinY - padV, width: max(40, rightX - leftX), height: max(26, (textMaxY - textMinY) + padV * 2))
            let path = UIBezierPath(roundedRect: rect, cornerRadius: 13).cgPath
            ctx.saveGState()
            ctx.addPath(path)
            ctx.setFillColor((isDark ? UIColor.white.withAlphaComponent(0.03) : UIColor.white.withAlphaComponent(0.32)).cgColor)
            ctx.fillPath()
            let strokeCol = (side == .right ? accent : ink).withAlphaComponent(isDark ? 0.30 : 0.20)
            ctx.setStrokeColor(strokeCol.cgColor)
            ctx.setLineWidth(0.85)
            ctx.addPath(path)
            ctx.strokePath()
            let quoteAttr = NSAttributedString(string: "“", attributes: [
                .font: UIFont(name: "Songti SC", size: 20) ?? UIFont.boldSystemFont(ofSize: 20),
                .foregroundColor: accent.withAlphaComponent(isDark ? 0.42 : 0.32)
            ])
            let quoteLine = CTLineCreateWithAttributedString(quoteAttr)
            ctx.textMatrix = .identity
            ctx.textPosition = CGPoint(x: rect.minX + 5, y: rect.maxY - 18)
            CTLineDraw(quoteLine, ctx)
            ctx.restoreGState()

        case .cinemaSubtitle:
            let padV: CGFloat = 9.0
            let rect = CGRect(x: 4, y: textMinY - padV, width: max(40, drawWidth - 8), height: max(28, (textMaxY - textMinY) + padV * 2))
            let glow = accent.withAlphaComponent(isDark ? 0.18 : 0.11).cgColor
            let clear = UIColor.clear.cgColor
            ctx.saveGState()
            ctx.addPath(UIBezierPath(roundedRect: rect, cornerRadius: 12).cgPath)
            ctx.clip()
            if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [clear, glow, glow, clear] as CFArray, locations: [0.0, 0.22, 0.78, 1.0]) {
                ctx.drawLinearGradient(grad, start: CGPoint(x: rect.minX, y: rect.midY), end: CGPoint(x: rect.maxX, y: rect.midY), options: [])
            }
            ctx.restoreGState()
            let lineW = min(64, rect.width * 0.35)
            let lineRect = CGRect(x: rect.midX - lineW * 0.5, y: rect.minY - 3, width: lineW, height: 1.2)
            ctx.saveGState()
            ctx.setFillColor(accent.withAlphaComponent(isDark ? 0.34 : 0.24).cgColor)
            ctx.addPath(UIBezierPath(roundedRect: lineRect, cornerRadius: 0.6).cgPath)
            ctx.fillPath()
            ctx.restoreGState()

        case .xuanPaperSeal:
            let padV: CGFloat = 6.5
            let rect = CGRect(x: 0, y: textMinY - padV, width: drawWidth, height: max(24, (textMaxY - textMinY) + padV * 2))
            ctx.saveGState()
            let wash = isDark
                ? UIColor(red: 0.42, green: 0.33, blue: 0.22, alpha: 0.14)
                : UIColor(red: 0.92, green: 0.86, blue: 0.74, alpha: 0.28)
            ctx.addPath(UIBezierPath(roundedRect: rect, cornerRadius: 7).cgPath)
            ctx.setFillColor(wash.cgColor)
            ctx.fillPath()
            let sealSize: CGFloat = 15
            let sealRect = CGRect(x: 6, y: textMaxY - sealSize - 1, width: sealSize, height: sealSize)
            ctx.setFillColor(vermilion.withAlphaComponent(0.86).cgColor)
            ctx.fillEllipse(in: sealRect)
            let charAttr = NSAttributedString(string: "言", attributes: [
                .font: UIFont(name: "Songti SC", size: 8.5) ?? UIFont.boldSystemFont(ofSize: 8.5),
                .foregroundColor: UIColor(red: 0.99, green: 0.96, blue: 0.91, alpha: 1)
            ])
            let charLine = CTLineCreateWithAttributedString(charAttr)
            var cAsc: CGFloat = 0, cDesc: CGFloat = 0, cLead: CGFloat = 0
            let cW = CGFloat(CTLineGetTypographicBounds(charLine, &cAsc, &cDesc, &cLead))
            ctx.textMatrix = .identity
            ctx.textPosition = CGPoint(x: sealRect.midX - cW * 0.5, y: sealRect.midY - (cAsc - cDesc) * 0.5)
            CTLineDraw(charLine, ctx)
            ctx.restoreGState()

        case .mangaWireframe:
            let padH: CGFloat = 13
            let padV: CGFloat = 8.0
            let tail: CGFloat = 6.5
            let minOppositeGap: CGFloat = min(38, drawWidth * 0.14)
            let boxLeft: CGFloat = (side == .right)
                ? max(minOppositeGap, min(drawWidth - 48, minLineX - padH))
                : tail
            let boxRight: CGFloat = (side == .right)
                ? (drawWidth - tail)
                : min(drawWidth - minOppositeGap, max(48, maxLineRight + padH))
            let rect = CGRect(x: boxLeft, y: textMinY - padV, width: max(36, boxRight - boxLeft), height: max(26, (textMaxY - textMinY) + padV * 2))
            let path = UIBezierPath(roundedRect: rect, cornerRadius: 13).cgPath
            ctx.saveGState()
            ctx.addPath(path)
            ctx.setFillColor((isDark ? UIColor(white: 0.14, alpha: 0.78) : UIColor.white.withAlphaComponent(0.86)).cgColor)
            ctx.fillPath()
            let strokeCol = isDark ? UIColor.white.withAlphaComponent(0.46) : ink.withAlphaComponent(0.56)
            ctx.setStrokeColor(strokeCol.cgColor)
            ctx.setLineWidth(1.1)
            ctx.addPath(path)
            ctx.strokePath()
            let tailY = min(rect.maxY - 12, max(rect.minY + 12, rect.maxY - 14))
            let tailPath = CGMutablePath()
            if side == .right {
                tailPath.move(to: CGPoint(x: rect.maxX - 1, y: tailY + 3.5))
                tailPath.addLine(to: CGPoint(x: rect.maxX + tail, y: tailY))
                tailPath.addLine(to: CGPoint(x: rect.maxX - 1, y: tailY - 4.0))
            } else {
                tailPath.move(to: CGPoint(x: rect.minX + 1, y: tailY + 3.5))
                tailPath.addLine(to: CGPoint(x: rect.minX - tail, y: tailY))
                tailPath.addLine(to: CGPoint(x: rect.minX + 1, y: tailY - 4.0))
            }
            ctx.setFillColor((isDark ? UIColor(white: 0.14, alpha: 0.92) : UIColor.white.withAlphaComponent(0.95)).cgColor)
            ctx.addPath(tailPath)
            ctx.fillPath()
            ctx.setStrokeColor(strokeCol.cgColor)
            ctx.addPath(tailPath)
            ctx.strokePath()
            ctx.restoreGState()

        case .speakerColorRail:
            let railColor = (side == .right ? accent : secondarySpeaker)
            ctx.saveGState()
            let dotSize: CGFloat = 5.0
            let dotRect = CGRect(x: 3.5, y: textMaxY - dotSize - 2, width: dotSize, height: dotSize)
            ctx.setFillColor(railColor.withAlphaComponent(isDark ? 0.90 : 0.86).cgColor)
            ctx.fillEllipse(in: dotRect)
            let railTop = dotRect.minY - 3
            let railH = max(6, railTop - textMinY)
            let railRect = CGRect(x: 5.0, y: textMinY, width: 2.0, height: railH)
            ctx.addPath(UIBezierPath(roundedRect: railRect, cornerRadius: 1.0).cgPath)
            ctx.setFillColor(railColor.withAlphaComponent(isDark ? 0.42 : 0.34).cgColor)
            ctx.fillPath()
            ctx.restoreGState()

        case .textColor, .highlighterBand:
            break
        }
    }

    private static func drawDialogueLiquidGlassBubble(
        in ctx: CGContext,
        rect: CGRect,
        side: DialogueBubbleSide,
        config: ReaderTypographyConfig
    ) {
        let isDark = config.resolvedIsDark
        let ink = config.resolvedTextUIColor
        let rightTint: UIColor = config.dialogueColorHex.flatMap { UIColor(hexString: $0) }
            ?? (isDark
                ? UIColor(red: 0.19, green: 0.82, blue: 0.35, alpha: 1)
                : UIColor(red: 0.32, green: 0.84, blue: 0.38, alpha: 1))
        let bubblePath = makeDialogueBubblePath(in: rect, side: side)

        ctx.saveGState()

        // 1. Soft ambient glass elevation shadow
        ctx.saveGState()
        let shadowColor = UIColor.black.withAlphaComponent(isDark ? 0.26 : 0.075)
        ctx.setShadow(offset: CGSize(width: 0, height: -3), blur: 10, color: shadowColor.cgColor)
        let shadowFill: UIColor = side == .right
            ? rightTint.withAlphaComponent(isDark ? 0.26 : 0.24)
            : (isDark ? UIColor(white: 0.18, alpha: 0.48) : UIColor.white.withAlphaComponent(0.68))
        ctx.setFillColor(shadowFill.cgColor)
        ctx.addPath(bubblePath)
        ctx.fillPath()
        ctx.restoreGState()

        // 2. Layered frosted Liquid Glass body fill
        let baseFrost = isDark
            ? UIColor(white: 0.16, alpha: side == .right ? 0.42 : 0.62)
            : UIColor.white.withAlphaComponent(side == .right ? 0.50 : 0.76)
        ctx.addPath(bubblePath)
        ctx.setFillColor(baseFrost.cgColor)
        ctx.fillPath()

        if side == .right {
            ctx.addPath(bubblePath)
            ctx.setFillColor(rightTint.withAlphaComponent(isDark ? 0.32 : 0.38).cgColor)
            ctx.fillPath()
        } else {
            ctx.addPath(bubblePath)
            ctx.setFillColor(ink.withAlphaComponent(isDark ? 0.05 : 0.035).cgColor)
            ctx.fillPath()
        }

        // 3. Top-to-bottom specular Liquid Glass sheen (maxY is visual top in CoreText)
        ctx.saveGState()
        ctx.addPath(bubblePath)
        ctx.clip()
        let sheenTop = UIColor.white.withAlphaComponent(isDark ? (side == .right ? 0.18 : 0.14) : (side == .right ? 0.46 : 0.60)).cgColor
        let sheenMid = (side == .right ? rightTint.withAlphaComponent(isDark ? 0.08 : 0.06) : UIColor.white.withAlphaComponent(isDark ? 0.03 : 0.12)).cgColor
        let sheenBot = UIColor.clear.cgColor
        if let grad = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [sheenTop, sheenMid, sheenBot] as CFArray,
            locations: [0.0, 0.38, 1.0]
        ) {
            ctx.drawLinearGradient(
                grad,
                start: CGPoint(x: rect.midX, y: rect.maxY),
                end: CGPoint(x: rect.midX, y: rect.minY),
                options: []
            )
        }
        ctx.restoreGState()

        // 4. Outer glass rim + inner specular highlight hairline
        let outerRim = side == .right
            ? rightTint.withAlphaComponent(isDark ? 0.46 : 0.42)
            : ink.withAlphaComponent(isDark ? 0.18 : 0.11)
        ctx.setStrokeColor(outerRim.cgColor)
        ctx.setLineWidth(0.8)
        ctx.addPath(bubblePath)
        ctx.strokePath()

        let innerRect = rect.insetBy(dx: 0.75, dy: 0.75)
        if innerRect.width > 12 && innerRect.height > 12 {
            let innerPath = makeDialogueBubblePath(in: innerRect, side: side)
            ctx.setStrokeColor(UIColor.white.withAlphaComponent(isDark ? 0.20 : 0.72).cgColor)
            ctx.setLineWidth(0.6)
            ctx.addPath(innerPath)
            ctx.strokePath()
        }

        ctx.restoreGState()
    }

    private static func drawChapterCommentGlassBar(
        in ctx: CGContext,
        rect: CGRect,
        dividerY: CGFloat?,
        bar: ChapterCommentBarThemeConfig,
        isDark: Bool,
        accent: UIColor,
        ink: UIColor,
        secondaryInk: UIColor,
        paper: UIColor
    ) {
        let radius = CGFloat(min(max(bar.cornerRadius, 6), 28))
        let opacity = CGFloat(min(max(bar.fillOpacity, 0.08), 1.0))
        let borderWidth = CGFloat(min(max(bar.borderWidth, 0.0), 2.5))
        let rounded = UIBezierPath(roundedRect: rect, cornerRadius: radius)

        ctx.saveGState()

        // 1. Soft ambient glass shadow
        if bar.style != .minimalBanner {
            ctx.saveGState()
            let shadowColor = UIColor.black.withAlphaComponent(isDark ? 0.28 : 0.08)
            ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 14, color: shadowColor.cgColor)
            let shadowBase = (bar.fillColorHex.flatMap { UIColor(hexString: $0) }
                ?? (isDark ? UIColor(white: 0.16, alpha: 1) : UIColor.white))
                .withAlphaComponent(max(0.18, opacity * 0.65))
            ctx.setFillColor(shadowBase.cgColor)
            ctx.addPath(rounded.cgPath)
            ctx.fillPath()
            ctx.restoreGState()
        }

        // 2. Layered glass / frosted / paper fill
        let baseFill: UIColor = {
            if let customHex = bar.fillColorHex, let custom = UIColor(hexString: customHex) {
                return custom.withAlphaComponent(opacity)
            }
            switch bar.style {
            case .liquidGlass:
                return (isDark ? UIColor(white: 0.18, alpha: 1) : UIColor.white).withAlphaComponent(opacity * (isDark ? 0.68 : 0.72))
            case .frostedCard:
                return (isDark ? UIColor(white: 0.20, alpha: 1) : UIColor(white: 0.98, alpha: 1)).withAlphaComponent(opacity * 0.85)
            case .paperCard:
                return ink.withAlphaComponent(isDark ? 0.09 * opacity : 0.055 * opacity)
            case .minimalBanner:
                return accent.withAlphaComponent(isDark ? 0.10 * opacity : 0.065 * opacity)
            }
        }()

        ctx.addPath(rounded.cgPath)
        ctx.setFillColor(baseFill.cgColor)
        ctx.fillPath()

        // 3. Liquid Glass specular top-to-bottom sheen (in CoreText coords, maxY is visual top)
        if bar.style == .liquidGlass || bar.style == .frostedCard {
            ctx.saveGState()
            ctx.addPath(rounded.cgPath)
            ctx.clip()
            let topSheen = (isDark ? UIColor.white.withAlphaComponent(0.14) : UIColor.white.withAlphaComponent(0.55)).cgColor
            let midTint = accent.withAlphaComponent(isDark ? 0.06 : 0.035).cgColor
            let botTint = UIColor.clear.cgColor
            if let grad = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [topSheen, midTint, botTint] as CFArray,
                locations: [0.0, 0.42, 1.0]
            ) {
                ctx.drawLinearGradient(
                    grad,
                    start: CGPoint(x: rect.midX, y: rect.maxY),
                    end: CGPoint(x: rect.midX, y: rect.minY),
                    options: []
                )
            }
            ctx.restoreGState()
        }

        // 4. Optional custom CSS box overrides
        if let rawCSS = bar.customCSS?.trimmingCharacters(in: .whitespacesAndNewlines), !rawCSS.isEmpty {
            let resolved = ReaderCSSStyleSheet.resolve(
                titleCSS: nil,
                bubbleCSS: nil,
                godCSS: rawCSS,
                legacyTitle: .default,
                legacyComments: .default,
                isDark: isDark
            )
            if resolved.godComment.hasBoxDecoration {
                ReaderCSSBoxRenderer.drawInCoreTextContext(
                    ctx,
                    block: resolved.godComment,
                    rect: rect,
                    accent: accent,
                    ink: ink,
                    secondaryInk: secondaryInk,
                    paper: paper
                )
            }
        }

        // 5. Optional SVG corner ornament (visual top-trailing)
        if let rawSVG = bar.decorationSVG?.trimmingCharacters(in: .whitespacesAndNewlines), !rawSVG.isEmpty,
           let cleaned = ReaderSVGRenderer.extractSVGXML(from: rawSVG) {
            let tokens = ReaderSVGRenderer.ColorTokens(
                currentColorHex: accent.hexString,
                accentHex: accent.hexString,
                inkHex: ink.hexString,
                secondaryInkHex: secondaryInk.hexString,
                paperHex: paper.hexString
            )
            let svgRect = CGRect(x: rect.maxX - 42, y: rect.maxY - 34, width: 32, height: 24)
            ReaderSVGRenderer.shared.drawInCoreTextContext(
                ctx,
                xml: cleaned,
                boxRect: svgRect,
                tokens: tokens,
                sizeMode: .contain,
                position: .center,
                repeatMode: .noRepeat,
                capInsets: nil
            )
        }

        // 6. Luminous glass border
        if borderWidth > 0.05 {
            let borderColor: UIColor = {
                if let customHex = bar.borderColorHex, let custom = UIColor(hexString: customHex) {
                    return custom
                }
                switch bar.style {
                case .liquidGlass:
                    return isDark ? UIColor.white.withAlphaComponent(0.22) : UIColor.white.withAlphaComponent(0.85)
                case .frostedCard:
                    return ink.withAlphaComponent(isDark ? 0.18 : 0.12)
                case .paperCard:
                    return ink.withAlphaComponent(isDark ? 0.16 : 0.14)
                case .minimalBanner:
                    return accent.withAlphaComponent(isDark ? 0.28 : 0.22)
                }
            }()
            ctx.setStrokeColor(borderColor.cgColor)
            ctx.setLineWidth(borderWidth)
            ctx.addPath(rounded.cgPath)
            ctx.strokePath()
        }

        // 7. Subtle hairline divider separating header from hot comment rows
        if let dividerY, bar.style != .minimalBanner {
            let inset: CGFloat = 14
            ctx.setStrokeColor(ink.withAlphaComponent(isDark ? 0.14 : 0.10).cgColor)
            ctx.setLineWidth(0.5)
            ctx.move(to: CGPoint(x: rect.minX + inset, y: dividerY))
            ctx.addLine(to: CGPoint(x: rect.maxX - inset, y: dividerY))
            ctx.strokePath()
        }

        ctx.restoreGState()
    }

    private static func lineHotCommentIntensity(_ line: CTLine) -> Double? {
        let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
        for run in runs {
            let attrs = CTRunGetAttributes(run) as NSDictionary
            if let num = attrs[NSAttributedString.Key.novelHotCommentIntensity] as? NSNumber {
                return num.doubleValue
            }
        }
        return nil
    }

    private static func drawHotParagraphGlowBar(
        in ctx: CGContext,
        rect: CGRect,
        intensity: Double,
        config: ReaderTypographyConfig
    ) {
        let clamped = CGFloat(min(max(intensity, 0.2), 1.0))
        let accent = config.resolvedAccentUIColor
        let warmGold = UIColor(red: 0.98, green: 0.62, blue: 0.20, alpha: 1)
        let barPath = UIBezierPath(roundedRect: rect, cornerRadius: 1.5).cgPath

        ctx.saveGState()
        ctx.setShadow(
            offset: .zero,
            blur: 5 + 5 * clamped,
            color: warmGold.withAlphaComponent((config.resolvedIsDark ? 0.55 : 0.34) * clamped).cgColor
        )
        ctx.addPath(barPath)
        ctx.clip()
        if let grad = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [
                warmGold.withAlphaComponent(0.45 + 0.50 * clamped).cgColor,
                accent.withAlphaComponent(0.40 + 0.48 * clamped).cgColor
            ] as CFArray,
            locations: [0.0, 1.0]
        ) {
            ctx.drawLinearGradient(
                grad,
                start: CGPoint(x: rect.midX, y: rect.maxY),
                end: CGPoint(x: rect.midX, y: rect.minY),
                options: []
            )
        }
        ctx.restoreGState()
    }

    private static func drawImmersiveGlassBlock(
        in ctx: CGContext,
        kind: String,
        textMinY: CGFloat,
        textMaxY: CGFloat,
        minLineX: CGFloat,
        maxLineRight: CGFloat,
        drawWidth: CGFloat,
        config: ReaderTypographyConfig
    ) {
        let isDark = config.resolvedIsDark
        let accent = config.resolvedAccentUIColor
        let ink = config.resolvedTextUIColor

        ctx.saveGState()
        defer { ctx.restoreGState() }

        switch kind {
        case "thought":
            let padV: CGFloat = 8.0
            let rect = CGRect(x: 4, y: textMinY - padV, width: max(36, drawWidth - 8), height: max(26, (textMaxY - textMinY) + padV * 2))
            let path = UIBezierPath(roundedRect: rect, cornerRadius: 14).cgPath
            let fill = isDark ? UIColor(white: 0.17, alpha: 0.52) : UIColor.white.withAlphaComponent(0.66)
            ctx.addPath(path)
            ctx.setFillColor(fill.cgColor)
            ctx.fillPath()

            ctx.saveGState()
            ctx.addPath(path)
            ctx.clip()
            if let grad = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [
                    UIColor.white.withAlphaComponent(isDark ? 0.12 : 0.42).cgColor,
                    accent.withAlphaComponent(isDark ? 0.04 : 0.025).cgColor,
                    UIColor.clear.cgColor
                ] as CFArray,
                locations: [0.0, 0.45, 1.0]
            ) {
                ctx.drawLinearGradient(grad, start: CGPoint(x: rect.midX, y: rect.maxY), end: CGPoint(x: rect.midX, y: rect.minY), options: [])
            }
            ctx.restoreGState()

            ctx.setStrokeColor((isDark ? UIColor.white.withAlphaComponent(0.24) : accent.withAlphaComponent(0.30)).cgColor)
            ctx.setLineWidth(0.9)
            ctx.setLineDash(phase: 0, lengths: [4.5, 3.5])
            ctx.addPath(path)
            ctx.strokePath()

        case "system":
            let padV: CGFloat = 9.0
            let rect = CGRect(x: 0, y: textMinY - padV, width: drawWidth, height: max(28, (textMaxY - textMinY) + padV * 2))
            let path = UIBezierPath(roundedRect: rect, cornerRadius: 12).cgPath
            let baseFrost = isDark ? UIColor(white: 0.16, alpha: 0.64) : UIColor.white.withAlphaComponent(0.72)
            ctx.addPath(path)
            ctx.setFillColor(baseFrost.cgColor)
            ctx.fillPath()

            ctx.addPath(path)
            ctx.setFillColor(accent.withAlphaComponent(isDark ? 0.16 : 0.09).cgColor)
            ctx.fillPath()

            ctx.saveGState()
            ctx.addPath(path)
            ctx.clip()
            if let grad = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [
                    UIColor.white.withAlphaComponent(isDark ? 0.14 : 0.46).cgColor,
                    UIColor.clear.cgColor
                ] as CFArray,
                locations: [0.0, 0.55]
            ) {
                ctx.drawLinearGradient(grad, start: CGPoint(x: rect.midX, y: rect.maxY), end: CGPoint(x: rect.midX, y: rect.minY), options: [])
            }
            ctx.restoreGState()

            let barRect = CGRect(x: rect.minX + 5, y: rect.minY + 6, width: 3.2, height: max(8, rect.height - 12))
            ctx.addPath(UIBezierPath(roundedRect: barRect, cornerRadius: 1.6).cgPath)
            ctx.setFillColor(accent.withAlphaComponent(0.88).cgColor)
            ctx.fillPath()

            ctx.setStrokeColor(accent.withAlphaComponent(isDark ? 0.42 : 0.32).cgColor)
            ctx.setLineWidth(0.85)
            ctx.addPath(path)
            ctx.strokePath()

        case "letter":
            let padV: CGFloat = 9.0
            let rect = CGRect(x: 0, y: textMinY - padV, width: drawWidth, height: max(28, (textMaxY - textMinY) + padV * 2))
            let path = UIBezierPath(roundedRect: rect, cornerRadius: 10).cgPath
            let parchment = isDark
                ? UIColor(red: 0.46, green: 0.36, blue: 0.24, alpha: 0.24)
                : UIColor(red: 0.90, green: 0.82, blue: 0.66, alpha: 0.34)
            ctx.addPath(path)
            ctx.setFillColor(parchment.cgColor)
            ctx.fillPath()

            let ruleRect = CGRect(x: rect.minX + 6, y: rect.minY + 8, width: 2.2, height: max(8, rect.height - 16))
            ctx.setFillColor(accent.withAlphaComponent(isDark ? 0.62 : 0.48).cgColor)
            ctx.fill(ruleRect)

            let borderCol = isDark
                ? UIColor(red: 0.82, green: 0.72, blue: 0.55, alpha: 0.24)
                : UIColor(red: 0.62, green: 0.48, blue: 0.30, alpha: 0.26)
            ctx.setStrokeColor(borderCol.cgColor)
            ctx.setLineWidth(0.8)
            ctx.addPath(path)
            ctx.strokePath()

        case "poetry":
            let padV: CGFloat = 11.0
            let rect = CGRect(x: 8, y: textMinY - padV, width: max(48, drawWidth - 16), height: max(32, (textMaxY - textMinY) + padV * 2))
            let path = UIBezierPath(roundedRect: rect, cornerRadius: 12).cgPath
            let fill = isDark ? UIColor.white.withAlphaComponent(0.05) : UIColor.white.withAlphaComponent(0.52)
            ctx.addPath(path)
            ctx.setFillColor(fill.cgColor)
            ctx.fillPath()

            ctx.setStrokeColor((isDark ? UIColor.white.withAlphaComponent(0.16) : accent.withAlphaComponent(0.22)).cgColor)
            ctx.setLineWidth(0.75)
            ctx.addPath(path)
            ctx.strokePath()

            // Subtle centered top and bottom hairline ornaments
            let ruleInset: CGFloat = min(36, rect.width * 0.18)
            let ruleColor = accent.withAlphaComponent(isDark ? 0.44 : 0.32).cgColor
            ctx.setStrokeColor(ruleColor)
            ctx.setLineWidth(0.7)
            for y in [rect.maxY - 5, rect.minY + 5] {
                ctx.move(to: CGPoint(x: rect.minX + ruleInset, y: y))
                ctx.addLine(to: CGPoint(x: rect.maxX - ruleInset, y: y))
                ctx.strokePath()
            }

        case "transition":
            let midY = (textMinY + textMaxY) * 0.5
            let textW = max(18, maxLineRight - minLineX)
            let pillW = min(drawWidth - 40, textW + 24)
            let pillH = max(22, (textMaxY - textMinY) + 9)
            let pillRect = CGRect(x: (drawWidth - pillW) * 0.5, y: midY - pillH * 0.5, width: pillW, height: pillH)

            // Left & right fading horizontal hairlines
            let lineColor = accent.withAlphaComponent(isDark ? 0.40 : 0.28).cgColor
            let clearColor = UIColor.clear.cgColor
            if pillRect.minX > 14, let leftGrad = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [clearColor, lineColor] as CFArray,
                locations: [0.0, 1.0]
            ) {
                ctx.saveGState()
                ctx.clip(to: CGRect(x: 0, y: midY - 0.5, width: pillRect.minX - 8, height: 1.0))
                ctx.drawLinearGradient(leftGrad, start: CGPoint(x: 0, y: midY), end: CGPoint(x: pillRect.minX - 8, y: midY), options: [])
                ctx.restoreGState()
            }
            if drawWidth - pillRect.maxX > 14, let rightGrad = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [lineColor, clearColor] as CFArray,
                locations: [0.0, 1.0]
            ) {
                ctx.saveGState()
                ctx.clip(to: CGRect(x: pillRect.maxX + 8, y: midY - 0.5, width: drawWidth - pillRect.maxX - 8, height: 1.0))
                ctx.drawLinearGradient(rightGrad, start: CGPoint(x: pillRect.maxX + 8, y: midY), end: CGPoint(x: drawWidth, y: midY), options: [])
                ctx.restoreGState()
            }

            let pillPath = UIBezierPath(roundedRect: pillRect, cornerRadius: pillRect.height * 0.5).cgPath
            ctx.addPath(pillPath)
            ctx.setFillColor((isDark ? UIColor(white: 0.18, alpha: 0.68) : UIColor.white.withAlphaComponent(0.76)).cgColor)
            ctx.fillPath()
            ctx.setStrokeColor((isDark ? UIColor.white.withAlphaComponent(0.22) : ink.withAlphaComponent(0.14)).cgColor)
            ctx.setLineWidth(0.75)
            ctx.addPath(pillPath)
            ctx.strokePath()

        default:
            break
        }
    }

    /// Draws the CSS pill box (`.god-comment-tag`) behind the `"神评"` tag runs on the first line
    /// of an inline god-comment card so light-on-accent tags (e.g. `#FFFFFF` on `#A84538`) render crisply.
    private nonisolated static func drawGodCommentTagBox(
        in ctx: CGContext,
        line: CTLine,
        origin: CGPoint,
        block: CSSStyleBlock,
        accent: UIColor,
        ink: UIColor,
        secondaryInk: UIColor,
        paper: UIColor
    ) {
        let runs = CTLineGetGlyphRuns(line) as NSArray
        var minX: CGFloat?
        var maxX: CGFloat?
        var maxAscent: CGFloat = 0
        var maxDescent: CGFloat = 0

        for runObj in runs {
            let run = runObj as! CTRun
            let attrs = CTRunGetAttributes(run) as NSDictionary
            guard (attrs[NSAttributedString.Key.novelGodCommentTag] as? Bool) == true else { continue }
            let runRange = CTRunGetStringRange(run)
            var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
            let runW = CGFloat(CTRunGetTypographicBounds(run, CFRangeMake(0, 0), &ascent, &descent, &leading))
            guard runW > 0.5 else { continue }
            let startX = origin.x + CTLineGetOffsetForStringIndex(line, runRange.location, nil)
            let endX = startX + runW
            minX = min(minX ?? startX, startX)
            maxX = max(maxX ?? endX, endX)
            maxAscent = max(maxAscent, ascent)
            maxDescent = max(maxDescent, descent)
        }

        guard let leftX = minX, let rightX = maxX, rightX > leftX else { return }
        let padL = max(4, block.padding.left)
        let padR = max(4, block.padding.right)
        let padT = max(1.5, block.padding.top)
        let padB = max(1.5, block.padding.bottom)
        let tagRect = CGRect(
            x: leftX - padL,
            y: origin.y - maxDescent - padB,
            width: (rightX - leftX) + padL + padR,
            height: maxAscent + maxDescent + padT + padB
        )
        ReaderCSSBoxRenderer.drawInCoreTextContext(
            ctx,
            block: block,
            rect: tagRect,
            accent: accent,
            ink: ink,
            secondaryInk: secondaryInk,
            paper: paper
        )
    }
}
