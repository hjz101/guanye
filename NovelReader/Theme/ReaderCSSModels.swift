import CoreGraphics
import Foundation
import SwiftUI
import UIKit

// MARK: - CSS Value Types (100% Sendable, Shared by CoreText & SwiftUI)

enum CSSLength: Equatable, Hashable, Sendable {
    case points(CGFloat)
    case percent(CGFloat)

    func resolve(relativeTo base: CGFloat) -> CGFloat {
        switch self {
        case .points(let v): return v
        case .percent(let p): return base * (p / 100.0)
        }
    }
}

struct CSSEdgeInsets: Equatable, Hashable, Sendable {
    var top: CGFloat = 0
    var right: CGFloat = 0
    var bottom: CGFloat = 0
    var left: CGFloat = 0

    static let zero = CSSEdgeInsets()

    var hasAnyPositive: Bool {
        top > 0 || right > 0 || bottom > 0 || left > 0
    }
}

enum CSSBorderLineStyle: String, Equatable, Hashable, Sendable {
    case none
    case solid
    case dashed
    case dotted
    case double
}

struct CSSBorderEdge: Equatable, Hashable, Sendable {
    var width: CGFloat = 0
    var style: CSSBorderLineStyle = .none
    var color: CSSColorToken? = nil

    var isVisible: Bool { width > 0.05 && style != .none }
}

struct CSSBorders: Equatable, Hashable, Sendable {
    var top = CSSBorderEdge()
    var right = CSSBorderEdge()
    var bottom = CSSBorderEdge()
    var left = CSSBorderEdge()

    var hasAny: Bool { top.isVisible || right.isVisible || bottom.isVisible || left.isVisible }

    var isUniform: Bool {
        top == right && right == bottom && bottom == left
    }
}

enum CSSColorToken: Equatable, Hashable, Sendable {
    case rgba(r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat)
    case variable(String) // "--accent", "--ink", "--ink-secondary", "--paper"
    case clear

    func resolveUIColor(accent: UIColor, ink: UIColor, secondaryInk: UIColor, paper: UIColor) -> UIColor {
        switch self {
        case .rgba(let r, let g, let b, let a):
            return UIColor(red: r, green: g, blue: b, alpha: a)
        case .clear:
            return .clear
        case .variable(let name):
            switch name.lowercased() {
            case "--accent": return accent
            case "--ink": return ink
            case "--ink-secondary": return secondaryInk
            case "--paper": return paper
            default: return accent
            }
        }
    }
}

struct CSSGradient: Equatable, Hashable, Sendable {
    var angleDegrees: CGFloat = 90
    var stops: [CSSColorToken]
}

struct CSSShadow: Equatable, Hashable, Sendable {
    var offsetX: CGFloat
    var offsetY: CGFloat
    var blur: CGFloat
    var color: CSSColorToken
}

enum CSSBackgroundSize: Equatable, Hashable, Sendable {
    case stretch
    case contain
    case cover
    case auto
    case explicit(width: CSSLength?, height: CSSLength?)
}

struct CSSBackgroundPosition: Equatable, Hashable, Sendable {
    var horizontalFraction: CGFloat = 0.5 // 0 = left, 0.5 = center, 1 = right
    var verticalFraction: CGFloat = 0.5   // 0 = top, 0.5 = center, 1 = bottom
    var offsetX: CGFloat? = nil           // explicit pixel/point X offset (e.g. `31px 0`)
    var offsetY: CGFloat? = nil           // explicit pixel/point Y offset (e.g. `31px 0`)

    static let center = CSSBackgroundPosition(horizontalFraction: 0.5, verticalFraction: 0.5)
    static let bottomCenter = CSSBackgroundPosition(horizontalFraction: 0.5, verticalFraction: 1.0)
    static let topLeft = CSSBackgroundPosition(horizontalFraction: 0.0, verticalFraction: 0.0)
}

enum CSSBackgroundRepeat: String, Equatable, Hashable, Sendable {
    case noRepeat = "no-repeat"
    case repeatAll = "repeat"
    case repeatX = "repeat-x"
    case repeatY = "repeat-y"
}

struct CSSPseudoContent: Equatable, Hashable, Sendable {
    var text: String? = nil
    var color: CSSColorToken? = nil
}

struct CSSStyleBlock: Equatable, Hashable, Sendable {
    var color: CSSColorToken? = nil
    var fontSize: CSSLength? = nil
    var fontSizeEm: CGFloat? = nil
    var fontWeight: UIFont.Weight? = nil
    var isItalic: Bool? = nil
    var fontFamilyName: String? = nil
    var letterSpacing: CGFloat? = nil
    var lineHeight: CGFloat? = nil
    var textAlignment: NSTextAlignment? = nil
    var opacity: CGFloat? = nil
    var baselineOffset: CGFloat? = nil

    var backgroundColor: CSSColorToken? = nil
    var backgroundGradient: CSSGradient? = nil
    var backgroundSVGXML: String? = nil
    var backgroundImageData: Data? = nil
    var clearsBackgroundImage: Bool = false
    var backgroundSize: CSSBackgroundSize = .stretch
    var backgroundPosition: CSSBackgroundPosition = .center
    var backgroundRepeat: CSSBackgroundRepeat = .noRepeat
    var svgCapInsets: CSSEdgeInsets? = nil

    var borders = CSSBorders()
    var borderRadius: CGFloat? = nil
    var borderRadiusIsCapsule: Bool = false
    var padding = CSSEdgeInsets()
    var margin = CSSEdgeInsets()
    var shadow: CSSShadow? = nil
    var width: CGFloat? = nil
    var minWidth: CGFloat? = nil
    var height: CGFloat? = nil
    var minHeight: CGFloat? = nil
    var bubbleScale: CGFloat = 1.0
    /// Horizontal shift of the label inside the bubble (pt, positive = right).
    var textOffsetX: CGFloat = 0
    /// Vertical shift of the label inside the bubble (pt, positive = down).
    var textOffsetY: CGFloat = 0
    /// True when the CSS splits chapter number (`::before`) and title (`::after`) inside the title box.
    var prefersSplitHeading: Bool = false

    var contentOverride: String? = nil
    var before = CSSPseudoContent()
    var after = CSSPseudoContent()

    var hasBoxDecoration: Bool {
        backgroundColor != nil || backgroundGradient != nil || backgroundSVGXML != nil || backgroundImageData != nil || borders.hasAny || shadow != nil
    }

    var hasExplicitBubbleGeometry: Bool {
        width != nil || minWidth != nil || height != nil || minHeight != nil ||
        abs(bubbleScale - 1.0) > 0.005 || abs(textOffsetX) > 0.05 || abs(textOffsetY) > 0.05
    }

    struct CommentBubbleMetrics: Equatable, Sendable {
        let width: CGFloat
        let height: CGFloat
        /// Combined X shift of text from bubble center (positive = right).
        let textShiftX: CGFloat
        /// Combined Y shift of text from bubble center (positive = down).
        let textShiftY: CGFloat
    }

    /// Single source of truth for paragraph comment bubble size & text offset shared by
    /// CoreText paginated rendering and SwiftUI vertical-scroll / live-preview rendering.
    func resolvedCommentBubbleMetrics(textWidth: CGFloat, ascent: CGFloat, descent: CGFloat) -> CommentBubbleMetrics {
        let scale = min(max(bubbleScale, 0.5), 2.5)
        let padLeft = hasBoxDecoration ? max(4.0, padding.left) : padding.left
        let padRight = hasBoxDecoration ? max(4.0, padding.right) : padding.right
        let padTop = hasBoxDecoration ? max(1.5, padding.top) : padding.top
        let padBottom = hasBoxDecoration ? max(1.5, padding.bottom) : padding.bottom

        let textHeight = max(1, ascent + descent)
        let naturalHeight = textHeight + padTop + padBottom
        let naturalWidth = textWidth + padLeft + padRight

        let baseHeight: CGFloat
        if let explicitH = height, explicitH > 0 {
            baseHeight = explicitH
        } else {
            baseHeight = max(naturalHeight, minHeight ?? 0)
        }

        let baseWidth: CGFloat
        if let explicitW = width, explicitW > 0 {
            baseWidth = explicitW
        } else {
            let minAutoW = hasBoxDecoration ? max(18.0, baseHeight) : 0
            baseWidth = max(max(naturalWidth, minWidth ?? 0), minAutoW)
        }

        let resolvedWidth = max(8, baseWidth * scale)
        let resolvedHeight = max(8, baseHeight * scale)
        let padShiftX = (padLeft - padRight) * 0.5 * scale
        let padShiftY = (padTop - padBottom) * 0.5 * scale

        return CommentBubbleMetrics(
            width: resolvedWidth,
            height: resolvedHeight,
            textShiftX: padShiftX + textOffsetX,
            textShiftY: padShiftY + textOffsetY
        )
    }

    func resolvedFontSize(baseFontSize: CGFloat, fallback: CGFloat) -> CGFloat {
        if let em = fontSizeEm {
            return min(max(baseFontSize * em, 6), 54)
        }
        if let len = fontSize {
            return min(max(len.resolve(relativeTo: baseFontSize), 6), 54)
        }
        return fallback
    }

    func resolvedCornerRadius(forHeight height: CGFloat) -> CGFloat {
        if borderRadiusIsCapsule { return height * 0.5 }
        guard let r = borderRadius else { return 0 }
        return min(max(r, 0), height * 0.5)
    }

    func resolvedFont(baseFont: UIFont, fallbackSize: CGFloat, fallbackWeight: UIFont.Weight) -> UIFont {
        let size = resolvedFontSize(baseFontSize: baseFont.pointSize, fallback: fallbackSize)
        let weight = fontWeight ?? fallbackWeight
        var font: UIFont
        if let rawFamily = fontFamilyName?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !rawFamily.isEmpty {
            switch rawFamily {
            case "serif", "songti", "stsong", "宋体":
                font = ReaderFontFamily.songti.uiFont(size: size, weight: weight)
            case "kaiti", "stkaiti", "楷体":
                font = ReaderFontFamily.kaiti.uiFont(size: size, weight: weight)
            case "fangsong", "stfangsong", "仿宋":
                font = UIFont(name: "STFangsong", size: size)
                    ?? ReaderFontFamily.songti.uiFont(size: size, weight: weight)
            case "sans-serif", "heiti", "pingfang", "黑体", "system":
                font = UIFont.systemFont(ofSize: size, weight: weight)
            case "monospace", "mono":
                font = UIFont.monospacedSystemFont(ofSize: size, weight: weight)
            default:
                font = UIFont(name: fontFamilyName ?? "", size: size)
                    ?? UIFont.systemFont(ofSize: size, weight: weight)
            }
        } else {
            let desc = baseFont.fontDescriptor
            font = UIFont(descriptor: desc, size: size)
            if fontWeight != nil {
                if baseFont.familyName.hasPrefix(".") {
                    font = UIFont.systemFont(ofSize: size, weight: weight)
                } else if weight.rawValue >= UIFont.Weight.semibold.rawValue,
                          let boldDesc = desc.withSymbolicTraits(desc.symbolicTraits.union(.traitBold)) {
                    font = UIFont(descriptor: boldDesc, size: size)
                } else {
                    let familyDesc = UIFontDescriptor(fontAttributes: [
                        .family: baseFont.familyName,
                        .traits: [UIFontDescriptor.TraitKey.weight: weight]
                    ])
                    font = UIFont(descriptor: familyDesc, size: size)
                }
            }
        }
        if isItalic == true, let italicDesc = font.fontDescriptor.withSymbolicTraits([font.fontDescriptor.symbolicTraits, .traitItalic]) {
            font = UIFont(descriptor: italicDesc, size: size)
        }
        return font
    }

    mutating func merge(from other: CSSStyleBlock) {
        if let v = other.color { color = v }
        if let v = other.fontSize { fontSize = v; fontSizeEm = nil }
        if let v = other.fontSizeEm { fontSizeEm = v; fontSize = nil }
        if let v = other.fontWeight { fontWeight = v }
        if let v = other.isItalic { isItalic = v }
        if let v = other.fontFamilyName { fontFamilyName = v }
        if let v = other.letterSpacing { letterSpacing = v }
        if let v = other.lineHeight { lineHeight = v }
        if let v = other.textAlignment { textAlignment = v }
        if let v = other.opacity { opacity = v }
        if let v = other.baselineOffset { baselineOffset = v }

        if let v = other.backgroundColor { backgroundColor = v }
        if other.clearsBackgroundImage {
            backgroundSVGXML = nil
            backgroundImageData = nil
            backgroundGradient = nil
            clearsBackgroundImage = true
        }
        if let v = other.backgroundGradient {
            backgroundGradient = v
            clearsBackgroundImage = false
        }
        if let v = other.backgroundSVGXML {
            backgroundSVGXML = v
            backgroundImageData = nil
            clearsBackgroundImage = false
        }
        if let v = other.backgroundImageData {
            backgroundImageData = v
            backgroundSVGXML = nil
            clearsBackgroundImage = false
        }
        if other.backgroundSize != .stretch { backgroundSize = other.backgroundSize }
        if other.backgroundPosition != .center { backgroundPosition = other.backgroundPosition }
        if other.backgroundRepeat != .noRepeat { backgroundRepeat = other.backgroundRepeat }
        if let v = other.svgCapInsets { svgCapInsets = v }
        if other.prefersSplitHeading { prefersSplitHeading = true }

        if other.borders.top.style != .none || other.borders.top.width > 0 { borders.top = other.borders.top }
        if other.borders.right.style != .none || other.borders.right.width > 0 { borders.right = other.borders.right }
        if other.borders.bottom.style != .none || other.borders.bottom.width > 0 { borders.bottom = other.borders.bottom }
        if other.borders.left.style != .none || other.borders.left.width > 0 { borders.left = other.borders.left }
        if let v = other.borderRadius { borderRadius = v }
        if other.borderRadiusIsCapsule { borderRadiusIsCapsule = true }

        if other.padding.top > 0 { padding.top = other.padding.top }
        if other.padding.right > 0 { padding.right = other.padding.right }
        if other.padding.bottom > 0 { padding.bottom = other.padding.bottom }
        if other.padding.left > 0 { padding.left = other.padding.left }
        if other.margin.top != 0 { margin.top = other.margin.top }
        if other.margin.right != 0 { margin.right = other.margin.right }
        if other.margin.bottom != 0 { margin.bottom = other.margin.bottom }
        if other.margin.left != 0 { margin.left = other.margin.left }
        if let v = other.shadow { shadow = v }
        if let v = other.width { width = v }
        if let v = other.minWidth { minWidth = v }
        if let v = other.height { height = v }
        if let v = other.minHeight { minHeight = v }
        if abs(other.bubbleScale - 1.0) > 0.005 { bubbleScale = other.bubbleScale }
        if abs(other.textOffsetX) > 0.005 { textOffsetX = other.textOffsetX }
        if abs(other.textOffsetY) > 0.005 { textOffsetY = other.textOffsetY }

        if let v = other.contentOverride { contentOverride = v }
        if let v = other.before.text { before.text = v }
        if let v = other.before.color { before.color = v }
        if let v = other.after.text { after.text = v }
        if let v = other.after.color { after.color = v }
    }
}

struct ReaderCSSDiagnostic: Identifiable, Equatable, Sendable {
    enum Severity: String, Sendable { case warning, error }
    let id = UUID()
    let line: Int
    let severity: Severity
    let message: String
}

enum ReaderCSSScope: String, Sendable {
    case chapterTitle = ".chapter-title"
    case commentBubble = ".comment-bubble"
    case godComment = ".god-comment"
}

struct ParsedReaderCSSBlock: Equatable, Sendable {
    struct Declaration: Equatable, Sendable {
        let property: String
        let value: String
        let line: Int
    }
    struct Rule: Equatable, Sendable {
        let selector: String
        let isDark: Bool
        let declarations: [Declaration]
    }
    let rules: [Rule]
    let diagnostics: [ReaderCSSDiagnostic]
}

struct ResolvedReaderCSS: Equatable, Sendable {
    var chapterTitle: CSSStyleBlock
    var chapterKicker: CSSStyleBlock
    var commentBubble: CSSStyleBlock
    var godComment: CSSStyleBlock
    var godCommentTag: CSSStyleBlock
    var godCommentText: CSSStyleBlock
    var usesCustomTitleCSS: Bool
    var usesCustomBubbleCSS: Bool
    var usesCustomGodCSS: Bool
}

