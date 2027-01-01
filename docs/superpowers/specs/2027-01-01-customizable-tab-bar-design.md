# 底栏（Tab 栏）栏目自定义显示与关闭设计说明

- **日期**：2027-01-01
- **规模评估**：小型改动（A small change）
- **关联模块**：`MainTabView`、`ReaderSettingsStore`、`WebDAVBackupModels`、`ThemeTabAndIconsView`、`SettingsBentoDashboardView`、`ThemeStudioBentoSections`

---

## 1. 背景与目标（Intent & Why）

当前观页底栏采用 `5+1` 液态玻璃架构：左侧胶囊固定包含 **书架、发现、伴读、手账、设置** 5 个主栏目，右侧独立悬浮 **搜索** 液态玻璃圆球（iPad 左侧导航栏同步此结构）。不同读者的日常使用习惯差异较大（例如纯本地导入读者不常用「发现」，或极简读者不使用「伴读 / 手账」），希望能够按需关闭不常用的中间栏目，让底栏从 `5+1` 自由收缩为 `4+1`、`3+1` 乃至极简 `2+1`，同时保证核心阅读、设置与全局搜索入口永远不会因误触而丢失。

## 2. 目标、非目标与红线（Goals, Non-Goals & Anti-Goals）

- **目标（Goals）**：
  - 支持对 **发现（`discover`）**、**伴读（`aiCompanion`）**、**手账（`journal`）** 三个可选栏目分别独立开启或关闭，开启项保持原有固定顺序：`书架 -> [发现] -> [伴读] -> [手账] -> 设置`。
  - 永久锁定 **书架（`bookshelf`）**、**设置（`settings`）** 以及最右侧独立 **搜索（`search`）** 按键为常驻项，不可关闭。
  - iPhone 底部悬浮胶囊（`FloatingMorphTabDock`）、iPad 左侧边栏（`IPadLeftNavigationSidebar`）、主题页底栏实时预览（`ThemeTabAndIconsView`）及 WebDAV 偏好备份（`SyncedPreferences`）保持一致同步。
- **非目标（Non-Goals）**：
  - 不引入拖拽排序（固定相对顺序心智成本最低，且无多端排序合并冲突）。
  - 不支持隐藏最右侧独立「搜索」浮球，也不新增新的底栏一级栏目。
- **反目标 / 失败红线（Anti-Goals）**：
  - 已关闭的栏目绝不能残留在 `visitedTabs` 内存树中，也不能通过快捷键（`⌘1..⌘5`）或外部 `.widget` 文件导入切入隐藏态产生“幽灵选中页”。
  - 关闭底栏入口后，不能导致用户彻底失去在二级设置页中临时访问该功能的能力，且二级兜底入口严禁产生嵌套 `NavigationStack`。
  - 严禁违反 `AGENTS.md` 视觉规范（零硬编码颜色、全部取自 `AppSkinPalette`、维持「浅一级、深二级」、所有可点热区 `>= 44×44pt`、兼容浅色/深色/自定义双模壁纸、满足 `SwiftUIStackSafetyTests` 泛型嵌套深度 `<= 35`）。

## 3. 候选方案与选型结论（Approaches）

| 方案 | 核心思路 | 权衡取舍 | 结论 |
| --- | --- | --- | --- |
| **方案 A（已选）** | **核心常驻 + 可选开关（固定顺序）**：锁定「书架、设置、右侧搜索」，开放「发现、伴读、手账」独立开关（`2+1` ~ `5+1`）。 | 代码改动最小、零锁死风险、无拖拽排序状态与同步冲突；完美复用现有 `FloatingMorphTabDock` 自适应宽度算法。 | **用户选定**（明确要求最右侧搜索按键也不可关闭） |
| 方案 B | **开关 + 自由拖拽重排**：在方案 A 基础上增加顺序数组与拖动排序面板。 | 仅 2~5 个主栏目排序收益极低，但需额外维护顺序持久化、动画索引映射与 WebDAV 合并校验。 | 不采用 |
| 方案 C | **预设档位切换**：仅提供「全功能 5+1 / 经典 4+1 / 极简 2+1」单选档位。 | 无法表达「只保留书架 + 伴读 + 设置 + 搜索」等自由组合。 | 不采用 |

## 4. 用户已拍板的规格（User Decisions）

1. 采用 **方案 A**：保持栏目固定相对顺序，不做拖拽重排。
2. **书架**、**设置** 与最右侧 **搜索** 按键三者均为常驻锁定，不可关闭。
3. **发现**、**伴读**、**手账** 三项支持各自独立开启或关闭（默认全部开启，即 `5+1`，老用户升级后默认保持现有展示不变）。

## 5. 实现方细化决策（Builder's Calls）

以下工程与交互细节由实现方按现有架构补齐，供审阅确认：

1. **持久化与 WebDAV 备份兼容（`ReaderSettingsStore` & `WebDAVBackupModels`）**：
   - 在 `ReaderSettingsStore` 新增 `hiddenOptionalTabRawValues: Set<String>`（`UserDefaults` 键 `"app.tabBar.hiddenOptionalTabs"`），白名单仅限 `{"discover", "aiCompanion", "journal"}`（非法或常驻值一律过滤忽略），默认空集合 `[]`（即全部显示）。
   - 在 `SyncedPreferences` 增加可选字段 `hiddenOptionalTabs: [String]?` 并接入 `WebDAVSyncService+SnapshotSync.swift` 与 `reloadExternalPreferences()`，新旧备份双向兼容。
   - `MainTabView.RootTab.primaryTabs(hiddenOptionalTabs:)` 固定按 `[.bookshelf] + [.discover, .aiCompanion, .journal].filter { !hidden.contains($0.rawValue) } + [.settings]` 生成，确保首尾常驻且长度恒为 `2...5`。
2. **配置界面位置与实时预览（遵守「浅一级、深二级」）**：
   - 不在任何一级页面堆叠开关。主配置卡片置于 **`设置 -> 外观与主题 -> 图标与动效 -> Tab 栏与全站图标`**（`ThemeTabAndIconsView`）顶部实时预览卡片正下方：
     - 将 `liveDockPreviewCard` 改为真实读取当前可见的 `primaryTabs` + 右侧常驻搜索球（所见即所得，同时修复原先硬编码 4 项漏掉「伴读」的问题）。
     - 新增「底栏栏目显示」分组卡片：列出 `书架（常驻）`、`发现（开关）`、`伴读（开关）`、`手账（开关）`、`设置（常驻）`、`右侧搜索按钮（常驻）`，每行最小高度 `>= 44pt`，存在隐藏项时提供「恢复默认（5+1）」快捷按钮；并将 `ThemeStudioIconsMotionHubView` 副标题从硬编码 `"4+1"` 更新为动态 `"\(count)+1"`。
   - 在 **`设置 -> 阅读与排版`**（`SettingsReadingAndLayoutHubView`）新增一张 `AnyView(...)` 包装的二级快捷入口卡片 **「底栏栏目与图标」**（副标题显示 `"当前 \(count)+1 项显示中"`），方便用户从排版/布局入口两步直达同一配置页。
3. **关闭后的二级兜底访问（零嵌套 `NavigationStack`）**：
   - **手账**（`ReadingStatsView`）：现有「书架右上角统计按钮」与「`设置 -> 听书与 AI 伴读 -> 阅读手账统计`」已具备完整二级入口，无需重复添加。
   - **发现**（`DiscoverView` 自带内部 `NavigationStack`）：当底栏关闭「发现」时，在 **`设置 -> 书源与书库`**（`SettingsSourcesHubView`）展示「打开在线发现广场」卡片，通过 `.sheet`（带顶部关闭栏/下拉手势）模态弹出，规避嵌套 `NavigationStack`。
   - **伴读**（`AICompanionHubView` 自带内部 `NavigationStack(path:)`）：当底栏关闭「伴读」时，在 **`设置 -> 听书与 AI 伴读`**（`SettingsAudioAndCompanionHubView`）展示「打开 AI 伴读档案」卡片，同样通过 `.sheet` 模态弹出。
4. **生命周期、内存释放与路由安全（`MainTabView`）**：
   - 监听可见 `primaryTabs` 变化：一旦某个可选栏目被关闭，立即将其从 `visitedTabs` 移除以释放驻留视图内存；若 `selectedTab` 或 `lastPrimaryTab` 恰好是该被关闭栏目（且非 `.search`），自动回退至 `.bookshelf`。
   - 修正 `globalKeyboardShortcuts(primaryTabs:)`：`⌘1 ~ ⌘N` 严格按当前可见 `primaryTabs` 顺序绑定（不再硬编码 `⌘1..⌘5`），`⌘F` 继续固定打开常驻 `.search`。
   - 修正外部 `.widget` 小组件导入回调（`commitIncomingFile`）：仅当 `.journal` 当前在底栏开启时才自动切至 `.journal`，否则保持当前可见页并由顶部导入反馈横幅提示成功。
