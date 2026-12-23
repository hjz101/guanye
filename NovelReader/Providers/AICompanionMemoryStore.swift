import Foundation
import Observation

/// One persisted AI companion conversation thread scoped to a single book.
struct AICompanionSessionRecord: Identifiable, Equatable, Codable, Sendable {
    let id: UUID
    var title: String
    var mode: AICompanionMode
    var lastChapterIndex: Int
    var turns: [AICompanionTurn]
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        title: String,
        mode: AICompanionMode = .recap,
        lastChapterIndex: Int,
        turns: [AICompanionTurn] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.mode = mode
        self.lastChapterIndex = lastChapterIndex
        self.turns = turns
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    var previewText: String {
        if let lastAssistant = turns.last(where: { $0.role == .assistant && !$0.displayText.isEmpty }) {
            return String(lastAssistant.displayText.replacingOccurrences(of: "\n", with: " ").prefix(80))
        }
        return turns.first?.displayText ?? ""
    }
}

/// Rolling plot memory digest covering a contiguous chapter range, strictly spoiler-bounded by `endChapterIndex`.
struct AICompanionPlotDigest: Identifiable, Equatable, Codable, Sendable {
    let id: UUID
    var startChapterIndex: Int
    var endChapterIndex: Int
    var summary: String
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        startChapterIndex: Int,
        endChapterIndex: Int,
        summary: String,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.startChapterIndex = min(startChapterIndex, endChapterIndex)
        self.endChapterIndex = max(startChapterIndex, endChapterIndex)
        self.summary = summary
        self.updatedAt = updatedAt
    }

    var rangeLabel: String {
        startChapterIndex == endChapterIndex
            ? "第 \(startChapterIndex + 1) 章"
            : "第 \(startChapterIndex + 1)–\(endChapterIndex + 1) 章"
    }
}

struct AICompanionCollectionWatermark: Equatable, Codable, Sendable {
    var lastCollectedChapterIndex: Int
    var lastCollectedAt: Date
    var addedCharacters: Int = 0
    var addedClues: Int = 0
    var addedCodex: Int = 0
    var addedDigests: Int = 0

    var totalLastAdded: Int {
        addedCharacters + addedClues + addedCodex + addedDigests
    }
}

struct AICompanionBookMemory: Equatable, Codable, Sendable {
    var bookID: UUID
    var sessions: [AICompanionSessionRecord] = []
    var digests: [AICompanionPlotDigest] = []
    /// Optional user-selected prequel book IDs for cross-book series continuity (strictly read-only).
    var linkedPrequelBookIDs: [UUID] = []
    /// Watermark of the highest 0-based chapter index already collected by the AI companion mascot/collector.
    var collectionWatermark: AICompanionCollectionWatermark? = nil

    init(
        bookID: UUID,
        sessions: [AICompanionSessionRecord] = [],
        digests: [AICompanionPlotDigest] = [],
        linkedPrequelBookIDs: [UUID] = [],
        collectionWatermark: AICompanionCollectionWatermark? = nil
    ) {
        self.bookID = bookID
        self.sessions = sessions
        self.digests = digests
        self.linkedPrequelBookIDs = linkedPrequelBookIDs
        self.collectionWatermark = collectionWatermark
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bookID = try c.decode(UUID.self, forKey: .bookID)
        sessions = try c.decodeIfPresent([AICompanionSessionRecord].self, forKey: .sessions) ?? []
        digests = try c.decodeIfPresent([AICompanionPlotDigest].self, forKey: .digests) ?? []
        linkedPrequelBookIDs = try c.decodeIfPresent([UUID].self, forKey: .linkedPrequelBookIDs) ?? []
        collectionWatermark = try c.decodeIfPresent(AICompanionCollectionWatermark.self, forKey: .collectionWatermark)
    }
}

/// Persists per-book AI companion conversations and rolling spoiler-safe plot digests as lightweight JSON files
/// under Application Support (no SwiftData schema migration risk).
@Observable
@MainActor
final class AICompanionMemoryStore {
    static let shared = AICompanionMemoryStore()

    static let maxSessionsPerBook = 12
    static let maxDigestsPerBook = 24

    private let directoryURL: URL
    private var cache: [UUID: AICompanionBookMemory] = [:]
    private(set) var revision: UInt64 = 0

    init(directoryURL: URL? = nil) {
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.directoryURL = base.appendingPathComponent("NovelReader/AICompanionMemory", isDirectory: true)
        }
    }

    func memory(for bookID: UUID) -> AICompanionBookMemory {
        if let hit = cache[bookID] {
            return hit
        }
        let url = fileURL(for: bookID)
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(AICompanionBookMemory.self, from: data) {
            cache[bookID] = decoded
            return decoded
        }
        let fresh = AICompanionBookMemory(bookID: bookID)
        cache[bookID] = fresh
        return fresh
    }

    func sessions(for bookID: UUID) -> [AICompanionSessionRecord] {
        memory(for: bookID).sessions.sorted { $0.updatedAt > $1.updatedAt }
    }

    func digests(for bookID: UUID, throughChapterIndex maxChapterIndex: Int) -> [AICompanionPlotDigest] {
        memory(for: bookID).digests
            .filter { $0.endChapterIndex <= maxChapterIndex && !$0.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted {
                if $0.endChapterIndex != $1.endChapterIndex { return $0.endChapterIndex < $1.endChapterIndex }
                return $0.startChapterIndex < $1.startChapterIndex
            }
    }

    @discardableResult
    func saveSession(
        bookID: UUID,
        sessionID: UUID,
        title: String? = nil,
        mode: AICompanionMode,
        lastChapterIndex: Int,
        conversation: AICompanionConversation
    ) -> AICompanionSessionRecord? {
        let settledTurns = conversation.turns.filter { !$0.isStreaming && (!$0.displayText.isEmpty || !$0.thinkingText.isEmpty) }
        guard !settledTurns.isEmpty else { return nil }

        var bookMem = memory(for: bookID)
        let now = Date()
        let derivedTitle: String = {
            let explicit = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !explicit.isEmpty { return String(explicit.prefix(28)) }
            let firstUser = settledTurns.first(where: { $0.role == .user })?.displayText
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !firstUser.isEmpty { return String(firstUser.prefix(28)) }
            return "\(mode.rawValue) · 第\(lastChapterIndex + 1)章"
        }()

        let saved: AICompanionSessionRecord
        if let idx = bookMem.sessions.firstIndex(where: { $0.id == sessionID }) {
            var existing = bookMem.sessions[idx]
            if existing.title.isEmpty || existing.title == "新对话" {
                existing.title = derivedTitle
            }
            existing.mode = mode
            existing.lastChapterIndex = max(existing.lastChapterIndex, lastChapterIndex)
            existing.turns = settledTurns
            existing.updatedAt = now
            bookMem.sessions[idx] = existing
            saved = existing
        } else {
            let record = AICompanionSessionRecord(
                id: sessionID,
                title: derivedTitle,
                mode: mode,
                lastChapterIndex: lastChapterIndex,
                turns: settledTurns,
                createdAt: now,
                updatedAt: now
            )
            bookMem.sessions.insert(record, at: 0)
            saved = record
        }

        bookMem.sessions.sort { $0.updatedAt > $1.updatedAt }
        if bookMem.sessions.count > Self.maxSessionsPerBook {
            bookMem.sessions = Array(bookMem.sessions.prefix(Self.maxSessionsPerBook))
        }
        persist(bookMem)
        return saved
    }

    func deleteSession(bookID: UUID, sessionID: UUID) {
        var bookMem = memory(for: bookID)
        let before = bookMem.sessions.count
        bookMem.sessions.removeAll { $0.id == sessionID }
        guard bookMem.sessions.count != before else { return }
        persist(bookMem)
    }

    /// Upserts a rolling plot digest for `startChapterIndex...endChapterIndex` (merging exact-range updates).
    @discardableResult
    func upsertPlotDigest(
        bookID: UUID,
        startChapterIndex: Int,
        endChapterIndex: Int,
        summary: String
    ) -> AICompanionPlotDigest? {
        let clean = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, endChapterIndex >= 0 else { return nil }
        let start = max(0, min(startChapterIndex, endChapterIndex))
        let end = max(start, endChapterIndex)
        let cappedSummary = String(clean.prefix(900))

        var bookMem = memory(for: bookID)
        let entry: AICompanionPlotDigest
        if let idx = bookMem.digests.firstIndex(where: { $0.startChapterIndex == start && $0.endChapterIndex == end }) {
            bookMem.digests[idx].summary = cappedSummary
            bookMem.digests[idx].updatedAt = Date()
            entry = bookMem.digests[idx]
        } else {
            let created = AICompanionPlotDigest(
                startChapterIndex: start,
                endChapterIndex: end,
                summary: cappedSummary
            )
            bookMem.digests.append(created)
            entry = created
        }

        bookMem.digests.sort {
            if $0.endChapterIndex != $1.endChapterIndex { return $0.endChapterIndex < $1.endChapterIndex }
            return $0.startChapterIndex < $1.startChapterIndex
        }
        if bookMem.digests.count > Self.maxDigestsPerBook {
            bookMem.digests = Array(bookMem.digests.suffix(Self.maxDigestsPerBook))
        }
        persist(bookMem)
        return entry
    }

    func deletePlotDigest(bookID: UUID, digestID: UUID) {
        var bookMem = memory(for: bookID)
        let before = bookMem.digests.count
        bookMem.digests.removeAll { $0.id == digestID }
        guard bookMem.digests.count != before else { return }
        persist(bookMem)
    }

    // MARK: - Rolling Digest Coverage & Series Linking

    /// Returns the uncovered chapter range `[start...end]` strictly BEFORE or AT `currentChapterIndex`
    /// when the reader has progressed at least `threshold` chapters past the highest saved digest.
    func uncoveredChapterRange(
        for bookID: UUID,
        currentChapterIndex: Int,
        threshold: Int
    ) -> ClosedRange<Int>? {
        let clampedThreshold = max(2, threshold)
        // Compress strictly completed chapters before currentChapterIndex (or up to currentChapterIndex if > 0)
        let targetEnd = currentChapterIndex - 1
        guard targetEnd >= clampedThreshold - 1 else { return nil }
        let existing = digests(for: bookID, throughChapterIndex: targetEnd)
        let highestCovered = existing.map(\.endChapterIndex).max() ?? -1
        let uncoveredCount = targetEnd - highestCovered
        guard uncoveredCount >= clampedThreshold else { return nil }
        let start = max(0, highestCovered + 1)
        guard start <= targetEnd else { return nil }
        return start...targetEnd
    }

    func linkedPrequelBookIDs(for bookID: UUID) -> [UUID] {
        memory(for: bookID).linkedPrequelBookIDs.filter { $0 != bookID }
    }

    func setLinkedPrequel(bookID: UUID, prequelBookID: UUID, linked: Bool) {
        guard bookID != prequelBookID else { return }
        var bookMem = memory(for: bookID)
        if linked {
            if !bookMem.linkedPrequelBookIDs.contains(prequelBookID) {
                bookMem.linkedPrequelBookIDs.append(prequelBookID)
                persist(bookMem)
            }
        } else {
            let before = bookMem.linkedPrequelBookIDs.count
            bookMem.linkedPrequelBookIDs.removeAll { $0 == prequelBookID }
            if bookMem.linkedPrequelBookIDs.count != before {
                persist(bookMem)
            }
        }
    }

    func collectionWatermark(for bookID: UUID) -> AICompanionCollectionWatermark? {
        memory(for: bookID).collectionWatermark
    }

    /// Returns the exact uncollected chapter range between the previous collection watermark and `throughChapterIndex`.
    /// Never exceeds `throughChapterIndex` so future chapters are strictly excluded (spoiler-safe).
    func pendingCollectionRange(for bookID: UUID, throughChapterIndex: Int) -> ClosedRange<Int>? {
        guard throughChapterIndex >= 0 else { return nil }
        let lastIndex = memory(for: bookID).collectionWatermark?.lastCollectedChapterIndex
        let start = max(0, (lastIndex ?? -1) + 1)
        guard start <= throughChapterIndex else { return nil }
        return start...throughChapterIndex
    }

    func recordCollectionWatermark(
        bookID: UUID,
        throughChapterIndex: Int,
        addedCharacters: Int,
        addedClues: Int,
        addedCodex: Int,
        addedDigests: Int
    ) {
        guard throughChapterIndex >= 0 else { return }
        var bookMem = memory(for: bookID)
        let prevMax = bookMem.collectionWatermark?.lastCollectedChapterIndex ?? -1
        bookMem.collectionWatermark = AICompanionCollectionWatermark(
            lastCollectedChapterIndex: max(prevMax, throughChapterIndex),
            lastCollectedAt: Date(),
            addedCharacters: max(0, addedCharacters),
            addedClues: max(0, addedClues),
            addedCodex: max(0, addedCodex),
            addedDigests: max(0, addedDigests)
        )
        persist(bookMem)
    }

    func exportAllMemories() -> [AICompanionBookMemory] {
        var combined: [UUID: AICompanionBookMemory] = cache
        if let files = try? FileManager.default.contentsOfDirectory(at: directoryURL, includingPropertiesForKeys: nil) {
            for url in files where url.pathExtension.lowercased() == "json" {
                let stem = url.deletingPathExtension().lastPathComponent
                guard let id = UUID(uuidString: stem), combined[id] == nil else { continue }
                if let data = try? Data(contentsOf: url),
                   let decoded = try? JSONDecoder().decode(AICompanionBookMemory.self, from: data) {
                    combined[decoded.bookID] = decoded
                }
            }
        }
        return combined.values.filter {
            !$0.sessions.isEmpty || !$0.digests.isEmpty || !$0.linkedPrequelBookIDs.isEmpty || $0.collectionWatermark != nil
        }
    }

    func mergeFromBackup(_ incoming: [AICompanionBookMemory], bookIDMapping: [UUID: UUID] = [:]) {
        guard !incoming.isEmpty else { return }
        for item in incoming {
            let mappedID = bookIDMapping[item.bookID] ?? item.bookID
            var local = memory(for: mappedID)
            var changed = false

            // Merge sessions by ID (keep newer updatedAt)
            for s in item.sessions {
                if let idx = local.sessions.firstIndex(where: { $0.id == s.id }) {
                    if s.updatedAt > local.sessions[idx].updatedAt {
                        local.sessions[idx] = s
                        changed = true
                    }
                } else {
                    local.sessions.append(s)
                    changed = true
                }
            }
            local.sessions.sort { $0.updatedAt > $1.updatedAt }
            if local.sessions.count > Self.maxSessionsPerBook {
                local.sessions = Array(local.sessions.prefix(Self.maxSessionsPerBook))
            }

            // Merge plot digests by ID or exact chapter range
            for d in item.digests {
                if let idx = local.digests.firstIndex(where: {
                    $0.id == d.id || ($0.startChapterIndex == d.startChapterIndex && $0.endChapterIndex == d.endChapterIndex)
                }) {
                    if d.updatedAt > local.digests[idx].updatedAt {
                        local.digests[idx] = d
                        changed = true
                    }
                } else {
                    local.digests.append(d)
                    changed = true
                }
            }
            local.digests.sort {
                if $0.endChapterIndex != $1.endChapterIndex { return $0.endChapterIndex < $1.endChapterIndex }
                return $0.startChapterIndex < $1.startChapterIndex
            }
            if local.digests.count > Self.maxDigestsPerBook {
                local.digests = Array(local.digests.suffix(Self.maxDigestsPerBook))
            }

            // Merge linked prequels
            for preID in item.linkedPrequelBookIDs {
                let mappedPre = bookIDMapping[preID] ?? preID
                if mappedPre != mappedID && !local.linkedPrequelBookIDs.contains(mappedPre) {
                    local.linkedPrequelBookIDs.append(mappedPre)
                    changed = true
                }
            }

            // Merge collection watermark (keep higher chapter index)
            if let wm = item.collectionWatermark {
                if let existingWM = local.collectionWatermark {
                    if wm.lastCollectedChapterIndex > existingWM.lastCollectedChapterIndex {
                        local.collectionWatermark = wm
                        changed = true
                    }
                } else {
                    local.collectionWatermark = wm
                    changed = true
                }
            }

            if changed {
                persist(local)
            }
        }
    }

    func clearBookMemory(bookID: UUID) {
        cache.removeValue(forKey: bookID)
        try? FileManager.default.removeItem(at: fileURL(for: bookID))
        revision &+= 1
    }

    private func fileURL(for bookID: UUID) -> URL {
        directoryURL.appendingPathComponent("\(bookID.uuidString).json")
    }

    private func persist(_ memory: AICompanionBookMemory) {
        cache[memory.bookID] = memory
        revision &+= 1
        do {
            try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(memory)
            try data.write(to: fileURL(for: memory.bookID), options: [.atomic])
        } catch {
            AppDiagnosticLog.shared.warn(.reader, "保存 AI 伴读记忆失败：\(error.localizedDescription)")
        }
    }
}
