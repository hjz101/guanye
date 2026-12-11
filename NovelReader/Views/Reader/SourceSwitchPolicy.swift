import Foundation

enum SourceSwitchPolicy {
    /// Enforces media-domain isolation (`novel` / `audio` / `manga` / `video`) so switching sources
    /// inside Novel, Audiobook, Manga, or Short-Drama readers never cross-corrupts `Book.sourceType`.
    static func targetType(
        expectedCategory: BookMediaCategory,
        candidate: SearchBookResult,
        sourceInAudioMode: Bool = false,
        sourceInMangaMode: Bool = false,
        sourceInVideoMode: Bool = false
    ) -> BookSourceType? {
        switch expectedCategory {
        case .audio:
            if candidate.sourceType == .legadoAudio { return .legadoAudio }
            if candidate.sourceType == .legadoSource,
               sourceInAudioMode || LegadoProvider.isAudioBookURL(candidate.bookURL) || LegadoProvider.isAudioBookURL(candidate.tocURL) {
                return .legadoAudio
            }
            return nil
        case .manga:
            if candidate.sourceType == .legadoManga { return .legadoManga }
            if candidate.sourceType == .legadoSource,
               sourceInMangaMode || LegadoProvider.isMangaBookURL(candidate.bookURL) || LegadoProvider.isMangaBookURL(candidate.tocURL) {
                return .legadoManga
            }
            return nil
        case .video:
            if candidate.sourceType == .legadoVideo { return .legadoVideo }
            if candidate.sourceType == .legadoSource,
               sourceInVideoMode || LegadoProvider.isVideoBookURL(candidate.bookURL) || LegadoProvider.isVideoBookURL(candidate.tocURL) {
                return .legadoVideo
            }
            return nil
        case .novel:
            if candidate.sourceType == .customAPI { return .customAPI }
            if candidate.sourceType == .legadoSource {
                if sourceInAudioMode || sourceInMangaMode || sourceInVideoMode
                    || LegadoProvider.isAudioBookURL(candidate.bookURL)
                    || LegadoProvider.isMangaBookURL(candidate.bookURL)
                    || LegadoProvider.isVideoBookURL(candidate.bookURL) {
                    return nil
                }
                return .legadoSource
            }
            return nil
        }
    }

    /// Legacy convenience overload retained for existing tests (`currentIsAudio == false` maps to non-audio pass-through).
    static func targetType(currentIsAudio: Bool, candidate: SearchBookResult, sourceInAudioMode: Bool = false) -> BookSourceType? {
        guard currentIsAudio else { return candidate.sourceType }
        return targetType(expectedCategory: .audio, candidate: candidate, sourceInAudioMode: sourceInAudioMode)
    }

    static func chapterPosition(_ chapters: [ChapterMeta], title: String, fallback: Int) -> Int {
        chapters.firstIndex { $0.title.trimmingCharacters(in: .whitespacesAndNewlines) == title.trimmingCharacters(in: .whitespacesAndNewlines) }
            ?? min(max(0, fallback), max(0, chapters.count - 1))
    }
}
