import Foundation
import Observation
import SwiftUI

// MARK: - SM-2 Spaced Repetition Engine (Feature 14)

enum SpacedRepetitionRating: Int, Sendable {
    case forgot = 1
    case fuzzy = 3
    case remembered = 5
}

struct SpacedRepetitionCard: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let front: String
    let back: String
    let sourceLabel: String
    var intervalDays: Double
    var easeFactor: Double
    var repetitions: Int
    var nextReviewAt: Date

    var isDue: Bool {
        nextReviewAt <= Date()
    }
}

@Observable
@MainActor
final class SpacedRepetitionStore {
    static let shared = SpacedRepetitionStore()

    private let key = "study.spacedRepetition.cards.v1"
    private let defaults: UserDefaults
    private(set) var cards: [SpacedRepetitionCard] = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode([SpacedRepetitionCard].self, from: data) {
            self.cards = decoded
        }
    }

    var dueCards: [SpacedRepetitionCard] {
        cards.filter(\.isDue).sorted { $0.nextReviewAt < $1.nextReviewAt }
    }

    /// Syncs entries from `VocabularyStore` and user-provided highlight excerpts into SM-2 deck without overwriting schedules.
    func syncFromVocabularyAndHighlights(
        vocabularyEntries: [VocabularyEntry],
        highlightExcerpts: [(id: String, excerpt: String, note: String, bookTitle: String)] = []
    ) {
        var existingByID = Dictionary(uniqueKeysWithValues: cards.map { ($0.id, $0) })
        var changed = false

        for entry in vocabularyEntries {
            let cid = "vocab-\(entry.id.uuidString)"
            if existingByID[cid] == nil {
                let backText = entry.translation.isEmpty ? entry.contextSentence : "\(entry.translation)\n\(entry.contextSentence)"
                existingByID[cid] = SpacedRepetitionCard(
                    id: cid,
                    front: entry.word,
                    back: backText.trimmingCharacters(in: .whitespacesAndNewlines),
                    sourceLabel: entry.bookTitle.isEmpty ? "生词本" : "生词 · 《\(entry.bookTitle)》",
                    intervalDays: 0,
                    easeFactor: 2.5,
                    repetitions: 0,
                    nextReviewAt: Date()
                )
                changed = true
            }
        }

        for hl in highlightExcerpts {
            let cid = "hl-\(hl.id)"
            if existingByID[cid] == nil, !hl.excerpt.isEmpty {
                existingByID[cid] = SpacedRepetitionCard(
                    id: cid,
                    front: hl.excerpt,
                    back: hl.note.isEmpty ? "（无额外批注，回想这段金句的上下文）" : hl.note,
                    sourceLabel: "划线 · 《\(hl.bookTitle)》",
                    intervalDays: 0,
                    easeFactor: 2.5,
                    repetitions: 0,
                    nextReviewAt: Date()
                )
                changed = true
            }
        }

        if changed {
            cards = Array(existingByID.values)
            persist()
        }
    }

    func review(cardID: String, rating: SpacedRepetitionRating) {
        guard let idx = cards.firstIndex(where: { $0.id == cardID }) else { return }
        var card = cards[idx]
        let q = Double(rating.rawValue)
        if rating == .forgot {
            card.repetitions = 0
            card.intervalDays = 0.02 // ~30 minutes
        } else {
            card.repetitions += 1
            if card.repetitions == 1 {
                card.intervalDays = rating == .fuzzy ? 1 : 2
            } else if card.repetitions == 2 {
                card.intervalDays = rating == .fuzzy ? 3 : 6
            } else {
                card.intervalDays = max(1, card.intervalDays * card.easeFactor)
            }
            let delta = 0.1 - (5.0 - q) * (0.08 + (5.0 - q) * 0.02)
            card.easeFactor = max(1.3, card.easeFactor + delta)
        }
        card.nextReviewAt = Date().addingTimeInterval(card.intervalDays * 86_400)
        cards[idx] = card
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(cards) {
            defaults.set(data, forKey: key)
        }
    }
}

/// Interactive Anki-style Spaced Repetition Review Sheet for Vocabulary & Highlight Notes.
struct SpacedRepetitionReviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let extraHighlights: [(id: String, excerpt: String, note: String, bookTitle: String)]

    @State private var store = SpacedRepetitionStore.shared
    @State private var isRevealed = false
    @State private var reviewedThisSession = 0

    init(extraHighlights: [(id: String, excerpt: String, note: String, bookTitle: String)] = []) {
        self.extraHighlights = extraHighlights
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var currentCard: SpacedRepetitionCard? {
        store.dueCards.first
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                HStack {
                    Text("待复习 \(store.dueCards.count) 张")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(palette.accent)
                    Spacer()
                    Text("本次已完成 \(reviewedThisSession) 张")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(palette.inkMuted)
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)

                Spacer()

                if let card = currentCard {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(card.sourceLabel)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(palette.accent.opacity(0.12), in: Capsule())

                        Text(card.front)
                            .font(.bookSerif(size: 20, weight: .semibold))
                            .foregroundStyle(palette.inkPrimary)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        if isRevealed {
                            Divider().opacity(0.35)
                            Text(card.back)
                                .font(.bookSerif(size: 15))
                                .foregroundStyle(palette.inkSecondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .transition(.opacity.combined(with: .move(edge: .bottom)))
                        } else {
                            Spacer(minLength: 24)
                            Text("轻点卡片查看释义 / 批注")
                                .font(.caption)
                                .foregroundStyle(palette.inkMuted)
                                .frame(maxWidth: .infinity, alignment: .center)
                        }
                    }
                    .padding(22)
                    .frame(maxWidth: .infinity, minHeight: 240, alignment: .topLeading)
                    .studyCard(palette, cornerRadius: 22)
                    .padding(.horizontal, 20)
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isRevealed.toggle()
                        }
                    }

                    Spacer()

                    if isRevealed {
                        HStack(spacing: 10) {
                            ratingButton(title: "忘了", subtitle: "稍后重来", tint: .red) {
                                submit(.forgot, card: card)
                            }
                            ratingButton(title: "模糊", subtitle: "明日巩固", tint: .orange) {
                                submit(.fuzzy, card: card)
                            }
                            ratingButton(title: "记住了", subtitle: "拉长间隔", tint: .green) {
                                submit(.remembered, card: card)
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.bottom, 20)
                    } else {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                isRevealed = true
                            }
                        } label: {
                            Text("显示答案")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(palette.primaryButtonFg)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(palette.accent, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 20)
                    }
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 46))
                            .foregroundStyle(palette.accent)
                        Text("今日记忆曲线复习已清零")
                            .font(.bookSerif(size: 19, weight: .bold))
                            .foregroundStyle(palette.inkPrimary)
                        Text("共收录 \(store.cards.count) 张生词与金句卡片，系统将按艾宾浩斯曲线自动安排下次回顾。")
                            .font(.caption)
                            .foregroundStyle(palette.inkMuted)
                            .multilineTextAlignment(.center)
                    }
                    .padding(28)
                    Spacer()
                }
            }
            .studyCanvas(palette)
            .navigationTitle("间隔重复记忆卡片")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(palette.accent)
                }
            }
            .onAppear {
                store.syncFromVocabularyAndHighlights(
                    vocabularyEntries: VocabularyStore.shared.entries,
                    highlightExcerpts: extraHighlights
                )
            }
        }
    }

    private func submit(_ rating: SpacedRepetitionRating, card: SpacedRepetitionCard) {
        withAnimation(.easeInOut(duration: 0.18)) {
            store.review(cardID: card.id, rating: rating)
            reviewedThisSession += 1
            isRevealed = false
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func ratingButton(title: String, subtitle: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(tint)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
