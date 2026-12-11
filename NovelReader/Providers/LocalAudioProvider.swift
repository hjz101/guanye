import AVFoundation
import Foundation
import UIKit

/// Imports local audiobook files (`.mp3`, `.m4a`, `.m4b`, `.aac`, `.wav`, `.flac`)
/// into sandboxed `Books/<bookID>/` storage, extracting ID3/MP4 artwork, artist metadata,
/// and embedded M4B chapter markers (`byteOffset = startSeconds`, `byteLength = durationSeconds`).
struct LocalAudioProvider: Sendable {
    static let supportedExtensions: Set<String> = ["mp3", "m4a", "m4b", "aac", "wav", "flac"]

    let storageRoot: URL?

    init(storageRoot: URL? = nil) {
        self.storageRoot = storageRoot
    }

    static func isSupportedAudioURL(_ url: URL) -> Bool {
        supportedExtensions.contains(url.pathExtension.lowercased())
    }

    static func audioFileURL(for bookID: UUID, relativePath: String, root: URL? = nil) -> URL {
        (root ?? LocalFileStorage.booksRootDirectory)
            .appendingPathComponent(bookID.uuidString, isDirectory: true)
            .appendingPathComponent(relativePath)
    }

    func importAudioFiles(from rawURLs: [URL], bookID: UUID = UUID()) async throws -> ImportedLocalBook {
        let validURLs = rawURLs
            .filter { Self.isSupportedAudioURL($0) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }

        guard !validURLs.isEmpty else {
            throw BookProviderError.parseError("未选择支持的音频文件（支持 MP3 / M4A / M4B / AAC / WAV / FLAC）")
        }

        let bookDir = try LocalFileStorage.bookDirectory(for: bookID, root: storageRoot)
        var importedSuccessfully = false
        defer {
            if !importedSuccessfully {
                LocalFileStorage.deleteBookFiles(for: bookID, root: storageRoot)
            }
        }
        var copiedTracks: [(relName: String, destURL: URL, originalStem: String)] = []
        copiedTracks.reserveCapacity(validURLs.count)

        for (idx, srcURL) in validURLs.enumerated() {
            let ext = srcURL.pathExtension.lowercased()
            let relName = String(format: "track_%04d.%@", idx + 1, ext.isEmpty ? "mp3" : ext)
            let destURL = bookDir.appendingPathComponent(relName)

            let accessed = srcURL.startAccessingSecurityScopedResource()
            defer { if accessed { srcURL.stopAccessingSecurityScopedResource() } }

            if FileManager.default.fileExists(atPath: destURL.path) {
                try FileManager.default.removeItem(at: destURL)
            }
            do {
                try FileManager.default.copyItem(at: srcURL, to: destURL)
            } catch {
                // Fallback via NSFileCoordinator / Data read for iCloud / FileProvider items
                let data = try Data(contentsOf: srcURL)
                try data.write(to: destURL, options: .atomic)
            }

            copiedTracks.append((relName, destURL, srcURL.deletingPathExtension().lastPathComponent))
        }

        // Inspect first track for book-level metadata & embedded cover art
        let firstAsset = AVURLAsset(url: copiedTracks[0].destURL)
        let firstMeta = await Self.extractMetadata(from: firstAsset)
        var coverRelPath: String? = nil
        if let artworkData = firstMeta.artworkData,
           let uiImg = UIImage(data: artworkData),
           let jpeg = uiImg.jpegData(compressionQuality: 0.85) {
            coverRelPath = try? LocalFileStorage.saveCustomCover(jpeg, for: bookID, root: storageRoot)
        }

        var chapters: [ChapterMeta] = []
        var totalDurationSeconds = 0

        if copiedTracks.count == 1 {
            // Check for embedded M4B/M4A chapter markers
            let embedded = await Self.extractEmbeddedChapters(from: firstAsset, relName: copiedTracks[0].relName)
            if embedded.count > 1 {
                chapters = embedded
                totalDurationSeconds = embedded.reduce(0) { $0 + $1.byteLength }
            } else {
                let dur = await Self.loadDurationSeconds(of: firstAsset)
                totalDurationSeconds = dur
                let chapterTitle = firstMeta.title.isEmpty ? copiedTracks[0].originalStem : firstMeta.title
                chapters = [
                    ChapterMeta(index: 0, title: chapterTitle, url: copiedTracks[0].relName, byteOffset: 0, byteLength: dur)
                ]
            }
        } else {
            for (idx, track) in copiedTracks.enumerated() {
                let asset = AVURLAsset(url: track.destURL)
                let meta = idx == 0 ? firstMeta : await Self.extractMetadata(from: asset)
                let dur = await Self.loadDurationSeconds(of: asset)
                totalDurationSeconds += dur
                let chTitle = meta.title.isEmpty ? track.originalStem : meta.title
                chapters.append(ChapterMeta(
                    index: idx,
                    title: chTitle,
                    url: track.relName,
                    byteOffset: 0,
                    byteLength: dur
                ))
            }
        }

        let resolvedBookTitle: String = {
            if copiedTracks.count > 1, !firstMeta.album.isEmpty {
                return firstMeta.album
            }
            if !firstMeta.album.isEmpty {
                return firstMeta.album
            }
            if !firstMeta.title.isEmpty {
                return firstMeta.title
            }
            let stem = copiedTracks[0].originalStem
            return stem.isEmpty ? "本地有声书" : stem
        }()

        let author = firstMeta.artist.isEmpty ? "本地有声书" : firstMeta.artist
        let introSummary: String = {
            let formattedDur = Self.formatDuration(TimeInterval(totalDurationSeconds))
            if totalDurationSeconds > 0 {
                return "本地有声书 · 共 \(chapters.count) 集 · 总时长 \(formattedDur)"
            }
            return "本地有声书 · 共 \(chapters.count) 集"
        }()

        importedSuccessfully = true
        return ImportedLocalBook(
            bookID: bookID,
            title: resolvedBookTitle,
            author: author,
            intro: introSummary,
            sourceType: .localAudio,
            coverLocalPath: coverRelPath,
            chapters: chapters
        )
    }

    /// Appends a single uploaded audio track to an existing `.localAudio` book directory.
    /// 调用点须保证同一 `bookID` 的追加串行执行（`chapterIndex` 必须是临界区内取到的真实章节数）。
    func appendAudioFile(from srcURL: URL, toBookID bookID: UUID, chapterIndex: Int) async throws -> ChapterMeta {
        let bookDir = try LocalFileStorage.bookDirectory(for: bookID, root: storageRoot)
        let ext = srcURL.pathExtension.lowercased()
        // UUID 文件名：并发追加同序号音轨时不会落到同一路径互相覆盖（旧实现是秒级时间 + 先删后拷）。
        let relName = String(format: "track_%04d_%@.%@", chapterIndex + 1, UUID().uuidString, ext.isEmpty ? "mp3" : ext)
        let destURL = bookDir.appendingPathComponent(relName)

        let accessed = srcURL.startAccessingSecurityScopedResource()
        defer { if accessed { srcURL.stopAccessingSecurityScopedResource() } }

        do {
            try FileManager.default.copyItem(at: srcURL, to: destURL)
        } catch {
            let data = try Data(contentsOf: srcURL)
            try data.write(to: destURL, options: .atomic)
        }

        let asset = AVURLAsset(url: destURL)
        let meta = await Self.extractMetadata(from: asset)
        let dur = await Self.loadDurationSeconds(of: asset)
        let stem = srcURL.deletingPathExtension().lastPathComponent
        let title = meta.title.isEmpty ? (stem.isEmpty ? "第 \(chapterIndex + 1) 集" : stem) : meta.title
        return ChapterMeta(index: chapterIndex, title: title, url: relName, byteOffset: 0, byteLength: dur)
    }

    // MARK: - AVFoundation Metadata & M4B Chapters

    private struct TrackMetadata {
        let title: String
        let artist: String
        let album: String
        let artworkData: Data?
    }

    private static func extractMetadata(from asset: AVURLAsset) async -> TrackMetadata {
        let items = (try? await asset.load(.commonMetadata)) ?? []
        var title = ""
        var artist = ""
        var album = ""
        var artwork: Data? = nil

        for item in items {
            guard let key = item.commonKey else { continue }
            switch key {
            case .commonKeyTitle:
                if let s = try? await item.load(.stringValue), !s.isEmpty {
                    title = s.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            case .commonKeyArtist, .commonKeyAuthor:
                if artist.isEmpty, let s = try? await item.load(.stringValue), !s.isEmpty {
                    artist = s.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            case .commonKeyAlbumName:
                if let s = try? await item.load(.stringValue), !s.isEmpty {
                    album = s.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            case .commonKeyArtwork:
                if artwork == nil, let data = try? await item.load(.dataValue), !data.isEmpty {
                    artwork = data
                }
            default:
                break
            }
        }
        return TrackMetadata(title: title, artist: artist, album: album, artworkData: artwork)
    }

    private static func loadDurationSeconds(of asset: AVURLAsset) async -> Int {
        guard let duration = try? await asset.load(.duration) else { return 0 }
        let secs = CMTimeGetSeconds(duration)
        guard secs.isFinite && secs > 0 else { return 0 }
        return Int(secs.rounded())
    }

    private static func extractEmbeddedChapters(from asset: AVURLAsset, relName: String) async -> [ChapterMeta] {
        let locales = (try? await asset.load(.availableChapterLocales)) ?? []
        guard !locales.isEmpty else { return [] }
        let preferred = Locale.preferredLanguages
        let groups = (try? await asset.loadChapterMetadataGroups(bestMatchingPreferredLanguages: preferred)) ?? []
        guard groups.count > 1 else { return [] }

        var metas: [ChapterMeta] = []
        metas.reserveCapacity(groups.count)
        for (idx, group) in groups.enumerated() {
            let rawStart = CMTimeGetSeconds(group.timeRange.start)
            let rawDur = CMTimeGetSeconds(group.timeRange.duration)
            let startSecs = rawStart.isFinite ? min(max(0, rawStart), Double(Int32.max)) : 0
            let durSecs = rawDur.isFinite ? min(max(0, rawDur), Double(Int32.max)) : 0
            var title = "第 \(idx + 1) 节"
            for item in group.items where item.commonKey == .commonKeyTitle {
                if let s = try? await item.load(.stringValue), !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    title = s.trimmingCharacters(in: .whitespacesAndNewlines)
                    break
                }
            }
            metas.append(ChapterMeta(
                index: idx,
                title: title,
                url: relName,
                byteOffset: Int64(startSecs.rounded()),
                byteLength: Int(durSecs.rounded())
            ))
        }
        return metas
    }

    static func formatDuration(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite && seconds > 0 else { return "00:00" }
        let total = Int(seconds.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }
}
