import Foundation
import Testing
@testable import NovelReader

@Suite("SilentSourceFailoverEngine")
struct SilentSourceFailoverEngineTests {
    @Test("Triggers on error, empty text, or critical anti-crawl quality issue")
    func triggerConditions() {
        #expect(SilentFailoverPolicy.shouldTrigger(autoEnabled: true, isOnlineNovel: true, text: nil, hadError: true) == .networkOrEmptyError)
        #expect(SilentFailoverPolicy.shouldTrigger(autoEnabled: true, isOnlineNovel: true, text: "   \n ", hadError: false) == .networkOrEmptyError)
        #expect(SilentFailoverPolicy.shouldTrigger(autoEnabled: false, isOnlineNovel: true, text: nil, hadError: true) == nil)
        #expect(SilentFailoverPolicy.shouldTrigger(autoEnabled: true, isOnlineNovel: false, text: nil, hadError: true) == nil)

        let cleanText = String(repeating: "夜色如水，青石长街上灯火稀疏，行人渐少，唯有远处钟声悠悠传来。", count: 6)
        #expect(SilentFailoverPolicy.shouldTrigger(autoEnabled: true, isOnlineNovel: true, text: cleanText, hadError: false) == nil)

        let garbled = String(repeating: "\u{FFFD}", count: 60) + "请刷新重试"
        let reason = SilentFailoverPolicy.shouldTrigger(autoEnabled: true, isOnlineNovel: true, text: garbled, hadError: false)
        if case .criticalQualityIssue = reason {
            #expect(true)
        } else {
            Issue.record("Expected criticalQualityIssue for garbled text, got \(String(describing: reason))")
        }
    }

    @Test("Validates replacement chapter cleanliness and length")
    func replacementValidation() {
        #expect(SilentFailoverPolicy.isReplacementAcceptable("太短") == false)
        let good = String(repeating: "少年执剑立于山巅，远望云海翻涌，心中波澜起伏。", count: 4)
        #expect(SilentFailoverPolicy.isReplacementAcceptable(good) == true)
    }

    @Test("Matches chapters by normalized title, chapter number, or index fallback")
    func chapterMatching() {
        let chapters = [
            ChapterMeta(index: 0, title: "第一章 初入宗门", url: "ch://1", byteOffset: nil, byteLength: nil),
            ChapterMeta(index: 1, title: "第2章 剑气初成", url: "ch://2", byteOffset: nil, byteLength: nil),
            ChapterMeta(index: 2, title: "第三章 秘境开启", url: "ch://3", byteOffset: nil, byteLength: nil)
        ]

        #expect(SilentFailoverPolicy.matchChapterIndex(in: chapters, targetTitle: "第 2 章 剑气初成！", targetIndex: 0) == 1)
        #expect(SilentFailoverPolicy.matchChapterIndex(in: chapters, targetTitle: "第2章 别称", targetIndex: 0) == 1)
        #expect(SilentFailoverPolicy.matchChapterIndex(in: chapters, targetTitle: "无编号标题", targetIndex: 2) == 2)
    }

    @Test("Session circuit breaker allows at most one attempt per chapter")
    @MainActor
    func circuitBreaker() {
        let tracker = SilentFailoverTracker()
        let bookID = UUID()
        #expect(tracker.canAttempt(bookID: bookID, chapterIndex: 5) == true)
        tracker.recordAttempt(bookID: bookID, chapterIndex: 5)
        #expect(tracker.canAttempt(bookID: bookID, chapterIndex: 5) == false)
        #expect(tracker.canAttempt(bookID: bookID, chapterIndex: 6) == true)
        tracker.reset(for: bookID)
        #expect(tracker.canAttempt(bookID: bookID, chapterIndex: 5) == true)
    }
}
