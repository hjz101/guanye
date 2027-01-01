# 底栏（Tab 栏）栏目自定义显示与关闭 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 支持用户独立开启或关闭底栏「发现、伴读、手账」三个可选栏目（保持固定顺序，动态伸缩 `2+1` ~ `5+1`），同时永久锁定「书架、设置」与最右侧「搜索」按键常驻不可关闭。

**Architecture:** 在 `MainTabView.RootTab` 定义常驻与可选栏目白名单及确定性 `primaryTabs(hiddenOptionalTabs:)` 生成器；在 `ReaderSettingsStore`（键 `"app.tabBar.hiddenOptionalTabs"`）与 WebDAV / 本地时光机备份 DTO 中持久化隐藏集合；在 `MainTabView` 统一收束 `visitedTabs` 内存释放、焦点回退、键盘快捷键与外部 `.widget` 导入守卫；在二级页 `ThemeTabAndIconsView` 提供所见即所得实时预览与开关卡片，并在对应二级 Hub 页用 `.sheet` 提供隐藏后的无嵌套栈兜底入口。

**Tech Stack:** Swift 6, SwiftUI (iOS 26/27 Liquid Glass), Observation (`@Observable`), `UserDefaults`, `Codable` WebDAV/TimeMachine Backup DTOs, XCTest & Swift Testing.

**Spec:** `docs/superpowers/specs/2027-01-01-customizable-tab-bar-design.md`

## Global Constraints

- 永久常驻项（不可关闭）：`bookshelf`（书架）、`settings`（设置）、最右侧独立 `search`（搜索）。
- 可选开关项（默认全开 `5+1`，固定相对顺序）：`discover`（发现）、`aiCompanion`（伴读）、`journal`（手账）。
- 视觉红线（`AGENTS.md`）：禁止硬编码颜色，所有色彩取自 `AppSkinPalette`；液态玻璃统一通过 `LiquidGlassSurface.swift`；维持「浅一级、深二级」；所有可点热区 `>= 44×44pt`；浅色/深色/自定义壁纸对比度正常。
- 栈安全红线（`SwiftUIStackSafetyTests`）：所有主视图 `MemoryLayout<Body>.size < 8192` 且泛型嵌套深度 `<= 35`；新增 Bento / 二级分区使用 `AnyView(...)` 阻断深层泛型树。
- 导航栈红线：`DiscoverView` 与 `AICompanionHubView` 内部自带 `NavigationStack`，二级页兜底入口必须使用 `.sheet` 模态弹出，严禁 `NavigationLink` push 嵌套。
- 编译器安全红线：在 Xcode 26.6 下严禁在泛型类或 `CheckedContinuation` 周围使用 `NSLock.withLock`。

## Review Focus

1. 脏数据或篡改备份中包含 `"bookshelf"`、`"settings"`、`"search"` 或未知字符串时：白名单清洗必须将其剔除，绝不允许常驻栏目被隐藏（由 Task 1 单元测试覆盖）。
2. 旧版 WebDAV / 本地备份 JSON 不含 `hiddenOptionalTabs` 字段（解码为 `nil`） vs 显式恢复为空数组 `[]`：`nil` 保持兼容不报错，显式 `[]` 能正确将已隐藏栏目恢复为全开 `5+1`（由 Task 1 备份往返测试覆盖）。
3. 用户当前停留在 `.search`（且进入搜索前的 `lastPrimaryTab` 为刚被外部同步关闭的 `.discover`）：`selectedTab` 应继续保持 `.search` 不闪退/不乱跳，同时 `lastPrimaryTab` 回退至 `.bookshelf` 且 `.discover` 从 `visitedTabs` 卸载（由 Task 2 状态收敛测试覆盖）。
4. `ThemeTabAndIconsView` 实时预览先点选第 5 个图标再连续关闭 3 个可选栏目：预览选中索引自动收敛在合法范围内，不出现越界或取模异常（由 Task 3 预览索引收敛逻辑保证）。
5. 二级 Hub 页与 `ThemeTabAndIconsView` 新增卡片与 `.sheet` 修饰符后：`Body` 体积与泛型深度不能突破 `SwiftUIStackSafetyTests` 阈值（由 Task 3 `AnyView` 屏障与 CI `SwiftUIStackSafetyTests` 验证）。

---

### Task 1: 底栏可见性模型、持久化存储与备份同步

**Files:**
- Modify: `NovelReader/App/MainTabView.swift:142-188`
- Modify: `NovelReader/App/ReaderSettingsStore.swift:55-62,410-415,570-580`
- Modify: `NovelReader/App/ReaderSettingsStore+TypographyAndProfiles.swift:8-125`
- Modify: `NovelReader/Providers/WebDAVBackupModels.swift:475-483`
- Modify: `NovelReader/Providers/WebDAVExtendedBackup.swift:6-57`
- Modify: `NovelReader/Providers/WebDAVSyncService+SnapshotSync.swift:140-150,603-616`
- Test: `NovelReaderTests/SevenFeaturesRegressionTests.swift:11-32`
- Test: `NovelReaderTests/WebDAVBackupTests.swift:647-694`

**Interfaces:**
- Produces:
  - `MainTabView.RootTab.optionalToggleableTabs: [MainTabView.RootTab]` (`[.discover, .aiCompanion, .journal]`)
  - `MainTabView.RootTab.isCustomizableVisibility: Bool`
  - `MainTabView.RootTab.sanitizedHiddenOptionalRawValues<S: Sequence>(_ rawValues: S) -> Set<String> where S.Element == String`
  - `MainTabView.RootTab.primaryTabs(hiddenOptionalTabs: Set<String> = []) -> [MainTabView.RootTab]`
  - `ReaderSettingsStore.Keys.hiddenOptionalTabs` (`"app.tabBar.hiddenOptionalTabs"`)
  - `ReaderSettingsStore.hiddenOptionalTabRawValues: Set<String>`
  - `ReaderSettingsStore.visiblePrimaryTabs: [MainTabView.RootTab]`
  - `ReaderSettingsStore.isTabVisibleInDock(_ tab: MainTabView.RootTab) -> Bool`
  - `ReaderSettingsStore.setTabVisibleInDock(_ isVisible: Bool, for tab: MainTabView.RootTab)`
  - `ReaderSettingsStore.resetOptionalTabsVisibility()`
  - `AppPreferencesBackupDTO.hiddenOptionalTabs: [String]?`
  - `ReaderSettingsBackupDTO.hiddenOptionalTabs: [String]?`

- [ ] **Step 1: 在 `NovelReaderTests/SevenFeaturesRegressionTests.swift` 与 `NovelReaderTests/WebDAVBackupTests.swift` 编写可见性白名单、持久化与云备份往返测试**

更新 `testTabDockStructureToggleAndScrollCollapse()` 并新增 `testCustomizableTabBarPinningPersistenceAndBackupSync()`，断言：
1. 默认 `store.visiblePrimaryTabs == [.bookshelf, .discover, .aiCompanion, .journal, .settings]`，且 `store.isTabVisibleInDock(.search) == true`。
2. 依次关闭 `.aiCompanion`、`.discover`、`.journal` 后，`visiblePrimaryTabs` 精确变为 `[.bookshelf, .discover, .journal, .settings]` -> `[.bookshelf, .journal, .settings]` -> `[.bookshelf, .settings]`；重新开启 `.aiCompanion` 与 `.discover` 后顺序仍为 `[.bookshelf, .discover, .aiCompanion, .settings]`。
3. 对 `.bookshelf`、`.settings`、`.search` 调用 `setTabVisibleInDock(false, for:)` 以及向 `UserDefaults` 写入 `["bookshelf", "settings", "search", "bogus", "journal"]` 后，仅 `"journal"` 被隐藏，三个常驻项始终可见。
4. `ReaderSettingsStore.exportBackupSnapshot` / `applyBackupSnapshot` + `reloadSyncedPreferencesFromDefaults()` 以及 `WebDAVSyncService.buildPayload` / `mergeRestore` 完整保留 `hiddenOptionalTabs`（含恢复为空数组 `[]` 及解码无此字段的旧版 JSON）。

- [ ] **Step 2: 在 `MainTabView.RootTab`、`ReaderSettingsStore` 及两个备份 DTO 中实现上述接口**

- `MainTabView.RootTab`：白名单集合固定为 `Set(["discover", "aiCompanion", "journal"])`；`primaryTabs(hiddenOptionalTabs:)` 始终以 `.bookshelf` 开头、`.settings` 结尾。
- `ReaderSettingsStore`：`hiddenOptionalTabRawValues` 在 `init`、`didSet`、`reloadSyncedPreferencesFromDefaults()` 中统一经 `MainTabView.RootTab.sanitizedHiddenOptionalRawValues` 清洗，并以排序数组 `Array(sanitized).sorted()` 写入 `Keys.hiddenOptionalTabs`；顺带修正 `reloadSyncedPreferencesFromDefaults()` 中 `tabBarFourPlusOneEnabled` 默认回退值与 `init` 一致为 `true`。
- `AppPreferencesBackupDTO` & `ReaderSettingsBackupDTO`：新增默认值为 `nil` 的可选字段 `var hiddenOptionalTabs: [String]? = nil`，在导出时写入 `Array(sanitized).sorted()`，在恢复时若字段非 `nil` 则写回 `"app.tabBar.hiddenOptionalTabs"` 并触发 `ReaderSettingsStore.didRestoreExternalPreferences`。

---

### Task 2: `MainTabView` 动态挂载、`visitedTabs` 内存卸载、快捷键与外部导入路由保护

**Files:**
- Modify: `NovelReader/App/MainTabView.swift:760-915,1167-1183,1448-1470`
- Test: `NovelReaderTests/SevenFeaturesRegressionTests.swift`

**Interfaces:**
- Consumes: Task 1 的 `ReaderSettingsStore.visiblePrimaryTabs`、`isTabVisibleInDock(_:)`、`hiddenOptionalTabRawValues`
- Produces:
  - `MainTabView.reconcileTabStateOnVisibilityChange(selectedTab: RootTab, lastPrimaryTab: RootTab, visitedTabs: Set<RootTab>, visiblePrimaryTabs: [RootTab]) -> (selectedTab: RootTab, lastPrimaryTab: RootTab, visitedTabs: Set<RootTab>)`

- [ ] **Step 1: 在 `NovelReaderTests/SevenFeaturesRegressionTests.swift` 编写 `reconcileTabStateOnVisibilityChange` 状态收敛测试**

新增 `testReconcileTabStateEvictsHiddenTabsAndPreservesPinnedSearch()`，覆盖：
1. 当前 `selectedTab == .aiCompanion`、`visitedTabs == [.bookshelf, .discover, .aiCompanion, .search]`，当 `visiblePrimaryTabs` 变为 `[.bookshelf, .discover, .settings]` 时：返回 `selectedTab == .bookshelf`、`lastPrimaryTab == .bookshelf`、`visitedTabs == [.bookshelf, .discover, .search]`（`.aiCompanion` 被立即卸载）。
2. 当前 `selectedTab == .search`、`lastPrimaryTab == .discover`、`visitedTabs == [.bookshelf, .discover, .search]`，当 `.discover` 被隐藏后：返回 `selectedTab == .search`（不打断正在进行的搜索）、`lastPrimaryTab == .bookshelf`、`visitedTabs == [.bookshelf, .search]`。
3. 三个可选栏目全部关闭为 `[.bookshelf, .settings]` 时：任意被隐藏焦点均收敛至 `.bookshelf`。

- [ ] **Step 2: 在 `NovelReader/App/MainTabView.swift` 接入动态栏目、状态收敛、动态快捷键与 `.widget` 导入守卫**

1. 实现 `nonisolated static func reconcileTabStateOnVisibilityChange(...)`。
2. 在 `selectTab(_ newTab: RootTab)` 入口守卫：若 `newTab != .search && !settings.isTabVisibleInDock(newTab)`，重定向到 `.bookshelf`。
3. 在 `mountedTabsStage` 中将 `let primaryTabs = settings.visiblePrimaryTabs` 传给 `IPadLeftNavigationSidebar`、`FloatingMorphTabDock` 与 `globalKeyboardShortcuts(primaryTabs:)`；对 `.discover`、`.aiCompanion`、`.journal` 的 `tabRootPage` 仅在 `primaryTabs.contains(...)` 时挂载，并监听 `.onChange(of: settings.hiddenOptionalTabRawValues)` 立即执行 `reconcileTabStateOnVisibilityChange`。
4. 将 `globalKeyboardShortcuts(primaryTabs:)` 改为 `ForEach(Array(primaryTabs.enumerated()), id: \.element)` 动态绑定 `⌘1 ~ ⌘N`（`KeyEquivalent(Character("\(index + 1)"))`），保留 `⌘F` 绑定常驻 `.search`。
5. 在 `commitIncomingFile` 中改为：导入书籍时 `selectTab(.bookshelf)`；导入 `.widget` 时仅当 `settings.isTabVisibleInDock(.journal)` 为真才调用 `selectTab(.journal)`。

---

### Task 3: 二级设置配置面板、实时预览联动与无嵌套栈兜底入口

**Files:**
- Modify: `NovelReader/Views/Settings/ThemeSubpages/ThemeTabAndIconsView.swift`
- Modify: `NovelReader/Views/Settings/ThemeStudioBentoSections.swift:566-612`
- Modify: `NovelReader/Views/Settings/SettingsBentoDashboardView.swift:707-777,862-1024`

**Interfaces:**
- Consumes: Task 1 的 `ReaderSettingsStore` 可见性读写接口

- [ ] **Step 1: 升级 `ThemeTabAndIconsView` 实时预览与「底栏栏目显示」配置卡片**

1. `dockPreviewSlots` 改为 `settings.visiblePrimaryTabs.map { ($0.iconSlot, $0.title) }`；安全计算 `let safeCount = max(1, dockPreviewSlots.count)` 并在 `.onChange(of: dockPreviewSlots.count)` 中将 `previewSelectedIndex` 钳制在 `0..<(safeCount)`。
2. 在 `liveDockPreviewCard` 与 `iconSlotsGridCard` 之间插入 `AnyView(tabVisibilityConfigCard)`：
   - 顶部标题 `"底栏栏目显示"` + 当前状态 `"\(settings.visiblePrimaryTabs.count)+1 显示中"`，当 `!settings.hiddenOptionalTabRawValues.isEmpty` 时右侧提供 `"恢复默认"` 按钮（热区 `>= 44×44pt`）。
   - 按顺序展示 6 行：`书架（常驻）`、`发现（Toggle）`、`伴读（Toggle）`、`手账（Toggle）`、`设置（常驻）`、`右侧搜索按钮（常驻）`；每行 `minHeight: 44`，全部色彩来自 `palette`（`palette.inkPrimary`、`palette.inkSecondary`、`palette.inkMuted`、`palette.accent`、`palette.cardBorder`）。
3. 在 `ThemeStudioIconsMotionHubView`（`ThemeStudioBentoSections.swift`）注入 `@Environment(ReaderSettingsStore.self) private var settings`，将副标题中的 `"4+1"` 动态更新为 `"\(settings.visiblePrimaryTabs.count)+1"`。

- [ ] **Step 2: 在 `SettingsBentoDashboardView.swift` 补充排版页直达入口及「发现 / 伴读」隐藏时的 `.sheet` 兜底卡片**

1. `SettingsReadingAndLayoutHubView`：新增 `AnyView(...)` 包装的 `NavigationLink { ThemeTabAndIconsView() }` 卡片（标题 `"底栏栏目与图标"`，副标题 `"当前 \(settings.visiblePrimaryTabs.count)+1 显示 · 自定义栏目开关与图标"`，槽位 `.themeTabIcons`，釉色 `.parchmentAmber`）。
2. 新增轻量模态包装视图 `ModalHiddenTabFallbackSheet<Content: View>: View`：使用 `.safeAreaInset(edge: .top, spacing: 0)` 提供极简顶部栏（标题 + 右上角 `44×44pt` `LiquidGlassIconOrb` 关闭按钮），内部直接承载自带 `NavigationStack` 的根视图，零嵌套 `NavigationStack`。
3. `SettingsSourcesHubView`：注入 `@Environment(ReaderSettingsStore.self) private var settings` 与 `@State private var showDiscoverSheet = false`；当 `!settings.isTabVisibleInDock(.discover)` 时渲染 `AnyView(...)` 包装的「打开在线发现广场」卡片（槽位 `.tabDiscover`，釉色 `.celadonJade`），点击以 `.sheet(isPresented: $showDiscoverSheet)` 打开 `ModalHiddenTabFallbackSheet(title: "发现", palette: palette) { DiscoverView() }`。
4. `SettingsAudioAndCompanionHubView`：注入 `@Environment(ReaderSettingsStore.self) private var settings` 与 `@State private var showAICompanionSheet = false`；当 `!settings.isTabVisibleInDock(.aiCompanion)` 时渲染 `AnyView(...)` 包装的「打开 AI 伴读档案」卡片（槽位 `.tabAICompanion`，釉色 `.twilightIndigo`），点击以 `.sheet(isPresented: $showAICompanionSheet)` 打开 `ModalHiddenTabFallbackSheet(title: "AI 伴读", palette: palette) { AICompanionHubView() }`。

---

### Task 4: 全分支静态红线检查、独立代码审查与 GitHub Actions `macos-26` 构建测试闭环

**Files:**
- Verify: All modified files in `NovelReader/` and `NovelReaderTests/`

- [ ] **Step 1: 本地红线扫描与独立 Subagent 代码审查**

1. 用 `rg` 检查本次修改的视图文件零硬编码颜色（无 `Color.white`、`Color.black`、`Color(red:`、`UIColor.` 硬编码字面量）、无泛型 `NSLock.withLock`、新增 Bento 分区均带 `AnyView` 栈屏障。
2. 派发独立 `self` 审查 subagent 对照 Spec 与 `AGENTS.md` 进行全量 diff 审查，修复任何 Critical / Important 问题。

- [ ] **Step 2: 提交并在 GitHub Actions `macos-26` 运行 `Verify` 验证编译与测试通过**

1. 创建逻辑清晰的 Git commit 并推送至远端触发 `Verify` 工作流。
2. 确认 `SevenFeaturesRegressionTests`、`WebDAVBackupTests`、`SwiftUIStackSafetyTests` 在 Xcode 26.6 / iOS 26 Simulator 下编译与测试通过后向用户汇报闭环结果。
