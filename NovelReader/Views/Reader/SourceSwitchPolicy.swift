import Foundation

enum SourceSwitchPolicy {
    /// Audio playback must never migrate to text, manga or custom text APIs. Aggregate
    /// audio results retain the dedicated type even if their parent source is type 0.
    static func targetType(currentIsAudio: Bool, candidate: SearchBookResult, sourceInAudioMode: Bool = false) -> BookSourceType? {
        guard currentIsAudio else { return candidate.sourceType }
        if candidate.sourceType == .legadoAudio { return .legadoAudio }
        if candidate.sourceType == .legadoSource,
           sourceInAudioMode || LegadoProvider.isAudioBookURL(candidate.bookURL) || LegadoProvider.isAudioBookURL(candidate.tocURL) {
            return .legadoAudio
        }
        return nil
    }

    static func chapterPosition(_ chapters: [ChapterMeta], title: String, fallback: Int) -> Int {
        chapters.firstIndex { $0.title.trimmingCharacters(in: .whitespacesAndNewlines) == title.trimmingCharacters(in: .whitespacesAndNewlines) }
            ?? min(max(0, fallback), max(0, chapters.count - 1))
    }
}
