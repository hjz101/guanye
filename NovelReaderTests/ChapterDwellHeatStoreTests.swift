import Foundation
import Testing
@testable import NovelReader

@Suite("ChapterDwellHeatStoreTests")
struct ChapterDwellHeatStoreTests {

    @Test("异常超时截断至 3600s 防锁屏挂机污染")
    func clampsExcessiveSessionDuration() {
        #expect(ChapterDwellHeatEngine.clampSessionSeconds(-15) == 0)
        #expect(ChapterDwellHeatEngine.clampSessionSeconds(120) == 120)
        #expect(ChapterDwellHeatEngine.clampSessionSeconds(99_999) == 3600)
    }

    @Test("归一化热力区间严格落在 [0, 1]")
    func normalizesHeatIntoUnitInterval() {
        let records: [Int: ChapterDwellRecord] = [
            0: ChapterDwellRecord(seconds: 40, highlightCount: 0, visitCount: 1),
            1: ChapterDwellRecord(seconds: 600, highlightCount: 3, visitCount: 2),
            2: ChapterDwellRecord(seconds: 180, highlightCount: 1, visitCount: 1)
        ]

        let heat = ChapterDwellHeatEngine.normalizedHeatMap(records: records)
        #expect(heat.count == 3)
        for value in heat.values {
            #expect(value >= 0.0 && value <= 1.0)
        }
        #expect(heat[1] == 1.0)
        #expect((heat[2] ?? 0) > (heat[0] ?? 1))
    }

    @Test("磁盘持久化写入并可完整回读")
    @MainActor
    func persistsAndReloadsFromDisk() {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("dwell_test_\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let bookID = UUID()
        let writer = ChapterDwellHeatStore(storageURL: tempURL)
        writer.recordDwell(bookID: bookID, chapterIndex: 5, elapsedSeconds: 5400, highlightCount: 2)
        writer.recordDwell(bookID: bookID, chapterIndex: 8, elapsedSeconds: 300, highlightCount: 0)

        let reader = ChapterDwellHeatStore(storageURL: tempURL)
        let loaded = reader.records(for: bookID)
        // 5400s should be clamped to 3600s
        #expect(loaded[5]?.seconds == 3600)
        #expect(loaded[5]?.highlightCount == 2)
        #expect(loaded[8]?.seconds == 300)
    }
}
