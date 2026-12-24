import SwiftUI
import UIKit

/// Monthly Reading Report Workshop:
/// - 3 built-in native templates (书房月刊 / 液态 Bento / 书签票根)
/// - Standalone custom HTML/CSS template library (not bundled in ThemePack) with AI prompt generator
/// - Month switcher, paper backdrop switcher, privacy toggle, and 3x Retina PNG export.
struct MonthlyReportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    private let sessions: [ReadingSessionSnapshot]
    private let books: [Book]
    private let noteEntries: [(monthKey: String, excerpt: String)]
    private let fallbackStaticReport: MonthlyReadingReport?

    @State private var store = MonthlyReportTemplateStore.shared
    @State private var selectedMonthKey: String
    @State private var coversByBookKey: [String: UIImage] = [:]
    @State private var coverDataURLByBookKey: [String: String] = [:]
    @State private var customHTMLImage: UIImage?
    @State private var isRenderingCustomHTML = false
    @State private var renderNonce = 0
    @State private var showCustomStudio = false
    @State private var exportMessage: String?
    @State private var shareItem: ShareItem?

    private struct ShareItem: Identifiable {
        let id = UUID()
        let url: URL
    }

    init(
        sessions: [ReadingSessionSnapshot],
        books: [Book],
        notes: [LocalReaderNote],
        initialMonthKey: String? = nil
    ) {
        self.sessions = sessions
        self.books = books
        self.noteEntries = notes.map { note in
            let text = note.paragraphExcerpt.isEmpty ? note.content : note.paragraphExcerpt
            return (MonthlyReportCalculator.monthKey(for: note.createdAt), text)
        }
        self.fallbackStaticReport = nil
        let initial = initialMonthKey ?? MonthlyReportCalculator.monthKey(for: .now)
        _selectedMonthKey = State(initialValue: initial)
    }

    /// Backward-compatible initializer for previews or direct static report presentation.
    init(report: MonthlyReadingReport) {
        self.sessions = []
        self.books = []
        self.noteEntries = []
        self.fallbackStaticReport = report
        _selectedMonthKey = State(initialValue: report.monthKey)
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var availableMonths: [String] {
        if let staticReport = fallbackStaticReport {
            return [staticReport.monthKey]
        }
        return MonthlyReportCalculator.availableMonthKeys(sessions: sessions)
    }

    private var activeReport: MonthlyReadingReport {
        if let staticReport = fallbackStaticReport {
            return staticReport
        }
        let monthNotes = noteEntries
            .filter { $0.monthKey == selectedMonthKey }
            .map(\.excerpt)
        let tasteTags = TasteProfileStore.shared.topPreferredTags.prefix(2).map(\.tag)
        return MonthlyReportCalculator.report(
            monthKey: selectedMonthKey,
            sessions: sessions,
            noteContents: monthNotes,
            extraTasteTags: Array(tasteTags)
        )
    }

    private var posterTheme: MonthlyReportPosterTheme {
        MonthlyReportPosterTheme.resolve(
            paperStyle: store.preferences.paperStyle,
            palette: palette,
            colorScheme: colorScheme
        )
    }

    private var currentMonthIndex: Int {
        availableMonths.firstIndex(of: selectedMonthKey) ?? 0
    }

    private var coverLoadTaskID: String {
        let keys = activeReport.topBooks.map(\.id).joined(separator: ",")
        return "\(activeReport.monthKey)|\(keys)|\(store.preferences.hideBookList ? 1 : 0)"
    }

    private var customHTMLTaskID: String {
        guard let custom = store.activeCustomTemplate() else { return "native" }
        let p = store.preferences
        return "\(custom.id.uuidString)|\(custom.updatedAt.timeIntervalSince1970)|\(activeReport.monthKey)|\(p.paperStyle.rawValue)|\(p.customSubtitle)|\(p.customSealText)|\(p.hideBookList)|\(p.hiddenModules.map(\.rawValue).joined(separator: ","))|\(coverDataURLByBookKey.count)|\(colorScheme == .dark ? 1 : 0)|\(renderNonce)"
    }

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: [palette.canvasTop, palette.canvasBottom],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 14) {
                        MonthlyReportPosterStage(
                            report: activeReport,
                            preferences: store.preferences,
                            theme: posterTheme,
                            coversByBookKey: coversByBookKey,
                            customTemplate: store.activeCustomTemplate(),
                            customHTMLImage: customHTMLImage,
                            isRenderingCustomHTML: isRenderingCustomHTML,
                            palette: palette
                        )
                        .shadow(color: palette.shelfShadow.opacity(0.65), radius: 18, y: 8)
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .padding(.bottom, 16)

                        if let exportMessage {
                            Text(exportMessage)
                                .font(.caption)
                                .foregroundStyle(palette.inkMuted)
                                .padding(.bottom, 8)
                        }
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(palette.accent)
                }
                ToolbarItem(placement: .principal) {
                    monthSwitcherTitle
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存图片") { exportPoster() }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.accent)
                }
            }
            .safeAreaInset(edge: .bottom) {
                MonthlyReportControlDock(
                    store: store,
                    palette: palette,
                    onOpenCustomStudio: { showCustomStudio = true },
                    onInvalidateCustom: { renderNonce += 1 }
                )
                .padding(.horizontal, 14)
                .padding(.bottom, 6)
            }
            .sheet(isPresented: $showCustomStudio) {
                MonthlyReportCustomStudioSheet(
                    store: store,
                    report: activeReport,
                    onTemplateChanged: {
                        HTMLWidgetSnapshotEngine.shared.invalidateAll()
                        renderNonce += 1
                    }
                )
            }
            .sheet(item: $shareItem) { item in
                BookExportShareSheet(url: item.url, onComplete: { shareItem = nil })
            }
            .task(id: coverLoadTaskID) {
                await loadCoversForActiveReport()
            }
            .task(id: customHTMLTaskID) {
                await renderCustomHTMLIfNeeded()
            }
        }
    }

    @ViewBuilder
    private var monthSwitcherTitle: some View {
        if availableMonths.count > 1 {
            let canGoOlder = currentMonthIndex + 1 < availableMonths.count
            let canGoNewer = currentMonthIndex > 0
            HStack(spacing: 8) {
                Button {
                    guard canGoOlder else { return }
                    withAnimation(AppMotion.snappy) {
                        selectedMonthKey = availableMonths[currentMonthIndex + 1]
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(canGoOlder ? palette.inkPrimary : palette.inkMuted.opacity(0.4))
                        .frame(width: 28, height: 28)
                }
                .disabled(!canGoOlder)
                .buttonStyle(.plain)

                Text(activeReport.displayYearMonthTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .monospacedDigit()

                Button {
                    guard canGoNewer else { return }
                    withAnimation(AppMotion.snappy) {
                        selectedMonthKey = availableMonths[currentMonthIndex - 1]
                    }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(canGoNewer ? palette.inkPrimary : palette.inkMuted.opacity(0.4))
                        .frame(width: 28, height: 28)
                }
                .disabled(!canGoNewer)
                .buttonStyle(.plain)
            }
        } else {
            Text("书房月报 · \(activeReport.displayYearMonthTitle)")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)
        }
    }

    // MARK: - Async Book Cover Loading & Downscaled Base64 Encoding

    private func loadCoversForActiveReport() async {
        guard !store.preferences.hideBookList else { return }
        let report = activeReport
        guard !report.topBooks.isEmpty else {
            coversByBookKey = [:]
            coverDataURLByBookKey = [:]
            return
        }

        let bookByID = Dictionary(books.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let bookByCleanTitle = Dictionary(
            books.map { (MonthlyReportCalculator.cleanDisplayTitle($0.title), $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var loadedImages: [String: UIImage] = [:]
        var loadedDataURLs: [String: String] = [:]

        for entry in report.topBooks {
            if Task.isCancelled { return }
            let matchedBook = entry.bookID.flatMap { bookByID[$0] }
                ?? bookByCleanTitle[MonthlyReportCalculator.cleanDisplayTitle(entry.rawTitle)]
            guard let book = matchedBook else { continue }

            var img: UIImage?
            if let localRel = book.coverLocalPath, !localRel.isEmpty {
                img = await LocalCoverImageCache.loadImage(
                    bookID: book.id,
                    relativePath: localRel,
                    isCBZ: book.sourceType == .localCBZ
                )
            }
            if img == nil, let remoteStr = book.coverRemoteURL, !remoteStr.isEmpty {
                img = await CoverImageCache.shared.loadImage(for: remoteStr, referer: book.sourceIdentifier)
            }
            if let img {
                loadedImages[entry.id] = img
                if let thumb = Self.downscaleThumbnail(img, maxPixelWidth: 120),
                   let jpeg = thumb.jpegData(compressionQuality: 0.72) {
                    loadedDataURLs[entry.id] = "data:image/jpeg;base64,\(jpeg.base64EncodedString())"
                }
            }
        }

        if !Task.isCancelled {
            coversByBookKey = loadedImages
            coverDataURLByBookKey = loadedDataURLs
        }
    }

    private static func downscaleThumbnail(_ image: UIImage, maxPixelWidth: CGFloat) -> UIImage? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let targetWidth = min(maxPixelWidth, size.width)
        let ratio = targetWidth / size.width
        let targetSize = CGSize(width: round(size.width * ratio), height: round(size.height * ratio))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }

    // MARK: - Custom HTML/CSS Offscreen Snapshot Rendering

    private func renderCustomHTMLIfNeeded() async {
        guard let custom = store.activeCustomTemplate() else {
            customHTMLImage = nil
            isRenderingCustomHTML = false
            return
        }
        isRenderingCustomHTML = true
        let tokens = posterTheme.htmlTokens
        let doc = MonthlyReportHTMLBuilder.buildDocument(
            template: custom,
            report: activeReport,
            preferences: store.preferences,
            tokens: tokens,
            coverDataByBookKey: coverDataURLByBookKey
        )
        let cacheKey = "monthlyReport|\(custom.id.uuidString)|\(doc.hashValue)|\(tokens.isDark ? 1 : 0)"
        let image = await HTMLWidgetSnapshotEngine.shared.renderFullHTMLDocument(
            cacheKey: cacheKey,
            document: doc,
            width: 390,
            minHeight: 480,
            maxHeight: 1500,
            isDark: tokens.isDark
        )
        if !Task.isCancelled {
            customHTMLImage = image
            isRenderingCustomHTML = false
        }
    }

    // MARK: - 3x Retina PNG Export

    @MainActor
    private func exportPoster() {
        let exportImage: UIImage?
        if store.activeCustomTemplate() != nil {
            exportImage = customHTMLImage
        } else {
            let exportView = MonthlyReportNativeExportCanvas(
                report: activeReport,
                preferences: store.preferences,
                theme: posterTheme,
                coversByBookKey: coversByBookKey
            )
            .frame(width: 390)
            let renderer = ImageRenderer(content: exportView)
            renderer.scale = 3.0
            exportImage = renderer.uiImage
        }

        guard let image = exportImage else {
            exportMessage = store.activeCustomTemplate() != nil ? "自定义模板正在渲染，请稍后再试" : "图片生成失败"
            return
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("观页月报-\(activeReport.monthKey).png")
        guard let pngData = image.pngData(),
              (try? pngData.write(to: url, options: .atomic)) != nil else {
            exportMessage = "图片保存失败"
            return
        }
        exportMessage = nil
        shareItem = ShareItem(url: url)
    }
}

// MARK: - Poster Stage Child View (Keeps MonthlyReportSheet.Body well under 8 KB)

private struct MonthlyReportPosterStage: View {
    let report: MonthlyReadingReport
    let preferences: MonthlyReportPreferences
    let theme: MonthlyReportPosterTheme
    let coversByBookKey: [String: UIImage]
    let customTemplate: MonthlyReportHTMLTemplate?
    let customHTMLImage: UIImage?
    let isRenderingCustomHTML: Bool
    let palette: AppSkinPalette

    var body: some View {
        if let customTemplate {
            ZStack {
                if let customHTMLImage {
                    Image(uiImage: customHTMLImage)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .strokeBorder(palette.cardBorder, lineWidth: 0.8)
                        )
                } else {
                    VStack(spacing: 12) {
                        ProgressView()
                            .tint(palette.accent)
                        Text(isRenderingCustomHTML ? "正在渲染「\(customTemplate.name)」…" : "模板渲染失败，请检查 HTML/CSS")
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 520)
                    .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                }

                if isRenderingCustomHTML && customHTMLImage != nil {
                    ProgressView()
                        .tint(palette.accent)
                        .padding(10)
                        .background(palette.cardSurface.opacity(0.9), in: Circle())
                }
            }
        } else {
            switch preferences.selectedNativeTemplate ?? .studyJournal {
            case .studyJournal:
                MonthlyReportStudyJournalCard(
                    report: report,
                    preferences: preferences,
                    theme: theme,
                    coversByBookKey: coversByBookKey
                )
            case .liquidBento:
                MonthlyReportLiquidBentoCard(
                    report: report,
                    preferences: preferences,
                    theme: theme,
                    coversByBookKey: coversByBookKey
                )
            case .ticketStub:
                MonthlyReportTicketStubCard(
                    report: report,
                    preferences: preferences,
                    theme: theme,
                    coversByBookKey: coversByBookKey
                )
            }
        }
    }
}

/// Export wrapper giving the ticket stub / native poster a clean outer margin when saved as PNG.
private struct MonthlyReportNativeExportCanvas: View {
    let report: MonthlyReadingReport
    let preferences: MonthlyReportPreferences
    let theme: MonthlyReportPosterTheme
    let coversByBookKey: [String: UIImage]

    var body: some View {
        let selected = preferences.selectedNativeTemplate ?? .studyJournal
        Group {
            switch selected {
            case .studyJournal:
                MonthlyReportStudyJournalCard(
                    report: report,
                    preferences: preferences,
                    theme: theme,
                    coversByBookKey: coversByBookKey
                )
            case .liquidBento:
                MonthlyReportLiquidBentoCard(
                    report: report,
                    preferences: preferences,
                    theme: theme,
                    coversByBookKey: coversByBookKey
                )
            case .ticketStub:
                ZStack {
                    theme.ink.opacity(theme.isDark ? 0.14 : 0.10)
                    MonthlyReportTicketStubCard(
                        report: report,
                        preferences: preferences,
                        theme: theme,
                        coversByBookKey: coversByBookKey
                    )
                    .padding(14)
                }
            }
        }
    }
}

// MARK: - Bottom Floating Liquid Glass Control Dock

private struct MonthlyReportControlDock: View {
    @Bindable var store: MonthlyReportTemplateStore
    let palette: AppSkinPalette
    let onOpenCustomStudio: () -> Void
    let onInvalidateCustom: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            // Row 1: 3 Native Templates + Custom HTML Templates + Studio button
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(MonthlyReportNativeTemplate.allCases) { native in
                        let active = store.preferences.selectedTemplateID == native.rawValue
                        templateChip(
                            title: native.displayName,
                            icon: native.systemIcon,
                            active: active
                        ) {
                            withAnimation(AppMotion.snappy) {
                                store.selectNative(native)
                            }
                        }
                    }

                    ForEach(store.allHTMLTemplates) { custom in
                        let active = store.preferences.selectedTemplateID == custom.selectionKey
                        templateChip(
                            title: custom.name,
                            icon: "chevron.left.forwardslash.chevron.right",
                            active: active
                        ) {
                            withAnimation(AppMotion.snappy) {
                                store.selectCustom(custom)
                                onInvalidateCustom()
                            }
                        }
                    }

                    Button(action: onOpenCustomStudio) {
                        Label("自定义 / AI", systemImage: "sparkles")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 36)
                            .background(palette.accent.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            // Row 2: Paper swatches + Quick Hide Book List toggle + Tweaks button
            HStack(spacing: 8) {
                ForEach(MonthlyReportPaperStyle.allCases) { style in
                    let active = store.preferences.paperStyle == style
                    Button {
                        withAnimation(AppMotion.snappy) {
                            store.preferences.paperStyle = style
                            onInvalidateCustom()
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(paperSwatchColor(style))
                                .frame(width: 10, height: 10)
                                .overlay(
                                    Circle().strokeBorder(palette.inkPrimary.opacity(0.28), lineWidth: 0.7)
                                )
                            Text(style.displayName)
                                .font(.caption2.weight(active ? .semibold : .regular))
                                .foregroundStyle(active ? palette.inkPrimary : palette.inkSecondary)
                        }
                        .padding(.horizontal, 9)
                        .frame(minHeight: 34)
                        .background(
                            active ? palette.cardElevated : .clear,
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
                }

                Spacer(minLength: 2)

                Button {
                    withAnimation(AppMotion.snappy) {
                        store.preferences.hideBookList.toggle()
                        onInvalidateCustom()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: store.preferences.hideBookList ? "eye.slash.fill" : "eye")
                            .font(.caption2)
                        Text("隐藏书单")
                            .font(.caption2.weight(.medium))
                    }
                    .foregroundStyle(store.preferences.hideBookList ? palette.primaryButtonFg : palette.inkSecondary)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 34)
                    .background(
                        store.preferences.hideBookList ? palette.primaryButtonBg : palette.cardElevated,
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func templateChip(title: String, icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.caption.weight(active ? .semibold : .medium))
                .foregroundStyle(active ? palette.primaryButtonFg : palette.inkPrimary)
                .padding(.horizontal, 12)
                .frame(minHeight: 36)
                .background(
                    active ? palette.primaryButtonBg : palette.cardElevated,
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
    }

    private func paperSwatchColor(_ style: MonthlyReportPaperStyle) -> Color {
        switch style {
        case .followTheme: return palette.accent
        case .warmPaper: return AppSkinPalette.QuotePaperColors.parchment.paper
        case .midnightInk: return AppSkinPalette.QuotePaperColors.walnutNight.paper
        }
    }
}
