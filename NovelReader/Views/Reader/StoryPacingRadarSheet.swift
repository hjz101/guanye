import SwiftUI

// MARK: - Story Pacing & Timeline Models

struct ChapterPacingPoint: Identifiable, Sendable {
    let chapterIndex: Int
    let title: String
    let charCount: Int
    let heatScore: Double // 0.0 ... 1.0
    let bookmarkCount: Int
    let isPeak: Bool

    var id: Int { chapterIndex }
}

struct StoryTimelineMilestone: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let bookID: UUID
    let chapterIndex: Int
    let chapterTitle: String
    var title: String
    var note: String
    let createdAt: Date

    init(
        id: UUID = UUID(),
        bookID: UUID,
        chapterIndex: Int,
        chapterTitle: String,
        title: String,
        note: String = "",
        createdAt: Date = Date()
    ) {
        self.id = id
        self.bookID = bookID
        self.chapterIndex = chapterIndex
        self.chapterTitle = chapterTitle
        self.title = title
        self.note = note
        self.createdAt = createdAt
    }
}

@Observable
@MainActor
final class StoryTimelineStore {
    static let shared = StoryTimelineStore()

    private let key = "reader.storyTimeline.milestones.v1"
    private let defaults: UserDefaults
    private(set) var milestones: [StoryTimelineMilestone] = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode([StoryTimelineMilestone].self, from: data) {
            self.milestones = decoded
        }
    }

    func milestones(for bookID: UUID) -> [StoryTimelineMilestone] {
        milestones
            .filter { $0.bookID == bookID }
            .sorted { $0.chapterIndex < $1.chapterIndex }
    }

    func add(_ milestone: StoryTimelineMilestone) {
        milestones.append(milestone)
        persist()
    }

    func delete(id: UUID) {
        milestones.removeAll { $0.id == id }
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(milestones) {
            defaults.set(data, forKey: key)
        }
    }
}

enum StoryPacingAnalyzer {
    private static let climaxTokens = ["突破", "决战", "大结局", "终战", "爆发", "血战", "真相", "觉醒", "反转", "陨落", "秘境", "大战"]

    static func analyze(
        chapters: [ChapterMeta],
        bookmarks: [Bookmark],
        currentChapterIndex: Int,
        dwellHeatMap: [Int: Double] = [:]
    ) -> [ChapterPacingPoint] {
        guard !chapters.isEmpty else { return [] }
        let bookmarkByChapter = Dictionary(grouping: bookmarks, by: \.chapterIndex).mapValues(\.count)

        // Window around current chapter (up to 60 chapters) so waveform stays legible even on 2000-chapter epics
        let windowRadius = 30
        let start = max(0, currentChapterIndex - windowRadius)
        let end = min(chapters.count, start + 60)
        let slice = Array(chapters[start..<end])

        let rawScores: [(ChapterMeta, Double, Int)] = slice.map { meta in
            let titleBonus: Double = climaxTokens.contains(where: { meta.title.contains($0) }) ? 0.35 : 0
            let exclaimBonus: Double = (meta.title.contains("！") || meta.title.contains("!")) ? 0.20 : 0
            let bmCount = bookmarkByChapter[meta.index] ?? 0
            let bmBonus = min(0.40, Double(bmCount) * 0.18)
            let base = 0.25 + Double((meta.index * 17 + meta.title.count * 7) % 25) / 100.0
            let heuristicScore = min(1.0, base + titleBonus + exclaimBonus + bmBonus)
            let score: Double
            if let realHeat = dwellHeatMap[meta.index] {
                score = min(1.0, max(realHeat * 0.72 + heuristicScore * 0.28, realHeat))
            } else {
                score = heuristicScore
            }
            return (meta, score, bmCount)
        }

        let peakThreshold = max(0.70, (rawScores.map(\.1).max() ?? 0.8) * 0.85)
        return rawScores.map { meta, score, bmCount in
            ChapterPacingPoint(
                chapterIndex: meta.index,
                title: meta.title,
                charCount: 0,
                heatScore: score,
                bookmarkCount: bmCount,
                isPeak: score >= peakThreshold
            )
        }
    }
}

/// Interactive Story Pacing Waveform & Timeline Sheet.
struct StoryPacingRadarSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let bookID: UUID
    let bookTitle: String
    let chapters: [ChapterMeta]
    let bookmarks: [Bookmark]
    let currentChapterIndex: Int
    let currentChapterTitle: String
    let onJumpToChapter: (Int) -> Void

    @State private var timelineStore = StoryTimelineStore.shared
    @State private var dwellHeatStore = ChapterDwellHeatStore.shared
    @State private var points: [ChapterPacingPoint] = []
    @State private var selectedPoint: ChapterPacingPoint? = nil
    @State private var showAddMilestone = false
    @State private var milestoneTitle = ""
    @State private var milestoneNote = ""

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var bookMilestones: [StoryTimelineMilestone] {
        timelineStore.milestones(for: bookID)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Waveform card
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("章节高能热力波形", systemImage: "waveform.path.ecg")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                            Spacer()
                            Text("点击柱条跳转章节")
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                        }

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(alignment: .bottom, spacing: 5) {
                                ForEach(points) { pt in
                                    let isCurrent = pt.chapterIndex == currentChapterIndex
                                    let isSelected = selectedPoint?.chapterIndex == pt.chapterIndex
                                    VStack(spacing: 4) {
                                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                                            .fill(
                                                isCurrent ? palette.accent :
                                                (pt.isPeak ? palette.accent.opacity(0.68) : palette.inkMuted.opacity(0.32))
                                            )
                                            .frame(width: isSelected ? 14 : 10, height: max(18, CGFloat(pt.heatScore) * 96))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 4)
                                                    .strokeBorder(palette.inkPrimary, lineWidth: isSelected ? 1.2 : 0)
                                            )
                                    }
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        selectedPoint = pt
                                    }
                                }
                            }
                            .padding(.vertical, 8)
                            .padding(.horizontal, 4)
                        }

                        if let pt = selectedPoint {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(pt.title)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(palette.inkPrimary)
                                        .lineLimit(1)
                                    Text("第 \(pt.chapterIndex + 1) 章 · 燃点指数 \(Int(pt.heatScore * 100))\(pt.bookmarkCount > 0 ? " · \(pt.bookmarkCount) 书签" : "")")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(palette.inkMuted)
                                }
                                Spacer()
                                Button("直达此章") {
                                    dismiss()
                                    onJumpToChapter(pt.chapterIndex)
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.primaryButtonFg)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 44)
                                .background(palette.accent, in: Capsule())
                                .buttonStyle(.plain)
                            }
                            .padding(10)
                            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                    .padding(14)
                    .studyCard(palette, cornerRadius: 18)

                    // Story timeline milestones
                    HStack {
                        Label("剧情时间轴节点（\(bookMilestones.count)）", systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                        Spacer()
                        Button {
                            milestoneTitle = ""
                            milestoneNote = ""
                            showAddMilestone = true
                        } label: {
                            Label("记录当前章节点", systemImage: "plus")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.accent)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(palette.accent.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    if bookMilestones.isEmpty {
                        Text("读到关键转折、大战或伏笔回收时，点击「记录当前章节点」即可串成整本书的剧情时间线。")
                            .font(.caption)
                            .foregroundStyle(palette.inkMuted)
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .studyCard(palette, cornerRadius: 14)
                    } else {
                        VStack(spacing: 10) {
                            ForEach(bookMilestones) { item in
                                HStack(alignment: .top, spacing: 10) {
                                    VStack(spacing: 2) {
                                        Circle()
                                            .fill(palette.accent)
                                            .frame(width: 9, height: 9)
                                        Rectangle()
                                            .fill(palette.accent.opacity(0.25))
                                            .frame(width: 2, height: 32)
                                    }
                                    .padding(.top, 4)

                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.title)
                                            .font(.bookSerif(size: 15, weight: .semibold))
                                            .foregroundStyle(palette.inkPrimary)
                                        Text("第 \(item.chapterIndex + 1) 章 · \(item.chapterTitle)")
                                            .font(.caption2)
                                            .foregroundStyle(palette.accent)
                                        if !item.note.isEmpty {
                                            Text(item.note)
                                                .font(.caption)
                                                .foregroundStyle(palette.inkSecondary)
                                        }
                                    }
                                    Spacer()
                                    Button("跳转") {
                                        dismiss()
                                        onJumpToChapter(item.chapterIndex)
                                    }
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                                    .buttonStyle(.plain)
                                }
                                .padding(12)
                                .studyCard(palette, cornerRadius: 14)
                            }
                        }
                    }
                    dwellHeatCard
                }
                .padding(16)
            }
            .studyCanvas(palette)
            .navigationTitle("剧情燃点与时间轴")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(palette.accent)
                }
            }
            .onAppear {
                let realHeat = dwellHeatStore.normalizedHeatMap(for: bookID)
                points = StoryPacingAnalyzer.analyze(
                    chapters: chapters,
                    bookmarks: bookmarks,
                    currentChapterIndex: currentChapterIndex,
                    dwellHeatMap: realHeat
                )
                selectedPoint = points.first(where: { $0.chapterIndex == currentChapterIndex }) ?? points.first
            }
            .sheet(isPresented: $showAddMilestone) {
                NavigationStack {
                    Form {
                        Section {
                            Text("关联章节：第 \(currentChapterIndex + 1) 章 · \(currentChapterTitle)")
                                .font(.caption)
                                .foregroundStyle(palette.inkSecondary)
                            TextField("事件标题（如：主角突破金丹 / 真相揭晓）", text: $milestoneTitle)
                            TextField("补充备注（可选）", text: $milestoneNote, axis: .vertical)
                                .lineLimit(2...5)
                        }
                        .listRowBackground(palette.cardSurface)
                    }
                    .scrollContentBackground(.hidden)
                    .groupedStudyCanvas(palette)
                    .foregroundStyle(palette.inkPrimary)
                    .tint(palette.accent)
                    .navigationTitle("新增时间轴节点")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("取消") { showAddMilestone = false }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("保存") {
                                timelineStore.add(
                                    StoryTimelineMilestone(
                                        bookID: bookID,
                                        chapterIndex: currentChapterIndex,
                                        chapterTitle: currentChapterTitle,
                                        title: milestoneTitle.trimmingCharacters(in: .whitespacesAndNewlines),
                                        note: milestoneNote.trimmingCharacters(in: .whitespacesAndNewlines)
                                    )
                                )
                                showAddMilestone = false
                            }
                            .disabled(milestoneTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
                .presentationDetents([.medium])
            }
        }
    }

    @ViewBuilder
    private var dwellHeatCard: some View {
        let hotChapters = dwellHeatStore.topHotChapters(for: bookID, limit: 5)
        if !hotChapters.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Label("沉浸停留热力榜（真实读时 TOP \(hotChapters.count)）", systemImage: "flame.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)

                ForEach(hotChapters, id: \.chapterIndex) { rec in
                    dwellHeatRow(rec)
                }
            }
            .padding(14)
            .studyCard(palette, cornerRadius: 18)
        }
    }

    private func dwellHeatRow(_ rec: (chapterIndex: Int, heat: Double, seconds: Double)) -> some View {
        let title = chapters.indices.contains(rec.chapterIndex)
            ? chapters[rec.chapterIndex].title
            : "第 \(rec.chapterIndex + 1) 章"
        let minutes = max(1, Int((rec.seconds / 60.0).rounded()))
        let heatPercent = Int((min(max(rec.heat, 0), 1) * 100).rounded())
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(1)
                Text("停留约 \(minutes) 分钟 · 沉浸热度 \(heatPercent)%")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(palette.inkMuted)
            }
            Spacer()
            Button("跳转") {
                dismiss()
                onJumpToChapter(rec.chapterIndex)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(palette.accent)
            .frame(minWidth: 44, minHeight: 44)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .studyCard(palette, cornerRadius: 12)
    }
}
