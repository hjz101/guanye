import Foundation

/// URL routes understood by the app's existing ingress gate.
///
/// AppIntents only construct URLs; the actual navigation still goes through
/// `AppIngressCoordinator` → `MainTabView.handleDeepLinkURL`, so the privacy-lock
/// gate and pending-navigation behaviour are not bypassed.
enum AppIntentRoute {
    static let scheme = "guanye"

    static func openBook(id: UUID, chapterIndex: Int? = nil, paragraphIndex: Int? = nil) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "open"
        var items = [URLQueryItem(name: "bookId", value: id.uuidString)]
        if let chapterIndex, chapterIndex >= 0 {
            items.append(URLQueryItem(name: "chapter", value: String(chapterIndex)))
        }
        if let paragraphIndex, paragraphIndex >= 0 {
            items.append(URLQueryItem(name: "paragraph", value: String(paragraphIndex)))
        }
        components.queryItems = items
        return components.url!
    }

    static func resumeLastBook() -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "resume"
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

    static func importWebArticle(url: String) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "web"
        components.queryItems = [URLQueryItem(name: "url", value: url)]
        return components.url!
    }

    struct ThemeInstallRequest: Identifiable, Equatable {
        let id = UUID()
        let catalogURL: String
        let themeID: String?
    }

    static func themeInstallRequest(from url: URL) -> ThemeInstallRequest? {
        guard url.scheme?.lowercased() == scheme,
              url.host?.lowercased() == "theme" else {
            return nil
        }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard let catalog = items.first(where: { $0.name == "catalog" })?.value,
              !catalog.isEmpty else {
            return nil
        }
        let themeID = items.first(where: { $0.name == "id" })?.value
        return ThemeInstallRequest(catalogURL: catalog, themeID: themeID)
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

    static func appearanceToggleRequested(from url: URL) -> Bool {
        guard url.host?.lowercased() == "appearance" else { return false }
        let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "toggle" })?.value
        return value == "1"
    }
}
