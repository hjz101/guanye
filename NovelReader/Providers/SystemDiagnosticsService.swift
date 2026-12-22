import Darwin
import Foundation
import Network
import UserNotifications

private final class DiagnosticsFinishFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    func claim() -> Bool {
        lock.withLock {
            if value { return false }
            value = true
            return true
        }
    }
}

struct SystemDiagnosticSnapshot: Codable, Equatable, Sendable {
    let appVersion: String
    let buildNumber: String
    let bundleID: String
    let deviceModel: String
    let osVersion: String
    let memoryFootprintMB: Double
    let physicalMemoryGB: Double
    let thermalStateLabel: String
    let isThermalElevated: Bool
    let isLowPowerMode: Bool
    let freeDiskBytes: Int64
    let totalDiskBytes: Int64
    let swiftDataStoreBytes: Int64
    let coverCacheBytes: Int64
    let audioCacheBytes: Int64
    let localBooksBytes: Int64
    let logBytes: Int64
    let networkSummary: String
    let isNetworkReachable: Bool
    let isUsingProxy: Bool
    let capturedAt: Date
}

struct DiagnosticHealthCheckItem: Identifiable, Codable, Equatable, Sendable {
    enum Status: String, Codable, Sendable {
        case ok
        case warning
        case error

        var label: String {
            switch self {
            case .ok: return "正常"
            case .warning: return "注意"
            case .error: return "异常"
            }
        }

        var exportTag: String {
            switch self {
            case .ok: return "OK"
            case .warning: return "WARN"
            case .error: return "ERROR"
            }
        }
    }

    let id: String
    let title: String
    let status: Status
    let summary: String
    let detail: String
    let suggestion: String?
}

struct DiagnosticHealthContext: Sendable {
    let totalBookCount: Int
    let totalSourceCount: Int
    let enabledSourceCount: Int
    let invalidSourceCount: Int
    let downloadTaskCount: Int
    let webDAVConfigured: Bool
    let webDAVAutoSync: Bool
    let webDAVLastStatus: String
    let iCloudEnabled: Bool
    let iCloudAvailable: Bool
    let iCloudStatusText: String
    let recentErrorCount: Int
}

enum SystemDiagnosticsService {
    /// Reads accurate iOS process physical memory footprint (`phys_footprint`) in MB.
    static func currentMemoryFootprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kerr: kern_return_t = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        guard kerr == KERN_SUCCESS else { return 0 }
        return Double(info.phys_footprint) / (1024.0 * 1024.0)
    }

    static func hardwareModelIdentifier() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let mirror = Mirror(reflecting: systemInfo.machine)
        let id = mirror.children.reduce(into: "") { acc, element in
            guard let value = element.value as? Int8, value != 0 else { return }
            acc.append(Character(UnicodeScalar(UInt8(value))))
        }
        return id.isEmpty ? "iOS Device" : id
    }

    static func thermalStateSummary() -> (label: String, elevated: Bool) {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return ("正常", false)
        case .fair: return ("微热", false)
        case .serious: return ("偏热", true)
        case .critical: return ("严重过热", true)
        @unknown default: return ("未知", false)
        }
    }

    private static func swiftDataStoreTotalBytes() -> Int64 {
        let fm = FileManager.default
        let baseURL = SwiftDataStoreResolver.defaultSandboxStoreURL(fileManager: fm)
        let paths = [baseURL.path, baseURL.path + "-wal", baseURL.path + "-shm"]
        return paths.reduce(0) { sum, path in
            let size = (try? fm.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value ?? 0
            return sum + size
        }
    }

    private static func deviceDiskSpace() -> (free: Int64, total: Int64) {
        let homeURL = URL(fileURLWithPath: NSHomeDirectory())
        let values = try? homeURL.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
            .volumeTotalCapacityKey
        ])
        let free = values?.volumeAvailableCapacityForImportantUsage
            ?? Int64(values?.volumeAvailableCapacity ?? 0)
        let total = Int64(values?.volumeTotalCapacity ?? 0)
        return (free, total)
    }

    private static func detectSystemHTTPProxy() -> Bool {
        guard let proxySettings = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] else {
            return false
        }
        let httpEnable = (proxySettings["HTTPEnable"] as? NSNumber)?.intValue == 1
        let httpsEnable = (proxySettings["HTTPSEnable"] as? NSNumber)?.intValue == 1
        let pacEnable = (proxySettings["ProxyAutoConfigEnable"] as? NSNumber)?.intValue == 1
        return httpEnable || httpsEnable || pacEnable
    }

    private static func probeNetworkPath() async -> (summary: String, reachable: Bool) {
        await withCheckedContinuation { continuation in
            let monitor = NWPathMonitor()
            let queue = DispatchQueue(label: "com.novelreader.diagnostics.nwpath", qos: .utility)
            let finished = DiagnosticsFinishFlag()

            let finish: @Sendable (String, Bool) -> Void = { summary, reachable in
                guard finished.claim() else { return }
                monitor.cancel()
                continuation.resume(returning: (summary, reachable))
            }

            monitor.pathUpdateHandler = { path in
                let reachable = (path.status == .satisfied)
                var parts: [String] = []
                if path.usesInterfaceType(.wifi) { parts.append("Wi-Fi") }
                else if path.usesInterfaceType(.cellular) { parts.append("蜂窝数据") }
                else if path.usesInterfaceType(.wiredEthernet) { parts.append("有线网络") }
                else if path.usesInterfaceType(.loopback) { parts.append("本地回环") }

                if !reachable {
                    finish("无网络连接", false)
                    return
                }
                if path.isConstrained { parts.append("低数据模式") }
                if path.isExpensive && !path.usesInterfaceType(.cellular) { parts.append("个人热点") }
                let label = parts.isEmpty ? "已连接" : parts.joined(separator: " · ")
                finish(label, true)
            }

            monitor.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 1.2) {
                finish("网络检测超时", false)
            }
        }
    }

    static func captureSnapshot() async -> SystemDiagnosticSnapshot {
        let network = await probeNetworkPath()
        return await Task.detached(priority: .utility) {
            let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.3.2"
            let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
            let bundleID = Bundle.main.bundleIdentifier ?? "com.novelreader.app"
            let model = hardwareModelIdentifier()
            let osVersion = ProcessInfo.processInfo.operatingSystemVersionString
            let memoryMB = currentMemoryFootprintMB()
            let physGB = Double(ProcessInfo.processInfo.physicalMemory) / (1024.0 * 1024.0 * 1024.0)
            let thermal = thermalStateSummary()
            let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            let disk = deviceDiskSpace()
            let dbBytes = swiftDataStoreTotalBytes()
            let coverBytes = CoverImageCache.shared.diskCacheSizeBytes()
            let audioBytes = AudioEpisodeCache.shared.diskCacheSizeBytes()
            let localBytes = LocalFileStorage.booksStorageSizeBytes()
            let logBytes = AppDiagnosticLog.shared.totalLogBytes()
            let proxy = detectSystemHTTPProxy()

            return SystemDiagnosticSnapshot(
                appVersion: version,
                buildNumber: build,
                bundleID: bundleID,
                deviceModel: model,
                osVersion: osVersion,
                memoryFootprintMB: memoryMB,
                physicalMemoryGB: physGB,
                thermalStateLabel: thermal.label,
                isThermalElevated: thermal.elevated,
                isLowPowerMode: lowPower,
                freeDiskBytes: disk.free,
                totalDiskBytes: disk.total,
                swiftDataStoreBytes: dbBytes,
                coverCacheBytes: coverBytes,
                audioCacheBytes: audioBytes,
                localBooksBytes: localBytes,
                logBytes: logBytes,
                networkSummary: proxy ? "\(network.summary)（已开代理）" : network.summary,
                isNetworkReachable: network.reachable,
                isUsingProxy: proxy,
                capturedAt: Date()
            )
        }.value
    }

    static func runHealthChecks(context: DiagnosticHealthContext) async -> (SystemDiagnosticSnapshot, [DiagnosticHealthCheckItem]) {
        let snapshot = await captureSnapshot()
        let notifSettings = await UNUserNotificationCenter.current().notificationSettings()
        let fm = FileManager.default
        let storeURL = SwiftDataStoreResolver.defaultSandboxStoreURL(fileManager: fm)
        let storeExists = fm.fileExists(atPath: storeURL.path)

        var items: [DiagnosticHealthCheckItem] = []

        // 1. Network connectivity
        if !snapshot.isNetworkReachable {
            items.append(DiagnosticHealthCheckItem(
                id: "network",
                title: "网络连通性",
                status: .error,
                summary: snapshot.networkSummary,
                detail: "当前无法访问外部网络，在线书源搜索、正文拉取与云备份将不可用。",
                suggestion: "请检查 Wi-Fi / 蜂窝数据或系统代理设置。"
            ))
        } else if snapshot.isUsingProxy {
            items.append(DiagnosticHealthCheckItem(
                id: "network",
                title: "网络连通性",
                status: .warning,
                summary: snapshot.networkSummary,
                detail: "网络连接正常，检测到系统已启用 HTTP/PAC 代理。",
                suggestion: "若书源请求超时或证书报错，可尝试临时关闭代理或切换节点。"
            ))
        } else {
            items.append(DiagnosticHealthCheckItem(
                id: "network",
                title: "网络连通性",
                status: .ok,
                summary: snapshot.networkSummary,
                detail: "当前网络通道畅通，支持在线书源、离线下载与云同步。",
                suggestion: nil
            ))
        }

        // 2. Memory & Thermal
        let memStr = String(format: "%.1f MB", snapshot.memoryFootprintMB)
        if snapshot.memoryFootprintMB > 600 || snapshot.isThermalElevated {
            items.append(DiagnosticHealthCheckItem(
                id: "memory_thermal",
                title: "内存与运行状态",
                status: .warning,
                summary: "内存 \(memStr) · 温度 \(snapshot.thermalStateLabel)",
                detail: "当前进程内存偏高或设备发热明显，长时间听书/大图主题渲染可能触发系统回收。",
                suggestion: "建议清理封面/音频缓存或重启应用释放内存。"
            ))
        } else {
            items.append(DiagnosticHealthCheckItem(
                id: "memory_thermal",
                title: "内存与运行状态",
                status: .ok,
                summary: "内存 \(memStr) · 温度 \(snapshot.thermalStateLabel)",
                detail: String(format: "设备总内存 %.1f GB，低电量模式%@。", snapshot.physicalMemoryGB, snapshot.isLowPowerMode ? "已开启" : "未开启"),
                suggestion: nil
            ))
        }

        // 3. Storage & SwiftData Database
        let freeStr = ByteCountFormatter.string(fromByteCount: snapshot.freeDiskBytes, countStyle: .file)
        let dbStr = ByteCountFormatter.string(fromByteCount: snapshot.swiftDataStoreBytes, countStyle: .file)
        if !storeExists {
            items.append(DiagnosticHealthCheckItem(
                id: "storage_db",
                title: "数据库与存储空间",
                status: .error,
                summary: "未找到主数据库文件 · 剩余 \(freeStr)",
                detail: "未在沙盒目录检测到 default.store，数据持久化可能受限。",
                suggestion: "请检查应用存储权限并尽快执行一次 WebDAV 备份。"
            ))
        } else if snapshot.freeDiskBytes < 500 * 1024 * 1024 {
            items.append(DiagnosticHealthCheckItem(
                id: "storage_db",
                title: "数据库与存储空间",
                status: .warning,
                summary: "剩余空间偏低（\(freeStr)）· 库 \(dbStr)",
                detail: "设备剩余空间不足 500 MB，可能导致章节缓存写入失败或离线下载中断。",
                suggestion: "前往「缓存与存储空间」清理封面、正文或音频缓存。"
            ))
        } else {
            items.append(DiagnosticHealthCheckItem(
                id: "storage_db",
                title: "数据库与存储空间",
                status: .ok,
                summary: "剩余 \(freeStr) · 数据库 \(dbStr)",
                detail: "主数据库可读写，书架共 \(context.totalBookCount) 本书籍，空间充裕。",
                suggestion: nil
            ))
        }

        // 4. Book Sources
        if context.totalSourceCount == 0 {
            items.append(DiagnosticHealthCheckItem(
                id: "sources",
                title: "书源配置状态",
                status: .warning,
                summary: "尚未导入书源",
                detail: "当前仅可阅读本地导入的 TXT / EPUB 书籍。",
                suggestion: "如需在线追更，可在「开源书源 3.0」导入书源。"
            ))
        } else if context.enabledSourceCount == 0 {
            items.append(DiagnosticHealthCheckItem(
                id: "sources",
                title: "书源配置状态",
                status: .warning,
                summary: "已导入 \(context.totalSourceCount) 个，均未启用",
                detail: "所有书源处于关闭状态，搜索与更新检测不会返回在线结果。",
                suggestion: "前往「开源书源 3.0」启用至少一个可用书源。"
            ))
        } else if context.invalidSourceCount > 0 {
            items.append(DiagnosticHealthCheckItem(
                id: "sources",
                title: "书源配置状态",
                status: .warning,
                summary: "\(context.enabledSourceCount)/\(context.totalSourceCount) 启用 · \(context.invalidSourceCount) 个格式异常",
                detail: "检测到部分书源缺少有效地址或规则为空，可能导致搜索变慢或报错。",
                suggestion: "可在书源管理中使用「规则调试器」或「AI 诊断」排查异常书源。"
            ))
        } else {
            items.append(DiagnosticHealthCheckItem(
                id: "sources",
                title: "书源配置状态",
                status: .ok,
                summary: "\(context.enabledSourceCount)/\(context.totalSourceCount) 已启用",
                detail: "书源基础配置完整，无空 URL 异常条目。",
                suggestion: nil
            ))
        }

        // 5. Cloud Sync (WebDAV & iCloud)
        let syncDetailParts: [String] = [
            context.webDAVConfigured
                ? "WebDAV：已配置（\(context.webDAVAutoSync ? "自动同步开" : "手动")）\(context.webDAVLastStatus.isEmpty ? "" : " · \(context.webDAVLastStatus)")"
                : "WebDAV：未配置",
            context.iCloudEnabled
                ? "iCloud：已开启（\(context.iCloudStatusText)）"
                : "iCloud：未开启"
        ]
        if context.iCloudEnabled && !context.iCloudAvailable {
            items.append(DiagnosticHealthCheckItem(
                id: "sync",
                title: "云备份与同步",
                status: .warning,
                summary: "iCloud 不可用（\(context.iCloudStatusText)）",
                detail: syncDetailParts.joined(separator: "\n"),
                suggestion: "若使用自签/未签名 IPA，建议改用 WebDAV 云备份。"
            ))
        } else if !context.webDAVConfigured && !context.iCloudEnabled {
            items.append(DiagnosticHealthCheckItem(
                id: "sync",
                title: "云备份与同步",
                status: .warning,
                summary: "未配置任何云备份",
                detail: syncDetailParts.joined(separator: "\n"),
                suggestion: "建议配置 WebDAV 定期备份书架、书源与划线笔记。"
            ))
        } else {
            items.append(DiagnosticHealthCheckItem(
                id: "sync",
                title: "云备份与同步",
                status: .ok,
                summary: context.webDAVConfigured ? "WebDAV 已就绪" : "iCloud 已连接",
                detail: syncDetailParts.joined(separator: "\n"),
                suggestion: nil
            ))
        }

        // 6. Notifications & Background Updates
        switch notifSettings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            items.append(DiagnosticHealthCheckItem(
                id: "notifications",
                title: "追更通知权限",
                status: .ok,
                summary: "已授权本地通知",
                detail: "后台更新检测与养肥达标提醒可正常推送通知。",
                suggestion: nil
            ))
        case .notDetermined:
            items.append(DiagnosticHealthCheckItem(
                id: "notifications",
                title: "追更通知权限",
                status: .warning,
                summary: "尚未请求通知权限",
                detail: "未授权时将无法在后台收到新章节或养肥达标提醒。",
                suggestion: "可在书架追更或养肥目标设置中开启通知。"
            ))
        case .denied:
            items.append(DiagnosticHealthCheckItem(
                id: "notifications",
                title: "追更通知权限",
                status: .warning,
                summary: "系统通知权限已关闭",
                detail: "你在系统设置中关闭了观页的通知权限。",
                suggestion: "如需追更提醒，请前往 iOS「设置 → 通知 → 观页」开启。"
            ))
        @unknown default:
            break
        }

        // 7. Stability & Crash / Recent Errors
        if AppDiagnosticLog.shared.readLastCrashReport() != nil {
            items.append(DiagnosticHealthCheckItem(
                id: "stability",
                title: "运行稳定性",
                status: .error,
                summary: "存在未处理的崩溃记录",
                detail: "上次运行捕获到未处理异常，且日志中共有 \(context.recentErrorCount) 条错误记录。",
                suggestion: "请点击上方崩溃卡片查看堆栈，或导出诊断报告以便排查。"
            ))
        } else if let abnormal = AppDiagnosticLog.shared.abnormalExitNote {
            items.append(DiagnosticHealthCheckItem(
                id: "stability",
                title: "运行稳定性",
                status: .warning,
                summary: "上次运行可能异常中断",
                detail: abnormal,
                suggestion: "若当时发生闪退，可开启「持续保存详细日志」后复现并导出报告。"
            ))
        } else if context.recentErrorCount >= 10 {
            items.append(DiagnosticHealthCheckItem(
                id: "stability",
                title: "运行稳定性",
                status: .warning,
                summary: "近期日志包含 \(context.recentErrorCount) 条错误",
                detail: "未检测到闪退，但近期错误日志较多，可能与书源解析或网络波动有关。",
                suggestion: "可在下方筛选「错误」级别查看具体报错原因。"
            ))
        } else {
            items.append(DiagnosticHealthCheckItem(
                id: "stability",
                title: "运行稳定性",
                status: .ok,
                summary: "无崩溃记录 · 错误 \(context.recentErrorCount) 条",
                detail: "上次会话退出正常，应用运行平稳。",
                suggestion: nil
            ))
        }

        let errorCount = items.filter { $0.status == .error }.count
        let warnCount = items.filter { $0.status == .warning }.count
        AppDiagnosticLog.shared.info(
            .app,
            String(
                format: "完成环境自检：%d 项异常，%d 项注意 · 内存 %.1f MB · 网络 %@",
                errorCount,
                warnCount,
                snapshot.memoryFootprintMB,
                snapshot.networkSummary
            )
        )

        return (snapshot, items)
    }
}
