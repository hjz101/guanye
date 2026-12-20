import Foundation
import Observation
import SwiftData

/// Persists 1-to-1 links between a text novel and its companion audiobook so readers can
/// seamlessly hand off progress between reading and listening with optional chapter-to-episode offset.
struct CrossMediaLink: Codable, Hashable, Identifiable, Sendable {
    var id: UUID { textBookID }
    let textBookID: UUID
    let audioBookID: UUID
    /// Offset applied when converting text chapter index -> audio episode index:
    /// `audioIndex = textIndex + chapterOffset`.
    var chapterOffset: Int
    var updatedAt: Date
}

@Observable
@MainActor
final class CrossMediaLinkStore {
    static let shared = CrossMediaLinkStore()

    private enum Keys {
        static let links = "bookshelf.crossMediaLinks.v1"
    }

    private let defaults: UserDefaults
    private(set) var links: [CrossMediaLink] = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Keys.links),
           let decoded = try? JSONDecoder().decode([CrossMediaLink].self, from: data) {
            self.links = decoded
        }
    }

    func link(for bookID: UUID) -> CrossMediaLink? {
        links.first { $0.textBookID == bookID || $0.audioBookID == bookID }
    }

    func partnerInfo(for bookID: UUID) -> (partnerID: UUID, chapterOffset: Int, isPartnerAudio: Bool)? {
        guard let item = link(for: bookID) else { return nil }
        if item.textBookID == bookID {
            return (item.audioBookID, item.chapterOffset, true)
        } else {
            return (item.textBookID, -item.chapterOffset, false)
        }
    }

    func bind(textBookID: UUID, audioBookID: UUID, chapterOffset: Int = 0) {
        guard textBookID != audioBookID else { return }
        links.removeAll {
            $0.textBookID == textBookID || $0.audioBookID == textBookID
                || $0.textBookID == audioBookID || $0.audioBookID == audioBookID
        }
        links.append(CrossMediaLink(
            textBookID: textBookID,
            audioBookID: audioBookID,
            chapterOffset: chapterOffset,
            updatedAt: .now
        ))
        persist()
    }

    func unlink(bookID: UUID) {
        links.removeAll { $0.textBookID == bookID || $0.audioBookID == bookID }
        persist()
    }

    /// Maps and writes `source`'s current chapter/episode progress onto `target`,
    /// returning the resolved 0-based target chapter index.
    @discardableResult
    func syncProgress(from source: Book, to target: Book, in modelContext: ModelContext) -> Int {
        guard let info = partnerInfo(for: source.id), info.partnerID == target.id else {
            return target.currentChapterIndex
        }
        let rawTargetIndex = source.currentChapterIndex + info.chapterOffset
        let maxIndex = max(0, target.totalChapters - 1)
        let clamped = target.totalChapters > 0 ? min(max(0, rawTargetIndex), maxIndex) : max(0, rawTargetIndex)
        target.currentChapterIndex = clamped
        target.currentCharOffset = 0
        target.lastReadAt = .now
        try? modelContext.save()
        return clamped
    }

    func mergeFromBackup(_ incoming: [CrossMediaLink]) {
        guard !incoming.isEmpty else { return }
        var changed = false
        for item in incoming {
            if let idx = links.firstIndex(where: { $0.id == item.id || ($0.textBookID == item.textBookID && $0.audioBookID == item.audioBookID) }) {
                if item.updatedAt > links[idx].updatedAt {
                    links[idx] = item
                    changed = true
                }
            } else {
                links.append(item)
                changed = true
            }
        }
        if changed { persist() }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(links) {
            defaults.set(data, forKey: Keys.links)
        }
    }
}
