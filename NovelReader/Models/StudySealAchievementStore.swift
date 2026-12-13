import Foundation
import Observation
import SwiftUI

/// Traditional Chinese carved study seal achievements (朱文 / 白文篆刻印章).
/// Unlocked seals can be collected on the Seal Wall and stamped directly onto Quote & Completion Cards.
struct StudySealAchievement: Identifiable, Hashable, Sendable {
    enum CarvingStyle: String, Sendable {
        case zhuwen // 朱文（白底红字红框）
        case baiwen // 白文（红底白字）
    }

    let id: String
    /// 4-character seal text arranged in a 2×2 traditional stamp grid.
    let sealText: String
    let title: String
    let requirement: String
    let style: CarvingStyle
    let currentValue: Int
    let targetValue: Int

    var isUnlocked: Bool { currentValue >= targetValue }
    var progress: Double { min(1.0, Double(currentValue) / Double(max(1, targetValue))) }
}

@Observable
@MainActor
final class StudySealAchievementStore {
    static let shared = StudySealAchievementStore()

    private enum Keys {
        static let selectedSealID = "journal.studySeal.selectedID.v1"
        static let stampOnCardsEnabled = "journal.studySeal.stampEnabled.v1"
    }

    private let defaults: UserDefaults

    var selectedSealID: String {
        didSet { defaults.set(selectedSealID, forKey: Keys.selectedSealID) }
    }
    var stampOnCardsEnabled: Bool {
        didSet { defaults.set(stampOnCardsEnabled, forKey: Keys.stampOnCardsEnabled) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.selectedSealID = defaults.string(forKey: Keys.selectedSealID) ?? "first_open"
        self.stampOnCardsEnabled = defaults.object(forKey: Keys.stampOnCardsEnabled) as? Bool ?? true
    }

    func evaluate(
        sessions: [ReadingSessionSnapshot],
        books: [Book],
        notesCount: Int
    ) -> [StudySealAchievement] {
        let totalMinutes = ReadingStatsCalculator.totalMinutes(sessions: sessions)
        let longestStreak = ReadingStatsCalculator.longestStreakDays(sessions: sessions)
        let shelfBooks = books.filter(\.isInBookshelf)
        let finishedCount = shelfBooks.filter { $0.readingStatus == .finished }.count
        let maxBookChaptersRead = shelfBooks.map(\.currentChapterIndex).max() ?? 0

        return [
            StudySealAchievement(
                id: "first_open",
                sealText: "初启书斋",
                title: "初启书斋",
                requirement: "累计阅读满 30 分钟",
                style: .zhuwen,
                currentValue: totalMinutes,
                targetValue: 30
            ),
            StudySealAchievement(
                id: "streak_7",
                sealText: "七日青灯",
                title: "七日青灯",
                requirement: "连续阅读满 7 天",
                style: .baiwen,
                currentValue: longestStreak,
                targetValue: 7
            ),
            StudySealAchievement(
                id: "streak_30",
                sealText: "持恒不辍",
                title: "持恒不辍",
                requirement: "连续阅读满 30 天",
                style: .zhuwen,
                currentValue: longestStreak,
                targetValue: 30
            ),
            StudySealAchievement(
                id: "hundred_hours",
                sealText: "夜读百时",
                title: "夜读百时",
                requirement: "累计阅读满 100 小时",
                style: .baiwen,
                currentValue: totalMinutes / 60,
                targetValue: 100
            ),
            StudySealAchievement(
                id: "shelf_10",
                sealText: "藏书盈架",
                title: "藏书盈架",
                requirement: "书架藏书达到 10 册",
                style: .zhuwen,
                currentValue: shelfBooks.count,
                targetValue: 10
            ),
            StudySealAchievement(
                id: "thousand_chapters",
                sealText: "千章破卷",
                title: "千章破卷",
                requirement: "单书阅读突破 1000 章",
                style: .baiwen,
                currentValue: maxBookChaptersRead,
                targetValue: 1000
            ),
            StudySealAchievement(
                id: "finished_3",
                sealText: "卷终落印",
                title: "卷终落印",
                requirement: "标记读完 3 册书籍",
                style: .zhuwen,
                currentValue: finishedCount,
                targetValue: 3
            ),
            StudySealAchievement(
                id: "notes_10",
                sealText: "金句采撷",
                title: "金句采撷",
                requirement: "累计划线与书摘满 10 条",
                style: .baiwen,
                currentValue: notesCount,
                targetValue: 10
            )
        ]
    }

    /// Resolves the active stamp metadata for decorating Quote Cards & Completion Cards.
    var activeStampDescriptor: (text: String, style: StudySealAchievement.CarvingStyle) {
        switch selectedSealID {
        case "streak_7": return ("七日青灯", .baiwen)
        case "streak_30": return ("持恒不辍", .zhuwen)
        case "hundred_hours": return ("夜读百时", .baiwen)
        case "shelf_10": return ("藏书盈架", .zhuwen)
        case "thousand_chapters": return ("千章破卷", .baiwen)
        case "finished_3": return ("卷终落印", .zhuwen)
        case "notes_10": return ("金句采撷", .baiwen)
        default: return ("观页书印", .zhuwen)
        }
    }
}

/// Reusable traditional 2×2 Chinese seal stamp (朱文/白文) for Achievement Wall, Quote Cards, and Completion Cards.
struct StudySealStampView: View {
    let sealText: String
    let style: StudySealAchievement.CarvingStyle
    var size: CGFloat = 46
    var locked: Bool = false

    private let cinnabar = Color(red: 0.74, green: 0.21, blue: 0.16)
    private let paperInk = Color(red: 0.98, green: 0.95, blue: 0.90)

    var body: some View {
        let chars = Array(sealText.prefix(4))
        let topRight = chars.indices.contains(0) ? String(chars[0]) : "观"
        let bottomRight = chars.indices.contains(1) ? String(chars[1]) : "页"
        let topLeft = chars.indices.contains(2) ? String(chars[2]) : "书"
        let bottomLeft = chars.indices.contains(3) ? String(chars[3]) : "印"
        let activeColor = locked ? Color.gray.opacity(0.45) : cinnabar

        ZStack {
            if style == .baiwen {
                RoundedRectangle(cornerRadius: size * 0.12, style: .continuous)
                    .fill(activeColor)
            } else {
                RoundedRectangle(cornerRadius: size * 0.12, style: .continuous)
                    .strokeBorder(activeColor, lineWidth: max(1.6, size * 0.055))
            }

            VStack(spacing: size * 0.02) {
                HStack(spacing: size * 0.04) {
                    Text(topLeft)
                    Text(topRight)
                }
                HStack(spacing: size * 0.04) {
                    Text(bottomLeft)
                    Text(bottomRight)
                }
            }
            .font(.system(size: size * 0.34, weight: .bold, design: .serif))
            .foregroundStyle(style == .baiwen ? paperInk : activeColor)
        }
        .frame(width: size, height: size)
        .rotationEffect(.degrees(-2.5))
        .opacity(locked ? 0.55 : 0.92)
    }
}
