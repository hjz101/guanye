import AVFoundation
import Foundation
import Testing
@testable import NovelReader

@Suite("短剧关屏纯听、高能打点与时间轴弹幕")
struct ShortDramaAudioAndDanmakuTests {

    @Test("高能打点按时间升序持久化并支持增删")
    @MainActor
    func highlightMarkerStorePersistsAndSorts() throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("guanye-highlights-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let bookID = UUID()
        let store = VideoHighlightMarkerStore(storageURL: tempURL)
        let m2 = store.addMarker(bookID: bookID, episodeIndex: 2, timeSeconds: 95.4, label: "高能反转", note: "身份揭晓")
        let m1 = store.addMarker(bookID: bookID, episodeIndex: 2, timeSeconds: 18.2, label: "名场面", note: "雨夜出场")

        let sorted = store.markers(for: bookID, episodeIndex: 2)
        #expect(sorted.map(\.id) == [m1.id, m2.id])
        #expect(sorted[0].label == "名场面")

        let reloaded = VideoHighlightMarkerStore(storageURL: tempURL)
        #expect(reloaded.markers(for: bookID, episodeIndex: 2).count == 2)

        reloaded.removeMarker(id: m1.id)
        #expect(reloaded.markers(for: bookID, episodeIndex: 2).map(\.id) == [m2.id])
    }

    @Test("时间轴弹幕按 seriesKey 归一化并在窗口内确定性分配轨道与进度")
    func danmakuNormalizationAndActiveTracks() {
        #expect(DramaDanmakuService.seriesKey(for: "  霸总 归来  ") == "霸总-归来")
        #expect(DramaDanmakuService.seriesKey(for: "   ") == "drama")
        #expect(DramaDanmakuService.normalizedHex("#ffd166") == "#FFD166")
        #expect(DramaDanmakuService.normalizedHex("bad") == "#FFFFFF")

        let items: [DramaDanmakuItem] = [
            DramaDanmakuItem(
                id: "dm_1", seriesKey: "test", episodeIndex: 0, timeSec: 10.0,
                text: "前方高能", colorHex: "#FFD166", userId: "u1", authorName: "观页书友", createdAt: "2026-12-25T00:00:00Z"
            ),
            DramaDanmakuItem(
                id: "dm_2", seriesKey: "test", episodeIndex: 0, timeSec: 12.0,
                text: "反转太爽了", colorHex: "#FFFFFF", userId: "u2", authorName: "书友乙", createdAt: "2026-12-25T00:00:01Z"
            ),
            DramaDanmakuItem(
                id: "dm_3", seriesKey: "test", episodeIndex: 0, timeSec: 30.0,
                text: "还没到", colorHex: "#FFFFFF", userId: "u3", authorName: "书友丙", createdAt: "2026-12-25T00:00:02Z"
            )
        ]

        let tracks = DramaDanmakuService.activeTracks(from: items, at: 13.0, windowDuration: 6.0, laneCount: 4)
        #expect(tracks.count == 2)
        #expect(tracks[0].item.id == "dm_1")
        #expect(abs(tracks[0].progress - 0.5) < 0.001)
        #expect(tracks[0].lane == 0)
        #expect(tracks[1].item.id == "dm_2")
        #expect(tracks[1].lane == 1)

        // Inserting a new earlier danmaku must NOT shift existing flying danmaku lanes
        var withInserted = items
        withInserted.insert(
            DramaDanmakuItem(
                id: "dm_early_hash", seriesKey: "test", episodeIndex: 0, timeSec: 11.0,
                text: "新插入弹幕", colorHex: "#FFFFFF", userId: "u4", authorName: "书友丁", createdAt: "2026-12-25T00:00:03Z"
            ),
            at: 1
        )
        let afterInsert = DramaDanmakuService.activeTracks(from: withInserted, at: 13.0, windowDuration: 6.0, laneCount: 4)
        let dm2After = afterInsert.first(where: { $0.item.id == "dm_2" })
        #expect(dm2After?.lane == 1)
    }

    @Test("短剧关屏纯听模式切后台自动分离视频层并在回前台时恢复")
    @MainActor
    func audioOnlyBackgroundDetachLifecycle() {
        let engine = ShortDramaPlayerEngine()
        #expect(engine.isAudioOnlyBackgroundMode == false)
        #expect(engine.isBackgroundAudioDetached == false)

        // When audio-only mode is OFF, backgrounding must NOT detach.
        engine.setBackgroundAudioDetached(true)
        #expect(engine.isBackgroundAudioDetached == false)

        engine.setAudioOnlyBackgroundMode(
            true,
            seriesTitle: "测试短剧",
            episodeTitle: "第1集",
            onPrevious: {},
            onNext: {}
        )
        #expect(engine.isAudioOnlyBackgroundMode == true)

        let player1 = AVPlayer()
        let layer1 = AVPlayerLayer(player: player1)
        engine.attachActivePlayerLayer(layer1)

        engine.setBackgroundAudioDetached(true)
        #expect(engine.isBackgroundAudioDetached == true)
        #expect(layer1.player == nil)

        // Simulating episode advance in background attaching a new surface layer must immediately detach its player
        let player2 = AVPlayer()
        let layer2 = AVPlayerLayer(player: player2)
        engine.attachActivePlayerLayer(layer2)
        #expect(layer2.player == nil)

        engine.setBackgroundAudioDetached(false)
        #expect(engine.isBackgroundAudioDetached == false)

        engine.teardown()
        #expect(engine.isAudioOnlyBackgroundMode == false)
        #expect(engine.isBackgroundAudioDetached == false)
    }
}
