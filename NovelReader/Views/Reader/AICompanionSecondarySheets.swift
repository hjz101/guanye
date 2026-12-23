import SwiftData
import SwiftUI

/// Level-2 sheet for browsing, resuming, or deleting per-book persisted AI companion sessions.
struct AICompanionSessionsDrawerView: View {
    @Environment(\.dismiss) private var dismiss

    let bookID: UUID
    let bookTitle: String
    let activeSessionID: UUID
    let palette: AppSkinPalette
    let onSelectSession: (AICompanionSessionRecord) -> Void
    let onStartNewSession: () -> Void

    @State private var memoryStore = AICompanionMemoryStore.shared

    private var sessions: [AICompanionSessionRecord] {
        _ = memoryStore.revision
        return memoryStore.sessions(for: bookID)
    }

    var body: some View {
        NavigationStack {
            List {
                if sessions.isEmpty {
                    ContentUnavailableView(
                        "暂无历史伴读对话",
                        systemImage: "bubble.left.and.text.bubble.right",
                        description: Text("你在《\(bookTitle)》里的每次伴读对话都会自动按书保存，随时可续聊。")
                    )
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(sessions) { session in
                        let isActive = (session.id == activeSessionID)
                        Button {
                            onSelectSession(session)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 6) {
                                    Text(session.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(palette.inkPrimary)
                                        .lineLimit(1)
                                    if isActive {
                                        Text("当前")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(palette.accent)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(palette.accent.opacity(0.14), in: Capsule())
                                    }
                                    Spacer()
                                    Text("第\(session.lastChapterIndex + 1)章")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(palette.inkMuted)
                                }
                                if !session.previewText.isEmpty {
                                    Text(session.previewText)
                                        .font(.caption)
                                        .foregroundStyle(palette.inkSecondary)
                                        .lineLimit(2)
                                }
                                HStack(spacing: 8) {
                                    Text("\(max(1, session.turns.count / 2)) 轮对话")
                                    Text("·")
                                    Text(session.updatedAt.formatted(date: .abbreviated, time: .shortened))
                                }
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                            }
                            .padding(.vertical, 4)
                        }
                        .listRowBackground(palette.cardSurface)
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                memoryStore.deleteSession(bookID: bookID, sessionID: session.id)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .studyCanvas(palette)
            .navigationTitle("伴读历史")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        onStartNewSession()
                        dismiss()
                    } label: {
                        Label("新对话", systemImage: "square.and.pencil")
                    }
                    .foregroundStyle(palette.accent)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(palette.accent)
                }
            }
        }
    }
}

/// Level-2 sheet unifying the book's spoiler-capped Character Archive (人物志) and Rolling Plot Digests (阶段记忆).
struct AICompanionMemoryDrawerView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case characters = "随读人物志"
        case digests = "阶段剧情记忆"
        var id: String { rawValue }
    }

    @Environment(\.dismiss) private var dismiss

    let book: Book
    let currentChapterIndex: Int
    let characters: [BookCharacterEntry]
    let isExtractingCharacters: Bool
    let characterError: String?
    let isCompressingDigest: Bool
    let digestError: String?
    let palette: AppSkinPalette
    let onExtractCharacters: () -> Void
    let onCompressPlotDigest: () -> Void
    let onAskCharacter: (String) -> Void
    let onOpenGraph: () -> Void

    @State private var selectedTab: Tab = .characters
    @State private var memoryStore = AICompanionMemoryStore.shared

    private var digests: [AICompanionPlotDigest] {
        _ = memoryStore.revision
        return memoryStore.digests(for: book.id, throughChapterIndex: currentChapterIndex)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Picker("记忆类型", selection: $selectedTab) {
                    ForEach(Tab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.top, 8)

                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if selectedTab == .characters {
                            charactersContent
                        } else {
                            digestsContent
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 20)
                }
            }
            .studyCanvas(palette)
            .navigationTitle("本书记忆库")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(palette.accent)
                }
            }
        }
    }

    @ViewBuilder
    private var charactersContent: some View {
        HStack(spacing: 10) {
            Text("仅显示截至第 \(currentChapterIndex + 1) 章出场人物")
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)
            Spacer()
            if !characters.isEmpty {
                Button {
                    dismiss()
                    onOpenGraph()
                } label: {
                    Label("关系图谱", systemImage: "point.3.connected.trianglepath.dotted")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                }
                .buttonStyle(.plain)
            }
            Button {
                onExtractCharacters()
            } label: {
                if isExtractingCharacters {
                    ProgressView().controlSize(.mini)
                } else {
                    Label(characters.isEmpty ? "整理人物" : "更新", systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                }
            }
            .buttonStyle(.plain)
            .disabled(isExtractingCharacters)
        }
        .padding(.horizontal, 4)

        if let characterError {
            Text(characterError)
                .font(.caption)
                .foregroundStyle(palette.accent)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .studyCard(palette, cornerRadius: 12)
        }

        if characters.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "person.text.rectangle")
                    .font(.title2)
                    .foregroundStyle(palette.inkMuted)
                Text("还没有整理本书人物志")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.inkPrimary)
                Text("AI 会自动从已读章节提取人物身份与立场，并自动注入后续伴读上下文。")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .multilineTextAlignment(.center)
                Button {
                    onExtractCharacters()
                } label: {
                    Label(isExtractingCharacters ? "正在整理…" : "立即整理已读人物", systemImage: "sparkles")
                }
                .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                .disabled(isExtractingCharacters)
            }
            .padding(20)
            .frame(maxWidth: .infinity)
            .studyCard(palette, cornerRadius: 16)
        } else {
            ForEach(characters) { entry in
                Button {
                    dismiss()
                    onAskCharacter(entry.name)
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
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
                            Text(entry.firstSeenChapterIndex == entry.lastSeenChapterIndex
                                 ? "第\(entry.firstSeenChapterIndex + 1)章"
                                 : "第\(entry.firstSeenChapterIndex + 1)→\(entry.lastSeenChapterIndex + 1)章")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(palette.accent)
                        }
                        if !entry.summary.isEmpty {
                            Text(entry.summary)
                                .font(.caption)
                                .foregroundStyle(palette.inkSecondary)
                                .multilineTextAlignment(.leading)
                                .lineSpacing(2.5)
                        }
                    }
                    .padding(13)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .studyCard(palette, cornerRadius: 14)
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private var digestsContent: some View {
        HStack(spacing: 10) {
            Text("滚动剧情摘要会自动注入伴读上下文，省 Token 又记得住前文主线")
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)
            Spacer()
            Button {
                onCompressPlotDigest()
            } label: {
                if isCompressingDigest {
                    ProgressView().controlSize(.mini)
                } else {
                    Label("压缩近期", systemImage: "sparkles")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                }
            }
            .buttonStyle(.plain)
            .disabled(isCompressingDigest)
        }
        .padding(.horizontal, 4)

        if let digestError {
            Text(digestError)
                .font(.caption)
                .foregroundStyle(palette.accent)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .studyCard(palette, cornerRadius: 12)
        }

        if digests.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "brain")
                    .font(.title2)
                    .foregroundStyle(palette.inkMuted)
                Text("暂无阶段剧情记忆")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.inkPrimary)
                Text("点击「压缩近期」或把满意的前情提要「存入剧情记忆」，读到几百章后 AI 依然记得前文主线。")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .multilineTextAlignment(.center)
                Button {
                    onCompressPlotDigest()
                } label: {
                    Label(isCompressingDigest ? "正在压缩近期章节…" : "生成当前阶段记忆", systemImage: "sparkles")
                }
                .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                .disabled(isCompressingDigest)
            }
            .padding(20)
            .frame(maxWidth: .infinity)
            .studyCard(palette, cornerRadius: 16)
        } else {
            ForEach(digests) { digest in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(digest.rangeLabel)
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(palette.accent)
                        Spacer()
                        Button(role: .destructive) {
                            memoryStore.deletePlotDigest(bookID: book.id, digestID: digest.id)
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                        }
                        .buttonStyle(.plain)
                    }
                    Text(digest.summary)
                        .font(.caption)
                        .lineSpacing(3)
                        .foregroundStyle(palette.inkPrimary)
                }
                .padding(13)
                .frame(maxWidth: .infinity, alignment: .leading)
                .studyCard(palette, cornerRadius: 14)
            }
        }
    }
}
