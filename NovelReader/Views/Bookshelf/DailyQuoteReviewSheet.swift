import SwiftUI
import UIKit

/// Editorial "每日一签" daily quote & Leitner spaced-repetition highlight review sheet.
struct DailyQuoteReviewSheet: View {
    enum TabMode: String, CaseIterable, Identifiable {
        case dailyFortune = "每日一签"
        case spacedReview = "温故知新"
        var id: String { rawValue }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let notes: [LocalReaderNote]

    @State private var store = DailyQuoteReviewStore.shared
    @State private var tab: TabMode = .dailyFortune
    @State private var selectedInkFilter: HighlightInkColor? = nil
    @State private var reviewIndex = 0
    @State private var reviewedCount = 0
    @State private var shareImage: UIImage?

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var allEntries: [DailyQuoteEntry] {
        let base = DailyQuoteReviewStore.entries(from: notes)
        guard let ink = selectedInkFilter else { return base }
        return base.filter { $0.inkHex.caseInsensitiveCompare(ink.hex) == .orderedSame }
    }

    private var todayKey: String {
        ReadingStatsCalculator.dayKey(for: .now)
    }

    private var currentDailyQuote: DailyQuoteEntry? {
        store.dailyQuote(from: allEntries, dayKey: todayKey)
    }

    private var dueEntries: [DailyQuoteEntry] {
        store.dueReviewEntries(from: allEntries, now: .now, limit: 8)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Picker("模式", selection: $tab) {
                        ForEach(TabMode.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)

                    inkFilterRow

                    if allEntries.isEmpty {
                        emptyStateCard
                    } else if tab == .dailyFortune, let quote = currentDailyQuote {
                        dailyQuoteStage(quote)
                    } else {
                        spacedReviewStage
                    }
                }
                .padding(16)
            }
            .studyCanvas(palette)
            .navigationTitle("每日一签与书摘复习")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .sheet(isPresented: Binding(
                get: { shareImage != nil },
                set: { if !$0 { shareImage = nil } }
            )) {
                if let img = shareImage {
                    ShareActivitySheet(activityItems: [img]) {
                        shareImage = nil
                    }
                }
            }
        }
    }

    private var inkFilterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterChip(title: "全部墨色", active: selectedInkFilter == nil, swatchHex: nil) {
                    selectedInkFilter = nil
                }
                ForEach(HighlightInkColor.allCases) { ink in
                    filterChip(
                        title: ink.displayName,
                        active: selectedInkFilter == ink,
                        swatchHex: ink.hex
                    ) {
                        selectedInkFilter = (selectedInkFilter == ink) ? nil : ink
                    }
                }
            }
        }
    }

    private func filterChip(title: String, active: Bool, swatchHex: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let hex = swatchHex, let col = UIColor(hexString: hex) {
                    Circle().fill(Color(uiColor: col)).frame(width: 8, height: 8)
                }
                Text(title)
                    .font(.caption.weight(active ? .semibold : .medium))
                    .foregroundStyle(active ? palette.primaryButtonFg : palette.inkPrimary)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 34)
            .background(active ? palette.primaryButtonBg : palette.cardSurface, in: Capsule())
            .overlay(Capsule().strokeBorder(active ? Color.clear : palette.cardBorder, lineWidth: 0.8))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func dailyQuoteStage(_ quote: DailyQuoteEntry) -> some View {
        quoteCard(entry: quote, badgeTitle: "今日一签 · \(todayKey)")

        HStack(spacing: 10) {
            Button {
                withAnimation(AppMotion.snappy) {
                    store.shuffleDailyQuote(dayKey: todayKey)
                    store.publishDailyQuoteToWidget(from: notes, isPrivacyLocked: false, dayKey: todayKey)
                }
            } label: {
                Label("换一签", systemImage: "shuffle")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.inkPrimary)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .liquidGlassSurface(palette, in: Capsule(), interactive: true)
            }
            .buttonStyle(.plain)

            Button {
                renderShareCard(for: quote)
            } label: {
                Label("导出签卡", systemImage: "square.and.arrow.up")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.inkPrimary)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .liquidGlassSurface(palette, in: Capsule(), interactive: true)
            }
            .buttonStyle(.plain)
        }

        Button {
            jumpToQuote(quote)
        } label: {
            Label("跳回原文所在段落", systemImage: "book.pages")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 46)
        }
        .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
    }

    @ViewBuilder
    private var spacedReviewStage: some View {
        let queue = dueEntries
        if queue.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 38))
                    .foregroundStyle(palette.accent)
                Text("今日书摘已全部温习完成")
                    .font(.headline)
                    .foregroundStyle(palette.inkPrimary)
                Text(reviewedCount > 0 ? "本次共巩固 \(reviewedCount) 条划线，系统已按艾宾浩斯节奏安排下次重逢。" : "暂无待复习书摘，继续阅读划线后会陆续加入复习队列。")
                    .font(.footnote)
                    .foregroundStyle(palette.inkSecondary)
                    .multilineTextAlignment(.center)
            }
            .padding(24)
            .frame(maxWidth: .infinity)
            .studyCard(palette, cornerRadius: 20)
        } else {
            let safeIdx = min(reviewIndex, queue.count - 1)
            let entry = queue[safeIdx]

            HStack {
                Text("今日待温习")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkMuted)
                Spacer()
                Text("剩余 \(queue.count) 条 · 已完成 \(reviewedCount) 条")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(palette.accent)
            }

            quoteCard(entry: entry, badgeTitle: "书摘复习 · \(store.nextIntervalLabel(for: entry.id))")

            HStack(spacing: 10) {
                Button {
                    withAnimation(AppMotion.snappy) {
                        store.recordReview(noteID: entry.id, remembered: false)
                        reviewedCount += 1
                        reviewIndex = 0
                    }
                } label: {
                    Label("明天再温习", systemImage: "arrow.counterclockwise")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                }
                .buttonStyle(.plain)

                Button {
                    withAnimation(AppMotion.snappy) {
                        store.recordReview(noteID: entry.id, remembered: true)
                        reviewedCount += 1
                        reviewIndex = 0
                    }
                } label: {
                    Label("记住了", systemImage: "checkmark")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 46)
                }
                .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
            }

            Button {
                jumpToQuote(entry)
            } label: {
                Label("回看原文上下文", systemImage: "arrow.up.right.square")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(palette.accent)
                    .frame(minHeight: 40)
            }
            .buttonStyle(.plain)
        }
    }

    private func quoteCard(entry: DailyQuoteEntry, badgeTitle: String) -> some View {
        let inkColor = UIColor(hexString: entry.inkHex).map { Color(uiColor: $0) } ?? palette.accent
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                HStack(spacing: 6) {
                    Circle().fill(inkColor).frame(width: 8, height: 8)
                    Text(badgeTitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkMuted)
                }
                Spacer()
                Text("观页")
                    .font(.bookSerif(size: 12, weight: .bold))
                    .foregroundStyle(inkColor.opacity(0.8))
            }

            Text("「\(entry.displayQuote)」")
                .font(.bookSerif(size: 19, weight: .medium))
                .foregroundStyle(palette.inkPrimary)
                .lineSpacing(8)
                .frame(maxWidth: .infinity, alignment: .leading)

            if !entry.noteText.isEmpty {
                Text(entry.noteText)
                    .font(.footnote)
                    .foregroundStyle(palette.inkSecondary)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(inkColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            Divider().opacity(0.35)

            Text("—— \(entry.citationText)")
                .font(.caption.weight(.medium))
                .foregroundStyle(palette.inkSecondary)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(20)
        .studyCard(palette, cornerRadius: 22)
    }

    private var emptyStateCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "quote.opening")
                .font(.largeTitle)
                .foregroundStyle(palette.inkMuted)
            Text("暂无书摘记录")
                .font(.headline)
                .foregroundStyle(palette.inkPrimary)
            Text("在阅读正文时长按段落划线或写下批注，即可自动生成每日一签与间隔复习卡片。")
                .font(.footnote)
                .foregroundStyle(palette.inkSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(28)
        .frame(maxWidth: .infinity)
        .studyCard(palette, cornerRadius: 20)
    }

    private func jumpToQuote(_ entry: DailyQuoteEntry) {
        let route = AppIntentRoute.openBook(
            id: entry.bookID,
            chapterIndex: entry.chapterIndex,
            paragraphIndex: entry.paragraphIndex
        )
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            AppIntentRouteRelay.shared.enqueue(route)
        }
    }

    private func renderShareCard(for entry: DailyQuoteEntry) {
        let card = quoteCard(entry: entry, badgeTitle: "观页 · 每日一签")
            .padding(24)
            .frame(width: 390)
            .background(palette.canvasTop)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 3.0
        if let uiImage = renderer.uiImage {
            shareImage = uiImage
        }
    }
}
