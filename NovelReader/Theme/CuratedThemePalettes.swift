import Foundation

// MARK: - Curated Study Color Palettes

struct CuratedThemePalette: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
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
            id: "cinnabar_linen",
            name: "朱砂暖麻",
            lightAccentHex: "#B83D2B",
            lightCanvasHex: "#F7F2E7",
            darkAccentHex: "#D9704D",
            darkCanvasHex: "#1C1917",
            paperLightBgHex: "#F6EFE2",
            paperLightTextHex: "#2C241B",
            paperDarkBgHex: "#181512",
            paperDarkTextHex: "#CEC5B8"
        ),
        CuratedThemePalette(
            id: "celadon_bamboo",
            name: "青瓷竹韵",
            lightAccentHex: "#2D6A56",
            lightCanvasHex: "#EEF4F0",
            darkAccentHex: "#5AB090",
            darkCanvasHex: "#0E1614",
            paperLightBgHex: "#EBF2EC",
            paperLightTextHex: "#1F2D26",
            paperDarkBgHex: "#101815",
            paperDarkTextHex: "#C0D0C7"
        ),
        CuratedThemePalette(
            id: "dunhuang_ochre",
            name: "敦煌赭石",
            lightAccentHex: "#9E4F28",
            lightCanvasHex: "#F4E9D8",
            darkAccentHex: "#DC8A58",
            darkCanvasHex: "#1B140F",
            paperLightBgHex: "#F2E5CE",
            paperLightTextHex: "#342416",
            paperDarkBgHex: "#1C1510",
            paperDarkTextHex: "#D2C0AA"
        ),
        CuratedThemePalette(
            id: "pine_indigo",
            name: "松烟靛青",
            lightAccentHex: "#35536B",
            lightCanvasHex: "#EEF1F3",
            darkAccentHex: "#6FA3C7",
            darkCanvasHex: "#0D1116",
            paperLightBgHex: "#ECEFF2",
            paperLightTextHex: "#1E262E",
            paperDarkBgHex: "#0E1318",
            paperDarkTextHex: "#C0CBD4"
        ),
        CuratedThemePalette(
            id: "eye_care_sage",
            name: "豆沙护眼",
            lightAccentHex: "#3F704D",
            lightCanvasHex: "#E3EFE2",
            darkAccentHex: "#6FB882",
            darkCanvasHex: "#101912",
            paperLightBgHex: "#DDECD9",
            paperLightTextHex: "#203024",
            paperDarkBgHex: "#121C14",
            paperDarkTextHex: "#BDD0BF"
        ),
        CuratedThemePalette(
            id: "rosewood_incense",
            name: "紫檀沉香",
            lightAccentHex: "#7A3B4E",
            lightCanvasHex: "#F4ECEF",
            darkAccentHex: "#CC7892",
            darkCanvasHex: "#1A1216",
            paperLightBgHex: "#F3EAEB",
            paperLightTextHex: "#2D1E23",
            paperDarkBgHex: "#1A1316",
            paperDarkTextHex: "#D1C0C6"
        ),
        CuratedThemePalette(
            id: "amber_walnut",
            name: "胡桃琥珀",
            lightAccentHex: "#8A5A2B",
            lightCanvasHex: "#F5EEE2",
            darkAccentHex: "#D49B59",
            darkCanvasHex: "#18130E",
            paperLightBgHex: "#F4EAD9",
            paperLightTextHex: "#2E2318",
            paperDarkBgHex: "#19140E",
            paperDarkTextHex: "#D0C2AF"
        ),
        CuratedThemePalette(
            id: "moss_geek",
            name: "墨玉松绿",
            lightAccentHex: "#1E6F4E",
            lightCanvasHex: "#ECECE6",
            darkAccentHex: "#8CE04B",
            darkCanvasHex: "#111311",
            paperLightBgHex: "#EFEFE9",
            paperLightTextHex: "#161816",
            paperDarkBgHex: "#101210",
            paperDarkTextHex: "#CBD1C9"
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
