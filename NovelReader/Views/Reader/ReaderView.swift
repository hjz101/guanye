import SwiftData
import SwiftUI

struct ReaderView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(CustomAPIConfigStore.self) private var apiConfig

    let book: Book

    @State private var viewModel: ReaderViewModel?
    @State private var ttsPlayer = TTSPlayer()
    @State private var volumeMonitor = VolumeKeyMonitor()
    @State private var showHUD = false
    @State private var showTOC = false
    @State private var showBookmarks = false
    @State private var showSettings = false
    @State private var showSourceSwitch = false
    @State private var showInBookSearch = false
    @State private var activeCommentAnchor: CommentAnchor?

    @State private var isAutoPaging = false
    @State private var autoPageTask: Task<Void, Never>?
    @State private var brightnessHUDValue: CGFloat? = nil
    @State private var dragStartBrightness: CGFloat? = nil
    @State private var brightnessHideTask: Task<Void, Never>?
    @State private var sessionStartDate: Date = .now

    var body: some View {
        ZStack {
            settings.effectiveBackgroundColor.ignoresSafeArea()

            if let vm = viewModel {
                readerContent(vm: vm)
                    .overlay {
                        if vm.isLoading {
                            ProgressView()
                                .padding(18)
                                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }
                    .overlay {
                        if let error = vm.errorMessage {
                            VStack(spacing: 12) {
                                Text(error)
                                    .font(.subheadline)
                                    .foregroundStyle(settings.effectiveTextColor)
                                    .multilineTextAlignment(.center)
                                Button("重试") {
                                    Task { await vm.loadChapter(at: vm.currentChapterIndex) }
                                }
                                .buttonStyle(.borderedProminent)
                            }
                            .padding(24)
                        }
                    }

                if showHUD {
                    hudOverlay(vm: vm)
                        .transition(.opacity.combined(with: .scale(scale: 0.985)))
                } else if ttsPlayer.isActive {
                    VStack {
                        Spacer()
                        TTSControlBar(
                            player: ttsPlayer,
                            onPreviousChapter: {
                                Task {
                                    await vm.goToPreviousChapter(jumpToLastPage: false)
                                    startTTSForCurrentChapter(vm: vm)
                                }
                            },
                            onNextChapter: {
                                Task {
                                    await vm.goToNextChapter()
                                    startTTSForCurrentChapter(vm: vm)
                                }
                            },
                            onClose: {
                                ttsPlayer.stop()
                                syncVolumeMonitor(vm: vm)
                            }
                        )
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if isAutoPaging {
                    VStack {
                        Spacer()
                        HStack(spacing: 12) {
                            Image(systemName: "play.circle.fill")
                                .foregroundStyle(Color(red: 0.72, green: 0.24, blue: 0.17))
                            Text("自动翻页 · 每 \(Int(settings.autoPageIntervalSeconds)) 秒")
                                .font(.caption.monospacedDigit())
                            Button("暂停") {
                                stopAutoPaging()
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color(red: 0.72, green: 0.24, blue: 0.17))
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(.ultraThinMaterial, in: Capsule())
                        .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
                        .padding(.bottom, 22)
                    }
                    .transition(.opacity)
                }

                // Left-edge vertical brightness gesture strip
                if settings.brightnessGestureEnabled && !showHUD {
                    HStack {
                        Color.clear
                            .frame(width: 26)
                            .contentShape(Rectangle())
                            .gesture(
                                DragGesture(minimumDistance: 12)
                                    .onChanged { value in
                                        guard abs(value.translation.height) > abs(value.translation.width) else { return }
                                        adjustBrightness(verticalTranslation: value.translation.height)
                                    }
                                    .onEnded { _ in
                                        dragStartBrightness = nil
                                        scheduleHideBrightnessHUD()
                                    }
                            )
                        Spacer()
                    }
                    .ignoresSafeArea()
                }

                // Brightness visual HUD pill
                if let brightness = brightnessHUDValue {
                    VStack {
                        HStack(spacing: 10) {
                            Image(systemName: brightness > 0.5 ? "sun.max.fill" : "sun.min.fill")
                                .font(.caption)
                                .foregroundStyle(Color(red: 0.72, green: 0.24, blue: 0.17))
                            ProgressView(value: Double(brightness))
                                .tint(Color(red: 0.72, green: 0.24, blue: 0.17))
                                .frame(width: 110)
                            Text("\(Int(brightness * 100))%")
                                .font(.caption2.monospacedDigit())
                                .frame(width: 34, alignment: .trailing)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(.ultraThinMaterial, in: Capsule())
                        .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
                        .padding(.top, 56)
                        Spacer()
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }
            }
        }
        .onAppear {
            sessionStartDate = .now
            UIApplication.shared.isIdleTimerDisabled = settings.keepScreenAwake
        }
        .onChange(of: settings.keepScreenAwake) { _, awake in
            UIApplication.shared.isIdleTimerDisabled = awake
        }
        .onChange(of: settings.volumeKeyPagingEnabled) { _, _ in
            if let vm = viewModel { syncVolumeMonitor(vm: vm) }
        }
        .onDisappear {
            recordReadingSession()
            UIApplication.shared.isIdleTimerDisabled = false
            ttsPlayer.stop()
            volumeMonitor.stop()
            stopAutoPaging()
        }
        .statusBarHidden(!showHUD)
        .preferredColorScheme(settings.effectiveIsDark ? .dark : .light)
        .task {
            if viewModel == nil {
                let vm = ReaderViewModel(
                    book: book,
                    modelContext: modelContext,
                    settings: settings,
                    apiConfigSnapshot: apiConfig.snapshot
                )
                viewModel = vm
                await vm.loadInitialChapter()
                syncVolumeMonitor(vm: vm)
            }
        }
        .sheet(isPresented: $showTOC) {
            if let vm = viewModel {
                ReaderTOCView(
                    chapters: vm.chapters,
                    currentChapterIndex: vm.currentChapterIndex,
                    canBatchCache: book.sourceType == .customAPI || book.sourceType == .legadoSource,
                    isBatchCaching: vm.isBatchCaching,
                    batchCacheCompleted: vm.batchCacheCompleted,
                    batchCacheTotal: vm.batchCacheTotal,
                    onBatchCache: { limit in vm.startBatchCache(limit: limit) },
                    onCancelBatchCache: { vm.cancelBatchCache() }
                ) { targetIndex in
                    showTOC = false
                    showHUD = false
                    Task { await vm.loadChapter(at: targetIndex, targetCharOffset: 0, jumpToLastPage: false) }
                }
            }
        }
        .sheet(isPresented: $showSourceSwitch) {
            if let vm = viewModel {
                SourceSwitchSheet(
                    book: book,
                    currentChapterTitle: vm.currentChapterTitle
                ) {
                    Task { await vm.reloadAfterSourceSwitch() }
                }
            }
        }
        .sheet(isPresented: $showInBookSearch) {
            if let vm = viewModel {
                InBookSearchSheet(book: book, chapters: vm.chapters) { match in
                    showHUD = false
                    Task {
                        await vm.loadChapter(at: match.chapterIndex, targetCharOffset: match.charOffset, jumpToLastPage: false)
                    }
                }
            }
        }
        .sheet(isPresented: $showBookmarks) {
            if let vm = viewModel {
                ReaderBookmarksView(
                    bookmarks: book.sortedBookmarks,
                    onSelect: { bookmark in
                        showBookmarks = false
                        showHUD = false
                        Task { await vm.jumpToBookmark(bookmark) }
                    },
                    onDelete: { bookmark in
                        vm.deleteBookmark(bookmark)
                    }
                )
            }
        }
        .sheet(isPresented: $showSettings) {
            ReaderSettingsSheet {
                viewModel?.applyTypographyChange()
            }
            .presentationDetents([.height(372), .large])
            .presentationBackgroundInteraction(.enabled(upThrough: .height(372)))
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(28)
        }
        .sheet(item: $activeCommentAnchor) { anchor in
            if let vm = viewModel {
                ChapterCommentsSheet(
                    chapterTitle: vm.currentChapterTitle,
                    anchor: anchor,
                    chapterGodHighlights: vm.chapterGodHighlights,
                    localNotes: vm.localNotes(for: anchor.paragraphIndex),
                    onAddLocalNote: { content in
                        vm.addLocalNote(
                            paragraphIndex: anchor.paragraphIndex,
                            excerpt: anchor.previewText,
                            content: content
                        )
                    },
                    onDeleteLocalNote: { note in
                        vm.deleteLocalNote(note)
                    }
                )
            }
        }
    }

    @ViewBuilder
    private func readerContent(vm: ReaderViewModel) -> some View {
        if settings.pageTurnMode == .vertical {
            verticalScrollReader(vm: vm)
        } else {
            GeometryReader { geo in
                let safeSize = CGSize(
                    width: geo.size.width,
                    height: max(80, geo.size.height - geo.safeAreaInsets.top - geo.safeAreaInsets.bottom)
                )
                ReaderPageViewControllerRepresentable(
                    transitionStyle: settings.pageTurnMode == .curl ? .pageCurl : .scroll,
                    chapterTitle: vm.currentChapterTitle,
                    chapterProgressText: vm.chapterProgressText,
                    fullAttributedText: vm.fullAttributedText,
                    slices: vm.pageSlices,
                    currentPageIndex: vm.currentPageIndex,
                    config: settings.typographyConfig,
                    renderToken: vm.renderToken,
                    onPageChanged: { index in
                        vm.handlePageChanged(to: index)
                    },
                    onRequestNextChapter: {
                        Task { await vm.goToNextChapter() }
                    },
                    onRequestPreviousChapter: {
                        Task { await vm.goToPreviousChapter(jumpToLastPage: true) }
                    },
                    onToggleHUD: {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            showHUD.toggle()
                        }
                    },
                    onSelectCommentAnchor: { anchorID in
                        if let anchor = vm.chapterComments.anchor(withID: anchorID) {
                            activeCommentAnchor = anchor
                        }
                    }
                )
                .frame(width: geo.size.width, height: geo.size.height)
                .id(settings.pageTurnMode)
                .onAppear {
                    vm.updateViewportSize(safeSize)
                }
                .onChange(of: safeSize) { _, newSize in
                    vm.updateViewportSize(newSize)
                }
            }
            .ignoresSafeArea()
        }
    }

    private func verticalScrollReader(vm: ReaderViewModel) -> some View {
        let cfg = settings.typographyConfig
        let bodyFont = Font(cfg.resolvedUIFont(size: cfg.fontSize, weight: .regular))
        let titleFont = Font(cfg.resolvedUIFont(size: cfg.fontSize + 4, weight: .semibold))
        let indentPrefix = settings.firstLineIndentEnabled ? "　　" : ""
        let accentColor = settings.effectiveIsDark
            ? Color(red: 0.88, green: 0.44, blue: 0.36)
            : Color(red: 0.72, green: 0.24, blue: 0.17)
        let paraAnchors = settings.showInlineComments ? vm.chapterComments.paragraphAnchorsByIndex : [:]
        let godAnchors = settings.showInlineComments ? vm.chapterComments.godCommentsByParagraphIndex : [:]
        let paragraphs = vm.cleanedParagraphs

        return ScrollView {
            VStack(alignment: .leading, spacing: settings.paragraphSpacing) {
                Text(vm.currentChapterTitle)
                    .font(titleFont)
                    .foregroundStyle(settings.effectiveTextColor)
                    .padding(.top, 20)
                    .padding(.bottom, 6)

                ForEach(Array(paragraphs.enumerated()), id: \.offset) { idx, para in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .bottom, spacing: 6) {
                            Text(indentPrefix + para)
                                .font(bodyFont)
                                .lineSpacing(settings.lineSpacing)
                                .foregroundStyle(settings.effectiveTextColor)
                                .contextMenu {
                                    Button {
                                        activeCommentAnchor = vm.paragraphCommentAnchor(for: idx, paragraphText: para)
                                    } label: {
                                        Label("写段评 / 查看批注", systemImage: "text.bubble")
                                    }
                                }

                            if let anchor = paraAnchors[idx], anchor.count > 0 {
                                Button {
                                    activeCommentAnchor = anchor
                                } label: {
                                    Text("〔\(anchor.count)〕")
                                        .font(.caption.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(accentColor)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(accentColor.opacity(0.11), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        if let gods = godAnchors[idx], !gods.isEmpty {
                            ForEach(gods) { god in
                                Button {
                                    activeCommentAnchor = god
                                } label: {
                                    HStack(alignment: .top, spacing: 6) {
                                        Text("神评")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(accentColor)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(accentColor.opacity(0.12), in: Capsule())
                                        Text(god.previewText)
                                            .font(.footnote)
                                            .foregroundStyle(settings.effectiveTextColor.opacity(0.74))
                                            .multilineTextAlignment(.leading)
                                            .lineSpacing(3)
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .background(settings.effectiveTextColor.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                // Chapter-level 本章说 card
                Button {
                    activeCommentAnchor = vm.chapterCommentAnchor()
                } label: {
                    let chapterAnchor = vm.chapterCommentAnchor()
                    HStack(spacing: 8) {
                        Image(systemName: "bubble.left.and.bubble.right")
                            .foregroundStyle(accentColor)
                        Text(chapterAnchor.count > 0 ? "本章说 · \(chapterAnchor.count) 条热评与书评" : "本章说 · 写下你的本章书评")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(settings.effectiveTextColor)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(settings.effectiveTextColor.opacity(0.5))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(settings.effectiveTextColor.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .padding(.top, 12)

                HStack(spacing: 16) {
                    Button("上一章") {
                        Task { await vm.goToPreviousChapter(jumpToLastPage: false) }
                    }
                    .buttonStyle(.bordered)
                    .disabled(vm.currentChapterIndex == 0)

                    Spacer()

                    Button("下一章") {
                        Task { await vm.goToNextChapter() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(vm.currentChapterIndex + 1 >= vm.chapters.count)
                }
                .padding(.vertical, 20)
            }
            .padding(.horizontal, settings.horizontalMargin)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.easeInOut(duration: 0.22)) {
                showHUD.toggle()
            }
        }
    }

    // MARK: - Tactile Floating Glass Capsule HUD

    private func hudOverlay(vm: ReaderViewModel) -> some View {
        VStack(spacing: 0) {
            // Floating Top Capsule
            HStack(spacing: 10) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 34, height: 34)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(book.title)
                        .font(.bookSerif(size: 15.5, weight: .semibold))
                        .lineLimit(1)
                    Text(vm.currentChapterTitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                Button {
                    if isAutoPaging {
                        stopAutoPaging()
                    } else {
                        showHUD = false
                        startAutoPaging(vm: vm)
                    }
                } label: {
                    Image(systemName: isAutoPaging ? "pause.circle.fill" : "play.circle")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(isAutoPaging ? Color(red: 0.72, green: 0.24, blue: 0.17) : .primary)
                        .frame(width: 30, height: 30)
                }
                .accessibilityLabel("自动翻页")

                Button {
                    showInBookSearch = true
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 15, weight: .medium))
                        .frame(width: 30, height: 30)
                }
                .accessibilityLabel("书内搜索")

                Button {
                    showSourceSwitch = true
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 15, weight: .medium))
                        .frame(width: 32, height: 32)
                }
                .accessibilityLabel("切换书源")

                Button {
                    vm.toggleBookmark()
                } label: {
                    Image(systemName: vm.isCurrentPositionBookmarked ? "bookmark.fill" : "bookmark")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(vm.isCurrentPositionBookmarked ? Color(red: 0.72, green: 0.24, blue: 0.17) : .primary)
                        .frame(width: 34, height: 34)
                }
                .accessibilityLabel("添加或移除书签")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.6))
            .shadow(color: .black.opacity(0.14), radius: 14, y: 6)
            .padding(.horizontal, 16)
            .padding(.top, 8)

            Spacer()
                .contentShape(Rectangle())
                .onTapGesture {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showHUD = false
                    }
                }

            // Floating Bottom Bookcraft Control Dock
            VStack(spacing: 14) {
                if vm.chapters.count > 1 {
                    HStack(spacing: 10) {
                        Button("上一章") {
                            Task { await vm.goToPreviousChapter(jumpToLastPage: false) }
                        }
                        .font(.caption.weight(.medium))
                        .disabled(vm.currentChapterIndex == 0)

                        Slider(
                            value: Binding(
                                get: { Double(vm.currentChapterIndex) },
                                set: { newVal in
                                    let idx = Int(newVal.rounded())
                                    if idx != vm.currentChapterIndex {
                                        Task { await vm.loadChapter(at: idx) }
                                    }
                                }
                            ),
                            in: 0...Double(max(1, vm.chapters.count - 1)),
                            step: 1
                        )
                        .tint(Color(red: 0.72, green: 0.24, blue: 0.17))

                        Button("下一章") {
                            Task { await vm.goToNextChapter() }
                        }
                        .font(.caption.weight(.medium))
                        .disabled(vm.currentChapterIndex + 1 >= vm.chapters.count)
                    }
                }

                // Quick theme palette dots right in the HUD
                HStack(spacing: 14) {
                    ForEach(ReaderTheme.presetCases) { theme in
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                settings.theme = theme
                            }
                            vm.applyTypographyChange()
                        } label: {
                            Circle()
                                .fill(theme.backgroundColor)
                                .frame(width: 26, height: 26)
                                .overlay(
                                    Circle().strokeBorder(
                                        settings.theme == theme ? Color(red: 0.72, green: 0.24, blue: 0.17) : Color.primary.opacity(0.22),
                                        lineWidth: settings.theme == theme ? 2.2 : 0.8
                                    )
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(theme.displayName)
                    }

                    Button {
                        settings.theme = .custom
                        vm.applyTypographyChange()
                        showHUD = false
                        showSettings = true
                    } label: {
                        Circle()
                            .fill(
                                AngularGradient(
                                    colors: [.orange, .pink, .purple, .blue, .teal, .orange],
                                    center: .center
                                )
                            )
                            .frame(width: 26, height: 26)
                            .overlay(
                                Circle().strokeBorder(
                                    settings.theme == .custom ? Color.primary : Color.clear,
                                    lineWidth: 2
                                )
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("自定义配色")
                }

                Divider().opacity(0.4)

                HStack {
                    hudActionButton(title: "目录", icon: "list.bullet") {
                        showTOC = true
                    }
                    Spacer()
                    hudActionButton(
                        title: "章评",
                        icon: "bubble.left.and.bubble.right",
                        badgeCount: vm.totalChapterCommentCount
                    ) {
                        showHUD = false
                        activeCommentAnchor = vm.chapterCommentAnchor()
                    }
                    Spacer()
                    hudActionButton(
                        title: ttsPlayer.isActive ? "停止听书" : "听书",
                        icon: ttsPlayer.isActive ? "stop.circle" : "headphones"
                    ) {
                        if ttsPlayer.isActive {
                            ttsPlayer.stop()
                        } else {
                            showHUD = false
                            startTTSForCurrentChapter(vm: vm)
                        }
                    }
                    Spacer()
                    hudActionButton(title: "书签", icon: "bookmark") {
                        showBookmarks = true
                    }
                    Spacer()
                    hudActionButton(
                        title: settings.effectiveIsDark ? "日间" : "夜间",
                        icon: settings.effectiveIsDark ? "sun.max.fill" : "moon.fill"
                    ) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            settings.theme = settings.effectiveIsDark ? .paper : .dark
                        }
                        vm.applyTypographyChange()
                    }
                    Spacer()
                    hudActionButton(title: "排版", icon: "textformat.size") {
                        showHUD = false
                        showSettings = true
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.6)
            )
            .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
            .padding(.horizontal, 14)
            .padding(.bottom, 12)
        }
    }

    private func hudActionButton(title: String, icon: String, badgeCount: Int = 0, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 18))
                    .overlay(alignment: .topTrailing) {
                        if badgeCount > 0 {
                            Text(badgeCount > 99 ? "99+" : "\(badgeCount)")
                                .font(.system(size: 8.5, weight: .bold).monospacedDigit())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Color(red: 0.72, green: 0.24, blue: 0.17), in: Capsule())
                                .offset(x: 11, y: -6)
                        }
                    }
                Text(title)
                    .font(.caption2)
                    .lineLimit(1)
            }
            .frame(minWidth: 42)
        }
        .buttonStyle(.plain)
    }

    private func startTTSForCurrentChapter(vm: ReaderViewModel) {
        ttsPlayer.onChapterCompleted = {
            Task {
                guard vm.currentChapterIndex + 1 < vm.chapters.count else {
                    ttsPlayer.stop()
                    return
                }
                await vm.goToNextChapter()
                startTTSForCurrentChapter(vm: vm)
            }
        }
        ttsPlayer.onRequestNextChapter = {
            Task {
                await vm.goToNextChapter()
                startTTSForCurrentChapter(vm: vm)
            }
        }
        ttsPlayer.onRequestPreviousChapter = {
            Task {
                await vm.goToPreviousChapter(jumpToLastPage: false)
                startTTSForCurrentChapter(vm: vm)
            }
        }
        ttsPlayer.start(
            bookTitle: book.title,
            chapterTitle: vm.currentChapterTitle,
            text: vm.currentChapterText
        )
        volumeMonitor.stop()
    }

    private func syncVolumeMonitor(vm: ReaderViewModel) {
        if settings.volumeKeyPagingEnabled && !ttsPlayer.isActive {
            volumeMonitor.onVolumeUp = {
                Task { await vm.turnPageBackward() }
            }
            volumeMonitor.onVolumeDown = {
                Task { await vm.turnPageForward() }
            }
            volumeMonitor.start()
        } else {
            volumeMonitor.stop()
        }
    }

    private func startAutoPaging(vm: ReaderViewModel) {
        stopAutoPaging()
        isAutoPaging = true
        autoPageTask = Task {
            while !Task.isCancelled && isAutoPaging {
                let seconds = max(2.0, settings.autoPageIntervalSeconds)
                try? await Task.sleep(for: .seconds(seconds))
                if Task.isCancelled || !isAutoPaging { break }
                if vm.currentChapterIndex + 1 >= vm.chapters.count && vm.currentPageIndex + 1 >= vm.pageSlices.count {
                    isAutoPaging = false
                    break
                }
                await vm.turnPageForward()
            }
        }
    }

    private func stopAutoPaging() {
        autoPageTask?.cancel()
        autoPageTask = nil
        isAutoPaging = false
    }

    private var activeScreen: UIScreen? {
        (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.screen
    }

    private func adjustBrightness(verticalTranslation: CGFloat) {
        guard let screen = activeScreen else { return }
        if dragStartBrightness == nil {
            dragStartBrightness = screen.brightness
        }
        let base = dragStartBrightness ?? screen.brightness
        let delta = -verticalTranslation / 320.0
        let target = min(max(base + delta, 0.02), 1.0)
        screen.brightness = target
        brightnessHUDValue = target
        brightnessHideTask?.cancel()
    }

    private func scheduleHideBrightnessHUD() {
        brightnessHideTask?.cancel()
        brightnessHideTask = Task {
            try? await Task.sleep(for: .seconds(1.2))
            if !Task.isCancelled {
                withAnimation(.easeOut(duration: 0.25)) {
                    brightnessHUDValue = nil
                }
            }
        }
    }

    private func recordReadingSession() {
        let elapsed = Int(Date().timeIntervalSince(sessionStartDate))
        guard elapsed >= 5 else { return }
        let session = ReadingSession(
            bookID: book.id,
            bookTitle: book.title,
            durationSeconds: elapsed
        )
        modelContext.insert(session)
        try? modelContext.save()
    }
}
