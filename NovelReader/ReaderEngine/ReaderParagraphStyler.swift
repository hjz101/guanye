import Observation
import SwiftUI
import UIKit

/// Only the current chapter is retained. Playback position belongs to the view's separate overlays.
@Observable
@MainActor
final class ReaderParagraphStyler {
    private struct StyleInput: Equatable {
        let fontFamily: ReaderFontFamily
        let customFont: String?
        let fontSize: CGFloat
        let indent: Bool
        let dropCap: Bool
        let capFont: ReaderFontFamily?
        let capColor: String?
        let dialogueColor: String?
        let dialogueHighlightStyle: DialogueHighlightStyle
        let dialogueBubbleStripQuotes: Bool
        let immersiveEffects: ImmersiveReadingEffectsConfig
        let rules: [HighlightRule]
        let isDark: Bool
        let accent: Color
        let bionicEnabled: Bool
        let bionicStrength: Double

        init(config: ReaderTypographyConfig, accent: Color) {
            fontFamily = config.fontFamily
            customFont = config.customFontPostScriptName
            fontSize = config.fontSize
            indent = config.firstLineIndentEnabled
            dropCap = config.chapterTitleStyle.dropCapEnabled
            capFont = config.chapterTitleStyle.fontFamily
            capColor = config.chapterTitleStyle.colorHex
            dialogueColor = config.dialogueColorHex
            dialogueHighlightStyle = config.dialogueHighlightStyle
            dialogueBubbleStripQuotes = config.dialogueBubbleStripQuotes
            immersiveEffects = config.immersiveEffects
            rules = config.highlightRules
            isDark = config.resolvedIsDark
            self.accent = accent
            bionicEnabled = config.bionicReadingEnabled
            bionicStrength = config.bionicStrength
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.fontFamily == rhs.fontFamily && lhs.customFont == rhs.customFont
                && lhs.fontSize == rhs.fontSize && lhs.indent == rhs.indent
                && lhs.dropCap == rhs.dropCap && lhs.capFont == rhs.capFont
                && lhs.capColor == rhs.capColor && lhs.dialogueColor == rhs.dialogueColor
                && lhs.dialogueHighlightStyle == rhs.dialogueHighlightStyle
                && lhs.dialogueBubbleStripQuotes == rhs.dialogueBubbleStripQuotes
                && lhs.immersiveEffects == rhs.immersiveEffects
                && lhs.isDark == rhs.isDark && lhs.accent == rhs.accent
                && lhs.bionicEnabled == rhs.bionicEnabled && lhs.bionicStrength == rhs.bionicStrength
                && lhs.rules.elementsEqual(rhs.rules) { $0 == $1 && $0.pattern.utf16.elementsEqual($1.pattern.utf16) }
        }
    }

    struct StyledSegment: Identifiable {
        let id: Int
        let styledText: AttributedString
        let isDialogueBubble: Bool
    }

    struct Paragraph: Identifiable {
        let id: Int
        let rawText: String
        let styledText: AttributedString
        let immersiveBlock: ReaderImmersiveBlockKind?
        let styledSegments: [StyledSegment]

        var dialogueBubbleSide: DialogueBubbleSide? {
            switch immersiveBlock {
            case .dialogueBubble(let side, _, _), .mixedDialogue(let side, _, _):
                return side
            default:
                return nil
            }
        }
    }

    private(set) var paragraphs: [Paragraph] = []
    @ObservationIgnored private(set) var buildCount = 0
    @ObservationIgnored private(set) var ruleCompilationCount = 0
    @ObservationIgnored private var lastText: String?
    @ObservationIgnored private var lastStyle: StyleInput?

    func update(
        text: String,
        config: ReaderTypographyConfig,
        accent: Color,
        bilingualMode: ChapterBilingualMode = .off,
        bilingualTranslations: [Int: String] = [:]
    ) {
        let style = StyleInput(config: config, accent: accent)
        if bilingualMode == .off, let lastText, lastText.utf16.elementsEqual(text.utf16), lastStyle == style { return }
        lastText = bilingualMode == .off ? text : nil
        lastStyle = style
        buildCount += 1
        let compiled = config.highlightRules.compactMap { rule -> (HighlightRule, UIColor, NSRegularExpression)? in
            guard rule.isEnabled, let color = UIColor(hexString: rule.colorHex) else { return nil }
            ruleCompilationCount += 1
            guard let expression = rule.compiledExpression() else { return nil }
            return (rule, color, expression)
        }
        let dialogueColor = config.dialogueColorHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) }
        let highlighterColor: Color = dialogueColor
            ?? (config.resolvedIsDark
                ? Color(red: 0.90, green: 0.68, blue: 0.30)
                : Color(red: 0.96, green: 0.84, blue: 0.48))
        let emotionEnabled = config.immersiveEffects.emotionVolumeEnabled
        let boldUIFont = config.resolvedUIFont(size: config.fontSize, weight: .semibold)
        let whisperTextColor = Color(uiColor: config.resolvedTextUIColor).opacity(config.resolvedIsDark ? 0.64 : 0.62)

        let sourceParagraphs = ChapterBodyText.paragraphs(in: text)
        let classifications = ReaderImmersiveBlockClassifier.classify(
            paragraphs: sourceParagraphs.map(\.text),
            dialogueStyle: config.dialogueHighlightStyle,
            stripDialogueQuotes: config.dialogueBubbleStripQuotes,
            effects: config.immersiveEffects
        )

        func applyEmotionStyling(
            to attr: inout AttributedString,
            sliceText: String,
            range: Range<AttributedString.Index>
        ) {
            guard emotionEnabled else { return }
            switch ReaderImmersiveBlockClassifier.detectEmotionVolume(in: sliceText) {
            case .intense:
                attr[range].font = Font(boldUIFont)
            case .whisper:
                attr[range].foregroundColor = whisperTextColor
                attr[range].kern = config.letterSpacing + 0.85
            case .normal:
                break
            }
        }

        func makeStyledString(
            _ display: String,
            applyDialogueColor: Bool,
            applyDropCap: Bool,
            isWholeDialogueBlock: Bool = false
        ) -> AttributedString {
            var attr = AttributedString(display)
            if isWholeDialogueBlock {
                if let dialogueColor, config.dialogueHighlightStyle == .bookQuoteBar || config.dialogueHighlightStyle == .xuanPaperSeal {
                    attr.foregroundColor = dialogueColor
                }
                applyEmotionStyling(to: &attr, sliceText: display, range: attr.startIndex..<attr.endIndex)
            } else if applyDialogueColor {
                let ranges = TextPaginator.dialogueRanges(in: display)
                for range in ranges {
                    if let start = AttributedString.Index(range.lowerBound, within: attr),
                       let end = AttributedString.Index(range.upperBound, within: attr) {
                        if config.dialogueHighlightStyle == .highlighterBand {
                            attr[start..<end].backgroundColor = highlighterColor.opacity(config.resolvedIsDark ? 0.28 : 0.34)
                        } else if let dialogueColor {
                            attr[start..<end].foregroundColor = dialogueColor
                        }
                        applyEmotionStyling(to: &attr, sliceText: String(display[range]), range: start..<end)
                    }
                }
            }
            if config.bionicReadingEnabled {
                for nsRange in BionicReadingEngine.boldUTF16Ranges(in: display, strength: config.bionicStrength) {
                    guard let swiftRange = Range(nsRange, in: display),
                          let start = AttributedString.Index(swiftRange.lowerBound, within: attr),
                          let end = AttributedString.Index(swiftRange.upperBound, within: attr) else { continue }
                    attr[start..<end].font = Font(boldUIFont)
                }
            }
            for (rule, color, regex) in compiled {
                for hit in regex.matches(in: display, range: NSRange(location: 0, length: display.utf16.count)) where hit.range.length > 0 {
                    guard let range = Range(hit.range, in: display),
                          let start = AttributedString.Index(range.lowerBound, within: attr),
                          let end = AttributedString.Index(range.upperBound, within: attr) else { continue }
                    switch rule.style {
                    case .textColor:
                        attr[start..<end].foregroundColor = Color(uiColor: color)
                    case .backgroundTint:
                        attr[start..<end].backgroundColor = Color(uiColor: color).opacity(config.resolvedIsDark ? 0.28 : 0.20)
                    case .underline:
                        attr[start..<end].underlineStyle = .single
                        attr[start..<end].underlineColor = color
                    case .liquidGlassPill:
                        attr[start..<end].backgroundColor = Color(uiColor: color).opacity(config.resolvedIsDark ? 0.24 : 0.16)
                        attr[start..<end].foregroundColor = Color(uiColor: color)
                    case .highlighterStroke:
                        attr[start..<end].backgroundColor = Color(uiColor: color).opacity(config.resolvedIsDark ? 0.30 : 0.34)
                    case .boldEmphasis:
                        attr[start..<end].foregroundColor = Color(uiColor: color)
                        attr[start..<end].font = Font(boldUIFont)
                    }
                }
            }
            if applyDropCap, let first = display.first,
               let scalar = first.unicodeScalars.first, !CharacterSet.punctuationCharacters.contains(scalar),
               let second = display.index(display.startIndex, offsetBy: 1, limitedBy: display.endIndex),
               let start = AttributedString.Index(display.startIndex, within: attr),
               let end = AttributedString.Index(second, within: attr) {
                let font = config.chapterTitleStyle.fontFamily?.uiFont(size: config.fontSize * 1.52, weight: .bold)
                    ?? config.resolvedUIFont(size: config.fontSize * 1.52, weight: .bold)
                attr[start..<end].font = Font(font)
                attr[start..<end].foregroundColor = config.chapterTitleStyle.colorHex
                    .flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) } ?? accent
            }
            return attr
        }

        paragraphs = sourceParagraphs.enumerated().map { index, source in
            let block = classifications[index]
            if case .mixedDialogue(_, _, let segments) = block {
                let styledSegs: [StyledSegment] = segments.enumerated().map { segIdx, seg in
                    let segDisplay: String
                    if seg.isDialogueBubble {
                        segDisplay = seg.text
                    } else {
                        segDisplay = (config.firstLineIndentEnabled ? "　　" : "") + seg.text
                    }
                    let styled = makeStyledString(
                        segDisplay,
                        applyDialogueColor: false,
                        applyDropCap: false,
                        isWholeDialogueBlock: seg.isDialogueBubble
                    )
                    return StyledSegment(id: segIdx, styledText: styled, isDialogueBubble: seg.isDialogueBubble)
                }
                let fallback = makeStyledString(source.text, applyDialogueColor: false, applyDropCap: false)
                return Paragraph(
                    id: index,
                    rawText: source.text,
                    styledText: fallback,
                    immersiveBlock: block,
                    styledSegments: styledSegs
                )
            }

            let dropCap = index == 0 && config.chapterTitleStyle.dropCapEnabled && block == nil
            let isWholeDialogue: Bool
            if case .dialogueBubble = block {
                isWholeDialogue = true
            } else {
                isWholeDialogue = false
            }
            let display: String
            let translation = (bilingualMode != .off) ? bilingualTranslations[index] : nil
            if bilingualMode == .translatedOnly, let translation, !translation.isEmpty {
                display = (config.firstLineIndentEnabled ? "　　" : "") + translation
            } else if let block {
                display = block.displayText
            } else {
                display = (config.firstLineIndentEnabled && !dropCap ? "　　" : "") + source.text
            }
            var attr = makeStyledString(
                display,
                applyDialogueColor: block == nil && bilingualMode != .translatedOnly,
                applyDropCap: dropCap && bilingualMode != .translatedOnly,
                isWholeDialogueBlock: isWholeDialogue && bilingualMode != .translatedOnly
            )
            if bilingualMode == .bilingual, let translation, !translation.isEmpty {
                let indent = config.firstLineIndentEnabled ? "　　" : ""
                var transAttr = AttributedString("\n" + indent + translation)
                let transUIFont = config.resolvedUIFont(size: max(11, config.fontSize * 0.86), weight: .regular)
                transAttr.font = Font(transUIFont)
                transAttr.foregroundColor = Color(uiColor: config.resolvedSecondaryUIColor)
                attr.append(transAttr)
            }
            return Paragraph(id: index, rawText: source.text, styledText: attr, immersiveBlock: block, styledSegments: [])
        }
    }
}
