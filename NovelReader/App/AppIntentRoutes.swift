import Foundation

/// URL routes understood by the app's existing ingress gate.
///
/// AppIntents only construct URLs; the actual navigation still goes through
/// `AppIngressCoordinator` → `MainTabView.handleDeepLinkURL`, so the privacy-lock
/// gate and pending-navigation behaviour are not bypassed.
enum AppIntentRoute {
    static let scheme = "guanye"

    static func openBook(id: UUID) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "open"
        components.queryItems = [URLQueryItem(name: "bookId", value: id.uuidString)]
        return components.url!
    }

    static func resumeAudio() -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "audio"
        return components.url!
    }

    static func toggleAppearance(isDark: Bool) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "appearance"
        components.queryItems = [URLQueryItem(name: "dark", value: isDark ? "1" : "0")]
        return components.url!
    }

    /// Parses the `dark` query for the appearance route. Nil means malformed/missing.
    static func appearanceIsDark(from url: URL) -> Bool? {
        guard url.host?.lowercased() == "appearance" else { return nil }
        let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "dark" })?.value
        switch value {
        case "1": return true
        case "0": return false
        default: return nil
        }
    }
}
