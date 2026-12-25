import Foundation
import PDFKit
import PencilKit
import SwiftData
import SwiftUI
import UIKit

// MARK: - Per-Page PencilKit Ink Persistence

enum PDFInkAnnotationStore {
    static func inkDirectory(for bookID: UUID, root: URL? = nil) -> URL {
        (root ?? LocalFileStorage.booksRootDirectory)
            .appendingPathComponent(bookID.uuidString, isDirectory: true)
            .appendingPathComponent("pdf_ink", isDirectory: true)
    }

    static func drawingURL(for bookID: UUID, pageIndex: Int, root: URL? = nil) -> URL {
        inkDirectory(for: bookID, root: root)
            .appendingPathComponent("page_\(max(0, pageIndex)).drawing")
    }

    static func loadDrawing(bookID: UUID, pageIndex: Int, root: URL? = nil) -> PKDrawing {
        let url = drawingURL(for: bookID, pageIndex: pageIndex, root: root)
        guard let data = try? Data(contentsOf: url),
              let drawing = try? PKDrawing(data: data) else {
            return PKDrawing()
        }
        return drawing
    }

    static func saveDrawing(_ drawing: PKDrawing, bookID: UUID, pageIndex: Int, root: URL? = nil) {
        let url = drawingURL(for: bookID, pageIndex: pageIndex, root: root)
        let fm = FileManager.default
        if drawing.strokes.isEmpty {
            try? fm.removeItem(at: url)
            return
        }
        let dir = inkDirectory(for: bookID, root: root)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try? drawing.dataRepresentation().write(to: url, options: .atomic)
    }

    static func clearPage(bookID: UUID, pageIndex: Int, root: URL? = nil) {
        let url = drawingURL(for: bookID, pageIndex: pageIndex, root: root)
        try? FileManager.default.removeItem(at: url)
    }

    static func annotatedPageIndices(bookID: UUID, root: URL? = nil) -> Set<Int> {
        let dir = inkDirectory(for: bookID, root: root)
        guard let entries = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return []
        }
        var result = Set<Int>()
        for url in entries where url.pathExtension == "drawing" {
            let stem = url.deletingPathExtension().lastPathComponent
            if stem.hasPrefix("page_"), let idx = Int(stem.dropFirst(5)) {
                result.insert(idx)
            }
        }
        return result
    }
}

// MARK: - PencilKit Canvas Overlay

struct PDFPencilAnnotationOverlay: UIViewRepresentable {
    let bookID: UUID
    let pageIndex: Int
    let isEditing: Bool
    let allowFingerDrawing: Bool
    let clearToken: Int
    let undoToken: Int
    let redoToken: Int
    let onAnnotatedPagesChanged: (Set<Int>) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(bookID: bookID, pageIndex: pageIndex, onAnnotatedPagesChanged: onAnnotatedPagesChanged)
    }

    func makeUIView(context: Context) -> PKCanvasView {
        let canvas = PKCanvasView()
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.drawingPolicy = allowFingerDrawing ? .anyInput : .pencilOnly
        canvas.delegate = context.coordinator
        canvas.drawing = PDFInkAnnotationStore.loadDrawing(bookID: bookID, pageIndex: pageIndex)
        context.coordinator.canvasView = canvas
        context.coordinator.syncToolPicker(isEditing: isEditing)
        return canvas
    }

    func updateUIView(_ canvas: PKCanvasView, context: Context) {
        let coordinator = context.coordinator
        canvas.drawingPolicy = allowFingerDrawing ? .anyInput : .pencilOnly
        canvas.isUserInteractionEnabled = isEditing

        if coordinator.pageIndex != pageIndex {
            coordinator.flushCurrentDrawing()
            coordinator.pageIndex = pageIndex
            coordinator.isSuppressingDelegate = true
            canvas.drawing = PDFInkAnnotationStore.loadDrawing(bookID: bookID, pageIndex: pageIndex)
            coordinator.isSuppressingDelegate = false
        }

        if coordinator.lastClearToken != clearToken {
            coordinator.lastClearToken = clearToken
            coordinator.isSuppressingDelegate = true
            canvas.drawing = PKDrawing()
            coordinator.isSuppressingDelegate = false
            PDFInkAnnotationStore.clearPage(bookID: bookID, pageIndex: pageIndex)
            onAnnotatedPagesChanged(PDFInkAnnotationStore.annotatedPageIndices(bookID: bookID))
        }

        if coordinator.lastUndoToken != undoToken {
            coordinator.lastUndoToken = undoToken
            canvas.undoManager?.undo()
        }

        if coordinator.lastRedoToken != redoToken {
            coordinator.lastRedoToken = redoToken
            canvas.undoManager?.redo()
        }

        coordinator.syncToolPicker(isEditing: isEditing)
    }

    static func dismantleUIView(_ uiView: PKCanvasView, coordinator: Coordinator) {
        coordinator.flushCurrentDrawing()
        coordinator.syncToolPicker(isEditing: false)
    }

    @MainActor
    final class Coordinator: NSObject, PKCanvasViewDelegate {
        let bookID: UUID
        var pageIndex: Int
        let onAnnotatedPagesChanged: (Set<Int>) -> Void
        weak var canvasView: PKCanvasView?
        private let toolPicker = PKToolPicker()
        var isSuppressingDelegate = false
        var lastClearToken = 0
        var lastUndoToken = 0
        var lastRedoToken = 0
        private var lastIsEditing = false

        init(bookID: UUID, pageIndex: Int, onAnnotatedPagesChanged: @escaping (Set<Int>) -> Void) {
            self.bookID = bookID
            self.pageIndex = pageIndex
            self.onAnnotatedPagesChanged = onAnnotatedPagesChanged
        }

        func syncToolPicker(isEditing: Bool) {
            guard let canvas = canvasView else { return }
            if isEditing != lastIsEditing {
                lastIsEditing = isEditing
                toolPicker.setVisible(isEditing, forFirstResponder: canvas)
                if isEditing {
                    toolPicker.addObserver(canvas)
                    canvas.becomeFirstResponder()
                } else {
                    toolPicker.removeObserver(canvas)
                    canvas.resignFirstResponder()
                }
            }
        }

        func flushCurrentDrawing() {
            guard let canvas = canvasView else { return }
            PDFInkAnnotationStore.saveDrawing(canvas.drawing, bookID: bookID, pageIndex: pageIndex)
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard !isSuppressingDelegate else { return }
            PDFInkAnnotationStore.saveDrawing(canvasView.drawing, bookID: bookID, pageIndex: pageIndex)
            onAnnotatedPagesChanged(PDFInkAnnotationStore.annotatedPageIndices(bookID: bookID))
        }
    }
}

// MARK: - Native PDF Text Highlighting & Note Persistence

@MainActor
enum PDFTextHighlightService {
    @discardableResult
    static func applyHighlight(
        selection: PDFSelection,
        document: PDFDocument,
        pdfURL: URL,
        book: Book,
        pageIndex: Int,
        color: HighlightInkColor,
        noteText: String = "",
        modelContext: ModelContext
    ) -> LocalReaderNote? {
        let excerpt = (selection.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !excerpt.isEmpty else { return nil }

        let uiColor = (UIColor(hexString: color.hex) ?? UIColor.systemYellow).withAlphaComponent(0.38)
        for lineSel in selection.selectionsByLine() {
            for page in lineSel.pages {
                let bounds = lineSel.bounds(for: page)
                guard !bounds.isEmpty else { continue }
                let annotation = PDFAnnotation(bounds: bounds, forType: .highlight, withProperties: nil)
                annotation.color = uiColor
                page.addAnnotation(annotation)
            }
        }
        // Persist PDF annotations back to sandboxed PDF file
        _ = document.write(to: pdfURL)

        let note = LocalReaderNote(
            bookID: book.id,
            chapterIndex: pageIndex,
            paragraphIndex: 0,
            paragraphExcerpt: String(excerpt.prefix(400)),
            content: noteText.isEmpty ? "PDF 第 \(pageIndex + 1) 页高亮摘录" : noteText,
            highlightColorHex: color.hex,
            bookTitle: book.title,
            chapterTitle: "第 \(pageIndex + 1) 页"
        )
        modelContext.insert(note)
        try? modelContext.save()
        return note
    }
}

// MARK: - Floating PDF Selection Highlight Bar & Ink Controls

struct PDFSelectionHighlightBar: View {
    let selectedText: String
    let palette: AppSkinPalette
    let onHighlight: (HighlightInkColor) -> Void
    let onCopy: () -> Void
    let onAskAI: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(selectedText)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(2)
                Spacer(minLength: 4)
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(palette.inkMuted)
                        .frame(width: 28, height: 28)
                        .background(palette.cardElevated, in: Circle())
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 10) {
                ForEach(HighlightInkColor.allCases.prefix(4)) { ink in
                    Button {
                        onHighlight(ink)
                    } label: {
                        Circle()
                            .fill(Color(uiColor: UIColor(hexString: ink.hex) ?? .systemYellow))
                            .frame(width: 26, height: 26)
                            .overlay(Circle().stroke(palette.cardBorder, lineWidth: 1))
                            .frame(width: 38, height: 38)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("使用\(ink.displayName)荧光笔高亮并记入书房")
                }

                Spacer()

                Button(action: onCopy) {
                    Label("复制", systemImage: "doc.on.doc")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 36)
                        .background(palette.cardElevated, in: Capsule())
                }
                .buttonStyle(.plain)

                Button(action: onAskAI) {
                    Label("AI 伴读", systemImage: "sparkles")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 36)
                        .background(palette.accent, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, 14)
    }
}

struct PDFInkControlStrip: View {
    @Binding var allowFingerDrawing: Bool
    let pageIndex: Int
    let palette: AppSkinPalette
    let onUndo: () -> Void
    let onRedo: () -> Void
    let onClearPage: () -> Void
    let onDone: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Label("手写批注 · P\(pageIndex + 1)", systemImage: "pencil.tip")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.accent)
                .lineLimit(1)

            Spacer(minLength: 4)

            Button(action: onUndo) {
                Image(systemName: "arrow.uturn.backward")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("撤销一笔")

            Button(action: onRedo) {
                Image(systemName: "arrow.uturn.forward")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("重做一笔")

            Button {
                allowFingerDrawing.toggle()
            } label: {
                Image(systemName: allowFingerDrawing ? "hand.draw.fill" : "applepencil")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(allowFingerDrawing ? "当前允许手指与 Pencil 绘制" : "当前仅允许 Apple Pencil 绘制")

            Button(action: onClearPage) {
                Image(systemName: "trash")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkMuted)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("清空本页笔迹")

            Button("完成", action: onDone)
                .font(.caption.weight(.bold))
                .foregroundStyle(palette.primaryButtonFg)
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(palette.accent, in: Capsule())
                .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .liquidGlassSurface(palette, in: Capsule())
        .padding(.horizontal, 14)
        .padding(.top, 6)
    }
}

struct PDFReaderInteractiveOverlay<HUD: View>: View {
    @Binding var isInkMode: Bool
    @Binding var allowFingerDrawing: Bool
    let pageIndex: Int
    let selectedPDFText: String
    let showHUD: Bool
    let pdfToastMessage: String?
    let palette: AppSkinPalette
    @ViewBuilder let hudContent: () -> HUD
    let onUndo: () -> Void
    let onRedo: () -> Void
    let onClearPage: () -> Void
    let onHighlight: (HighlightInkColor) -> Void
    let onCopy: () -> Void
    let onAskAI: () -> Void
    let onDismissSelection: () -> Void

    var body: some View {
        ZStack {
            if isInkMode {
                VStack {
                    PDFInkControlStrip(
                        allowFingerDrawing: $allowFingerDrawing,
                        pageIndex: pageIndex,
                        palette: palette,
                        onUndo: onUndo,
                        onRedo: onRedo,
                        onClearPage: onClearPage,
                        onDone: { isInkMode = false }
                    )
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            } else {
                hudContent()
            }

            if !selectedPDFText.isEmpty && !isInkMode {
                VStack {
                    Spacer()
                    PDFSelectionHighlightBar(
                        selectedText: selectedPDFText,
                        palette: palette,
                        onHighlight: onHighlight,
                        onCopy: onCopy,
                        onAskAI: onAskAI,
                        onDismiss: onDismissSelection
                    )
                    .padding(.bottom, showHUD ? 140 : 28)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if let pdfToastMessage {
                VStack {
                    Text(pdfToastMessage)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .liquidGlassSurface(palette, in: Capsule())
                        .padding(.top, isInkMode ? 62 : 76)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
    }
}

struct PDFKeyboardShortcutsView: View {
    let onPrevPage: () -> Void
    let onNextPage: () -> Void
    let onSearch: () -> Void
    let onToggleTOC: () -> Void
    let onClose: () -> Void

    var body: some View {
        Group {
            Button("上一页", action: onPrevPage)
                .keyboardShortcut(.leftArrow, modifiers: [])
            Button("下一页", action: onNextPage)
                .keyboardShortcut(.rightArrow, modifiers: [])
            Button("搜索 PDF", action: onSearch)
                .keyboardShortcut("f", modifiers: .command)
            Button("打开目录", action: onToggleTOC)
                .keyboardShortcut("l", modifiers: .command)
            Button("退出 PDF", action: onClose)
                .keyboardShortcut(.escape, modifiers: [])
        }
        .opacity(0.001)
        .frame(width: 1, height: 1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
