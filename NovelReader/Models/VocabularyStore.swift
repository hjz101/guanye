import Foundation
import Observation

/// Persistent vocabulary notebook entry collected during reading or translation.
struct VocabularyEntry: Identifiable, Codable, Equatable, Sendable {
    var id: UUID = UUID()
    var word: String
    var translation: String
    var contextSentence: String
    var bookTitle: String
    var chapterTitle: String
    var isMastered: Bool = false
    var createdAt: Date = .now
}

@Observable
@MainActor
final class VocabularyStore {
    static let shared = VocabularyStore()

    private let defaults: UserDefaults
    private static let storageKey = "reader.vocabularyEntries.v1"

    private(set) var entries: [VocabularyEntry] = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode([VocabularyEntry].self, from: data) {
            self.entries = decoded
        }
    }

    func add(
        word: String,
        translation: String,
        contextSentence: String = "",
        bookTitle: String = "",
        chapterTitle: String = "",
        syncToSpacedRepetition: Bool = true
    ) {
        let trimmedWord = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedWord.isEmpty else { return }
        let trimmedTranslation = translation.trimmingCharacters(in: .whitespacesAndNewlines)
        let savedEntry: VocabularyEntry
        if let idx = entries.firstIndex(where: { $0.word.caseInsensitiveCompare(trimmedWord) == .orderedSame }) {
            if !trimmedTranslation.isEmpty {
                entries[idx].translation = trimmedTranslation
            }
            if !contextSentence.isEmpty {
                entries[idx].contextSentence = contextSentence
            }
            entries[idx].isMastered = false
            savedEntry = entries[idx]
        } else {
            let entry = VocabularyEntry(
                word: trimmedWord,
                translation: trimmedTranslation,
                contextSentence: contextSentence,
                bookTitle: bookTitle,
                chapterTitle: chapterTitle
            )
            entries.insert(entry, at: 0)
            savedEntry = entry
        }
        persist()
        if syncToSpacedRepetition && defaults === UserDefaults.standard {
            SpacedRepetitionStore.shared.syncFromVocabularyAndHighlights(vocabularyEntries: [savedEntry])
        }
    }

    func toggleMastered(id: UUID) {
        guard let idx = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[idx].isMastered.toggle()
        persist()
    }

    func remove(id: UUID) {
        entries.removeAll { $0.id == id }
        persist()
    }

    func exportMarkdown() -> String {
        var lines: [String] = ["# 观页生词本", ""]
        for entry in entries {
            let status = entry.isMastered ? "[x]" : "[ ]"
            lines.append("- \(status) **\(entry.word)** — \(entry.translation.isEmpty ? "待补充释义" : entry.translation)")
            if !entry.contextSentence.isEmpty {
                lines.append("  > \(entry.contextSentence)")
            }
            if !entry.bookTitle.isEmpty {
                let ch = entry.chapterTitle.isEmpty ? "" : " · \(entry.chapterTitle)"
                lines.append("  *来源：《\(entry.bookTitle)》\(ch)*")
            }
        }
        return lines.joined(separator: "\n")
    }

    func mergeFromBackup(_ incoming: [VocabularyEntry]) {
        guard !incoming.isEmpty else { return }
        var changed = false
        for item in incoming {
            if let idx = entries.firstIndex(where: { $0.id == item.id || $0.word.caseInsensitiveCompare(item.word) == .orderedSame }) {
                if !entries[idx].isMastered && item.isMastered {
                    entries[idx].isMastered = true
                    changed = true
                }
            } else {
                entries.append(item)
                changed = true
            }
        }
        if changed { persist() }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(entries) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}
