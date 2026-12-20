import SwiftData
import SwiftUI

/// Visual multi-device sync diff & non-destructive incremental merge board ("多端同步冲突中心").
struct SyncConflictCenterView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext
    @Environment(ThemeManager.self) private var themeManager
    @Query private var books: [Book]
    @Query private var notes: [LocalReaderNote]
    @Query private var sources: [BookSourceRecord]

    @State private var isLoading = false
    @State private var remotePayload: NovelReaderBackupPayload?
    @State private var diffReport: SyncConflictDiffEngine.SyncDiffReport?
    @State private var choices: [UUID: SyncConflictDiffEngine.ResolutionChoice] = [:]
    @State private var importMissingNotes = true
    @State private var statusMessage: String?
    @State private var errorMessage: String?

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                fetchCard

                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(palette.accent)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .studyCard(palette, cornerRadius: 14)
                }

                if let statusMessage {
                    Text(statusMessage)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .studyCard(palette, cornerRadius: 14)
                }

                if let report = diffReport {
                    SyncConflictReportSectionView(
                        report: report,
                        palette: palette,
                        choices: $choices,
                        importMissingNotes: $importMissingNotes,
                        onApplyPreset: { applyPreset($0, report: report) },
                        onApplyMerge: {
                            guard let payload = remotePayload else { return }
                            let result = SyncConflictDiffEngine.applyIncrementalMerge(
                                conflicts: report.conflicts,
                                choices: choices,
                                localBooks: books,
                                remotePayload: payload,
                                importMissingNotes: importMissingNotes,
                                modelContext: modelContext
                            )
                            statusMessage = "增量合并完成：已更新 \(result.updatedBooks) 本书进度，补齐 \(result.importedNotes) 条批注。"
                            recomputeDiff(with: payload)
                        }
                    )
                }
            }
            .padding(16)
        }
        .studyCanvas(palette)
        .navigationTitle("同步冲突可视化中心")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var fetchCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("拉取云端 WebDAV 最新备份并与本机逐书对比阅读进度、笔记与书源差异；增量合并绝不误删本地藏书。")
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)

            Button {
                Task { await fetchAndDiff() }
            } label: {
                HStack(spacing: 8) {
                    if isLoading {
                        ProgressView().tint(palette.primaryButtonFg)
                    } else {
                        Image(systemName: "arrow.triangle.branch")
                    }
                    Text(isLoading ? "正在拉取云端备份并计算差异…" : (diffReport == nil ? "检查云端与本机差异" : "重新拉取对比"))
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.primaryButtonFg)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(palette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(isLoading)
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18)
    }

    private func fetchAndDiff() async {
        isLoading = true
        errorMessage = nil
        statusMessage = nil
        defer { isLoading = false }

        let configStore = WebDAVConfigStore.shared
        guard configStore.isCredentialsReady else {
            errorMessage = "请先在上一页配置并测试 WebDAV 账户服务器。"
            return
        }
        do {
            let service = WebDAVSyncService(config: configStore.snapshot)
            let payload = try await service.downloadBackup()
            remotePayload = payload
            recomputeDiff(with: payload)
        } catch {
            errorMessage = "拉取云端备份失败：\(error.localizedDescription)"
        }
    }

    private func recomputeDiff(with payload: NovelReaderBackupPayload) {
        let localSnaps = books.map { b in
            SyncConflictDiffEngine.LocalBookProgressSnapshot(
                id: b.id,
                title: b.title,
                author: b.author,
                currentChapterIndex: b.currentChapterIndex,
                currentCharOffset: b.currentCharOffset,
                audioResumeSeconds: b.audioResumeSeconds,
                totalChapters: b.totalChapters,
                lastReadAt: b.lastReadAt
            )
        }
        let report = SyncConflictDiffEngine.computeDiff(
            localBooks: localSnaps,
            localNotesCount: notes.count,
            localSourcesCount: sources.count,
            remotePayload: payload
        )
        diffReport = report
        var nextChoices: [UUID: SyncConflictDiffEngine.ResolutionChoice] = [:]
        for c in report.conflicts {
            nextChoices[c.id] = c.recommended
        }
        choices = nextChoices
    }

    private func applyPreset(_ preset: SyncConflictDiffEngine.GlobalMergePreset, report: SyncConflictDiffEngine.SyncDiffReport) {
        var next: [UUID: SyncConflictDiffEngine.ResolutionChoice] = [:]
        for c in report.conflicts {
            switch preset {
            case .latestTimestamp: next[c.id] = c.recommended
            case .preferLocal: next[c.id] = .keepLocal
            case .preferRemote: next[c.id] = .useRemote
            }
        }
        choices = next
    }
}

private struct SyncConflictReportSectionView: View {
    let report: SyncConflictDiffEngine.SyncDiffReport
    let palette: AppSkinPalette
    @Binding var choices: [UUID: SyncConflictDiffEngine.ResolutionChoice]
    @Binding var importMissingNotes: Bool
    let onApplyPreset: (SyncConflictDiffEngine.GlobalMergePreset) -> Void
    let onApplyMerge: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            summaryBentoCard
            if report.conflicts.isEmpty {
                allSyncedCard
            } else {
                strategyQuickBar
                conflictsListCard
                applyMergeCard
            }
        }
    }

    private var summaryBentoCard: some View {
        let df = DateFormatter()
        df.dateFormat = "MM-dd HH:mm"
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("双端状态概览")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text("云端时间：\(df.string(from: report.remoteExportedAt))")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            }

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                statTile("进度分歧", value: "\(report.conflicts.count) 本", highlight: !report.conflicts.isEmpty)
                statTile("完全一致", value: "\(report.syncedCount) 本", highlight: false)
                statTile("笔记（本机/云端）", value: "\(report.localNotesCount) / \(report.remoteNotesCount)", highlight: false)
                statTile("书源（本机/云端）", value: "\(report.localSourcesCount) / \(report.remoteSourcesCount)", highlight: false)
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18)
    }

    private func statTile(_ label: String, value: String, highlight: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)
            Text(value)
                .font(.subheadline.monospacedDigit().weight(.bold))
                .foregroundStyle(highlight ? palette.accent : palette.inkPrimary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var allSyncedCard: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.seal.fill")
                .font(.title3)
                .foregroundStyle(palette.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text("双端阅读进度完全一致")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Text("无需手动解决冲突。")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studyCard(palette, cornerRadius: 16)
    }

    private var strategyQuickBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(SyncConflictDiffEngine.GlobalMergePreset.allCases) { preset in
                    Button {
                        onApplyPreset(preset)
                    } label: {
                        Text(preset.rawValue)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 36)
                            .background(palette.cardSurface, in: Capsule())
                            .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: 0.7))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var conflictsListCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("逐书进度差异（共 \(report.conflicts.count) 本）")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)

            ForEach(report.conflicts) { item in
                SyncConflictRowView(
                    item: item,
                    palette: palette,
                    choice: Binding(
                        get: { choices[item.id] ?? item.recommended },
                        set: { choices[item.id] = $0 }
                    )
                )
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18)
    }

    private var applyMergeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("同时增量补齐云端缺失的读书批注", isOn: $importMissingNotes)
                .font(.subheadline)
                .foregroundStyle(palette.inkPrimary)
                .tint(palette.accent)

            Button(action: onApplyMerge) {
                Text("应用所选增量合并")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.primaryButtonFg)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(palette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18)
    }
}

private struct SyncConflictRowView: View {
    let item: SyncConflictDiffEngine.BookProgressConflict
    let palette: AppSkinPalette
    @Binding var choice: SyncConflictDiffEngine.ResolutionChoice

    var body: some View {
        let df = DateFormatter()
        df.dateFormat = "MM-dd HH:mm"
        return VStack(alignment: .leading, spacing: 8) {
            Text(item.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)
                .lineLimit(1)

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("本机：\(item.localSummary)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                    Text(df.string(from: item.localLastReadAt))
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(
                    choice == .keepLocal ? palette.accent.opacity(0.12) : palette.cardElevated,
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )

                VStack(alignment: .leading, spacing: 2) {
                    Text("云端：\(item.remoteSummary)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                    Text(df.string(from: item.remoteLastReadAt))
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(
                    choice == .useRemote ? palette.accent.opacity(0.12) : palette.cardElevated,
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
            }

            Picker("选择", selection: $choice) {
                ForEach(SyncConflictDiffEngine.ResolutionChoice.allCases) { opt in
                    Text(opt.rawValue).tag(opt)
                }
            }
            .pickerStyle(.segmented)
        }
        .padding(.vertical, 4)
    }
}
