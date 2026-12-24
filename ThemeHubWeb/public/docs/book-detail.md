# 观页（Guanye）书籍详情页模板 AI 生成与创作文档

> 严格对照观页源码编写：`BookDetailTemplateStore`、`BookDetailThemeConfig`、`BookDetailHTMLTemplateRenderer` 与 `BookDetailSupportViews`。
> 生成后的 `.guanyedetail.json`（或 `.json`）可直接上传至观页主题广场「书籍详情页」分类，并在观页 App 内一键导入详情页模板库。

---

## 一、一键复制给 AI 的提示词

````markdown
你是「观页（Guanye）」iOS 27 液态玻璃阅读器的书籍详情页界面设计师。
请根据我指定的风格，为我生成 **1 套（或按我要求的多套）** 可直接导入的观页书籍详情页模板 JSON（`.guanyedetail.json`）。

【我的书籍详情页风格需求】
[在这里写你的风格，例如：手账拍立得车票风，顶部用斜贴纸胶带与拍立得书封卡片，下方保留原生统计指标与目录，浅色像奶油手账纸，深色像星空深蓝玻璃]

【硬性格式与源码红线】
1. **标准顶层信封格式**（单套对象或数组皆可，无注释、无尾逗号）：
   ```json
   {
     "format": "guanye.bookDetailTemplate.v1",
     "name": "模板名称（2-12字）",
     "tagline": "一句话风格简介（≤36字）",
     "config": {
       "layoutStyle": "bento",
       "introLineLimit": 4,
       "tocPreviewCount": 3,
       "autoPreloadTOC": true,
       "enableAICharacters": true,
       "htmlHeight": 248,
       "customCSS": "...",
       "htmlTemplate": "..."
     }
   }
   ```
   - 切勿包含 `chrome` / `readerPaper` / `baseSkin` / `surfaceTokens` 等整套主题字段（否则会被识别为整套主题而非详情页模板）。
2. **两条路线按需选择**：
   - **纯原生 120Hz 路线**：`htmlTemplate` 填 `null`，仅通过 `customCSS` 调整模块排序（`order`）、显隐（`display: none`）、卡片圆角边框与榜单角标配色。
   - **离线沙盒 HTML 卡片路线（推荐高创意风格）**：填写 `htmlTemplate` + `htmlHeight`（`140–420`），在 `.bd-custom-card` 中展示定制化头图/藏书票/票根卡片，并可用 `.bd-hero { display: none; }` 隐藏默认头图防止重复。
3. **关键编码避坑（必读！）**：
   - `customCSS` 同时服务原生解析器与离线 HTML 卡片：**深色模式统一写扁平选择器 `.dark .xxx { ... }`**，**严禁在 `customCSS` 内使用嵌套 `@media` 或 `@keyframes` 大括号块**；
   - `htmlTemplate` 运行在零 JS 离线沙盒中：**严禁 `<script>`、`<iframe>`、外链字体/图片 URL**；仅使用内联 SVG 或 Base64 Data URI；
   - 空封面兜底必须写 `.cover[src=""] { display: none; }`，避免无封面书显示破图图标。
4. **可用实时数据变量（`htmlTemplate` 专用）**：
   `{{title}}`、`{{author}}`、`{{wordCount}}`、`{{status}}`、`{{chapterCount}}`、`{{latestChapter}}`、`{{sourceName}}`、`{{sourceCount}}`、`{{rankBadge}}`、`{{tagsHtml}}`、`{{intro}}`、`{{coverDataURL}}`
5. **自动注入的日夜 CSS 变量**：
   `var(--accent)`、`var(--ink)`、`var(--ink-secondary)`、`var(--card-bg)`、`var(--border)`（自动跟随用户当前主题与浅/深色切换）。

请只输出合法的 JSON 代码块。
````

---

## 二、`config` 字段与 `.bd-*` 原生选择器速查

### 2.1 `config` 字段表

| 字段 | 类型 | 可选值 / 范围 | 说明 |
| :--- | :--- | :--- | :--- |
| `layoutStyle` | `String` | `"bento"` \| `"centered"` | 原生主布局风格（双瓷砖 Bento / 居中画报） |
| `introLineLimit` | `Int` | `2` – `12` | 简介折叠行数 |
| `tocPreviewCount` | `Int` | `0` – `8` | 目录预览条数（`0` 表示隐藏目录预览） |
| `autoPreloadTOC` | `Bool` | `true` / `false` | 进入详情页自动预载目录 |
| `enableAICharacters` | `Bool` | `true` / `false` | 是否展示 AI 角色卡片区 |
| `customCSS` | `String?` | 扁平 CSS | 控制模块排序、显隐、原生卡片圆角描边及 HTML 卡片样式 |
| `htmlTemplate` | `String?` | 离线 HTML | 可选自定义沙盒卡片（置 `null` 为 100% 纯原生） |
| `htmlHeight` | `Double` | `120` – `460` | 沙盒 HTML 卡片高度 pt（默认 `220`） |

### 2.2 原生模块选择器（支持 `order` 与 `display: none`）

- `.bd-page`：支持 CSS 变量 `--layout: bento | centered`、`--intro-lines: 4`、`--toc-preview-count: 3`、`--html-height: 248px`
- 模块顺序与显隐：`.bd-hero`（默认封面头图）、`.bd-custom-card`（沙盒 HTML 卡片）、`.bd-metrics`（字数/章数/书源/状态栏）、`.bd-tags`（分类标签）、`.bd-intro`（简介）、`.bd-toc`（目录预览）、`.bd-characters`（角色卡）、`.bd-comments`（书评）、`.bd-sources`（换源入口）
- 单个指标隐藏：`.bd-metric-words`、`.bd-metric-chapters`、`.bd-metric-sources`、`.bd-metric-status`
- 样式定制：`.bd-card`（原生分组卡片圆角/边框）、`.bd-rank-badge`（榜单徽章底色与字色）、`.dark .xxx`（深色模式覆盖）

---

## 三、完整可上传示例（`.guanyedetail.json`）

```json
{
  "format": "guanye.bookDetailTemplate.v1",
  "name": "云朵拍立得票根",
  "tagline": "倾斜拍立得书封 · 虚线车票尾联",
  "config": {
    "layoutStyle": "bento",
    "autoPreloadTOC": true,
    "enableAICharacters": true,
    "introLineLimit": 4,
    "tocPreviewCount": 3,
    "htmlHeight": 248,
    "customCSS": ".bd-page { --layout: bento; --intro-lines: 4; --toc-preview-count: 3; }\n.bd-hero { display: none; }\n.bd-tags { display: none; }\n.bd-custom-card { order: 1; height: 248px; }\n.bd-metrics { order: 2; }\n.bd-intro { order: 3; }\n.bd-toc { order: 4; }\n.bd-characters { order: 5; }\n.bd-comments { order: 6; }\n.bd-sources { order: 7; }\n.bd-card { border-radius: 24px; border: 1px solid rgba(120, 165, 220, 0.22); }\n.dark .bd-card { border: 1px solid rgba(155, 200, 255, 0.20); }\n.tk-wrap { position: relative; height: 100%; box-sizing: border-box; padding: 16px 18px; border-radius: 24px; overflow: hidden; background: linear-gradient(155deg, color-mix(in srgb, var(--card-bg) 96%, #FFF8FA), color-mix(in srgb, var(--accent) 11%, var(--card-bg))); border: 1.5px dashed color-mix(in srgb, var(--accent) 34%, var(--border)); display: flex; flex-direction: column; justify-content: space-between; }\n.tk-row { display: flex; gap: 14px; align-items: center; }\n.tk-polaroid { width: 82px; padding: 4px 4px 10px 4px; border-radius: 12px; flex-shrink: 0; background: rgba(255, 255, 255, 0.92); transform: rotate(-2.5deg); box-shadow: 0 8px 18px rgba(45, 58, 90, 0.14); }\n.dark .tk-polaroid { background: rgba(34, 42, 58, 0.92); }\n.tk-cov { width: 100%; height: 104px; object-fit: cover; border-radius: 8px; display: block; background: var(--border); }\n.tk-cov[src=\"\"] { display: none; }\n.tk-info { min-width: 0; flex: 1; display: flex; flex-direction: column; gap: 5px; }\n.tk-title { font-size: 18px; font-weight: 700; color: var(--ink); line-height: 1.25; }\n.tk-author { font-size: 12px; color: var(--ink-secondary); }\n.tk-tags { display: flex; gap: 5px; flex-wrap: nowrap; overflow: hidden; }\n.bd-tag { font-size: 10px; font-weight: 600; padding: 2px 9px; border-radius: 99px; white-space: nowrap; color: var(--accent); background: color-mix(in srgb, var(--accent) 13%, transparent); }\n.tk-stub { display: flex; align-items: center; justify-content: space-between; gap: 10px; padding-top: 10px; border-top: 1.2px dashed color-mix(in srgb, var(--accent) 28%, var(--border)); font-size: 11px; color: var(--ink-secondary); }\n.tk-stub-r { flex-shrink: 0; font-weight: 600; color: var(--accent); background: color-mix(in srgb, var(--accent) 12%, transparent); padding: 2px 9px; border-radius: 99px; }\n.tk-stub-r:empty { display: none; }",
    "htmlTemplate": "<div class=\"tk-wrap\"><div class=\"tk-row\"><div class=\"tk-polaroid\"><img class=\"tk-cov\" src=\"{{coverDataURL}}\" alt=\"\"></div><div class=\"tk-info\"><div class=\"tk-title\">{{title}}</div><div class=\"tk-author\">{{author}} · {{status}}</div><div class=\"tk-tags\">{{tagsHtml}}</div></div></div><div class=\"tk-stub\"><span>No. {{chapterCount}} · {{latestChapter}}</span><span class=\"tk-stub-r\">{{sourceName}}</span></div></div>"
  }
}
```

---

## 四、发布前自检清单

1. 保存为 `.guanyedetail.json`（或 `.json`），文件体积 ≤ `5 MB`。
2. 确认不含 `chrome` / `readerPaper` / `baseSkin` 等全量主题字段。
3. `customCSS` 中深色规则只写 `.dark .xxx`，未出现嵌套 `@media` / `@keyframes`。
4. 浅色与深色模式下文字对比度清晰、无封面时不会出现破图占位框。
