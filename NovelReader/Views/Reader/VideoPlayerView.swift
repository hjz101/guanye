import AVFoundation
import AVKit
import SwiftData
import SwiftUI

/// Native AVPlayer-backed video / short-drama player (`bookSourceType == 3` or video stream aggregate chapters).
/// Injects Legado anti-hotlink headers via `AVURLAssetHTTPHeaderFieldsKey`, supports playback rate,
/// episode selector, auto-play next episode, and progress persistence on `Book`.
struct VideoPlayerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager
    @Query private var sourceRecords: [BookSourceRecord]

    let book: Book
    var initialStream: LegadoProvider.ResolvedVideoStream? = nil

    @State private var chapters: [Chapter] = []
    @State private var currentIndex: Int = 0
    @State private var player: AVPlayer?
    @State private var playbackRate: Float = 1.0
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var showEpisodes = false
    @State private var endObserver: NSObjectProtocol?

    private let rates: [Float] = [0.75, 1.0, 1.25, 1.5, 2.0]

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var currentEpisodeTitle: String {
        guard chapters.indices.contains(currentIndex) else { return book.title }
        return chapters[currentIndex].title
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Native AVKit Video Canvas
                ZStack {
                    Color.black
                    if let player {
                        VideoPlayer(player: player)
                            .ignoresSafeArea(edges: .horizontal)
                    } else if isLoading {
                        VStack(spacing: 10) {
                            ProgressView().tint(.white)
                            Text("正在解析视频流…")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.8))
                        }
                    } else if let errorMessage {
                        VStack(spacing: 12) {
                            Image(systemName: "play.slash.fill")
                                .font(.largeTitle)
                                .foregroundStyle(.white.opacity(0.75))
                            Text(errorMessage)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.85))
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 24)
                            Button("重试播放") {
                                Task { await playEpisode(at: currentIndex) }
                            }
                            .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                        }
                    }
                }
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .frame(maxWidth: .infinity)

                // Study-styled Episode Info & Controls
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        // Title + Rate Bar
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(book.title)
                                        .font(.bookSerif(size: 19, weight: .bold))
                                        .foregroundStyle(palette.inkPrimary)
                                    Text("正在播放：\(currentEpisodeTitle)")
                                        .font(.caption)
                                        .foregroundStyle(palette.accent)
                                }
                                Spacer()
                                StudyBadge(text: "\(currentIndex + 1)/\(max(1, chapters.count)) 集", palette: palette)
                            }

                            Divider().opacity(0.3)

                            // Playback Speed + Prev/Next Controls
                            HStack(spacing: 8) {
                                Button {
                                    if currentIndex > 0 {
                                        Task { await playEpisode(at: currentIndex - 1) }
                                    }
                                } label: {
                                    Label("上一集", systemImage: "backward.end.fill")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(currentIndex > 0 ? palette.inkPrimary : palette.inkMuted)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .background(palette.cardElevated, in: Capsule())
                                }
                                .disabled(currentIndex <= 0)
                                .buttonStyle(.plain)

                                Button {
                                    if currentIndex + 1 < chapters.count {
                                        Task { await playEpisode(at: currentIndex + 1) }
                                    }
                                } label: {
                                    Label("下一集", systemImage: "forward.end.fill")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(currentIndex + 1 < chapters.count ? palette.inkPrimary : palette.inkMuted)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .background(palette.cardElevated, in: Capsule())
                                }
                                .disabled(currentIndex + 1 >= chapters.count)
                                .buttonStyle(.plain)

                                Spacer()

                                Menu {
                                    ForEach(rates, id: \.self) { r in
                                        Button {
                                            playbackRate = r
                                            player?.rate = r
                                        } label: {
                                            HStack {
                                                Text(String(format: "%.2gx", r))
                                                if abs(playbackRate - r) < 0.01 {
                                                    Image(systemName: "checkmark")
                                                }
                                            }
                                        }
                                    }
                                } label: {
                                    Label(String(format: "%.2gx", playbackRate), systemImage: "speedometer")
                                        .font(.caption.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(palette.accent)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .background(palette.accent.opacity(0.12), in: Capsule())
                                }
                            }
                        }
                        .padding(14)
                        .studyCard(palette)

                        // Quick Episode Grid
                        if !chapters.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text("选集（共 \(chapters.count) 集）")
                                        .font(.bookSerif(size: 15, weight: .semibold))
                                        .foregroundStyle(palette.inkPrimary)
                                    Spacer()
                                    if chapters.count > 24 {
                                        Button("全部目录") {
                                            showEpisodes = true
                                        }
                                        .font(.caption)
                                        .foregroundStyle(palette.accent)
                                    }
                                }

                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8)], spacing: 8) {
                                    ForEach(Array(chapters.prefix(30).enumerated()), id: \.element.id) { idx, ch in
                                        let isCurrent = (idx == currentIndex)
                                        Button {
                                            Task { await playEpisode(at: idx) }
                                        } label: {
                                            Text(ch.title)
                                                .font(.caption2.weight(isCurrent ? .semibold : .regular))
                                                .foregroundStyle(isCurrent ? palette.primaryButtonFg : palette.inkPrimary)
                                                .lineLimit(1)
                                                .frame(maxWidth: .infinity)
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 9)
                                                .background(
                                                    isCurrent ? palette.primaryButtonBg : palette.cardElevated,
                                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                            .padding(14)
                            .studyCard(palette)
                        }
                    }
                    .padding(16)
                }
            }
            .studyCanvas(palette)
            .navigationTitle("视频播放")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                    }
                }
            }
            .sheet(isPresented: $showEpisodes) {
                ReaderTOCView(
                    chapters: chapters,
                    currentChapterIndex: currentIndex,
                    isAudioBook: true
                ) { idx in
                    showEpisodes = false
                    Task { await playEpisode(at: idx) }
                }
            }
        }
        .task {
            await bootstrap()
        }
        .onDisappear {
            cleanupPlayer()
        }
    }

    private func resolveProvider() -> LegadoProvider? {
        guard let rec = sourceRecords.first(where: { $0.sourceURL == book.sourceIdentifier }),
              let src = rec.parsedSource else {
            return nil
        }
        return LegadoProvider(source: src)
    }

    private func bootstrap() async {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)

        chapters = book.sortedChapters
        currentIndex = min(max(book.currentChapterIndex, 0), max(0, chapters.count - 1))

        if chapters.isEmpty, let provider = resolveProvider() {
            do {
                let metas = try await provider.fetchChapters(for: BookDescriptor(book: book))
                for m in metas {
                    let ch = Chapter(index: m.index, title: m.title, url: m.url, book: book)
                    modelContext.insert(ch)
                }
                book.totalChapters = metas.count
                try? modelContext.save()
                chapters = book.sortedChapters
            } catch {
                errorMessage = "选集列表加载失败：\(error.localizedDescription)"
                isLoading = false
                return
            }
        }

        if let initialStream {
            startPlayback(with: initialStream)
            return
        }

        await playEpisode(at: currentIndex)
    }

    private func playEpisode(at index: Int) async {
        guard chapters.indices.contains(index) else {
            isLoading = false
            errorMessage = "当前作品暂无可播放剧集"
            return
        }
        guard let provider = resolveProvider() else {
            isLoading = false
            errorMessage = "未找到对应的视频书源"
            return
        }

        cleanupPlayer()
        currentIndex = index
        isLoading = true
        errorMessage = nil

        book.currentChapterIndex = index
        book.lastReadAt = .now
        if book.unreadUpdateCount > 0 { book.unreadUpdateCount = 0 }
        try? modelContext.save()

        let ch = chapters[index]
        let meta = ChapterMeta(index: ch.index, title: ch.title, url: ch.url)
        do {
            let stream = try await provider.fetchVideoStream(for: BookDescriptor(book: book), chapter: meta)
            startPlayback(with: stream)
        } catch {
            isLoading = false
            errorMessage = error.localizedDescription
        }
    }

    private func startPlayback(with stream: LegadoProvider.ResolvedVideoStream) {
        cleanupPlayer()
        var options: [String: Any] = [:]
        if !stream.headers.isEmpty {
            options["AVURLAssetHTTPHeaderFieldsKey"] = stream.headers
        }
        let asset = AVURLAsset(url: stream.url, options: options)
        let item = AVPlayerItem(asset: asset)
        let avPlayer = AVPlayer(playerItem: item)
        self.player = avPlayer
        self.isLoading = false
        avPlayer.playImmediately(atRate: playbackRate)

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { _ in
            Task { @MainActor in
                if currentIndex + 1 < chapters.count {
                    await playEpisode(at: currentIndex + 1)
                }
            }
        }
    }

    private func cleanupPlayer() {
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        player?.pause()
        player = nil
    }
}
