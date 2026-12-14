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
        let rules: [HighlightRule]
        let isDark: Bool
        let accent: Color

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
            rules = config.highlightRules
            isDark = config.resolvedIsDark
            self.accent = accent
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.fontFamily == rhs.fontFamily && lhs.customFont == rhs.customFont
                && lhs.fontSize == rhs.fontSize && lhs.indent == rhs.indent
                && lhs.dropCap == rhs.dropCap && lhs.capFont == rhs.capFont
                && lhs.capColor == rhs.capColor && lhs.dialogueColor == rhs.dialogueColor
                && lhs.dialogueHighlightStyle == rhs.dialogueHighlightStyle
                && lhs.dialogueBubbleStripQuotes == rhs.dialogueBubbleStripQuotes
                && lhs.isDark == rhs.isDark && lhs.accent == rhs.accent
                && lhs.rules.elementsEqual(rhs.rules) { $0 == $1 && $0.pattern.utf16.elementsEqual($1.pattern.utf16) }
        }
    }

    struct Paragraph: Identifiable {
        let id: Int
        let rawText: String
        let styledText: AttributedString
        let dialogueBubbleSide: DialogueBubbleSide?
    }

    private(set) var paragraphs: [Paragraph] = []
    @ObservationIgnored private(set) var buildCount = 0
    @ObservationIgnored private(set) var ruleCompilationCount = 0
    @ObservationIgnored private var lastText: String?
    @ObservationIgnored private var lastStyle: StyleInput?

    func update(text: String, config: ReaderTypographyConfig, accent: Color) {
        let style = StyleInput(config: config, accent: accent)
        if let lastText, lastText.utf16.elementsEqual(text.utf16), lastStyle == style { return }
        lastText = text
        lastStyle = style
        buildCount += 1
        let compiled = config.highlightRules.compactMap { rule -> (HighlightRule, UIColor, NSRegularExpression)? in
            guard rule.isEnabled, let color = UIColor(hexString: rule.colorHex) else { return nil }
            ruleCompilationCount += 1
            guard let expression = rule.compiledExpression() else { return nil }
            return (rule, color, expression)
        }
        let dialogueColor = config.dialogueColorHex.flatMap { UIColor(hexString: $0) }.map { Color(uiColor: $0) }
        let useGlassBubbles = (config.dialogueHighlightStyle == .liquidGlassBubbles)
        var dialogueTurnIndex = 0
        paragraphs = ChapterBodyText.paragraphs(in: text).enumerated().map { index, source in
            let bubbleText: String? = useGlassBubbles
                ? TextPaginator.standaloneDialogueText(from: source.text, stripQuotes: config.dialogueBubbleStripQuotes)
                : nil
            let bubbleSide: DialogueBubbleSide?
            if bubbleText != nil {
                bubbleSide = (dialogueTurnIndex % 2 == 0) ? .right : .left
                dialogueTurnIndex += 1
            } else {
                bubbleSide = nil
            }
            let dropCap = index == 0 && config.chapterTitleStyle.dropCapEnabled && bubbleSide == nil
            let display: String
            if let bubbleText {
                display = bubbleText
            } else {
                display = (config.firstLineIndentEnabled && !dropCap ? "　　" : "") + source.text
            }
            var attr = AttributedString(display)
            if bubbleSide == nil, let dialogueColor {
                for range in TextPaginator.dialogueRanges(in: display) {
                    if let start = AttributedString.Index(range.lowerBound, within: attr),
                       let end = AttributedString.Index(range.upperBound, within: attr) {
                        attr[start..<end].foregroundColor = dialogueColor
                    }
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
                    }
                }
            }
            if dropCap, let first = display.first,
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
            return Paragraph(id: index, rawText: source.text, styledText: attr, dialogueBubbleSide: bubbleSide)
        }
    }
}
