import SwiftData
import SwiftUI

/// Spoiler-safe interactive Character Relation Graph & floating character card ("人物关系图谱 & 人物浮卡").
/// Strictly bounded to `currentChapterIndex` via `BookCharacterStore.entries(...)`.
struct CharacterRelationGraphSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext
    @Environment(ThemeManager.self) private var themeManager

    let book: Book
    let currentChapterIndex: Int
    var onJumpToChapter: ((Int, Int) -> Void)? = nil

    @State private var entries: [BookCharacterEntry] = []
    @State private var arcTimelineTarget: BookCharacterEntry? = nil
    @State private var selectedID: UUID? = nil
    @State private var searchText: String = ""
    @State private var zoomScale: CGFloat = 1.0
    @State private var lastZoomScale: CGFloat = 1.0
    @State private var panOffset: CGSize = .zero
    @State private var lastPanOffset: CGSize = .zero
    @State private var toastMessage: String? = nil

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private struct RelationEdge: Identifiable {
        let id: String
        let fromID: UUID
        let toID: UUID
        let label: String
    }

    private var filteredEntries: [BookCharacterEntry] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return entries }
        return entries.filter { entry in
            entry.name.localizedCaseInsensitiveContains(q) ||
            entry.aliases.localizedCaseInsensitiveContains(q) ||
            entry.summary.localizedCaseInsensitiveContains(q)
        }
    }

    private var displayedNodes: [BookCharacterEntry] {
        Array(filteredEntries.prefix(24))
    }

    private var edges: [RelationEdge] {
        let nodes = displayedNodes
        var result: [RelationEdge] = []
        var seen = Set<String>()

        for i in 0..<nodes.count {
            let a = nodes[i]
            let aKeywords = ([a.name] + a.aliasList).filter { $0.count >= 2 }
            for j in (i + 1)..<nodes.count {
                let b = nodes[j]
                let bKeywords = ([b.name] + b.aliasList).filter { $0.count >= 2 }
                let aMentionsB = bKeywords.contains { a.summary.contains($0) }
                let bMentionsA = aKeywords.contains { b.summary.contains($0) }
                let sameChapter = (a.firstSeenChapterIndex == b.firstSeenChapterIndex) ||
                    (a.lastSeenChapterIndex == b.lastSeenChapterIndex)

                if aMentionsB || bMentionsA || (nodes.count <= 10 && sameChapter) {
                    let key = "\(a.id.uuidString)-\(b.id.uuidString)"
                    if seen.insert(key).inserted {
                        let label = Self.inferRelationLabel(
                            summaryA: a.summary,
                            summaryB: b.summary,
                            aMentionsB: aMentionsB,
                            bMentionsA: bMentionsA
                        )
                        result.append(RelationEdge(id: key, fromID: a.id, toID: b.id, label: label))
                    }
                }
            }
        }
        return result
    }

    private var selectedEntry: BookCharacterEntry? {
        if let selectedID, let hit = displayedNodes.first(where: { $0.id == selectedID }) {
            return hit
        }
        return displayedNodes.first
    }

    private func relatedEntries(for target: BookCharacterEntry) -> [BookCharacterEntry] {
        let relatedIDs = Set(edges.compactMap { edge -> UUID? in
            if edge.fromID == target.id { return edge.toID }
            if edge.toID == target.id { return edge.fromID }
            return nil
        })
        return displayedNodes.filter { relatedIDs.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(palette.inkMuted)
                    TextField("搜索已出场人物、别名或势力…", text: $searchText)
                        .font(.subheadline)
                        .foregroundStyle(palette.inkPrimary)
                    if !searchText.isEmpty {
                        Button { searchText = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(palette.inkMuted)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .studyCard(palette, cornerRadius: 12)
                .padding(.horizontal, 16)

                if displayedNodes.isEmpty {
                    emptyGraphState
                } else {
                    graphCanvas
                        .padding(.horizontal, 16)

                    if let current = selectedEntry {
                        characterFloatingCard(for: current)
                            .padding(.horizontal, 16)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
            }
            .padding(.vertical, 10)
            .studyCanvas(palette)
            .navigationTitle("人物关系图谱")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Text("防剧透 · 截至第 \(currentChapterIndex + 1) 章")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(palette.accent)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(palette.accent)
                }
            }
            .overlay(alignment: .top) {
                if let toastMessage {
                    Text(toastMessage)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .liquidGlassSurface(palette, in: Capsule())
                        .padding(.top, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .sheet(item: $arcTimelineTarget) { target in
                CharacterArcTimelineSheet(
                    book: book,
                    entityName: target.name,
                    aliases: target.aliasList,
                    currentChapterIndex: currentChapterIndex
                ) { chIdx, offset in
                    dismiss()
                    onJumpToChapter?(chIdx, offset)
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
            .onAppear {
                entries = BookCharacterStore.entries(
                    bookID: book.id,
                    throughChapterIndex: currentChapterIndex,
                    in: modelContext
                )
                selectedID = entries.first?.id
            }
        }
    }

    private var emptyGraphState: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.system(size: 38))
                .foregroundStyle(palette.inkMuted)
            Text("暂无已整理的人物节点")
                .font(.headline)
                .foregroundStyle(palette.inkPrimary)
            Text("在「AI 伴读助手」中点击整理人物志后，系统会按你的当前阅读进度自动生成防剧透人物关系图谱。")
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var graphCanvas: some View {
        GeometryReader { geo in
            let nodes = displayedNodes
            let center = CGPoint(x: geo.size.width * 0.5, y: geo.size.height * 0.5)
            let positions = nodePositions(nodes: nodes, center: center, size: geo.size)
            let activeID = selectedEntry?.id

            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(palette.cardSurface.opacity(colorScheme == .dark ? 0.65 : 0.82))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(palette.cardBorder, lineWidth: 0.9)
                    )

                Canvas { context, _ in
                    for edge in edges {
                        guard let p1 = positions[edge.fromID], let p2 = positions[edge.toID] else { continue }
                        let isHighlighted = (edge.fromID == activeID || edge.toID == activeID)
                        var path = Path()
                        path.move(to: p1)
                        let mid = CGPoint(x: (p1.x + p2.x) * 0.5, y: (p1.y + p2.y) * 0.5 - 12)
                        path.addQuadCurve(to: p2, control: mid)
                        context.stroke(
                            path,
                            with: .color(isHighlighted ? palette.accent.opacity(0.75) : palette.inkMuted.opacity(0.26)),
                            style: StrokeStyle(lineWidth: isHighlighted ? 2.0 : 1.0, dash: edge.label == "同章出场" ? [4, 4] : [])
                        )
                    }
                }
                .scaleEffect(zoomScale)
                .offset(panOffset)

                ForEach(nodes) { entry in
                    if let pos = positions[entry.id] {
                        let isSelected = (entry.id == activeID)
                        let isNeighbor = edges.contains {
                            ($0.fromID == activeID && $0.toID == entry.id) ||
                            ($0.toID == activeID && $0.fromID == entry.id)
                        }
                        let dimmed = activeID != nil && !isSelected && !isNeighbor

                        Button {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.84)) {
                                selectedID = entry.id
                            }
                            UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.5)
                        } label: {
                            VStack(spacing: 4) {
                                ZStack {
                                    Circle()
                                        .fill(isSelected ? palette.accent : palette.cardElevated)
                                        .frame(width: isSelected ? 46 : 36, height: isSelected ? 46 : 36)
                                        .overlay(
                                            Circle().strokeBorder(
                                                isSelected ? palette.primaryButtonFg.opacity(0.6) : (isNeighbor ? palette.accent : palette.cardBorder),
                                                lineWidth: isSelected ? 2 : 1.1
                                            )
                                        )
                                        .shadow(color: isSelected ? palette.accent.opacity(0.35) : .clear, radius: 8, y: 3)

                                    Text(String(entry.name.prefix(1)))
                                        .font(.bookSerif(size: isSelected ? 17 : 14, weight: .bold))
                                        .foregroundStyle(isSelected ? palette.primaryButtonFg : palette.inkPrimary)
                                }

                                Text(entry.name)
                                    .font(.system(size: isSelected ? 11 : 10, weight: isSelected ? .bold : .medium))
                                    .foregroundStyle(isSelected ? palette.accent : palette.inkPrimary)
                                    .lineLimit(1)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(palette.cardSurface.opacity(0.9), in: Capsule())
                            }
                        }
                        .buttonStyle(.plain)
                        .opacity(dimmed ? 0.45 : 1.0)
                        .position(
                            x: center.x + (pos.x - center.x) * zoomScale + panOffset.width,
                            y: center.y + (pos.y - center.y) * zoomScale + panOffset.height
                        )
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .gesture(
                DragGesture()
                    .onChanged { value in
                        panOffset = CGSize(
                            width: lastPanOffset.width + value.translation.width,
                            height: lastPanOffset.height + value.translation.height
                        )
                    }
                    .onEnded { _ in
                        lastPanOffset = panOffset
                    }
            )
            .simultaneousGesture(
                MagnificationGesture()
                    .onChanged { value in
                        zoomScale = min(max(0.65, lastZoomScale * value), 2.2)
                    }
                    .onEnded { _ in
                        lastZoomScale = zoomScale
                    }
            )
            .overlay(alignment: .topTrailing) {
                if zoomScale != 1.0 || panOffset != .zero {
                    Button {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                            zoomScale = 1.0
                            lastZoomScale = 1.0
                            panOffset = .zero
                            lastPanOffset = .zero
                        }
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                            .frame(width: 34, height: 34)
                            .liquidGlassSurface(palette, in: Circle(), interactive: true)
                    }
                    .buttonStyle(.plain)
                    .padding(10)
                    .accessibilityLabel("重置视图缩放")
                }
            }
        }
        .frame(minHeight: 280, maxHeight: .infinity)
    }

    private func nodePositions(nodes: [BookCharacterEntry], center: CGPoint, size: CGSize) -> [UUID: CGPoint] {
        var map: [UUID: CGPoint] = [:]
        guard !nodes.isEmpty else { return map }
        if nodes.count == 1 {
            map[nodes[0].id] = center
            return map
        }
        map[nodes[0].id] = center
        let rest = Array(nodes.dropFirst())
        let innerCount = min(7, rest.count)
        let innerR = min(size.width, size.height) * 0.28
        let outerR = min(size.width, size.height) * 0.42

        for (i, node) in rest.enumerated() {
            if i < innerCount {
                let angle = (Double(i) / Double(max(1, innerCount))) * 2 * .pi - .pi / 2
                map[node.id] = CGPoint(
                    x: center.x + CGFloat(cos(angle)) * innerR,
                    y: center.y + CGFloat(sin(angle)) * innerR
                )
            } else {
                let outerIdx = i - innerCount
                let outerTotal = max(1, rest.count - innerCount)
                let angle = (Double(outerIdx) / Double(outerTotal)) * 2 * .pi - .pi / 4
                map[node.id] = CGPoint(
                    x: center.x + CGFloat(cos(angle)) * outerR,
                    y: center.y + CGFloat(sin(angle)) * outerR
                )
            }
        }
        return map
    }

    private func characterFloatingCard(for entry: BookCharacterEntry) -> some View {
        let neighbors = relatedEntries(for: entry)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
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

                Text("第 \(entry.firstSeenChapterIndex + 1) → \(entry.lastSeenChapterIndex + 1) 章")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(palette.accent)
            }

            if !entry.summary.isEmpty {
                Text(entry.summary)
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .lineSpacing(3)
                    .lineLimit(4)
            }

            if !neighbors.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Text("关联人物")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.inkMuted)
                        ForEach(neighbors) { peer in
                            Button {
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                                    selectedID = peer.id
                                }
                            } label: {
                                Text(peer.name)
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(palette.accent)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(palette.accent.opacity(0.12), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            HStack(spacing: 10) {
                Button {
                    arcTimelineTarget = entry
                } label: {
                    Label("只看此人脉络", systemImage: "timeline.selection")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(palette.accent, in: Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    TTSMultiCharacterCastStore.shared.isEnabled = true
                    let current = TTSMultiCharacterCastStore.shared.castEntries(for: book.id)
                    if !current.contains(where: { $0.character == entry.name }) {
                        TTSMultiCharacterCastStore.shared.setVoice("zh-CN-YunxiNeural", forCharacter: entry.name, bookID: book.id)
                    }
                    showToast("已将「\(entry.name)」加入本书多角色配音表")
                } label: {
                    Label("加入多角色配音", systemImage: "waveform.badge.plus")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(palette.accent.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    UIPasteboard.general.string = "\(entry.name)：\(entry.summary)"
                    showToast("已复制人物档案")
                } label: {
                    Label("复制档案", systemImage: "doc.on.doc")
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func showToast(_ text: String) {
        withAnimation(.easeInOut(duration: 0.2)) { toastMessage = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            withAnimation(.easeInOut(duration: 0.2)) {
                if toastMessage == text { toastMessage = nil }
            }
        }
    }

    /// Infers a concise Chinese semantic relation tag from spoiler-bounded character summaries.
    nonisolated static func inferRelationLabel(
        summaryA: String,
        summaryB: String,
        aMentionsB: Bool,
        bMentionsA: Bool
    ) -> String {
        let combined = summaryA + " " + summaryB
        let rules: [(keywords: [String], label: String)] = [
            (["师父", "师尊", "弟子", "徒弟", "师徒", "授业"], "师徒"),
            (["道侣", "夫妻", "未婚妻", "未婚夫", "妻子", "丈夫", "爱人", "心上人"], "伴侣"),
            (["父子", "母子", "兄妹", "姐弟", "兄弟", "姐妹", "父亲", "母亲", "亲兄", "亲妹", "祖父", "世子"], "亲属"),
            (["仇敌", "死敌", "宿敌", "杀父", "追杀", "仇人", "敌对", "反目"], "敌对"),
            (["君臣", "陛下", "皇上", "臣子", "主公", "效忠", "辅佐", "宰相", "将军"], "君臣"),
            (["师兄", "师姐", "师弟", "师妹", "同门", "宗门"], "同门"),
            (["挚友", "好友", "盟友", "结拜", "义兄", "知己", "并肩"], "盟友"),
            (["下属", "部下", "护卫", "侍女", "统领", "上司"], "上下级")
        ]
        if aMentionsB || bMentionsA {
            for rule in rules where rule.keywords.contains(where: { combined.contains($0) }) {
                return rule.label
            }
            return (aMentionsB && bMentionsA) ? "双向关联" : "提及关联"
        }
        return "同章出场"
    }
}
