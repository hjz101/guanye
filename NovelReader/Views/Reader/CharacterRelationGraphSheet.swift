import SwiftData
import SwiftUI

/// Spoiler-safe interactive Character Relation Graph & complete character roster ("人物关系图谱 & 人物浮卡").
/// Precomputes graph edges, adjacency lookup, and multi-ring coordinates off the gesture hot path so
/// pan/zoom stays smooth and ALL characters up to `currentChapterIndex` remain accessible.
struct CharacterRelationGraphSheet: View {
    enum DisplayMode: String, CaseIterable, Identifiable {
        case graph = "关系图谱"
        case list = "全部人物"
        var id: String { rawValue }
    }

    enum ScopeFilter: String, CaseIterable, Identifiable {
        case coreTop20 = "核心 20"
        case recent20 = "近 20 章"
        case all = "全部"
        var id: String { rawValue }
    }

    struct RelationEdge: Identifiable, Sendable {
        let id: String
        let fromID: UUID
        let toID: UUID
        let label: String
    }

    struct GraphCache {
        var nodes: [BookCharacterEntry] = []
        var edges: [RelationEdge] = []
        var neighborIDs: [UUID: Set<UUID>] = [:]
        var nodeByID: [UUID: BookCharacterEntry] = [:]
        /// Normalized offsets from canvas center in points (computed once per node set, never during pan/zoom).
        var relativePositions: [UUID: CGPoint] = [:]
        var graphDiameter: CGFloat = 320
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext
    @Environment(ThemeManager.self) private var themeManager

    let book: Book
    let currentChapterIndex: Int
    var currentChapterVisibleText: String? = nil
    var onJumpToChapter: ((Int, Int) -> Void)? = nil

    @State private var entries: [BookCharacterEntry] = []
    @State private var cache = GraphCache()
    @State private var displayMode: DisplayMode = .graph
    @State private var scopeFilter: ScopeFilter = .all
    @State private var arcTimelineTarget: BookCharacterEntry? = nil
    @State private var avatarStudioTarget: BookCharacterEntry? = nil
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

    private var selectedEntry: BookCharacterEntry? {
        if let selectedID, let hit = cache.nodeByID[selectedID] {
            return hit
        }
        return cache.nodes.first
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                headerControls

                if cache.nodes.isEmpty {
                    emptyGraphState
                } else if displayMode == .list {
                    CharacterRosterListView(
                        nodes: cache.nodes,
                        neighborIDs: cache.neighborIDs,
                        selectedID: selectedEntry?.id,
                        palette: palette,
                        onSelect: { entry in
                            selectedID = entry.id
                            displayMode = .graph
                            centerOnNode(entry.id)
                        }
                    )
                } else {
                    CharacterGraphCanvasView(
                        cache: cache,
                        activeID: selectedEntry?.id,
                        palette: palette,
                        isDark: colorScheme == .dark,
                        zoomScale: $zoomScale,
                        lastZoomScale: $lastZoomScale,
                        panOffset: $panOffset,
                        lastPanOffset: $lastPanOffset,
                        onSelectNode: { id in
                            selectedID = id
                            UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.45)
                        }
                    )
                    .padding(.horizontal, 16)

                    if let current = selectedEntry {
                        CharacterRelationFloatingCard(
                            entry: current,
                            neighbors: relatedEntries(for: current),
                            bookID: book.id,
                            palette: palette,
                            onSelectNeighbor: { peer in
                                selectedID = peer.id
                                centerOnNode(peer.id)
                            },
                            onOpenArcTimeline: {
                                arcTimelineTarget = current
                            },
                            onEditAvatar: {
                                avatarStudioTarget = current
                            },
                            onShowToast: { msg in
                                showToast(msg)
                            }
                        )
                        .padding(.horizontal, 16)
                    }
                }
            }
            .padding(.vertical, 10)
            .studyCanvas(palette)
            .navigationTitle("人物关系图谱")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Text("防剧透 · \(entries.count)人 · 第\(currentChapterIndex + 1)章")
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
                    currentChapterIndex: currentChapterIndex,
                    currentChapterVisibleText: currentChapterVisibleText
                ) { chIdx, offset in
                    dismiss()
                    onJumpToChapter?(chIdx, offset)
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
            .sheet(item: $avatarStudioTarget) { target in
                CharacterAvatarStudioSheet(
                    entry: target,
                    bookTitle: book.title,
                    bookIntro: book.intro,
                    palette: palette
                )
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
            .onAppear {
                entries = BookCharacterStore.entries(
                    bookID: book.id,
                    throughChapterIndex: currentChapterIndex,
                    in: modelContext
                )
                scopeFilter = entries.count > 25 ? .coreTop20 : .all
                rebuildCache()
                if selectedID == nil {
                    selectedID = cache.nodes.first?.id
                }
            }
            .onChange(of: searchText) { _, _ in
                rebuildCache()
                if let sid = selectedID, cache.nodeByID[sid] == nil {
                    selectedID = cache.nodes.first?.id
                }
            }
            .onChange(of: scopeFilter) { _, _ in
                rebuildCache()
                if let sid = selectedID, cache.nodeByID[sid] == nil {
                    selectedID = cache.nodes.first?.id
                }
            }
        }
    }

    private var headerControls: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(palette.inkMuted)
                TextField("搜索全部 \(entries.count) 位已出场人物、别名或势力…", text: $searchText)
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

            if !entries.isEmpty {
                Picker("视图模式", selection: $displayMode) {
                    Text("关系图谱（\(cache.nodes.count)）").tag(DisplayMode.graph)
                    Text("全部名单（\(cache.nodes.count)）").tag(DisplayMode.list)
                }
                .pickerStyle(.segmented)

                if entries.count > 12 {
                    HStack(spacing: 6) {
                        ForEach(ScopeFilter.allCases) { scope in
                            let active = scopeFilter == scope
                            let label: String = {
                                switch scope {
                                case .coreTop20: return "核心 Top 20"
                                case .recent20: return "近 20 章活跃"
                                case .all: return "全部 \(entries.count) 人"
                                }
                            }()
                            Button {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    scopeFilter = scope
                                }
                            } label: {
                                Text(label)
                                    .font(.caption2.weight(active ? .semibold : .medium))
                                    .foregroundStyle(active ? palette.primaryButtonFg : palette.inkSecondary)
                                    .padding(.horizontal, 10)
                                    .frame(minHeight: 28)
                                    .background(active ? palette.accent : palette.cardSurface.opacity(0.85), in: Capsule())
                                    .overlay(Capsule().stroke(active ? Color.clear : palette.cardBorder, lineWidth: 0.6))
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer()
                    }
                }
            }
        }
        .padding(.horizontal, 16)
    }

    private var emptyGraphState: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.system(size: 38))
                .foregroundStyle(palette.inkMuted)
            Text(entries.isEmpty ? "暂无已整理的人物节点" : "没有匹配「\(searchText)」的人物")
                .font(.headline)
                .foregroundStyle(palette.inkPrimary)
            Text(entries.isEmpty
                 ? "在「AI 伴读助手」中点击整理人物志后，系统会按你的当前阅读进度自动生成防剧透人物关系图谱。"
                 : "可清空搜索关键词查看全部 \(entries.count) 位已出场人物。")
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func relatedEntries(for target: BookCharacterEntry) -> [BookCharacterEntry] {
        guard let ids = cache.neighborIDs[target.id], !ids.isEmpty else { return [] }
        return cache.nodes.filter { ids.contains($0.id) }
    }

    private func centerOnNode(_ id: UUID) {
        guard let rel = cache.relativePositions[id] else { return }
        let targetScale = max(zoomScale, 0.92)
        let targetOffset = CGSize(width: -rel.x * targetScale, height: -rel.y * targetScale)
        withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
            zoomScale = targetScale
            lastZoomScale = targetScale
            panOffset = targetOffset
            lastPanOffset = targetOffset
        }
    }

    private func rebuildCache() {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        var filtered: [BookCharacterEntry]
        if q.isEmpty {
            filtered = entries
        } else {
            filtered = entries.filter { entry in
                entry.name.localizedCaseInsensitiveContains(q) ||
                entry.aliases.localizedCaseInsensitiveContains(q) ||
                entry.summary.localizedCaseInsensitiveContains(q)
            }
        }
        // Apply scope filter when not explicitly searching by keyword
        if q.isEmpty {
            switch scopeFilter {
            case .all:
                break
            case .recent20:
                let floorChapter = max(0, currentChapterIndex - 19)
                let recent = filtered.filter { $0.lastSeenChapterIndex >= floorChapter }
                if !recent.isEmpty { filtered = recent }
            case .coreTop20:
                if filtered.count > 20 {
                    // Rank by mention connectivity + summary richness + recency so protagonists & core cast stay on top
                    let names = filtered.map(\.name)
                    let scored = filtered.map { entry -> (BookCharacterEntry, Int) in
                        let mentions = names.reduce(0) { acc, other in
                            acc + (other != entry.name && other.count >= 2 && entry.summary.contains(other) ? 3 : 0)
                        }
                        let spanScore = min(10, max(0, entry.lastSeenChapterIndex - entry.firstSeenChapterIndex) / 10)
                        let summaryScore = min(5, entry.summary.count / 25)
                        return (entry, mentions + spanScore + summaryScore)
                    }
                    filtered = scored
                        .sorted { lhs, rhs in
                            if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
                            return lhs.0.lastSeenChapterIndex > rhs.0.lastSeenChapterIndex
                        }
                        .prefix(20)
                        .map(\.0)
                }
            }
        }

        // Compute edges ONCE (no O(N^2) work in SwiftUI body or gestures).
        var edges: [RelationEdge] = []
        var neighbors: [UUID: Set<UUID>] = [:]
        var nodeByID: [UUID: BookCharacterEntry] = [:]
        nodeByID.reserveCapacity(filtered.count)
        for node in filtered { nodeByID[node.id] = node }

        let keywordTable: [[String]] = filtered.map { node in
            ([node.name] + node.aliasList).filter { $0.count >= 2 }
        }
        let maxEdges = 180
        outer: for i in 0..<filtered.count {
            let a = filtered[i]
            let aKeywords = keywordTable[i]
            for j in (i + 1)..<filtered.count {
                let b = filtered[j]
                let bKeywords = keywordTable[j]
                let aMentionsB = bKeywords.contains { a.summary.contains($0) }
                let bMentionsA = aKeywords.contains { b.summary.contains($0) }
                let sameChapter = filtered.count <= 14 && (
                    a.firstSeenChapterIndex == b.firstSeenChapterIndex ||
                    a.lastSeenChapterIndex == b.lastSeenChapterIndex
                )

                if aMentionsB || bMentionsA || sameChapter {
                    let key = "\(a.id.uuidString)-\(b.id.uuidString)"
                    let label = Self.inferRelationLabel(
                        summaryA: a.summary,
                        summaryB: b.summary,
                        aMentionsB: aMentionsB,
                        bMentionsA: bMentionsA
                    )
                    edges.append(RelationEdge(id: key, fromID: a.id, toID: b.id, label: label))
                    neighbors[a.id, default: []].insert(b.id)
                    neighbors[b.id, default: []].insert(a.id)
                    if edges.count >= maxEdges { break outer }
                }
            }
        }

        // Order nodes so the most-connected character sits at the center and all nodes fit cleanly on dynamic rings.
        let ordered = filtered.sorted { lhs, rhs in
            let lc = neighbors[lhs.id]?.count ?? 0
            let rc = neighbors[rhs.id]?.count ?? 0
            if lc != rc { return lc > rc }
            if lhs.lastSeenChapterIndex != rhs.lastSeenChapterIndex {
                return lhs.lastSeenChapterIndex > rhs.lastSeenChapterIndex
            }
            return lhs.name < rhs.name
        }

        let (positions, maxRadius) = Self.computeMultiRingPositions(nodes: ordered)
        cache = GraphCache(
            nodes: ordered,
            edges: edges,
            neighborIDs: neighbors,
            nodeByID: nodeByID,
            relativePositions: positions,
            graphDiameter: max(300, maxRadius * 2 + 120)
        )

        // Auto-fit initial zoom so all rings remain legible on launch without clipping edges.
        let initialFit: CGFloat = ordered.count > 22 ? 0.62 : (ordered.count > 12 ? 0.78 : 1.0)
        zoomScale = initialFit
        lastZoomScale = initialFit
        panOffset = .zero
        lastPanOffset = .zero
    }

    /// Distributes an unbounded number of nodes across concentric rings with >= 68pt arc spacing per node.
    nonisolated static func computeMultiRingPositions(nodes: [BookCharacterEntry]) -> ([UUID: CGPoint], CGFloat) {
        var map: [UUID: CGPoint] = [:]
        guard !nodes.isEmpty else { return (map, 0) }
        map[nodes[0].id] = .zero
        guard nodes.count > 1 else { return (map, 0) }

        let remaining = Array(nodes.dropFirst())
        var cursor = 0
        var ringIndex = 1
        var maxRadius: CGFloat = 0

        while cursor < remaining.count {
            let radius = CGFloat(ringIndex) * 96.0
            let circumference = 2.0 * CGFloat.pi * radius
            let capacity = max(6, Int(circumference / 78.0))
            let sliceEnd = min(remaining.count, cursor + capacity)
            let countInRing = sliceEnd - cursor
            let angleOffset = (ringIndex % 2 == 0) ? (.pi / Double(max(1, countInRing))) : 0

            for idx in 0..<countInRing {
                let angle = (Double(idx) / Double(countInRing)) * 2.0 * .pi - .pi / 2.0 + angleOffset
                let node = remaining[cursor + idx]
                map[node.id] = CGPoint(
                    x: CGFloat(cos(angle)) * radius,
                    y: CGFloat(sin(angle)) * radius
                )
            }
            maxRadius = radius
            cursor = sliceEnd
            ringIndex += 1
        }
        return (map, maxRadius)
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

/// GPU-transformed graph canvas: edges are drawn in a single `Canvas` pass and nodes share one
/// `.scaleEffect` + `.offset` transform so dragging & pinching stays locked at 60/120fps.
private struct CharacterGraphCanvasView: View {
    let cache: CharacterRelationGraphSheet.GraphCache
    let activeID: UUID?
    let palette: AppSkinPalette
    let isDark: Bool
    @Binding var zoomScale: CGFloat
    @Binding var lastZoomScale: CGFloat
    @Binding var panOffset: CGSize
    @Binding var lastPanOffset: CGSize
    let onSelectNode: (UUID) -> Void

    var body: some View {
        let activeNeighbors = activeID.flatMap { cache.neighborIDs[$0] } ?? []

        GeometryReader { geo in
            let center = CGPoint(x: geo.size.width * 0.5, y: geo.size.height * 0.5)

            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(palette.cardSurface.opacity(isDark ? 0.65 : 0.82))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(palette.cardBorder, lineWidth: 0.9)
                    )

                // Single transform layer for BOTH edges and nodes — zero per-frame layout invalidation!
                ZStack {
                    Canvas { context, _ in
                        for edge in cache.edges {
                            guard let r1 = cache.relativePositions[edge.fromID],
                                  let r2 = cache.relativePositions[edge.toID] else { continue }
                            let p1 = CGPoint(x: center.x + r1.x, y: center.y + r1.y)
                            let p2 = CGPoint(x: center.x + r2.x, y: center.y + r2.y)
                            let isHighlighted = (edge.fromID == activeID || edge.toID == activeID)
                            var path = Path()
                            path.move(to: p1)
                            let mid = CGPoint(x: (p1.x + p2.x) * 0.5, y: (p1.y + p2.y) * 0.5 - 10)
                            path.addQuadCurve(to: p2, control: mid)
                            context.stroke(
                                path,
                                with: .color(isHighlighted ? palette.accent.opacity(0.78) : palette.inkMuted.opacity(0.24)),
                                style: StrokeStyle(lineWidth: isHighlighted ? 2.0 : 1.0, dash: edge.label == "同章出场" ? [4, 4] : [])
                            )
                        }
                    }
                    .allowsHitTesting(false)

                    ForEach(cache.nodes) { entry in
                        if let rel = cache.relativePositions[entry.id] {
                            let isSelected = (entry.id == activeID)
                            let isNeighbor = activeNeighbors.contains(entry.id)
                            let dimmed = activeID != nil && !isSelected && !isNeighbor

                            Button {
                                onSelectNode(entry.id)
                            } label: {
                                VStack(spacing: 3) {
                                    CharacterAvatarView(
                                        characterID: entry.id,
                                        name: entry.name,
                                        size: isSelected ? 46 : 36,
                                        palette: palette,
                                        isHighlighted: isSelected || isNeighbor
                                    )

                                    Text(entry.name)
                                        .font(.system(size: isSelected ? 11 : 10, weight: isSelected ? .bold : .medium))
                                        .foregroundStyle(isSelected ? palette.accent : palette.inkPrimary)
                                        .lineLimit(1)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1.5)
                                        .background(palette.cardSurface.opacity(0.92), in: Capsule())
                                }
                            }
                            .buttonStyle(.plain)
                            .opacity(dimmed ? 0.45 : 1.0)
                            .position(x: center.x + rel.x, y: center.y + rel.y)
                        }
                    }
                }
                .scaleEffect(zoomScale)
                .offset(panOffset)
            }
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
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
                        zoomScale = min(max(0.35, lastZoomScale * value), 2.4)
                    }
                    .onEnded { _ in
                        lastZoomScale = zoomScale
                    }
            )
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 6) {
                    if zoomScale != 1.0 || panOffset != .zero {
                        Button {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                let fit: CGFloat = cache.nodes.count > 22 ? 0.62 : (cache.nodes.count > 12 ? 0.78 : 1.0)
                                zoomScale = fit
                                lastZoomScale = fit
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
                        .accessibilityLabel("重置视图缩放")
                    }
                }
                .padding(10)
            }
        }
        .frame(minHeight: 260, maxHeight: .infinity)
    }
}

private struct CharacterRosterListView: View {
    let nodes: [BookCharacterEntry]
    let neighborIDs: [UUID: Set<UUID>]
    let selectedID: UUID?
    let palette: AppSkinPalette
    let onSelect: (BookCharacterEntry) -> Void

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 9) {
                ForEach(nodes) { entry in
                    let isSelected = (entry.id == selectedID)
                    let linkCount = neighborIDs[entry.id]?.count ?? 0
                    Button {
                        onSelect(entry)
                    } label: {
                        HStack(alignment: .top, spacing: 11) {
                            CharacterAvatarView(
                                characterID: entry.id,
                                name: entry.name,
                                size: 40,
                                palette: palette,
                                isHighlighted: isSelected
                            )
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(entry.name)
                                        .font(.bookSerif(size: 15, weight: .semibold))
                                        .foregroundStyle(palette.inkPrimary)
                                    if !entry.aliasList.isEmpty {
                                        Text(entry.aliasList.joined(separator: " · "))
                                            .font(.caption2)
                                            .foregroundStyle(palette.inkMuted)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Text("第\(entry.firstSeenChapterIndex + 1)→\(entry.lastSeenChapterIndex + 1)章")
                                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                                        .foregroundStyle(palette.accent)
                                }
                                if !entry.summary.isEmpty {
                                    Text(entry.summary)
                                        .font(.caption)
                                        .foregroundStyle(palette.inkSecondary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                }
                                if linkCount > 0 {
                                    Text("关联 \(linkCount) 位人物 · 点击在图谱居中")
                                        .font(.caption2)
                                        .foregroundStyle(palette.inkMuted)
                                }
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .studyCard(palette, cornerRadius: 14)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
    }
}

private struct CharacterRelationFloatingCard: View {
    let entry: BookCharacterEntry
    let neighbors: [BookCharacterEntry]
    let bookID: UUID
    let palette: AppSkinPalette
    let onSelectNeighbor: (BookCharacterEntry) -> Void
    let onOpenArcTimeline: () -> Void
    let onEditAvatar: () -> Void
    let onShowToast: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                Button(action: onEditAvatar) {
                    ZStack(alignment: .bottomTrailing) {
                        CharacterAvatarView(
                            characterID: entry.id,
                            name: entry.name,
                            size: 42,
                            palette: palette,
                            isHighlighted: true
                        )
                        Image(systemName: "sparkles")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(palette.primaryButtonFg)
                            .padding(3)
                            .background(palette.accent, in: Circle())
                            .offset(x: 2, y: 2)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("生成或更换\(entry.name)的头像")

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
                                onSelectNeighbor(peer)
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
                Button(action: onOpenArcTimeline) {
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
                    let current = TTSMultiCharacterCastStore.shared.castEntries(for: bookID)
                    if !current.contains(where: { $0.character == entry.name }) {
                        TTSMultiCharacterCastStore.shared.setVoice("zh-CN-YunxiNeural", forCharacter: entry.name, bookID: bookID)
                    }
                    onShowToast("已将「\(entry.name)」加入本书多角色配音表")
                } label: {
                    Label("多角色配音", systemImage: "waveform.badge.plus")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(palette.accent.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    UIPasteboard.general.string = "\(entry.name)：\(entry.summary)"
                    onShowToast("已复制人物档案")
                } label: {
                    Label("复制", systemImage: "doc.on.doc")
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}
