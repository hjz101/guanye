import Foundation
import MediaPlayer
import SwiftData
import UIKit

extension TTSPlayer {

    // MARK: - Lock Screen & Dynamic Island Artwork

    nonisolated static func makeMediaArtwork(image: UIImage) -> MPMediaItemArtwork? {
        guard image.size.width > 0 && image.size.height > 0 else { return nil }
        return MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    func resolveNowPlayingArtwork() -> MPMediaItemArtwork? {
        guard let book = activeBook, !PrivateBookshelfStore.shared.isPrivate(book.id) else { return nil }
        if cachedArtworkBookID == book.id, let cachedNowPlayingArtwork {
            return cachedNowPlayingArtwork
        }

        var sourceImage: UIImage? = nil
        if let rel = book.coverLocalPath {
            let localURL = LocalFileStorage.booksRootDirectory
                .appendingPathComponent(book.id.uuidString, isDirectory: true)
                .appendingPathComponent(rel)
            sourceImage = UIImage(contentsOfFile: localURL.path)
        }
        if sourceImage == nil, let remote = book.coverRemoteURL, !remote.isEmpty {
            sourceImage = CoverImageCache.shared.memoryImage(for: remote, referer: book.sourceIdentifier)
            if sourceImage == nil, let parsed = CoverImageCache.parseCoverRequest(remote, fallbackReferer: book.sourceIdentifier) {
                let diskURL = CoverImageCache.shared.diskURL(for: parsed.cacheKey)
                if let data = try? Data(contentsOf: diskURL) {
                    sourceImage = UIImage(data: data)
                }
            }
        }
        if sourceImage == nil {
            sourceImage = Self.synthesizeLockScreenCover(title: book.title)
        }

        guard let img = sourceImage, let artwork = Self.makeMediaArtwork(image: img) else { return nil }
        cachedArtworkBookID = book.id
        cachedNowPlayingArtwork = artwork
        return artwork
    }

    static func synthesizeLockScreenCover(title: String) -> UIImage {
        let size = CGSize(width: 320, height: 320)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            let colors = [
                UIColor(red: 0.22, green: 0.17, blue: 0.13, alpha: 1).cgColor,
                UIColor(red: 0.12, green: 0.09, blue: 0.07, alpha: 1).cgColor
            ] as CFArray
            if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                cg.drawLinearGradient(grad, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            }
            let glyph = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1))
            let text = glyph.isEmpty ? "观" : glyph
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont(name: "Songti SC", size: 120) ?? UIFont.systemFont(ofSize: 112, weight: .bold),
                .foregroundColor: UIColor(red: 0.95, green: 0.91, blue: 0.84, alpha: 0.94)
            ]
            let attrStr = NSAttributedString(string: text, attributes: attrs)
            let textSize = attrStr.size()
            attrStr.draw(at: CGPoint(x: (size.width - textSize.width) * 0.5, y: (size.height - textSize.height) * 0.5))
        }
    }

    func updateNowPlayingInfo() {
        if isPrivacyLocked {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            AudiobookLiveActivityController.endAll()
            return
        }
        let isPrivateBook = activeBook.map { PrivateBookshelfStore.shared.isPrivate($0.id) } ?? false
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: isPrivateBook ? "私密书房朗读" : currentChapterTitle,
            MPMediaItemPropertyAlbumTitle: isPrivateBook ? "私密藏书" : currentBookTitle,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? rateMultiplier : 0.0
        ]
        if !isPrivateBook, let artwork = resolveNowPlayingArtwork() {
            info[MPMediaItemPropertyArtwork] = artwork
        }
        if isAudioStreamMode {
            if audioDuration > 0 {
                info[MPMediaItemPropertyPlaybackDuration] = audioDuration
                info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = audioCurrentTime
            }
        } else if !paragraphs.isEmpty {
            info[MPMediaItemPropertyPlaybackDuration] = Double(paragraphs.count)
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = Double(currentParagraphIndex)
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info

        if let book = activeBook, isActive {
            let progressValue: Double = {
                if isAudioStreamMode && audioDuration > 0 {
                    return min(max(audioCurrentTime / audioDuration, 0), 1)
                }
                if !paragraphs.isEmpty {
                    return min(max(Double(currentParagraphIndex + 1) / Double(paragraphs.count), 0), 1)
                }
                return book.readingProgress
            }()
            let timerLabel: String = {
                switch sleepTimerMode {
                case .off: return ""
                case .endOfChapter: return "本章停"
                case .chaptersRemaining(let n): return n <= 1 ? "本章停" : "剩\(n)章"
                case .countdown(let secs):
                    let m = max(0, secs) / 60
                    let s = max(0, secs) % 60
                    return String(format: "%d:%02d", m, s)
                }
            }()
            let displayBookTitle = isPrivateBook
                ? "私密藏书"
                : (currentBookTitle.isEmpty ? book.title : currentBookTitle)
            let displayAuthor = isPrivateBook ? "" : book.author
            let displayChapterTitle = isPrivateBook ? "私密书房朗读" : currentChapterTitle
            AudiobookLiveActivityController.startOrUpdate(
                bookID: book.id.uuidString,
                bookTitle: displayBookTitle,
                author: displayAuthor,
                chapterTitle: displayChapterTitle,
                isPlaying: isPlaying,
                progress: progressValue,
                sleepTimerLabel: timerLabel
            )
        }
    }

    func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.nextTrackCommand.isEnabled = true
        center.previousTrackCommand.isEnabled = true
        center.changePlaybackPositionCommand.isEnabled = isAudioStreamMode
        center.skipForwardCommand.isEnabled = true
        center.skipBackwardCommand.isEnabled = true
        center.skipForwardCommand.preferredIntervals = [isAudioStreamMode ? 15 : 3]
        center.skipBackwardCommand.preferredIntervals = [isAudioStreamMode ? 15 : 3]
        center.bookmarkCommand.isEnabled = true
        center.bookmarkCommand.localizedTitle = "盲听书签"
        center.likeCommand.isEnabled = true
        center.likeCommand.localizedTitle = "摘录金句"

        center.playCommand.removeTarget(nil)
        center.pauseCommand.removeTarget(nil)
        center.togglePlayPauseCommand.removeTarget(nil)
        center.nextTrackCommand.removeTarget(nil)
        center.previousTrackCommand.removeTarget(nil)
        center.changePlaybackPositionCommand.removeTarget(nil)
        center.skipForwardCommand.removeTarget(nil)
        center.skipBackwardCommand.removeTarget(nil)
        center.bookmarkCommand.removeTarget(nil)
        center.likeCommand.removeTarget(nil)

        Self.registerRemoteCommandTargets(player: self, center: center)
        Self.installLiveActivityDarwinBridge(for: self)
    }

    private nonisolated static func registerRemoteCommandTargets(
        player: TTSPlayer,
        center: MPRemoteCommandCenter
    ) {
        center.playCommand.addTarget { [weak player] _ in
            Task { @MainActor [weak player] in
                if player?.wantsPlayback == false { player?.togglePlayPause() }
            }
            return .success
        }
        center.pauseCommand.addTarget { [weak player] _ in
            Task { @MainActor [weak player] in
                if player?.wantsPlayback == true { player?.togglePlayPause() }
            }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak player] _ in
            Task { @MainActor [weak player] in player?.togglePlayPause() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak player] _ in
            Task { @MainActor [weak player] in player?.nextChapter() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak player] _ in
            Task { @MainActor [weak player] in player?.previousChapter() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak player] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let targetTime = posEvent.positionTime
            Task { @MainActor [weak player] in
                player?.seekAudio(to: targetTime)
            }
            return .success
        }
        center.skipForwardCommand.addTarget { [weak player] _ in
            Task { @MainActor [weak player] in
                guard let player else { return }
                if player.isAudioStreamMode {
                    player.skipAudio(by: 15)
                } else {
                    player.skipParagraphs(by: 3)
                }
            }
            return .success
        }
        center.skipBackwardCommand.addTarget { [weak player] _ in
            Task { @MainActor [weak player] in
                guard let player else { return }
                if player.isAudioStreamMode {
                    player.skipAudio(by: -15)
                } else {
                    player.skipParagraphs(by: -3)
                }
            }
            return .success
        }
        center.bookmarkCommand.addTarget { [weak player] _ in
            Task { @MainActor [weak player] in
                player?.recordBlindListeningBookmark(asQuote: false)
            }
            return .success
        }
        center.likeCommand.addTarget { [weak player] _ in
            Task { @MainActor [weak player] in
                player?.recordBlindListeningBookmark(asQuote: true)
            }
            return .success
        }
    }

    /// Jumps forward or backward by `delta` paragraphs in TTS mode (used by lockscreen/headphone skip controls).
    func skipParagraphs(by delta: Int) {
        guard isActive, !isAudioStreamMode, !paragraphs.isEmpty else { return }
        let rawTarget = currentParagraphIndex + delta
        if rawTarget >= paragraphs.count {
            if canGoNextChapter {
                nextChapter()
            } else {
                speakParagraph(at: paragraphs.count - 1)
            }
            return
        }
        if rawTarget < 0 {
            if canGoPreviousChapter {
                previousChapter()
            } else {
                speakParagraph(at: 0)
            }
            return
        }
        speakParagraph(at: rawTarget)
    }

    /// Captures the currently spoken paragraph/timestamp directly from lockscreen or headphones.
    @discardableResult
    func recordBlindListeningBookmark(asQuote: Bool) -> Bool {
        guard isActive, let book = activeBook, let modelContext = boundModelContext else { return false }
        let spoken = paragraphs.indices.contains(currentParagraphIndex)
            ? paragraphs[currentParagraphIndex].trimmingCharacters(in: .whitespacesAndNewlines)
            : currentExcerpt.trimmingCharacters(in: .whitespacesAndNewlines)
        let stamp = isAudioStreamMode ? formattedAudioCurrentTime : "第 \(currentParagraphIndex + 1) 段"
        let excerpt = spoken.isEmpty ? (asQuote ? "听书金句 · \(stamp)" : "盲听书签 · \(stamp)") : String(spoken.prefix(160))
        let note = asQuote ? "【听书金句】\(stamp)" : "【盲听书签】\(stamp)"
        let offsetValue = isAudioStreamMode ? Int(max(0, audioCurrentTime)) : currentParagraphIndex
        let bookmark = Bookmark(
            chapterIndex: currentChapterIndex,
            chapterTitle: currentChapterTitle,
            charOffset: offsetValue,
            excerpt: excerpt,
            note: note,
            book: book,
            positionKind: isAudioStreamMode ? .audioSeconds : .ttsParagraph
        )
        modelContext.insert(bookmark)
        try? modelContext.save()
        audioNotesRevision = UUID()
        statusNotice = asQuote ? "已盲听摘录金句（\(stamp)）" : "已打下盲听书签（\(stamp)）"
        return true
    }

    func teardownRemoteCommands() {
        Self.removeLiveActivityDarwinBridge(for: self)
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.removeTarget(nil)
        center.pauseCommand.removeTarget(nil)
        center.togglePlayPauseCommand.removeTarget(nil)
        center.nextTrackCommand.removeTarget(nil)
        center.previousTrackCommand.removeTarget(nil)
        center.changePlaybackPositionCommand.removeTarget(nil)
        center.skipForwardCommand.removeTarget(nil)
        center.skipBackwardCommand.removeTarget(nil)
        center.bookmarkCommand.removeTarget(nil)
        center.likeCommand.removeTarget(nil)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    private static func installLiveActivityDarwinBridge(for player: TTSPlayer) {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let observer = Unmanaged.passUnretained(player).toOpaque()
        CFNotificationCenterRemoveObserver(
            center,
            observer,
            CFNotificationName(GuanyeControlActionBridge.darwinLiveActivityActionName as CFString),
            nil
        )
        CFNotificationCenterAddObserver(
            center,
            observer,
            { _, rawObserver, _, _, _ in
                guard let rawObserver else { return }
                let player = Unmanaged<TTSPlayer>.fromOpaque(rawObserver).takeUnretainedValue()
                Task { @MainActor [weak player] in
                    guard let player,
                          let peeked = GuanyeControlActionBridge.peekPendingRoute(),
                          peeked.host?.lowercased() == "audio",
                          let action = URLComponents(url: peeked, resolvingAgainstBaseURL: false)?
                            .queryItems?.first(where: { $0.name == "action" })?.value?.lowercased(),
                          (action == "toggle" || action == "quote") else { return }
                    _ = GuanyeControlActionBridge.consumePendingRoute()
                    switch action {
                    case "toggle":
                        if player.isActive { player.togglePlayPause() }
                    case "quote":
                        if player.isActive { player.recordBlindListeningBookmark(asQuote: true) }
                    default:
                        break
                    }
                }
            },
            GuanyeControlActionBridge.darwinLiveActivityActionName as CFString,
            nil,
            .deliverImmediately
        )
    }

    private static func removeLiveActivityDarwinBridge(for player: TTSPlayer) {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let observer = Unmanaged.passUnretained(player).toOpaque()
        CFNotificationCenterRemoveObserver(
            center,
            observer,
            CFNotificationName(GuanyeControlActionBridge.darwinLiveActivityActionName as CFString),
            nil
        )
    }
}
