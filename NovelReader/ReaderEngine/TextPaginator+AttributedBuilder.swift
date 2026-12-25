import CoreText
import Foundation
import UIKit

extension TextPaginator {
    static func buildAttributedChapter(
        title: String,
        content: String,
        config: ReaderTypographyConfig,
        comments: ChapterCommentsBundle? = nil,
        showComments: Bool = true,
        bilingualMode: ChapterBilingualMode = .off,
        bilingualTranslations: [Int: String] = [:]
    ) -> NSAttributedString {
        guard hasValidTypography(config) else { return NSAttributedString() }
        if config.verticalWritingEnabled {
            return VerticalTextPaginator.buildVerticalAttributedChapter(
                title: title,
                content: content,
                config: config,
                comments: comments,
                showComments: showComments
            )
        }
        let result = NSMutableAttributedString()

        let defaultAccentColor = config.resolvedAccentUIColor
        let inkColor = config.resolvedTextUIColor
        let secondaryInk = config.resolvedSecondaryUIColor
        let paperColor = config.resolvedBackgroundUIColor
        let css = config.resolvedCSS

        // Chapter Title (driven by CSS + SVG stylesheet with automatic legacy fallback)
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let titleStyle = config.chapterTitleStyle
        let titleCSS = css.chapterTitle
        let kickerCSS = css.chapterKicker
        let baseBodyFont = config.resolvedUIFont(size: config.fontSize, weight: .regular)
        let resolvedTitleColor: UIColor = (
            titleCSS.color?.resolveUIColor(accent: defaultAccentColor, ink: inkColor, secondaryInk: secondaryInk, paper: paperColor)
            ?? titleStyle.colorHex.flatMap { UIColor(hexString: $0) }
            ?? inkColor
        ).withAlphaComponent(titleCSS.opacity ?? 1.0)
        let titleWeight: UIFont.Weight = titleCSS.fontWeight ?? (titleStyle.isBold ? .semibold : .regular)
        func resolveTitleFont(size: CGFloat, weight: UIFont.Weight) -> UIFont {
            if titleCSS.fontFamilyName != nil || titleCSS.fontSize != nil || titleCSS.fontSizeEm != nil || titleCSS.isItalic != nil {
                return titleCSS.resolvedFont(baseFont: baseBodyFont, fallbackSize: size, fallbackWeight: weight)
            }
            if let family = titleStyle.fontFamily {
                return family.uiFont(size: size, weight: weight)
            }
            return config.resolvedUIFont(size: size, weight: weight)
        }

        if !cleanTitle.isEmpty {
            let split = (titleStyle.splitChapterNumber || titleCSS.prefersSplitHeading)
                ? ChapterTitleThemeConfig.splitHeading(cleanTitle)
                : (kicker: nil as String?, mainTitle: cleanTitle)

            if let kicker = split.kicker {
                let kickerParagraph = NSMutableParagraphStyle()
                kickerParagraph.paragraphSpacingBefore = max(0, kickerCSS.margin.top)
                kickerParagraph.paragraphSpacing = max(2, kickerCSS.margin.bottom)
                kickerParagraph.alignment = kickerCSS.textAlignment ?? titleCSS.textAlignment ?? titleStyle.alignment.nsTextAlignment
                let kickerColor = (
                    kickerCSS.color?.resolveUIColor(accent: defaultAccentColor, ink: inkColor, secondaryInk: secondaryInk, paper: paperColor)
                    ?? resolvedTitleColor
                ).withAlphaComponent(kickerCSS.opacity ?? 0.66)
                let kickerSize = kickerCSS.resolvedFontSize(baseFontSize: config.fontSize, fallback: max(11, config.fontSize * 0.76))
                let kickerFont = kickerCSS.fontFamilyName != nil
                    ? kickerCSS.resolvedFont(baseFont: baseBodyFont, fallbackSize: kickerSize, fallbackWeight: kickerCSS.fontWeight ?? .medium)
                    : UIFont.monospacedDigitSystemFont(ofSize: kickerSize, weight: kickerCSS.fontWeight ?? .medium)
                var kickerAttrs: [NSAttributedString.Key: Any] = [
                    .font: kickerFont,
                    .foregroundColor: kickerColor,
                    .paragraphStyle: kickerParagraph,
                    .novelChapterKickerLine: true
                ]
                if let kern = kickerCSS.letterSpacing, abs(kern) > 0.01 { kickerAttrs[.kern] = kern }
                let kickerStr = (kickerCSS.before.text ?? "") + kicker + (kickerCSS.after.text ?? "")
                result.append(NSAttributedString(string: kickerStr + "\n", attributes: kickerAttrs))
            }

            let titleParagraph = NSMutableParagraphStyle()
            titleParagraph.lineSpacing = max(2, (titleCSS.lineHeight.map { max(2, $0 - (config.fontSize + CGFloat(titleStyle.sizeDelta))) }) ?? 6)
            titleParagraph.paragraphSpacingBefore = split.kicker == nil
                ? max(0, titleCSS.margin.top + titleCSS.padding.top)
                : max(0, titleCSS.padding.top)
            titleParagraph.paragraphSpacing = max(4, titleCSS.margin.bottom + titleCSS.padding.bottom)
            titleParagraph.alignment = titleCSS.textAlignment ?? titleStyle.alignment.nsTextAlignment
            if titleCSS.padding.left > 0 {
                titleParagraph.firstLineHeadIndent = titleCSS.padding.left
                titleParagraph.headIndent = titleCSS.padding.left
            }
            if titleCSS.padding.right > 0 {
                titleParagraph.tailIndent = -titleCSS.padding.right
            }

            let resolvedTitleFont = resolveTitleFont(size: config.fontSize + CGFloat(titleStyle.sizeDelta), weight: titleWeight)
            var titleAttrs: [NSAttributedString.Key: Any] = [
                .font: resolvedTitleFont,
                .foregroundColor: resolvedTitleColor,
                .paragraphStyle: titleParagraph,
                .novelChapterTitleLine: true
            ]
            if let kern = titleCSS.letterSpacing, abs(kern) > 0.01 { titleAttrs[.kern] = kern }

            if let beforeText = titleCSS.before.text, !beforeText.isEmpty {
                var bAttrs = titleAttrs
                if let bc = titleCSS.before.color {
                    bAttrs[.foregroundColor] = bc.resolveUIColor(accent: defaultAccentColor, ink: inkColor, secondaryInk: secondaryInk, paper: paperColor)
                }
                result.append(NSAttributedString(string: beforeText, attributes: bAttrs))
            }
            result.append(NSAttributedString(string: split.mainTitle, attributes: titleAttrs))
            if let afterText = titleCSS.after.text, !afterText.isEmpty {
                var aAttrs = titleAttrs
                if let ac = titleCSS.after.color {
                    aAttrs[.foregroundColor] = ac.resolveUIColor(accent: defaultAccentColor, ink: inkColor, secondaryInk: secondaryInk, paper: paperColor)
                }
                result.append(NSAttributedString(string: afterText, attributes: aAttrs))
            }
            result.append(NSAttributedString(string: "\n", attributes: titleAttrs))
        }

        // Body Paragraphs
        let bodyParagraph = NSMutableParagraphStyle()
        bodyParagraph.lineSpacing = config.lineSpacing
        bodyParagraph.paragraphSpacing = config.paragraphSpacing
        bodyParagraph.firstLineHeadIndent = config.firstLineIndentEnabled ? config.fontSize * 2 : 0
        bodyParagraph.alignment = config.textAlignment.nsTextAlignment
        bodyParagraph.lineBreakMode = .byWordWrapping

        let bodyInk = inkColor
        let thoughtFont = config.resolvedUIFont(size: max(13, config.fontSize * 0.95), weight: .regular)
        let thoughtInk = bodyInk.withAlphaComponent(0.84)
        let systemFont = UIFont.monospacedDigitSystemFont(ofSize: max(13, config.fontSize * 0.90), weight: .medium)
        let poetryFont = config.resolvedUIFont(size: max(13, config.fontSize * 0.96), weight: .medium)
        let poetryInk = bodyInk.withAlphaComponent(0.92)
        let transitionFont = UIFont.systemFont(ofSize: max(11.5, config.fontSize * 0.74), weight: .semibold)
        let transitionInk = bodyInk.withAlphaComponent(0.72)

        var bodyAttrs: [NSAttributedString.Key: Any] = [
            .font: baseBodyFont,
            .foregroundColor: bodyInk,
            .paragraphStyle: bodyParagraph
        ]
        if abs(config.letterSpacing) > 0.01 {
            bodyAttrs[.kern] = config.letterSpacing
        }

        let dialogueColor = config.dialogueColorHex.flatMap { UIColor(hexString: $0) }
        let highlighterColor: UIColor = dialogueColor
            ?? (config.resolvedIsDark
                ? UIColor(red: 0.90, green: 0.68, blue: 0.30, alpha: 1)
                : UIColor(red: 0.96, green: 0.84, blue: 0.48, alpha: 1))
        let emotionEnabled = config.immersiveEffects.emotionVolumeEnabled
        let intenseDialogueFont = config.resolvedUIFont(size: config.fontSize, weight: .semibold)
        let whisperDialogueInk = bodyInk.withAlphaComponent(config.resolvedIsDark ? 0.64 : 0.62)
        let dropCapColor = titleStyle.colorHex.flatMap { UIColor(hexString: $0) } ?? defaultAccentColor
        let compiledHighlightRules = compileHighlightRules(config.highlightRules)

        func applyEmotionVolume(to attributed: NSMutableAttributedString, sliceText: String, range: NSRange) {
            guard emotionEnabled, range.length > 0 else { return }
            switch ReaderImmersiveBlockClassifier.detectEmotionVolume(in: sliceText) {
            case .intense:
                attributed.addAttribute(.font, value: intenseDialogueFont, range: range)
            case .whisper:
                attributed.addAttribute(.foregroundColor, value: whisperDialogueInk, range: range)
                attributed.addAttribute(.kern, value: config.letterSpacing + 0.85, range: range)
            case .normal:
                break
            }
        }

        func makeImmersiveBlockParagraphStyle(for block: ReaderImmersiveBlockKind, baseSpacing: CGFloat) -> NSMutableParagraphStyle {
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byWordWrapping
            switch block {
            case .dialogueBubble(let side, let speaker, let text):
                switch config.dialogueHighlightStyle {
                case .liquidGlassBubbles:
                    style.lineSpacing = max(2, config.lineSpacing * 0.85)
                    style.paragraphSpacingBefore = max(8, config.paragraphSpacing * 0.65)
                    style.paragraphSpacing = max(12, baseSpacing + 8)
                    let oppositeInset = max(56, min(92, config.fontSize * 3.3))
                    let innerPad: CGFloat = 14
                    if side == .right {
                        style.firstLineHeadIndent = oppositeInset
                        style.headIndent = oppositeInset
                        style.tailIndent = -innerPad
                        style.alignment = (text.count <= 13) ? .right : .left
                    } else {
                        style.firstLineHeadIndent = innerPad
                        style.headIndent = innerPad
                        style.tailIndent = -oppositeInset
                        style.alignment = .left
                    }
                case .bookQuoteBar:
                    style.lineSpacing = max(2, config.lineSpacing * 0.90)
                    style.paragraphSpacingBefore = max(6, config.paragraphSpacing * 0.5)
                    style.paragraphSpacing = max(10, baseSpacing + 4)
                    style.firstLineHeadIndent = 14
                    style.headIndent = 14
                    style.tailIndent = -10
                    style.alignment = .left
                case .lightNovelBox:
                    let hasSpeaker = !(speaker ?? "").isEmpty
                    style.lineSpacing = max(2, config.lineSpacing * 0.86)
                    style.paragraphSpacingBefore = hasSpeaker ? max(18, config.paragraphSpacing + 8) : max(10, config.paragraphSpacing * 0.65)
                    style.paragraphSpacing = max(12, baseSpacing + 8)
                    style.firstLineHeadIndent = 15
                    style.headIndent = 15
                    style.tailIndent = -15
                    style.alignment = .left
                case .stageScript:
                    let hasSpeaker = !(speaker ?? "").isEmpty
                    let leftCol: CGFloat = hasSpeaker ? 58 : 24
                    style.lineSpacing = max(2, config.lineSpacing * 0.88)
                    style.paragraphSpacingBefore = max(6, config.paragraphSpacing * 0.45)
                    style.paragraphSpacing = max(10, baseSpacing + 4)
                    style.firstLineHeadIndent = leftCol
                    style.headIndent = leftCol
                    style.tailIndent = -6
                    style.alignment = .left
                case .magazineInterview:
                    style.lineSpacing = max(2, config.lineSpacing * 0.88)
                    style.paragraphSpacingBefore = max(8, config.paragraphSpacing * 0.6)
                    style.paragraphSpacing = max(12, baseSpacing + 6)
                    if side == .right {
                        style.firstLineHeadIndent = 30
                        style.headIndent = 30
                        style.tailIndent = -12
                    } else {
                        style.firstLineHeadIndent = 18
                        style.headIndent = 18
                        style.tailIndent = -24
                    }
                    style.alignment = .left
                case .cinemaSubtitle:
                    style.lineSpacing = max(3, config.lineSpacing * 0.92)
                    style.paragraphSpacingBefore = max(14, config.paragraphSpacing * 0.9)
                    style.paragraphSpacing = max(16, baseSpacing + 10)
                    style.firstLineHeadIndent = 16
                    style.headIndent = 16
                    style.tailIndent = -16
                    style.alignment = .center
                case .xuanPaperSeal:
                    style.lineSpacing = max(2, config.lineSpacing * 0.92)
                    style.paragraphSpacingBefore = max(6, config.paragraphSpacing * 0.5)
                    style.paragraphSpacing = max(10, baseSpacing + 4)
                    style.firstLineHeadIndent = 26
                    style.headIndent = 26
                    style.tailIndent = -10
                    style.alignment = .left
                case .mangaWireframe:
                    style.lineSpacing = max(2, config.lineSpacing * 0.85)
                    style.paragraphSpacingBefore = max(8, config.paragraphSpacing * 0.65)
                    style.paragraphSpacing = max(12, baseSpacing + 8)
                    let oppositeInset = max(44, min(78, config.fontSize * 2.8))
                    let innerPad: CGFloat = 18
                    if side == .right {
                        style.firstLineHeadIndent = oppositeInset
                        style.headIndent = oppositeInset
                        style.tailIndent = -innerPad
                        style.alignment = (text.count <= 13) ? .right : .left
                    } else {
                        style.firstLineHeadIndent = innerPad
                        style.headIndent = innerPad
                        style.tailIndent = -oppositeInset
                        style.alignment = .left
                    }
                case .speakerColorRail:
                    style.lineSpacing = config.lineSpacing
                    style.paragraphSpacingBefore = max(4, config.paragraphSpacing * 0.35)
                    style.paragraphSpacing = baseSpacing
                    style.firstLineHeadIndent = 16
                    style.headIndent = 16
                    style.tailIndent = 0
                    style.alignment = config.textAlignment.nsTextAlignment
                case .textColor, .highlighterBand:
                    style.lineSpacing = config.lineSpacing
                    style.paragraphSpacing = baseSpacing
                    style.firstLineHeadIndent = config.firstLineIndentEnabled ? config.fontSize * 2 : 0
                    style.alignment = config.textAlignment.nsTextAlignment
                }
            case .mixedDialogue:
                style.lineSpacing = config.lineSpacing
                style.paragraphSpacing = baseSpacing
                style.firstLineHeadIndent = config.firstLineIndentEnabled ? config.fontSize * 2 : 0
                style.alignment = config.textAlignment.nsTextAlignment
            case .thoughtBubble:
                style.lineSpacing = max(2, config.lineSpacing * 0.85)
                style.paragraphSpacingBefore = max(7, config.paragraphSpacing * 0.55)
                style.paragraphSpacing = max(10, baseSpacing + 6)
                style.firstLineHeadIndent = 20
                style.headIndent = 20
                style.tailIndent = -20
                style.alignment = .left
            case .systemHUDCard:
                style.lineSpacing = max(2, config.lineSpacing * 0.78)
                style.paragraphSpacingBefore = max(10, config.paragraphSpacing * 0.7)
                style.paragraphSpacing = max(12, baseSpacing + 8)
                style.firstLineHeadIndent = 16
                style.headIndent = 16
                style.tailIndent = -14
                style.alignment = .left
            case .letterCard:
                style.lineSpacing = max(3, config.lineSpacing * 0.9)
                style.paragraphSpacingBefore = max(10, config.paragraphSpacing * 0.7)
                style.paragraphSpacing = max(12, baseSpacing + 8)
                style.firstLineHeadIndent = 18
                style.headIndent = 18
                style.tailIndent = -14
                style.alignment = .left
            case .poetryCard:
                style.lineSpacing = max(4, config.lineSpacing * 0.95)
                style.paragraphSpacingBefore = max(12, config.paragraphSpacing * 0.85)
                style.paragraphSpacing = max(14, baseSpacing + 10)
                style.firstLineHeadIndent = 16
                style.headIndent = 16
                style.tailIndent = -16
                style.alignment = .center
            case .sceneTransition:
                style.lineSpacing = 2
                style.paragraphSpacingBefore = max(14, config.paragraphSpacing * 0.9)
                style.paragraphSpacing = max(14, baseSpacing + 8)
                style.alignment = .center
            }
            return style
        }

        func makeStyledBodyParagraph(
            _ text: String,
            index: Int,
            style: NSMutableParagraphStyle,
            immersiveBlock: ReaderImmersiveBlockKind? = nil,
            hotIntensity: CGFloat? = nil,
            bubbleSegmentID: Int? = nil,
            applyInlineDialogueColor: Bool = true
        ) -> NSAttributedString {
            let useDropCap = (index == 0 && titleStyle.dropCapEnabled && immersiveBlock == nil && !text.isEmpty)
            let effectiveStyle: NSMutableParagraphStyle
            if useDropCap {
                effectiveStyle = style.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
                effectiveStyle.firstLineHeadIndent = 0
            } else {
                effectiveStyle = style
            }
            let blockFont: UIFont
            let blockInk: UIColor
            switch immersiveBlock {
            case .thoughtBubble:
                blockFont = thoughtFont
                blockInk = thoughtInk
            case .systemHUDCard:
                blockFont = systemFont
                blockInk = bodyInk
            case .poetryCard:
                blockFont = poetryFont
                blockInk = poetryInk
            case .sceneTransition:
                blockFont = transitionFont
                blockInk = transitionInk
            case .dialogueBubble:
                blockFont = baseBodyFont
                if let dialogueColor,
                   config.dialogueHighlightStyle == .bookQuoteBar || config.dialogueHighlightStyle == .xuanPaperSeal {
                    blockInk = dialogueColor
                } else {
                    blockInk = bodyInk
                }
            case .mixedDialogue, .letterCard, nil:
                blockFont = baseBodyFont
                blockInk = bodyInk
            }
            var attrs: [NSAttributedString.Key: Any] = [
                .font: blockFont,
                .foregroundColor: blockInk,
                .paragraphStyle: effectiveStyle,
                .novelParagraphIndex: index
            ]
            if let immersiveBlock {
                if case .dialogueBubble(let side, let speaker, _) = immersiveBlock {
                    attrs[.novelDialogueBubbleSide] = side.rawValue
                    if let speaker, !speaker.isEmpty {
                        attrs[.novelDialogueSpeakerName] = speaker
                    }
                    if let bubbleSegmentID {
                        attrs[.novelDialogueBubbleSegmentID] = bubbleSegmentID
                    }
                } else {
                    attrs[.novelImmersiveBlockKind] = immersiveBlock.coreTextTag
                }
            }
            if let hotIntensity {
                attrs[.novelHotCommentIntensity] = hotIntensity
            }
            if abs(config.letterSpacing) > 0.01 {
                attrs[.kern] = config.letterSpacing
            }
            let attributed = NSMutableAttributedString(string: text, attributes: attrs)
            if case .dialogueBubble = immersiveBlock {
                applyEmotionVolume(to: attributed, sliceText: text, range: NSRange(location: 0, length: attributed.length))
            } else if applyInlineDialogueColor, immersiveBlock == nil {
                if config.dialogueHighlightStyle == .highlighterBand {
                    if let regex = dialogueRegex {
                        let fullRange = NSRange(location: 0, length: (text as NSString).length)
                        for match in regex.matches(in: text, options: [], range: fullRange) {
                            attributed.addAttribute(.novelDialogueHighlighterColor, value: highlighterColor, range: match.range)
                            if let swiftRange = Range(match.range, in: text) {
                                applyEmotionVolume(to: attributed, sliceText: String(text[swiftRange]), range: match.range)
                            }
                        }
                    }
                } else {
                    if let dialogueColor {
                        applyDialogueHighlight(to: attributed, text: text, color: dialogueColor)
                    }
                    if emotionEnabled, let regex = dialogueRegex {
                        let fullRange = NSRange(location: 0, length: (text as NSString).length)
                        for match in regex.matches(in: text, options: [], range: fullRange) {
                            if let swiftRange = Range(match.range, in: text) {
                                applyEmotionVolume(to: attributed, sliceText: String(text[swiftRange]), range: match.range)
                            }
                        }
                    }
                }
            }
            if config.bionicReadingEnabled {
                let bionicBoldFont = config.resolvedUIFont(size: config.fontSize, weight: .semibold)
                for range in BionicReadingEngine.boldUTF16Ranges(in: text, strength: config.bionicStrength) {
                    attributed.addAttribute(.font, value: bionicBoldFont, range: range)
                }
            }
            if !compiledHighlightRules.isEmpty {
                applyCompiledHighlightRules(compiledHighlightRules, to: attributed, text: text)
            }
            if config.panguSpacingEnabled || config.punctuationCompressionEnabled {
                CJKTypographyKernEngine.applyEditorialKerning(
                    to: attributed,
                    baseLetterSpacing: config.letterSpacing,
                    fontSize: config.fontSize,
                    panguSpacing: config.panguSpacingEnabled,
                    punctuationCompression: config.punctuationCompressionEnabled
                )
            }
            if useDropCap, let firstChar = text.first,
               !CharacterSet.punctuationCharacters.contains(firstChar.unicodeScalars.first!) {
                let firstLen = String(firstChar).utf16.count
                attributed.addAttributes([
                    .font: resolveTitleFont(size: config.fontSize * 1.52, weight: .bold),
                    .foregroundColor: dropCapColor
                ], range: NSRange(location: 0, length: firstLen))
            }
            return attributed
        }

        /// Appends a `.mixedDialogue` paragraph as sequential narration / styled dialogue segments,
        /// returning the paragraph style & trailing newline attributes of the final segment so
        /// comment badges attach cleanly to the end of the paragraph.
        func appendMixedDialogueSegments(
            side: DialogueBubbleSide,
            speaker: String?,
            segments: [DialogueParagraphSegment],
            index: Int,
            baseSpacing: CGFloat,
            hotIntensity: CGFloat?,
            appendTrailingNewline: Bool
        ) -> (lastStyle: NSMutableParagraphStyle, lastNewlineAttrs: [NSAttributedString.Key: Any]) {
            var lastStyle = bodyParagraph
            var lastAttrs: [NSAttributedString.Key: Any] = [
                .font: baseBodyFont,
                .foregroundColor: bodyInk,
                .paragraphStyle: bodyParagraph,
                .novelParagraphIndex: index
            ]

            for (segIdx, seg) in segments.enumerated() {
                let isLastSeg = (segIdx == segments.count - 1)
                let nextIsBubble = !isLastSeg && segments[segIdx + 1].isDialogueBubble
                let segText = (isLastSeg && !appendTrailingNewline) ? seg.text : (seg.text + "\n")

                if seg.isDialogueBubble {
                    let bubbleBlock = ReaderImmersiveBlockKind.dialogueBubble(side: side, speaker: speaker, displayText: seg.text)
                    let segSpacing = isLastSeg ? baseSpacing : max(4, config.paragraphSpacing * 0.45)
                    let bStyle = makeImmersiveBlockParagraphStyle(for: bubbleBlock, baseSpacing: segSpacing)
                    result.append(makeStyledBodyParagraph(
                        segText,
                        index: index,
                        style: bStyle,
                        immersiveBlock: bubbleBlock,
                        hotIntensity: hotIntensity,
                        bubbleSegmentID: segIdx,
                        applyInlineDialogueColor: false
                    ))
                    lastStyle = bStyle
                    var bAttrs: [NSAttributedString.Key: Any] = [
                        .font: baseBodyFont,
                        .foregroundColor: bodyInk,
                        .paragraphStyle: bStyle,
                        .novelParagraphIndex: index,
                        .novelDialogueBubbleSide: side.rawValue,
                        .novelDialogueBubbleSegmentID: segIdx
                    ]
                    if let speaker, !speaker.isEmpty {
                        bAttrs[.novelDialogueSpeakerName] = speaker
                    }
                    lastAttrs = bAttrs
                } else {
                    let nStyle = bodyParagraph.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
                    nStyle.paragraphSpacing = isLastSeg
                        ? baseSpacing
                        : (nextIsBubble ? max(4, config.paragraphSpacing * 0.35) : max(6, config.paragraphSpacing * 0.55))
                    result.append(makeStyledBodyParagraph(
                        segText,
                        index: index,
                        style: nStyle,
                        immersiveBlock: nil,
                        hotIntensity: hotIntensity,
                        applyInlineDialogueColor: false
                    ))
                    lastStyle = nStyle
                    lastAttrs = [
                        .font: baseBodyFont,
                        .foregroundColor: bodyInk,
                        .paragraphStyle: nStyle,
                        .novelParagraphIndex: index
                    ]
                }
            }
            return (lastStyle, lastAttrs)
        }

        let paragraphs = ChapterBodyText.paragraphs(in: content).map(\.text)

        guard !paragraphs.isEmpty else {
            result.append(NSAttributedString(string: "（本章暂无内容）", attributes: bodyAttrs))
            return result
        }

        let activeComments = showComments ? comments : nil
        let paraAnchors = activeComments?.paragraphAnchorsByIndex ?? [:]
        let godAnchors = activeComments?.godCommentsByParagraphIndex ?? [:]
        let chapterAnchor = activeComments?.chapterAnchor
        let classifications = ReaderImmersiveBlockClassifier.classify(
            paragraphs: paragraphs,
            dialogueStyle: config.dialogueHighlightStyle,
            stripDialogueQuotes: config.dialogueBubbleStripQuotes,
            effects: config.immersiveEffects
        )

        let bilingualFont = config.resolvedUIFont(size: max(11, config.fontSize * 0.86), weight: .regular)
        let bilingualParagraphStyle = NSMutableParagraphStyle()
        bilingualParagraphStyle.lineSpacing = max(2, config.lineSpacing * 0.85)
        bilingualParagraphStyle.paragraphSpacingBefore = 4
        bilingualParagraphStyle.paragraphSpacing = config.paragraphSpacing
        bilingualParagraphStyle.firstLineHeadIndent = config.firstLineIndentEnabled ? config.fontSize * 1.72 : 0
        bilingualParagraphStyle.alignment = config.textAlignment.nsTextAlignment
        bilingualParagraphStyle.lineBreakMode = .byWordWrapping

        func makeBilingualTranslationLine(_ trans: String, index: Int, appendNewline: Bool) -> NSAttributedString {
            var attrs: [NSAttributedString.Key: Any] = [
                .font: bilingualFont,
                .foregroundColor: secondaryInk,
                .paragraphStyle: bilingualParagraphStyle,
                .novelParagraphIndex: index
            ]
            if abs(config.letterSpacing) > 0.01 {
                attrs[.kern] = config.letterSpacing * 0.86
            }
            return NSAttributedString(string: appendNewline ? (trans + "\n") : trans, attributes: attrs)
        }

        if paraAnchors.isEmpty && godAnchors.isEmpty && chapterAnchor == nil {
            for (idx, para) in paragraphs.enumerated() {
                let isLast = (idx == paragraphs.count - 1)
                let translation = (bilingualMode != .off) ? bilingualTranslations[idx] : nil

                if bilingualMode == .translatedOnly, let translation, !translation.isEmpty {
                    let line = isLast ? translation : (translation + "\n")
                    result.append(makeStyledBodyParagraph(line, index: idx, style: bodyParagraph))
                    continue
                }

                let hasBilingualBelow = (bilingualMode == .bilingual && !(translation ?? "").isEmpty)
                let activeSpacing: CGFloat = hasBilingualBelow ? 4 : config.paragraphSpacing
                if case .mixedDialogue(let side, let speaker, let segments) = classifications[idx] {
                    _ = appendMixedDialogueSegments(
                        side: side,
                        speaker: speaker,
                        segments: segments,
                        index: idx,
                        baseSpacing: activeSpacing,
                        hotIntensity: nil,
                        appendTrailingNewline: !isLast || hasBilingualBelow
                    )
                } else if let block = classifications[idx] {
                    let line = (!isLast || hasBilingualBelow) ? (block.displayText + "\n") : block.displayText
                    let bStyle = makeImmersiveBlockParagraphStyle(for: block, baseSpacing: activeSpacing)
                    result.append(makeStyledBodyParagraph(line, index: idx, style: bStyle, immersiveBlock: block))
                } else {
                    let line = (!isLast || hasBilingualBelow) ? (para + "\n") : para
                    let pStyle: NSMutableParagraphStyle
                    if hasBilingualBelow {
                        pStyle = bodyParagraph.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
                        pStyle.paragraphSpacing = 4
                    } else {
                        pStyle = bodyParagraph
                    }
                    result.append(makeStyledBodyParagraph(line, index: idx, style: pStyle))
                }
                if hasBilingualBelow, let translation {
                    result.append(makeBilingualTranslationLine(translation, index: idx, appendNewline: !isLast))
                }
            }
            return result
        }

        let cStyle = config.commentStyle
        let bubbleCSS = css.commentBubble
        let godCSS = css.godComment
        let godTagCSS = css.godCommentTag
        let godTextCSS = css.godCommentText

        let bubbleAlpha = bubbleCSS.opacity ?? CGFloat(min(max(cStyle.bubbleOpacity, 0.35), 1.0))
        let bubbleTextColor = (
            bubbleCSS.color?.resolveUIColor(accent: defaultAccentColor, ink: inkColor, secondaryInk: secondaryInk, paper: paperColor)
            ?? defaultAccentColor
        ).withAlphaComponent(bubbleAlpha)
        let badgeFontSize = bubbleCSS.resolvedFontSize(
            baseFontSize: config.fontSize,
            fallback: max(10, config.fontSize * CGFloat(min(max(cStyle.bubbleFontScale, 0.58), 0.92)))
        )
        let badgeFont = bubbleCSS.fontFamilyName != nil
            ? bubbleCSS.resolvedFont(baseFont: baseBodyFont, fallbackSize: badgeFontSize, fallbackWeight: bubbleCSS.fontWeight ?? .semibold)
            : UIFont.monospacedDigitSystemFont(ofSize: badgeFontSize, weight: bubbleCSS.fontWeight ?? .semibold)
        let minHot = max(1, cStyle.minHotCommentCount)
        let maxParaComments = paraAnchors.values.map(\.count).max() ?? 0

        let godTagHasBox = godTagCSS.hasBoxDecoration
        let godTagPadL: CGFloat = godTagHasBox ? max(4, godTagCSS.padding.left) : 0
        let godTagPadR: CGFloat = godTagHasBox ? max(4, godTagCSS.padding.right) : 0
        var resolvedGodTagColor = (
            godTagCSS.color?.resolveUIColor(accent: defaultAccentColor, ink: inkColor, secondaryInk: secondaryInk, paper: paperColor)
            ?? defaultAccentColor
        ).withAlphaComponent(godTagCSS.opacity ?? 1.0)
        // Safety net: if a tag has no background box, prevent invisible light-on-light / dark-on-dark ink.
        if !godTagHasBox {
            let bgSample = godCSS.backgroundColor?.resolveUIColor(accent: defaultAccentColor, ink: inkColor, secondaryInk: secondaryInk, paper: paperColor)
                ?? godCSS.backgroundGradient?.stops.first?.resolveUIColor(accent: defaultAccentColor, ink: inkColor, secondaryInk: secondaryInk, paper: paperColor)
                ?? paperColor
            if abs(Self.relativeLuminance(of: resolvedGodTagColor) - Self.relativeLuminance(of: bgSample)) < 0.16 {
                resolvedGodTagColor = defaultAccentColor
            }
        }
        let godTagColor = resolvedGodTagColor
        let godTagSize = godTagCSS.resolvedFontSize(baseFontSize: config.fontSize, fallback: max(11, config.fontSize * 0.72))
        let godTagFont = godTagCSS.fontFamilyName != nil
            ? godTagCSS.resolvedFont(baseFont: baseBodyFont, fallbackSize: godTagSize, fallbackWeight: godTagCSS.fontWeight ?? .semibold)
            : UIFont.systemFont(ofSize: godTagSize, weight: godTagCSS.fontWeight ?? .semibold)

        let godBodyColor = (
            godTextCSS.color?.resolveUIColor(accent: defaultAccentColor, ink: inkColor, secondaryInk: secondaryInk, paper: paperColor)
            ?? secondaryInk
        ).withAlphaComponent(godTextCSS.opacity ?? 1.0)
        let godBodySize = godTextCSS.resolvedFontSize(baseFontSize: config.fontSize, fallback: max(12, config.fontSize * 0.80))
        let godBodyFont = godTextCSS.fontFamilyName != nil || godTextCSS.fontWeight != nil || godTextCSS.isItalic != nil
            ? godTextCSS.resolvedFont(baseFont: baseBodyFont, fallbackSize: godBodySize, fallbackWeight: godTextCSS.fontWeight ?? .regular)
            : config.resolvedUIFont(size: godBodySize, weight: .regular)

        let godParagraphStyle = NSMutableParagraphStyle()
        godParagraphStyle.lineSpacing = godTextCSS.lineHeight.map { max(2, $0 - godBodySize) } ?? max(4, config.lineSpacing * 0.65)
        godParagraphStyle.paragraphSpacing = max(6, config.paragraphSpacing + godCSS.margin.bottom + godCSS.padding.bottom)
        godParagraphStyle.paragraphSpacingBefore = max(3, godCSS.margin.top + godCSS.padding.top)
        let godLeftInset = max(8, godCSS.padding.left)
        let godRightInset = max(6, godCSS.padding.right)
        godParagraphStyle.firstLineHeadIndent = godLeftInset + godTagPadL
        godParagraphStyle.headIndent = godLeftInset
        godParagraphStyle.tailIndent = -godRightInset
        godParagraphStyle.alignment = godCSS.textAlignment ?? .left
        godParagraphStyle.lineBreakMode = .byWordWrapping

        for (idx, para) in paragraphs.enumerated() {
            let hasGodBelow = !(godAnchors[idx]?.isEmpty ?? true)
            let isLast = (idx == paragraphs.count - 1)
            let block = classifications[idx]
            let displayPara = block?.displayText ?? para

            let hotIntensity: CGFloat? = {
                guard config.immersiveEffects.hotParagraphGlowBarEnabled,
                      let anchor = paraAnchors[idx],
                      anchor.count >= max(3, minHot) else { return nil }
                let denom = max(5, maxParaComments)
                return min(1.0, max(0.32, CGFloat(anchor.count) / CGFloat(denom)))
            }()

            let paraStyle: NSMutableParagraphStyle
            let paraAttrs: [NSAttributedString.Key: Any]
            if case .mixedDialogue(let side, let speaker, let segments) = block {
                let baseSpacing = hasGodBelow ? max(4, config.paragraphSpacing * 0.35) : config.paragraphSpacing
                let appended = appendMixedDialogueSegments(
                    side: side,
                    speaker: speaker,
                    segments: segments,
                    index: idx,
                    baseSpacing: baseSpacing,
                    hotIntensity: hotIntensity,
                    appendTrailingNewline: false
                )
                paraStyle = appended.lastStyle
                var attrs = appended.lastNewlineAttrs
                if let hotIntensity {
                    attrs[.novelHotCommentIntensity] = hotIntensity
                }
                if abs(config.letterSpacing) > 0.01 {
                    attrs[.kern] = config.letterSpacing
                }
                paraAttrs = attrs
            } else {
                if let block {
                    let baseSpacing = hasGodBelow ? max(4, config.paragraphSpacing * 0.35) : config.paragraphSpacing
                    paraStyle = makeImmersiveBlockParagraphStyle(for: block, baseSpacing: baseSpacing)
                } else if hasGodBelow {
                    paraStyle = bodyParagraph.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
                    paraStyle.paragraphSpacing = max(4, config.paragraphSpacing * 0.35)
                } else {
                    paraStyle = bodyParagraph
                }

                var attrs: [NSAttributedString.Key: Any] = [
                    .font: baseBodyFont,
                    .foregroundColor: bodyInk,
                    .paragraphStyle: paraStyle,
                    .novelParagraphIndex: idx
                ]
                if let block {
                    if case .dialogueBubble(let side, let speaker, _) = block {
                        attrs[.novelDialogueBubbleSide] = side.rawValue
                        if let speaker, !speaker.isEmpty {
                            attrs[.novelDialogueSpeakerName] = speaker
                        }
                    } else {
                        attrs[.novelImmersiveBlockKind] = block.coreTextTag
                    }
                }
                if let hotIntensity {
                    attrs[.novelHotCommentIntensity] = hotIntensity
                }
                if abs(config.letterSpacing) > 0.01 {
                    attrs[.kern] = config.letterSpacing
                }
                paraAttrs = attrs
                result.append(makeStyledBodyParagraph(displayPara, index: idx, style: paraStyle, immersiveBlock: block, hotIntensity: hotIntensity))
            }

            if let anchor = paraAnchors[idx], anchor.count >= minHot {
                let rawInner = (bubbleCSS.before.text ?? "") + "\(anchor.count)" + (bubbleCSS.after.text ?? "")
                let unbreakableInner = rawInner.replacingOccurrences(of: " ", with: "\u{00A0}")

                var labelAttrs: [NSAttributedString.Key: Any] = [
                    .font: badgeFont,
                    .foregroundColor: bubbleTextColor
                ]
                if let kern = bubbleCSS.letterSpacing, abs(kern) > 0.01 { labelAttrs[.kern] = kern }
                let labelAttrString = NSAttributedString(string: unbreakableInner, attributes: labelAttrs)
                let measureLine = CTLineCreateWithAttributedString(labelAttrString)
                var textAscent: CGFloat = 0
                var textDescent: CGFloat = 0
                var textLeading: CGFloat = 0
                let textWidth = CGFloat(CTLineGetTypographicBounds(measureLine, &textAscent, &textDescent, &textLeading))

                let metrics = bubbleCSS.resolvedCommentBubbleMetrics(
                    textWidth: textWidth,
                    ascent: textAscent,
                    descent: textDescent
                )
                let bodyCenterY = (baseBodyFont.ascender + baseBodyFont.descender) * 0.5
                let baselineShift = bubbleCSS.baselineOffset ?? 0
                let bubbleBottomFromBaseline = bodyCenterY - metrics.height * 0.5 + baselineShift
                let bubbleTopFromBaseline = bubbleBottomFromBaseline + metrics.height

                let runAscent = max(baseBodyFont.ascender, max(0, bubbleTopFromBaseline))
                let runDescent = max(-baseBodyFont.descender, max(0, -bubbleBottomFromBaseline))

                // Breakable separator before the badge (no bubble decoration) so CoreText wraps the
                // entire atomic bubble cleanly onto the next line instead of splitting across lines.
                let sepAttrs: [NSAttributedString.Key: Any] = [
                    .font: badgeFont,
                    .paragraphStyle: paraStyle,
                    .novelCommentAnchorID: anchor.id
                ]
                result.append(NSAttributedString(string: " ", attributes: sepAttrs))

                let payload = ParagraphBubbleRunPayload(
                    anchorID: anchor.id,
                    badgeAttributedText: labelAttrString,
                    bubbleWidth: metrics.width,
                    bubbleHeight: metrics.height,
                    bubbleBottomFromBaseline: bubbleBottomFromBaseline,
                    textShiftX: metrics.textShiftX,
                    textShiftY: metrics.textShiftY,
                    hasBoxDecoration: bubbleCSS.hasBoxDecoration
                )
                let visibleToken = unbreakableInner.isEmpty ? "\u{FFFC}" : unbreakableInner
                let firstCharEnd = visibleToken.index(after: visibleToken.startIndex)
                let headStr = String(visibleToken[..<firstCharEnd])
                let tailStr = String(visibleToken[firstCharEnd...])

                var headAttrs: [NSAttributedString.Key: Any] = [
                    .font: badgeFont,
                    .foregroundColor: UIColor.clear,
                    .paragraphStyle: paraStyle,
                    .novelCommentBubbleKind: "paragraph",
                    .novelCommentBubblePayload: payload
                ]
                if let delegate = makeBubbleRunDelegate(width: metrics.width, ascent: runAscent, descent: runDescent) {
                    headAttrs[NSAttributedString.Key(rawValue: kCTRunDelegateAttributeName as String)] = delegate
                }
                result.append(NSAttributedString(string: headStr, attributes: headAttrs))

                if !tailStr.isEmpty {
                    // Zero-width trailing chars preserve exact plain-text token ("✦15", "42") for VoiceOver/tests
                    // without adding advance width or allowing a line wrap after the bubble head.
                    var tailAttrs: [NSAttributedString.Key: Any] = [
                        .font: badgeFont,
                        .foregroundColor: UIColor.clear,
                        .paragraphStyle: paraStyle,
                        .novelCommentBubbleKind: "paragraph",
                        .novelCommentBubblePayload: payload
                    ]
                    if let zeroDelegate = makeBubbleRunDelegate(width: 0, ascent: runAscent, descent: runDescent) {
                        tailAttrs[NSAttributedString.Key(rawValue: kCTRunDelegateAttributeName as String)] = zeroDelegate
                    }
                    result.append(NSAttributedString(string: tailStr, attributes: tailAttrs))
                }
            }

            if !isLast || hasGodBelow || chapterAnchor != nil {
                result.append(NSAttributedString(string: "\n", attributes: paraAttrs))
            }

            if let rawGods = godAnchors[idx], !rawGods.isEmpty {
                let gods = Array(rawGods.prefix(max(1, cStyle.godCommentMaxCount)))
                let defaultAfter = godTagHasBox ? "" : "｜"
                let tagText = (godTagCSS.before.text ?? "") + (godTagCSS.contentOverride ?? "神评") + (godTagCSS.after.text ?? defaultAfter)
                for (gIdx, god) in gods.enumerated() {
                    let isLastGod = (gIdx == gods.count - 1)
                    var tagAttrs: [NSAttributedString.Key: Any] = [
                        .font: godTagFont,
                        .foregroundColor: godTagColor,
                        .paragraphStyle: godParagraphStyle,
                        .novelCommentAnchorID: god.id,
                        .novelCommentBubbleKind: "god"
                    ]
                    if godTagHasBox {
                        tagAttrs[.novelGodCommentTag] = true
                    }
                    var textAttrs: [NSAttributedString.Key: Any] = [
                        .font: godBodyFont,
                        .foregroundColor: godBodyColor,
                        .paragraphStyle: godParagraphStyle,
                        .novelCommentAnchorID: god.id,
                        .novelCommentBubbleKind: "god"
                    ]
                    if let kern = godTextCSS.letterSpacing, abs(kern) > 0.01 { textAttrs[.kern] = kern }
                    result.append(NSAttributedString(string: tagText, attributes: tagAttrs))
                    if godTagHasBox,
                       let spacerDelegate = makeBubbleRunDelegate(width: godTagPadR + 6, ascent: 0, descent: 0) {
                        let spacerAttrs: [NSAttributedString.Key: Any] = [
                            .font: godBodyFont,
                            .foregroundColor: UIColor.clear,
                            .paragraphStyle: godParagraphStyle,
                            .novelCommentAnchorID: god.id,
                            .novelCommentBubbleKind: "god",
                            NSAttributedString.Key(rawValue: kCTRunDelegateAttributeName as String): spacerDelegate
                        ]
                        result.append(NSAttributedString(string: "\u{FFFC}", attributes: spacerAttrs))
                    }
                    let renderedGodText: String
                    if cStyle.godCommentMaxLines > 0 {
                        let tagWidth = (tagText as NSString).size(withAttributes: [.font: godTagFont]).width + (godTagHasBox ? (godTagPadR + 6) : 0)
                        let cardBudgetWidth = max(180, 340 - (godParagraphStyle.headIndent + abs(godParagraphStyle.tailIndent)))
                        renderedGodText = truncateGodCommentText(
                            god.previewText,
                            font: godBodyFont,
                            firstLineUsedWidth: tagWidth,
                            lineWidth: cardBudgetWidth,
                            maxLines: cStyle.godCommentMaxLines
                        )
                    } else {
                        renderedGodText = god.previewText
                    }
                    result.append(NSAttributedString(string: renderedGodText, attributes: textAttrs))
                    if !isLast || !isLastGod || chapterAnchor != nil {
                        result.append(NSAttributedString(string: "\n", attributes: textAttrs))
                    }
                }
            }
        }

        if let chapterAnchor {
            let bar = cStyle.chapterBar
            if bar.isEnabled {
                let barAccent = bar.accentColorHex.flatMap { UIColor(hexString: $0) } ?? defaultAccentColor
                let barInk = bar.textColorHex.flatMap { UIColor(hexString: $0) } ?? config.resolvedTextUIColor
                let barMuted = barInk.withAlphaComponent(0.62)
                let previews = comments?.hotCommentPreviews(limit: bar.previewCount) ?? []
                let cardInset: CGFloat = bar.style == .minimalBanner ? 10 : 14

                let headerStyle = NSMutableParagraphStyle()
                headerStyle.paragraphSpacingBefore = 24
                headerStyle.paragraphSpacing = previews.isEmpty ? 6 : 10
                headerStyle.firstLineHeadIndent = cardInset
                headerStyle.headIndent = cardInset
                headerStyle.tailIndent = -cardInset
                headerStyle.lineSpacing = 2

                let headerFontSize = max(12.5, min(16, config.fontSize * 0.78))
                let titleStr = bar.resolvedHeaderTitle
                let countBadge = chapterAnchor.count > 0 ? " · \(chapterAnchor.count) 条热评" : " · 读者讨论"
                let baseHeaderAttrs: [NSAttributedString.Key: Any] = [
                    .paragraphStyle: headerStyle,
                    .novelCommentAnchorID: chapterAnchor.id,
                    .novelCommentBubbleKind: "chapter",
                    .novelChapterBarRole: "header"
                ]

                var titleAttrs = baseHeaderAttrs
                titleAttrs[.font] = UIFont.systemFont(ofSize: headerFontSize, weight: .semibold)
                titleAttrs[.foregroundColor] = barInk
                result.append(NSAttributedString(string: titleStr, attributes: titleAttrs))

                var countAttrs = baseHeaderAttrs
                countAttrs[.font] = UIFont.monospacedDigitSystemFont(ofSize: max(11.5, headerFontSize - 1), weight: .medium)
                countAttrs[.foregroundColor] = barAccent
                result.append(NSAttributedString(string: countBadge, attributes: countAttrs))

                var expandAttrs = baseHeaderAttrs
                expandAttrs[.font] = UIFont.systemFont(ofSize: max(11, headerFontSize - 1.5), weight: .medium)
                expandAttrs[.foregroundColor] = barMuted
                result.append(NSAttributedString(string: "   展开全部 ›\n", attributes: expandAttrs))

                let itemFontSize = max(12, min(15.5, config.fontSize * 0.74))
                if previews.isEmpty {
                    let emptyStyle = NSMutableParagraphStyle()
                    emptyStyle.firstLineHeadIndent = cardInset
                    emptyStyle.headIndent = cardInset
                    emptyStyle.tailIndent = -cardInset
                    emptyStyle.lineSpacing = 3
                    emptyStyle.paragraphSpacing = 4
                    let hint = chapterAnchor.count > 0
                        ? "点击展开查看本章 \(chapterAnchor.count) 条热评与书友讨论 ›"
                        : "这一章很安静，点击写下你的第一条本章说 ›"
                    let emptyAttrs: [NSAttributedString.Key: Any] = [
                        .font: UIFont.systemFont(ofSize: itemFontSize, weight: .regular),
                        .foregroundColor: barMuted,
                        .paragraphStyle: emptyStyle,
                        .novelCommentAnchorID: chapterAnchor.id,
                        .novelCommentBubbleKind: "chapter",
                        .novelChapterBarRole: "item"
                    ]
                    result.append(NSAttributedString(string: hint, attributes: emptyAttrs))
                } else {
                    for (pIdx, preview) in previews.enumerated() {
                        let isLastPreview = (pIdx == previews.count - 1)
                        let itemStyle = NSMutableParagraphStyle()
                        itemStyle.firstLineHeadIndent = cardInset
                        itemStyle.headIndent = cardInset
                        itemStyle.tailIndent = -cardInset
                        itemStyle.lineSpacing = 3.5
                        itemStyle.paragraphSpacing = isLastPreview ? 4 : 6

                        let baseItemAttrs: [NSAttributedString.Key: Any] = [
                            .paragraphStyle: itemStyle,
                            .novelCommentAnchorID: chapterAnchor.id,
                            .novelCommentBubbleKind: "chapter",
                            .novelChapterBarRole: "item"
                        ]

                        if bar.showAuthorAndLikes {
                            let prefix: String
                            let prefixColor: UIColor
                            if preview.isGodComment {
                                let label = preview.author.isEmpty ? "神评" : preview.author
                                prefix = "\(label) · "
                                prefixColor = barAccent
                            } else {
                                let author = preview.author.isEmpty ? "书友" : preview.author
                                prefix = "\(author)："
                                prefixColor = barMuted
                            }
                            var authorAttrs = baseItemAttrs
                            authorAttrs[.font] = UIFont.systemFont(ofSize: max(11.5, itemFontSize - 0.5), weight: .semibold)
                            authorAttrs[.foregroundColor] = prefixColor
                            result.append(NSAttributedString(string: prefix, attributes: authorAttrs))
                        }

                        let maxLen = 58
                        let snippet = preview.content.count > maxLen
                            ? String(preview.content.prefix(maxLen)) + "…"
                            : preview.content
                        var bodyAttrs = baseItemAttrs
                        bodyAttrs[.font] = UIFont.systemFont(ofSize: itemFontSize, weight: .regular)
                        bodyAttrs[.foregroundColor] = barInk.withAlphaComponent(0.90)
                        result.append(NSAttributedString(string: snippet, attributes: bodyAttrs))

                        if bar.showAuthorAndLikes && preview.likes > 0 {
                            var likeAttrs = baseItemAttrs
                            likeAttrs[.font] = UIFont.monospacedDigitSystemFont(ofSize: max(10.5, itemFontSize - 1.5), weight: .medium)
                            likeAttrs[.foregroundColor] = barMuted
                            result.append(NSAttributedString(string: "  ♥ \(preview.likes)", attributes: likeAttrs))
                        }

                        if !isLastPreview {
                            result.append(NSAttributedString(string: "\n", attributes: bodyAttrs))
                        }
                    }
                }
            } else {
                let chapterStyle = NSMutableParagraphStyle()
                chapterStyle.paragraphSpacingBefore = 12
                chapterStyle.paragraphSpacing = 8
                chapterStyle.alignment = .center

                let label = chapterAnchor.count > 0
                    ? "〔 \(bar.resolvedHeaderTitle) · \(chapterAnchor.count) 条热评 › 〕"
                    : "〔 \(bar.resolvedHeaderTitle) · 写下本章章评 › 〕"
                let chapterAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.monospacedDigitSystemFont(ofSize: max(12, config.fontSize * 0.78), weight: .medium),
                    .foregroundColor: defaultAccentColor,
                    .paragraphStyle: chapterStyle,
                    .novelCommentAnchorID: chapterAnchor.id,
                    .novelCommentBubbleKind: "chapter"
                ]
                result.append(NSAttributedString(string: label, attributes: chapterAttrs))
            }
        }

        return result
    }

    /// Truncates a god-comment body cleanly to at most `maxLines` visual lines using CoreText line breaking.
    static func truncateGodCommentText(
        _ text: String,
        font: UIFont,
        firstLineUsedWidth: CGFloat,
        lineWidth: CGFloat,
        maxLines: Int
    ) -> String {
        let limit = max(1, maxLines)
        let clean = text.replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return clean }

        let attr = NSAttributedString(string: clean, attributes: [.font: font])
        let typesetter = CTTypesetterCreateWithAttributedString(attr)
        let utf16Count = attr.length
        var start = 0
        var lineIndex = 0
        var lastLineStart = 0

        while start < utf16Count && lineIndex < limit {
            let budget = lineIndex == 0 ? max(48, lineWidth - firstLineUsedWidth) : max(64, lineWidth)
            let count = CTTypesetterSuggestLineBreak(typesetter, start, Double(budget))
            if count <= 0 { break }
            lastLineStart = start
            start += count
            lineIndex += 1
        }

        if start >= utf16Count {
            return clean
        }

        let ns = clean as NSString
        // Leave room for trailing ellipsis on the final allowed line.
        let cutEnd = max(lastLineStart + 1, start - 1)
        let prefix = ns.substring(to: min(cutEnd, utf16Count))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return prefix + "…"
    }

}
