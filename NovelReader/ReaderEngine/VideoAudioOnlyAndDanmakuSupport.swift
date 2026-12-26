import Foundation
import Observation
import SwiftData
import SwiftUI

// MARK: - Video Highlight Markers (高能时刻打点)

struct VideoHighlightMarker: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let bookID: UUID
    let episodeIndex: Int
    let timeSeconds: Double
    let label: String
    let note: String
    let createdAt: Date

    init(
        id: UUID = UUID(),
        bookID: UUID,
        episodeIndex: Int,
        timeSeconds: Double,
        label: String,
        note: String = "",
        createdAt: Date = .now
    ) {
        self.id = id
        self.bookID = bookID
        self.episodeIndex = episodeIndex
        self.timeSeconds = max(0, timeSeconds)
        self.label = label
        self.note = note
        self.createdAt = createdAt
    }
}

@Observable
@MainActor
final class VideoHighlightMarkerStore {
    static let shared = VideoHighlightMarkerStore()
    static let quickPresets = ["名场面", "高能反转", "神台词", "伏笔", "名曲BGM"]

    private(set) var allMarkers: [VideoHighlightMarker] = []
    private let storageURL: URL

    init(storageURL: URL? = nil) {
        if let storageURL {
            self.storageURL = storageURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.storageURL = appSupport.appendingPathComponent("GuanyeVideoHighlights.json")
        }
        load()
    }

    func markers(for bookID: UUID, episodeIndex: Int) -> [VideoHighlightMarker] {
        allMarkers
            .filter { $0.bookID == bookID && $0.episodeIndex == episodeIndex }
            .sorted { $0.timeSeconds < $1.timeSeconds }
    }

    @discardableResult
    func addMarker(
        bookID: UUID,
        episodeIndex: Int,
        timeSeconds: Double,
        label: String,
        note: String = ""
    ) -> VideoHighlightMarker {
        let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let marker = VideoHighlightMarker(
            bookID: bookID,
            episodeIndex: episodeIndex,
            timeSeconds: timeSeconds,
            label: trimmedLabel.isEmpty ? "高能时刻" : String(trimmedLabel.prefix(24)),
            note: String(trimmedNote.prefix(160))
        )
        allMarkers.append(marker)
        save()
        return marker
    }

    func removeMarker(id: UUID) {
        allMarkers.removeAll { $0.id == id }
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: storageURL),
              let decoded = try? JSONDecoder().decode([VideoHighlightMarker].self, from: data) else {
            return
        }
        allMarkers = decoded
    }

    private func save() {
        let dir = storageURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(allMarkers) {
            try? data.write(to: storageURL, options: .atomic)
        }
    }
}

// MARK: - Short-Drama Cloud + Local Timed Danmaku (时间轴弹幕)

struct DramaDanmakuItem: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let seriesKey: String
    let episodeIndex: Int
    let timeSec: Double
    let text: String
    let colorHex: String
    let userId: String?
    let authorName: String
    let createdAt: String
    var isLocalOnly: Bool?
}

struct DramaDanmakuListResponse: Codable, Sendable {
    let items: [DramaDanmakuItem]
}

struct DramaDanmakuCreateResponse: Codable, Sendable {
    let ok: Bool
    let item: DramaDanmakuItem
}

struct ActiveDramaDanmakuTrack: Identifiable, Equatable, Sendable {
    let item: DramaDanmakuItem
    /// Linear travel progress in `[0, 1]` from right edge to left edge.
    let progress: Double
    /// Deterministic horizontal lane index `0..<laneCount`.
    let lane: Int

    var id: String { item.id }
}

@Observable
@MainActor
final class DramaDanmakuService {
    static let shared = DramaDanmakuService()
    private static let enabledKey = "video.danmaku.enabled"
    private static let opacityKey = "video.danmaku.opacity"

    /// Opt-in by default so pure viewing remains distraction-free.
    var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey) }
    }

    var opacity: Double {
        didSet {
            let clamped = min(max(0.35, opacity), 1.0)
            if clamped != opacity { opacity = clamped }
            UserDefaults.standard.set(opacity, forKey: Self.opacityKey)
        }
    }

    private(set) var itemsByEpisodeKey: [String: [DramaDanmakuItem]] = [:]
    private(set) var isLoading = false
    private(set) var lastError: String?

    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
        self.isEnabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        let savedOpacity = UserDefaults.standard.double(forKey: Self.opacityKey)
        self.opacity = savedOpacity >= 0.35 && savedOpacity <= 1.0 ? savedOpacity : 0.88
    }

    nonisolated static func seriesKey(for title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "drama" }
        let collapsed = trimmed
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: "-")
            .lowercased()
        return String(collapsed.prefix(80))
    }

    nonisolated static func cacheKey(seriesTitle: String, episodeIndex: Int) -> String {
        "\(seriesKey(for: seriesTitle))#\(max(0, episodeIndex))"
    }

    private nonisolated static func stableLane(for id: String, laneCount: Int) -> Int {
        let count = max(1, laneCount)
        var trailingDigits = ""
        for ch in id.reversed() {
            if ch.isASCII && ch.isNumber {
                trailingDigits.insert(ch, at: trailingDigits.startIndex)
            } else {
                break
            }
        }
        if !trailingDigits.isEmpty, trailingDigits.count <= 9, let n = Int(trailingDigits), n > 0 {
            return (n - 1) % count
        }
        var hash: UInt64 = 1469598103934665603
        for byte in id.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return Int(hash % UInt64(count))
    }

    nonisolated static func activeTracks(
        from items: [DramaDanmakuItem],
        at currentTime: Double,
        windowDuration: Double = 6.5,
        laneCount: Int = 4
    ) -> [ActiveDramaDanmakuTrack] {
        guard currentTime.isFinite, windowDuration > 0.5, laneCount > 0, !items.isEmpty else { return [] }
        // Check if already sorted monotonically by `timeSec` (default for cached episodes) to avoid per-tick O(N log N) sorting.
        var isSorted = true
        for i in 1..<items.count where items[i].timeSec < items[i - 1].timeSec {
            isSorted = false
            break
        }
        let ordered = isSorted ? items : items.sorted {
            if $0.timeSec != $1.timeSec { return $0.timeSec < $1.timeSec }
            return $0.id < $1.id
        }
        let minStartTime = currentTime - windowDuration
        var lo = 0
        var hi = ordered.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if ordered[mid].timeSec < minStartTime {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        var result: [ActiveDramaDanmakuTrack] = []
        result.reserveCapacity(12)
        for idx in lo..<ordered.count {
            let item = ordered[idx]
            if item.timeSec > currentTime { break }
            let elapsed = currentTime - item.timeSec
            guard elapsed >= 0, elapsed <= windowDuration else { continue }
            let progress = min(1.0, max(0.0, elapsed / windowDuration))
            result.append(ActiveDramaDanmakuTrack(
                item: item,
                progress: progress,
                lane: stableLane(for: item.id, laneCount: laneCount)
            ))
            if result.count >= 24 { break }
        }
        return result
    }

    func items(for seriesTitle: String, episodeIndex: Int) -> [DramaDanmakuItem] {
        itemsByEpisodeKey[Self.cacheKey(seriesTitle: seriesTitle, episodeIndex: episodeIndex)] ?? []
    }

    func loadDanmaku(seriesTitle: String, episodeIndex: Int, catalogURL: String? = nil) async {
        let sKey = Self.seriesKey(for: seriesTitle)
        let ep = max(0, episodeIndex)
        let key = Self.cacheKey(seriesTitle: seriesTitle, episodeIndex: ep)
        let targetCatalog = catalogURL ?? GuanyeCloudSpaceService.shared.activeCatalogURL
        guard var components = URLComponents(string: GuanyeCloudSpaceService.resolveBaseOrigin(fromCatalogURL: targetCatalog) + "/api/v1/danmaku") else {
            return
        }
        components.queryItems = [
            URLQueryItem(name: "seriesKey", value: sKey),
            URLQueryItem(name: "episode", value: String(ep))
        ]
        guard let url = components.url else { return }

        isLoading = true
        lastError = nil
        defer { isLoading = false }

        do {
            var req = URLRequest(url: url)
            req.timeoutInterval = 12
            let (data, response) = try await session.data(for: req)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(code) else {
                lastError = "云端弹幕暂不可用 (HTTP \(code))"
                return
            }
            let decoded = try JSONDecoder().decode(DramaDanmakuListResponse.self, from: data)
            let localOnly = (itemsByEpisodeKey[key] ?? []).filter { $0.isLocalOnly == true }
            let merged = (decoded.items + localOnly).sorted { $0.timeSec < $1.timeSec }
            itemsByEpisodeKey[key] = merged
        } catch {
            lastError = "网络离线，当前仅显示本地弹幕"
        }
    }

    func sendDanmaku(
        seriesTitle: String,
        episodeIndex: Int,
        timeSec: Double,
        text: String,
        colorHex: String = "#FFFFFF",
        catalogURL: String? = nil
    ) async -> (savedToCloud: Bool, message: String) {
        let trimmed = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        guard !trimmed.isEmpty else {
            return (false, "弹幕内容不能为空")
        }
        let sKey = Self.seriesKey(for: seriesTitle)
        let ep = max(0, episodeIndex)
        let key = Self.cacheKey(seriesTitle: seriesTitle, episodeIndex: ep)
        let roundedTime = max(0, (timeSec * 10).rounded() / 10)
        let safeColor = Self.normalizedHex(colorHex)
        let targetCatalog = catalogURL ?? GuanyeCloudSpaceService.shared.activeCatalogURL

        if let token = ThemeStoreClient.shared.savedHubSessionToken(forCatalogURL: targetCatalog),
           !token.isEmpty,
           let url = GuanyeCloudSpaceService.endpointURL(path: "/api/v1/danmaku", catalogURL: targetCatalog) {
            do {
                var req = URLRequest(url: url)
                req.httpMethod = "POST"
                req.timeoutInterval = 15
                req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
                req.setValue("guanye_hub_session=\(token)", forHTTPHeaderField: "Cookie")
                let body: [String: Any] = [
                    "seriesKey": sKey,
                    "episodeIndex": ep,
                    "timeSec": roundedTime,
                    "text": trimmed,
                    "colorHex": safeColor
                ]
                req.httpBody = try JSONSerialization.data(withJSONObject: body)
                let (data, response) = try await session.data(for: req)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                if (200..<300).contains(code),
                   let created = try? JSONDecoder().decode(DramaDanmakuCreateResponse.self, from: data) {
                    appendItem(created.item, to: key)
                    return (true, "弹幕已同步云端")
                }
            } catch {
                // Fall back to local-only append below so the user sees immediate feedback.
            }
        }

        let localItem = DramaDanmakuItem(
            id: "local_\(UUID().uuidString.prefix(8))",
            seriesKey: sKey,
            episodeIndex: ep,
            timeSec: roundedTime,
            text: trimmed,
            colorHex: safeColor,
            userId: nil,
            authorName: "我（本地）",
            createdAt: ISO8601DateFormatter().string(from: .now),
            isLocalOnly: true
        )
        appendItem(localItem, to: key)
        return (false, "已发送本地弹幕（登录观页账号可同步云端）")
    }

    private func appendItem(_ item: DramaDanmakuItem, to key: String) {
        var existing = itemsByEpisodeKey[key] ?? []
        existing.removeAll { $0.id == item.id }
        existing.append(item)
        existing.sort { $0.timeSec < $1.timeSec }
        itemsByEpisodeKey[key] = existing
    }

    nonisolated static func normalizedHex(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if s.count == 7, s.hasPrefix("#"),
           s.dropFirst().allSatisfy({ $0.isHexDigit }) {
            return s
        }
        return "#FFFFFF"
    }

    static func color(fromHex hex: String) -> Color {
        let cleaned = normalizedHex(hex).dropFirst()
        guard let value = UInt64(cleaned, radix: 16) else {
            return AppSkinPalette.media.ink
        }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }
}

// MARK: - Isolated Danmaku Overlay View (does not re-render VideoPlayerView at 5 Hz)

struct DramaDanmakuOverlayView: View {
    let engine: ShortDramaPlayerEngine
    let seriesTitle: String
    let episodeIndex: Int
    private let service = DramaDanmakuService.shared

    var body: some View {
        if service.isEnabled {
            let items = service.items(for: seriesTitle, episodeIndex: episodeIndex)
            let tracks = DramaDanmakuService.activeTracks(from: items, at: engine.currentTime)
            if !tracks.isEmpty {
                GeometryReader { geo in
                    let width = max(1, geo.size.width)
                    ZStack(alignment: .topLeading) {
                        ForEach(tracks) { track in
                            let xPos = width + 90 - CGFloat(track.progress) * (width + 260)
                            let yPos = CGFloat(track.lane) * 32 + 78
                            Text(track.item.text)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(DramaDanmakuService.color(fromHex: track.item.colorHex))
                                .shadow(color: AppSkinPalette.media.scrim.opacity(0.85), radius: 2, x: 0, y: 1)
                                .lineLimit(1)
                                .fixedSize()
                                .position(x: xPos, y: yPos)
                        }
                    }
                    .opacity(service.opacity)
                }
                .allowsHitTesting(false)
            }
        }
    }
}

// MARK: - Audio-Only Background Listening Stage (关屏纯听剧模式)

struct VideoAudioOnlyStageView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let book: Book
    let engine: ShortDramaPlayerEngine
    let episodeTitle: String
    let episodeIndex: Int
    let totalEpisodes: Int
    let onTogglePlayPause: () -> Void
    let onPreviousEpisode: () -> Void
    let onNextEpisode: () -> Void
    let onOpenHighlightAndDanmaku: () -> Void
    let onExitAudioOnly: () -> Void

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [palette.canvasTop, palette.canvasBottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 22) {
                HStack {
                    Label("关屏纯听剧", systemImage: "headphones")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .liquidGlassSurface(palette, in: Capsule())

                    Spacer()

                    Button {
                        onExitAudioOnly()
                    } label: {
                        Label("恢复画面", systemImage: "video.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                            .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)

                Spacer(minLength: 8)

                // Cover Art Stage
                coverArtView
                    .frame(width: 176, height: 238)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(palette.cardBorder.opacity(0.6), lineWidth: 1)
                    )
                    .shadow(color: palette.inkPrimary.opacity(0.16), radius: 22, y: 12)

                VStack(spacing: 6) {
                    Text(book.title)
                        .font(.bookSerif(size: 21, weight: .bold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)
                    Text("\(episodeTitle) · 第 \(episodeIndex + 1)/\(max(1, totalEpisodes)) 集")
                        .font(.subheadline)
                        .foregroundStyle(palette.inkSecondary)
                        .lineLimit(1)
                    Label(
                        engine.isPlaying ? "锁屏与切后台均持续播放音频" : "已暂停 · 点击下方继续听剧",
                        systemImage: engine.isPlaying ? "waveform" : "pause.circle"
                    )
                    .font(.caption)
                    .foregroundStyle(palette.accent)
                    .padding(.top, 2)
                }
                .padding(.horizontal, 24)

                // Isolated Time Clock + Controls
                AudioOnlyClockProgressView(engine: engine, palette: palette)
                    .padding(.horizontal, 24)

                HStack(spacing: 18) {
                    Button {
                        onPreviousEpisode()
                    } label: {
                        Image(systemName: "backward.end.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(episodeIndex > 0 ? palette.inkPrimary : palette.inkMuted)
                            .frame(width: 48, height: 48)
                            .liquidGlassSurface(palette, in: Circle(), interactive: true)
                    }
                    .disabled(episodeIndex <= 0)
                    .buttonStyle(.plain)
                    .accessibilityLabel("上一集")

                    Button {
                        engine.skip(by: -15)
                    } label: {
                        Image(systemName: "gobackward.15")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(palette.inkPrimary)
                            .frame(width: 48, height: 48)
                            .liquidGlassSurface(palette, in: Circle(), interactive: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("后退 15 秒")

                    Button {
                        onTogglePlayPause()
                    } label: {
                        Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 26, weight: .bold))
                            .foregroundStyle(palette.primaryButtonFg)
                            .frame(width: 68, height: 68)
                            .background(palette.primaryButtonBg, in: Circle())
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.94))
                    .accessibilityLabel(engine.isPlaying ? "暂停" : "播放")

                    Button {
                        engine.skip(by: 15)
                    } label: {
                        Image(systemName: "goforward.15")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(palette.inkPrimary)
                            .frame(width: 48, height: 48)
                            .liquidGlassSurface(palette, in: Circle(), interactive: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("前进 15 秒")

                    Button {
                        onNextEpisode()
                    } label: {
                        Image(systemName: "forward.end.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(episodeIndex + 1 < totalEpisodes ? palette.inkPrimary : palette.inkMuted)
                            .frame(width: 48, height: 48)
                            .liquidGlassSurface(palette, in: Circle(), interactive: true)
                    }
                    .disabled(episodeIndex + 1 >= totalEpisodes)
                    .buttonStyle(.plain)
                    .accessibilityLabel("下一集")
                }

                HStack(spacing: 12) {
                    Button {
                        onOpenHighlightAndDanmaku()
                    } label: {
                        Label("高能打点", systemImage: "bookmark.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                            .padding(.horizontal, 18)
                            .frame(minHeight: 44)
                            .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                    }
                    .buttonStyle(.plain)

                    Button {
                        onExitAudioOnly()
                    } label: {
                        Label("切回视频", systemImage: "play.rectangle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 18)
                            .frame(minHeight: 44)
                            .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                    }
                    .buttonStyle(.plain)
                }

                Spacer(minLength: 20)
            }
            .adaptiveHUDWidth(maxWidth: 560)
        }
    }

    @ViewBuilder
    private var coverArtView: some View {
        if let localRel = book.coverLocalPath, !localRel.isEmpty,
           let uiImage = UIImage(contentsOfFile: LocalFileStorage.booksRootDirectory
               .appendingPathComponent(book.id.uuidString, isDirectory: true)
               .appendingPathComponent(localRel).path) {
            Image(uiImage: uiImage)
                .resizable()
                .scaledToFill()
        } else if let remote = book.coverRemoteURL, let remoteURL = URL(string: remote) {
            AsyncImage(url: remoteURL) { phase in
                if case .success(let image) = phase {
                    image.resizable().scaledToFill()
                } else {
                    fallbackCoverPlaceholder
                }
            }
        } else {
            fallbackCoverPlaceholder
        }
    }

    private var fallbackCoverPlaceholder: some View {
        ZStack {
            palette.cardElevated
            VStack(spacing: 10) {
                Image(systemName: "headphones.circle.fill")
                    .font(.system(size: 46))
                    .foregroundStyle(palette.accent)
                Text(book.title)
                    .font(.bookSerif(size: 15, weight: .semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
            }
        }
    }
}

private struct AudioOnlyClockProgressView: View {
    let engine: ShortDramaPlayerEngine
    let palette: AppSkinPalette

    var body: some View {
        VStack(spacing: 6) {
            Slider(
                value: Binding(
                    get: { engine.currentTime },
                    set: { engine.seek(to: $0, accurate: true) }
                ),
                in: 0...max(1, engine.duration)
            )
            .tint(palette.accent)

            HStack {
                Text(VideoPlayerView.formatClock(engine.currentTime))
                Spacer()
                Text(VideoPlayerView.formatClock(engine.duration))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(palette.inkMuted)
        }
    }
}

// MARK: - Highlight Markers & Timed Danmaku Management Sheet

struct DramaHighlightAndDanmakuSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext
    @Environment(ThemeManager.self) private var themeManager

    let book: Book
    let engine: ShortDramaPlayerEngine
    let episodeIndex: Int
    let episodeTitle: String
    let onToast: (String) -> Void

    @State private var selectedTab = 0
    @State private var selectedPreset = "名场面"
    @State private var highlightNote = ""
    @State private var danmakuText = ""
    @State private var selectedDanmakuHex = "#FFFFFF"
    @State private var isSendingDanmaku = false

    private let markerStore = VideoHighlightMarkerStore.shared
    private let danmakuService = DramaDanmakuService.shared

    private let danmakuColorChoices: [(label: String, hex: String)] = [
        ("纯白", "#FFFFFF"),
        ("暖金", "#FFD166"),
        ("绯红", "#FF6B6B"),
        ("晴青", "#64DFDF"),
        ("丁香", "#C8B6FF")
    ]

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("功能切换", selection: $selectedTab) {
                    Text("高能打点").tag(0)
                    Text("时间轴弹幕").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if selectedTab == 0 {
                    AnyView(highlightTabContent)
                } else {
                    AnyView(danmakuTabContent)
                }
            }
            .studyCanvas(palette)
            .navigationTitle("高能时刻与弹幕")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(palette.accent)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .task {
            await danmakuService.loadDanmaku(seriesTitle: book.title, episodeIndex: episodeIndex)
        }
    }

    private var highlightTabContent: some View {
        let markers = markerStore.markers(for: book.id, episodeIndex: episodeIndex)
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("当前时间点")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                        Spacer()
                        Text(VideoPlayerView.formatClock(engine.currentTime))
                            .font(.subheadline.monospacedDigit().weight(.bold))
                            .foregroundStyle(palette.accent)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(VideoHighlightMarkerStore.quickPresets, id: \.self) { preset in
                                let active = selectedPreset == preset
                                Button {
                                    selectedPreset = preset
                                } label: {
                                    Text(preset)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(active ? palette.primaryButtonFg : palette.inkPrimary)
                                        .padding(.horizontal, 12)
                                        .frame(minHeight: 34)
                                        .background(active ? palette.primaryButtonBg : palette.cardElevated, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    TextField("补充一句高能批注（可选）", text: $highlightNote)
                        .textFieldStyle(.plain)
                        .font(.subheadline)
                        .foregroundStyle(palette.inkPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                    Button {
                        let current = engine.currentTime
                        markerStore.addMarker(
                            bookID: book.id,
                            episodeIndex: episodeIndex,
                            timeSeconds: current,
                            label: selectedPreset,
                            note: highlightNote
                        )
                        highlightNote = ""
                        onToast("已打点 \(VideoPlayerView.formatClock(current)) · \(selectedPreset)")
                    } label: {
                        Label("标记当前高能时刻", systemImage: "bookmark.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                }
                .padding(14)
                .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                if markers.isEmpty {
                    Text("本集还没有高能打点，遇到名场面点上方一键记录，进度条会自动标出高能圆点。")
                        .font(.caption)
                        .foregroundStyle(palette.inkMuted)
                        .padding(.horizontal, 4)
                } else {
                    ForEach(markers) { marker in
                        HStack(spacing: 10) {
                            Button {
                                engine.seek(to: marker.timeSeconds, accurate: true)
                                dismiss()
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(VideoPlayerView.formatClock(marker.timeSeconds))
                                            .font(.caption.monospacedDigit().weight(.bold))
                                            .foregroundStyle(palette.accent)
                                        Text(marker.label)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(palette.inkPrimary)
                                    }
                                    if !marker.note.isEmpty {
                                        Text(marker.note)
                                            .font(.caption)
                                            .foregroundStyle(palette.inkSecondary)
                                            .lineLimit(2)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)

                            Button {
                                saveMarkerToStudyNote(marker)
                            } label: {
                                Image(systemName: "note.text.badge.plus")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(palette.accent)
                                    .frame(width: 44, height: 44)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("收入书房笔记")

                            Button {
                                markerStore.removeMarker(id: marker.id)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(palette.inkMuted)
                                    .frame(width: 44, height: 44)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("删除打点")
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
            }
            .padding(16)
        }
    }

    private var danmakuTabContent: some View {
        let items = danmakuService.items(for: book.title, episodeIndex: episodeIndex)
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle(isOn: Binding(
                        get: { danmakuService.isEnabled },
                        set: { danmakuService.isEnabled = $0 }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("开启云端时间轴弹幕")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                            Text("默认关闭，按需开启，按剧集时间轴同步飘过")
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                        }
                    }
                    .tint(palette.accent)

                    HStack {
                        Text("弹幕不透明度")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.inkSecondary)
                        Slider(
                            value: Binding(
                                get: { danmakuService.opacity },
                                set: { danmakuService.opacity = $0 }
                            ),
                            in: 0.35...1.0
                        )
                        .tint(palette.accent)
                        Text("\(Int((danmakuService.opacity * 100).rounded()))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(palette.inkMuted)
                            .frame(width: 38, alignment: .trailing)
                    }
                }
                .padding(14)
                .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("发送时间轴弹幕 · \(VideoPlayerView.formatClock(engine.currentTime))")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(palette.inkSecondary)
                        Spacer()
                        Button {
                            Task {
                                await danmakuService.loadDanmaku(seriesTitle: book.title, episodeIndex: episodeIndex)
                            }
                        } label: {
                            Label("刷新", systemImage: "arrow.clockwise")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.accent)
                        }
                        .buttonStyle(.plain)
                    }

                    HStack(spacing: 10) {
                        ForEach(danmakuColorChoices, id: \.hex) { choice in
                            let selected = selectedDanmakuHex == choice.hex
                            Button {
                                selectedDanmakuHex = choice.hex
                            } label: {
                                Circle()
                                    .fill(DramaDanmakuService.color(fromHex: choice.hex))
                                    .frame(width: 24, height: 24)
                                    .overlay(
                                        Circle()
                                            .stroke(selected ? palette.accent : palette.cardBorder, lineWidth: selected ? 2.5 : 1)
                                    )
                                    .frame(width: 36, height: 36)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(choice.label)
                        }
                        Spacer()
                    }

                    HStack(spacing: 8) {
                        TextField("发一条高能弹幕（≤80字）", text: $danmakuText)
                            .textFieldStyle(.plain)
                            .font(.subheadline)
                            .foregroundStyle(palette.inkPrimary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                        Button {
                            let content = danmakuText
                            let time = engine.currentTime
                            isSendingDanmaku = true
                            danmakuService.isEnabled = true
                            Task {
                                let res = await danmakuService.sendDanmaku(
                                    seriesTitle: book.title,
                                    episodeIndex: episodeIndex,
                                    timeSec: time,
                                    text: content,
                                    colorHex: selectedDanmakuHex
                                )
                                isSendingDanmaku = false
                                if !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    danmakuText = ""
                                }
                                onToast(res.message)
                            }
                        } label: {
                            Text(isSendingDanmaku ? "发送中" : "发送")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 16)
                                .frame(minHeight: 44)
                        }
                        .disabled(isSendingDanmaku || danmakuText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                    }
                }
                .padding(14)
                .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                if let err = danmakuService.lastError {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(palette.inkMuted)
                }

                if items.isEmpty {
                    Text("本集暂无云端弹幕，来抢发第一条时间轴弹幕吧。")
                        .font(.caption)
                        .foregroundStyle(palette.inkMuted)
                        .padding(.horizontal, 4)
                } else {
                    ForEach(items) { item in
                        Button {
                            engine.seek(to: item.timeSec, accurate: true)
                            dismiss()
                        } label: {
                            HStack(spacing: 10) {
                                Text(VideoPlayerView.formatClock(item.timeSec))
                                    .font(.caption.monospacedDigit().weight(.bold))
                                    .foregroundStyle(palette.accent)
                                    .frame(width: 44, alignment: .leading)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.text)
                                        .font(.subheadline)
                                        .foregroundStyle(palette.inkPrimary)
                                        .multilineTextAlignment(.leading)
                                    Text(item.authorName)
                                        .font(.caption2)
                                        .foregroundStyle(palette.inkMuted)
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(16)
        }
    }

    private func saveMarkerToStudyNote(_ marker: VideoHighlightMarker) {
        let clock = VideoPlayerView.formatClock(marker.timeSeconds)
        let excerpt = "【短剧高能打点 · \(clock) · \(marker.label)】"
        let content = marker.note.isEmpty
            ? "\(book.title) · \(episodeTitle) @ \(clock)（\(marker.label)）"
            : "\(marker.note)\n— \(episodeTitle) @ \(clock)"
        let note = LocalReaderNote(
            bookID: book.id,
            chapterIndex: episodeIndex,
            paragraphIndex: -1,
            paragraphExcerpt: excerpt,
            content: content,
            highlightColorHex: HighlightInkColor.cinnabar.rawValue,
            bookTitle: book.title,
            chapterTitle: episodeTitle
        )
        modelContext.insert(note)
        try? modelContext.save()
        onToast("已收入书房笔记")
    }
}
