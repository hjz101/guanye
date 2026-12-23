import SwiftUI

extension DiscoverView {

    func applyDiscoverSourceOrderingToLoadedShelves() {
        guard !aggregatedShelves.isEmpty else { return }
        let rankByURL = Dictionary(uniqueKeysWithValues: exploreSources.enumerated().map { ($1.bookSourceUrl, $0) })
        let healthRecords = BookSourceHealthStore.shared.records
        let reordered = aggregatedShelves.enumerated().sorted { lhs, rhs in
            if lhs.element.sourceURL == "__custom_api__" { return false }
            if rhs.element.sourceURL == "__custom_api__" { return true }
            let lFailed = healthRecords[lhs.element.sourceURL]?.tier == .failed
            let rFailed = healthRecords[rhs.element.sourceURL]?.tier == .failed
            if lFailed != rFailed { return !lFailed }
            let lRank = rankByURL[lhs.element.sourceURL] ?? (exploreSources.count + lhs.offset)
            let rRank = rankByURL[rhs.element.sourceURL] ?? (exploreSources.count + rhs.offset)
            return lRank < rRank
        }.map(\.element)

        if reordered.map(\.id) != aggregatedShelves.map(\.id) {
            withAnimation(AppMotion.gentle) {
                aggregatedShelves = reordered
                spotlightIndex = 0
            }
        }
    }

    var discoverSourceOrderSheet: some View {
        @Bindable var bindableSettings = settings
        let sources = exploreSources
        let hasCustomOrder = !settings.discoverSourceOrder.isEmpty

        return NavigationStack {
            ZStack {
                StudyCanvasBackgroundView(palette: palette).ignoresSafeArea()

                List {
                    Section {
                        Picker("自动刷新间隔", selection: $bindableSettings.discoverRefreshInterval) {
                            ForEach(DiscoverRefreshInterval.allCases) { option in
                                Text(option.displayName).tag(option)
                            }
                        }
                        .font(.subheadline)
                        .foregroundStyle(palette.inkPrimary)
                        .tint(palette.accent)

                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("本地发现缓存")
                                    .font(.subheadline)
                                    .foregroundStyle(palette.inkPrimary)
                                Text(exploreCache.lastUpdatedSummaryText)
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                            }
                            Spacer()
                            Button("立即刷新") {
                                showSourceOrderSheet = false
                                launchBackgroundReload(forceRefresh: true)
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 32)
                            .background(palette.accent.opacity(0.12), in: Capsule())
                            .buttonStyle(.plain)
                        }
                    } header: {
                        Text("发现页缓存与刷新策略")
                    } footer: {
                        Text("榜单内容会自动缓存到本地，切页或重启 App 均直接秒开；超过间隔后才会自动刷新，下拉页面可随时手动更新。")
                    }

                    Section {
                        ForEach(Array(sources.enumerated()), id: \.element.bookSourceUrl) { idx, source in
                            HStack(spacing: 12) {
                                Text(String(format: "%02d", idx + 1))
                                    .font(.bookSerif(size: 15, weight: .bold).monospacedDigit())
                                    .foregroundStyle(idx < 3 ? palette.accent : palette.inkMuted)
                                    .frame(width: 26, alignment: .center)

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(source.bookSourceName)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(palette.inkPrimary)
                                        .lineLimit(1)

                                    HStack(spacing: 6) {
                                        Text(source.mediaCategoryLabel)
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .foregroundStyle(palette.accent)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(palette.accent.opacity(0.12), in: Capsule())

                                        if let group = source.bookSourceGroup?.trimmingCharacters(in: .whitespacesAndNewlines),
                                           !group.isEmpty {
                                            Text(group)
                                                .font(.caption2)
                                                .foregroundStyle(palette.inkMuted)
                                                .lineLimit(1)
                                        }
                                    }
                                }

                                Spacer(minLength: 4)

                                if idx > 0 {
                                    Button {
                                        withAnimation(AppMotion.gentle) {
                                            settings.pinDiscoverSourceToTop(source.bookSourceUrl, current: sources)
                                        }
                                    } label: {
                                        Image(systemName: "arrow.up.to.line")
                                            .font(.system(size: 13.5, weight: .semibold))
                                            .foregroundStyle(palette.inkSecondary)
                                            .frame(width: 44, height: 44)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel("置顶\(source.bookSourceName)")
                                }
                            }
                            .padding(.vertical, 2)
                            .listRowBackground(palette.cardSurface)
                            .listRowSeparatorTint(palette.cardBorder)
                        }
                        .onMove { fromOffsets, toOffset in
                            settings.moveDiscoverSources(current: sources, fromOffsets: fromOffsets, toOffset: toOffset)
                        }
                    } header: {
                        Text("按住右侧拖动手柄调整「全部源」展柜与主推轮播顺序，或点箭头一键置顶。")
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)
                            .textCase(nil)
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
                .environment(\.editMode, .constant(.active))
            }
            .navigationTitle("聚合书源排序")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if hasCustomOrder {
                        Button("恢复默认") {
                            withAnimation(AppMotion.gentle) {
                                settings.resetDiscoverSourceOrder()
                            }
                        }
                        .font(.subheadline)
                        .foregroundStyle(palette.inkSecondary)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        showSourceOrderSheet = false
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.accent)
                }
            }
        }
    }
}
