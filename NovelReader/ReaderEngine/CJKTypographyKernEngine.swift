import CoreGraphics
import Foundation
import UIKit

/// Editorial Chinese typography micro-kerning engine (WeRead / Apple Books style).
///
/// Applies visual-only `.kern` attributes to an `NSMutableAttributedString` without inserting or
/// deleting a single UTF-16 code unit, so every bookmark offset, highlight range, and TTS alignment
/// stays 100% bit-exact.
enum CJKTypographyKernEngine {

    private static let closingFullWidthPunctuation: Set<UInt32> = [
        0xFF0C, // ，
        0x3002, // 。
        0xFF01, // ！
        0xFF1F, // ？
        0xFF1B, // ；
        0xFF1A, // ：
        0x3001, // 、
        0xFF09, // ）
        0x300B, // 》
        0x300D, // 」
        0x300F, // 』
        0x201D, // ”
        0x2019, // ’
        0x3011, // 】
        0x3015, // 〕
        0xFF3D, // ］
        0x3009  // 〉
    ]

    private static let openingFullWidthPunctuation: Set<UInt32> = [
        0xFF08, // （
        0x300A, // 《
        0x300C, // 「
        0x300E, // 『
        0x201C, // “
        0x2018, // ‘
        0x3010, // 【
        0x3014, // 〔
        0xFF3B, // ［
        0x3008  // 〈
    ]

    @inline(__always)
    private static func isCJKIdeograph(_ v: UInt32) -> Bool {
        (v >= 0x4E00 && v <= 0x9FFF)
            || (v >= 0x3400 && v <= 0x4DBF)
            || (v >= 0xF900 && v <= 0xFAFF)
            || (v >= 0x20000 && v <= 0x2A6DF)
    }

    @inline(__always)
    private static func isASCIIAlnum(_ v: UInt32) -> Bool {
        (v >= 0x30 && v <= 0x39) // 0-9
            || (v >= 0x41 && v <= 0x5A) // A-Z
            || (v >= 0x61 && v <= 0x7A) // a-z
    }

    static func applyEditorialKerning(
        to attributed: NSMutableAttributedString,
        baseLetterSpacing: CGFloat,
        fontSize: CGFloat,
        panguSpacing: Bool,
        punctuationCompression: Bool
    ) {
        guard panguSpacing || punctuationCompression else { return }
        let text = attributed.string
        guard !text.isEmpty, fontSize > 0 else { return }

        let panguKern = fontSize * 0.16
        let squeezeKern = -fontSize * 0.36

        var prevScalarValue: UInt32 = 0
        var prevUTF16Offset: Int = 0
        var prevUTF16Length: Int = 0
        var hasPrev = false
        var utf16Cursor = 0

        for scalar in text.unicodeScalars {
            let v = scalar.value
            let len = scalar.utf16.count
            if hasPrev && prevScalarValue != 0x0A && v != 0x0A {
                var delta: CGFloat = 0
                if punctuationCompression {
                    let prevClosing = closingFullWidthPunctuation.contains(prevScalarValue)
                    let prevOpening = openingFullWidthPunctuation.contains(prevScalarValue)
                    let currClosing = closingFullWidthPunctuation.contains(v)
                    let currOpening = openingFullWidthPunctuation.contains(v)
                    if (prevClosing && (currClosing || currOpening)) || (prevOpening && currOpening) {
                        delta = squeezeKern
                    }
                }
                if delta == 0, panguSpacing {
                    let cjkToLatin = isCJKIdeograph(prevScalarValue) && isASCIIAlnum(v)
                    let latinToCJK = isASCIIAlnum(prevScalarValue) && isCJKIdeograph(v)
                    if cjkToLatin || latinToCJK {
                        delta = panguKern
                    }
                }
                if delta != 0 {
                    let targetRange = NSRange(location: prevUTF16Offset, length: prevUTF16Length)
                    attributed.addAttribute(.kern, value: baseLetterSpacing + delta, range: targetRange)
                }
            }
            prevScalarValue = v
            prevUTF16Offset = utf16Cursor
            prevUTF16Length = len
            hasPrev = true
            utf16Cursor += len
        }
    }
}
