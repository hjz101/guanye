# 观页（Guanye）阅读手帐小组件 AI 生成与创作文档

> 严格对照观页源码编写：`JournalWidgetDefinition`（Schema v1）、`JournalWidgetStore`、`JournalDeclarativeBlock` 与离线沙盒渲染器。
> 生成后的 `.guanyewidget.json`（或 `.json`）可直接上传至观页主题广场「手帐小组件」分类，并在观页 App 内一键添加到「阅读手帐」看板。
> **提示**：请单独发布手帐小组件，不要将其打包进 `.qtheme` 主题包（客户端导入主题包时会忽略 `widgets/` 目录）。

---

## 一、一键复制给 AI 的提示词

````markdown
你是「观页（Guanye）」iOS 27 液态玻璃阅读器的阅读手帐小组件设计师。
请根据我指定的风格与用途，为我生成 **1 个完整合法、可直接导入的 `.guanyewidget.json` 手帐小组件文件**。

【我的小组件需求】
[在这里写你的风格与用途，例如：书房登机牌风格，展示今日阅读分钟、目标进度条、当前在读书名与连续打卡天数，支持中卡 2×1，浅深双模透明玻璃适配]

【硬性规范与源码约束】
1. **双引擎二选一**：
   - `"engine": "html"`（推荐个性化排版）：离线 HTML + CSS 模板，禁用外网与 JS，安全渲染在透明液态玻璃卡片上；
   - `"engine": "declarative"`（推荐零开销原生卡片）：使用原生 SwiftUI 积木 `blocks` 组合。
2. **支持尺寸（`supportedSizes` / `defaultSize`）**：
   - `"small"`（1×1 半宽正方形，高约 `168pt`）
   - `"medium"`（2×1 通栏中卡，高约 `164pt`）
   - `"large"`（2×2 通栏大卡，高约 `316pt`）
3. **可用实时数据变量（HTML 与文本积木通用）**：
   - `{{todayMinutes}}` 今日阅读分钟 · `{{goalMinutes}}` 每日目标分钟 · `{{goalProgress}}` 目标完成率 (0-100)
   - `{{streakDays}}` 当前连续打卡天数 · `{{longestStreakDays}}` 最长连续天数
   - `{{totalMinutes}}` / `{{totalHours}}` 累计时长 · `{{weekTotalMinutes}}` 近 7 日总分钟
   - `{{booksCount}}` 书架藏书数 · `{{notesCount}}` 摘录笔记数
   - `{{recentBookTitle}}` 最近在读书名 · `{{latestQuote}}` 最新书摘金句
   - `{{topMediaLabel}}` / `{{topMediaPercent}}` 主力阅读类型与占比
   - `{{todayDate}}` / `{{monthLabel}}` 当前日期与月份
   - **HTML 专属预渲染图形**：`{{progressRingSVG}}`（进度环）、`{{weekSparklineSVG}}`（七日柱图）、`{{miniHeatmapHTML}}`（迷你热力格）
4. **自动注入的日夜 CSS 变量（HTML 引擎）**：
   - 必须优先使用 `var(--accent)`、`var(--ink)`、`var(--ink-secondary)`、`var(--border)`、`var(--ring-track)`、`var(--bar-muted)`，保证浅色 / 深色与任意主题皮肤下自然融合，不写死刺眼纯黑/纯白背景。
   - 外层容器建议设 `height: 100%; box-sizing: border-box;` 防止溢出裁切；严禁 `<script>`、外链字体与外链图片（装饰插画请用内联 SVG 或 Base64 透明 PNG）。
5. **必须包含的顶层 JSON 字段**：
   `schemaVersion` (`1`)、`id`（唯一英文标识如 `widget.custom.xxx`）、`name`、`author`、`version`、`summary`、`engine`、`supportedSizes`、`defaultSize`、`useLiquidGlass` (`true`)，以及对应的 `htmlTemplate` + `cssTemplate`（或 `blocks`）。

请只输出一个合法的 JSON 代码块（无注释、无尾逗号）。
````

---

## 二、原生积木引擎（`declarative`）可用块与指标枚举

当 `"engine": "declarative"` 时，在 `blocks` 数组中按顺序组合以下积木（每项含 `id`、`kind`，以及可选 `field` / `title` / `subtitle` / `text` / `icon`）：

- **积木 `kind`**：`metric`（数据指标）、`progressRing`（目标进度环）、`progressBar`（目标进度条）、`sparkline`（近七日柱图）、`miniHeatmap`（迷你热力格）、`bookCovers`（最近书封）、`quote`（书房金句）、`text`（自定义文本，支持 `{{...}}` 变量）
- **指标 `field`**：`todayMinutes`、`goalMinutes`、`goalProgress`、`streakDays`、`longestStreakDays`、`totalMinutes`、`totalHours`、`weekTotalMinutes`、`booksCount`、`notesCount`、`recentBookTitle`、`latestQuote`、`topMediaLabel`、`topMediaPercent`

---

## 三、完整可上传示例（`.guanyewidget.json`）

### 示例 A：HTML/CSS 杂志日签小组件（支持小 / 中 / 大三种尺寸）

```json
{
  "schemaVersion": 1,
  "id": "widget.custom.editorial-daily-pass",
  "name": "书房登机牌日签",
  "author": "观页创作者",
  "version": "1.0",
  "summary": "离线 HTML+CSS 范例：展示今日阅读时长、连续打卡、最新在读书目与目标进度条。",
  "engine": "html",
  "supportedSizes": ["medium", "large"],
  "defaultSize": "medium",
  "useLiquidGlass": true,
  "blocks": [],
  "htmlTemplate": "<div class=\"ticket\"><div class=\"ticket-head\"><span class=\"tag\">GUANYE PASS · {{monthLabel}}</span><span class=\"date\">{{todayDate}}</span></div><div class=\"ticket-main\"><div class=\"big-num\">{{todayMinutes}}<small>min</small></div><div class=\"meta\"><div class=\"book\">在读 · {{recentBookTitle}}</div><div class=\"sub\">连续 {{streakDays}} 天 · 累计 {{totalHours}} 小时 · 目标 {{goalProgress}}%</div></div></div><div class=\"bar-track\"><div class=\"bar-fill\" style=\"width: {{goalProgress}}%\"></div></div></div>",
  "cssTemplate": ".ticket { height: 100%; box-sizing: border-box; padding: 14px 16px; display: flex; flex-direction: column; justify-content: space-between; color: var(--ink); font-family: -apple-system, 'PingFang SC', sans-serif; }\n.ticket-head { display: flex; justify-content: space-between; align-items: center; font-size: 10px; letter-spacing: 0.08em; color: var(--ink-secondary); border-bottom: 1px dashed var(--border); padding-bottom: 8px; }\n.tag { font-weight: 700; color: var(--accent); }\n.ticket-main { display: flex; align-items: baseline; gap: 14px; }\n.big-num { font-size: 38px; font-weight: 800; line-height: 1; font-variant-numeric: tabular-nums; }\n.big-num small { font-size: 13px; font-weight: 600; margin-left: 3px; color: var(--ink-secondary); }\n.meta { flex: 1; min-width: 0; }\n.book { font-size: 13px; font-weight: 600; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }\n.sub { font-size: 11px; color: var(--ink-secondary); margin-top: 3px; }\n.bar-track { height: 6px; border-radius: 99px; background: var(--ring-track); overflow: hidden; }\n.bar-fill { height: 100%; border-radius: 99px; background: var(--accent); }",
  "isBuiltInTemplate": false
}
```

### 示例 B：原生液态玻璃积木小组件（`declarative`）

```json
{
  "schemaVersion": 1,
  "id": "widget.custom.native-focus-card",
  "name": "今日专注看板",
  "author": "观页创作者",
  "version": "1.0",
  "summary": "纯原生 SwiftUI 渲染：今日时长指标 + 目标进度环 + 近七日趋势。",
  "engine": "declarative",
  "supportedSizes": ["small", "medium", "large"],
  "defaultSize": "medium",
  "useLiquidGlass": true,
  "blocks": [
    {
      "id": "b1",
      "kind": "metric",
      "field": "todayMinutes",
      "title": "今日阅读",
      "subtitle": "连续 {{streakDays}} 天打卡",
      "icon": "book.fill"
    },
    {
      "id": "b2",
      "kind": "progressBar",
      "title": "每日目标 {{goalProgress}}%"
    },
    {
      "id": "b3",
      "kind": "sparkline",
      "title": "近七日阅读趋势"
    }
  ],
  "isBuiltInTemplate": false
}
```

---

## 四、发布前自检清单

1. 保存为 `.guanyewidget.json`（或 `.json`），文件体积 ≤ `5 MB`，模板字符数 ≤ `256 KB`。
2. `engine` 为 `"html"` 或 `"declarative"`，且 `isBuiltInTemplate` 为 `false`。
3. HTML 模板未包含 `<script>` 或外链资源，使用 `var(--ink)` / `var(--accent)` 适配浅深双模。
