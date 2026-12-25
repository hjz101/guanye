import AVFoundation
import Foundation
import SwiftData
import SwiftUI

struct TTSAudiobookChapterInput: Sendable {
    let chapterIndex: Int
    let title: String
    let segmentURLs: [URL]
}

struct TTSAudiobookChapterMarker: Equatable, Sendable {
    let title: String
    let startSeconds: Double
    let durationSeconds: Double
}

struct TTSAudiobookExportResult: Sendable {
    let fileURL: URL
    let chapterMarkers: [TTSAudiobookChapterMarker]
    let totalDurationSeconds: Double
    let includedSegments: Int
}

enum TTSAudiobookExportError: LocalizedError, Sendable {
    case noCachedAudio
    case exportSessionUnavailable
    case exportFailed(String)

    var errorDescription: String? {
        switch self {
        case .noCachedAudio:
            return "尚未检测到可用的离线预合成片段，请先点击「离线预合成」生成语音。"
        case .exportSessionUnavailable:
            return "当前设备暂不支持 M4B 音频封装会话。"
        case .exportFailed(let reason):
            return "有声书导出失败：\(reason)"
        }
    }
}

/// Stitches offline-cached TTS audio clips into a standard `.m4b` audiobook file
/// with embedded title/author/cover metadata for Apple Books, CarPlay, and Files.
enum TTSAudiobookExporter {
    nonisolated static func sanitizeFilename(_ raw: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:*?\"<>|\r\n\t")
        let stripped = raw.unicodeScalars.filter { !invalid.contains($0) }
        let cleaned = String(String.UnicodeScalarView(stripped))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "观页有声书" : String(cleaned.prefix(48))
    }

    /// Resolves already-cached disk audio file URLs for a chapter's paragraphs using the
    /// exact same segment split, voice cast, and emotion rate keys as playback/pre-synthesis.
    @MainActor
    static func collectCachedChapterInput(
        chapterIndex: Int,
        chapterTitle: String,
        bookID: UUID?,
        paragraphs: [String],
        rateMultiplier: Double,
        baseSnapshot: TTSEngineConfigSnapshot,
        knownCharacters: [String],
        castStore: TTSMultiCharacterCastStore = .shared,
        offlineCache: TTSOfflineAudioCache = .shared
    ) -> TTSAudiobookChapterInput {
        let emotionEnabled = castStore.isEnabled && castStore.isEmotionModulationEnabled
        var urls: [URL] = []
        for para in paragraphs {
            let segs: [TTSDialogueSegment]
            if castStore.isEnabled,
               let attributed = TTSDialogueSplitter.attributedSegments(in: para, knownCharacters: knownCharacters) {
                segs = attributed
            } else if baseSnapshot.canSplitVoices,
                      let split = TTSDialogueSplitter.segments(in: para) {
                segs = split
            } else {
                segs = [TTSDialogueSegment(role: .narration, text: para)]
            }
            for seg in segs {
                let voiceSnap = castStore.resolveVoiceSnapshot(for: seg, base: baseSnapshot, bookID: bookID)
                let segRate = TTSDialogueSplitter.effectiveRate(
                    baseRate: baseSnapshot.rate(for: seg.role, base: rateMultiplier),
                    emotion: seg.emotion,
                    emotionEnabled: emotionEnabled
                )
                let spokenText = TTSPronunciationStore.shared.apply(to: seg.text, bookID: bookID)
                let key = TTSPlayer.cacheKey(for: spokenText, rate: segRate, config: voiceSnap)
                if offlineCache.hasAudio(forKey: key) {
                    urls.append(offlineCache.fileURL(forKey: key))
                }
            }
        }
        return TTSAudiobookChapterInput(chapterIndex: chapterIndex, title: chapterTitle, segmentURLs: urls)
    }

    static func exportM4B(
        bookTitle: String,
        author: String,
        chapters: [TTSAudiobookChapterInput],
        coverImageData: Data? = nil,
        outputDirectory: URL? = nil
    ) async throws -> TTSAudiobookExportResult {
        let nonEmptyChapters = chapters.filter { !$0.segmentURLs.isEmpty }
        guard !nonEmptyChapters.isEmpty else {
            throw TTSAudiobookExportError.noCachedAudio
        }

        let composition = AVMutableComposition()
        guard let audioTrack = composition.addMutableTrack(
            withMediaType: .audio,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw TTSAudiobookExportError.exportSessionUnavailable
        }

        var cursor = CMTime.zero
        var markers: [TTSAudiobookChapterMarker] = []
        var includedCount = 0

        for chapter in nonEmptyChapters {
            let chapterStart = cursor
            var chapterAdded = 0
            for url in chapter.segmentURLs {
                let asset = AVURLAsset(url: url)
                guard let tracks = try? await asset.loadTracks(withMediaType: .audio),
                      let srcTrack = tracks.first,
                      let duration = try? await asset.load(.duration),
                      duration.isValid,
                      duration.seconds > 0.01 else {
                    continue
                }
                let timeRange = CMTimeRange(start: .zero, duration: duration)
                do {
                    try audioTrack.insertTimeRange(timeRange, of: srcTrack, at: cursor)
                    cursor = CMTimeAdd(cursor, duration)
                    includedCount += 1
                    chapterAdded += 1
                } catch {
                    continue
                }
            }
            if chapterAdded > 0 {
                let startSec = chapterStart.seconds
                let durSec = max(0, cursor.seconds - startSec)
                markers.append(
                    TTSAudiobookChapterMarker(
                        title: chapter.title,
                        startSeconds: startSec,
                        durationSeconds: durSec
                    )
                )
            }
        }

        guard includedCount > 0, cursor.seconds > 0.05 else {
            throw TTSAudiobookExportError.noCachedAudio
        }

        let dir = outputDirectory ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("GuanyeAudiobookExports", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let safeBase = sanitizeFilename(bookTitle)
        let suffix: String
        if let first = nonEmptyChapters.first, let last = nonEmptyChapters.last, first.chapterIndex != last.chapterIndex {
            suffix = "第\(first.chapterIndex + 1)-\(last.chapterIndex + 1)章"
        } else if let only = nonEmptyChapters.first {
            suffix = "第\(only.chapterIndex + 1)章"
        } else {
            suffix = "有声书"
        }
        let stamp = Int(Date().timeIntervalSince1970)
        let tempM4A = dir.appendingPathComponent("\(safeBase)_\(stamp).m4a")
        let finalM4B = dir.appendingPathComponent("\(safeBase)_\(suffix)_\(stamp).m4b")
        try? FileManager.default.removeItem(at: tempM4A)
        try? FileManager.default.removeItem(at: finalM4B)

        guard let exporter = AVAssetExportSession(
            asset: composition,
            presetName: AVAssetExportPresetAppleM4A
        ) else {
            throw TTSAudiobookExportError.exportSessionUnavailable
        }

        var metadata: [AVMetadataItem] = []
        let titleItem = AVMutableMetadataItem()
        titleItem.identifier = .commonIdentifierTitle
        titleItem.value = "\(bookTitle) · \(suffix)" as NSString
        metadata.append(titleItem)

        let albumItem = AVMutableMetadataItem()
        albumItem.identifier = .commonIdentifierAlbumName
        albumItem.value = bookTitle as NSString
        metadata.append(albumItem)

        if !author.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let artistItem = AVMutableMetadataItem()
            artistItem.identifier = .commonIdentifierArtist
            artistItem.value = author as NSString
            metadata.append(artistItem)
        }
        if let coverImageData, !coverImageData.isEmpty {
            let artItem = AVMutableMetadataItem()
            artItem.identifier = .commonIdentifierArtwork
            artItem.value = coverImageData as NSData
            artItem.dataType = kCMMetadataBaseDataType_JPEG as String
            metadata.append(artItem)
        }
        exporter.metadata = metadata

        do {
            try await exporter.export(to: tempM4A, as: .m4a)
            try FileManager.default.moveItem(at: tempM4A, to: finalM4B)
        } catch {
            try? FileManager.default.removeItem(at: tempM4A)
            throw TTSAudiobookExportError.exportFailed(error.localizedDescription)
        }

        return TTSAudiobookExportResult(
            fileURL: finalM4B,
            chapterMarkers: markers,
            totalDurationSeconds: cursor.seconds,
            includedSegments: includedCount
        )
    }
}

/// Isolated child view inside `TTSTheaterAndOfflineSheet` for exporting offline-synthesized chapters to `.m4b`.
struct TTSAudiobookExportRow: View {
    @Environment(\.modelContext) private var modelContext

    let player: TTSPlayer
    let palette: AppSkinPalette
    let cachedCount: Int

    @State private var isExporting = false
    @State private var exportedURL: URL? = nil
    @State private var statusText: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    Task { await exportCurrentChapterRange() }
                } label: {
                    HStack(spacing: 6) {
                        if isExporting {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "headphones.circle.fill")
                        }
                        Text(isExporting ? "正在封装 .m4b 有声书…" : "导出已缓存章节为 .m4b 有声书")
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(palette.accent.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isExporting || cachedCount == 0 || player.paragraphs.isEmpty)

                if let exportedURL {
                    ShareLink(item: exportedURL) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.primaryButtonFg)
                            .frame(width: 44, height: 44)
                            .background(palette.primaryButtonBg, in: Circle())
                    }
                    .accessibilityLabel("分享导出的 .m4b 有声书")
                }
            }

            if let statusText {
                Text(statusText)
                    .font(.caption2)
                    .foregroundStyle(palette.inkSecondary)
            }
        }
    }

    private func exportCurrentChapterRange() async {
        guard !isExporting else { return }
        isExporting = true
        statusText = nil
        exportedURL = nil
        defer { isExporting = false }

        let book = player.activeBook
        let bookID = book?.id
        let bookTitle = book?.title ?? (player.currentBookTitle.isEmpty ? "观页有声书" : player.currentBookTitle)
        let author = book?.author ?? ""
        let snap = player.effectiveEngineSnapshotForActiveBook()
        let rate = player.rateMultiplier
        let known: [String] = {
            guard let bookID else { return [] }
            let archived = BookCharacterStore.entries(
                bookID: bookID,
                throughChapterIndex: player.currentChapterIndex,
                in: modelContext
            ).map(\.name)
            return TTSMultiCharacterCastStore.shared.resolvedKnownCharacters(
                for: bookID,
                bookTitle: bookTitle,
                archivedCharacters: archived
            )
        }()

        let startIdx = player.currentChapterIndex
        let span = max(1, min(player.offlinePreloadChapterCount, 10))
        let endIdx = player.chapters.isEmpty ? startIdx : min(player.chapters.count - 1, startIdx + span - 1)
        let apiConfig = player.boundAPIConfig ?? CustomAPISettingsSnapshot(baseURL: "", bearerToken: "", isEnabled: false)

        var inputs: [TTSAudiobookChapterInput] = []
        for idx in startIdx...endIdx {
            let paras: [String]
            let title: String
            if idx == startIdx {
                paras = player.paragraphs
                title = player.currentChapterTitle.isEmpty ? "第 \(idx + 1) 章" : player.currentChapterTitle
            } else if let book, player.chapters.indices.contains(idx) {
                title = player.chapters[idx].title
                if let rawText = try? await player.resolveChapterPlainText(
                    book: book,
                    chapter: player.chapters[idx],
                    modelContext: modelContext,
                    apiConfigSnapshot: apiConfig,
                    requestEpoch: player.chapterLoadEpoch,
                    requestPrivacyGeneration: player.privacyGeneration
                ) {
                    let cleaned = player.applyReplaceRules(to: rawText, bookTitle: book.title, modelContext: modelContext)
                    paras = TTSPlayer.splitSpeakableChunks(title: title, text: cleaned)
                } else {
                    paras = []
                }
            } else {
                continue
            }
            let input = TTSAudiobookExporter.collectCachedChapterInput(
                chapterIndex: idx,
                chapterTitle: title,
                bookID: bookID,
                paragraphs: paras,
                rateMultiplier: rate,
                baseSnapshot: snap,
                knownCharacters: known
            )
            if !input.segmentURLs.isEmpty {
                inputs.append(input)
            }
        }

        do {
            let result = try await TTSAudiobookExporter.exportM4B(
                bookTitle: bookTitle,
                author: author,
                chapters: inputs
            )
            exportedURL = result.fileURL
            let mins = Int(result.totalDurationSeconds) / 60
            let secs = Int(result.totalDurationSeconds) % 60
            statusText = "已封装 \(result.chapterMarkers.count) 章（\(result.includedSegments) 段 · \(mins)分\(secs)秒），点击右侧按钮可分享至 Apple Books / 车载"
        } catch {
            statusText = error.localizedDescription
        }
    }
}
