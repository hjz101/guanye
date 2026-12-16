# 观页（NovelReader）全量自定义主题 AI 生成与创作指南（Schema v5）

> 本文档严格对照 **观页 v0.2.0+** 源码编写：`ThemePack` (**Schema v5**)、`ThemeSurfaceTokens`、`ThemeNineSlice`、`ReaderCSSStyleSheet`、`ReaderCSSBoxRenderer`、`ReaderSVGRenderer`、`ThemeIconSlot`（**68 槽位 / 5 分组 + 4 态 Tab 图标**）、`AmbientSoundStore`、`JournalWidgetDefinition`（手帐小组件）、`ThemeArchiveService`（`.qtheme` / `.qthemeset` / `.qipreset`）、`ExternalThemeImportAdapter`（`.red` / `.qitheme` / `.styles`）、`.guanyesplash`、`.guanyeloader`。
>
> **核心视觉工程原则：以原生 CSS 为优先，SVG 仅作点缀辅助。**
> 你可以直接复制「第一章 · 开箱即用 AI 提示词」发给任意大模型（ChatGPT / Claude / Gemini），或将整份文档作为附件/上下文，让 AI 一次性输出可直接导入观页的高质感全量主题。

---

## 一、开箱即用 AI 提示词（直接复制使用）

把下面代码块中的 `[在这里写你的主题风格描述]` 替换为你想要的风格（如：「宋代青瓷书斋」「赛博霓虹夜雨」「奶油芝士玉桂狗」「复古羊皮纸奇幻」「极简瑞士网格」），发给 AI 即可：

````markdown
你是「观页（NovelReader）」iOS 27 液态玻璃阅读器的资深视觉设计师与主题架构师。
请根据我指定的主题风格，生成一份**全量自定义、可直接导入**的主题包，覆盖所有可配置模块。

【我的主题风格需求】
[在这里写你的主题风格描述，例如：江南烟雨青瓷风，浅色像宣纸与天青釉，深色像深夜竹林墨色，卡片配折角细框与柔和混色光晕，古籍感章节标题]

【核心技术铁律：CSS 为优先，SVG 为辅】
1. **样式渲染优先级**：凡是能用原生 CSS 实现的视觉结构（卡片盒模型、角花折角/流光/双线框、图标底座渐变/描边/印章、章节标题线条/色带/边框、段评胶囊/方章、神评卡片、章末热评栏、手帐卡片与纯 CSS 动效），**必须优先用纯 CSS 实现**。
   - 原生 CSS 由 CoreText / SwiftUI 直接矢量化 120Hz 绘制，零图片体积、天然跟随 `var(--accent)` / `var(--ink)` / `var(--ink-secondary)` / `var(--paper)` 及 `.dark` / `@media (prefers-color-scheme: dark)` 日夜联动，且极易维护与微调。
2. **SVG 仅作点缀辅助**：仅在纯 CSS 难以表达的**非几何异形轮廓或点缀纹饰**（如星芒、花瓣云纹、印章落款、猫耳气泡异形轮廓、居中菱纹分割线）时才引入极简内联 SVG；优先通过 CSS `background-image: url("data:image/svg+xml,...")` 嵌套在 CSS 规则中，严禁用大体积 SVG 替代本可用 CSS 边框/渐变完成的图形。
   - 单个 SVG 必须 ≤ 32 KB（建议 ≤ 4 KB），带明确 `viewBox`，用 `var(--accent)` / `var(--ink)` 着色，严禁 `<script>`、`<foreignObject>`、`javascript:` 及任何外网 `http(s)://` 链接。

【严格输出要求】
1. 必须输出 **1 份完整合法的 `theme.json`**（`version: 5`，`isBuiltIn: false`），并**全量填写**以下全部区块，不得省略：
   - 基础信息：`id` (UUID), `version` (5), `name`, `tagline`, `isBuiltIn` (false), `baseSkin`
   - `surfaceTokens`（Schema v5 语义层级）：4 层液态玻璃日夜令牌（`canvasTint` / `glassTint` / `cardSurface` / `cardBorder` 的 `{ "light", "dark" }` 对）+ 顶部高光边（`specularHighlightEnabled` / `specularRimIntensity`）
   - `chrome`：浅/深双模全套配色（`accentHex`/`darkAccentHex`、`canvasTintHex`/`darkCanvasTintHex`、`cardSurfaceHex`/`darkCardSurfaceHex`、`inkPrimaryHex`/`darkInkPrimaryHex`、`cardBorderHex`/`darkCardBorderHex`）、液态玻璃材质（`glassStyle`/`glassTintHex`/`darkGlassTintHex`/`glassTintOpacity`）、**顶部混色光晕**（`canvasGlowIntensity`，零壁纸也通透）、圆角与透明度（`cardCornerRadius`/`cardOpacity`）、标题字体风格（`titleFontStyle`）、列表密度（`listDensity`）、可选按 Tab 独立壁纸（`tabWallpaperOverrides`）与默认封面池（`defaultCoverLightFilenames`/`defaultCoverDarkFilenames`/`forceDefaultCover`）
   - `chrome.settingsCard`：设置页与二级卡片主题化（`iconBadgeStyle`、`iconBadgeCSS` 优先、`ornamentCSS` 优先、`decorationSVG` 仅作可选辅助、`decorationPosition`、`customCSS`、`titleColorHex`、`subtitleColorHex`、`cardTintHex`、`cardOpacity`、`borderColorHex`、`borderWidth`、可选 `nineSlice` 九宫格底图）
   - `readerPaper`：正文浅/深双模纸色与字色（`linkPaperColors: true`）、内置纸纹（`texture`/`textureIntensity`）、对话专属色（`dialogueColorHex`）、听书朗读高亮（`ttsHighlightStyle`/`ttsHighlightHex`）
   - `chapterTitle` + `chapterTitleCSS`：章节标题结构化配置（含 `splitChapterNumber`、`dropCapEnabled`）+ **以 CSS 为主**的标题样式（`.chapter-kicker`、`.chapter-title`、浅/深双模 `@media (prefers-color-scheme: dark)`，仅必要时用极简辅助 SVG 分割纹）
   - `commentStyle` + `commentBubbleCSS` + `godCommentCSS`：段评气泡（支持自由尺寸与偏移：`bubbleScale`/`bubbleWidth`/`bubbleHeight`/`bubbleTextSize`/`bubbleTextOffsetX`/`bubbleTextOffsetY`/`bubbleBaselineOffset`）、神评卡片、**章末「本章说」液态玻璃热评栏 `commentStyle.chapterBar`** + **以 CSS 为主**的 `.comment-bubble`、`.god-comment`、`.god-comment-tag`、`.god-comment-text` 样式
   - `headerFooter`：页眉左中右 + 页脚左中右 6 槽位、`fontSize`、`opacity`、`showHeaderDivider`、`chromeStyle`、`progressBarStyle`
   - `typographyPreset`：正文字体（含可选 `customFontPostScriptName`）、字号、行距、段距、字距、上下左右独立边距、首行缩进、对齐方式（兼顾竖屏单栏与横屏双栏摊开排版）
   - `iconOverrides`：覆盖核心或全量 **68 个图标槽位**（5 大分组：底部导航 5 + 书架/发现/手帐 11 + 阅读与听书 20 + 设置入口 23 + 外观目录 9；仅使用 iOS 官方真实存在的 SF Symbols 名称，严禁编造不存在的符号名）
2. （可选加分）再输出配套动效、白噪音绑定与手帐小组件（均可直接打包进同一个 `.qtheme` / `.zip`）：
   - 配套启动动画 `launch.guanyesplash`（`kind: "htmlBundle"`，优先纯 CSS 动画 + 极简辅助 SVG，严禁外链）
   - 配套加载动画 `loader.guanyeloader`（`kind: "htmlBundle"`，优先纯 CSS 动画 + 极简辅助 SVG，严禁外链）
   - 配套手帐小组件 `widget.guanyewidget.json`（`engine: "html"` 纯 CSS 卡片或 `"declarative"` 原生积木，严禁 `<script>` 与外链）
   - 配套伴读白噪音 `bundle.json`（绑定内置 `builtInAmbientID`：`builtin.ambient.nightRain` / `builtin.ambient.fireplace` / `builtin.ambient.oceanWave` / `builtin.ambient.breezeLeaves`，或在 `ambient/` 放入循环音频）
3. 所有字段名、枚举值、数值区间、CSS 变量与属性必须 100% 严格遵守「观页全量 Schema v5 规范」；不得杜撰不存在的枚举、CSS 变量（注意次级墨色变量名是 `var(--ink-secondary)`，不是 `--secondary-ink`）或 CSS 属性。
4. 对比度与排版红线：
   - 浅色正文背景与文字对比度 ≥ 7:1，深色正文背景与文字对比度 ≥ 6:1；
   - 浅色卡片与主文字、深色卡片与主文字清晰可读，绝不出现白底浅字或黑底深字；
   - 兼顾横屏双栏摊开排版：章节标题、神评卡片与章末玻璃栏的左右 `padding` 建议 `10px–16px`，避免窄栏挤压；
   - 所有 `*Hex` 字段使用 `#RRGGBB`（或 `#RRGGBBAA`），JSON 内无注释、无尾逗号。
5. 输出格式：先给出 50 字以内的设计理念与日夜配色卡，然后分别用带文件名的独立 `json` 代码块输出 `theme.json`（及可选 `bundle.json`、`launch.guanyesplash`、`loader.guanyeloader`、`widget.guanyewidget.json`），确保可直接复制粘贴或保存打包导入。
````

> **建议用法**：把上面的提示词 + 下方 **第二章到第八章** 一起发给 AI，生成效果最稳、零字段拼写错误。

---

## 二、设计优先级：CSS 优先、SVG 为辅与渲染覆盖链路

在观页引擎中，**原生 CSS 解析器（`ReaderCSSStyleSheet`）与统一盒模型渲染器（`ReaderCSSBoxRenderer`）同时驱动 120Hz CoreText 阅读排版与 SwiftUI 界面卡片**。创作主题时必须明确「CSS vs SVG vs 结构化枚举」的分工与渲染优先级：

### 2.1 分工决策矩阵（何时用 CSS，何时用 SVG）

| 视觉元素 | 首选方案（CSS 优先） | 辅助方案（SVG 为辅） | 原因 |
| :--- | :--- | :--- | :--- |
| **卡片盒模型（底色/描边/圆角/阴影）** | `settingsCard.customCSS`（`.card` / `.settings-card`） | 仅特殊底纹才用贴图或九宫格 | CSS 零开销、自动响应浅/深色 |
| **卡片角花 / 顶边装饰** | **`settingsCard.ornamentCSS`**（折角边框、流光圆角、双线角章、顶边色带、`content` 符号） | `settingsCard.decorationSVG`（星芒、花瓣云纹、书签丝带等异形曲线） | 90% 现代卡片角标用 CSS 边框/渐变即可实现，且尺寸可控不糊 |
| **设置与目录图标底座** | **`settingsCard.iconBadgeCSS`**（渐变圆角、双线印章、虚线圆徽、柔光投影） | 仅极端异形底座在 CSS 内嵌 `url("data:image/svg+xml,...")` | CSS 直接控制底座与图标 `color`，日夜自动换色 |
| **章节标题装饰** | **`chapterTitleCSS`**（双底线、左竖条、渐变色带、圆角题框、字距与眉题 `.chapter-kicker`） | 在 `chapterTitleCSS` 的 `background-image` 中嵌入极简分割线/菱纹 SVG（≤ 2 KB） | CSS 负责排版与盒框，SVG 仅负责曲线分割点缀 |
| **段评气泡** | **`commentBubbleCSS`**（胶囊、方章、双线、渐变、阴影、尺寸与偏移） | 仅异形气泡（猫耳、云朵、对话尖角）在 CSS 中嵌 SVG + `svg-cap-insets` 九宫格 | 纯 CSS 气泡字号适配最稳、缩放最锐利 |
| **神评卡片 / 章末热评栏** | **`godCommentCSS`** / **`chapterBar.customCSS`**（左强调条、磨砂卡片、双线古籍框） | 极简角花 `chapterBar.decorationSVG` | 卡片结构天生属于 CSS 盒模型 |
| **手帐小组件 / 启幕加载动效** | **纯 HTML + CSS（Flex/Grid/Gradient/Keyframes）** | 仅环形进度/徽章图标用极简 SVG | CSS 动效流畅省电，代码短且不易被 AI 写坏坐标 |

### 2.2 源码级渲染优先级（冲突时谁生效）

1. **卡片底图（严格互斥单生效）**：
   `settingsCard.nineSlice`（`isEnabled == true` 且有图） > `settingsCard.backgroundImageFilename`（平铺/填充底纹图） > 纯色液态玻璃（`glassStyle` + `cardTintHex` / `customCSS`）。
2. **卡片角花纹饰**：
   `settingsCard.ornamentCSS` > `settingsCard.customCSS` 中的 `.card-ornament` / `.ornament` 规则 > `settingsCard.decorationSVG`。
   > 若同时填写 `ornamentCSS` 与 `decorationSVG`，渲染器以 **`ornamentCSS` 为优先**；仅需纯 CSS 角花时请将 `decorationSVG` 置为 `null`。
3. **图标底座**：
   `settingsCard.iconBadgeCSS` > `settingsCard.customCSS` 中的 `.icon-badge` / `.card-icon` 规则 > `settingsCard.iconBadgeStyle` 预设枚举。
   > 自定义 PNG 贴纸图标（`iconOverrides.*.imageFilename`）始终纯净高清展示，不强套 SF Symbol 底座框。
4. **阅读器排版组件**：
   `chapterTitleCSS` / `commentBubbleCSS` / `godCommentCSS` 非空时优先接管对应渲染；结构化枚举字段（`chapterTitle` / `commentStyle`）作为无 CSS 时的兜底，且 `chapterTitle.splitChapterNumber`、`chapterTitle.dropCapEnabled`、`commentStyle.bubbleScale/Width/Height/TextSize/TextOffsetX/Y/BaselineOffset` 即使启用 CSS 也会继续生效。

---

## 三、`theme.json` 全量字段与枚举规范（Schema v5）

### 3.0 顶层结构 `ThemePack`

| 字段 | 类型 | 必填 | 默认/说明 |
| :--- | :--- | :---: | :--- |
| `id` | `String` | 建议填 | UUID 字符串（导入外部主题时会自动分配新 UUID 防止碰撞） |
| `version` | `Int` | 是 | 固定填 `5`（完全向后兼容 v1–v4） |
| `name` | `String` | 是 | 主题名称（建议 2–10 字） |
| `tagline` | `String` | 是 | 一句话副标题（建议 8–18 字） |
| `isBuiltIn` | `Bool` | 是 | 固定填 `false` |
| `baseSkin` | `Enum` | 是 | 基础骨架：`"pureGlass"`（原生清朗）/ `"mistCeladon"`（青岚琉璃）/ `"midnightPrism"`（静谧深海） |
| `surfaceTokens` | `Object?` | 建议填 | **Schema v5 语义层级**：4 层液态玻璃日夜令牌与顶部高光边（见 3.1.1，省略时自动从 `chrome` 派生） |
| `chrome` | `Object` | 是 | 全局界面、液态玻璃、混色光晕、壁纸、封面池与设置卡片配置 |
| `readerPaper` | `Object` | 是 | 阅读器纸张、纹理、正文双模配色、对话色与朗读高亮 |
| `chapterTitle` | `Object` | 是 | 章节标题结构化配置（含 `splitChapterNumber` / `dropCapEnabled`） |
| `commentStyle` | `Object` | 是 | 段评气泡自由几何、神评卡片与章末「本章说」玻璃热评栏 |
| `headerFooter` | `Object` | 是 | 阅读器页眉页脚 6 槽位、微胶囊与进度条样式 |
| `typographyPreset` | `Object?` | 建议填 | 联动正文排版预设（字号、行段字距、四向独立边距、自定义字体） |
| `iconOverrides` | `Map` | 建议填 | **68 个全站交互图标槽位**覆盖字典（精确 Key 见第四章） |
| `chapterTitleCSS` | `String?` | 建议填 | 章节标题原生 CSS（优先纯 CSS，必要时嵌极简 SVG） |
| `commentBubbleCSS` | `String?` | 建议填 | 段评气泡原生 CSS（优先纯 CSS，异形气泡可用 9-slice SVG） |
| `godCommentCSS` | `String?` | 建议填 | 神评卡片原生 CSS（含 `.god-comment-tag` / `.god-comment-text`） |

> 颜色格式：所有 `*Hex` 字段统一使用 6 位 `#RRGGBB`（如 `"#0F766E"`），也支持 8 位 `#RRGGBBAA`；CSS 内部支持 `#RGB`、`#RRGGBB`、`rgb()`、`rgba()`、`transparent` 与动态变量 `var(--accent)` 等。

---

### 3.1 `chrome`（全局界面、液态玻璃与混色光晕）

| 字段 | 类型 | 取值范围 / 枚举 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| `accentHex` | `String?` | `#RRGGBB` | `null` | 浅色主强调色 |
| `darkAccentHex` | `String?` | `#RRGGBB` | `null` | 深色主强调色（建议比浅色略提亮、微降饱和） |
| `canvasTintHex` | `String?` | `#RRGGBB` | `null` | 浅色页面画布底色 |
| `darkCanvasTintHex` | `String?` | `#RRGGBB` | `null` | 深色页面画布底色 |
| `cardSurfaceHex` | `String?` | `#RRGGBB` | `null` | 浅色分组卡片底色 |
| `darkCardSurfaceHex` | `String?` | `#RRGGBB` | `null` | 深色分组卡片底色 |
| `inkPrimaryHex` | `String?` | `#RRGGBB` | `null` | 浅色主文字颜色 |
| `darkInkPrimaryHex` | `String?` | `#RRGGBB` | `null` | 深色主文字颜色 |
| `cardBorderHex` | `String?` | `#RRGGBB` | `null` | 浅色卡片描边色 |
| `darkCardBorderHex` | `String?` | `#RRGGBB` | `null` | 深色卡片描边色 |
| `canvasGlowIntensity` | `Double` | `0.0` – `1.0` | `0.0` | **顶部混色氛围光晕强度**（右上角柔光扩散，零壁纸纯色主题推荐 `0.35`–`0.65`） |
| `backgroundImageFilename` | `String?` | 文件名或 `null` | `null` | 浅色全局壁纸（放 `.qtheme` 的 `assets/` 下，只写文件名） |
| `darkBackgroundImageFilename` | `String?` | 文件名或 `null` | `null` | 深色全局壁纸（放 `assets/` 下） |
| `backgroundBlur` | `Double` | `0` – `100` | `0` | 全局壁纸高斯模糊半径 pt |
| `backgroundOverlayOpacity` | `Double` | `0.0` – `1.0` | `0.65` | 全局壁纸可读性遮罩不透明度 |
| `cardCornerRadius` | `Double` | `8` – `28` | `20` | 卡片基准圆角 pt（推荐 `16`–`24`） |
| `cardOpacity` | `Double` | `0.55` – `1.0` | `1.0` | 全局卡片不透明度（有壁纸时推荐 `0.86`–`0.94`） |
| `glassStyle` | `Enum` | `"clear"` \| `"regular"` \| `"frosted"` \| `"solid"` | `"clear"` | 液态玻璃材质（清透无底 / 标准液态 / 柔雾磨砂 / 实体高对比） |
| `glassTintHex` | `String?` | `#RRGGBB` | `null` | 浅色液态玻璃染色 |
| `darkGlassTintHex` | `String?` | `#RRGGBB` | `null` | 深色液态玻璃染色 |
| `glassTintOpacity` | `Double` | `0.0` – `0.45` | `0.0` | 液态玻璃染色强度（推荐 `0.06`–`0.18`） |
| `titleFontStyle` | `Enum` | `"systemModern"` \| `"bookSerif"` \| `"rounded"` | `"systemModern"` | 全局大标题字体（现代无衬线 / 书房宋体 / 圆润柔和） |
| `listDensity` | `Enum` | `"compact"` \| `"standard"` \| `"airy"` | `"standard"` | 列表行高疏密（紧凑 / 标准 / 舒展） |
| `settingsCard` | `Object` | 见 3.2 | 默认对象 | 设置一级栏目、外观目录与二级卡片专属样式 |
| `defaultCoverLightFilenames` | `[String]` | 文件名数组 | `[]` | 浅色默认封面池（放 `assets/`，按书名 FNV-1a 哈希稳定分配） |
| `defaultCoverDarkFilenames` | `[String]` | 文件名数组 | `[]` | 深色默认封面池（留空自动回退浅色池） |
| `forceDefaultCover` | `Bool` | `true` / `false` | `false` | `true` 时强制用主题默认封面池覆盖书架原封面 |
| `tabWallpaperOverrides` | `Map` | 字典 | `{}` | 按 Tab 独立壁纸：Key 为 `"bookshelf"` / `"discover"` / `"journal"` / `"settings"` / `"search"`；值含 `lightImageFilename`、`darkImageFilename`、`blur`、`overlayOpacity` |

#### 3.1.1 `surfaceTokens`（Schema v5 液态玻璃语义令牌）

| 字段 | 类型 | 取值范围 | 说明 |
| :--- | :--- | :--- | :--- |
| `canvasTint` | `{ light, dark }?` | `#RRGGBB` 或 `null` | Level 0 画布底层日夜染色 |
| `glassTint` | `{ light, dark }?` | `#RRGGBB` 或 `null` | Level 1 液态玻璃层日夜染色 |
| `cardSurface` | `{ light, dark }?` | `#RRGGBB` 或 `null` | Level 2 浮起卡片层日夜底色 |
| `cardBorder` | `{ light, dark }?` | `#RRGGBB` 或 `null` | Level 2 卡片描边日夜色 |
| `specularHighlightEnabled` | `Bool` | `true` / `false` | 是否开启 Level 3 卡片顶部光学高光边（默认 `true`） |
| `specularRimIntensity` | `Double` | `0.0` – `1.0` | 顶部高光边强度（默认 `0.28`） |

---

### 3.2 `chrome.settingsCard`（卡片表面、角花 CSS 与图标底座 CSS）

| 字段 | 类型 | 取值范围 / 枚举 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| `iconBadgeStyle` | `Enum` | `"tintedRounded"` \| `"glassCircle"` \| `"outline"` \| `"plain"` | `"tintedRounded"` | 图标底座兜底样式（无 `iconBadgeCSS` 时生效） |
| **`iconBadgeCSS`** | `String?` | 原生 CSS | `null` | **优先推荐**：自定义图标底座 CSS（支持 `.icon-badge` / `.card-icon` 或裸声明，支持渐变、描边、圆角、投影与图标 `color`） |
| **`ornamentCSS`** | `String?` | 原生 CSS | `null` | **优先推荐**：自定义角花/顶边装饰 CSS（支持 `.card-ornament` / `.ornament` 或裸声明，支持四向边框折角、流光渐变、双线框、`width`/`height`、`content` 符号与辅助 SVG） |
| `decorationSVG` | `String?` | 内联 `<svg ...>` | `null` | 可选辅助：仅在纯 CSS 难以表达复杂曲线时使用，支持 `{{accent}}` / `var(--accent)`（若设了 `ornamentCSS` 则被覆盖） |
| `decorationPosition` | `Enum` | `"topTrailing"` \| `"bottomTrailing"` \| `"topLeading"` \| `"headerStrip"` | `"topTrailing"` | 角花/顶边位置（同时作用于 `ornamentCSS` 与 `decorationSVG`） |
| `customCSS` | `String?` | 原生 CSS | `null` | 卡片盒模型覆盖 CSS：支持 `.card` / `.settings-card`（也兼容在其中附写 `.card-ornament` 与 `.icon-badge` 规则），支持 `.dark` / `@media (prefers-color-scheme: dark)` |
| `titleColorHex` | `String?` | `#RRGGBB` | `null` | 栏目主标题覆盖色（留 `null` 自动保障对比度） |
| `subtitleColorHex` | `String?` | `#RRGGBB` | `null` | 栏目副标题/角标覆盖色 |
| `cardTintHex` | `String?` | `#RRGGBB` | `null` | 卡片独立染色底色 |
| `cardOpacity` | `Double` | `0.15` – `1.0` | `1.0` | 卡片底色不透明度 |
| `borderColorHex` | `String?` | `#RRGGBB` | `null` | 卡片边框覆盖色 |
| `borderWidth` | `Double` | `0.0` – `3.0` | `0.8` | 卡片边框线宽 pt |
| `backgroundImageFilename` | `String?` | 文件名或 `null` | `null` | 卡片底纹图片（放 `assets/`，与 `nineSlice` 互斥） |
| `backgroundImageOpacity` | `Double` | `0.05` – `0.75` | `0.24` | 卡片底纹不透明度 |
| `nineSlice` | `Object?` | 可选 | `null` | 九宫格底图：`isEnabled`、`lightImageFilename`、`darkImageFilename`、`mode`（`"nineSlice"` \| `"stretch"` \| `"cover"`）、`sliceInsets`（`{ top, left, bottom, right }`，`0`–`512`）、`opacity`（`0.05`–`1.0`） |

---

### 3.3 `readerPaper`（阅读正文纸张与伴读高亮）

| 字段 | 类型 | 取值范围 / 枚举 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| `backgroundImageFilename` | `String?` | 文件名或 `null` | `null` | 浅色阅读纸壁纸（`.qtheme` 中放 `assets/`） |
| `darkBackgroundImageFilename` | `String?` | 文件名或 `null` | `null` | 深色阅读纸壁纸 |
| `backgroundBlur` | `Double` | `0` – `100` | `0` | 阅读背景图模糊半径 pt |
| `backgroundTileMode` | `Bool` | `true` / `false` | `false` | 是否平铺无缝纹理底图 |
| `backgroundOverlayOpacity` | `Double` | `0.0` – `1.0` | `0.65` | 阅读背景图护眼遮罩强度 |
| `texture` | `Enum` | `"none"` \| `"xuanPaper"` \| `"kraft"` \| `"parchment"` \| `"gridJournal"` | `"none"` | 内置零素材程序化纸纹（无 / 宣纸纤维 / 牛皮纸 / 羊皮古卷 / 护眼方格） |
| `textureIntensity` | `Double` | `0.0` – `1.0` | `0.45` | 纸纹浓度（推荐 `0.15`–`0.38`） |
| `linkPaperColors` | `Bool` | `true` / `false` | `false` | **必须设为 `true`** 才会联动应用浅/深双模纸色与字色 |
| `lightBackgroundHex` | `String?` | `#RRGGBB` | `null` | 浅色正文纸面色 |
| `lightTextHex` | `String?` | `#RRGGBB` | `null` | 浅色正文文字色（对比度 ≥ 7:1） |
| `darkBackgroundHex` | `String?` | `#RRGGBB` | `null` | 深色正文纸面色 |
| `darkTextHex` | `String?` | `#RRGGBB` | `null` | 深色正文文字色（对比度 ≥ 6:1） |
| `dialogueColorHex` | `String?` | `#RRGGBB` | `null` | 引号人物对话高亮色（留 `null` 跟随正文） |
| `ttsHighlightStyle` | `Enum` | `"tintPill"` \| `"underline"` \| `"leftBar"` | `"tintPill"` | 听书朗读当前句高亮形态（柔光底块 / 底部细线 / 左侧墨条） |
| `ttsHighlightHex` | `String?` | `#RRGGBB` | `null` | 朗读高亮色（留 `null` 跟随强调色） |

---

### 3.4 `chapterTitle`（章节标题结构化配置）

| 字段 | 类型 | 取值范围 / 枚举 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| `alignment` | `Enum` | `"left"` \| `"center"` | `"left"` | 对齐方式 |
| `sizeDelta` | `Double` | `-20` – `40` | `4` | 相对正文字号增量 pt（推荐 `4`–`7`） |
| `colorHex` | `String?` | `#RRGGBB` | `null` | 标题颜色（留 `null` 跟随正文） |
| `decoration` | `Enum` | `"none"` \| `"thinLine"` \| `"doubleBookLine"` \| `"cinnabarStamp"` \| `"bannerTint"` \| `"diamondOrnament"` | `"none"` | 兜底装饰（未写 `chapterTitleCSS` 时生效） |
| `topSpacing` / `bottomSpacing` | `Double` | `0` – `100` | `4` / `18` | 标题上下间距 pt |
| `splitChapterNumber` | `Bool` | `true` / `false` | `false` | 将「第十二章 灰雾之上」拆为眉题 `.chapter-kicker` + 主标题 `.chapter-title` |
| `fontFamily` | `Enum?` | `"system"` \| `"pingfang"` \| `"songti"` \| `"kaiti"` \| `null` | `null` | 标题独立字体 |
| `isBold` | `Bool` | `true` / `false` | `true` | 是否加粗 |
| `dropCapEnabled` | `Bool` | `true` / `false` | `false` | 首段首字下沉 |

---

### 3.5 `commentStyle`（段评气泡、神评与章末玻璃热评栏）

| 字段 | 类型 | 取值范围 / 枚举 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| `bubbleStyle` | `Enum` | `"brackets"` \| `"capsule"` \| `"stamp"` \| `"minimal"` | `"brackets"` | 兜底段评样式 |
| `bubbleFillHex` / `bubbleTextHex` / `bubbleBorderHex` | `String?` | `#RRGGBB` | `null` | 兜底气泡填色/字色/描边 |
| `bubbleCornerRadius` | `Double` | `0` – `100` | `7` | 气泡圆角 pt |
| `bubbleFontScale` | `Double` | `0.2` – `3.0` | `0.72` | 气泡相对正文字号比例 |
| `bubbleOpacity` | `Double` | `0.0` – `1.0` | `1.0` | 气泡不透明度 |
| `bubbleShowIcon` | `Bool` | `true` / `false` | `false` | 是否显示段评前置图标 |
| `bubbleScale` | `Double` | `0.5` – `2.5` | `1.0` | 气泡整体缩放倍率 |
| `bubbleWidth` / `bubbleHeight` | `Double` | `0` 或 `12`–`120` / `12`–`96` | `0` | 显式固定宽高 pt（`0` = 自适应） |
| `bubbleTextSize` | `Double` | `0` 或 `6`–`36` | `0` | 显式气泡字号 pt（`0` = 自动） |
| `bubbleTextOffsetX` / `bubbleTextOffsetY` | `Double` | `-36` – `36` | `0` | 气泡内文字微调偏移 pt（正值向右/向下） |
| `bubbleBaselineOffset` | `Double` | `-16` – `16` | `0` | 气泡相对正文基线垂直偏移 pt（正值上移） |
| `minHotCommentCount` | `Int` | `≥ 1` | `1` | 显示热评气泡的最小评论数阈值 |
| `godCommentStyle` | `Enum` | `"accentBar"` \| `"tintedCard"` \| `"classicBox"` | `"accentBar"` | 兜底神评卡片样式 |
| `chapterBar` | `Object` | 见下表 | 默认对象 | 章末「本章说」液态玻璃热评预览栏 |

#### `commentStyle.chapterBar` 字段表

| 字段 | 类型 | 取值范围 / 枚举 | 说明 |
| :--- | :--- | :--- | :--- |
| `isEnabled` | `Bool` | `true` / `false` | 是否启用玻璃热评栏（默认 `true`） |
| `style` | `Enum` | `"liquidGlass"` \| `"frostedCard"` \| `"paperCard"` \| `"minimalBanner"` | 玻璃材质风格 |
| `previewCount` | `Int` | `0` – `5` | 栏内直接展示的热评条数（默认 `3`） |
| `cornerRadius` | `Double` | `6` – `28` | 圆角 pt（默认 `18`） |
| `fillOpacity` | `Double` | `0.08` – `1.0` | 玻璃填充透明度（默认 `0.62`） |
| `fillColorHex` / `borderColorHex` / `accentColorHex` / `textColorHex` | `String?` | `#RRGGBB` | 自定义底色 / 边框 / 强调 / 正文色 |
| `borderWidth` | `Double` | `0.0` – `2.5` | 边框线宽 pt（默认 `0.8`） |
| `showAuthorAndLikes` | `Bool` | `true` / `false` | 是否显示作者与点赞数（默认 `true`） |
| `headerTitle` | `String?` | 1–16 字 | 栏目标题（默认 `"本章说"`） |
| **`customCSS`** | `String?` | 原生 CSS | **优先推荐**：章末热评栏容器样式覆盖 |
| `decorationSVG` | `String?` | 内联 `<svg ...>` | 可选辅助：右上角花装饰矢量图 |

---

### 3.6 `headerFooter` 与 `typographyPreset`

- **`headerFooter`**：
  - `headerLeft` / `headerCenter` / `headerRight`、`footerLeft` / `footerCenter` / `footerRight`：`"none"` \| `"bookTitle"` \| `"chapterTitle"` \| `"progressPercent"` \| `"pageNumber"` \| `"time"` \| `"battery"` \| `"timeAndBattery"`
  - `fontSize`（`6`–`24`，推荐 `10.5`–`12`）、`opacity`（`0.0`–`1.0`，推荐 `0.42`–`0.58`）、`showHeaderDivider`（`Bool`）、`chromeStyle`（`"minimal"` \| `"glassCapsule"`）、`progressBarStyle`（`"hairline"` \| `"chapterTicks"` \| `"hidden"`）
- **`typographyPreset`（可选）**：
  - `fontFamily`（`"system"` \| `"pingfang"` \| `"songti"` \| `"kaiti"`）、`customFontPostScriptName`（`String?`，搭配 `.qtheme` 内 `fonts/*.ttf` 自动注册绑定）、`fontSize`（`12`–`40`，推荐 `18`–`21`）、`lineSpacing`（`0`–`40`，推荐 `9`–`13`）、`paragraphSpacing`（`0`–`60`，推荐 `12`–`18`）、`horizontalMargin` / `leftMargin` / `rightMargin`（`8`–`100`，推荐 `20`–`26`）、`verticalMarginTop` / `verticalMarginBottom`（`0`–`64`，推荐 `12`–`20`）、`letterSpacing`（`-1`–`8`，推荐 `0.2`–`0.6`）、`firstLineIndentEnabled`（`Bool`）、`textAlignment`（`"justified"` \| `"leading"`）

---

## 四、`iconOverrides` 全量 68 个全站图标槽位清单

每个槽位值结构：
```json
{
  "symbolName": "book.closed.fill",
  "imageFilename": null,
  "selectedImageFilename": null,
  "darkImageFilename": null,
  "darkSelectedImageFilename": null,
  "useOriginalColors": false
}
```
- **纯 JSON 主题**：只填真实存在的 iOS SF Symbols `symbolName`（严禁编造不存在的符号名如 `compass`/`anchor`/`scroll`，填错会自动回退默认符号），图片字段置 `null` 或省略；**未填写的槽位自动保持默认图标，100% 兼容旧 40 槽主题包**。
- **`.qtheme` ZIP 主题**：可放透明 PNG 到 `assets/` 并填 `imageFilename`（彩色贴纸设 `useOriginalColors: true`，单色剪影随强调色设 `false`）；底部 5 个 Tab 槽位支持 **4 态 PNG**（浅未选 / 浅选中 / 深未选 / 深选中），建议 `128×128px` 或 `256×256px` 且图案占画布 `80%–90%`。

### 全量 68 个精确 Key（按 5 大分组）

| 分组 | 精确 Key | 界面位置 | 默认 SF Symbol |
| :--- | :--- | :--- | :--- |
| **1. 底部导航栏（5）** | `tabBookshelf` | 书架（兼听书迷你窗阅读态） | `books.vertical.fill` |
| | `tabDiscover` | 发现 | `safari` |
| | `tabJournal` | 手账 | `chart.bar.xaxis` |
| | `tabSettings` | 设置 | `gearshape` |
| | `tabSearch` | 搜索 | `magnifyingglass` |
| **2. 书架·发现·手帐（11）** | `bookshelfImport` | 书架导入书籍 | `plus` |
| | `bookshelfRadar` | 追更雷达 | `dot.radiowaves.left.and.right` |
| | `bookshelfStats` | 书架跳转阅读手账 | `chart.bar.xaxis` |
| | `bookshelfMore` | 书架右上角更多菜单 | `ellipsis` |
| | `discoverFilter` | 发现页分类筛选 | `line.3.horizontal.decrease.circle` |
| | `discoverSort` | 发现页聚合书源排序 | `arrow.up.arrow.down` |
| | `discoverManage` | 发现页管理书源 | `slider.horizontal.3` |
| | `journalAddWidget` | 手帐添加小组件 | `plus` |
| | `journalEditLayout` | 手帐编辑布局 | `square.grid.2x2` |
| | `journalTools` | 手帐工具箱菜单 | `sparkles.rectangle.stack` |
| | `journalCalendar` | 手帐阅读日历开关 | `calendar` |
| **3. 阅读与听书（20）** | `readerBack` | 阅读页返回 | `chevron.left` |
| | `readerAutoPage` | 自动翻页 | `play.circle` |
| | `readerSearch` | 书内搜索 | `magnifyingglass` |
| | `readerSourceSwitch` | 切换书源 | `arrow.triangle.2.circlepath` |
| | `readerBookmark` | 书签 | `bookmark` |
| | `readerTOC` | 章节目录 | `list.bullet` |
| | `readerComments` | 本章说 / 章评 | `bubble.left.and.bubble.right` |
| | `readerTTS` | 听书（兼迷你窗听书态） | `headphones` |
| | `readerNight` | 日夜切换 | `moon.fill` |
| | `readerTypography` | 排版设置 | `textformat.size` |
| | `readerAI` | AI 伴读 | `sparkles` |
| | `readerHighlight` | 正文高亮 | `highlighter` |
| | `readerMore` | 阅读器右上角更多菜单 | `ellipsis` |
| | `readerSplitCompanion` | 双栏/分屏伴读 | `rectangle.split.2x1` |
| | `readerRefresh` | 刷新当前章节 | `arrow.clockwise` |
| | `audioVoiceEngine` | 听书控制台 · 音色引擎 | `person.wave.2` |
| | `audioEnhance` | 听书控制台 · 跳过与增强 | `slider.horizontal.3` |
| | `audioAmbient` | 听书控制台 · 伴读白噪音 | `waveform` |
| | `audioSleepTimer` | 听书控制台 · 睡眠定时 | `moon.zzz` |
| | `audioTOC` | 听书控制台 · 剧集/目录 | `list.bullet` |
| **4. 设置功能入口（23）** | `settingsTheme` | 外观与主题 | `paintpalette` |
| | `settingsSources` | 开源书源 3.0 | `doc.text.magnifyingglass` |
| | `settingsAPI` | 自有后端 API | `server.rack` |
| | `settingsOPDS` | 私有书库 OPDS | `books.vertical.circle` |
| | `settingsTypography` | 默认正文排版与翻页 | `textformat.size` |
| | `settingsEyeCare` | 护眼模式 | `eye.circle` |
| | `settingsSceneAutomation` | 昼夜自动换肤与布局 | `sun.and.horizon.fill` |
| | `settingsLaunchAnimation` | 启动、加载与白噪音 | `sparkles.tv` |
| | `settingsTTS` | 听书引擎与 AI 语音 | `headphones` |
| | `settingsAI` | AI 伴读助手 | `sparkles` |
| | `settingsNotes` | 书房摘录与划线本 | `quote.opening` |
| | `settingsReplace` | 正文净化规则 | `wand.and.stars` |
| | `settingsHighlight` | 正文高亮规则 | `highlighter` |
| | `settingsContextualTypesetting` | 语境排版 | `sparkles.rectangle.stack` |
| | `settingsSmartFormat` | 网文智能排版净化 | `text.alignleft` |
| | `settingsICloud` | iCloud 跨设备同步 | `icloud.fill` |
| | `settingsWebDAV` | WebDAV 云备份 | `externaldrive.badge.icloud` |
| | `settingsWiFi` | 局域网 Wi-Fi 传书 | `wifi` |
| | `settingsDownloads` | 离线下载中心 | `arrow.down.circle` |
| | `settingsChapterCache` | 章节缓存 | `square.stack.3d.down.right` |
| | `settingsStorage` | 缓存与存储空间 | `internaldrive` |
| | `settingsPrivacy` | 书房隐私锁 | `faceid` |
| | `settingsLogs` | 诊断与运行日志 | `stethoscope` |
| **5. 外观与主题目录（9）** | `themeSwitcher` | 主题切换 | `square.grid.2x2.fill` |
| | `themeReaderStyle` | 阅读界面 | `book.pages` |
| | `themeTabIcons` | Tab 栏与全站图标 | `app.badge.checkmark` |
| | `themeBookshelfCover` | 书架与默认封面 | `books.vertical` |
| | `themePageWallpaper` | 页面壁纸与混色光晕 | `photo.on.rectangle.angled` |
| | `themeCardAppearance` | 卡片背景与九宫格 | `rectangle.3.group` |
| | `themeAssetLibrary` | 主题素材库 | `photo.stack` |
| | `themePhotoWizard` | 照片一键生成主题 | `wand.and.stars` |
| | `themeImportPack` | 导入主题包 | `square.and.arrow.down` |

---

## 五、原生 CSS 优先渲染引擎规范与配方库（零 WebView，120Hz）

### 5.1 全部 CSS 字段与可用选择器

| CSS 字段 | 支持的选择器 | 优先级说明 |
| :--- | :--- | :--- |
| `chapterTitleCSS` | 裸声明、`.chapter-title`、`.chapter-kicker`（别名 `.kicker`）、`::before` / `::after` | 优先于 `chapterTitle.decoration` |
| `commentBubbleCSS` | 裸声明、`.comment-bubble`、`::before` / `::after` | 优先于 `commentStyle.bubbleStyle` |
| `godCommentCSS` | 裸声明、`.god-comment`、`.god-comment-tag`（别名 `.tag`）、`.god-comment-text`（别名 `.text`）、`::before` / `::after` | 优先于 `commentStyle.godCommentStyle` |
| `settingsCard.ornamentCSS` | 裸声明、`.card-ornament`、`.ornament`（也兼容素材库 CSS 作用域） | **优先于 `decorationSVG`**；角花位置跟随 `decorationPosition` |
| `settingsCard.iconBadgeCSS` | 裸声明、`.icon-badge`、`.card-icon`（也兼容素材库 CSS 作用域） | **优先于 `iconBadgeStyle`**；`color` 控制符号前景色 |
| `settingsCard.customCSS` | 裸声明、`.card`、`.settings-card`；可选内嵌 `.card-ornament`/`.ornament`、`.icon-badge`/`.card-icon` | 卡片整体盒模型覆盖（圆角限幅 `4`–`32pt`，线宽上限 `3pt`） |
| `commentStyle.chapterBar.customCSS` | 裸声明、`.card`、`.settings-card`、`.god-comment` | 章末热评栏外框覆盖 |
| **通用深色覆盖（全字段）** | `.dark { ... }`、`.dark .xxx { ... }` 或 `@media (prefers-color-scheme: dark) { ... }` | 浅色先应用、深色后覆盖 |

### 5.2 全部支持的 CSS 属性（严格白名单）

- **颜色与变量**：`var(--accent)`（主强调色）、`var(--ink)`（主墨色）、`var(--ink-secondary)`（次级墨色，**注意不是 `--secondary-ink`**）、`var(--paper)`（纸面/卡片底色）、`currentColor`（映射到主强调色）、`#RGB`/`#RRGGBB`/`rgb()`/`rgba()`/`transparent`。
- **背景与渐变**：`background`、`background-color`、`linear-gradient(角度deg, 色1, 色2, ...)`
- **文字排版**：`color`、`font-size`（`px`/`pt`/`em`/`%`，范围 `6`–`54pt`）、`font-weight`（`100`–`900` / `normal` / `medium` / `semibold` / `bold`）、`font-style`（`italic` / `normal`）、`font-family`（`serif`/`songti`/`宋体`、`kaiti`/`楷体`、`fangsong`/`仿宋`、`sans-serif`/`heiti`/`pingfang`/`黑体`、`monospace`）、`letter-spacing`、`line-height`、`text-align`（`left`/`center`/`right`）、`opacity`、`vertical-align`（`super`/`sub`/`baseline`）
- **盒模型、边框与阴影**：`border`、`border-top`/`right`/`bottom`/`left`（支持 `solid`/`dashed`/`dotted`/`double`/`none`）、`border-width`、`border-color`、`border-style`、`border-radius`（`999px` 自动胶囊）、`padding`、`margin`、`box-shadow`
- **显式尺寸与微调**：`width`（`10`–`160pt`，角花限幅 `8`–`88pt`）、`min-width`、`height`（`10`–`120pt`，角花顶边限幅 `4`–`36pt`）、`min-height`、`text-offset-x` / `text-offset-y`（`-36`–`36pt`）、`transform`（`scale(0.5~2.5)`、`translate`/`translateX`/`translateY`）
- **伪元素与内容**：`::before` / `::after` 支持 `content: "符号或文本";` 与 `color: ...;`（角花 `ornamentCSS` 也可借此渲染 `✦`、`◈`、`✿` 等极简字符印记，完全无需 SVG！）
- **辅助 SVG / 栅格底图（仅在纯 CSS 不够用时）**：
  - `background-image: url("data:image/svg+xml,<svg ...>...</svg>");`（支持 `;utf8,` 或 `;base64,`）或 Base64 栅格图 `data:image/png;base64,...`（单条 ≤ `8 MB`）
  - `background-size`（`cover` / `contain` / `auto` / `100% 100%` / 显式 `Wpx Hpx`）、`background-position`、`background-repeat`、`svg-cap-insets`（九宫格拉伸保护边：`上 右 下 左`）

### 5.3 CSS 优先实战配方库（Cookbook）

1. **纯 CSS 卡片角花（`ornamentCSS`）—— 零 SVG 实现三种高级质感**：
   ```css
   /* 方案 1：古籍折角线框（配 decorationPosition: "topTrailing"） */
   .card-ornament { width: 18px; height: 18px; border-top: 2px solid var(--accent); border-right: 2px solid var(--accent); opacity: 0.62; }

   /* 方案 2：液态柔光角晕 */
   .card-ornament { width: 46px; height: 46px; background: linear-gradient(135deg, var(--accent), transparent); border-radius: 999px; opacity: 0.24; }

   /* 方案 3：极简字符角章（零 SVG） */
   .card-ornament { width: 24px; height: 24px; border: 1.2px double var(--accent); border-radius: 6px; opacity: 0.7; }
   .card-ornament::before { content: "✦"; color: var(--accent); }
   ```
2. **纯 CSS 图标底座（`iconBadgeCSS`）**：
   ```css
   /* 流光渐变方圆底座 */
   .icon-badge { background: linear-gradient(135deg, var(--accent), rgba(140, 140, 160, 0.20)); border-radius: 10px; color: #FFFFFF; }
   .dark .icon-badge { background: linear-gradient(135deg, var(--accent), rgba(255, 255, 255, 0.12)); color: #111615; }

   /* 朱砂双线印章底座 */
   .icon-badge { background: rgba(184, 74, 39, 0.10); border: 1.5px double var(--accent); border-radius: 8px; color: var(--accent); }
   ```
3. **纯 CSS 章节标题（`chapterTitleCSS`，零 SVG 已极具书卷气）**：
   ```css
   .chapter-kicker { font-size: 11.5px; letter-spacing: 2.5px; color: var(--accent); text-align: center; margin-bottom: 6px; }
   .chapter-title { font-family: songti; font-size: 24px; font-weight: 700; text-align: center; color: var(--ink); padding: 8px 14px 12px 14px; border-bottom: 1.5px double var(--accent); background: linear-gradient(180deg, transparent, rgba(15, 118, 110, 0.06)); border-radius: 8px; }
   .dark .chapter-title { background: linear-gradient(180deg, transparent, rgba(94, 234, 212, 0.08)); }
   ```
4. **CSS 优先 + 极简 SVG 辅助（仅在需要异形轮廓时）**：
   - 如需在纯 CSS 章节标题底边加一条 180×14 菱形细纹，仅把 2 行 `<path>` 的极简 SVG 放进 `background-image: url("data:image/svg+xml,...")`，其余排版、颜色、间距、深色适配全部由 CSS 控制。

### 5.4 SVG 安全边界（使用辅助 SVG 时必须遵守）

- 单条 SVG `≤ 32 KB`（建议 `≤ 4 KB`），必须包含明确 `viewBox="0 0 W H"`；
- 严禁 `<script`、`<foreignObject`、`javascript:` 与外网 `http://` / `https://` URL（仅允许标准 `xmlns="http://www.w3.org/2000/svg"` 与 `xlink` 命名空间）；
- 严禁写死单一黑白颜色，优先使用 `var(--accent)` / `var(--ink)` / `var(--ink-secondary)` / `var(--paper)`。

---

## 六、配套动效、白噪音与手帐小组件规范

### 6.1 启动动画 `launch.guanyesplash` 与加载动画 `loader.guanyeloader`

- `kind` 推荐 `"htmlBundle"`（离线沙箱，严禁外链，CSP `default-src 'none'; connect-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:`）；**优先使用纯 CSS `@keyframes` 动画**，仅图标主体用极简内联 SVG。
- 启动动画注入变量：`--accent`、`--bg`、`--ink`、`--ink-secondary`；占位符：`{{accent}}`、`{{bg}}`、`{{ink}}`、`{{inkSecondary}}`、`{{appName}}`；`suggestedDuration` 推荐 `1.6`–`2.4`。
- 加载动画（≤ 128 KB）注入变量：`--accent`、`--bg`、`--ink`；画布透明正方形（`30pt`/`44pt`/`60pt`）。

### 6.2 配套伴读白噪音（`bundle.json` / `ambient/`）

- 推荐通过 `bundle.json` 绑定零体积内置离线环境音（用户切换主题时自动切换音源，不强行打开已关闭的总开关）：
  ```json
  { "formatVersion": 2, "builtInSplashID": null, "builtInLoaderID": null, "builtInAmbientID": "builtin.ambient.nightRain" }
  ```
  可用 ID：`"builtin.ambient.nightRain"`（听雨书斋）｜`"builtin.ambient.fireplace"`（松木炉火）｜`"builtin.ambient.oceanWave"`（远洋海浪）｜`"builtin.ambient.breezeLeaves"`（竹林清风）。
- 或在 `.qtheme` 的 `ambient/` 放入 1 条循环音频（`mp3`/`m4a`/`wav`/`aac`/`caf`/`aiff`，≤ `20 MB`）。

### 6.3 配套手帐小组件 `*.guanyewidget.json`（放 `widgets/` 目录，最多 24 个）

支持两种引擎，**优先纯 HTML+CSS（`engine: "html"`）**（严格禁用 `<script>` 与外链，通过 `@media (prefers-color-scheme: dark)` 适配深色）或原生积木（`engine: "declarative"`）：

```json
{
  "schemaVersion": 1,
  "id": "widget.celadon.daily",
  "name": "青瓷今日手账",
  "author": "AI 主题工坊",
  "version": "1.0",
  "summary": "纯 CSS 双模阅读时长与连续打卡卡片",
  "engine": "html",
  "supportedSizes": ["small", "medium", "large"],
  "defaultSize": "medium",
  "accentHex": "#0F766E",
  "backgroundHex": null,
  "useLiquidGlass": true,
  "blocks": [],
  "htmlTemplate": "<div class=\"card\"><div class=\"head\"><span>{{monthLabel}}</span><span>{{todayDate}}</span></div><div class=\"num\">{{todayMinutes}}<small>分钟</small></div><div class=\"bar\"><i style=\"width:{{goalProgress}}%\"></i></div><div class=\"foot\"><span>连续 {{streakDays}} 天</span><span>藏书 {{booksCount}} 本</span></div></div>",
  "cssTemplate": ".card{height:100%;box-sizing:border-box;padding:15px;display:flex;flex-direction:column;justify-content:space-between;color:var(--ink);font-family:\"Songti SC\",-apple-system,serif}.head,.foot{display:flex;justify-content:space-between;font-size:10px;color:var(--ink-secondary)}.num{font-size:34px;font-weight:700;color:var(--accent)}.num small{font-size:12px;margin-left:4px;color:var(--ink-secondary)}.bar{height:5px;border-radius:999px;background:var(--ring-track);overflow:hidden}.bar i{display:block;height:100%;background:var(--accent);border-radius:999px}"
}
```

**手帐 HTML 模板全部可用变量**（自动 HTML 转义）：
- 数值与文案：`{{todayMinutes}}`、`{{goalMinutes}}`、`{{goalProgress}}`（百分比数字）、`{{streakDays}}`、`{{longestStreakDays}}`、`{{totalMinutes}}`、`{{totalHours}}`、`{{weekTotalMinutes}}`、`{{booksCount}}`、`{{notesCount}}`、`{{recentBookTitle}}`、`{{latestQuote}}`、`{{topMediaLabel}}`、`{{topMediaPercent}}`、`{{todayDate}}`、`{{monthLabel}}`
- 内置安全片段：`{{progressRingSVG}}`、`{{weekSparklineSVG}}`、`{{miniHeatmapHTML}}`
- 注入 CSS 变量：`--accent`、`--ink`、`--ink-secondary`、`--border`、`--ring-track`、`--bar-muted`

---

## 七、`.qtheme` 一体包结构、导入方式与排错自检

### 7.1 `.qtheme` 一体包目录（标准 ZIP，≤ 128 文件、解压 ≤ 80 MB、禁 `../`）

```text
我的主题.qtheme
├── theme.json                 # 必填：Schema v5 主清单
├── assets/                    # 可选：双模壁纸、九宫格卡片图、默认封面池、4态 PNG 图标
├── splash/                    # 可选：.guanyesplash / .mp4 / .gif / .html
├── loader/                    # 可选：.guanyeloader / .gif / .png / .html
├── ambient/                   # 可选：伴读白噪音音频（≤ 20 MB）
├── widgets/                   # 可选：*.guanyewidget.json（≤ 24 个）
├── fonts/                     # 可选：.ttf / .otf / .ttc（≤ 8 个，单文件 ≤ 25 MB）
└── bundle.json                # 可选：内置动效/内置白噪音绑定元数据
```

- **素材库自动归类**：导入后所有壁纸、底纹、图标、SVG 与 CSS（含 `ornamentCSS` / `iconBadgeCSS`）均自动按主题名归档到「外观与主题 → 主题素材库」独立折叠组。
- **3 种导入入口**：① 文件导入 `.qtheme` / `.qthemeset` / `.zip` / `.red` / `.qitheme` / `.qipreset` / `.styles`；②「外观与主题 → 右上角菜单 → 粘贴主题口令 / AI JSON」（自动剥离 Markdown 代码围栏）；③ 独立单文件导入。

### 7.2 输出前自检与常见排错表

| 检查项 / 常见踩坑 | 正确做法 |
| :--- | :--- |
| 次级文字 CSS 变量写错成 `--secondary-ink` | 必须写 **`var(--ink-secondary)`** |
| CSS 与 SVG 同时写导致角花看不到 SVG | **CSS 优先**：`ornamentCSS` 非空会覆盖 `decorationSVG`；二选一即可 |
| 深色模式白底黑字 / 对比度发灰 | 必须写全 `dark*Hex`、`readerPaper.linkPaperColors: true` 及 CSS `.dark { ... }` |
| AI 编造不存在的 SF Symbol 导致回退默认图标 | 仅使用第四章表内或 iOS 官方标准 SF Symbol 名称 |
| 纯 JSON 主题填了不存在的 `*Filename` | 无打包图片时所有 `*Filename` 务必填 `null`，用 `canvasGlowIntensity` + `readerPaper.texture` + 纯 CSS 营造质感 |
| 压缩包报「不安全的路径结构」 | 禁止绝对路径、符号链接或 `../`，资源放同级 `assets/` 且 JSON 内只写纯文件名 |

---

## 八、完整参考模板（CSS 优先 · Schema v5 全量示例）

可直接作为 Few-Shot 示例附给 AI（展示 **纯 CSS 优先** 的角花、图标底座、章节标题、段评、神评与顶部混色光晕，零外部图片即可直接粘贴导入）：

```json
{
  "id": "8F3C2E10-4A7B-4D1E-9F2A-112233445566",
  "version": 5,
  "name": "烟雨青瓷",
  "tagline": "天青釉色、宣纸纤维与纯 CSS 折角书框",
  "isBuiltIn": false,
  "baseSkin": "mistCeladon",
  "surfaceTokens": {
    "canvasTint": { "light": "#F3F8F6", "dark": "#0B1312" },
    "glassTint": { "light": "#0F766E", "dark": "#2DD4BF" },
    "cardSurface": { "light": "#FFFFFF", "dark": "#13201E" },
    "cardBorder": { "light": "#D2E4DE", "dark": "#213834" },
    "specularHighlightEnabled": true,
    "specularRimIntensity": 0.28
  },
  "chrome": {
    "accentHex": "#0F766E",
    "darkAccentHex": "#5EEAD4",
    "canvasTintHex": "#F3F8F6",
    "darkCanvasTintHex": "#0B1312",
    "cardSurfaceHex": "#FFFFFF",
    "darkCardSurfaceHex": "#13201E",
    "inkPrimaryHex": "#162421",
    "darkInkPrimaryHex": "#D9EBE6",
    "cardBorderHex": "#D2E4DE",
    "darkCardBorderHex": "#213834",
    "canvasGlowIntensity": 0.42,
    "backgroundImageFilename": null,
    "darkBackgroundImageFilename": null,
    "backgroundBlur": 0,
    "backgroundOverlayOpacity": 0.65,
    "cardCornerRadius": 20,
    "cardOpacity": 0.96,
    "glassStyle": "regular",
    "glassTintHex": "#0F766E",
    "darkGlassTintHex": "#2DD4BF",
    "glassTintOpacity": 0.1,
    "titleFontStyle": "bookSerif",
    "listDensity": "standard",
    "settingsCard": {
      "iconBadgeStyle": "tintedRounded",
      "iconBadgeCSS": ".icon-badge { background: linear-gradient(135deg, rgba(15, 118, 110, 0.16), rgba(15, 118, 110, 0.05)); border: 1px solid rgba(15, 118, 110, 0.28); border-radius: 10px; color: var(--accent); }\n.dark .icon-badge { background: linear-gradient(135deg, rgba(94, 234, 212, 0.20), rgba(94, 234, 212, 0.06)); border: 1px solid rgba(94, 234, 212, 0.30); color: var(--accent); }",
      "ornamentCSS": ".card-ornament { width: 18px; height: 18px; border-top: 1.8px solid var(--accent); border-right: 1.8px solid var(--accent); opacity: 0.55; }",
      "decorationSVG": null,
      "decorationPosition": "topTrailing",
      "titleColorHex": null,
      "subtitleColorHex": null,
      "cardTintHex": null,
      "cardOpacity": 1.0,
      "borderColorHex": null,
      "borderWidth": 0.8,
      "backgroundImageFilename": null,
      "backgroundImageOpacity": 0.24,
      "customCSS": ".card { border-radius: 20px; border: 0.8px solid rgba(15, 118, 110, 0.18); }\n.dark .card { border: 0.8px solid rgba(94, 234, 212, 0.20); }"
    }
  },
  "readerPaper": {
    "backgroundImageFilename": null,
    "darkBackgroundImageFilename": null,
    "backgroundBlur": 0,
    "backgroundTileMode": false,
    "backgroundOverlayOpacity": 0.65,
    "texture": "xuanPaper",
    "textureIntensity": 0.26,
    "linkPaperColors": true,
    "lightBackgroundHex": "#F1F6F3",
    "lightTextHex": "#1B2A25",
    "darkBackgroundHex": "#0C1412",
    "darkTextHex": "#CFE2DC",
    "dialogueColorHex": "#0F766E",
    "ttsHighlightStyle": "tintPill",
    "ttsHighlightHex": "#0F766E"
  },
  "chapterTitle": {
    "alignment": "center",
    "sizeDelta": 6,
    "colorHex": null,
    "decoration": "doubleBookLine",
    "topSpacing": 12,
    "bottomSpacing": 22,
    "splitChapterNumber": true,
    "fontFamily": "songti",
    "isBold": true,
    "dropCapEnabled": false
  },
  "commentStyle": {
    "bubbleStyle": "capsule",
    "bubbleFillHex": null,
    "bubbleTextHex": null,
    "bubbleBorderHex": null,
    "bubbleCornerRadius": 9,
    "bubbleFontScale": 0.72,
    "bubbleOpacity": 0.95,
    "bubbleShowIcon": false,
    "bubbleScale": 1.0,
    "bubbleWidth": 0,
    "bubbleHeight": 0,
    "bubbleTextSize": 0,
    "bubbleTextOffsetX": 0,
    "bubbleTextOffsetY": 0,
    "bubbleBaselineOffset": 0,
    "minHotCommentCount": 1,
    "godCommentStyle": "tintedCard",
    "chapterBar": {
      "isEnabled": true,
      "style": "liquidGlass",
      "previewCount": 3,
      "cornerRadius": 18,
      "fillOpacity": 0.62,
      "fillColorHex": null,
      "borderColorHex": null,
      "borderWidth": 0.8,
      "accentColorHex": null,
      "textColorHex": null,
      "showAuthorAndLikes": true,
      "headerTitle": "本章说",
      "decorationSVG": null,
      "customCSS": ".card { border: 0.8px solid rgba(15, 118, 110, 0.22); border-radius: 18px; }\n.dark .card { border: 0.8px solid rgba(94, 234, 212, 0.24); }"
    }
  },
  "headerFooter": {
    "headerLeft": "chapterTitle",
    "headerCenter": "none",
    "headerRight": "progressPercent",
    "footerLeft": "pageNumber",
    "footerCenter": "none",
    "footerRight": "timeAndBattery",
    "fontSize": 11,
    "opacity": 0.46,
    "showHeaderDivider": false,
    "chromeStyle": "minimal",
    "progressBarStyle": "hairline"
  },
  "typographyPreset": {
    "fontFamily": "songti",
    "customFontPostScriptName": null,
    "fontSize": 19,
    "lineSpacing": 11,
    "paragraphSpacing": 14,
    "horizontalMargin": 22,
    "leftMargin": 22,
    "rightMargin": 22,
    "firstLineIndentEnabled": true,
    "letterSpacing": 0.4,
    "verticalMarginTop": 16,
    "verticalMarginBottom": 14,
    "textAlignment": "justified"
  },
  "chapterTitleCSS": ".chapter-kicker { font-size: 12px; letter-spacing: 2.2px; color: var(--accent); text-align: center; margin-bottom: 6px; }\n.chapter-title { font-family: songti; font-size: 24px; font-weight: 700; text-align: center; color: var(--ink); padding: 8px 14px 12px 14px; border-bottom: 1.5px double var(--accent); background: linear-gradient(180deg, transparent, rgba(15, 118, 110, 0.05)); border-radius: 8px; }\n.dark .chapter-title { background: linear-gradient(180deg, transparent, rgba(94, 234, 212, 0.08)); }",
  "commentBubbleCSS": ".comment-bubble { color: var(--accent); font-size: 12px; font-weight: 600; padding: 2px 7px; border-radius: 999px; background-color: rgba(15, 118, 110, 0.10); border: 0.8px solid rgba(15, 118, 110, 0.28); }\n.dark .comment-bubble { background-color: rgba(94, 234, 212, 0.14); border: 0.8px solid rgba(94, 234, 212, 0.32); }",
  "godCommentCSS": ".god-comment { background-color: rgba(15, 118, 110, 0.07); border-left: 2.5px solid var(--accent); border-radius: 12px; padding: 10px 12px; }\n.god-comment-tag { color: var(--accent); font-size: 11px; font-weight: 600; }\n.god-comment-text { color: var(--ink); font-size: 13px; line-height: 1.5; }\n.dark .god-comment { background-color: rgba(94, 234, 212, 0.09); }",
  "iconOverrides": {
    "tabBookshelf": { "symbolName": "book.closed.fill", "imageFilename": null, "useOriginalColors": false },
    "tabDiscover": { "symbolName": "safari.fill", "imageFilename": null, "useOriginalColors": false },
    "tabJournal": { "symbolName": "chart.bar.xaxis", "imageFilename": null, "useOriginalColors": false },
    "tabSettings": { "symbolName": "slider.horizontal.3", "imageFilename": null, "useOriginalColors": false },
    "tabSearch": { "symbolName": "magnifyingglass", "imageFilename": null, "useOriginalColors": false },
    "bookshelfImport": { "symbolName": "plus.circle.fill", "imageFilename": null, "useOriginalColors": false },
    "bookshelfRadar": { "symbolName": "dot.radiowaves.left.and.right", "imageFilename": null, "useOriginalColors": false },
    "bookshelfStats": { "symbolName": "chart.bar.xaxis", "imageFilename": null, "useOriginalColors": false },
    "bookshelfMore": { "symbolName": "ellipsis.circle", "imageFilename": null, "useOriginalColors": false },
    "discoverFilter": { "symbolName": "line.3.horizontal.decrease.circle", "imageFilename": null, "useOriginalColors": false },
    "discoverSort": { "symbolName": "arrow.up.arrow.down", "imageFilename": null, "useOriginalColors": false },
    "discoverManage": { "symbolName": "slider.horizontal.3", "imageFilename": null, "useOriginalColors": false },
    "journalAddWidget": { "symbolName": "plus.circle.fill", "imageFilename": null, "useOriginalColors": false },
    "journalEditLayout": { "symbolName": "square.grid.2x2", "imageFilename": null, "useOriginalColors": false },
    "journalTools": { "symbolName": "sparkles.rectangle.stack", "imageFilename": null, "useOriginalColors": false },
    "journalCalendar": { "symbolName": "calendar", "imageFilename": null, "useOriginalColors": false },
    "readerBack": { "symbolName": "chevron.left", "imageFilename": null, "useOriginalColors": false },
    "readerAutoPage": { "symbolName": "play.circle", "imageFilename": null, "useOriginalColors": false },
    "readerSearch": { "symbolName": "magnifyingglass", "imageFilename": null, "useOriginalColors": false },
    "readerSourceSwitch": { "symbolName": "arrow.triangle.2.circlepath", "imageFilename": null, "useOriginalColors": false },
    "readerBookmark": { "symbolName": "bookmark.fill", "imageFilename": null, "useOriginalColors": false },
    "readerTOC": { "symbolName": "list.bullet", "imageFilename": null, "useOriginalColors": false },
    "readerComments": { "symbolName": "bubble.left.and.bubble.right", "imageFilename": null, "useOriginalColors": false },
    "readerTTS": { "symbolName": "headphones", "imageFilename": null, "useOriginalColors": false },
    "readerNight": { "symbolName": "moon.stars.fill", "imageFilename": null, "useOriginalColors": false },
    "readerTypography": { "symbolName": "textformat.size", "imageFilename": null, "useOriginalColors": false },
    "readerAI": { "symbolName": "sparkles", "imageFilename": null, "useOriginalColors": false },
    "readerHighlight": { "symbolName": "highlighter", "imageFilename": null, "useOriginalColors": false },
    "readerMore": { "symbolName": "ellipsis.circle", "imageFilename": null, "useOriginalColors": false },
    "readerSplitCompanion": { "symbolName": "rectangle.split.2x1", "imageFilename": null, "useOriginalColors": false },
    "readerRefresh": { "symbolName": "arrow.clockwise", "imageFilename": null, "useOriginalColors": false },
    "audioVoiceEngine": { "symbolName": "person.wave.2", "imageFilename": null, "useOriginalColors": false },
    "audioEnhance": { "symbolName": "slider.horizontal.3", "imageFilename": null, "useOriginalColors": false },
    "audioAmbient": { "symbolName": "waveform", "imageFilename": null, "useOriginalColors": false },
    "audioSleepTimer": { "symbolName": "moon.zzz", "imageFilename": null, "useOriginalColors": false },
    "audioTOC": { "symbolName": "list.bullet", "imageFilename": null, "useOriginalColors": false },
    "settingsTheme": { "symbolName": "paintpalette.fill", "imageFilename": null, "useOriginalColors": false },
    "settingsSources": { "symbolName": "doc.text.magnifyingglass", "imageFilename": null, "useOriginalColors": false },
    "settingsAPI": { "symbolName": "server.rack", "imageFilename": null, "useOriginalColors": false },
    "settingsOPDS": { "symbolName": "books.vertical.circle", "imageFilename": null, "useOriginalColors": false },
    "settingsTypography": { "symbolName": "character.book.closed.fill", "imageFilename": null, "useOriginalColors": false },
    "settingsEyeCare": { "symbolName": "eye.circle.fill", "imageFilename": null, "useOriginalColors": false },
    "settingsSceneAutomation": { "symbolName": "sun.and.horizon.fill", "imageFilename": null, "useOriginalColors": false },
    "settingsLaunchAnimation": { "symbolName": "sparkles.tv", "imageFilename": null, "useOriginalColors": false },
    "settingsTTS": { "symbolName": "headphones.circle.fill", "imageFilename": null, "useOriginalColors": false },
    "settingsAI": { "symbolName": "sparkles", "imageFilename": null, "useOriginalColors": false },
    "settingsNotes": { "symbolName": "quote.opening", "imageFilename": null, "useOriginalColors": false },
    "settingsReplace": { "symbolName": "wand.and.stars", "imageFilename": null, "useOriginalColors": false },
    "settingsHighlight": { "symbolName": "highlighter", "imageFilename": null, "useOriginalColors": false },
    "settingsContextualTypesetting": { "symbolName": "sparkles.rectangle.stack", "imageFilename": null, "useOriginalColors": false },
    "settingsSmartFormat": { "symbolName": "text.alignleft", "imageFilename": null, "useOriginalColors": false },
    "settingsICloud": { "symbolName": "icloud.fill", "imageFilename": null, "useOriginalColors": false },
    "settingsWebDAV": { "symbolName": "externaldrive.badge.icloud", "imageFilename": null, "useOriginalColors": false },
    "settingsWiFi": { "symbolName": "wifi", "imageFilename": null, "useOriginalColors": false },
    "settingsDownloads": { "symbolName": "arrow.down.circle.fill", "imageFilename": null, "useOriginalColors": false },
    "settingsChapterCache": { "symbolName": "square.stack.3d.down.right", "imageFilename": null, "useOriginalColors": false },
    "settingsStorage": { "symbolName": "internaldrive", "imageFilename": null, "useOriginalColors": false },
    "settingsPrivacy": { "symbolName": "faceid", "imageFilename": null, "useOriginalColors": false },
    "settingsLogs": { "symbolName": "stethoscope", "imageFilename": null, "useOriginalColors": false },
    "themeSwitcher": { "symbolName": "square.grid.2x2.fill", "imageFilename": null, "useOriginalColors": false },
    "themeReaderStyle": { "symbolName": "book.pages", "imageFilename": null, "useOriginalColors": false },
    "themeTabIcons": { "symbolName": "app.badge.checkmark", "imageFilename": null, "useOriginalColors": false },
    "themeBookshelfCover": { "symbolName": "books.vertical", "imageFilename": null, "useOriginalColors": false },
    "themePageWallpaper": { "symbolName": "photo.on.rectangle.angled", "imageFilename": null, "useOriginalColors": false },
    "themeCardAppearance": { "symbolName": "rectangle.3.group", "imageFilename": null, "useOriginalColors": false },
    "themeAssetLibrary": { "symbolName": "photo.stack", "imageFilename": null, "useOriginalColors": false },
    "themePhotoWizard": { "symbolName": "wand.and.stars", "imageFilename": null, "useOriginalColors": false },
    "themeImportPack": { "symbolName": "square.and.arrow.down", "imageFilename": null, "useOriginalColors": false }
  }
}
```
