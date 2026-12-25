import Foundation
import SwiftData
import SwiftUI

extension BookSourceManagerView {
    @ViewBuilder
    func healthBadge(for state: HealthState) -> some View {
        switch state {
        case .checking:
            ProgressView()
                .controlSize(.mini)
        case .healthy(let ms, _):
            Text("\(ms)ms")
                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(AppSkinPalette.covers.highlight)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(palette.accent, in: Capsule())
        case .empty(let ms):
            Text("空结果 · \(ms)ms")
                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                .foregroundStyle(palette.inkSecondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(palette.cardElevated, in: Capsule())
        case .failed:
            Text("失效")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(palette.inkPrimary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(palette.inkMuted.opacity(0.22), in: Capsule())
        }
    }

    // MARK: - Batch Health Check

    func startBatchHealthCheck() {
        healthTask?.cancel()
        let targets = filteredSources
        guard !targets.isEmpty else { return }

        healthFilter = .all
        isHealthChecking = true
        checkedCount = 0
        checkTotal = targets.count
        var initial: [String: HealthState] = [:]
        for r in targets {
            initial[r.sourceURL] = .checking
        }
        healthResults = initial

        let workItems: [(url: String, parsed: LegadoBookSource?)] = targets.map { ($0.sourceURL, $0.parsedSource) }

        healthTask = Task {
            let maxConcurrency = 6
            var nextIndex = 0

            await withTaskGroup(of: (String, HealthState).self) { group in
                func enqueueNext() {
                    guard nextIndex < workItems.count else { return }
                    let item = workItems[nextIndex]
                    nextIndex += 1
                    group.addTask {
                        await Self.probeSource(url: item.url, source: item.parsed)
                    }
                }

                for _ in 0..<min(maxConcurrency, workItems.count) {
                    enqueueNext()
                }

                for await (url, state) in group {
                    if Task.isCancelled { break }
                    healthResults[url] = state
                    switch state {
                    case .healthy(let ms, let count):
                        BookSourceHealthStore.shared.recordSuccess(sourceURL: url, latencyMs: ms, resultCount: count)
                    case .empty:
                        BookSourceHealthStore.shared.recordFailure(sourceURL: url, reason: "搜索返回空结果")
                    case .failed(let reason):
                        BookSourceHealthStore.shared.recordFailure(sourceURL: url, reason: reason)
                    case .checking:
                        break
                    }
                    checkedCount += 1
                    enqueueNext()
                }
            }

            guard !Task.isCancelled else { return }
            isHealthChecking = false
            statusBanner = "体检完成：可用 \(healthyCount) 条，失效 \(failedSourceURLs.count) 条。"
        }
    }

    private nonisolated static func probeSource(url: String, source: LegadoBookSource?) async -> (String, HealthState) {
        guard let source else {
            return (url, .failed(reason: "JSON 解析失败"))
        }
        let keyword = (source.ruleSearch?.checkKeyWord?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "斗破"
        let start = ContinuousClock.now
        do {
            let items = try await LegadoProvider(source: source).search(keyword: keyword)
            let dur = start.duration(to: .now)
            let ms = max(1, Int((Double(dur.components.seconds) + Double(dur.components.attoseconds) / 1e18) * 1000))
            if items.isEmpty {
                return (url, .empty(ms: ms))
            }
            return (url, .healthy(ms: ms, count: items.count))
        } catch {
            return (url, .failed(reason: error.localizedDescription))
        }
    }

    func disableFailedSources() {
        let failed = failedSourceURLs
        guard !failed.isEmpty else { return }
        var disabled = 0
        for rec in sources where failed.contains(rec.sourceURL) && rec.enabled {
            rec.enabled = false
            disabled += 1
        }
        try? modelContext.save()
        statusBanner = "已一键停用 \(disabled) 个失效书源。"
    }

    func deleteFailedSources() {
        let targets = sources.filter { failedSourceURLs.contains($0.sourceURL) }
        guard !targets.isEmpty else { return }
        let count = targets.count
        for rec in targets {
            healthResults.removeValue(forKey: rec.sourceURL)
            modelContext.delete(rec)
        }
        try? modelContext.save()
        healthFilter = .all
        statusBanner = "已彻底清理 \(count) 个失效书源。"
    }

    func refreshSubscriptions() async {
        let summary = await subscriptionStore.refreshAll(into: modelContext, existingRecords: sources)
        statusBanner = "订阅更新完成（成功 \(summary.updatedSubscriptions) / 失败 \(summary.failedSubscriptions)）：新增 \(summary.insertedSources) 条，更新 \(summary.updatedSources) 条，保留本地修改 \(summary.skippedSources) 条。"
    }

    func refreshSingleSubscription(_ sub: BookSourceSubscription) async {
        let summary = await subscriptionStore.refreshOne(
            subscriptionID: sub.id,
            into: modelContext,
            existingRecords: sources
        )
        if summary.failedSubscriptions > 0 {
            let reason = subscriptionStore.subscriptions.first(where: { $0.id == sub.id })?.lastErrorMessage ?? "网络或格式错误"
            statusBanner = "订阅「\(sub.name)」拉取失败：\(reason)"
        } else {
            statusBanner = "订阅「\(sub.name)」已更新：新增 \(summary.insertedSources) 条，更新 \(summary.updatedSources) 条，保留本地修改 \(summary.skippedSources) 条。"
        }
    }

    func autoRefreshStaleSubscriptionsIfNeeded() async {
        let summary = await subscriptionStore.refreshStaleIfNeeded(into: modelContext, existingRecords: sources)
        if summary.updatedSubscriptions > 0 && (summary.insertedSources > 0 || summary.updatedSources > 0) {
            statusBanner = "已自动更新 \(summary.updatedSubscriptions) 个到期订阅：新增 \(summary.insertedSources) 条，更新 \(summary.updatedSources) 条。"
        }
    }

    func setAllEnabled(_ enabled: Bool) {
        for rec in filteredSources {
            rec.enabled = enabled
        }
        try? modelContext.save()
        statusBanner = enabled ? "已启用当前列表中的 \(filteredSources.count) 个书源。" : "已停用当前列表中的 \(filteredSources.count) 个书源。"
    }

    func importFromURL(_ urlStr: String) async {
        guard let url = URL(string: urlStr.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            statusBanner = "请输入有效的 http/https 链接"
            return
        }
        isImporting = true
        defer { isImporting = false }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            importFromData(data)
        } catch {
            statusBanner = "下载书源失败：\(error.localizedDescription)"
        }
    }

    func importFromData(_ data: Data) {
        do {
            let normalized = AppFileImport.normalizedJSONData(from: data)
            let decoded = try LegadoBookSource.decodeSources(from: normalized)
            var inserted = 0
            var updated = 0
            var recordsByURL = Dictionary(sources.map { ($0.sourceURL, $0) }, uniquingKeysWith: { first, _ in first })

            for source in decoded {
                let rawJSON = source.toPrettyJSONString()
                if let existing = recordsByURL[source.bookSourceUrl] {
                    existing.name = source.bookSourceName
                    existing.groupName = source.bookSourceGroup ?? ""
                    existing.enabled = source.enabled
                    existing.rawJSON = rawJSON
                    existing.updatedAt = .now
                    updated += 1
                } else {
                    let record = BookSourceRecord(
                        sourceURL: source.bookSourceUrl,
                        name: source.bookSourceName,
                        groupName: source.bookSourceGroup ?? "",
                        enabled: source.enabled,
                        rawJSON: rawJSON
                    )
                    modelContext.insert(record)
                    recordsByURL[source.bookSourceUrl] = record
                    inserted += 1
                }
            }
            try modelContext.save()
            statusBanner = "导入完成：新增 \(inserted) 条，更新 \(updated) 条。"
        } catch {
            statusBanner = "解析失败：\(error.localizedDescription)"
        }
    }
}
