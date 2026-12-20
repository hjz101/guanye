import Foundation
import Observation

enum ForeshadowingCategory: String, Codable, CaseIterable, Identifiable, Sendable {
    case foreshadowing
    case worldRule
    case mystery
    case characterSecret

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .foreshadowing: return "伏笔线索"
        case .worldRule: return "关键设定"
        case .mystery: return "未解疑点"
        case .characterSecret: return "人物隐情"
        }
    }

    var systemImage: String {
        switch self {
        case .foreshadowing: return "sparkle.magnifyingglass"
        case .worldRule: return "globe.asia.australia"
        case .mystery: return "questionmark.circle"
        case .characterSecret: return "person.crop.circle.badge.questionmark"
        }
    }
}

enum ForeshadowingStatus: String, Codable, CaseIterable, Identifiable, Sendable {
    case pending
    case resolved
    case abandoned

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .pending: return "待回收"
        case .resolved: return "已回收"
        case .abandoned: return "已搁置"
        }
    }

    var systemImage: String {
        switch self {
        case .pending: return "clock.badge.exclamationmark"
        case .resolved: return "checkmark.seal.fill"
        case .abandoned: return "archivebox"
        }
    }
}

struct ForeshadowingClue: Identifiable, Codable, Equatable, Sendable {
    var id: UUID = UUID()
    var bookID: UUID
    var bookTitle: String
    var chapterIndex: Int
    var chapterTitle: String
    var excerpt: String
    var note: String
    var category: ForeshadowingCategory = .foreshadowing
    var status: ForeshadowingStatus = .pending
    var resolvedChapterIndex: Int? = nil
    var resolvedChapterTitle: String? = nil
    var resolvedNote: String = ""
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
}

/// Persistent per-book foreshadowing, world-building, and plot clue tracker.
@Observable
@MainActor
final class ForeshadowingStore {
    static let shared = ForeshadowingStore()

    private let storageFileURL: URL
    private(set) var clues: [ForeshadowingClue] = []

    private init() {
        let baseDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = baseDir.appendingPathComponent("GuanyeStudyData", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        storageFileURL = dir.appendingPathComponent("foreshadowing_clues.json")
        load()
    }

    func clues(for bookID: UUID) -> [ForeshadowingClue] {
        clues
            .filter { $0.bookID == bookID }
            .sorted { lhs, rhs in
                if lhs.chapterIndex != rhs.chapterIndex {
                    return lhs.chapterIndex < rhs.chapterIndex
                }
                return lhs.createdAt > rhs.createdAt
            }
    }

    func pendingCount(for bookID: UUID) -> Int {
        clues.filter { $0.bookID == bookID && $0.status == .pending }.count
    }

    @discardableResult
    func addClue(
        bookID: UUID,
        bookTitle: String,
        chapterIndex: Int,
        chapterTitle: String,
        excerpt: String,
        note: String,
        category: ForeshadowingCategory = .foreshadowing
    ) -> ForeshadowingClue {
        let clue = ForeshadowingClue(
            bookID: bookID,
            bookTitle: bookTitle,
            chapterIndex: chapterIndex,
            chapterTitle: chapterTitle,
            excerpt: excerpt.trimmingCharacters(in: .whitespacesAndNewlines),
            note: note.trimmingCharacters(in: .whitespacesAndNewlines),
            category: category
        )
        clues.insert(clue, at: 0)
        persist()
        return clue
    }

    func updateClue(
        id: UUID,
        note: String? = nil,
        category: ForeshadowingCategory? = nil,
        status: ForeshadowingStatus? = nil,
        resolvedChapterIndex: Int? = nil,
        resolvedChapterTitle: String? = nil,
        resolvedNote: String? = nil
    ) {
        guard let idx = clues.firstIndex(where: { $0.id == id }) else { return }
        if let note { clues[idx].note = note.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let category { clues[idx].category = category }
        if let status {
            clues[idx].status = status
            if status != .resolved {
                clues[idx].resolvedChapterIndex = nil
                clues[idx].resolvedChapterTitle = nil
            }
        }
        if let resolvedChapterIndex { clues[idx].resolvedChapterIndex = resolvedChapterIndex }
        if let resolvedChapterTitle { clues[idx].resolvedChapterTitle = resolvedChapterTitle }
        if let resolvedNote { clues[idx].resolvedNote = resolvedNote.trimmingCharacters(in: .whitespacesAndNewlines) }
        clues[idx].updatedAt = Date()
        persist()
    }

    func markResolved(
        id: UUID,
        atChapterIndex chapterIndex: Int,
        chapterTitle: String,
        resolutionNote: String = ""
    ) {
        updateClue(
            id: id,
            status: .resolved,
            resolvedChapterIndex: chapterIndex,
            resolvedChapterTitle: chapterTitle,
            resolvedNote: resolutionNote
        )
    }

    func deleteClue(id: UUID) {
        clues.removeAll { $0.id == id }
        persist()
    }

    func deleteAll(for bookID: UUID) {
        clues.removeAll { $0.bookID == bookID }
        persist()
    }

    func mergeFromBackup(_ incoming: [ForeshadowingClue]) {
        guard !incoming.isEmpty else { return }
        var changed = false
        for item in incoming {
            if let idx = clues.firstIndex(where: { $0.id == item.id }) {
                if item.updatedAt > clues[idx].updatedAt {
                    clues[idx] = item
                    changed = true
                }
            } else {
                clues.append(item)
                changed = true
            }
        }
        if changed { persist() }
    }

    private func load() {
        guard let data = try? Data(contentsOf: storageFileURL),
              let decoded = try? JSONDecoder().decode([ForeshadowingClue].self, from: data) else {
            clues = []
            return
        }
        clues = decoded
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(clues) else { return }
        try? data.write(to: storageFileURL, options: .atomic)
    }
}
