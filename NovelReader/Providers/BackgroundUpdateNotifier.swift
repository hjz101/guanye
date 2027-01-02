import BackgroundTasks
import Foundation
import Observation
import SwiftData
import UserNotifications

/// Coordinates `BGAppRefreshTask` silent serial-book update checks and local push notifications.
@Observable
@MainActor
final class BackgroundUpdateNotifier {
    static let shared = BackgroundUpdateNotifier()
    static let taskIdentifier = "com.novelreader.app.updateRadar"

    private enum Keys {
        static let enabled = "bookshelf.backgroundUpdateNotify.enabled"
        static let lastRunAt = "bookshelf.backgroundUpdateNotify.lastRunAt"
        static let lastSummary = "bookshelf.backgroundUpdateNotify.lastSummary"
    }

    private let defaults: UserDefaults
    private var isRegistered = false
    @ObservationIgnored private var activeContainer: ModelContainer?
    private var activeTask: Task<Void, Never>?

    var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Keys.enabled)
            if isEnabled {
                scheduleNextRefresh()
            } else {
                BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskIdentifier)
            }
        }
    }

    private(set) var lastRunAt: Date?
    private(set) var lastSummary: String = ""
    private(set) var notificationPermissionDenied: Bool = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.isEnabled = defaults.object(forKey: Keys.enabled) as? Bool ?? false
        let ts = defaults.double(forKey: Keys.lastRunAt)
        self.lastRunAt = ts > 0 ? Date(timeIntervalSince1970: ts) : nil
        self.lastSummary = defaults.string(forKey: Keys.lastSummary) ?? ""
    }

    private struct UncheckedRefreshTaskBox: @unchecked Sendable {
        let task: BGAppRefreshTask
    }

    /// Registers the background app refresh handler once during app launch.
    func registerHandler(modelContainer: ModelContainer?) {
        activeContainer = modelContainer
        guard !isRegistered else { return }
        isRegistered = true
        Self.registerLaunchHandler(identifier: Self.taskIdentifier) { [weak self] boxed in
            Task { @MainActor [weak self] in
                guard let self, let container = self.activeContainer else {
                    boxed.task.setTaskCompleted(success: false)
                    return
                }
                self.handleBackgroundRefresh(boxed.task, modelContainer: container)
            }
        }
    }

    /// Updates the active SwiftData container after startup recovery without re-registering `BGTaskScheduler`.
    func updateContainer(_ modelContainer: ModelContainer) {
        activeContainer = modelContainer
    }

    /// Runs `BGTaskScheduler.register` in a `nonisolated` context so background-queue wakeup
    /// callbacks never trigger Swift 6 `@MainActor` isolation SIGTRAPs.
    nonisolated private static func registerLaunchHandler(
        identifier: String,
        onLaunch: @escaping @Sendable (UncheckedRefreshTaskBox) -> Void
    ) {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            onLaunch(UncheckedRefreshTaskBox(task: refreshTask))
        }
    }

    nonisolated private static func attachExpirationHandler(
        to task: BGAppRefreshTask,
        onExpire: @escaping @Sendable () -> Void
    ) {
        task.expirationHandler = onExpire
    }

    func setEnabledWithPermissionCheck(_ enabled: Bool) async {
        guard enabled else {
            isEnabled = false
            notificationPermissionDenied = false
            return
        }
        let center = UNUserNotificationCenter.current()
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        notificationPermissionDenied = !granted
        isEnabled = granted
    }

    func scheduleNextRefresh(afterMinutes minutes: Int = 60) {
        guard isEnabled else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.taskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: TimeInterval(max(15, minutes) * 60))
        try? BGTaskScheduler.shared.submit(request)
    }

    /// Pure notification content builder tested directly in unit tests.
    static func composeNotificationContent(
        updatedBooks: [(title: String, addedCount: Int, isFattenReady: Bool, unreadTotal: Int)]
    ) -> (title: String, body: String)? {
        guard !updatedBooks.isEmpty else { return nil }
        let ripeBooks = updatedBooks.filter(\.isFattenReady)
        let totalAdded = updatedBooks.reduce(0) { $0 + max(0, $1.addedCount) }
        guard totalAdded > 0 else { return nil }

        if let firstRipe = ripeBooks.first {
            let title = "养肥池已肥可宰"
            let body = ripeBooks.count == 1
                ? "《\(firstRipe.title)》已攒够 \(firstRipe.unreadTotal) 章（本次新增 \(firstRipe.addedCount) 章），可以开宰啦。"
                : "《\(firstRipe.title)》等 \(ripeBooks.count) 本养肥书籍已达目标章数，快去书架开宰。"
            return (title, body)
        }

        let title = "观页追更提醒"
        let first = updatedBooks[0]
        let body = updatedBooks.count == 1
            ? "《\(first.title)》刚刚更新了 \(first.addedCount) 章。"
            : "《\(first.title)》等 \(updatedBooks.count) 本书共更新 \(totalAdded) 章。"
        return (title, body)
    }

    private func handleBackgroundRefresh(_ task: BGAppRefreshTask, modelContainer: ModelContainer) {
        scheduleNextRefresh()
        activeTask?.cancel()

        Self.attachExpirationHandler(to: task) { [weak self] in
            Task { @MainActor [weak self] in
                self?.activeTask?.cancel()
            }
        }

        activeTask = Task { @MainActor [weak self] in
            guard let self else {
                task.setTaskCompleted(success: false)
                return
            }
            let success = await self.performSilentUpdateCheck(modelContainer: modelContainer)
            task.setTaskCompleted(success: success)
        }
    }

    func performSilentUpdateCheck(
        modelContainer: ModelContainer,
        chapterFetcher: (@MainActor (Book, BookDescriptor, [String: LegadoBookSource], CustomAPISettingsSnapshot) async -> [ChapterMeta]?)? = nil,
        saveContext: (@MainActor (ModelContext) throws -> Void)? = nil,
        notificationSender: (@MainActor (String, String) async -> Void)? = nil
    ) async -> Bool {
        guard !BookshelfUpdateRadar.shared.isRunning else { return true }
        let context = modelContainer.mainContext
        let allBooks = (try? context.fetch(FetchDescriptor<Book>())) ?? []
        let candidates = allBooks
            .filter {
                $0.isInBookshelf
                    && !PrivateBookshelfStore.shared.isPrivate($0.id)
                    && !$0.autoUpdateDisabled
                    && ($0.sourceType.isLegadoBacked || $0.sourceType == .customAPI)
                    && $0.readingStatus != .finished
            }
            .sorted { lhs, rhs in
                if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
                if (lhs.readingStatus == .fattening) != (rhs.readingStatus == .fattening) {
                    return lhs.readingStatus == .fattening
                }
                return lhs.lastReadAt > rhs.lastReadAt
            }
            .prefix(8)

        guard !candidates.isEmpty else { return true }

        let allSources = (try? context.fetch(FetchDescriptor<BookSourceRecord>())) ?? []
        let sourceLookup: [String: LegadoBookSource] = Dictionary(
            allSources.compactMap { rec in
                rec.parsedSource.map { (rec.sourceURL, $0) }
            },
            uniquingKeysWith: { first, _ in first }
        )
        let apiConfig = CustomAPIConfigStore().snapshot

        var updatedResults: [(title: String, addedCount: Int, isFattenReady: Bool, unreadTotal: Int)] = []

        for book in candidates {
            if Task.isCancelled { break }
            let descriptor = BookDescriptor(book: book)
            let fetchedChapters: [ChapterMeta]?
            if let chapterFetcher {
                fetchedChapters = await chapterFetcher(book, descriptor, sourceLookup, apiConfig)
            } else {
                switch book.sourceType {
                case .customAPI:
                    fetchedChapters = try? await CustomAPIProvider(config: apiConfig).fetchChapters(for: descriptor)
                case .legadoSource, .legadoAudio, .legadoManga, .legadoVideo:
                    if let src = sourceLookup[book.sourceIdentifier] {
                        fetchedChapters = try? await LegadoProvider(source: src).fetchChapters(for: descriptor)
                    } else {
                        fetchedChapters = nil
                    }
                default:
                    fetchedChapters = nil
                }
            }

            guard let fetchedChapters, !fetchedChapters.isEmpty else { continue }
            let added = book.mergeOnlineDirectory(fetchedChapters, in: context, discoveredAt: .now)
            if added > 0 {
                updatedResults.append((
                    title: book.title,
                    addedCount: added,
                    isFattenReady: book.isFattenGoalReached,
                    unreadTotal: book.unreadUpdateCount
                ))
            }
        }

        do {
            if let saveContext {
                try saveContext(context)
            } else {
                try context.save()
            }
        } catch {
            context.rollback()
            return false
        }

        let now = Date.now
        lastRunAt = now
        defaults.set(now.timeIntervalSince1970, forKey: Keys.lastRunAt)

        if let rawNotification = Self.composeNotificationContent(updatedBooks: updatedResults) {
            let privacyLockActive = defaults.bool(forKey: "security.appLockEnabled")
            let totalAdded = updatedResults.reduce(0) { $0 + $1.addedCount }
            let notificationTitle = privacyLockActive ? "观页书架更新提醒" : rawNotification.title
            let notificationBody = privacyLockActive ? "书架有 \(totalAdded) 章新内容可阅读" : rawNotification.body
            lastSummary = notificationBody
            defaults.set(notificationBody, forKey: Keys.lastSummary)
            if let notificationSender {
                await notificationSender(notificationTitle, notificationBody)
            } else {
                let content = UNMutableNotificationContent()
                content.title = notificationTitle
                content.body = notificationBody
                content.sound = .default
                let request = UNNotificationRequest(
                    identifier: "guanye.update.\(UUID().uuidString)",
                    content: content,
                    trigger: nil
                )
                try? await UNUserNotificationCenter.current().add(request)
            }
        } else {
            lastSummary = "后台检查完成，暂无新章"
            defaults.set(lastSummary, forKey: Keys.lastSummary)
        }

        return !Task.isCancelled
    }
}
