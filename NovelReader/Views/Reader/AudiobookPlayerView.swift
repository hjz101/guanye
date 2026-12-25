import AVKit
import SwiftData
import SwiftUI

/// Immutable value snapshot captured when the audiobook directory is opened.
///
/// Playback time changes every 250 ms and `Chapter` is a SwiftData `@Model`.
/// Flattening chapters into pure value `ChapterEntry` items avoids both live
/// player invalidations and per-row SwiftData faulting while scrolling.
struct AudiobookTOCSnapshot: Identifiable {
    let id = UUID()
    let entries: [ReaderTOCView.ChapterEntry]
    let currentChapterIndex: Int
    let isAudioStreamMode: Bool
    let cachedEpisodeIndices: Set<Int>
    let cachedIndicesOverride: Set<Int>

    init(
        chapters: [Chapter],
        currentChapterIndex: Int,
        cachedEpisodeIndices: Set<Int>,
        isAudioStreamMode: Bool = true,
        isLocalAudio: Bool = false
    ) {
        self.currentChapterIndex = currentChapterIndex
        self.isAudioStreamMode = isAudioStreamMode
        self.cachedEpisodeIndices = cachedEpisodeIndices
        var overrides = Set<Int>()
        var builtEntries: [ReaderTOCView.ChapterEntry] = []
        builtEntries.reserveCapacity(chapters.count)
        for (position, chapter) in chapters.enumerated() {
            let isCached: Bool
            if isAudioStreamMode {
                let cachedByEpisode = cachedEpisodeIndices.contains(chapter.index)
                if cachedByEpisode { overrides.insert(position) }
                isCached = isLocalAudio || cachedByEpisode
            } else {
                isCached = chapter.isCached
            }
            builtEntries.append(
                ReaderTOCView.ChapterEntry(
                    position: position,
                    title: chapter.title,
                    isCached: isCached
                )
            )
        }
        self.cachedIndicesOverride = overrides
        self.entries = builtEntries
    }
}

/// Full-screen fused audiobook player combining:
/// - Default Cover Studio mode (Style 1): 3D Hardcover showcase + ambient study glow + live spoken excerpt
/// - Switchable Literary Desk mode (Style 2): synced scrolling chapter transcript with tap-any-paragraph jump
struct AudiobookPlayerView: View {
    enum StageMode: String, CaseIterable {
        case cover = "书封"
        case transcript = "文稿"
    }

    enum AudioStreamPage: String, CaseIterable, Hashable {
        case cover = "封面"
        case comments = "评论"
    }

    @Environment(\.colorScheme) var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(ThemeManager.self) var themeManager
    @Environment(TTSPlayer.self) var player
    @Environment(\.appPrivacyLocked) var appPrivacyLocked

    /// Optional callback invoked when the user taps "看原文" (e.g., open ReaderView from Bookshelf,
    /// or simply return to the underlying ReaderView when already reading).
    var onReadOriginal: (() -> Void)? = nil

    @State var stageMode: StageMode = .cover
    @State var audioPage: AudioStreamPage = .cover
    @State var showSpeedSheet = false
    @State var showVoiceSheet = false
    @State var audiobookTOCSnapshot: AudiobookTOCSnapshot?
    @State var showAudioEnhancementsSheet = false
    @State var showAudioNotesSheet = false
    @State var showAmbientSheet = false
    @State var showTheaterOfflineSheet = false
    @State var showCommuteMode = false
    @State var draftNoteText = ""
    @State var showSourceSwitch = false
    @State var showParsingLogs = false
    @State var showPreviewShelfPrompt = false
    @State var uiBridge = LegadoUIBridge.shared
    @State private var containerWidth: CGFloat = 390

    private var isWideDualColumn: Bool {
        AdaptiveLayoutMetrics.isBookDetailTwoColumn(width: containerWidth)
    }

    @Namespace private var modeNamespace

    init(showAudioNotes: Bool = false, onReadOriginal: (() -> Void)? = nil) {
        self.onReadOriginal = onReadOriginal
        _showAudioNotesSheet = State(initialValue: showAudioNotes)
    }

    var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        AnyView(audiobookStageCanvas)
        .sheet(isPresented: $showSpeedSheet) {
            speedPickerSheet
                .presentationDetents([.height(290)])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(26)
        }
        .sheet(isPresented: $showVoiceSheet) {
            TTSEngineConfigView(isSheet: true)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(26)
        }
        .sheet(isPresented: $showTheaterOfflineSheet) {
            TTSTheaterAndOfflineSheet(player: player)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(26)
        }
        .fullScreenCover(isPresented: $showCommuteMode) {
            TTSCommuteModeView(
                bookTitle: player.currentBookTitle,
                chapterTitle: player.currentChapterTitle,
                onAddBookmark: {
                    if let book = player.activeBook {
                        let bm = Bookmark(
                            chapterIndex: player.currentChapterIndex,
                            chapterTitle: player.currentChapterTitle,
                            charOffset: 0,
                            excerpt: player.currentExcerpt.isEmpty ? "听书盲操书签" : player.currentExcerpt
                        )
                        book.bookmarks.append(bm)
                        try? modelContext.save()
                    }
                }
            )
        }
        .sheet(item: $audiobookTOCSnapshot) { snapshot in
            ReaderTOCView(
                entries: snapshot.entries,
                currentChapterIndex: snapshot.currentChapterIndex,
                isAudioBook: snapshot.isAudioStreamMode,
                lightweightChapterRows: true
            ) { targetIndex in
                audiobookTOCSnapshot = nil
                player.jumpToChapter(at: targetIndex)
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(28)
        }
        .sheet(isPresented: $showAudioEnhancementsSheet) {
            audioEnhancementsSheet
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(26)
        }
        .sheet(isPresented: $showAmbientSheet) {
            let activePackID = themeManager.effectiveReaderPack(for: colorScheme).id
            AmbientSoundSubpageView(
                palette: palette,
                activeThemePackID: activePackID,
                showNavigationChrome: true,
                onDismiss: { showAmbientSheet = false }
            )
        }
        .sheet(isPresented: $showAudioNotesSheet) {
            audioNotesSheet
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(26)
        }
        .sheet(isPresented: $showSourceSwitch) {
            if let book = player.activeBook {
                SourceSwitchSheet(book: book, currentChapterTitle: player.currentChapterTitle, preserveAudio: true,
                                  onSourceSwitching: { player.prepareForAudioSourceSwitch() },
                                  onSourceSwitched: { player.reloadAudioAfterSourceSwitch() })
            }
        }
        .sheet(isPresented: $showParsingLogs) {
            parsingLogsSheet.presentationDetents([.medium, .large])
        }
        .alert("是否加入书架？", isPresented: $showPreviewShelfPrompt) {
            Button("加入书架") {
                if let book = player.activeBook {
                    player.previewAutoAdd.stop(clearAccumulatedFor: book.id)
                    BookshelfPreviewCoordinator.promoteToBookshelf(book, in: modelContext)
                }
                dismiss()
            }
            Button("不加入并退出", role: .destructive) {
                if let book = player.activeBook {
                    player.previewAutoAdd.stop(clearAccumulatedFor: book.id)
                    BookshelfPreviewCoordinator.discardPreviewBook(
                        book,
                        in: modelContext,
                        ttsPlayer: player,
                        themeManager: themeManager
                    )
                }
                dismiss()
            }
            Button("继续收听", role: .cancel) {}
        } message: {
            Text("是否将《\(player.activeBook?.title ?? "")》加入书架，保留当前听书进度？")
        }
    }

    private var audiobookStageCanvas: some View {
        ZStack {
            StudyCanvasBackgroundView(palette: palette)
                .ignoresSafeArea()

            if stageMode == .cover {
                RadialGradient(
                    colors: [
                        palette.accent.opacity(colorScheme == .dark ? 0.24 : 0.13),
                        palette.accent.opacity(colorScheme == .dark ? 0.10 : 0.05),
                        Color.clear
                    ],
                    center: UnitPoint(x: 0.5, y: 0.28),
                    startRadius: 20,
                    endRadius: 320
                )
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .transition(.opacity)
            }

            if player.isAudioStreamMode {
                TabView(selection: $audioPage) {
                    VStack(spacing: 0) {
                        AnyView(topBar)
                        if let err = player.errorMessage {
                            AnyView(errorBanner(err))
                                .transition(.move(edge: .top).combined(with: .opacity))
                        } else if let notice = player.statusNotice {
                            AnyView(noticeBanner(notice))
                                .transition(.move(edge: .top).combined(with: .opacity))
                        }
                        if isWideDualColumn {
                            HStack(spacing: 24) {
                                VStack(spacing: 0) {
                                    AnyView(coverStudioStage)
                                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    AnyView(bottomConsole)
                                }
                                .frame(maxWidth: 440)

                                AnyView(audiobookQuickEpisodesPane)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                            .adaptiveCenteredContent(maxWidth: 1080)
                            .padding(.horizontal, 20)
                        } else {
                            AnyView(coverStudioStage)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                            AnyView(bottomConsole)
                        }
                    }
                    .animation(AppMotion.snappy, value: player.errorMessage)
                    .animation(AppMotion.snappy, value: player.statusNotice)
                    .tag(AudioStreamPage.cover)

                    if let book = player.activeBook {
                        let currentChapterURL: String? = player.chapters.indices.contains(player.currentChapterIndex)
                            ? player.chapters[player.currentChapterIndex].url
                            : nil
                        AudiobookCommentsSheet(
                            bookTitle: book.title,
                            episodeTitle: player.currentChapterTitle,
                            bookURL: book.bookURL,
                            tocURL: book.tocURL,
                            chapterURL: currentChapterURL,
                            sourceIdentifier: book.sourceIdentifier,
                            isActivePage: audioPage == .comments,
                            onBackToCover: {
                                withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                                    audioPage = .cover
                                }
                            }
                        )
                        .tag(AudioStreamPage.comments)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .animation(.spring(response: 0.34, dampingFraction: 0.86), value: audioPage)
            } else {
                VStack(spacing: 0) {
                    AnyView(topBar)
                    if let err = player.errorMessage {
                        AnyView(errorBanner(err))
                            .transition(.move(edge: .top).combined(with: .opacity))
                    } else if let notice = player.statusNotice {
                        AnyView(noticeBanner(notice))
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    if isWideDualColumn {
                        HStack(spacing: 24) {
                            VStack(spacing: 0) {
                                AnyView(coverStudioStage)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                AnyView(bottomConsole)
                            }
                            .frame(maxWidth: 440)

                            AnyView(transcriptDeskStage)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .studyCard(palette, cornerRadius: 24)
                                .padding(.vertical, 12)
                        }
                        .adaptiveCenteredContent(maxWidth: 1120)
                        .padding(.horizontal, 20)
                    } else {
                        Group {
                            if stageMode == .cover {
                                AnyView(coverStudioStage)
                                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
                            } else {
                                AnyView(transcriptDeskStage)
                                    .transition(.opacity)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        AnyView(bottomConsole)
                    }
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            if newWidth > 0, abs(containerWidth - newWidth) > 2 {
                containerWidth = newWidth
            }
        }
        .background {
            audiobookKeyboardShortcuts
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: stageMode)
    }

    private var audiobookQuickEpisodesPane: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("剧集目录")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text("共 \(player.chapters.count) 集")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(palette.inkMuted)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)

            Divider().opacity(0.25)

            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(Array(player.chapters.enumerated()), id: \.offset) { idx, ch in
                        let isCurrent = idx == player.currentChapterIndex
                        Button {
                            player.jumpToChapter(at: idx)
                        } label: {
                            HStack(spacing: 10) {
                                Text("\(idx + 1)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(isCurrent ? palette.accent : palette.inkMuted)
                                    .frame(width: 34, alignment: .trailing)
                                Text(ch.title)
                                    .font(.subheadline.weight(isCurrent ? .semibold : .regular))
                                    .foregroundStyle(isCurrent ? palette.accent : palette.inkPrimary)
                                    .lineLimit(1)
                                Spacer()
                                if isCurrent {
                                    Image(systemName: "waveform")
                                        .font(.caption)
                                        .foregroundStyle(palette.accent)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .frame(minHeight: 44)
                            .background(
                                isCurrent ? palette.accent.opacity(0.12) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                        .ipadHoverHighlight()
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 16)
            }
        }
        .studyCard(palette, cornerRadius: 24)
        .padding(.vertical, 12)
    }

    private var audiobookKeyboardShortcuts: some View {
        Group {
            Button("播放或暂停") { player.togglePlayPause() }
                .keyboardShortcut(.space, modifiers: [])
            Button("快退或上一段") {
                if player.isAudioStreamMode {
                    player.skipAudio(by: -15)
                } else {
                    player.previousParagraph()
                }
            }
            .keyboardShortcut(.leftArrow, modifiers: [])
            Button("快进或下一段") {
                if player.isAudioStreamMode {
                    player.skipAudio(by: 15)
                } else {
                    player.nextParagraph()
                }
            }
            .keyboardShortcut(.rightArrow, modifiers: [])
            Button("退出听书") {
                if let book = player.activeBook, !book.isInBookshelf {
                    showPreviewShelfPrompt = true
                } else {
                    dismiss()
                }
            }
            .keyboardShortcut(.escape, modifiers: [])
        }
        .opacity(0.001)
        .frame(width: 1, height: 1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: - Top Bar (Clean 3-Control Liquid Glass Layout)

    private var topBar: some View {
        HStack(spacing: 12) {
            LiquidGlassIconOrb(palette: palette) {
                if let book = player.activeBook, !book.isInBookshelf {
                    showPreviewShelfPrompt = true
                } else {
                    dismiss()
                }
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.inkPrimary)
            }
            .accessibilityLabel("收起到迷你播放器")

            Spacer()

            if player.isAudioStreamMode {
                // Sleek 2-Page Pill: 封面 <-> 评论 (tap or swipe horizontally)
                HStack(spacing: 2) {
                    ForEach(AudioStreamPage.allCases, id: \.self) { page in
                        let isSelected = (audioPage == page)
                        Button {
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                                audioPage = page
                            }
                        } label: {
                            Text(page.rawValue)
                                .font(.subheadline.weight(isSelected ? .semibold : .medium))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .foregroundStyle(isSelected ? palette.inkPrimary : palette.inkSecondary)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 6.5)
                                .background {
                                    if isSelected {
                                        Capsule()
                                            .fill(palette.cardSurface.opacity(0.92))
                                            .shadow(color: palette.shelfShadow.opacity(0.55), radius: 4, y: 2)
                                            .matchedGeometryEffect(id: "audioPagePill", in: modeNamespace)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .liquidGlassSurface(palette, in: Capsule(), interactive: true)

                Spacer()

                // Consolidated Level-2 Action Menu Orb (Notes, Enhancements & AirPlay, Source Switch, Logs)
                Menu {
                    Button {
                        showCommuteMode = true
                    } label: {
                        Label("盲操 / 车载大字模式", systemImage: "car.fill")
                    }

                    Button {
                        showAudioNotesSheet = true
                    } label: {
                        let count = player.currentBookAudioNotes.count
                        Label(count > 0 ? "声音时间点笔记（\(count)）" : "声音时间点笔记", systemImage: "bookmark.fill")
                    }

                    Button {
                        showAudioEnhancementsSheet = true
                    } label: {
                        Label("跳过 · 增强与输出", systemImage: "slider.horizontal.3")
                    }

                    if canSwitchAudioSource {
                        Divider()
                        Button {
                            showSourceSwitch = true
                        } label: {
                            Label("切换有声书源", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .disabled(player.isPrivacyLocked || appPrivacyLocked)
                    }

                    if !uiBridge.recentLogs.isEmpty {
                        Button {
                            showParsingLogs = true
                        } label: {
                            Label("最近解析日志", systemImage: "text.magnifyingglass")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                        .liquidGlassSurface(palette, in: Circle(), interactive: true)
                }
                .accessibilityLabel("更多听书操作")
            } else {
                // Segmented Pill: Style 1 (书封) <-> Style 2 (文稿)
                HStack(spacing: 2) {
                    ForEach(StageMode.allCases, id: \.self) { mode in
                        let isSelected = (stageMode == mode)
                        Button {
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                                stageMode = mode
                            }
                        } label: {
                            Text(mode.rawValue)
                                .font(.subheadline.weight(isSelected ? .semibold : .medium))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .foregroundStyle(isSelected ? palette.inkPrimary : palette.inkSecondary)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 6.5)
                                .background {
                                    if isSelected {
                                        Capsule()
                                            .fill(palette.cardSurface)
                                            .shadow(color: palette.shelfShadow.opacity(0.6), radius: 4, y: 2)
                                            .matchedGeometryEffect(id: "stageModePill", in: modeNamespace)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .liquidGlassSurface(palette, in: Capsule(), interactive: true)

                Spacer()

                // Consolidated Level-2 Action Menu Orb (symmetric with left dismiss orb)
                let theaterActive = TTSMultiCharacterCastStore.shared.isEnabled
                Menu {
                    Button {
                        if let onReadOriginal {
                            onReadOriginal()
                        } else {
                            dismiss()
                        }
                    } label: {
                        Label("回到原文阅读", systemImage: "book.pages")
                    }

                    Divider()

                    Button {
                        _ = player.captureAudioExcerpt(into: modelContext)
                    } label: {
                        Label("有声摘录（原声 + 原文）", systemImage: "waveform.badge.plus")
                    }

                    Button {
                        showCommuteMode = true
                    } label: {
                        Label("盲操 / 车载大字模式", systemImage: "car.fill")
                    }

                    Button {
                        showTheaterOfflineSheet = true
                    } label: {
                        Label(
                            theaterActive ? "多角色剧场与离线合成（已开启）" : "多角色剧场与离线合成",
                            systemImage: "theatermasks"
                        )
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .frame(width: 44, height: 44)
                        .overlay(alignment: .topTrailing) {
                            if theaterActive {
                                Circle()
                                    .fill(palette.accent)
                                    .frame(width: 6, height: 6)
                                    .padding(9)
                            }
                        }
                        .contentShape(Circle())
                        .liquidGlassSurface(palette, in: Circle(), interactive: true)
                }
                .accessibilityLabel("更多听书操作")
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 10)
        .padding(.bottom, 6)
    }

    private func noticeBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle.fill")
                .font(.caption)
                .foregroundStyle(palette.accent)
            Text(message)
                .font(.caption2)
                .foregroundStyle(palette.inkSecondary)
                .lineLimit(2)
            Spacer()
            Button {
                player.statusNotice = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.inkMuted)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .studyCard(palette, cornerRadius: 12)
        .padding(.horizontal, 20)
        .padding(.bottom, 6)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(palette.accent)
            Text(message)
                .font(.caption)
                .foregroundStyle(palette.inkPrimary)
                .lineLimit(2)
            Spacer()
            if canSwitchAudioSource {
                Button("换源") { showSourceSwitch = true }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .disabled(player.isPrivacyLocked || appPrivacyLocked)
            }
            if !uiBridge.recentLogs.isEmpty {
                Button { showParsingLogs = true } label: {
                    Image(systemName: "text.magnifyingglass").foregroundStyle(palette.accent)
                }
                .accessibilityLabel("最近解析日志")
            }
            Button("重试") {
                player.retryCurrentChapter()
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(palette.accent)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .studyCard(palette, cornerRadius: 14)
        .padding(.horizontal, 20)
        .padding(.bottom, 6)
    }
}

/// Native iOS AirPlay / Bluetooth / Speaker audio output route switcher (`AVRoutePickerView`).
struct AirPlayRoutePickerButton: UIViewRepresentable {
    let tintColor: UIColor
    let activeTintColor: UIColor

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = false
        picker.tintColor = tintColor
        picker.activeTintColor = activeTintColor
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = tintColor
        uiView.activeTintColor = activeTintColor
    }
}
