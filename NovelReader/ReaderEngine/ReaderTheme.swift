import SwiftUI
import UIKit

enum ReaderTheme: String, CaseIterable, Identifiable, Codable, Sendable {
    case day
    case paper
    case green
    case dark
    case oledBlack

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .day: return "日间"
        case .paper: return "纸感"
        case .green: return "护眼"
        case .dark: return "夜间"
        case .oledBlack: return "纯黑"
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
        }
    }

    var textUIColor: UIColor {
        switch self {
        case .day: return UIColor(red: 0.13, green: 0.13, blue: 0.15, alpha: 1)
        case .paper: return UIColor(red: 0.24, green: 0.18, blue: 0.13, alpha: 1)
        case .green: return UIColor(red: 0.12, green: 0.21, blue: 0.14, alpha: 1)
        case .dark: return UIColor(red: 0.78, green: 0.78, blue: 0.82, alpha: 1)
        case .oledBlack: return UIColor(red: 0.72, green: 0.72, blue: 0.75, alpha: 1)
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
