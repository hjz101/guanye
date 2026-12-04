import SwiftUI
import UIKit

enum ReaderTheme: String, CaseIterable, Identifiable, Codable, Sendable {
    case day
    case paper
    case green
    case dark
    case oledBlack
    case custom

    var id: String { rawValue }

    static var presetCases: [ReaderTheme] {
        [.day, .paper, .green, .dark, .oledBlack]
    }

    var displayName: String {
        switch self {
        case .day: return "日间"
        case .paper: return "纸感"
        case .green: return "护眼"
        case .dark: return "夜间"
        case .oledBlack: return "纯黑"
        case .custom: return "自定义"
        }
    }

    var isDark: Bool {
        self == .dark || self == .oledBlack
    }

    var backgroundUIColor: UIColor {
        switch self {
        case .day: return UIColor(red: 0.99, green: 0.99, blue: 0.99, alpha: 1)
        case .paper: return UIColor(red: 0.96, green: 0.92, blue: 0.84, alpha: 1)
        case .green: return UIColor(red: 0.80, green: 0.91, blue: 0.81, alpha: 1)
        case .dark: return UIColor(red: 0.10, green: 0.10, blue: 0.12, alpha: 1)
        case .oledBlack: return UIColor.black
        case .custom: return UIColor(red: 0.96, green: 0.92, blue: 0.84, alpha: 1)
        }
    }

    var textUIColor: UIColor {
        switch self {
        case .day: return UIColor(red: 0.13, green: 0.13, blue: 0.15, alpha: 1)
        case .paper: return UIColor(red: 0.24, green: 0.18, blue: 0.13, alpha: 1)
        case .green: return UIColor(red: 0.12, green: 0.21, blue: 0.14, alpha: 1)
        case .dark: return UIColor(red: 0.78, green: 0.78, blue: 0.82, alpha: 1)
        case .oledBlack: return UIColor(red: 0.72, green: 0.72, blue: 0.75, alpha: 1)
        case .custom: return UIColor(red: 0.24, green: 0.18, blue: 0.13, alpha: 1)
        }
    }

    var secondaryUIColor: UIColor {
        textUIColor.withAlphaComponent(0.55)
    }

    var backgroundColor: Color { Color(uiColor: backgroundUIColor) }
    var textColor: Color { Color(uiColor: textUIColor) }
    var secondaryColor: Color { Color(uiColor: secondaryUIColor) }
}

enum PageTurnMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case curl
    case slide
    case vertical

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .curl: return "仿真"
        case .slide: return "平移"
        case .vertical: return "滚动"
        }
    }
}

enum ReaderTextAlignment: String, CaseIterable, Identifiable, Codable, Sendable {
    case justified
    case left

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .justified: return "两端对齐"
        case .left: return "左对齐"
        }
    }

    var nsTextAlignment: NSTextAlignment {
        self == .justified ? .justified : .left
    }
}

enum ChineseScriptMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case original
    case simplified
    case traditional

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .original: return "原文"
        case .simplified: return "转简体"
        case .traditional: return "转繁体"
        }
    }

    func convert(_ text: String) -> String {
        switch self {
        case .original:
            return text
        case .simplified:
            return text.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? text
        case .traditional:
            return text.applyingTransform(StringTransform("Simplified-Traditional"), reverse: false) ?? text
        }
    }
}

enum ReaderFontFamily: String, CaseIterable, Identifiable, Codable, Sendable {
    case system
    case songti
    case kaiti
    case pingfang

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: return "系统默认"
        case .pingfang: return "苹方"
        case .songti: return "宋体"
        case .kaiti: return "楷体"
        }
    }

    func uiFont(size: CGFloat, weight: UIFont.Weight = .regular) -> UIFont {
        switch self {
        case .system:
            return UIFont.systemFont(ofSize: size, weight: weight)
        case .pingfang:
            let name = weight == .bold || weight == .semibold ? "PingFangSC-Semibold" : "PingFangSC-Regular"
            return UIFont(name: name, size: size) ?? UIFont.systemFont(ofSize: size, weight: weight)
        case .songti:
            let name = weight == .bold || weight == .semibold ? "STSongti-SC-Bold" : "STSongti-SC-Regular"
            return UIFont(name: name, size: size) ?? UIFont(name: "Songti SC", size: size) ?? UIFont.systemFont(ofSize: size, weight: weight)
        case .kaiti:
            let name = weight == .bold || weight == .semibold ? "STKaitiSC-Bold" : "STKaitiSC-Regular"
            return UIFont(name: name, size: size) ?? UIFont(name: "Kaiti SC", size: size) ?? UIFont.systemFont(ofSize: size, weight: weight)
        }
    }
}

extension UIColor {
    convenience init?(hexString: String) {
        let cleaned = hexString.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else {
            return nil
        }
        let r = CGFloat((value >> 16) & 0xFF) / 255.0
        let g = CGFloat((value >> 8) & 0xFF) / 255.0
        let b = CGFloat(value & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b, alpha: 1.0)
    }

    var hexString: String {
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int(round(r * 255)), Int(round(g * 255)), Int(round(b * 255)))
    }

    var isPerceivedDark: Bool {
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        let luminance = 0.299 * r + 0.587 * g + 0.114 * b
        return luminance < 0.45
    }
}
