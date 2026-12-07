import Foundation

/// Callbacks a tap-zone action can invoke. Both page-turn controllers translate a grid cell into
/// one of these, so changing the grid never needs a new gesture recognizer.
struct TapZoneActions {
    let nextPage: () -> Void
    let previousPage: () -> Void
    let toggleHUD: () -> Void
    let toggleBookmark: () -> Void
    let toggleTheme: () -> Void
    let showAICompanion: () -> Void
    let changeBrightness: (Double) -> Void

    /// Returns false for `.none`, so callers can tell whether the tap was consumed.
    @discardableResult
    func perform(_ action: TapZoneAction) -> Bool {
        switch action {
        case .nextPage: nextPage()
        case .previousPage: previousPage()
        case .toggleHUD: toggleHUD()
        case .addBookmark: toggleBookmark()
        case .toggleTheme: toggleTheme()
        case .showAICompanion: showAICompanion()
        case .brightnessUp: changeBrightness(+0.05)
        case .brightnessDown: changeBrightness(-0.05)
        case .none: return false
        }
        return true
    }
}
