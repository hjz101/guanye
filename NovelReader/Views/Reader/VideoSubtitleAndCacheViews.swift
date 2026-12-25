import SwiftUI
import UniformTypeIdentifiers

/// Isolated subtitle text overlay observing `engine.currentTime` + `VideoSubtitleStore` directly
/// so 500ms playback ticks never re-render `VideoPlayerView`.
struct VideoSubtitleOverlayView: View {
    let engine: ShortDramaPlayerEngine
    let bookID: UUID
    let episodeIndex: Int
    @State private var store = VideoSubtitleStore.shared

    var body: some View {
        let cues = store.cues(bookID: bookID, episodeIndex: episodeIndex)
        if store.isEnabled,
           let cue = VideoSubtitleParser.activeCue(in: cues, at: engine.currentTime, offsetSeconds: store.timeOffsetSeconds) {
            Text(cue.text)
                .font(.system(size: CGFloat(store.fontSize), weight: .semibold))
                .foregroundStyle(AppSkinPalette.media.ink)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(
                    AppSkinPalette.media.scrim.opacity(0.68),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                .padding(.horizontal, 20)
                .allowsHitTesting(false)
        }
    }
}

/// Combined sheet for Video External Subtitles (SRT / ASS / VTT) and Offline Episode Cache management.
struct VideoSubtitleAndCacheSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let bookID: UUID
    let episodeIndex: Int
    let episodeTitle: String
    let activeStream: LegadoProvider.ResolvedVideoStream?
    let onToast: (String) -> Void

    @State private var subtitleStore = VideoSubtitleStore.shared
    @State private var cacheService = VideoOfflineCacheService.shared
    @State private var showSubtitleImporter = false
    @State private var statusMessage: String?

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var subtitleContentTypes: [UTType] {
        var types: [UTType] = [.plainText, .text]
        for ext in ["srt", "ass", "ssa", "vtt"] {
            if let ut = UTType(filenameExtension: ext) { types.append(ut) }
        }
        return types
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    subtitleCard
                    VideoAISpeechSubtitleControlsView(
                        bookID: bookID,
                        episodeIndex: episodeIndex,
                        episodeTitle: episodeTitle,
                        activeStream: activeStream,
                        palette: palette,
                        onToast: onToast
                    )
                    offlineCacheCard
                    if let statusMessage {
                        Text(statusMessage)
                            .font(.caption)
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 4)
                    }
                }
                .padding(16)
            }
            .studyCanvas(palette)
            .navigationTitle("外挂字幕与离线缓存")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(palette.accent)
                }
            }
            .fileImporter(
                isPresented: $showSubtitleImporter,
                allowedContentTypes: subtitleContentTypes,
                allowsMultipleSelection: false
            ) { result in
                handleSubtitleImport(result)
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var subtitleCard: some View {
        let trackName = subtitleStore.trackName(bookID: bookID, episodeIndex: episodeIndex)
        let cueCount = subtitleStore.cues(bookID: bookID, episodeIndex: episodeIndex).count
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("外挂字幕（SRT / ASS / VTT）", systemImage: "captions.bubble")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Toggle("", isOn: $subtitleStore.isEnabled)
                    .labelsHidden()
                    .tint(palette.accent)
            }

            if let trackName {
                HStack {
                    Text("已挂载：\(trackName)（\(cueCount) 条字幕）")
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                        .lineLimit(1)
                    Spacer()
                    Button("卸载") {
                        subtitleStore.clearSubtitle(bookID: bookID, episodeIndex: episodeIndex)
                        statusMessage = "已卸载当前集外挂字幕"
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .buttonStyle(.plain)
                }
            } else {
                Text("当前集尚未挂载字幕，支持导入本地 .srt / .ass / .vtt 文件。")
                    .font(.caption)
                    .foregroundStyle(palette.inkMuted)
            }

            Button {
                showSubtitleImporter = true
            } label: {
                Label("从文件导入外挂字幕", systemImage: "folder.badge.plus")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.primaryButtonFg)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(palette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)

            HStack(spacing: 10) {
                Text("字号 \(Int(subtitleStore.fontSize))pt")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .frame(width: 68, alignment: .leading)
                Slider(value: $subtitleStore.fontSize, in: 12...24, step: 1)
                    .tint(palette.accent)
            }

            HStack {
                Text("时间轴微调：\(String(format: "%+.1fs", subtitleStore.timeOffsetSeconds))")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                Spacer()
                Stepper("", value: $subtitleStore.timeOffsetSeconds, in: -10...10, step: 0.5)
                    .labelsHidden()
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18)
    }

    private var offlineCacheCard: some View {
        let cachedList = cacheService.cachedEpisodes(for: bookID)
        let isCurrentCached = cacheService.cachedFileURL(bookID: bookID, episodeIndex: episodeIndex) != nil
        let isDownloading = cacheService.isDownloading(bookID: bookID, episodeIndex: episodeIndex)
        let totalStr = ByteCountFormatter.string(fromByteCount: cacheService.totalCachedBytes(for: bookID), countStyle: .file)

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("本剧离线缓存", systemImage: "arrow.down.circle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text("已缓存 \(cachedList.count) 集 · \(totalStr)")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            }

            Button {
                guard let stream = activeStream else {
                    statusMessage = "请等待当前分集流地址解析完成后再缓存"
                    return
                }
                Task {
                    do {
                        _ = try await cacheService.cacheEpisode(
                            bookID: bookID,
                            episodeIndex: episodeIndex,
                            episodeTitle: episodeTitle,
                            stream: stream
                        )
                        statusMessage = "已离线缓存「\(episodeTitle)」，下次播放优先走本地文件"
                        onToast("当前分集已缓存到本地")
                    } catch {
                        statusMessage = error.localizedDescription
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    if isDownloading {
                        ProgressView().tint(palette.inkPrimary)
                    } else {
                        Image(systemName: isCurrentCached ? "checkmark.circle.fill" : "arrow.down.to.line")
                    }
                    Text(isDownloading ? "正在缓存当前分集…" : (isCurrentCached ? "当前集已离线缓存（可重新下载）" : "缓存当前分集到本地"))
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(palette.inkPrimary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(isDownloading)

            if !cachedList.isEmpty {
                Divider().opacity(0.35)
                ForEach(cachedList) { meta in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(meta.episodeTitle)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(palette.inkPrimary)
                                .lineLimit(1)
                            Text(ByteCountFormatter.string(fromByteCount: meta.byteSize, countStyle: .file))
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                        }
                        Spacer()
                        Button(role: .destructive) {
                            cacheService.removeCachedEpisode(bookID: bookID, episodeIndex: meta.episodeIndex)
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption)
                                .foregroundStyle(palette.accent)
                                .frame(width: 36, height: 36)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18)
    }

    private func handleSubtitleImport(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let count = subtitleStore.loadSubtitle(
                from: data,
                fileName: url.lastPathComponent,
                bookID: bookID,
                episodeIndex: episodeIndex
            )
            if count > 0 {
                statusMessage = "已挂载字幕「\(url.lastPathComponent)」（共 \(count) 条）"
                onToast("外挂字幕已生效")
            } else {
                statusMessage = "未识别到有效时间轴字幕（支持 SRT / ASS / VTT）"
            }
        } catch {
            statusMessage = "字幕读取失败：\(error.localizedDescription)"
        }
    }
}
