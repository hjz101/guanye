import SwiftData
import SwiftUI
import UIKit

// MARK: - 1. Inner Monologue / Telepathy Frosted Thought Bubble

struct ReaderThoughtGlassBubbleView<Content: View>: View {
    let isDark: Bool
    let accent: Color
    @ViewBuilder let content: () -> Content

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 15, style: .continuous)
    }

    var body: some View {
        content()
            .italic()
            .opacity(0.88)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(
                        isDark
                            ? Color.white.opacity(0.055)
                            : Color.white.opacity(0.54)
                    )
                    shape.fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(isDark ? 0.12 : 0.42),
                                accent.opacity(isDark ? 0.04 : 0.025),
                                Color.clear
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                }
            }
            .overlay {
                shape.stroke(
                    isDark
                        ? Color.white.opacity(0.24)
                        : accent.opacity(0.28),
                    style: StrokeStyle(lineWidth: 0.9, dash: [4.5, 3.5])
                )
            }
            .shadow(color: Color.black.opacity(isDark ? 0.16 : 0.05), radius: 6, y: 2)
            .padding(.vertical, 2)
    }
}

// MARK: - 2A. System Prompt / HUD Status Liquid Glass Card

struct ReaderSystemHUDGlassCardView<Content: View>: View {
    let isDark: Bool
    let accent: Color
    @ViewBuilder let content: () -> Content

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 13, style: .continuous)
    }

    var body: some View {
        HStack(spacing: 0) {
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 15)
                .padding(.trailing, 13)
                .padding(.vertical, 10)
        }
        .background {
            ZStack {
                shape.fill(.ultraThinMaterial)
                shape.fill(accent.opacity(isDark ? 0.16 : 0.09))
                shape.fill(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(isDark ? 0.14 : 0.46),
                            accent.opacity(isDark ? 0.06 : 0.03),
                            Color.clear
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            }
        }
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [accent, accent.opacity(0.55)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: 3.2)
                .padding(.vertical, 7)
                .padding(.leading, 5)
        }
        .overlay {
            shape.strokeBorder(
                LinearGradient(
                    colors: [
                        Color.white.opacity(isDark ? 0.30 : 0.78),
                        accent.opacity(isDark ? 0.42 : 0.32)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 0.85
            )
        }
        .shadow(color: accent.opacity(isDark ? 0.18 : 0.08), radius: 8, y: 3)
        .padding(.vertical, 2)
    }
}

// MARK: - 2B. Letter / Edict / Notice Stationery Glass Card

struct ReaderLetterGlassCardView<Content: View>: View {
    let isDark: Bool
    let accent: Color
    @ViewBuilder let content: () -> Content

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 11, style: .continuous)
    }

    private var parchmentTint: Color {
        isDark
            ? Color(red: 0.56, green: 0.44, blue: 0.28).opacity(0.16)
            : Color(red: 0.88, green: 0.79, blue: 0.62).opacity(0.24)
    }

    var body: some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 15)
            .padding(.trailing, 13)
            .padding(.vertical, 10)
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(parchmentTint)
                    shape.fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(isDark ? 0.09 : 0.38),
                                Color.clear
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                }
            }
            .overlay(alignment: .leading) {
                Rectangle()
                    .fill(accent.opacity(isDark ? 0.62 : 0.48))
                    .frame(width: 2.2)
                    .padding(.vertical, 9)
                    .padding(.leading, 6)
            }
            .overlay {
                shape.strokeBorder(
                    isDark
                        ? Color(red: 0.82, green: 0.72, blue: 0.55).opacity(0.22)
                        : Color(red: 0.62, green: 0.48, blue: 0.30).opacity(0.24),
                    lineWidth: 0.8
                )
            }
            .shadow(color: Color.black.opacity(isDark ? 0.18 : 0.05), radius: 6, y: 2)
            .padding(.vertical, 2)
    }
}

// MARK: - 3. Classical Poetry / Inscription Centered Stationery Card

struct ReaderPoetryGlassCardView<Content: View>: View {
    let isDark: Bool
    let accent: Color
    @ViewBuilder let content: () -> Content

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 13, style: .continuous)
    }

    var body: some View {
        VStack(spacing: 7) {
            ornamentRule
            content()
                .multilineTextAlignment(.center)
            ornamentRule
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background {
            ZStack {
                shape.fill(.ultraThinMaterial)
                shape.fill(
                    isDark
                        ? Color.white.opacity(0.045)
                        : Color.white.opacity(0.46)
                )
            }
        }
        .overlay {
            shape.strokeBorder(
                isDark
                    ? Color.white.opacity(0.16)
                    : accent.opacity(0.20),
                lineWidth: 0.75
            )
        }
        .padding(.vertical, 3)
    }

    private var ornamentRule: some View {
        LinearGradient(
            colors: [.clear, accent.opacity(isDark ? 0.48 : 0.36), .clear],
            startPoint: .leading,
            endPoint: .trailing
        )
        .frame(height: 0.8)
        .padding(.horizontal, 28)
    }
}

// MARK: - 4. Cinematic Scene / Time Transition Divider Capsule

struct ReaderSceneTransitionPillView: View {
    let label: String?
    let isDark: Bool
    let accent: Color
    let inkColor: Color

    var body: some View {
        HStack(spacing: 10) {
            hairline(leading: true)

            Text(label ?? "✦")
                .font(.system(size: 12, weight: .medium, design: .serif))
                .foregroundStyle(inkColor.opacity(0.76))
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background {
                    ZStack {
                        Capsule().fill(.ultraThinMaterial)
                        Capsule().fill(isDark ? Color.white.opacity(0.08) : Color.white.opacity(0.62))
                    }
                }
                .overlay {
                    Capsule()
                        .strokeBorder(
                            isDark ? Color.white.opacity(0.20) : accent.opacity(0.24),
                            lineWidth: 0.75
                        )
                }

            hairline(leading: false)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }

    private func hairline(leading: Bool) -> some View {
        LinearGradient(
            colors: leading
                ? [.clear, accent.opacity(isDark ? 0.42 : 0.30)]
                : [accent.opacity(isDark ? 0.42 : 0.30), .clear],
            startPoint: .leading,
            endPoint: .trailing
        )
        .frame(height: 0.8)
    }
}

// MARK: - 5. Leading Luminous Heat Bar for High-Comment Paragraphs

struct ReaderHotParagraphGlowBarModifier: ViewModifier {
    let intensity: Double
    let accent: Color
    let isDark: Bool

    func body(content: Content) -> some View {
        if intensity > 0.01 {
            let clamped = min(max(intensity, 0.2), 1.0)
            let warmGold = Color(red: 0.98, green: 0.62, blue: 0.20)
            content
                .padding(.leading, 9)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    warmGold.opacity(0.45 + 0.50 * clamped),
                                    accent.opacity(0.40 + 0.48 * clamped)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(width: 2.8)
                        .shadow(
                            color: warmGold.opacity(isDark ? 0.55 * clamped : 0.32 * clamped),
                            radius: 4 + 4 * clamped,
                            x: 0,
                            y: 0
                        )
                        .padding(.vertical, 2)
                }
        } else {
            content
        }
    }
}

// MARK: - 6. Spoiler-Safe Floating Liquid Glass Character Quick-Lookup Card

struct ReaderCharacterQuickLookupCard: View {
    let bookID: UUID
    let bookTitle: String
    let currentChapterIndex: Int
    let entries: [BookCharacterEntry]
    let fallbackQuery: String?
    let palette: AppSkinPalette
    let onOpenFullGraph: () -> Void
    let onOpenSpoilerFreeRecall: (String) -> Void
    var onHighlightRuleAdded: ((String) -> Void)? = nil
    let onDismiss: () -> Void

    @State private var selectedIndex: Int = 0
    @State private var highlightStore = HighlightRuleStore.shared
    @State private var foreshadowingStore = ForeshadowingStore.shared
    @State private var codexStore = WorldbuildingCodexStore.shared

    private var activeEntry: BookCharacterEntry? {
        guard !entries.isEmpty else { return nil }
        return entries[min(max(0, selectedIndex), entries.count - 1)]
    }

    private var relatedLoreEntries: [WorldbuildingEntry] {
        let query = [activeEntry?.name, fallbackQuery]
            .compactMap { $0 }
            .joined(separator: " ")
        guard !query.isEmpty else { return [] }
        return Array(
            codexStore.matchingEntries(
                in: query,
                bookID: bookID,
                throughChapterIndex: currentChapterIndex
            ).prefix(2)
        )
    }

    private var relatedClues: [ForeshadowingClue] {
        guard let name = activeEntry?.name ?? fallbackQuery, !name.isEmpty else { return [] }
        let searchTerms = [name] + (activeEntry?.aliasList ?? [])
        return foreshadowingStore.clues(for: bookID).filter { clue in
            clue.chapterIndex <= currentChapterIndex && searchTerms.contains { term in
                term.count >= 2 && (clue.excerpt.contains(term) || clue.note.contains(term))
            }
        }
    }

    private var isActiveNameHighlighted: Bool {
        guard let name = activeEntry?.name ?? fallbackQuery, !name.isEmpty else { return false }
        return highlightStore.rules.contains { rule in
            rule.isEnabled && rule.pattern.contains(name)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer()

            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 8) {
                    Image(systemName: "person.text.rectangle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.accent)
                    Text("防剧透人物速查")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Text("截至第 \(currentChapterIndex + 1) 章")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(palette.accent.opacity(0.12), in: Capsule())

                    Spacer()

                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(palette.inkMuted)
                            .frame(width: 28, height: 28)
                            .background(palette.cardElevated, in: Circle())
                    }
                    .buttonStyle(.plain)
                }

                if entries.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Array(entries.enumerated()), id: \.element.id) { idx, entry in
                                let isSelected = (idx == selectedIndex)
                                Button {
                                    withAnimation(.easeInOut(duration: 0.16)) {
                                        selectedIndex = idx
                                    }
                                } label: {
                                    Text(entry.name)
                                        .font(.caption.weight(isSelected ? .semibold : .medium))
                                        .foregroundStyle(isSelected ? palette.primaryButtonFg : palette.inkPrimary)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(
                                            isSelected ? palette.accent : palette.cardElevated,
                                            in: Capsule()
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                if let entry = activeEntry {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .center, spacing: 9) {
                            CharacterAvatarView(
                                characterID: entry.id,
                                name: entry.name,
                                size: 38,
                                palette: palette,
                                isHighlighted: true
                            )

                            Text(entry.name)
                                .font(.bookSerif(size: 18, weight: .bold))
                                .foregroundStyle(palette.inkPrimary)

                            if !entry.aliasList.isEmpty {
                                Text(entry.aliasList.joined(separator: " · "))
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                                    .lineLimit(1)
                            }

                            Spacer()

                            Text("第 \(entry.firstSeenChapterIndex + 1)–\(entry.lastSeenChapterIndex + 1) 章")
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(palette.inkSecondary)
                        }

                        Text(entry.summary.isEmpty ? "已在《\(bookTitle)》前文中出场，暂无详细批注。" : entry.summary)
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)
                            .lineSpacing(3.5)
                            .lineLimit(5)
                    }
                    .padding(11)
                    .background(palette.cardElevated.opacity(0.65), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                } else {
                    Text("本段暂未匹配到已整理的人物档案，可直接打开人物关系图谱或进行防剧透前文溯源。")
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                        .lineSpacing(3)
                }

                if !relatedLoreEntries.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 5) {
                            Image(systemName: "books.vertical")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(palette.accent)
                            Text("本地世界观词条（\(relatedLoreEntries.count)）")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(palette.inkSecondary)
                        }
                        ForEach(relatedLoreEntries) { lore in
                            HStack(alignment: .top, spacing: 6) {
                                Text(lore.category.displayName)
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(palette.accent)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(palette.accent.opacity(0.12), in: Capsule())
                                Text("\(lore.name)：\(lore.summary)")
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkSecondary)
                                    .lineLimit(2)
                            }
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.cardElevated.opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                if !relatedClues.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 5) {
                            Image(systemName: "sparkle.magnifyingglass")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(palette.accent)
                            Text("关联伏笔线索（\(relatedClues.count)）")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(palette.inkSecondary)
                        }
                        ForEach(relatedClues.prefix(2)) { clue in
                            HStack(alignment: .top, spacing: 6) {
                                Text(clue.status.displayName)
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(clue.status == .resolved ? .green : palette.accent)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background((clue.status == .resolved ? Color.green : palette.accent).opacity(0.12), in: Capsule())
                                Text("第\(clue.chapterIndex + 1)章 · \(clue.note.isEmpty ? clue.excerpt : clue.note)")
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkSecondary)
                                    .lineLimit(2)
                            }
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.cardElevated.opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                HStack(spacing: 8) {
                    Button(action: onOpenFullGraph) {
                        Label("人物图谱", systemImage: "point.3.connected.trianglepath.dotted")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.primaryButtonFg)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(palette.accent, in: Capsule())
                    }
                    .buttonStyle(.plain)

                    if let targetName = activeEntry?.name ?? fallbackQuery, !targetName.isEmpty {
                        Button {
                            guard !isActiveNameHighlighted else { return }
                            let rule = HighlightRule(
                                name: "人物 · \(targetName)",
                                pattern: targetName,
                                isRegex: false,
                                colorHex: HighlightInkColor.indigo.hex,
                                style: .liquidGlassPill,
                                isEnabled: true,
                                scope: bookTitle
                            )
                            highlightStore.add(rule)
                            onHighlightRuleAdded?(targetName)
                        } label: {
                            Label(isActiveNameHighlighted ? "已高亮" : "加胶囊", systemImage: isActiveNameHighlighted ? "checkmark" : "capsule.inset.filled")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(isActiveNameHighlighted ? palette.inkMuted : palette.accent)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .background(palette.accent.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)

                        Button {
                            onOpenSpoilerFreeRecall(targetName)
                        } label: {
                            Label("溯源", systemImage: "clock.arrow.circlepath")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.accent)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .background(palette.accent.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .shadow(color: palette.shelfShadow, radius: 14, y: 5)
            .padding(.horizontal, 14)
            .padding(.bottom, 14)
        }
    }
}

/// Zero-latency offline archive preview strip embedded directly inside `textSelectionDock`.
/// Instantly surfaces matched local characters (with portraits), worldbuilding terms, or clues without spending any AI token.
struct ReaderSelectionOfflineArchiveBanner: View {
    @Environment(\.modelContext) private var modelContext

    let bookID: UUID
    let currentChapterIndex: Int
    let selectedText: String
    let palette: AppSkinPalette
    let onTapOpenFullLookup: () -> Void

    @State private var result = AICompanionLocalLookupResult(characters: [], worldbuilding: [], clues: [])

    var body: some View {
        Group {
            if !result.isEmpty {
                Button(action: onTapOpenFullLookup) {
                    HStack(spacing: 10) {
                        if let firstChar = result.characters.first {
                            CharacterAvatarView(
                                characterID: firstChar.id,
                                name: firstChar.name,
                                size: 36,
                                palette: palette,
                                isHighlighted: true
                            )
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 5) {
                                    Text(firstChar.name)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(palette.inkPrimary)
                                    Text("0秒本地档案")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(palette.accent)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1.5)
                                        .background(palette.accent.opacity(0.12), in: Capsule())
                                }
                                Text(firstChar.summary.isEmpty ? firstChar.chapterSpan : firstChar.summary)
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkSecondary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                        } else if let firstLore = result.worldbuilding.first {
                            ZStack {
                                Circle()
                                    .fill(palette.accent.opacity(0.12))
                                    .frame(width: 34, height: 34)
                                Image(systemName: "books.vertical.fill")
                                    .font(.caption)
                                    .foregroundStyle(palette.accent)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 5) {
                                    Text(firstLore.name)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(palette.inkPrimary)
                                    Text(firstLore.category.displayName)
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(palette.accent)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1.5)
                                        .background(palette.accent.opacity(0.12), in: Capsule())
                                }
                                Text(firstLore.summary)
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkSecondary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                        } else if let firstClue = result.clues.first {
                            ZStack {
                                Circle()
                                    .fill(palette.accent.opacity(0.12))
                                    .frame(width: 34, height: 34)
                                Image(systemName: "sparkle.magnifyingglass")
                                    .font(.caption)
                                    .foregroundStyle(palette.accent)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text("关联伏笔 · 第 \(firstClue.chapterIndex + 1) 章")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                                Text(firstClue.note)
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkSecondary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                        }

                        Spacer(minLength: 4)

                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.inkMuted)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.cardElevated.opacity(0.75), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .task(id: "\(bookID.uuidString)-\(currentChapterIndex)-\(selectedText)") {
            let chars = BookCharacterStore.entries(
                bookID: bookID,
                throughChapterIndex: currentChapterIndex,
                in: modelContext
            )
            let lore = WorldbuildingCodexStore.shared.entries(for: bookID)
            let clues = ForeshadowingStore.shared.clues(for: bookID)
            result = AICompanionLocalLookupResult.match(
                queryText: selectedText,
                characters: chars,
                worldbuilding: lore,
                clues: clues,
                maxChapterIndex: currentChapterIndex
            )
        }
    }
}
