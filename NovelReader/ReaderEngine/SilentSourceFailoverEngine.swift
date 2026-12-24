import Foundation
import Observation
import SwiftData
import SwiftUI

enum SilentFailoverReason: Equatable, Sendable {
    case networkOrEmptyError
    case criticalQualityIssue(String)
}

enum SilentFailoverDecision: Sendable {
    case none
    case circuitBreakerTripped
    case borrowedChapter(
        sourceName: String,
        sourceURL: String,
        content: String,
        matchedChapterTitle: String
    )
}

/// Pure, deterministic policy & chapter-matching rules for silent source failover.
enum SilentFailoverPolicy {
    nonisolated static let maxProbeCandidates = 4
    nonisolated static let perCandidateTimeoutSeconds: Double = 4.5
    nonisolated static let minimumHealthyLength = 40

    nonisolated static func shouldTrigger(
        autoEnabled: Bool,
        isOnlineNovel: Bool,
        text: String?,
        hadError: Bool
    ) -> SilentFailoverReason? {
        guard autoEnabled, isOnlineNovel else { return nil }
        if hadError { return .networkOrEmptyError }
        let trimmed = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .networkOrEmptyError }
        if let issue = ChapterQualityInspector.inspect(chapterText: trimmed),
           issue.severity == .critical {
            return .criticalQualityIssue(issue.summary)
        }
        return nil
    }

    nonisolated static func isReplacementAcceptable(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= minimumHealthyLength else { return false }
        if let issue = ChapterQualityInspector.inspect(chapterText: trimmed),
           issue.severity == .critical {
            return false
        }
        return true
    }

    nonisolated static func matchChapterIndex(
        in chapters: [ChapterMeta],
        targetTitle: String,
        targetIndex: Int
    ) -> Int? {
        guard !chapters.isEmpty else { return nil }
        let normTarget = normalizeChapterTitle(targetTitle)
        if !normTarget.isEmpty,
           let exact = chapters.firstIndex(where: { normalizeChapterTitle($0.title) == normTarget }) {
            return exact
        }
        if let targetNum = SourceSwitchRanker.extractChapterNumber(from: targetTitle),
           let numMatch = chapters.firstIndex(where: { SourceSwitchRanker.extractChapterNumber(from: $0.title) == targetNum }) {
            return numMatch
        }
        if chapters.indices.contains(targetIndex) {
            return targetIndex
        }
        return nil
    }

    nonisolated static func normalizeChapterTitle(_ raw: String) -> String {
        let lowered = raw.lowercased()
        let allowed = lowered.unicodeScalars.filter { scalar in
            CharacterSet.alphanumerics.contains(scalar)
                || (scalar.value >= 0x4E00 && scalar.value <= 0x9FFF)
        }
        return String(String.UnicodeScalarView(allowed))
    }
}

/// Session-scoped circuit breaker: guarantees at most 1 automatic failover probe per chapter.
@MainActor
final class SilentFailoverTracker {
    static let shared = SilentFailoverTracker()
    private var attemptedKeys: Set<String> = []

    init() {}

    func canAttempt(bookID: UUID, chapterIndex: Int) -> Bool {
        !attemptedKeys.contains(Self.key(bookID: bookID, chapterIndex: chapterIndex))
    }

    func recordAttempt(bookID: UUID, chapterIndex: Int) {
        attemptedKeys.insert(Self.key(bookID: bookID, chapterIndex: chapterIndex))
    }

    func reset(for bookID: UUID) {
        let prefix = "\(bookID.uuidString)|"
        attemptedKeys = attemptedKeys.filter { !$0.hasPrefix(prefix) }
    }

    func resetAll() {
        attemptedKeys.removeAll()
    }

    private static func key(bookID: UUID, chapterIndex: Int) -> String {
        "\(bookID.uuidString)|\(chapterIndex)"
    }
}

/// Lightweight observable coordinator for the 2.5s auto-dismissing failover toast banner.
@Observable
@MainActor
final class SilentFailoverCoordinator {
    struct BannerNotice: Equatable, Identifiable {
        let id = UUID()
        let bookID: UUID
        let sourceName: String
        let chapterTitle: String
    }

    static let shared = SilentFailoverCoordinator()
    private(set) var activeNotice: BannerNotice?
    private var dismissTask: Task<Void, Never>?

    func present(bookID: UUID, sourceName: String, chapterTitle: String) {
        dismissTask?.cancel()
        let notice = BannerNotice(bookID: bookID, sourceName: sourceName, chapterTitle: chapterTitle)
        activeNotice = notice
        dismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled else { return }
            if self?.activeNotice?.id == notice.id {
                self?.activeNotice = nil
            }
        }
    }

    func dismiss() {
        dismissTask?.cancel()
        dismissTask = nil
        activeNotice = nil
    }
}

/// Probes top alternative book sources concurrently with a strict timeout and borrows a clean chapter
/// without mutating the book's primary source binding.
enum SilentSourceFailoverEngine {
    static func attemptBorrow(
        bookID: UUID,
        bookTitle: String,
        bookAuthor: String,
        currentSourceURL: String,
        currentBookURL: String,
        chapterIndex: Int,
        chapterTitle: String,
        enabledSources: [LegadoBookSource],
        tracker: SilentFailoverTracker? = nil
    ) async -> SilentFailoverDecision {
        let activeTracker = await MainActor.run { tracker ?? SilentFailoverTracker.shared }
        let allowed = await MainActor.run {
            activeTracker.canAttempt(bookID: bookID, chapterIndex: chapterIndex)
        }
        guard allowed else { return .circuitBreakerTripped }
        await MainActor.run {
            activeTracker.recordAttempt(bookID: bookID, chapterIndex: chapterIndex)
        }

        let novelSources = enabledSources.filter { $0.bookSourceType == 0 && $0.bookSourceUrl != currentSourceURL }
        guard !novelSources.isEmpty else { return .none }

        // Step 1: Concurrent search across enabled sources prioritized by health score (bounded to 12 sources)
        let healthScores = await MainActor.run { BookSourceHealthStore.shared.records }
        let prioritizedSources = novelSources.sorted { lhs, rhs in
            let s1 = healthScores[lhs.bookSourceUrl]?.healthScore ?? 60
            let s2 = healthScores[rhs.bookSourceUrl]?.healthScore ?? 60
            return s1 > s2
        }
        let probePool = Array(prioritizedSources.prefix(12))
        var collected: [(item: SearchBookResult, latencyMs: Int)] = []
        await withTaskGroup(of: [(item: SearchBookResult, latencyMs: Int)].self) { group in
            for src in probePool {
                group.addTask {
                    let start = ContinuousClock.now
                    let items = (try? await withTimeout(seconds: SilentFailoverPolicy.perCandidateTimeoutSeconds) {
                        try await LegadoProvider(source: src).search(keyword: bookTitle)
                    }) ?? []
                    let dur = start.duration(to: .now)
                    let ms = max(1, Int((Double(dur.components.seconds) + Double(dur.components.attoseconds) / 1e18) * 1000))
                    return items.map { ($0, ms) }
                }
            }
            for await batch in group {
                collected.append(contentsOf: batch)
            }
        }

        let ranked = SourceSwitchRanker.rank(
            candidates: collected,
            targetTitle: bookTitle,
            targetAuthor: bookAuthor,
            currentSourceURL: currentSourceURL,
            currentBookURL: currentBookURL,
            prioritizeAlternatives: true,
            healthRecords: healthScores
        )
        let topCandidates = ranked
            .filter { !$0.isCurrent && $0.score >= 45 }
            .prefix(SilentFailoverPolicy.maxProbeCandidates)

        let sourceByURL = Dictionary(novelSources.map { ($0.bookSourceUrl, $0) }, uniquingKeysWith: { first, _ in first })

        // Step 2: Probe top 4 candidates sequentially by score, returning first healthy chapter
        for entry in topCandidates {
            if Task.isCancelled { return .none }
            guard let source = sourceByURL[entry.item.sourceIdentifier] else { continue }
            let descriptor = BookDescriptor(
                id: bookID,
                title: entry.item.title,
                sourceType: .legadoSource,
                sourceIdentifier: entry.item.sourceIdentifier,
                bookURL: entry.item.bookURL,
                tocURL: entry.item.tocURL
            )
            let fetched: (text: String, title: String)? = try? await withTimeout(
                seconds: SilentFailoverPolicy.perCandidateTimeoutSeconds
            ) {
                let provider = LegadoProvider(source: source)
                let chapters = try await provider.fetchChapters(for: descriptor)
                guard let idx = SilentFailoverPolicy.matchChapterIndex(
                    in: chapters,
                    targetTitle: chapterTitle,
                    targetIndex: chapterIndex
                ) else { return nil }
                let meta = chapters[idx]
                let parsed = try await provider.fetchStructuredContent(for: descriptor, chapter: meta)
                return (parsed.plainText, meta.title)
            }

            if let fetched, SilentFailoverPolicy.isReplacementAcceptable(fetched.text) {
                return .borrowedChapter(
                    sourceName: entry.item.sourceName,
                    sourceURL: entry.item.sourceIdentifier,
                    content: fetched.text,
                    matchedChapterTitle: fetched.title
                )
            }
        }

        return .none
    }

    private static func withTimeout<T: Sendable>(
        seconds: Double,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask {
                try await operation()
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(max(0.5, seconds) * 1_000_000_000))
                throw CancellationError()
            }
            guard let first = try await group.next() else {
                throw CancellationError()
            }
            group.cancelAll()
            return first
        }
    }
}

/// Self-contained floating toast host for silent failover notifications (zero extra @State in ReaderView).
struct SilentFailoverToastHostView: View {
    let bookID: UUID
    let palette: AppSkinPalette
    let hidden: Bool
    let onSwitchWholeBook: () -> Void

    private let coordinator = SilentFailoverCoordinator.shared

    var body: some View {
        let activeNotice = (!hidden && coordinator.activeNotice?.bookID == bookID) ? coordinator.activeNotice : nil
        Group {
            if let notice = activeNotice {
                VStack {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(palette.accent)
                        Text("当前源异常，已自动从「\(notice.sourceName)」补全本章")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                            .lineLimit(2)
                        Spacer(minLength: 4)
                        Button("切全书") {
                            coordinator.dismiss()
                            onSwitchWholeBook()
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .padding(.horizontal, 10)
                        .frame(minWidth: 44, minHeight: 44)
                        .background(palette.accent, in: Capsule())
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .shadow(color: palette.shelfShadow, radius: 10, y: 4)
                    .padding(.horizontal, 16)
                    .padding(.top, 56)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(AppMotion.snappy, value: activeNotice?.id)
    }
}
