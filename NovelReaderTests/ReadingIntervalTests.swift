import Foundation
import Testing
@testable import NovelReader

@Suite("Reading interval accounting")
struct ReadingIntervalTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }

    @Test func readingListeningReadingCountsEachWindowOnce() {
        let bookID = UUID()
        let start = Date(timeIntervalSince1970: 1_796_500_000)
        var reading = ReadingIntervalRecorder()
        var listening = ReadingIntervalRecorder()
        reading.begin(bookID: bookID, bookTitle: "A", at: start)
        let first = reading.finish(at: start.addingTimeInterval(10), minimumSeconds: 5)
        #expect(reading.finish(at: start.addingTimeInterval(11), minimumSeconds: 5).isEmpty)
        listening.begin(bookID: bookID, bookTitle: "A", at: start.addingTimeInterval(10))
        let second = listening.finish(at: start.addingTimeInterval(30), minimumSeconds: 15)
        reading.begin(bookID: bookID, bookTitle: "A", at: start.addingTimeInterval(30))
        let third = reading.finish(at: start.addingTimeInterval(40), minimumSeconds: 5)
        #expect((first + second + third).reduce(0) { $0 + $1.durationSeconds } == 40)
        #expect(listening.finish(at: start.addingTimeInterval(40), minimumSeconds: 15).isEmpty)
    }

    @Test func midnightSplitsLocalDaysAndPreservesTotal() {
        let start = calendar.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 23, minute: 50))!
        var recorder = ReadingIntervalRecorder()
        recorder.begin(bookID: UUID(), bookTitle: "夜读", at: start)
        let records = recorder.finish(at: start.addingTimeInterval(1200), minimumSeconds: 5, calendar: calendar)
        #expect(records.map(\.dayKey) == ["2026-12-05", "2026-12-06"])
        #expect(records.map(\.durationSeconds) == [600, 600])
        #expect(records.map(\.startedAt) == [start, start.addingTimeInterval(600)])
    }

    @Test func thresholdsApplyToWholeWindowBeforeMidnightSplit() {
        let start = calendar.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 23, minute: 59, second: 52))!
        var recorder = ReadingIntervalRecorder()
        recorder.begin(bookID: UUID(), bookTitle: "听书", at: start)
        let records = recorder.finish(at: start.addingTimeInterval(15), minimumSeconds: 15, calendar: calendar)
        #expect(records.map(\.durationSeconds) == [8, 7])
        recorder.begin(bookID: UUID(), bookTitle: "太短", at: start)
        #expect(recorder.finish(at: start.addingTimeInterval(14), minimumSeconds: 15).isEmpty)
        recorder.begin(bookID: UUID(), bookTitle: "太短", at: start)
        #expect(recorder.finish(at: start.addingTimeInterval(4), minimumSeconds: 5).isEmpty)
    }

    @Test func durationCapAndFractionalMidnightPreserveIntegerSeconds() {
        let start = calendar.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 23, minute: 59, second: 59))!.addingTimeInterval(0.7)
        var recorder = ReadingIntervalRecorder()
        recorder.begin(bookID: UUID(), bookTitle: "长时间", at: start)
        let records = recorder.finish(at: start.addingTimeInterval(10 * 3600), minimumSeconds: 5, calendar: calendar)
        #expect(records.reduce(0) { $0 + $1.durationSeconds } == 6 * 3600)
        #expect(records.allSatisfy { $0.durationSeconds > 0 })
    }

    @Test func repeatedBeginDoesNotResetWindowAndBookIsCaptured() {
        let bookA = UUID(), bookB = UUID()
        let start = Date(timeIntervalSince1970: 1_796_500_000)
        var recorder = ReadingIntervalRecorder()
        recorder.begin(bookID: bookA, bookTitle: "A", at: start)
        recorder.begin(bookID: bookB, bookTitle: "B", at: start.addingTimeInterval(8))
        let records = recorder.finish(at: start.addingTimeInterval(10), minimumSeconds: 5)
        #expect(records.first?.bookID == bookA)
        #expect(records.first?.bookTitle == "A")
        #expect(records.reduce(0) { $0 + $1.durationSeconds } == 10)
        #expect(recorder.finish(at: start.addingTimeInterval(30), minimumSeconds: 5).isEmpty)
    }

    @Test func suspendedFractionalOutputAccumulatesWithoutCountingLoadingGaps() {
        let id = UUID()
        let start = Date(timeIntervalSince1970: 1_796_500_000)
        var recorder = ReadingIntervalRecorder()
        for index in 0..<20 {
            let outputStart = start.addingTimeInterval(Double(index) * 10)
            recorder.begin(bookID: id, bookTitle: "短段落", at: outputStart)
            recorder.suspend(at: outputStart.addingTimeInterval(0.75))
        }
        let records = recorder.finish(at: start.addingTimeInterval(300), minimumSeconds: 15)
        #expect(records.reduce(0) { $0 + $1.durationSeconds } == 15)
        #expect(records.allSatisfy { $0.bookID == id })
    }
}

@Suite("Legacy audio resume migration")
@MainActor
struct LegacyAudioProgressTests {
    @Test func explicitLegacyAudioSecondsMigrateOnce() {
        for source in [BookSourceType.localAudio, .legadoAudio] {
            let book = Book(title: "旧音频", sourceType: source, currentCharOffset: 83)
            book.audioProgressVersion = nil
            book.migrateLegacyAudioProgressIfNeeded()
            #expect(book.audioResumeSeconds == 83)
            #expect(book.currentCharOffset == 83)
            book.audioResumeSeconds = 0
            book.migrateLegacyAudioProgressIfNeeded()
            #expect(book.audioResumeSeconds == 0)
        }
    }

    @Test func newAudioAndKnownTextOffsetsAreNeverReinterpreted() {
        let newAudio = Book(title: "新音频", sourceType: .legadoAudio, currentCharOffset: 800)
        newAudio.migrateLegacyAudioProgressIfNeeded()
        #expect(newAudio.audioResumeSeconds == 0)
        for source in [BookSourceType.localTXT, .localEPUB, .legadoSource, .customAPI] {
            let book = Book(title: "正文", sourceType: source, currentCharOffset: 800)
            book.audioProgressVersion = nil
            book.migrateLegacyAudioProgressIfNeeded()
            #expect(book.audioResumeSeconds == 0)
            #expect(book.currentCharOffset == 800)
            book.sourceType = .legadoAudio
            book.migrateLegacyAudioProgressIfNeeded()
            #expect(book.audioResumeSeconds == 0)
        }
    }

    @Test func existingExplicitAudioSecondsTakePrecedence() {
        let book = Book(title: "独立秒数", sourceType: .legadoAudio, currentCharOffset: 800, audioResumeSeconds: 35)
        book.audioProgressVersion = nil
        book.migrateLegacyAudioProgressIfNeeded()
        #expect(book.audioResumeSeconds == 35)
    }

    @Test func automaticallyDetectingLegacyTextAsAudioKeepsItsCharacterOffset() {
        let book = Book(title: "自动识别", sourceType: .legadoSource, currentCharOffset: 800)
        book.audioProgressVersion = nil
        book.sourceType = .legadoAudio
        book.migrateLegacyAudioProgressIfNeeded()
        #expect(book.audioResumeSeconds == 0)
        #expect(book.currentCharOffset == 800)
        #expect(book.audioProgressVersion == 1)
    }
}
