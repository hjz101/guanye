import Foundation
import Observation
import SwiftUI

/// Per-chapter accumulated foreground dwell metrics.
struct ChapterDwellRecord: Codable, Hashable, Sendable {
    var seconds: Double
    var highlightCount: Int
    var visitCount: Int
    var lastUpdatedAt: Date

    init(
        seconds: Double = 0,
        highlightCount: Int = 0,
        visitCount: Int = 0,
        lastUpdatedAt: Date = .now
    ) {
        self.seconds = max(0, seconds)
        self.highlightCount = max(0, highlightCount)
        self.visitCount = max(0, visitCount)
        self.lastUpdatedAt = lastUpdatedAt
    }
}

/// Pure dwell-heat normalization & anomaly clamping engine.
enum ChapterDwellHeatEngine {
    /// Caps any single foreground reading session at 1 hour (3600s) to avoid lock-screen idle pollution.
    nonisolated static let maxSessionSeconds: Double = 3600

    nonisolated static func clampSessionSeconds(_ raw: Double) -> Double {
        guard raw.isFinite, raw > 0 else { return 0 }
        return min(raw, maxSessionSeconds)
    }

    /// Combines accumulated dwell time (75%) and highlight/bookmark density (25%)
    /// and normalizes all chapters of a book into `[0, 1]`.
    nonisolated static func normalizedHeatMap(records: [Int: ChapterDwellRecord]) -> [Int: Double] {
        guard !records.isEmpty else { return [:] }
        let maxSec = max(1.0, records.values.map(\.seconds).max() ?? 1.0)
        let maxHighlights = max(1.0, Double(records.values.map(\.highlightCount).max() ?? 1))

        var rawScores: [Int: Double] = [:]
        var peak: Double = 0
        for (chapterIndex, rec) in records {
            let timeNorm = min(1.0, max(0.0, rec.seconds / maxSec))
            let highlightNorm = rec.highlightCount > 0 ? min(1.0, Double(rec.highlightCount) / maxHighlights) : 0
            let combined = timeNorm * 0.75 + highlightNorm * 0.25
            rawScores[chapterIndex] = combined
            if combined > peak { peak = combined }
        }

        guard peak > 0 else {
            return records.mapValues { _ in 0 }
        }
        return rawScores.mapValues { min(1.0, max(0.0, $0 / peak)) }
    }

    nonisolated static func topHotChapters(
        records: [Int: ChapterDwellRecord],
        limit: Int = 3
    ) -> [(chapterIndex: Int, heat: Double, seconds: Double)] {
        let normalized = normalizedHeatMap(records: records)
        return normalized
            .map { (chapterIndex: $0.key, heat: $0.value, seconds: records[$0.key]?.seconds ?? 0) }
            .sorted { lhs, rhs in
                if lhs.heat != rhs.heat { return lhs.heat > rhs.heat }
                return lhs.chapterIndex < rhs.chapterIndex
            }
            .prefix(max(1, limit))
            .map { $0 }
    }
}

/// Side-table persistence store (`Documents/Stats/chapter_dwell.json`) for real reading dwell heatmaps.
@Observable
@MainActor
final class ChapterDwellHeatStore {
    static let shared = ChapterDwellHeatStore()

    private let storageURL: URL
    private let persistAsynchronously: Bool
    private nonisolated static let ioQueue = DispatchQueue(label: "com.novelreader.dwellHeat.io", qos: .utility)
    /// `bookID.uuidString -> [chapterIndex: ChapterDwellRecord]`
    private(set) var recordsByBook: [String: [Int: ChapterDwellRecord]] = [:]

    init(storageURL: URL? = nil) {
        if let storageURL {
            self.storageURL = storageURL
            self.persistAsynchronously = false
        } else {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.storageURL = docs
                .appendingPathComponent("Stats", isDirectory: true)
                .appendingPathComponent("chapter_dwell.json")
            self.persistAsynchronously = true
        }
        loadFromDisk()
    }

    func recordDwell(
        bookID: UUID,
        chapterIndex: Int,
        elapsedSeconds: Double,
        highlightCount: Int = 0
    ) {
        let clamped = ChapterDwellHeatEngine.clampSessionSeconds(elapsedSeconds)
        guard clamped > 0 || highlightCount > 0 else { return }

        let key = bookID.uuidString
        var bookMap = recordsByBook[key] ?? [:]
        var rec = bookMap[chapterIndex] ?? ChapterDwellRecord()
        rec.seconds += clamped
        rec.highlightCount = max(rec.highlightCount, highlightCount)
        if clamped >= 2 {
            rec.visitCount += 1
        }
        rec.lastUpdatedAt = .now
        bookMap[chapterIndex] = rec
        recordsByBook[key] = bookMap
        saveToDisk()
    }

    func records(for bookID: UUID) -> [Int: ChapterDwellRecord] {
        recordsByBook[bookID.uuidString] ?? [:]
    }

    func normalizedHeatMap(for bookID: UUID) -> [Int: Double] {
        ChapterDwellHeatEngine.normalizedHeatMap(records: records(for: bookID))
    }

    func topHotChapters(for bookID: UUID, limit: Int = 3) -> [(chapterIndex: Int, heat: Double, seconds: Double)] {
        ChapterDwellHeatEngine.topHotChapters(records: records(for: bookID), limit: limit)
    }

    func removeBook(_ bookID: UUID) {
        guard recordsByBook.removeValue(forKey: bookID.uuidString) != nil else { return }
        saveToDisk()
    }

    func exportJSONData() -> Data {
        (try? JSONEncoder().encode(recordsByBook)) ?? Data("{}".utf8)
    }

    func restoreFromBackupData(_ data: Data) {
        guard let decoded = try? JSONDecoder().decode([String: [Int: ChapterDwellRecord]].self, from: data) else {
            return
        }
        for (bookKey, chapters) in decoded {
            var existing = recordsByBook[bookKey] ?? [:]
            for (chIdx, rec) in chapters {
                if let cur = existing[chIdx] {
                    existing[chIdx] = ChapterDwellRecord(
                        seconds: max(cur.seconds, rec.seconds),
                        highlightCount: max(cur.highlightCount, rec.highlightCount),
                        visitCount: max(cur.visitCount, rec.visitCount),
                        lastUpdatedAt: max(cur.lastUpdatedAt, rec.lastUpdatedAt)
                    )
                } else {
                    existing[chIdx] = rec
                }
            }
            recordsByBook[bookKey] = existing
        }
        saveToDisk()
    }

    private func loadFromDisk() {
        guard let data = try? Data(contentsOf: storageURL),
              let decoded = try? JSONDecoder().decode([String: [Int: ChapterDwellRecord]].self, from: data) else {
            return
        }
        recordsByBook = decoded
    }

    private func saveToDisk() {
        guard let data = try? JSONEncoder().encode(recordsByBook) else { return }
        let targetURL = storageURL
        if persistAsynchronously {
            Self.ioQueue.async {
                let dir = targetURL.deletingLastPathComponent()
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try? data.write(to: targetURL, options: .atomic)
            }
        } else {
            let dir = targetURL.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? data.write(to: targetURL, options: .atomic)
        }
    }
}

/// Zero-size lifecycle host embedded in ReaderView to log real chapter dwell seconds
/// on chapter switch, reader exit, or app backgrounding without adding `@State` to `ReaderView`.
struct ChapterDwellTrackerHostView: View {
    @Environment(\.scenePhase) private var scenePhase

    let bookID: UUID
    let chapterIndex: Int
    let highlightCount: Int

    @State private var sessionStartDate: Date = .now
    @State private var trackedChapterIndex: Int?
    @State private var trackedHighlightCount: Int = 0
    @State private var panicStore = PanicScreenStore.shared

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .onAppear {
                trackedChapterIndex = chapterIndex
                trackedHighlightCount = highlightCount
                sessionStartDate = .now
            }
            .onChange(of: chapterIndex) { oldIndex, newIndex in
                flushDwell(for: oldIndex, recordedHighlights: trackedHighlightCount)
                trackedChapterIndex = newIndex
                trackedHighlightCount = highlightCount
                sessionStartDate = .now
            }
            .onChange(of: highlightCount) { _, newCount in
                if trackedChapterIndex == chapterIndex {
                    trackedHighlightCount = newCount
                }
            }
            .onChange(of: panicStore.isActive) { _, isActive in
                if isActive {
                    flushDwell(for: trackedChapterIndex ?? chapterIndex, recordedHighlights: trackedHighlightCount)
                } else {
                    sessionStartDate = .now
                }
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase != .active {
                    flushDwell(for: trackedChapterIndex ?? chapterIndex, recordedHighlights: trackedHighlightCount)
                } else {
                    sessionStartDate = .now
                }
            }
            .onDisappear {
                flushDwell(for: trackedChapterIndex ?? chapterIndex, recordedHighlights: trackedHighlightCount)
            }
    }

    private func flushDwell(for index: Int, recordedHighlights: Int) {
        guard !panicStore.isActive else {
            sessionStartDate = .now
            return
        }
        let elapsed = Date().timeIntervalSince(sessionStartDate)
        guard elapsed >= 1 else { return }
        ChapterDwellHeatStore.shared.recordDwell(
            bookID: bookID,
            chapterIndex: index,
            elapsedSeconds: elapsed,
            highlightCount: recordedHighlights
        )
        sessionStartDate = .now
    }
}
