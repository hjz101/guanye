import SwiftUI

// MARK: - Pure Plot Mind Map Model & Builder

enum PlotMindMapBranchKind: String, CaseIterable, Identifiable, Sendable {
    case plotArcs = "主线脉络"
    case characters = "核心人物"
    case clues = "伏笔悬念"
    case worldbuilding = "世界观设定"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .plotArcs: return "point.topleft.down.curvedto.point.bottomright.up"
        case .characters: return "person.2.fill"
        case .clues: return "sparkle.magnifyingglass"
        case .worldbuilding: return "globe.asia.australia.fill"
        }
    }
}

struct PlotMindMapLeafNode: Identifiable, Sendable, Equatable {
    let id: String
    let title: String
    let subtitle: String
    let detail: String
    let chapterIndex: Int?
    let badge: String?
    let characterID: UUID?
}

struct PlotMindMapBranch: Identifiable, Sendable, Equatable {
    let kind: PlotMindMapBranchKind
    let nodes: [PlotMindMapLeafNode]

    var id: String { kind.rawValue }
}

struct PlotMindMapTree: Sendable, Equatable {
    let rootTitle: String
    let ceilingChapterIndex: Int
    let branches: [PlotMindMapBranch]

    var totalLeafCount: Int {
        branches.reduce(0) { $0 + $1.nodes.count }
    }
}

enum PlotMindMapBuilder {
    static func build(
        bookTitle: String,
        digests: [AICompanionPlotDigest],
        characters: [BookCharacterEntry],
        clues: [ForeshadowingClue],
        worldbuilding: [WorldbuildingEntry],
        ceilingChapterIndex: Int
    ) -> PlotMindMapTree {
        let safeCeiling = max(0, ceilingChapterIndex)

        let digestNodes: [PlotMindMapLeafNode] = digests
            .filter { $0.startChapterIndex <= safeCeiling }
            .sorted { $0.startChapterIndex < $1.startChapterIndex }
            .map { d in
                let spanCount = max(1, d.endChapterIndex - d.startChapterIndex + 1)
                return PlotMindMapLeafNode(
                    id: "digest-\(d.id.uuidString)",
                    title: d.rangeLabel,
                    subtitle: d.summary,
                    detail: "章节区间：\(d.rangeLabel)\n\n\(d.summary)",
                    chapterIndex: d.startChapterIndex,
                    badge: "共\(spanCount)章",
                    characterID: nil
                )
            }

        let characterNodes: [PlotMindMapLeafNode] = characters
            .filter { $0.firstSeenChapterIndex <= safeCeiling }
            .sorted { lhs, rhs in
                if lhs.lastSeenChapterIndex != rhs.lastSeenChapterIndex {
                    return lhs.lastSeenChapterIndex > rhs.lastSeenChapterIndex
                }
                return lhs.name < rhs.name
            }
            .prefix(12)
            .map { ch in
                let span = ch.firstSeenChapterIndex == ch.lastSeenChapterIndex
                    ? "第 \(ch.firstSeenChapterIndex + 1) 章"
                    : "第 \(ch.firstSeenChapterIndex + 1)–\(ch.lastSeenChapterIndex + 1) 章"
                let aliasLine = ch.aliasList.isEmpty ? "" : "别名：\(ch.aliasList.joined(separator: "、"))\n"
                return PlotMindMapLeafNode(
                    id: "char-\(ch.id.uuidString)",
                    title: ch.name,
                    subtitle: ch.summary.isEmpty ? span : ch.summary,
                    detail: "\(aliasLine)出场区间：\(span)\n\n\(ch.summary)",
                    chapterIndex: ch.firstSeenChapterIndex,
                    badge: "第\(ch.firstSeenChapterIndex + 1)章",
                    characterID: ch.id
                )
            }

        let clueNodes: [PlotMindMapLeafNode] = clues
            .filter { $0.chapterIndex <= safeCeiling }
            .sorted { lhs, rhs in
                if lhs.status != rhs.status { return lhs.status == .pending }
                return lhs.chapterIndex > rhs.chapterIndex
            }
            .prefix(10)
            .map { clue in
                PlotMindMapLeafNode(
                    id: "clue-\(clue.id.uuidString)",
                    title: clue.chapterTitle.isEmpty ? "第 \(clue.chapterIndex + 1) 章伏笔" : clue.chapterTitle,
                    subtitle: clue.note,
                    detail: clue.note + (clue.excerpt.isEmpty ? "" : "\n\n原文摘录：\n「\(clue.excerpt)」"),
                    chapterIndex: clue.chapterIndex,
                    badge: clue.status == .resolved ? "已回收" : "待解",
                    characterID: nil
                )
            }

        let loreNodes: [PlotMindMapLeafNode] = worldbuilding
            .filter { ($0.firstSeenChapterIndex ?? 0) <= safeCeiling }
            .prefix(12)
            .map { lore in
                PlotMindMapLeafNode(
                    id: "lore-\(lore.id.uuidString)",
                    title: lore.name,
                    subtitle: lore.summary,
                    detail: "分类：\(lore.category.displayName)\n\n\(lore.summary)",
                    chapterIndex: lore.firstSeenChapterIndex,
                    badge: lore.category.displayName,
                    characterID: nil
                )
            }

        let branches: [PlotMindMapBranch] = [
            PlotMindMapBranch(kind: .plotArcs, nodes: digestNodes),
            PlotMindMapBranch(kind: .characters, nodes: characterNodes),
            PlotMindMapBranch(kind: .clues, nodes: clueNodes),
            PlotMindMapBranch(kind: .worldbuilding, nodes: loreNodes)
        ]

        return PlotMindMapTree(
            rootTitle: bookTitle,
            ceilingChapterIndex: safeCeiling,
            branches: branches
        )
    }
}

// MARK: - Interactive Plot Mind Map View

struct BookPlotMindMapView: View {
    let tree: PlotMindMapTree
    let palette: AppSkinPalette
    let onJumpToChapter: ((Int) -> Void)?
    let onAskAI: (String) -> Void

    @State private var collapsedBranches: Set<PlotMindMapBranchKind> = []
    @State private var selectedNode: PlotMindMapLeafNode? = nil
    @State private var zoomScale: CGFloat = 1.0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerBar

            if tree.totalLeafCount == 0 {
                emptyStateCard
            } else {
                ScrollView([.horizontal, .vertical], showsIndicators: true) {
                    mindMapCanvas
                        .scaleEffect(zoomScale, anchor: .topLeading)
                        .padding(14)
                }
                .frame(minHeight: 340, maxHeight: 500)
                .background(palette.cardElevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(palette.cardBorder, lineWidth: 0.7)
                )

                if let selectedNode {
                    selectedNodeDetailCard(selectedNode)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .animation(AppMotion.snappy, value: selectedNode?.id)
        .animation(AppMotion.snappy, value: collapsedBranches)
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text("防剧透剧情脑图")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Text("截至第 \(tree.ceilingChapterIndex + 1) 章 · 共 \(tree.totalLeafCount) 个节点")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(palette.inkSecondary)
            }
            Spacer()

            HStack(spacing: 4) {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        zoomScale = max(0.75, zoomScale - 0.15)
                    }
                } label: {
                    Image(systemName: "minus.magnifyingglass")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.plain)

                Text("\(Int(round(zoomScale * 100)))%")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(palette.inkSecondary)
                    .frame(minWidth: 34)

                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        zoomScale = min(1.35, zoomScale + 0.15)
                    }
                } label: {
                    Image(systemName: "plus.magnifyingglass")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 4)
            .background(palette.cardElevated, in: Capsule())
        }
    }

    private var mindMapCanvas: some View {
        let activeBranches = tree.branches.filter { !$0.nodes.isEmpty }
        return HStack(alignment: .center, spacing: 26) {
            // Root Book Node
            VStack(alignment: .leading, spacing: 4) {
                Text("《\(tree.rootTitle)》")
                    .font(.bookSerif(size: 14, weight: .bold))
                    .foregroundStyle(palette.primaryButtonFg)
                    .lineLimit(2)
                Text("截至第 \(tree.ceilingChapterIndex + 1) 章")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(palette.primaryButtonFg.opacity(0.85))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(width: 144, alignment: .leading)
            .background(palette.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            // Branch & Leaf Tree
            VStack(alignment: .leading, spacing: 18) {
                ForEach(activeBranches) { branch in
                    let isCollapsed = collapsedBranches.contains(branch.kind)
                    HStack(alignment: .center, spacing: 18) {
                        Button {
                            if isCollapsed {
                                collapsedBranches.remove(branch.kind)
                            } else {
                                collapsedBranches.insert(branch.kind)
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: branch.kind.systemImage)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                                Text(branch.kind.rawValue)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(palette.inkPrimary)
                                Text("(\(branch.nodes.count))")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(palette.inkMuted)
                                Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(palette.inkMuted)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .frame(minWidth: 124, alignment: .leading)
                            .studyCard(palette, cornerRadius: 12)
                        }
                        .buttonStyle(.plain)

                        if !isCollapsed {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(branch.nodes) { node in
                                    let isSelected = selectedNode?.id == node.id
                                    Button {
                                        selectedNode = (isSelected ? nil : node)
                                    } label: {
                                        HStack(spacing: 8) {
                                            if let charID = node.characterID {
                                                CharacterAvatarView(
                                                    characterID: charID,
                                                    name: node.title,
                                                    size: 26,
                                                    palette: palette,
                                                    isHighlighted: isSelected
                                                )
                                            }
                                            VStack(alignment: .leading, spacing: 2) {
                                                HStack(spacing: 5) {
                                                    Text(node.title)
                                                        .font(.caption.weight(.semibold))
                                                        .foregroundStyle(palette.inkPrimary)
                                                        .lineLimit(1)
                                                    if let badge = node.badge {
                                                        Text(badge)
                                                            .font(.system(size: 9, weight: .semibold))
                                                            .foregroundStyle(palette.accent)
                                                            .padding(.horizontal, 5)
                                                            .padding(.vertical, 1.5)
                                                            .background(palette.accent.opacity(0.12), in: Capsule())
                                                    }
                                                }
                                                Text(node.subtitle)
                                                    .font(.caption2)
                                                    .foregroundStyle(palette.inkSecondary)
                                                    .lineLimit(1)
                                            }
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 8)
                                        .frame(width: 224, alignment: .leading)
                                        .background(
                                            isSelected ? palette.accent.opacity(0.14) : palette.cardSurface,
                                            in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                                .stroke(isSelected ? palette.accent : palette.cardBorder, lineWidth: isSelected ? 1.2 : 0.7)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
            }
        }
        .background {
            // Subtle horizontal guide lines connecting root -> branches -> leaves
            Canvas { ctx, size in
                let rootRightX: CGFloat = 144
                let branchLeftX: CGFloat = 170
                let midY = size.height * 0.5
                let count = max(1, activeBranches.count)
                for idx in 0..<count {
                    let y = size.height * (CGFloat(idx) + 0.5) / CGFloat(count)
                    var path = Path()
                    path.move(to: CGPoint(x: rootRightX, y: midY))
                    path.addCurve(
                        to: CGPoint(x: branchLeftX, y: y),
                        control1: CGPoint(x: rootRightX + 14, y: midY),
                        control2: CGPoint(x: branchLeftX - 14, y: y)
                    )
                    ctx.stroke(path, with: .color(palette.accent.opacity(0.35)), lineWidth: 1.5)
                }
            }
            .allowsHitTesting(false)
        }
    }

    private func selectedNodeDetailCard(_ node: PlotMindMapLeafNode) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if let charID = node.characterID {
                    CharacterAvatarView(characterID: charID, name: node.title, size: 32, palette: palette, isHighlighted: true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(node.title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(palette.inkPrimary)
                    if let badge = node.badge {
                        Text(badge)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.accent)
                    }
                }
                Spacer()
                Button {
                    selectedNode = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(palette.inkMuted)
                        .frame(width: 28, height: 28)
                        .background(palette.cardElevated, in: Circle())
                }
                .buttonStyle(.plain)
            }

            Text(node.detail)
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)
                .lineSpacing(3)

            HStack(spacing: 10) {
                if let chIdx = node.chapterIndex, let onJumpToChapter {
                    Button {
                        onJumpToChapter(chIdx)
                    } label: {
                        Label("跳至第 \(chIdx + 1) 章", systemImage: "arrow.uturn.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 36)
                            .background(palette.cardElevated, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    onAskAI("请围绕脑图节点「\(node.title)」结合已读章节做防剧透梳理，并补充前后剧情关联。")
                } label: {
                    Label("AI 展开脉络", systemImage: "sparkles")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 36)
                        .background(palette.accent, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }

    private var emptyStateCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.title2)
                .foregroundStyle(palette.inkMuted)
            Text("暂无可绘制的剧情脑图节点")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)
            Text("点击上方「收集 AI 数据」整理阶段摘要、人物与伏笔后，将自动生成全书防剧透剧情脑图。")
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)
                .multilineTextAlignment(.center)
            Button {
                onAskAI("请帮我按阶段梳理《\(tree.rootTitle)》截至第 \(tree.ceilingChapterIndex + 1) 章的主线剧情脑图（主线、人物、悬念）。")
            } label: {
                Label("让 AI 先梳理大纲", systemImage: "sparkles")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.primaryButtonFg)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 38)
                    .background(palette.accent, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(22)
        .studyCard(palette, cornerRadius: 16)
    }
}
