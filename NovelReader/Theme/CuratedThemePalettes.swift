import Foundation

/// Curated dual-mode (Light + Dark) iOS 27 Liquid Glass accent & canvas color palettes.
struct CuratedThemePalette: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let subtitle: String
    let lightAccentHex: String
    let lightCanvasHex: String
    let darkAccentHex: String
    let darkCanvasHex: String
    let paperLightBgHex: String
    let paperLightTextHex: String
    let paperDarkBgHex: String
    let paperDarkTextHex: String

    static let presets: [CuratedThemePalette] = [
        CuratedThemePalette(
            id: "iosBlue",
            name: "晴空蓝",
            subtitle: "极净纯白与系统蓝",
            lightAccentHex: "#007AFF",
            lightCanvasHex: "#FFFFFF",
            darkAccentHex: "#0A84FF",
            darkCanvasHex: "#000000",
            paperLightBgHex: "#FFFFFF",
            paperLightTextHex: "#1A1A1D",
            paperDarkBgHex: "#0D0F12",
            paperDarkTextHex: "#DCE2EC"
        ),
        CuratedThemePalette(
            id: "mistCeladon",
            name: "青岚瓷",
            subtitle: "淡青护眼与翡翠强调",
            lightAccentHex: "#0D9488",
            lightCanvasHex: "#F5FAF7",
            darkAccentHex: "#2DD4BF",
            darkCanvasHex: "#08120F",
            paperLightBgHex: "#EFF6F2",
            paperLightTextHex: "#182822",
            paperDarkBgHex: "#0A1411",
            paperDarkTextHex: "#CBE0D8"
        ),
        CuratedThemePalette(
            id: "midnightIndigo",
            name: "深海靛",
            subtitle: "冷净微灰与星夜青蓝",
            lightAccentHex: "#4F46E5",
            lightCanvasHex: "#F6F8FC",
            darkAccentHex: "#38BDF8",
            darkCanvasHex: "#070B13",
            paperLightBgHex: "#F5F7FB",
            paperLightTextHex: "#181E2B",
            paperDarkBgHex: "#090E16",
            paperDarkTextHex: "#D4E0EE"
        ),
        CuratedThemePalette(
            id: "warmIvory",
            name: "暖玉砂",
            subtitle: "柔和象牙纸与陶红点缀",
            lightAccentHex: "#B4532A",
            lightCanvasHex: "#FBF8F3",
            darkAccentHex: "#E8875A",
            darkCanvasHex: "#110F0D",
            paperLightBgHex: "#F7F2E7",
            paperLightTextHex: "#241D15",
            paperDarkBgHex: "#14110E",
            paperDarkTextHex: "#D8CEC0"
        ),
        CuratedThemePalette(
            id: "roseQuartz",
            name: "暮玫粉",
            subtitle: "极淡绯白与柔玫强调",
            lightAccentHex: "#BE185D",
            lightCanvasHex: "#FDF7F9",
            darkAccentHex: "#F472B6",
            darkCanvasHex: "#130B10",
            paperLightBgHex: "#FAF3F5",
            paperLightTextHex: "#271820",
            paperDarkBgHex: "#150E12",
            paperDarkTextHex: "#DFCFD7"
        ),
        CuratedThemePalette(
            id: "graphiteInk",
            name: "石墨极简",
            subtitle: "中性黑白高对比",
            lightAccentHex: "#1F2937",
            lightCanvasHex: "#FFFFFF",
            darkAccentHex: "#E5E7EB",
            darkCanvasHex: "#000000",
            paperLightBgHex: "#FAFAFA",
            paperLightTextHex: "#141416",
            paperDarkBgHex: "#0A0A0C",
            paperDarkTextHex: "#D8DADE"
        )
    ]

    func apply(to pack: inout ThemePack, includeReaderPaper: Bool = true) {
        pack.chrome.accentHex = lightAccentHex
        pack.chrome.canvasTintHex = lightCanvasHex
        pack.chrome.darkAccentHex = darkAccentHex
        pack.chrome.darkCanvasTintHex = darkCanvasHex
        if includeReaderPaper {
            pack.readerPaper.lightBackgroundHex = paperLightBgHex
            pack.readerPaper.lightTextHex = paperLightTextHex
            pack.readerPaper.darkBackgroundHex = paperDarkBgHex
            pack.readerPaper.darkTextHex = paperDarkTextHex
        }
    }
}
