import Foundation
import SwiftData

/// Pure diff & non-destructive incremental merge engine for the Multi-Device Sync Conflict Center.
enum SyncConflictDiffEngine {
    enum ResolutionChoice: String, CaseIterable, Identifiable, Sendable {
        case keepLocal = "保留本地"
        case useRemote = "采用云端"

        var id: String { rawValue }
    }

    enum GlobalMergePreset: String, CaseIterable, Identifiable, Sendable {
        case latestTimestamp = "按最新进度智能合并"
        case preferLocal = "全部以本地为准"
        case preferRemote = "全部以云端为准"

        var id: String { rawValue }
    }

    struct LocalBookProgressSnapshot: Sendable {
        let id: UUID
        let title: String
        let author: String
        let currentChapterIndex: Int
        let currentCharOffset: Int
        let audioResumeSeconds: Int
        let totalChapters: Int
        let lastReadAt: Date
    }

    struct BookProgressConflict: Identifiable, Equatable, Sendable {
        let id: UUID // local book UUID
        let title: String
        let author: String
        let localChapterIndex: Int
        let localCharOffset: Int
        let localLastReadAt: Date
        let remoteChapterIndex: Int
        let remoteCharOffset: Int
        let remoteAudioResumeSeconds: Int
        let remoteLastReadAt: Date
        let totalChapters: Int
        let recommended: ResolutionChoice

        var isSameProgress: Bool {
            localChapterIndex == remoteChapterIndex
                && localCharOffset == remoteCharOffset
        }

        var localSummary: String {
            "第 \(localChapterIndex + 1) 章"
        }

        var remoteSummary: String {
            "第 \(remoteChapterIndex + 1) 章"
        }
    }

    struct SyncDiffReport: Equatable, Sendable {
        let remoteExportedAt: Date
        let conflicts: [BookProgressConflict]
        let syncedCount: Int
        let localOnlyBooksCount: Int
        let remoteOnlyBooksCount: Int
        let localNotesCount: Int
        let remoteNotesCount: Int
        let localSourcesCount: Int
        let remoteSourcesCount: Int
    }

    static func computeDiff(
        localBooks: [LocalBookProgressSnapshot],
        localNotesCount: Int,
        localSourcesCount: Int,
        remotePayload: NovelReaderBackupPayload
    ) -> SyncDiffReport {
        let remoteByID = Dictionary(uniqueKeysWithValues: remotePayload.books.map { ($0.id, $0) })
        let remoteByTitleAuthor = Dictionary(
            remotePayload.books.map { ("\($0.title)|\($0.author)", $0) },
            uniquingKeysWith: { lhs, rhs in lhs.lastReadAt >= rhs.lastReadAt ? lhs : rhs }
        )

        var matchedRemoteIDs = Set<UUID>()
        var conflicts: [BookProgressConflict] = []
        var syncedCount = 0
        var localOnlyCount = 0

        for local in localBooks {
            let remote = remoteByID[local.id] ?? remoteByTitleAuthor["\(local.title)|\(local.author)"]
            guard let remote else {
                localOnlyCount += 1
                continue
            }
            matchedRemoteIDs.insert(remote.id)

            let sameChapter = local.currentChapterIndex == remote.currentChapterIndex
            let sameOffset = abs(local.currentCharOffset - remote.currentCharOffset) < 20
            let sameAudio = abs(local.audioResumeSeconds - remote.restoredAudioResumeSeconds) < 5
            if sameChapter && sameOffset && sameAudio {
                syncedCount += 1
                continue
            }

            let recommended: ResolutionChoice
            if remote.lastReadAt > local.lastReadAt {
                recommended = .useRemote
            } else if local.lastReadAt > remote.lastReadAt {
                recommended = .keepLocal
            } else {
                recommended = remote.currentChapterIndex > local.currentChapterIndex ? .useRemote : .keepLocal
            }

            conflicts.append(BookProgressConflict(
                id: local.id,
                title: local.title,
                author: local.author,
                localChapterIndex: local.currentChapterIndex,
                localCharOffset: local.currentCharOffset,
                localLastReadAt: local.lastReadAt,
                remoteChapterIndex: remote.currentChapterIndex,
                remoteCharOffset: remote.currentCharOffset,
                remoteAudioResumeSeconds: remote.restoredAudioResumeSeconds,
                remoteLastReadAt: remote.lastReadAt,
                totalChapters: max(local.totalChapters, remote.totalChapters),
                recommended: recommended
            ))
        }

        conflicts.sort { max($0.localLastReadAt, $0.remoteLastReadAt) > max($1.localLastReadAt, $1.remoteLastReadAt) }
        let remoteOnlyCount = remotePayload.books.filter { !matchedRemoteIDs.contains($0.id) }.count

        return SyncDiffReport(
            remoteExportedAt: remotePayload.exportedAt,
            conflicts: conflicts,
            syncedCount: syncedCount,
            localOnlyBooksCount: localOnlyCount,
            remoteOnlyBooksCount: remoteOnlyCount,
            localNotesCount: localNotesCount,
            remoteNotesCount: remotePayload.notes.count,
            localSourcesCount: localSourcesCount,
            remoteSourcesCount: remotePayload.bookSources.count
        )
    }

    @MainActor
    static func applyIncrementalMerge(
        conflicts: [BookProgressConflict],
        choices: [UUID: ResolutionChoice],
        localBooks: [Book],
        remotePayload: NovelReaderBackupPayload,
        importMissingNotes: Bool,
        modelContext: ModelContext
    ) -> (updatedBooks: Int, importedNotes: Int) {
        let localByID = Dictionary(uniqueKeysWithValues: localBooks.map { ($0.id, $0) })
        var updatedBooks = 0

        for conflict in conflicts {
            let decision = choices[conflict.id] ?? conflict.recommended
            guard decision == .useRemote, let book = localByID[conflict.id] else { continue }
            book.currentChapterIndex = conflict.remoteChapterIndex
            book.currentCharOffset = conflict.remoteCharOffset
            book.audioResumeSeconds = conflict.remoteAudioResumeSeconds
            book.lastReadAt = max(book.lastReadAt, conflict.remoteLastReadAt)
            updatedBooks += 1
        }

        var importedNotes = 0
        if importMissingNotes && !remotePayload.notes.isEmpty {
            let existingNotes = (try? modelContext.fetch(FetchDescriptor<LocalReaderNote>())) ?? []
            let existingIDs = Set(existingNotes.map(\.id))
            for dto in remotePayload.notes where !existingIDs.contains(dto.id) {
                let note = LocalReaderNote(
                    id: dto.id,
                    bookID: dto.bookID,
                    chapterIndex: dto.chapterIndex,
                    paragraphIndex: dto.paragraphIndex,
                    paragraphExcerpt: dto.paragraphExcerpt,
                    content: dto.content,
                    highlightColorHex: dto.highlightColorHex,
                    bookTitle: dto.bookTitle,
                    chapterTitle: dto.chapterTitle,
                    createdAt: dto.createdAt
                )
                modelContext.insert(note)
                importedNotes += 1
            }
        }

        if updatedBooks > 0 || importedNotes > 0 {
            try? modelContext.save()
        }
        return (updatedBooks, importedNotes)
    }
}
