# 观页（NovelReader）自定义书房月报模板 · AI 生成指南

> 本指南用于让任意 AI（Gemini / Claude / GPT 等）生成**独立的「书房月报」HTML/CSS 模板 JSON**。
> **注意**：月报模板完全独立管理，**不内置进 `.guanyetheme` 主题包**；生成后可在「手账 → 书房月报 → 自定义 / AI → 粘贴 JSON」或直接分享 `.guanyereport.json` 文件至观页一键导入。

---

## 一、一键复制给 AI 的完整提示词

复制以下全部内容发送给 AI，并在末尾填上你想要的视觉风格即可：

```markdown
请帮我生成一套「观页 App（NovelReader）书房月报」的独立自定义模板 JSON。

### 1. 严格输出格式（只输出合法 JSON，不要多余解释）
{
  "format": "guanye.monthlyReportTemplate.v1",
  "name": "模板名称（如：青瓷宋韵月刊 / 瑞士极简网格 / 复古火车票）",
  "tagline": "一句话风格简介",
  "htmlTemplate": "<div class=\"poster\">...</div>",
  "cssTemplate": ".poster { ... }"
}

### 2. 画布与沙盒安全红线（必须全部遵守）
1. 画布宽度固定 `390px`，高度自适应（建议总高度 640px ~ 1050px），支持导出 3x Retina 长图 PNG。
2. 严禁 `<script>`、内联 `on*=` 事件、`<iframe>`、`<object>`、`@import`、任何外链图片或字体 `http://` / `https://`。
3. 图标、印章、分割线、角花等装饰请用纯 CSS 或内联 `<svg>` 绘制。
4. 严禁写死不兼容浅/深色的硬编码黑白文字，请优先使用系统自动注入的 CSS 变量（自动跟随用户当前主题及「雅致宣纸 / 深夜墨蓝」底纸）：
   - `--bg`：海报主底色
   - `--surface`：卡片表面色
   - `--elevated`：次级块 / 胶囊底色
   - `--ink` / `--ink-secondary` / `--ink-muted`：主 / 次 / 弱文字色
   - `--accent` / `--accent-2`：主题主强调色 / 次强调色（阅读与听书对比色）
   - `--border`：细边框色

### 3. 可用真实数据占位符（观页渲染时自动替换）
- 日期刊头：`{{monthKey}}`（如 2026-12）、`{{displayYearMonth}}`（如 2026年12月）、`{{monthChinese}}`（如 十二月）、`{{year}}`、`{{month}}`、`{{monthPadded}}`
- 自定义文案：`{{subtitle}}`（副标题/落款）、`{{sealText}}`（2~4 字印章，如 夜读 / 听风）
- 核心时长：`{{totalMinutes}}`、`{{totalHours}}`、`{{deltaBadge}}`（环比变化，可能为空）
- 阅读/听书：`{{readingMinutes}}`、`{{listeningMinutes}}`、`{{readingPercent}}`、`{{listeningPercent}}`
- 坚持指标：`{{activeDays}}`、`{{daysInMonth}}`、`{{streakDays}}`、`{{dailyAvgMinutes}}`、`{{distinctBooksCount}}`、`{{excerptCount}}`
- 习惯画像：`{{peakHour}}`（如 22:00）、`{{peakHourLabel}}`（如 22:00 深夜）、`{{peakWeekdayCaption}}`（如 周六最专注）
- 内置矢量图表：`{{calendarSVG}}`（31 天热力月历 SVG）、`{{rhythmSVG}}`（周一至周日柱图 SVG）
- 内置组件块：`{{topBooksHTML}}`（带封面缩略图、耗时条，且自动遵守用户「隐藏书单」隐私开关）、`{{tasteTagsHTML}}`（风味标签胶囊）、`{{excerptBlockHTML}}`（本月最长摘录块，无摘录时自动为空）
- 单本字段（可选自排版）：`{{topBook1Title}}` ~ `{{topBook3Title}}`、`{{topBook1Minutes}}` ~ `{{topBook3Minutes}}`、`{{topBook1Cover}}` ~ `{{topBook3Cover}}`（本地离线 base64 data URL，无封面或隐私模式时为空字符串）

### 4. 我想要的风格
（在这里写下你想要的视觉风格，例如：民国书局铅字报刊风 / 日系和纸手账风 / 胶片拍立得画报 / 暗夜星图极简风 / 瑞士网格杂志风）
```

---

## 二、最小可运行模板示例

```json
{
  "format": "guanye.monthlyReportTemplate.v1",
  "name": "瑞士极简月报",
  "tagline": "高对比粗体数字、网格线与克制留白",
  "htmlTemplate": "<div class=\"sw-wrap\"><div class=\"sw-head\"><span>GUANYE · {{monthKey}}</span><span class=\"sw-seal\">{{sealText}}</span></div><div class=\"sw-hero\"><div class=\"sw-num\">{{totalMinutes}}</div><div class=\"sw-unit\">MINUTES / {{totalHours}}H</div></div><div class=\"sw-bar\"><div class=\"sw-r\" style=\"width:{{readingPercent}}%\"></div><div class=\"sw-l\" style=\"width:{{listeningPercent}}%\"></div></div><div class=\"sw-kv\"><span>阅读 {{readingMinutes}}分</span><span>听书 {{listeningMinutes}}分</span></div><div class=\"sw-grid\"><div><small>读过</small><b>{{activeDays}}天</b></div><div><small>连读</small><b>{{streakDays}}天</b></div><div><small>日均</small><b>{{dailyAvgMinutes}}分</b></div><div><small>峰值</small><b>{{peakHour}}</b></div></div><div class=\"sw-sec\">{{calendarSVG}}</div><div class=\"sw-sec\">{{topBooksHTML}}</div>{{excerptBlockHTML}}<div class=\"sw-foot\">{{subtitle}}</div></div>",
  "cssTemplate": ".sw-wrap{padding:24px 20px;background:var(--bg);color:var(--ink)}.sw-head{display:flex;justify-content:space-between;align-items:center;font-size:11px;letter-spacing:.12em;color:var(--ink-muted);border-bottom:2px solid var(--ink);padding-bottom:8px}.sw-seal{padding:2px 7px;background:var(--accent);color:#fff;font-weight:700;border-radius:3px}.sw-hero{padding:18px 0 12px}.sw-num{font-size:56px;font-weight:800;line-height:.95;letter-spacing:-.04em}.sw-unit{margin-top:6px;font-size:11px;letter-spacing:.16em;color:var(--ink-secondary)}.sw-bar{display:flex;height:6px;gap:2px;margin-top:8px}.sw-r{background:var(--ink)}.sw-l{background:var(--accent)}.sw-kv{display:flex;justify-content:space-between;font-size:11px;color:var(--ink-secondary);margin:6px 0 16px}.sw-grid{display:grid;grid-template-columns:repeat(4,1fr);gap:8px;padding:12px 0;border-top:1px solid var(--border);border-bottom:1px solid var(--border)}.sw-grid small{display:block;font-size:10px;color:var(--ink-muted)}.sw-grid b{font-size:14px}.sw-sec{margin-top:16px}.sw-foot{margin-top:18px;font-size:11px;color:var(--ink-muted);text-align:center}"
}
```
