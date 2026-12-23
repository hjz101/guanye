import Foundation
import Observation

/// Scene-based day/night automation that switches app appearance, theme pack,
/// reader paper theme, and bookshelf showcase layout automatically by time of day.
@Observable
@MainActor
final class SceneAutomationStore {
    static let shared = SceneAutomationStore()

    private enum Keys {
        static let enabled = "sceneAutomation.enabled.v1"
        static let dayStartHour = "sceneAutomation.dayStartHour.v1"
        static let nightStartHour = "sceneAutomation.nightStartHour.v1"
        static let dayThemePackID = "sceneAutomation.dayThemePackID.v1"
        static let nightThemePackID = "sceneAutomation.nightThemePackID.v1"
        static let dayReaderTheme = "sceneAutomation.dayReaderTheme.v1"
        static let nightReaderTheme = "sceneAutomation.nightReaderTheme.v1"
        static let dayShelfLayout = "sceneAutomation.dayShelfLayout.v1"
        static let nightShelfLayout = "sceneAutomation.nightShelfLayout.v1"
        static let dayShelfFullscreen = "sceneAutomation.dayShelfFullscreen.v1"
        static let nightShelfFullscreen = "sceneAutomation.nightShelfFullscreen.v1"
        static let nightEnableEyeCare = "sceneAutomation.nightEnableEyeCare.v1"
        static let nightSleepTimerMinutes = "sceneAutomation.nightSleepTimerMinutes.v1"
        static let nightAmbientSoundID = "sceneAutomation.nightAmbientSoundID.v1"
    }

    enum Period: String {
        case day
        case night
    }

    private let defaults: UserDefaults
    private var lastAppliedPeriod: Period?

    var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Keys.enabled) }
    }
    var dayStartHour: Int {
        didSet { defaults.set(dayStartHour, forKey: Keys.dayStartHour) }
    }
    var nightStartHour: Int {
        didSet { defaults.set(nightStartHour, forKey: Keys.nightStartHour) }
    }
    var dayThemePackID: String {
        didSet { defaults.set(dayThemePackID, forKey: Keys.dayThemePackID) }
    }
    var nightThemePackID: String {
        didSet { defaults.set(nightThemePackID, forKey: Keys.nightThemePackID) }
    }
    var dayReaderTheme: ReaderTheme {
        didSet { defaults.set(dayReaderTheme.rawValue, forKey: Keys.dayReaderTheme) }
    }
    var nightReaderTheme: ReaderTheme {
        didSet { defaults.set(nightReaderTheme.rawValue, forKey: Keys.nightReaderTheme) }
    }
    var dayShelfLayout: BookshelfLayoutMode {
        didSet { defaults.set(dayShelfLayout.rawValue, forKey: Keys.dayShelfLayout) }
    }
    var nightShelfLayout: BookshelfLayoutMode {
        didSet { defaults.set(nightShelfLayout.rawValue, forKey: Keys.nightShelfLayout) }
    }
    var dayShelfFullscreen: Bool {
        didSet { defaults.set(dayShelfFullscreen, forKey: Keys.dayShelfFullscreen) }
    }
    var nightShelfFullscreen: Bool {
        didSet { defaults.set(nightShelfFullscreen, forKey: Keys.nightShelfFullscreen) }
    }
    var nightEnableEyeCare: Bool {
        didSet { defaults.set(nightEnableEyeCare, forKey: Keys.nightEnableEyeCare) }
    }
    var nightSleepTimerMinutes: Int {
        didSet { defaults.set(nightSleepTimerMinutes, forKey: Keys.nightSleepTimerMinutes) }
    }
    var nightAmbientSoundID: String {
        didSet { defaults.set(nightAmbientSoundID, forKey: Keys.nightAmbientSoundID) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.isEnabled = defaults.object(forKey: Keys.enabled) as? Bool ?? false
        self.dayStartHour = defaults.object(forKey: Keys.dayStartHour) as? Int ?? 7
        self.nightStartHour = defaults.object(forKey: Keys.nightStartHour) as? Int ?? 21
        self.dayThemePackID = defaults.string(forKey: Keys.dayThemePackID) ?? ""
        self.nightThemePackID = defaults.string(forKey: Keys.nightThemePackID) ?? ""
        self.dayReaderTheme = defaults.string(forKey: Keys.dayReaderTheme).flatMap(ReaderTheme.init(rawValue:)) ?? .paper
        self.nightReaderTheme = defaults.string(forKey: Keys.nightReaderTheme).flatMap(ReaderTheme.init(rawValue:)) ?? .dark
        self.dayShelfLayout = defaults.string(forKey: Keys.dayShelfLayout).flatMap(BookshelfLayoutMode.init(rawValue:)) ?? .spine3D
        self.nightShelfLayout = defaults.string(forKey: Keys.nightShelfLayout).flatMap(BookshelfLayoutMode.init(rawValue:)) ?? .deskFlatLay
        self.dayShelfFullscreen = defaults.object(forKey: Keys.dayShelfFullscreen) as? Bool ?? false
        self.nightShelfFullscreen = defaults.object(forKey: Keys.nightShelfFullscreen) as? Bool ?? true
        self.nightEnableEyeCare = defaults.object(forKey: Keys.nightEnableEyeCare) as? Bool ?? false
        self.nightSleepTimerMinutes = defaults.object(forKey: Keys.nightSleepTimerMinutes) as? Int ?? 0
        self.nightAmbientSoundID = defaults.string(forKey: Keys.nightAmbientSoundID) ?? ""
    }

    func currentPeriod(now: Date = .now) -> Period {
        let hour = Calendar.current.component(.hour, from: now)
        if dayStartHour < nightStartHour {
            return (hour >= dayStartHour && hour < nightStartHour) ? .day : .night
        } else {
            return (hour >= dayStartHour || hour < nightStartHour) ? .day : .night
        }
    }

    var statusBadgeText: String {
        guard isEnabled else { return "未开启" }
        return "\(dayStartHour):00 / \(nightStartHour):00"
    }

    func applyIfNeeded(
        themeManager: ThemeManager,
        settings: ReaderSettingsStore,
        now: Date = .now,
        force: Bool = false
    ) {
        guard isEnabled || force else { return }
        let period = currentPeriod(now: now)
        guard force || lastAppliedPeriod != period else { return }
        lastAppliedPeriod = period

        switch period {
        case .day:
            themeManager.appearanceMode = .light
            if !dayThemePackID.isEmpty, themeManager.allPacks.contains(where: { $0.id == dayThemePackID }) {
                themeManager.selectPack(dayThemePackID)
            }
            settings.theme = dayReaderTheme
            settings.shelfLayoutMode = dayShelfLayout
            settings.shelfShowcaseFullscreen = dayShelfFullscreen
            if nightEnableEyeCare && EyeCareSettingsStore.shared.isEnabled {
                EyeCareSettingsStore.shared.isEnabled = false
            }
        case .night:
            themeManager.appearanceMode = .dark
            if !nightThemePackID.isEmpty, themeManager.allPacks.contains(where: { $0.id == nightThemePackID }) {
                themeManager.selectPack(nightThemePackID)
            }
            settings.theme = nightReaderTheme
            settings.shelfLayoutMode = nightShelfLayout
            settings.shelfShowcaseFullscreen = nightShelfFullscreen
            if nightEnableEyeCare {
                EyeCareSettingsStore.shared.isEnabled = true
            }
            if !nightAmbientSoundID.isEmpty,
               let item = AmbientSoundItem.builtInItems.first(where: { $0.id == nightAmbientSoundID }) {
                AmbientSoundPlayer.shared.selectSound(item)
            }
        }
    }
}
