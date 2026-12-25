import Foundation
import PencilKit
import Testing
@testable import NovelReader

@Suite("PDF PencilKit 手写批注持久化")
struct PDFInkAndHighlightTests {

    @Test("PDFInkAnnotationStore 正确按页保存、重载、统计与清空 PKDrawing")
    func inkDrawingPersistenceRoundTrip() {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("PDFInkTest_\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }

        let bookID = UUID()
        let ink = PKInk(.pen, color: .systemBlue)
        let points = [
            PKStrokePoint(location: CGPoint(x: 10, y: 10), timeOffset: 0, size: CGSize(width: 4, height: 4), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2),
            PKStrokePoint(location: CGPoint(x: 80, y: 40), timeOffset: 0.1, size: CGSize(width: 4, height: 4), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        ]
        let path = PKStrokePath(controlPoints: points, creationDate: Date())
        let stroke = PKStroke(ink: ink, path: path)
        let drawing = PKDrawing(strokes: [stroke])

        PDFInkAnnotationStore.saveDrawing(drawing, bookID: bookID, pageIndex: 3, root: root)
        #expect(PDFInkAnnotationStore.annotatedPageIndices(bookID: bookID, root: root) == [3])

        let reloaded = PDFInkAnnotationStore.loadDrawing(bookID: bookID, pageIndex: 3, root: root)
        #expect(reloaded.strokes.count == 1)

        PDFInkAnnotationStore.clearPage(bookID: bookID, pageIndex: 3, root: root)
        #expect(PDFInkAnnotationStore.annotatedPageIndices(bookID: bookID, root: root).isEmpty)
        #expect(PDFInkAnnotationStore.loadDrawing(bookID: bookID, pageIndex: 3, root: root).strokes.isEmpty)
    }
}
