import PDFKit
import SwiftData
import SwiftUI

/// Full-screen local PDF reader built on `PDFKit` (zero third-party dependency).
///
/// Supports outline/bookmark navigation, asynchronous search, and content-only night inversion.
struct PDFReaderView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appPrivacyLocked) private var appPrivacyLocked
    @Environment(\.modelContext) private var modelContext
    @Environment(ThemeManager.self) private var themeManager
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(TTSPlayer.self) private var ttsPlayer
    private let eyeCare = EyeCareSettingsStore.shared

    let book: Book
    /// Jump straight to a chapter's page (from TOC or search).
    var initialPageIndex: Int? = nil
    var onRequestClose: (() -> Void)? = nil

    private func closePDF() {
        if let onRequestClose {
            onRequestClose()
        } else {
            dismiss()
        }
    }

    @State private var pageIndex: Int = 0
    @State private var pageCount: Int = 0
    @State private var outline: [(title: String, pageIndex: Int)] = []
    @State private var showTOC = false
    @State private var showSearch = false
    @State private var showHUD = true
    @State private var tintMode: PDFContentAppearance = .paper
    @State private var readingMode: PDFReadingMode = .verticalContinuous
    @State private var smartLayoutMode: PDFSmartLayoutMode = .original
    @State private var currentQuadrant: PDFSmartReflowEngine.TwoColumnQuadrant = .topLeft
    @State private var document: PDFDocument?
    @State private var searchController: PDFSearchController?
    @State private var searchQuery = ""
    @State private var selectedSearchResult: PDFSearchResult?
    @State private var navigationTab = NavigationTab.outline
    @State private var bookmarkError: String?
    @State private var loadError: String?
    @State private var pdfReadRecorder = ReadingIntervalRecorder()
    @State private var isPDFVisible = false
    @State private var persistProgressTask: Task<Void, Never>?
    @State private var scrubbingPageIndex: Double? = nil
    @State private var viewportSize: CGSize = .zero
    @State private var autoTwoUpInLandscape = true
    @State private var hostedPDFView: PDFView?
    @State private var isInkMode = false
    @State private var allowFingerDrawing = true
    @State private var inkClearToken = 0
    @State private var inkUndoToken = 0
    @State private var inkRedoToken = 0
    @State private var annotatedPages: Set<Int> = []
    @State private var selectedPDFText = ""
    @State private var showAICompanion = false
    @State private var aiInitialQuery = ""
    @State private var pdfToastMessage: String?
    @State private var pdfToastTask: Task<Void, Never>?

    private var effectiveTwoUpSpread: Bool {
        autoTwoUpInLandscape && viewportSize.width > viewportSize.height && viewportSize.width >= 720
    }

    private var isWideViewport: Bool {
        viewportSize.width >= 700
    }

    private enum NavigationTab: String, CaseIterable, Identifiable {
        case outline = "目录", bookmarks = "书签"
        var id: String { rawValue }
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var paperPalette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: .light)
    }

    private var pdfURL: URL {
        LocalFileStorage.pdfCopyURL(for: book.id)
    }

    var body: some View {
        // iOS 1 MB stack guard: separates PDF stage from outer lifecycle, notification, and sheet modifiers.
        AnyView(pdfCanvasStage)
            .task {
                isPDFVisible = true
                syncPDFIdleTimer()
                if !appPrivacyLocked && !ttsPlayer.isPrivacyLocked {
                    pdfReadRecorder.begin(bookID: book.id, bookTitle: book.title, at: .now)
                }
                await load()
            }
        .onChange(of: settings.keepScreenAwake) { _, _ in syncPDFIdleTimer() }
        .onChange(of: appPrivacyLocked) { _, locked in
            syncPDFIdleTimer()
            if locked {
                pdfReadRecorder.suspend(at: .now)
            } else if isPDFVisible && !ttsPlayer.isPrivacyLocked {
                pdfReadRecorder.begin(bookID: book.id, bookTitle: book.title, at: .now)
            }
        }
        .onChange(of: pageIndex) { _, _ in
            if !selectedPDFText.isEmpty {
                selectedPDFText = ""
            }
            if isPDFVisible && !appPrivacyLocked {
                persistProgressTask?.cancel()
                persistProgressTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(800))
                    guard !Task.isCancelled else { return }
                    persistProgress()
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                persistProgressTask?.cancel()
                pdfReadRecorder.suspend(at: .now)
                persistProgress()
            } else if isPDFVisible && !appPrivacyLocked && !ttsPlayer.isPrivacyLocked {
                pdfReadRecorder.begin(bookID: book.id, bookTitle: book.title, at: .now)
            }
        }
        .onDisappear {
            persistProgressTask?.cancel()
            pdfToastTask?.cancel()
            isPDFVisible = false
            UIApplication.shared.isIdleTimerDisabled = false
            for interval in pdfReadRecorder.finish(at: .now, minimumSeconds: 5) {
                modelContext.insert(ReadingSession(
                    bookID: interval.bookID, bookTitle: interval.bookTitle,
                    dayKey: interval.dayKey, durationSeconds: interval.durationSeconds,
                    startedAt: interval.startedAt, activityKind: .reading
                ))
            }
            persistProgress()
            searchController?.cancel()
        }
        .onReceive(NotificationCenter.default.publisher(for: .PDFViewSelectionChanged)) { notification in
            guard let sender = notification.object as? PDFView, sender === hostedPDFView else { return }
            let raw = (sender.currentSelection?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if raw != selectedPDFText {
                selectedPDFText = raw
            }
        }
        .sheet(isPresented: $showTOC) { tocSheet }
        .sheet(isPresented: $showSearch, onDismiss: { searchController?.cancel() }) { searchSheet }
        .sheet(isPresented: $showAICompanion) {
            AIReadingCompanionSheet(
                book: book,
                currentChapterIndex: pageIndex,
                currentChapterTitle: "第 \(pageIndex + 1) 页",
                currentChapterText: document?.page(at: pageIndex)?.string ?? "",
                initialQuery: aiInitialQuery,
                onJumpToChapter: { target in
                    pageIndex = min(max(0, target), max(0, pageCount - 1))
                }
            )
        }
        .alert("书签未能保存", isPresented: Binding(get: { bookmarkError != nil }, set: { if !$0 { bookmarkError = nil } })) {
            Button("好", role: .cancel) { bookmarkError = nil }
        } message: {
            Text(bookmarkError ?? "")
        }
    }

    private var pdfCanvasStage: some View {
        ZStack {
            palette.canvasTop.ignoresSafeArea()

            if let loadError {
                VStack(spacing: 12) {
                    Image(systemName: "doc.questionmark")
                        .font(.largeTitle)
                        .foregroundStyle(palette.inkMuted)
                    Text(loadError)
                        .font(.subheadline)
                        .foregroundStyle(palette.inkSecondary)
                        .multilineTextAlignment(.center)
                    Button("返回书架") { closePDF() }
                        .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                }
                .padding(28)
            } else if let document {
                if smartLayoutMode == .twoColumnGuided || smartLayoutMode == .reflowText {
                    PDFSmartOverlayCanvasView(
                        document: document,
                        bookID: book.id,
                        pageIndex: $pageIndex,
                        quadrant: $currentQuadrant,
                        mode: smartLayoutMode,
                        appearance: tintMode,
                        palette: palette,
                        fontSize: settings.fontSize,
                        onToggleHUD: { showHUD.toggle() }
                    )
                    .ignoresSafeArea()
                    .transition(.opacity)
                } else {
                    PDFKitView(
                        document: document,
                        bookID: book.id,
                        pageIndex: $pageIndex,
                        mode: readingMode,
                        twoUpSpread: effectiveTwoUpSpread,
                        autoCropMargins: smartLayoutMode == .autoCropMargins,
                        background: tintMode == .night ? paperPalette.canvasTop : palette.canvasTop,
                        selectionColor: palette.accent,
                        searchResult: selectedSearchResult,
                        onPDFViewReady: { pdfView in
                            if hostedPDFView !== pdfView {
                                hostedPDFView = pdfView
                            }
                        },
                        onSingleTap: { showHUD.toggle() }
                    )
                    .modifier(PDFContentStyle(appearance: tintMode, palette: paperPalette))
                    .ignoresSafeArea()
                    .transition(.opacity)

                    if isInkMode || annotatedPages.contains(pageIndex) {
                        PDFPencilAnnotationOverlay(
                            bookID: book.id,
                            pageIndex: pageIndex,
                            isEditing: isInkMode,
                            allowFingerDrawing: allowFingerDrawing,
                            clearToken: inkClearToken,
                            undoToken: inkUndoToken,
                            redoToken: inkRedoToken,
                            onAnnotatedPagesChanged: { annotatedPages = $0 }
                        )
                        .ignoresSafeArea()
                        .allowsHitTesting(isInkMode)
                    }
                }
            } else {
                ProgressView().tint(palette.accent)
            }

            if loadError == nil {
                PDFReaderInteractiveOverlay(
                    isInkMode: $isInkMode,
                    allowFingerDrawing: $allowFingerDrawing,
                    pageIndex: pageIndex,
                    selectedPDFText: selectedPDFText,
                    showHUD: showHUD,
                    pdfToastMessage: pdfToastMessage,
                    palette: palette,
                    hudContent: { hud },
                    onUndo: { inkUndoToken += 1 },
                    onRedo: { inkRedoToken += 1 },
                    onClearPage: {
                        inkClearToken += 1
                        showPDFToast("已清空第 \(pageIndex + 1) 页手写批注")
                    },
                    onHighlight: { color in applyPDFHighlight(color: color) },
                    onCopy: {
                        UIPasteboard.general.string = selectedPDFText
                        hostedPDFView?.clearSelection()
                        selectedPDFText = ""
                        showPDFToast("已复制选中文本")
                    },
                    onAskAI: {
                        aiInitialQuery = "请帮我精读并解释这段 PDF 摘录：\n「\(String(selectedPDFText.prefix(260)))」"
                        hostedPDFView?.clearSelection()
                        selectedPDFText = ""
                        showAICompanion = true
                    },
                    onDismissSelection: {
                        hostedPDFView?.clearSelection()
                        selectedPDFText = ""
                    }
                )
            }
        }
        .onGeometryChange(for: CGSize.self) { proxy in
            proxy.size
        } action: { newSize in
            if newSize.width > 0, newSize.height > 0,
               abs(viewportSize.width - newSize.width) > 2 || abs(viewportSize.height - newSize.height) > 2 {
                viewportSize = newSize
            }
        }
        .background {
            PDFKeyboardShortcutsView(
                onPrevPage: {
                    let step = effectiveTwoUpSpread ? 2 : 1
                    pageIndex = max(0, pageIndex - step)
                },
                onNextPage: {
                    let step = effectiveTwoUpSpread ? 2 : 1
                    pageIndex = min(max(0, pageCount - 1), pageIndex + step)
                },
                onSearch: {
                    showSearch = true
                    searchController?.search(searchQuery)
                },
                onToggleTOC: { showTOC.toggle() },
                onClose: { closePDF() }
            )
        }
        .animation(AppMotion.snappy, value: showHUD)
        .animation(AppMotion.gentle, value: tintMode)
        .animation(AppMotion.gentle, value: smartLayoutMode)
        .eyeCareDisplay(eyeCare, surface: .reader)
        .statusBarHidden(settings.hideStatusBarWhileReading && !showHUD)
        .preferredColorScheme(settings.effectiveIsDark ? .dark : .light)
    }

    private var hud: some View {
        VStack {
            if showHUD {
                HStack(spacing: 10) {
                    Button { closePDF() } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(palette.inkPrimary)
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                            .liquidGlassSurface(palette, in: Circle(), interactive: true)
                    }
                    .buttonStyle(.plain)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(book.title)
                            .font(.bookSerif(size: 14, weight: .semibold))
                            .foregroundStyle(palette.inkPrimary)
                            .lineLimit(1)
                        Text("\(pageIndex + 1) / \(max(1, pageCount))")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(palette.inkMuted)
                    }
                    Spacer()
                    hudButton("list.bullet", label: "PDF 目录与书签") { showTOC = true }
                    hudButton(PDFPageBookmarks.contains(book: book, pageIndex: pageIndex) ? "bookmark.fill" : "bookmark", label: PDFPageBookmarks.contains(book: book, pageIndex: pageIndex) ? "取消当前页书签" : "添加当前页书签") { toggleBookmark() }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .liquidGlassSurface(palette, in: Capsule())
                .adaptiveHUDWidth()
                .padding(.horizontal, 14)
                .padding(.top, 6)
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            Spacer()

            if showHUD {
                VStack(spacing: 0) {
                    if isWideViewport, let pdfView = hostedPDFView, pageCount > 1, smartLayoutMode == .original || smartLayoutMode == .autoCropMargins {
                        PDFThumbnailStripView(pdfView: pdfView)
                            .frame(height: 54)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 4)
                            .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .adaptiveHUDWidth()
                            .padding(.horizontal, 14)
                            .padding(.bottom, 6)
                    }

                    HStack(spacing: 18) {
                        hudButton("magnifyingglass", label: "搜索 PDF 正文") {
                            showSearch = true
                            searchController?.search(searchQuery)
                        }
                        hudButton(
                            annotatedPages.contains(pageIndex) ? "pencil.tip.crop.circle.badge.plus" : "pencil.tip.crop.circle",
                            label: "PencilKit 手写批注"
                        ) {
                            if smartLayoutMode == .twoColumnGuided || smartLayoutMode == .reflowText {
                                smartLayoutMode = .original
                            }
                            hostedPDFView?.clearSelection()
                            selectedPDFText = ""
                            showHUD = false
                            isInkMode = true
                        }
                        Menu {
                            Picker("排版模式", selection: $smartLayoutMode) {
                                ForEach(PDFSmartLayoutMode.allCases) { mode in
                                    Label(mode.label, systemImage: mode.systemImage).tag(mode)
                                }
                            }
                            Divider()
                            Button {
                                autoTwoUpInLandscape.toggle()
                            } label: {
                                Label("iPad 横屏双页并排", systemImage: autoTwoUpInLandscape ? "checkmark.circle.fill" : "circle")
                            }
                        } label: {
                            Image(systemName: smartLayoutMode.systemImage)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(smartLayoutMode == .original ? palette.inkPrimary : palette.accent)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("排版模式：\(smartLayoutMode.label)")
                        Menu {
                            Picker("翻页方式", selection: $readingMode) {
                                ForEach(PDFReadingMode.allCases) { mode in Text(mode.label).tag(mode) }
                            }
                        } label: {
                            Image(systemName: readingMode == .verticalContinuous ? "scroll" : "book.pages")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(palette.inkPrimary)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("翻页方式：\(readingMode.label)")
                        Menu {
                            Picker("纸色", selection: $tintMode) {
                                ForEach(PDFContentAppearance.allCases) { mode in Text(mode.label).tag(mode) }
                            }
                        } label: {
                            Image(systemName: tintMode == .night ? "moon.fill" : "sun.max")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(palette.accent)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("纸色：\(tintMode.label)")
                    }
                    .padding(.horizontal, 12)
                    .liquidGlassSurface(palette, in: Capsule())
                    .padding(.bottom, 8)

                    if pageCount > 1 {
                        Slider(
                            value: Binding(
                                get: { scrubbingPageIndex ?? Double(pageIndex) },
                                set: { scrubbingPageIndex = $0 }
                            ),
                            in: 0...Double(max(1, pageCount - 1)),
                            step: 1,
                            onEditingChanged: { editing in
                                if !editing, let target = scrubbingPageIndex {
                                    scrubbingPageIndex = nil
                                    pageIndex = min(max(0, Int(target.rounded())), pageCount - 1)
                                }
                            }
                        )
                        .tint(palette.accent)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .liquidGlassSurface(palette, in: Capsule())
                        .padding(.horizontal, 20)
                        .padding(.bottom, 10)
                    }
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .allowsHitTesting(showHUD)
    }

    private var tocSheet: some View {
        NavigationStack {
            VStack(spacing: 12) {
                StudyPageHeader(subtitle: book.title, title: "PDF 导航", palette: palette)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20)
                Picker("导航内容", selection: $navigationTab) {
                    ForEach(NavigationTab.allCases) { tab in Text(tab.rawValue).tag(tab) }
                }
                .pickerStyle(.segmented).padding(.horizontal, 20)
                List {
                    if navigationTab == .outline {
                        if outline.isEmpty {
                            emptyRow("此 PDF 没有内嵌目录", detail: "仍可通过书签、搜索或底部进度条跳页")
                        }
                        ForEach(Array(outline.enumerated()), id: \.offset) { _, entry in
                            navigationRow(title: entry.title, page: entry.pageIndex) {
                                selectedSearchResult = nil
                                pageIndex = entry.pageIndex
                                showTOC = false
                            }
                        }
                    } else {
                        if pageBookmarks.isEmpty { emptyRow("还没有书签", detail: "在阅读页顶部标记当前页") }
                        ForEach(pageBookmarks) { bookmark in
                            navigationRow(title: bookmark.chapterTitle, page: bookmark.chapterIndex) {
                                selectedSearchResult = nil
                                pageIndex = bookmark.chapterIndex
                                showTOC = false
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .animation(AppMotion.snappy, value: navigationTab)
            }
            .studyCanvas(palette)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { showTOC = false }.foregroundStyle(palette.accent)
                }
            }
        }
    }

    private var searchSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                StudyPageHeader(subtitle: book.title, title: "搜索 PDF", palette: palette)
                    .padding(.horizontal, 20)
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(palette.inkMuted)
                    TextField("搜索正文", text: $searchQuery)
                        .foregroundStyle(palette.inkPrimary)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityIdentifier("pdf.search.query")
                }
                .padding(14).studyCard(palette).padding(.horizontal, 20)
                if searchController?.isSearching == true {
                    ProgressView("正在搜索…").tint(palette.accent)
                        .foregroundStyle(palette.inkSecondary).padding(.horizontal, 20)
                }
                List {
                    if let searchController {
                        if searchController.results.isEmpty && !searchController.isSearching {
                            emptyRow(searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "输入关键词搜索" : "未找到匹配文字", detail: "扫描图片型 PDF 可能没有可搜索的文本层")
                        }
                        ForEach(searchController.results) { result in
                            Button {
                                selectedSearchResult = result
                                pageIndex = result.pageIndex
                                showSearch = false
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("第\(result.pageIndex + 1)页")
                                        .font(.system(size: 12, design: .monospaced)).foregroundStyle(palette.accent)
                                    Text(result.excerpt).font(.subheadline).lineLimit(3).foregroundStyle(palette.inkPrimary)
                                }
                                .studyListRow(palette)
                            }.buttonStyle(.plain)
                        }
                        if searchController.reachedLimit {
                            emptyRow("已显示前 \(searchController.results.count) 个命中页", detail: "每页展示首个匹配；请细化关键词以缩小范围")
                        }
                    }
                }
                .listStyle(.plain).scrollContentBackground(.hidden)
            }
            .studyCanvas(palette)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { showSearch = false }.foregroundStyle(palette.accent)
                }
            }
            .onChange(of: searchQuery) { _, query in searchController?.search(query) }
        }
    }

    private var pageBookmarks: [Bookmark] {
        book.bookmarks.filter { (0..<pageCount).contains($0.chapterIndex) && $0.positionKind != .audioSeconds && $0.positionKind != .ttsParagraph }
            .sorted { $0.chapterIndex < $1.chapterIndex }
    }

    private func toggleBookmark() {
        do {
            try PDFPageBookmarks.toggle(book: book, pageIndex: pageIndex, pageCount: pageCount, excerpt: document?.page(at: pageIndex)?.string ?? "", context: modelContext)
        } catch { bookmarkError = error.localizedDescription }
    }

    private func hudButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold))
                .foregroundStyle(palette.inkPrimary).frame(width: 44, height: 44)
                .contentShape(Circle())
                .liquidGlassSurface(palette, in: Circle(), interactive: true)
        }
        .buttonStyle(.plain).accessibilityLabel(label)
    }

    private func navigationRow(title: String, page: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).font(.bookSerif(size: 16)).foregroundStyle(palette.inkPrimary)
                Spacer()
                Text("\(page + 1)").font(.system(size: 11, design: .monospaced)).foregroundStyle(palette.inkMuted)
            }
            .studyListRow(palette, highlighted: page == pageIndex)
        }.buttonStyle(.plain)
    }

    private func emptyRow(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.bookSerif(size: 17)).foregroundStyle(palette.inkPrimary)
            Text(detail).font(.footnote).foregroundStyle(palette.inkSecondary)
        }.studyListRow(palette)
    }

    private struct LoadedPDFResult: @unchecked Sendable {
        let document: PDFDocument
        let outline: [(title: String, pageIndex: Int)]
    }

    private func load() async {
        let targetURL = pdfURL
        let loaded: LoadedPDFResult? = await Task.detached(priority: .userInitiated) {
            guard let document = PDFDocument(url: targetURL), document.pageCount > 0 else { return nil }
            let outline = LocalPDFProvider.flattenOutline(document)
            return LoadedPDFResult(document: document, outline: outline)
        }.value
        guard !Task.isCancelled else { return }
        guard let loaded else {
            loadError = "PDF 无法打开，文件可能已损坏或被移动"
            return
        }
        let document = loaded.document
        pageCount = document.pageCount
        self.document = document
        searchController = PDFSearchController(document: document)
        outline = loaded.outline
        annotatedPages = PDFInkAnnotationStore.annotatedPageIndices(bookID: book.id)
        // Restore the saved position, unless an explicit jump was requested.
        let saved = min(max(0, book.currentChapterIndex), document.pageCount - 1)
        pageIndex = min(max(0, initialPageIndex ?? saved), document.pageCount - 1)
        if book.sourceType == .localPDF {
            var changed = false
            if book.totalChapters != document.pageCount {
                book.totalChapters = document.pageCount
                changed = true
            }
            if book.currentChapterIndex != pageIndex {
                book.currentChapterIndex = pageIndex
                changed = true
            }
            if changed {
                book.lastReadAt = .now
                try? modelContext.save()
            }
        }
    }

    private func syncPDFIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = isPDFVisible && settings.keepScreenAwake && !appPrivacyLocked && !ttsPlayer.isPrivacyLocked
    }

    private func applyPDFHighlight(color: HighlightInkColor) {
        guard let document, let selection = hostedPDFView?.currentSelection else { return }
        if PDFTextHighlightService.applyHighlight(
            selection: selection,
            document: document,
            pdfURL: pdfURL,
            book: book,
            pageIndex: pageIndex,
            color: color,
            modelContext: modelContext
        ) != nil {
            hostedPDFView?.clearSelection()
            selectedPDFText = ""
            showPDFToast("已高亮并摘录到书房手帐")
        }
    }

    private func showPDFToast(_ message: String) {
        pdfToastTask?.cancel()
        withAnimation(AppMotion.snappy) {
            pdfToastMessage = message
        }
        pdfToastTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            withAnimation(AppMotion.snappy) {
                pdfToastMessage = nil
            }
        }
    }

    private func persistProgress() {
        guard loadError == nil, pageCount > 0 else { return }
        if book.sourceType == .localPDF, book.totalChapters != pageCount {
            book.totalChapters = pageCount
        }
        book.currentChapterIndex = min(max(0, pageIndex), pageCount - 1)
        book.lastReadAt = .now
        try? modelContext.save()
    }
}

/// Thin `PDFKit` bridge: renders a page, forwards single taps, and reports page changes back.
private struct PDFKitView: UIViewRepresentable {
    let document: PDFDocument
    let bookID: UUID
    @Binding var pageIndex: Int
    let mode: PDFReadingMode
    var twoUpSpread: Bool = false
    let autoCropMargins: Bool
    let background: Color
    let selectionColor: Color
    let searchResult: PDFSearchResult?
    var onPDFViewReady: ((PDFView) -> Void)? = nil
    let onSingleTap: () -> Void

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.document = document
        view.backgroundColor = UIColor(background)
        view.pageShadowsEnabled = true
        if autoCropMargins {
            applyCropPreference(to: document, in: view, around: pageIndex, enabled: true, relayoutOnComplete: true, coordinator: context.coordinator)
            context.coordinator.lastCroppedPageIndex = pageIndex
        }
        applyDisplayMode(to: view, pageIndex: pageIndex)
        context.coordinator.appliedMode = mode
        context.coordinator.appliedTwoUp = twoUpSpread
        context.coordinator.appliedAutoCrop = autoCropMargins

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap))
        // Only single taps toggle the HUD; PDF selection/link interactions keep their own recognizers.
        tap.numberOfTapsRequired = 1
        view.addGestureRecognizer(tap)
        context.coordinator.pdfView = view
        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.pageDidChange(_:)),
            name: .PDFViewPageChanged,
            object: view
        )
        let ready = onPDFViewReady
        Task { @MainActor in
            ready?(view)
        }
        return view
    }

    private func applyDisplayMode(to view: PDFView, pageIndex: Int) {
        if twoUpSpread {
            let isPaged = (mode != .verticalContinuous)
            view.displayMode = isPaged ? .twoUp : .twoUpContinuous
            view.displayDirection = isPaged ? .horizontal : .vertical
            view.displaysAsBook = true
            view.usePageViewController(false)
            view.autoScales = true
            if let page = view.document?.page(at: pageIndex) {
                view.go(to: page)
            }
        } else {
            mode.apply(to: view, pageIndex: pageIndex)
        }
    }

    func updateUIView(_ view: PDFView, context: Context) {
        context.coordinator.pageIndex = $pageIndex
        context.coordinator.isApplyingPageIndex = true
        defer { context.coordinator.isApplyingPageIndex = false }
        view.backgroundColor = UIColor(background)
        guard let document = view.document, document.pageCount > 0 else { return }
        let clamped = min(max(0, pageIndex), document.pageCount - 1)
        let autoCropToggled = context.coordinator.appliedAutoCrop != autoCropMargins
        let needsWindowCrop = autoCropMargins && context.coordinator.lastCroppedPageIndex != clamped
        if autoCropToggled || needsWindowCrop {
            applyCropPreference(
                to: document,
                in: view,
                around: clamped,
                enabled: autoCropMargins,
                relayoutOnComplete: autoCropToggled,
                coordinator: context.coordinator
            )
            context.coordinator.appliedAutoCrop = autoCropMargins
            context.coordinator.lastCroppedPageIndex = autoCropMargins ? clamped : nil
            if autoCropToggled && !autoCropMargins {
                view.layoutDocumentView()
                view.autoScales = true
            }
        }
        if context.coordinator.appliedMode != mode || context.coordinator.appliedTwoUp != twoUpSpread {
            applyDisplayMode(to: view, pageIndex: clamped)
            context.coordinator.appliedMode = mode
            context.coordinator.appliedTwoUp = twoUpSpread
        }
        let currentIndex = view.currentPage.map { document.index(for: $0) }
        if currentIndex != clamped, let target = document.page(at: clamped) {
            view.go(to: target)
        }
        if let searchResult, context.coordinator.appliedSelection !== searchResult.selection {
            searchResult.selection.color = UIColor(selectionColor)
            view.setCurrentSelection(searchResult.selection, animate: false)
            view.go(to: searchResult.selection)
            context.coordinator.appliedSelection = searchResult.selection
        } else if searchResult == nil, context.coordinator.appliedSelection != nil {
            view.clearSelection()
            context.coordinator.appliedSelection = nil
        }
    }

    static func dismantleUIView(_ view: PDFView, coordinator: Coordinator) {
        coordinator.cropTask?.cancel()
        coordinator.cropTask = nil
        NotificationCenter.default.removeObserver(coordinator, name: .PDFViewPageChanged, object: view)
        coordinator.pdfView = nil
    }

    func makeCoordinator() -> Coordinator { Coordinator(pageIndex: $pageIndex, onSingleTap: onSingleTap) }

    private struct SendablePDFPageWork: @unchecked Sendable {
        let index: Int
        let page: PDFPage
        let cacheKey: String
    }

    private func applyCropPreference(
        to document: PDFDocument,
        in view: PDFView,
        around centerIndex: Int,
        enabled: Bool,
        relayoutOnComplete: Bool,
        coordinator: Coordinator
    ) {
        coordinator.cropTask?.cancel()
        coordinator.cropTask = nil
        if enabled {
            let lower = max(0, centerIndex - 2)
            let upper = min(document.pageCount - 1, centerIndex + 3)
            guard lower <= upper else { return }
            var pending: [SendablePDFPageWork] = []
            for idx in lower...upper {
                guard let page = document.page(at: idx) else { continue }
                if coordinator.originalCropBoxes[idx] == nil {
                    coordinator.originalCropBoxes[idx] = page.bounds(for: .cropBox)
                }
                pending.append(SendablePDFPageWork(index: idx, page: page, cacheKey: "\(bookID.uuidString)-p\(idx)"))
            }
            guard !pending.isEmpty else { return }
            coordinator.cropTask = Task.detached(priority: .userInitiated) { [weak view] in
                var computed: [(Int, PDFPage, CGRect)] = []
                for item in pending {
                    if Task.isCancelled { return }
                    let box = PDFSmartReflowEngine.shared.pdfCropBox(for: item.page, cacheKey: item.cacheKey)
                    computed.append((item.index, item.page, box))
                }
                guard !Task.isCancelled else { return }
                let results = computed
                await MainActor.run {
                    guard !Task.isCancelled, let view else { return }
                    for (_, page, box) in results {
                        page.setBounds(box, for: .cropBox)
                    }
                    if relayoutOnComplete {
                        view.layoutDocumentView()
                        view.autoScales = true
                    }
                }
            }
        } else {
            for (idx, originalBox) in coordinator.originalCropBoxes {
                document.page(at: idx)?.setBounds(originalBox, for: .cropBox)
            }
            coordinator.originalCropBoxes.removeAll()
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        var pageIndex: Binding<Int>
        var isApplyingPageIndex = false
        var appliedMode: PDFReadingMode?
        var appliedTwoUp: Bool = false
        var appliedAutoCrop: Bool = false
        var lastCroppedPageIndex: Int?
        var originalCropBoxes: [Int: CGRect] = [:]
        var cropTask: Task<Void, Never>?
        var appliedSelection: PDFSelection?
        let onSingleTap: () -> Void
        weak var pdfView: PDFView?

        init(pageIndex: Binding<Int>, onSingleTap: @escaping () -> Void) {
            self.pageIndex = pageIndex
            self.onSingleTap = onSingleTap
        }

        deinit { NotificationCenter.default.removeObserver(self) }

        @objc func pageDidChange(_ notification: Notification) {
            guard !isApplyingPageIndex, let view = pdfView,
                  let document = view.document, let current = view.currentPage else { return }
            let index = document.index(for: current)
            guard (0..<document.pageCount).contains(index), pageIndex.wrappedValue != index else { return }
            pageIndex.wrappedValue = index
        }

        @objc func handleTap() { onSingleTap() }
    }
}

/// Native `PDFThumbnailView` horizontal scrub bar for iPad wide-screen PDF navigation.
private struct PDFThumbnailStripView: UIViewRepresentable {
    let pdfView: PDFView

    func makeUIView(context: Context) -> PDFThumbnailView {
        let thumb = PDFThumbnailView()
        thumb.backgroundColor = .clear
        thumb.layoutMode = .horizontal
        thumb.thumbnailSize = CGSize(width: 30, height: 42)
        thumb.pdfView = pdfView
        return thumb
    }

    func updateUIView(_ uiView: PDFThumbnailView, context: Context) {
        if uiView.pdfView !== pdfView {
            uiView.pdfView = pdfView
        }
    }
}
