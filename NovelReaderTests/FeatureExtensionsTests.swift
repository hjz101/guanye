import Foundation
import Testing
@testable import NovelReader

struct FeatureExtensionsTests {
    @Test func mangaAndVideoDetectionAvoidsProseFalsePositives() {
        // 1. Manga HTML `<img>` extraction with data-src & anti-hotlink Referer
        let mangaHTML = """
        <img data-src="https://img.comic.test/ch1/001.jpg" />
        <img src="//img.comic.test/ch1/002.webp" />
        <img data-original="https://img.comic.test/ch1/003.png" />
        """
        let imgs = LegadoProvider.detectMangaImageURLs(mangaHTML, baseUrl: "https://comic.test")
        #expect(imgs.count == 3)
        #expect(imgs[0].url.absoluteString == "https://img.comic.test/ch1/001.jpg")
        #expect(imgs[1].url.absoluteString == "https://img.comic.test/ch1/002.webp")
        #expect(imgs[0].headers["Referer"] == "https://comic.test")

        // 2. Normal novel prose must NOT trigger manga or video
        let prose = "立秋后的长安城，暮色比往日来得更早些。朱雀大街上的灯笼一盏盏亮了起来。"
        #expect(LegadoProvider.detectMangaImageURLs(prose).isEmpty)
        #expect(LegadoProvider.detectVideoStreamContent(prose) == nil)

        // 3. Video stream `.mp4` with Legado headers
        let videoSpec = #"https://cdn.drama.test/ep01.mp4,{"headers":{"Referer":"https://drama.test"}}"#
        let video = LegadoProvider.detectVideoStreamContent(videoSpec, baseUrl: "https://drama.test")
        #expect(video != nil)
        #expect(video?.url.absoluteString == "https://cdn.drama.test/ep01.mp4")
        #expect(video?.headers["Referer"] == "https://drama.test")
        // Audio detector must NOT hijack `.mp4` video stream
        #expect(LegadoProvider.detectAudioStreamContent(videoSpec, baseUrl: "https://drama.test") == nil)

        // 4. Short-drama `.m3u8` in forceVideo mode
        let hls = "https://cdn.drama.test/ep02/index.m3u8"
        #expect(LegadoProvider.detectVideoStreamContent(hls, forceVideo: true)?.url.absoluteString == hls)
    }

    @Test func highlightInkColorsAndLocalNoteMetadataWorkCleanly() {
        #expect(HighlightInkColor.allCases.count == 4)
        let note = LocalReaderNote(
            bookID: UUID(),
            chapterIndex: 2,
            paragraphIndex: 5,
            paragraphExcerpt: "立秋后的长安城，暮色比往日来得更早些。",
            content: "意境绝佳",
            highlightColorHex: HighlightInkColor.cinnabar.hex,
            bookTitle: "长安夜雨",
            chapterTitle: "第三章"
        )
        #expect(note.highlightColor == .cinnabar)
        #expect(note.bookTitle == "长安夜雨")
        #expect(note.chapterTitle == "第三章")
    }
}
