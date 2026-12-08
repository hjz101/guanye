import PDFKit
import SwiftData
import SwiftUI

/// Full-screen local PDF reader built on `PDFKit` (zero third-party dependency).
///
/// Supports outline jump, page memory, an eye-friendly paper tint for night reading, and bookmarks.
struct PDFReaderView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext
    @Environment(ThemeManager.self) private var themeManager
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(TTSPlayer.self) private var ttsPlayer

    let book: Book
    /// Jump straight to a chapter's page (from TOC or search).
    var initialPageIndex: Int? = nil

    @State private var pageIndex: Int = 0
    @State private var pageCount: Int = 0
    @State private var outline: [(title: String, pageIndex: Int)] = []
    @State private var showTOC = false
    @State private var showHUD = true
    @State private var tintMode: TintMode = .paper
    @State private var loadError: String?

    private enum TintMode: String, CaseIterable, Identifiable {
        case paper, night, plain
        var id: String { rawValue }
        var label: String {
            switch self {
            case .paper: return "纸色"
            case .night: return "夜间"
            case .plain: return "原色"
            }
        }
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var pdfURL: URL {
        LocalFileStorage.pdfCopyURL(for: book.id)
    }

    var body: some View {
        ZStack {
            (tintMode == .plain ? Color.black : palette.canvasTop).ignoresSafeArea()

            if let loadError {
                VStack(spacing: 12) {
                    Image(systemName: "doc.questionmark")
                        .font(.largeTitle)
                        .foregroundStyle(palette.inkMuted)
                    Text(loadError)
                        .font(.subheadline)
                        .foregroundStyle(palette.inkSecondary)
                        .multilineTextAlignment(.center)
                    Button("返回书架") { dismiss() }
                        .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                }
                .padding(28)
            } else {
                PDFKitView(
                    url: pdfURL,
                    pageIndex: $pageIndex,
                    tint: tintColor,
                    onSingleTap: { withAnimation(.easeInOut(duration: 0.18)) { showHUD.toggle() } }
                )
                .ignoresSafeArea()
            }

            if showHUD, loadError == nil {
                hud
            }
        }
        .statusBarHidden(settings.hideStatusBarWhileReading && !showHUD)
        .preferredColorScheme(settings.effectiveIsDark ? .dark : .light)
        .task { load() }
        .onDisappear { persistProgress() }
        .sheet(isPresented: $showTOC) { tocSheet }
    }

    private var tintColor: Color? {
        switch tintMode {
        case .paper: return Color(red: 0.96, green: 0.94, blue: 0.89)
        case .night: return Color(red: 0.09, green: 0.09, blue: 0.10)
        case .plain: return nil
        }
    }

    private var hud: some View {
        VStack {
            HStack(spacing: 10) {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .frame(width: 36, height: 36)
                        .background(.ultraThinMaterial, in: Circle())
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
                if !outline.isEmpty {
                    Button { showTOC = true } label: {
                        Image(systemName: "list.bullet")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(palette.inkPrimary)
                            .frame(width: 36, height: 36)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .buttonStyle(.plain)
                }
                Button {
                    withAnimation { tintMode = TintMode.allCases[(TintMode.allCases.firstIndex(of: tintMode)! + 1) % TintMode.allCases.count] }
                } label: {
                    Image(systemName: tintMode == .night ? "moon.fill" : "sun.max")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(palette.accent)
                        .frame(width: 36, height: 36)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("切换纸色（\(tintMode.label)）")
            }
            .padding(.horizontal, 14)
            .padding(.top, 6)

            Spacer()

            if pageCount > 1 {
                Slider(
                    value: Binding(
                        get: { Double(pageIndex) },
                        set: { pageIndex = min(max(0, Int($0.rounded())), pageCount - 1) }
                    ),
                    in: 0...Double(max(1, pageCount - 1)),
                    step: 1
                )
                .tint(palette.accent)
                .padding(.horizontal, 20)
                .padding(.bottom, 10)
            }
        }
    }

    private var tocSheet: some View {
        NavigationStack {
            List(outline, id: \.pageIndex) { entry in
                Button {
                    pageIndex = entry.pageIndex
                    showTOC = false
                } label: {
                    HStack {
                        Text(entry.title)
                            .font(.subheadline)
                            .foregroundStyle(palette.inkPrimary)
                        Spacer()
                        Text("\(entry.pageIndex + 1)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(palette.inkMuted)
                    }
                    .studyListRow(palette, highlighted: entry.pageIndex == pageIndex)
                }
                .buttonStyle(.plain)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .studyCanvas(palette)
            .navigationTitle("PDF 目录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { showTOC = false }.foregroundStyle(palette.accent)
                }
            }
        }
    }

    private func load() {
        guard let document = PDFDocument(url: pdfURL), document.pageCount > 0 else {
            loadError = "PDF 无法打开，文件可能已损坏或被移动"
            return
        }
        pageCount = document.pageCount
        outline = LocalPDFProvider.flattenOutline(document)
        // Restore the saved position, unless an explicit jump was requested.
        let saved = min(max(0, book.currentChapterIndex), document.pageCount - 1)
        pageIndex = min(max(0, initialPageIndex ?? saved), document.pageCount - 1)
        if book.sourceType == .localPDF, book.currentChapterIndex != pageIndex {
            book.currentChapterIndex = pageIndex
            book.lastReadAt = .now
            try? modelContext.save()
        }
    }

    private func persistProgress() {
        guard loadError == nil, pageCount > 0 else { return }
        book.currentChapterIndex = min(max(0, pageIndex), pageCount - 1)
        book.lastReadAt = .now
        try? modelContext.save()
    }
}

/// Thin `PDFKit` bridge: renders a page, forwards single taps, and reports page changes back.
private struct PDFKitView: UIViewRepresentable {
    let url: URL
    @Binding var pageIndex: Int
    let tint: Color?
    let onSingleTap: () -> Void

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.document = PDFDocument(url: url)
        applyTint(view)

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
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        context.coordinator.pageIndex = $pageIndex
        context.coordinator.isApplyingPageIndex = true
        defer { context.coordinator.isApplyingPageIndex = false }
        applyTint(view)
        guard let document = view.document, document.pageCount > 0 else { return }
        let clamped = min(max(0, pageIndex), document.pageCount - 1)
        let currentIndex = view.currentPage.map { document.index(for: $0) }
        if currentIndex != clamped, let target = document.page(at: clamped) {
            view.go(to: target)
        }
    }

    static func dismantleUIView(_ view: PDFView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator, name: .PDFViewPageChanged, object: view)
        coordinator.pdfView = nil
    }

    private func applyTint(_ view: PDFView) {
        view.backgroundColor = tint.map(UIColor.init) ?? .black
        // `pageShadowsEnabled` keeps pages legible over a dark tint.
        view.pageShadowsEnabled = true
    }

    func makeCoordinator() -> Coordinator { Coordinator(pageIndex: $pageIndex, onSingleTap: onSingleTap) }

    @MainActor
    final class Coordinator: NSObject {
        var pageIndex: Binding<Int>
        var isApplyingPageIndex = false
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
