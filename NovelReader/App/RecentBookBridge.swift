import Foundation

/// Bridges the currently reading book to AppIntents through the shared app group.
/// Only an opaque UUID is shared — no title, progress or credential data crosses the boundary.
enum RecentBookBridge {
    static let suiteName = "group.com.novelreader.app"
    static let recentBookIDKey = "appintents.recentBookID"

    static func remember(_ bookID: UUID) {
        UserDefaults(suiteName: suiteName)?.set(bookID.uuidString, forKey: recentBookIDKey)
    }

    static func clearIfMatching(_ bookID: UUID) {
        guard recentBookID == bookID else { return }
        UserDefaults(suiteName: suiteName)?.removeObject(forKey: recentBookIDKey)
    }

    static var recentBookID: UUID? {
        guard let raw = UserDefaults(suiteName: suiteName)?.string(forKey: recentBookIDKey) else { return nil }
        return UUID(uuidString: raw)
    }

    #if DEBUG
    static func clearForTesting() {
        UserDefaults(suiteName: suiteName)?.removeObject(forKey: recentBookIDKey)
    }
    #endif
}
