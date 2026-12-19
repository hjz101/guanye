import Foundation
import Observation
import SwiftUI

/// Lightweight per-book review metadata stored in a UserDefaults side-table so
/// SwiftData `Book` schema never requires a destructive migration.
struct BookReviewMeta: Codable, Sendable, Equatable {
    /// 0 means unrated; 1...5 represents star rating.
    var starRating: Int
    var shortReview: String
    var updatedAt: Date

    init(starRating: Int = 0, shortReview: String = "", updatedAt: Date = .now) {
        self.starRating = min(max(starRating, 0), 5)
        self.shortReview = shortReview
        self.updatedAt = updatedAt
    }
}

/// Manages 1–5 star ratings, one-line reviews, and serial hiatus ("断更预警") detection.
@Observable
@MainActor
final class BookReviewMetaStore {
    static let shared = BookReviewMetaStore()

    private let defaults: UserDefaults
    private let metaKey: String
    private let thresholdKey: String

    private(set) var entries: [String: BookReviewMeta] = [:]

    /// Days without a newly discovered chapter before an ongoing online novel triggers "断更预警" (default 30).
    var hiatusThresholdDays: Int {
        didSet {
            let clamped = min(max(hiatusThresholdDays, 7), 365)
            if hiatusThresholdDays != clamped {
                hiatusThresholdDays = clamped
                return
            }
            defaults.set(clamped, forKey: thresholdKey)
        }
    }

    init(
        defaults: UserDefaults = .standard,
        metaKey: String = "bookshelf.reviewMeta.v1",
        thresholdKey: String = "bookshelf.hiatusThresholdDays.v1"
    ) {
        self.defaults = defaults
        self.metaKey = metaKey
        self.thresholdKey = thresholdKey
        let savedThreshold = defaults.integer(forKey: thresholdKey)
        self.hiatusThresholdDays = savedThreshold >= 7 ? min(savedThreshold, 365) : 30
        if let data = defaults.data(forKey: metaKey),
           let decoded = try? JSONDecoder().decode([String: BookReviewMeta].self, from: data) {
            self.entries = decoded
        }
    }

    func meta(for bookID: UUID) -> BookReviewMeta {
        entries[bookID.uuidString] ?? BookReviewMeta()
    }

    func setRating(_ rating: Int, for bookID: UUID) {
        var current = meta(for: bookID)
        current.starRating = min(max(rating, 0), 5)
        current.updatedAt = .now
        save(current, for: bookID)
    }

    func setShortReview(_ review: String, for bookID: UUID) {
        var current = meta(for: bookID)
        current.shortReview = review.trimmingCharacters(in: .whitespacesAndNewlines)
        current.updatedAt = .now
        save(current, for: bookID)
    }

    func update(bookID: UUID, starRating: Int, shortReview: String) {
        let updated = BookReviewMeta(
            starRating: min(max(starRating, 0), 5),
            shortReview: shortReview.trimmingCharacters(in: .whitespacesAndNewlines),
            updatedAt: .now
        )
        save(updated, for: bookID)
    }

    func replaceAll(_ map: [String: BookReviewMeta]) {
        entries = map
        persist()
    }

    private func save(_ meta: BookReviewMeta, for bookID: UUID) {
        if meta.starRating == 0 && meta.shortReview.isEmpty {
            entries.removeValue(forKey: bookID.uuidString)
        } else {
            entries[bookID.uuidString] = meta
        }
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(entries) {
            defaults.set(data, forKey: metaKey)
        }
    }

    // MARK: - Hiatus ("太监 / 断更预警") Detection

    /// Returns days elapsed since the latest discovered chapter update (or last radar check when never updated).
    func daysSinceLastUpdate(for book: Book, now: Date = .now) -> Int? {
        guard book.isOnlineNovel else { return nil }
        guard book.readingStatus != .finished && book.readingStatus != .dropped else { return nil }
        guard let anchorDate = book.lastChapterDiscoveredAt ?? book.lastUpdateCheckAt else {
            return nil
        }
        let elapsedSeconds = now.timeIntervalSince(anchorDate)
        guard elapsedSeconds >= 0 else { return 0 }
        return Int(elapsedSeconds / 86_400)
    }

    /// True when an active online serial has had no new chapter for strictly more than `hiatusThresholdDays`.
    func isHiatus(book: Book, now: Date = .now) -> Bool {
        guard let days = daysSinceLastUpdate(for: book, now: now) else { return false }
        return days > hiatusThresholdDays
    }

    func hiatusBadgeText(for book: Book, now: Date = .now) -> String? {
        isHiatus(book: book, now: now) ? "断更预警" : nil
    }
}
