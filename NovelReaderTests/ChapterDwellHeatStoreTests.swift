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

    @Test("恢复时支持 bookIDMapping 重映射，并自动将旧版 Documents/Stats/chapter_dwell.json 迁移至新目录")
    @MainActor
    func remapsBookIDOnRestoreAndMigratesLegacyDocumentsFile() throws {
        let fm = FileManager.default
        let rootDir = fm.temporaryDirectory
            .appendingPathComponent("DwellMigrationTests-\(UUID().uuidString)", isDirectory: true)
        let legacyURL = rootDir
            .appendingPathComponent("Documents/Stats", isDirectory: true)
            .appendingPathComponent("chapter_dwell.json")
        let targetURL = rootDir
            .appendingPathComponent("ApplicationSupport/Stats", isDirectory: true)
            .appendingPathComponent("chapter_dwell.json")
        defer { try? fm.removeItem(at: rootDir) }

        // 1. Seed legacy Documents/Stats/chapter_dwell.json and verify automatic migration + cleanup
        let migratedBookID = UUID()
        let legacyWriter = ChapterDwellHeatStore(storageURL: legacyURL)
        legacyWriter.recordDwell(bookID: migratedBookID, chapterIndex: 3, elapsedSeconds: 420, highlightCount: 4)
        #expect(fm.fileExists(atPath: legacyURL.path))

        let migratedStore = ChapterDwellHeatStore(storageURL: targetURL, legacyStorageURL: legacyURL)
        #expect(migratedStore.records(for: migratedBookID)[3]?.seconds == 420)
        #expect(migratedStore.records(for: migratedBookID)[3]?.highlightCount == 4)
        #expect(!fm.fileExists(atPath: legacyURL.path))
        #expect(fm.fileExists(atPath: targetURL.path))

        // 2. Export under oldBookID and restore into newBookID via bookIDMapping
        let oldBookID = UUID()
        let newBookID = UUID()
        let srcURL = rootDir.appendingPathComponent("src_dwell.json")
        let srcStore = ChapterDwellHeatStore(storageURL: srcURL)
        srcStore.recordDwell(bookID: oldBookID, chapterIndex: 2, elapsedSeconds: 600, highlightCount: 5)
        let backupData = srcStore.exportJSONData()

        migratedStore.recordDwell(bookID: newBookID, chapterIndex: 2, elapsedSeconds: 180, highlightCount: 1)
        migratedStore.recordDwell(bookID: newBookID, chapterIndex: 7, elapsedSeconds: 240, highlightCount: 2)
        migratedStore.restoreFromBackupData(backupData, bookIDMapping: [oldBookID: newBookID])

        #expect(migratedStore.records(for: newBookID)[2]?.seconds == 600)
        #expect(migratedStore.records(for: newBookID)[2]?.highlightCount == 5)
        #expect(migratedStore.records(for: newBookID)[7]?.seconds == 240)
        #expect(migratedStore.records(for: oldBookID).isEmpty)
    }
}
