import SwiftData
import SwiftUI

/// Zero-latency offline entity pills inside the reader paragraph dock: surfaces every archived character
/// (with avatar) and worldbuilding lore entry mentioned in the long-pressed paragraph, respecting spoiler ceiling.
struct ReaderParagraphEntityChipsStrip: View {
    @Environment(\.modelContext) private var modelContext

    let bookID: UUID
    let currentChapterIndex: Int
    let paragraphText: String
    let palette: AppSkinPalette
    let onTapEntity: (String) -> Void

    @State private var matchedCharacters: [BookCharacterEntry] = []
    @State private var matchedLore: [WorldbuildingEntry] = []

    var body: some View {
        Group {
            if !matchedCharacters.isEmpty || !matchedLore.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        HStack(spacing: 3) {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 9.5, weight: .bold))
                            Text("点查档案")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundStyle(palette.accent)
                        .padding(.trailing, 2)

                        ForEach(matchedCharacters) { ch in
                            Button {
                                onTapEntity(ch.name)
                            } label: {
                                HStack(spacing: 5) {
                                    CharacterAvatarView(
                                        characterID: ch.id,
                                        name: ch.name,
                                        size: 20,
                                        palette: palette,
                                        isHighlighted: true
                                    )
                                    Text(ch.name)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(palette.inkPrimary)
                                }
                                .padding(.leading, 4)
                                .padding(.trailing, 9)
                                .frame(minHeight: 32)
                                .background(palette.accent.opacity(0.12), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }

                        ForEach(matchedLore) { lore in
                            Button {
                                onTapEntity(lore.name)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: lore.category.systemImage)
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(palette.accent)
                                    Text(lore.name)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(palette.inkPrimary)
                                }
                                .padding(.horizontal, 9)
                                .frame(minHeight: 32)
                                .background(palette.cardElevated, in: Capsule())
                                .overlay(Capsule().stroke(palette.cardBorder, lineWidth: 0.6))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .task(id: "\(bookID.uuidString)|\(currentChapterIndex)|\(paragraphText.hashValue)") {
            let trimmed = paragraphText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                matchedCharacters = []
                matchedLore = []
                return
            }
            let chars = BookCharacterStore.entries(
                bookID: bookID,
                throughChapterIndex: currentChapterIndex,
                in: modelContext
            )
            matchedCharacters = Array(chars.filter { ch in
                if ch.name.count >= 2 && trimmed.contains(ch.name) { return true }
                return ch.aliasList.contains { $0.count >= 2 && trimmed.contains($0) }
            }.prefix(5))
            matchedLore = Array(
                WorldbuildingCodexStore.shared.matchingEntries(
                    in: trimmed,
                    bookID: bookID,
                    throughChapterIndex: currentChapterIndex
                ).prefix(4)
            )
        }
    }
}
