import Foundation
import Observation

@Observable
@MainActor
final class ReaderSettingsStore {
    private enum Keys {
        static let theme = "reader.theme"
        static let pageTurnMode = "reader.pageTurnMode"
        static let fontFamily = "reader.fontFamily"
        static let fontSize = "reader.fontSize"
        static let lineSpacing = "reader.lineSpacing"
        static let paragraphSpacing = "reader.paragraphSpacing"
        static let horizontalMargin = "reader.horizontalMargin"
        static let shelfIsGrid = "shelf.isGrid"
    }

    private let defaults: UserDefaults

    var theme: ReaderTheme {
        didSet { defaults.set(theme.rawValue, forKey: Keys.theme) }
    }
    var pageTurnMode: PageTurnMode {
        didSet { defaults.set(pageTurnMode.rawValue, forKey: Keys.pageTurnMode) }
    }
    var fontFamily: ReaderFontFamily {
        didSet { defaults.set(fontFamily.rawValue, forKey: Keys.fontFamily) }
    }
    var fontSize: Double {
        didSet { defaults.set(fontSize, forKey: Keys.fontSize) }
    }
    var lineSpacing: Double {
        didSet { defaults.set(lineSpacing, forKey: Keys.lineSpacing) }
    }
    var paragraphSpacing: Double {
        didSet { defaults.set(paragraphSpacing, forKey: Keys.paragraphSpacing) }
    }
    var horizontalMargin: Double {
        didSet { defaults.set(horizontalMargin, forKey: Keys.horizontalMargin) }
    }
    var shelfIsGrid: Bool {
        didSet { defaults.set(shelfIsGrid, forKey: Keys.shelfIsGrid) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.theme = ReaderTheme(rawValue: defaults.string(forKey: Keys.theme) ?? "") ?? .paper
        self.pageTurnMode = PageTurnMode(rawValue: defaults.string(forKey: Keys.pageTurnMode) ?? "") ?? .curl
        self.fontFamily = ReaderFontFamily(rawValue: defaults.string(forKey: Keys.fontFamily) ?? "") ?? .pingfang
        let storedFontSize = defaults.double(forKey: Keys.fontSize)
        self.fontSize = storedFontSize > 0 ? storedFontSize : 19
        let storedLine = defaults.object(forKey: Keys.lineSpacing) as? Double
        self.lineSpacing = storedLine ?? 10
        let storedPara = defaults.object(forKey: Keys.paragraphSpacing) as? Double
        self.paragraphSpacing = storedPara ?? 14
        let storedMargin = defaults.object(forKey: Keys.horizontalMargin) as? Double
        self.horizontalMargin = storedMargin ?? 20
        self.shelfIsGrid = defaults.object(forKey: Keys.shelfIsGrid) as? Bool ?? true
    }

    var typographyConfig: ReaderTypographyConfig {
        ReaderTypographyConfig(
            fontFamily: fontFamily,
            fontSize: CGFloat(fontSize),
            lineSpacing: CGFloat(lineSpacing),
            paragraphSpacing: CGFloat(paragraphSpacing),
            horizontalMargin: CGFloat(horizontalMargin),
            verticalInsetTop: 52,
            verticalInsetBottom: 44,
            theme: theme
        )
    }
}
