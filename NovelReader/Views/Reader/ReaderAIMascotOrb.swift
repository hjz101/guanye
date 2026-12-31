import PhotosUI
import SwiftData
import SwiftUI
import UIKit

/// Renders the active AI companion cartoon mascot respecting:
/// 1) `.aiMascotAvatar` custom image override in the active theme pack (if any),
/// 2) user-uploaded custom avatar image,
/// 3) selected built-in cartoon mascot asset (`AIMascotInkFox`, `AIMascotPageOwl`, `AIMascotBambooSprite`, `AIMascotStarlightSprite`).
struct AIMascotAvatarView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    var size: CGFloat = 44
    var explicitPreset: AICompanionMascotPreset? = nil

    @State private var mascotStore = AICompanionMascotStore.shared
    @State private var themeImage: UIImage?
    @State private var loadedThemeKey: String = ""

    private var themeOverrideImageName: String? {
        guard explicitPreset == nil else { return nil }
        let pack = themeManager.effectivePack(for: colorScheme)
        guard let ov = ThemeIconSlot.aiMascotAvatar.resolvedOverride(in: pack) else { return nil }
        let name = ov.resolvedImageFilename(isDark: colorScheme == .dark, isSelected: false)
        return (name?.isEmpty == false) ? name : nil
    }

    var body: some View {
        let resolvedThemeName = themeOverrideImageName
        let cachedThemeImg: UIImage? = {
            guard let resolvedThemeName else { return nil }
            if loadedThemeKey == resolvedThemeName, let themeImage { return themeImage }
            return themeManager.assetStore.cachedThumbnail(named: resolvedThemeName, maxPixelSize: 160)
        }()

        Group {
            if let preset = explicitPreset {
                Image(preset.assetName)
                    .resizable()
                    .scaledToFit()
            } else if let cachedThemeImg {
                Image(uiImage: cachedThemeImg)
                    .resizable()
                    .scaledToFit()
            } else if mascotStore.useCustomImage, let custom = mascotStore.customImage {
                Image(uiImage: custom)
                    .resizable()
                    .scaledToFill()
                    .clipShape(Circle())
            } else {
                Image(mascotStore.selectedPreset.assetName)
                    .resizable()
                    .scaledToFit()
            }
        }
        .frame(width: size, height: size)
        .id("\(mascotStore.selectedPreset.rawValue)-\(mascotStore.useCustomImage)-\(mascotStore.imageRevision)-\(explicitPreset?.rawValue ?? "")")
        .task(id: resolvedThemeName ?? "") {
            guard let resolvedThemeName else {
                loadedThemeKey = ""
                themeImage = nil
                return
            }
            if let hit = themeManager.assetStore.cachedThumbnail(named: resolvedThemeName, maxPixelSize: 160) {
                loadedThemeKey = resolvedThemeName
                themeImage = hit
                return
            }
            let decoded = await ThemeAssetImagePipeline.shared.thumbnail(
                named: resolvedThemeName,
                maxPixelSize: 160,
                from: themeManager.assetStore
            )
            if !Task.isCancelled {
                loadedThemeKey = resolvedThemeName
                themeImage = decoded
            }
        }
    }
}

/// Unified floating reader assistant host merging the cartoon AI companion mascot and the TTS floating capsule
/// into ONE single morphing Liquid Glass surface (so the reader never shows two competing floating orbs):
/// - Idle/reading: 52pt cartoon mascot orb (tap = collect all chapters since last watermark, auto-docks half-peeking after 3.2s).
/// - TTS active: smoothly expands in place into a compact Liquid Glass capsule (Mascot collect + Play/Pause + Expand Player + Stop).
/// - Butler alerts: gently pops up eye-rest or late-night reminder bubbles above the mascot without blocking reading.
struct ReaderAIMascotOrbHostView: View {
    @Environment(\.modelContext) private var modelContext

    let book: Book
    let currentChapterIndex: Int
    let currentChapterTitle: String
    let currentChapterParagraphs: [String]
    let currentChapterReadTextProvider: () -> String
    let palette: AppSkinPalette
    let hidden: Bool
    let ttsPlayer: TTSPlayer
    let onStartTTS: () -> Void
    let onExpandFullAudioPlayer: () -> Void
    let onCloseTTS: () -> Void
    let onOpenCompanion: () -> Void
    let onSimulatedCommentsUpdated: () -> Void
    let onJumpToChapter: (Int) -> Void

    @State private var mascotStore = AICompanionMascotStore.shared
    @State private var collector = AICompanionAutoCollector.shared
    @State private var memoryStore = AICompanionMemoryStore.shared
    @State private var butler = AICompanionButlerStore.shared

    @AppStorage("reader.aiMascot.isLeadingEdge") private var isLeadingEdge: Bool = false
    @AppStorage("reader.aiMascot.yRatio") private var yRatio: Double = 0.78

    @GestureState private var dragState: CGSize? = nil
    @State private var isDockedHalfHidden = true
    @State private var idleDockTask: Task<Void, Never>?
    @State private var autoDismissToastTask: Task<Void, Never>?
    @State private var sessionStartedAt = Date()
    @State private var activeReminder: ReaderButlerReminder? = nil
    @State private var echoedClue: ForeshadowingClue? = nil
    @State private var shownEchoChapters: Set<Int> = []
    @State private var chapterDwellTask: Task<Void, Never>? = nil
    @State private var verifiedReadChapters: Set<Int> = []
    @State private var lastSilentAutoCollectTarget: Int = -1
    @State private var showPickerSheet = false
    @State private var showArchiveSheet = false

    private let orbDiameter: CGFloat = 52
    private let unifiedCapsuleWidth: CGFloat = 186
    private let unifiedCapsuleHeight: CGFloat = 48

    private var isDragging: Bool { dragState != nil }
    private var dragTranslation: CGSize { dragState ?? .zero }

    private var hasVisibleStatusBubble: Bool {
        status.phase != .idle && !status.isSilent
    }

    private var isBlockedFromDocking: Bool {
        hasVisibleStatusBubble || activeReminder != nil || echoedClue != nil
    }

    private var isMergedTTSCapsule: Bool {
        ttsPlayer.isActive
    }

    private var isExpandedTTSCapsule: Bool {
        isMergedTTSCapsule && !isDockedHalfHidden
    }

    private var itemSize: CGSize {
        isExpandedTTSCapsule
            ? CGSize(width: unifiedCapsuleWidth, height: unifiedCapsuleHeight)
            : CGSize(width: orbDiameter, height: orbDiameter)
    }

    private var status: AICompanionBookCollectionStatus {
        collector.status(for: book.id)
    }

    private var uncollectedCount: Int {
        _ = memoryStore.revision
        guard let range = memoryStore.pendingCollectionRange(for: book.id, throughChapterIndex: currentChapterIndex) else {
            return 0
        }
        return range.count
    }

    private var shouldShowHost: Bool {
        (mascotStore.showInReader || ttsPlayer.isActive) && !hidden
    }

    var body: some View {
        Group {
            if shouldShowHost {
                GeometryReader { proxy in
                    let restPoint = surfaceCenter(in: proxy.size, isLeadingEdge: isLeadingEdge, yRatio: CGFloat(yRatio))
                    let activePoint: CGPoint = {
                        if isDragging {
                            return clampedPoint(
                                CGPoint(x: restPoint.x + dragTranslation.width, y: restPoint.y + dragTranslation.height),
                                in: proxy.size
                            )
                        }
                        let shouldPeek = isDockedHalfHidden && !isBlockedFromDocking
                        let peekOffset: CGFloat = shouldPeek ? (isLeadingEdge ? -18 : 18) : 0
                        return CGPoint(x: restPoint.x + peekOffset, y: restPoint.y)
                    }()

                    ZStack {
                        if hasVisibleStatusBubble {
                            statusBubble(at: activePoint, canvasSize: proxy.size)
                                .transition(.scale(scale: 0.92).combined(with: .opacity))
                        } else if let reminder = activeReminder {
                            reminderBubble(reminder, at: activePoint, canvasSize: proxy.size)
                                .transition(.scale(scale: 0.92).combined(with: .opacity))
                        } else if let clue = echoedClue {
                            foreshadowingEchoBubble(clue, at: activePoint, canvasSize: proxy.size)
                                .transition(.scale(scale: 0.92).combined(with: .opacity))
                        }

                        Group {
                            if isExpandedTTSCapsule {
                                mergedTTSMascotCapsule
                                    .transition(.scale(scale: 0.9).combined(with: .opacity))
                            } else if isMergedTTSCapsule {
                                dockedTTSMascotOrb
                                    .transition(.scale(scale: 0.9).combined(with: .opacity))
                            } else {
                                mascotOrbButton
                                    .transition(.scale(scale: 0.9).combined(with: .opacity))
                            }
                        }
                        .position(activePoint)
                        .simultaneousGesture(
                            DragGesture(minimumDistance: 10)
                                .updating($dragState) { value, state, _ in
                                    state = value.translation
                                }
                                .onChanged { _ in
                                    cancelIdleDock()
                                    if isDockedHalfHidden {
                                        isDockedHalfHidden = false
                                    }
                                }
                                .onEnded { value in
                                    let predicted = CGPoint(
                                        x: restPoint.x + value.predictedEndTranslation.width * 0.35 + value.translation.width * 0.65,
                                        y: restPoint.y + value.translation.height
                                    )
                                    let snapped = snappedEdgeAndRatio(for: predicted, in: proxy.size)
                                    let swipedIntoEdge = (snapped.isLeadingEdge && value.translation.width < -24)
                                        || (!snapped.isLeadingEdge && value.translation.width > 24)
                                    withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
                                        isLeadingEdge = snapped.isLeadingEdge
                                        yRatio = Double(snapped.yRatio)
                                        if swipedIntoEdge && !isBlockedFromDocking {
                                            isDockedHalfHidden = true
                                        }
                                    }
                                    if !isDockedHalfHidden {
                                        scheduleIdleDock()
                                    }
                                }
                        )
                    }
                    .animation(.spring(response: 0.32, dampingFraction: 0.82), value: isDockedHalfHidden)
                    .animation(.spring(response: 0.34, dampingFraction: 0.84), value: isMergedTTSCapsule)
                    .animation(.easeInOut(duration: 0.2), value: status.phase)
                    .animation(.easeInOut(duration: 0.2), value: activeReminder?.id)
                    .animation(.easeInOut(duration: 0.2), value: echoedClue?.id)
                }
                .transition(.scale(scale: 0.85).combined(with: .opacity))
            }
        }
        .animation(AppMotion.snappy, value: shouldShowHost)
        .onAppear {
            sessionStartedAt = Date()
            butler.resetSessionEyeRestCounter()
            scheduleIdleDock()
            scheduleChapterDwellVerification(for: currentChapterIndex)
            evaluateForeshadowingEcho(for: currentChapterIndex)
        }
        .onChange(of: currentChapterIndex) { _, newChapter in
            echoedClue = nil
            scheduleChapterDwellVerification(for: newChapter)
            evaluateForeshadowingEcho(for: newChapter)
        }
        .onChange(of: currentChapterParagraphs.count) { _, _ in
            evaluateForeshadowingEcho(for: currentChapterIndex)
        }
        .onDisappear {
            idleDockTask?.cancel()
            autoDismissToastTask?.cancel()
            chapterDwellTask?.cancel()
            GuanyeLiveActivityManager.shared.end(kind: .eyeRest)
            triggerSilentAutoCollectIfEligible(onExit: true)
        }
        .task {
            // Lightweight 60s butler poll for continuous eye-rest & late-night gentle reminders + Live Activity countdown.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled else { break }
                let continuousMins = Int(Date().timeIntervalSince(sessionStartedAt) / 60)
                if butler.restReminderEnabled && continuousMins >= 5 {
                    let target = max(15, butler.continuousReadingMinutes)
                    let remaining = max(0, target - (continuousMins % target))
                    let progress = Double(continuousMins % target) / Double(target)
                    GuanyeLiveActivityManager.shared.startOrUpdate(
                        kind: .eyeRest,
                        title: "\(mascotStore.activeDisplayName) · 护眼伴读",
                        subtitle: "《\(book.title)》已连读 \(continuousMins) 分钟",
                        progress: progress,
                        statusBadge: "剩\(remaining)分"
                    )
                }
                if !hidden && status.phase == .idle && activeReminder == nil {
                    if let reminder = butler.evaluateReminder(continuousMinutes: continuousMins) {
                        cancelIdleDock()
                        isDockedHalfHidden = false
                        activeReminder = reminder
                    }
                }
            }
        }
        .onChange(of: hidden) { _, isNowHidden in
            if !isNowHidden {
                evaluateForeshadowingEcho(for: currentChapterIndex)
                if !isDockedHalfHidden {
                    scheduleIdleDock()
                }
            }
        }
        .onChange(of: ttsPlayer.isActive) { _, active in
            if active {
                cancelIdleDock()
                withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                    isDockedHalfHidden = false
                }
                scheduleIdleDock()
            } else {
                scheduleIdleDock()
            }
        }
        .onChange(of: status.phase) { _, newPhase in
            autoDismissToastTask?.cancel()
            guard !status.isSilent else {
                if !isDockedHalfHidden { scheduleIdleDock() }
                return
            }
            switch newPhase {
            case .collecting:
                cancelIdleDock()
                isDockedHalfHidden = false
                activeReminder = nil
            case .completed, .upToDate, .failed:
                cancelIdleDock()
                isDockedHalfHidden = false
                autoDismissToastTask = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(5.5))
                    guard !Task.isCancelled else { return }
                    collector.dismissFeedback(bookID: book.id)
                    scheduleIdleDock()
                }
            case .idle:
                scheduleIdleDock()
            }
        }
        .sheet(isPresented: $showPickerSheet) {
            AIMascotPickerSheet(palette: palette)
        }
        .sheet(isPresented: $showArchiveSheet) {
            NavigationStack {
                BookAIArchiveDetailView(
                    book: book,
                    palette: palette,
                    onOpenCompanion: {
                        showArchiveSheet = false
                        onOpenCompanion()
                    },
                    onJumpToChapter: { chapterIdx in
                        showArchiveSheet = false
                        onJumpToChapter(chapterIdx)
                    }
                )
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("完成") { showArchiveSheet = false }
                            .foregroundStyle(palette.accent)
                    }
                }
            }
        }
    }

    private var dockedTTSMascotOrb: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            cancelIdleDock()
            withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                isDockedHalfHidden = false
            }
            scheduleIdleDock()
        } label: {
            ZStack {
                Circle()
                    .fill(palette.cardSurface.opacity(palette.isDarkAppearance ? 0.58 : 0.76))
                    .frame(width: orbDiameter, height: orbDiameter)
                    .liquidGlassSurface(palette, in: Circle(), interactive: true)
                    .overlay {
                        Circle()
                            .stroke(
                                palette.accent.opacity(ttsPlayer.isPlaying ? 0.82 : 0.38),
                                lineWidth: ttsPlayer.isPlaying ? 2.0 : 1.2
                            )
                            .frame(width: orbDiameter + 1, height: orbDiameter + 1)
                    }

                if mascotStore.showInReader {
                    AIMascotAvatarView(size: 38)
                } else {
                    Image(systemName: ttsPlayer.isPlaying ? "waveform" : "headphones")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(palette.accent)
                }

                Image(systemName: ttsPlayer.isPlaying ? "waveform" : "pause.fill")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(palette.primaryButtonFg)
                    .frame(width: 18, height: 18)
                    .background(palette.accent, in: Circle())
                    .offset(x: isLeadingEdge ? 17 : -17, y: 17)
            }
            .frame(width: orbDiameter, height: orbDiameter)
            .opacity(0.68)
            .shadow(color: palette.shelfShadow.opacity(0.18), radius: 8, y: 3)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .contextMenu { mascotContextMenuItems }
        .accessibilityLabel("听书悬浮窗已贴边，点击展开控制栏")
    }

    private var mergedTTSMascotCapsule: some View {
        HStack(spacing: 0) {
            if isLeadingEdge {
                tuckCapsuleEdgeButton
            }
            // Left: Mascot avatar (tap = collect AI data, long-press = companion menu) or audio icon if mascot hidden
            if mascotStore.showInReader {
                Button {
                    handlePrimaryTap()
                } label: {
                    ZStack {
                        AIMascotAvatarView(size: 32)
                            .scaleEffect(status.isRunning ? 0.92 : 1.0)
                        if status.isRunning {
                            ProgressView()
                                .controlSize(.mini)
                                .tint(palette.accent)
                        } else if ttsPlayer.isPlaying {
                            Circle()
                                .stroke(palette.accent.opacity(0.65), lineWidth: 1.5)
                                .frame(width: 34, height: 34)
                        }
                    }
                    .frame(width: 44, height: unifiedCapsuleHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu { mascotContextMenuItems }
                .accessibilityLabel("伴读精灵，单击收集本章 AI 数据，长按打开更多")
            } else {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onExpandFullAudioPlayer()
                } label: {
                    Image(systemName: ttsPlayer.isAudioStreamMode ? "headphones" : "book.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(ttsPlayer.isPlaying ? palette.accent : palette.inkPrimary)
                        .frame(width: 44, height: unifiedCapsuleHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            // Center: Play / Pause
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                ttsPlayer.togglePlayPause()
                scheduleIdleDock()
            } label: {
                Group {
                    if ttsPlayer.isLoadingChapter {
                        ProgressView().controlSize(.mini).tint(palette.accent)
                    } else {
                        Image(systemName: ttsPlayer.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(palette.accent)
                    }
                }
                .frame(width: 40, height: unifiedCapsuleHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(ttsPlayer.isPlaying ? "暂停听书" : "继续听书")

            // Right-1: Expand full TTS player
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onExpandFullAudioPlayer()
            } label: {
                Image(systemName: "waveform")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .frame(width: 40, height: unifiedCapsuleHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("展开完整听书控制台")

            // Right-2: Stop TTS (morphs back into mascot orb)
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onCloseTTS()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(palette.inkMuted)
                    .frame(width: 34, height: unifiedCapsuleHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("停止听书")

            if !isLeadingEdge {
                tuckCapsuleEdgeButton
            }
        }
        .padding(.horizontal, 2)
        .frame(width: unifiedCapsuleWidth, height: unifiedCapsuleHeight)
        .liquidGlassSurface(palette, in: Capsule(), interactive: true)
        .shadow(color: palette.shelfShadow.opacity(0.18), radius: 10, y: 3)
    }

    private var tuckCapsuleEdgeButton: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            cancelIdleDock()
            withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
                isDockedHalfHidden = true
            }
        } label: {
            Image(systemName: isLeadingEdge ? "chevron.compact.left" : "chevron.compact.right")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(palette.inkMuted)
                .frame(width: 24, height: unifiedCapsuleHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("收起听书悬浮窗至屏幕边缘")
    }

    @ViewBuilder
    private var mascotContextMenuItems: some View {
        Button {
            triggerCollection(forceRecollectCurrent: uncollectedCount == 0)
        } label: {
            Label(
                uncollectedCount > 0 ? "收集未收的 \(uncollectedCount) 章" : "重新收集当前章",
                systemImage: "sparkles"
            )
        }
        if !ttsPlayer.isActive {
            Button {
                onStartTTS()
            } label: {
                Label("从本页开始听书", systemImage: "headphones")
            }
        } else {
            Button {
                onExpandFullAudioPlayer()
            } label: {
                Label("展开听书控制台", systemImage: "waveform")
            }
        }
        Button {
            showArchiveSheet = true
        } label: {
            Label("查看本书 AI 档案", systemImage: "books.vertical")
        }
        Button {
            onOpenCompanion()
        } label: {
            Label("打开 AI 伴读对话", systemImage: "bubble.left.and.text.bubble.right")
        }
        if AICompanionSimulatedCommentsStore.shared.hasComments(for: book.id, chapterIndex: currentChapterIndex) {
            Button {
                AICompanionSimulatedCommentsStore.shared.clear(bookID: book.id, chapterIndex: currentChapterIndex)
                onSimulatedCommentsUpdated()
            } label: {
                Label("清除本章 AI 陪看神评", systemImage: "bubble.left.and.exclamationmark.bubble.right")
            }
        } else {
            Button {
                let visiblePairs = AICompanionSimulatedCommentsStore.visibleIndexedParagraphs(
                    from: currentChapterReadTextProvider(),
                    chapterParagraphs: currentChapterParagraphs
                )
                Task {
                    let generated = try? await AICompanionSimulatedCommentsStore.shared.generate(
                        bookID: book.id,
                        bookTitle: book.title,
                        chapterIndex: currentChapterIndex,
                        chapterTitle: currentChapterTitle,
                        paragraphs: visiblePairs.map(\.text),
                        indexedVisibleParagraphs: visiblePairs
                    )
                    if let generated, !generated.isEmpty {
                        onSimulatedCommentsUpdated()
                    }
                }
            } label: {
                Label("生成本章 AI 陪看神评", systemImage: "quote.bubble")
            }
        }
        Button {
            showPickerSheet = true
        } label: {
            Label("更换卡通伴读形象", systemImage: "face.smiling")
        }
        Divider()
        Button(role: .destructive) {
            mascotStore.showInReader = false
        } label: {
            Label("隐藏正文伴读精灵", systemImage: "eye.slash")
        }
    }

    @ViewBuilder
    private func reminderBubble(_ reminder: ReaderButlerReminder, at orbPoint: CGPoint, canvasSize: CGSize) -> some View {
        let bubbleWidth = min(252, max(196, canvasSize.width - 96))
        let placeAbove = orbPoint.y > 160
        let bubbleX = isLeadingEdge
            ? min(canvasSize.width - bubbleWidth / 2 - 14, max(bubbleWidth / 2 + 14, orbPoint.x + bubbleWidth / 2 - 20))
            : max(bubbleWidth / 2 + 14, min(canvasSize.width - bubbleWidth / 2 - 14, orbPoint.x - bubbleWidth / 2 + 20))
        let bubbleY = placeAbove ? orbPoint.y - 68 : orbPoint.y + 68

        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: reminder.kind == .eyeRest ? "eye.fill" : "moon.stars.fill")
                    .font(.caption)
                    .foregroundStyle(palette.accent)
                Text(reminder.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
            }
            Text(reminder.message)
                .font(.caption2)
                .foregroundStyle(palette.inkSecondary)
                .lineSpacing(2.5)
            HStack {
                Spacer()
                Button("知道了") {
                    let mins = Int(Date().timeIntervalSince(sessionStartedAt) / 60)
                    butler.acknowledgeReminder(reminder, currentContinuousMinutes: mins)
                    activeReminder = nil
                    scheduleIdleDock()
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(palette.primaryButtonFg)
                .padding(.horizontal, 12)
                .frame(minHeight: 28)
                .background(palette.accent, in: Capsule())
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(width: bubbleWidth, alignment: .leading)
        .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 16, style: .continuous), interactive: true)
        .shadow(color: palette.shelfShadow.opacity(0.18), radius: 12, y: 4)
        .position(x: bubbleX, y: bubbleY)
    }

    @ViewBuilder
    private func foreshadowingEchoBubble(_ clue: ForeshadowingClue, at orbPoint: CGPoint, canvasSize: CGSize) -> some View {
        let bubbleWidth = min(256, max(196, canvasSize.width - 96))
        let placeAbove = orbPoint.y > 160
        let bubbleX = isLeadingEdge
            ? min(canvasSize.width - bubbleWidth / 2 - 14, max(bubbleWidth / 2 + 14, orbPoint.x + bubbleWidth / 2 - 20))
            : max(bubbleWidth / 2 + 14, min(canvasSize.width - bubbleWidth / 2 - 14, orbPoint.x - bubbleWidth / 2 + 20))
        let bubbleY = placeAbove ? orbPoint.y - 72 : orbPoint.y + 72

        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "sparkle.magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(palette.accent)
                Text("伏笔回响 · 第 \(clue.chapterIndex + 1) 章埋笔")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button {
                    echoedClue = nil
                    scheduleIdleDock()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(palette.inkMuted)
                        .frame(width: 24, height: 24)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
            }
            Text(clue.note.isEmpty ? clue.excerpt : clue.note)
                .font(.caption2)
                .foregroundStyle(palette.inkSecondary)
                .lineLimit(2)
            HStack(spacing: 10) {
                Button("回看埋笔") {
                    let target = clue.chapterIndex
                    echoedClue = nil
                    scheduleIdleDock()
                    onJumpToChapter(target)
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(palette.accent)
                .buttonStyle(.plain)

                Spacer()

                Button("标记回收") {
                    ForeshadowingStore.shared.markResolved(
                        id: clue.id,
                        atChapterIndex: currentChapterIndex,
                        chapterTitle: currentChapterTitle,
                        resolutionNote: "阅读第 \(currentChapterIndex + 1) 章时回响回收"
                    )
                    echoedClue = nil
                    scheduleIdleDock()
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(palette.primaryButtonFg)
                .padding(.horizontal, 10)
                .frame(minHeight: 26)
                .background(palette.accent, in: Capsule())
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(width: bubbleWidth, alignment: .leading)
        .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 16, style: .continuous), interactive: true)
        .shadow(color: palette.shelfShadow.opacity(0.18), radius: 12, y: 4)
        .position(x: bubbleX, y: bubbleY)
    }

    private func evaluateForeshadowingEcho(for chapterIndex: Int) {
        guard !hidden,
              chapterIndex > 0,
              !shownEchoChapters.contains(chapterIndex),
              status.phase == .idle,
              activeReminder == nil else { return }
        let sample = currentChapterReadTextProvider().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sample.isEmpty else { return }
        let allBooks = (try? modelContext.fetch(FetchDescriptor<Book>())) ?? []
        let booksByID = Dictionary(allBooks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        if let hit = SeriesUniverseKnowledgeService.matchingPendingCluesAcrossUniverse(
            for: book.id,
            inChapterText: sample,
            currentChapterIndex: chapterIndex,
            booksByID: booksByID
        ).first {
            shownEchoChapters.insert(chapterIndex)
            cancelIdleDock()
            isDockedHalfHidden = false
            echoedClue = hit.clue
        }
    }

    private var mascotOrbButton: some View {
        Button {
            handlePrimaryTap()
        } label: {
            ZStack {
                Circle()
                    .fill(palette.cardSurface.opacity(palette.isDarkAppearance ? 0.55 : 0.72))
                    .frame(width: orbDiameter, height: orbDiameter)
                    .liquidGlassSurface(palette, in: Circle(), interactive: true)
                    .overlay {
                        if status.isRunning {
                            Circle()
                                .stroke(palette.accent, lineWidth: 2.2)
                                .frame(width: orbDiameter + 2, height: orbDiameter + 2)
                        } else if status.phase == .completed {
                            Circle()
                                .stroke(palette.accent.opacity(0.85), lineWidth: 1.8)
                                .frame(width: orbDiameter + 2, height: orbDiameter + 2)
                        }
                    }

                AIMascotAvatarView(size: 42)
                    .scaleEffect(status.isRunning ? 0.94 : 1.0)
                    .animation(
                        status.isRunning
                            ? .easeInOut(duration: 0.45).repeatForever(autoreverses: true)
                            : .easeOut(duration: 0.2),
                        value: status.isRunning
                    )

                if status.isRunning {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(palette.accent)
                        .padding(4)
                        .background(palette.cardSurface.opacity(0.92), in: Circle())
                        .offset(x: 18, y: -18)
                } else if uncollectedCount > 0 && !isDockedHalfHidden {
                    Text(uncollectedCount > 99 ? "99+" : "\(uncollectedCount)")
                        .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                        .foregroundStyle(palette.primaryButtonFg)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(palette.accent, in: Capsule())
                        .offset(x: 18, y: -18)
                } else if status.phase == .completed {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(palette.accent)
                        .padding(4)
                        .background(palette.cardSurface.opacity(0.92), in: Circle())
                        .offset(x: 18, y: -18)
                }
            }
            .frame(width: orbDiameter, height: orbDiameter)
            .opacity(isDockedHalfHidden && !status.isRunning && status.phase == .idle ? 0.52 : 1.0)
            .shadow(color: palette.shelfShadow.opacity(0.18), radius: 8, y: 3)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            mascotContextMenuItems
        }
        .accessibilityLabel("AI 伴读精灵，单击收集本章数据，长按打开更多操作")
    }

    @ViewBuilder
    private func statusBubble(at orbPoint: CGPoint, canvasSize: CGSize) -> some View {
        let bubbleWidth = min(256, max(190, canvasSize.width - 96))
        let placeAbove = orbPoint.y > 160
        let bubbleX = isLeadingEdge
            ? min(canvasSize.width - bubbleWidth / 2 - 14, max(bubbleWidth / 2 + 14, orbPoint.x + bubbleWidth / 2 - 20))
            : max(bubbleWidth / 2 + 14, min(canvasSize.width - bubbleWidth / 2 - 14, orbPoint.x - bubbleWidth / 2 + 20))
        let bubbleY = placeAbove ? orbPoint.y - 68 : orbPoint.y + 68

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if status.isRunning {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(palette.accent)
                } else if status.phase == .completed || status.phase == .upToDate {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(palette.accent)
                } else {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(palette.accent)
                }

                Text(status.message)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(2)

                Spacer(minLength: 4)

                Button {
                    if status.isRunning {
                        collector.cancel(bookID: book.id)
                    } else {
                        collector.dismissFeedback(bookID: book.id)
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(palette.inkMuted)
                        .frame(width: 24, height: 24)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
            }

            if !status.deltaTags.isEmpty {
                HStack(spacing: 5) {
                    ForEach(status.deltaTags, id: \.self) { tag in
                        Text(tag)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(palette.accent.opacity(0.12), in: Capsule())
                    }
                }
            }

            if status.phase == .completed || status.phase == .upToDate {
                HStack(spacing: 12) {
                    Button {
                        collector.dismissFeedback(bookID: book.id)
                        showArchiveSheet = true
                    } label: {
                        Text("查看档案 ›")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.accent)
                    }
                    .buttonStyle(.plain)

                    if status.phase == .upToDate {
                        Button {
                            triggerCollection(forceRecollectCurrent: true)
                        } label: {
                            Text("重收本章")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(palette.inkSecondary)
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer()

                    Button {
                        collector.dismissFeedback(bookID: book.id)
                        onOpenCompanion()
                    } label: {
                        Text("去聊聊")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(palette.inkSecondary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(width: bubbleWidth, alignment: .leading)
        .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 16, style: .continuous), interactive: true)
        .shadow(color: palette.shelfShadow.opacity(0.18), radius: 12, y: 4)
        .position(x: bubbleX, y: bubbleY)
    }

    private func handlePrimaryTap() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if status.isRunning {
            return
        }
        if isDockedHalfHidden {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                isDockedHalfHidden = false
            }
        }
        triggerCollection(forceRecollectCurrent: false)
    }

    private func triggerCollection(forceRecollectCurrent: Bool) {
        collector.collect(
            book: book,
            throughChapterIndex: currentChapterIndex,
            currentChapterReadText: currentChapterReadTextProvider(),
            forceRecollectCurrent: forceRecollectCurrent,
            modelContext: modelContext
        )
    }

    private func scheduleChapterDwellVerification(for chapterIndex: Int) {
        chapterDwellTask?.cancel()
        guard chapterIndex >= 0 else { return }
        chapterDwellTask = Task { @MainActor in
            // Require >= 30s genuine reading dwell before counting a chapter so rapid skimming never burns tokens.
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled else { return }
            verifiedReadChapters.insert(chapterIndex)
            triggerSilentAutoCollectIfEligible(onExit: false)
        }
    }

    private func triggerSilentAutoCollectIfEligible(onExit: Bool) {
        guard mascotStore.autoCollectEnabled,
              !collector.isCollecting(bookID: book.id),
              !verifiedReadChapters.isEmpty else { return }
        let threshold = max(2, mascotStore.autoCollectChapterInterval)
        guard onExit || verifiedReadChapters.count >= threshold else { return }
        let completedVerified = verifiedReadChapters.filter { $0 < currentChapterIndex }
        guard let highestCompleted = completedVerified.max() else { return }
        let completedTarget = min(currentChapterIndex - 1, highestCompleted)
        guard completedTarget >= 0,
              completedTarget > lastSilentAutoCollectTarget,
              memoryStore.pendingCollectionRange(for: book.id, throughChapterIndex: completedTarget) != nil else {
            return
        }
        lastSilentAutoCollectTarget = completedTarget
        verifiedReadChapters = verifiedReadChapters.filter { $0 > completedTarget }
        collector.collect(
            book: book,
            throughChapterIndex: completedTarget,
            currentChapterReadText: nil,
            forceRecollectCurrent: false,
            silent: true,
            modelContext: modelContext
        )
    }

    private func scheduleIdleDock() {
        idleDockTask?.cancel()
        guard !isBlockedFromDocking else { return }
        idleDockTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.4))
            guard !Task.isCancelled, !isDragging, !isBlockedFromDocking else { return }
            withAnimation(.spring(response: 0.36, dampingFraction: 0.85)) {
                isDockedHalfHidden = true
            }
        }
    }

    private func cancelIdleDock() {
        idleDockTask?.cancel()
        idleDockTask = nil
    }

    private func surfaceCenter(in size: CGSize, isLeadingEdge: Bool, yRatio: CGFloat) -> CGPoint {
        let horizontalMargin: CGFloat = 12
        let halfW = itemSize.width / 2
        let halfH = itemSize.height / 2
        let x = isLeadingEdge ? horizontalMargin + halfW : max(horizontalMargin + halfW, size.width - horizontalMargin - halfW)
        let minY = max(84, halfH + 44)
        let maxY = max(minY, size.height - 92 - halfH)
        let y = minY + (maxY - minY) * min(max(yRatio, 0), 1)
        return CGPoint(x: x, y: y)
    }

    private func clampedPoint(_ point: CGPoint, in size: CGSize) -> CGPoint {
        let halfW = itemSize.width / 2
        let halfH = itemSize.height / 2
        let minX = halfW + 8
        let maxX = max(minX, size.width - halfW - 8)
        let minY = max(84, halfH + 44)
        let maxY = max(minY, size.height - 92 - halfH)
        return CGPoint(
            x: min(max(point.x, minX), maxX),
            y: min(max(point.y, minY), maxY)
        )
    }

    private func snappedEdgeAndRatio(for point: CGPoint, in size: CGSize) -> (isLeadingEdge: Bool, yRatio: CGFloat) {
        let halfH = itemSize.height / 2
        let leading = point.x < size.width / 2
        let minY = max(84, halfH + 44)
        let maxY = max(minY, size.height - 92 - halfH)
        let ratio = maxY > minY ? (min(max(point.y, minY), maxY) - minY) / (maxY - minY) : 0.78
        return (leading, ratio)
    }
}

/// Sheet to switch between the 4 built-in cartoon mascots, upload a custom transparent/photo avatar,
/// and toggle the floating mascot inside the reader.
struct AIMascotPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let palette: AppSkinPalette

    @State private var mascotStore = AICompanionMascotStore.shared
    @State private var pickedPhotoItem: PhotosPickerItem?
    @State private var feedbackMessage: String?

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    toggleCard
                    builtInGridCard
                    customUploadCard
                    AIMascotCharacterAvatarDefaultsCard(palette: palette)
                    if let feedbackMessage {
                        Text(feedbackMessage)
                            .font(.caption)
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 4)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
            .studyCanvas(palette)
            .navigationTitle("伴读卡通形象")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(palette.accent)
                }
            }
        }
        .onChange(of: pickedPhotoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    let ok = mascotStore.saveCustomImageData(data)
                    feedbackMessage = ok ? "已应用自定义卡通形象" : "图片解析失败，请换一张 PNG/JPG"
                } else {
                    feedbackMessage = "读取相册图片失败"
                }
                pickedPhotoItem = nil
            }
        }
    }

    private var toggleCard: some View {
        HStack(spacing: 12) {
            AIMascotAvatarView(size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text("阅读正文悬浮显示")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Text("单击收集上次到当前的全部未收章节，静置自动贴边半隐")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: Binding(
                get: { mascotStore.showInReader },
                set: { mascotStore.showInReader = $0 }
            ))
            .labelsHidden()
            .tint(palette.accent)
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }

    private var builtInGridCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("内置 4 套卡通形象")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkSecondary)
                .padding(.horizontal, 4)

            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(AICompanionMascotPreset.allCases) { preset in
                    let isSelected = !mascotStore.useCustomImage && mascotStore.selectedPreset == preset
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        mascotStore.selectPreset(preset)
                        feedbackMessage = "已切换为「\(preset.displayName)」"
                    } label: {
                        VStack(spacing: 8) {
                            ZStack(alignment: .topTrailing) {
                                AIMascotAvatarView(size: 74, explicitPreset: preset)
                                    .frame(maxWidth: .infinity)
                                    .padding(.top, 6)
                                if isSelected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.subheadline)
                                        .foregroundStyle(palette.accent)
                                }
                            }
                            Text(preset.displayName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                            Text(preset.tagline)
                                .font(.caption2)
                                .foregroundStyle(palette.inkSecondary)
                                .lineLimit(1)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity)
                        .studyCard(palette, cornerRadius: 16)
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(isSelected ? palette.accent : Color.clear, lineWidth: 1.8)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var customUploadCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("自定义形象")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkSecondary)
                .padding(.horizontal, 4)

            HStack(spacing: 12) {
                Group {
                    if let img = mascotStore.customImage {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 52, height: 52)
                            .clipShape(Circle())
                    } else {
                        ZStack {
                            Circle()
                                .fill(palette.accent.opacity(0.10))
                                .frame(width: 52, height: 52)
                            Image(systemName: "photo.badge.plus")
                                .font(.title3)
                                .foregroundStyle(palette.accent)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(mascotStore.hasCustomImage ? "已上传自定义图片" : "从相册上传专属卡通图")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                    Text("推荐使用透明背景 PNG 贴纸，也可在主题工坊「伴读悬浮形象」槽位统一换肤")
                        .font(.caption2)
                        .foregroundStyle(palette.inkSecondary)
                }
                Spacer(minLength: 4)
            }

            HStack(spacing: 10) {
                let buttonTitle = mascotStore.hasCustomImage ? "更换图片" : "选择图片"
                PhotosPicker(selection: $pickedPhotoItem, matching: .images) {
                    Label(buttonTitle, systemImage: "photo.on.rectangle")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 38)
                        .background(palette.accent, in: Capsule())
                }
                .buttonStyle(.plain)

                if mascotStore.hasCustomImage {
                    if !mascotStore.useCustomImage {
                        Button("使用此图") {
                            mascotStore.useCustomImage = true
                            feedbackMessage = "已启用自定义形象"
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 38)
                        .background(palette.accent.opacity(0.12), in: Capsule())
                        .buttonStyle(.plain)
                    }

                    Button("移除", role: .destructive) {
                        mascotStore.removeCustomImage()
                        feedbackMessage = "已恢复内置形象"
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.inkSecondary)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 38)
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studyCard(palette, cornerRadius: 16)
    }
}

private struct AIMascotCharacterAvatarDefaultsCard: View {
    let palette: AppSkinPalette
    @State private var avatarStore = CharacterAvatarStore.shared
    @State private var mascotStore = AICompanionMascotStore.shared

    private let intervalOptions = [3, 5, 10]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Text("无感后台自动收集")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                    .padding(.horizontal, 4)

                VStack(spacing: 12) {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("静默自动收集已读章节")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.inkPrimary)
                            Text("默认关闭；仅统计停留 ≥ 30 秒的真实已读章，防快翻误触发")
                                .font(.caption2)
                                .foregroundStyle(palette.inkSecondary)
                        }
                        Spacer(minLength: 8)
                        Toggle("", isOn: Binding(
                            get: { mascotStore.autoCollectEnabled },
                            set: { mascotStore.autoCollectEnabled = $0 }
                        ))
                        .labelsHidden()
                        .tint(palette.accent)
                    }

                    if mascotStore.autoCollectEnabled {
                        HStack(spacing: 8) {
                            Text("触发频率")
                                .font(.caption2)
                                .foregroundStyle(palette.inkSecondary)
                            Spacer()
                            ForEach(intervalOptions, id: \.self) { count in
                                let active = mascotStore.autoCollectChapterInterval == count
                                Button {
                                    mascotStore.autoCollectChapterInterval = count
                                } label: {
                                    Text("每 \(count) 章")
                                        .font(.caption2.weight(active ? .semibold : .medium))
                                        .foregroundStyle(active ? palette.primaryButtonFg : palette.inkSecondary)
                                        .padding(.horizontal, 10)
                                        .frame(minHeight: 28)
                                        .background(active ? palette.accent : palette.cardElevated, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(14)
                .studyCard(palette, cornerRadius: 16)
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("书内人物头像生成")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                    .padding(.horizontal, 4)

                VStack(spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("默认生成画风")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.inkPrimary)
                            Text(avatarStore.globalStyle.shortHint)
                                .font(.caption2)
                                .foregroundStyle(palette.inkSecondary)
                        }
                        Spacer()
                        Picker("默认画风", selection: Binding(
                            get: { avatarStore.globalStyle },
                            set: { avatarStore.globalStyle = $0 }
                        )) {
                            ForEach(CharacterAvatarArtStyle.allCases) { style in
                                Text(style.displayName).tag(style)
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(palette.accent)
                    }

                    Divider().opacity(0.35)

                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("收集新人物时自动生成头像")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.inkPrimary)
                            Text("默认关闭以节省生图额度；开启后单次收集最多自动补齐 3 位新角色")
                                .font(.caption2)
                                .foregroundStyle(palette.inkSecondary)
                        }
                        Spacer(minLength: 8)
                        Toggle("", isOn: Binding(
                            get: { avatarStore.autoGenerateOnCollect },
                            set: { avatarStore.autoGenerateOnCollect = $0 }
                        ))
                        .labelsHidden()
                        .tint(palette.accent)
                    }
                }
                .padding(14)
                .studyCard(palette, cornerRadius: 16)
            }
        }
    }
}
