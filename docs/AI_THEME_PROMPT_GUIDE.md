# 观页（NovelReader）全量自定义主题 AI 生成提示词指南

> 本文档严格对照 **观页 v0.2.0+** 的 `ThemePack` (**Schema v5**)、`ThemeSurfaceTokens`、`ThemeNineSlice`、`ReaderCSSStyleSheet`、`ReaderSVGRenderer`、`ThemeIconSlot` (40 槽位 + 4 态 Tab 图标)、`AmbientSoundStore`、`ThemeArchiveService` (`.qtheme` / `.qthemeset` / `.qipreset`)、`ExternalThemeImportAdapter` (`.red` / `.qitheme`)、`.guanyesplash`、`.guanyeloader` 源码编写。
> 你可以直接**复制「一、开箱即用 AI 提示词」**发给任意大模型（ChatGPT / Claude / Gemini），也可以把**整份文档作为附件/上下文**丢给 AI，让它一次性输出可直接导入观页的全量自定义主题。

---

## 一、开箱即用 AI 提示词（直接复制使用）

把下面代码块中的 `[在这里写你的主题风格描述]` 替换成你想要的风格（如：「宋代青瓷书斋」「赛博霓虹夜雨」「奶油芝士玉桂狗」「复古羊皮纸奇幻」「极简瑞士网格」），发给 AI 即可：

````markdown
你是「观页（NovelReader）」iOS 27 液态玻璃阅读器的资深视觉设计师与主题架构师。
请根据我指定的主题风格，生成一份**全量自定义、可直接导入**的主题包，覆盖所有可配置模块。

【我的主题风格需求】
[在这里写你的主题风格描述，例如：江南烟雨青瓷风，浅色像宣纸与天青釉，深色像深夜竹林墨色，配极简水墨角花与古籍感章节标题]

【严格输出要求】
1. 必须输出 **1 份完整合法的 `theme.json`**（`version: 5`，`isBuiltIn: false`），并**全量填写**以下全部区块，不得省略：
   - 基础信息：`id` (UUID), `version` (5), `name`, `tagline`, `isBuiltIn` (false), `baseSkin`
   - `surfaceTokens`（Schema v5 语义层级）：4 层液态玻璃日夜令牌（`canvasTint` / `glassTint` / `cardSurface` / `cardBorder` 的 `{ "light", "dark" }` 对）+ 顶部高光边（`specularHighlightEnabled` / `specularRimIntensity`）
   - `chrome`：浅色/深色双模全套配色（`accentHex`/`darkAccentHex`、`canvasTintHex`/`darkCanvasTintHex`、`cardSurfaceHex`/`darkCardSurfaceHex`、`inkPrimaryHex`/`darkInkPrimaryHex`、`cardBorderHex`/`darkCardBorderHex`）、液态玻璃材质（`glassStyle`/`glassTintHex`/`darkGlassTintHex`/`glassTintOpacity`）、圆角与透明度（`cardCornerRadius`/`cardOpacity`）、标题字体风格（`titleFontStyle`）、列表密度（`listDensity`）、可选按 Tab 独立壁纸（`tabWallpaperOverrides`）与默认封面池（`defaultCoverLightFilenames`/`defaultCoverDarkFilenames`/`forceDefaultCover`）
   - `chrome.settingsCard`：设置页与二级卡片主题化（`iconBadgeStyle`、`titleColorHex`、`subtitleColorHex`、`cardTintHex`、`cardOpacity`、`borderColorHex`、`borderWidth`、`nineSlice` 九宫格底图、`decorationSVG`、`decorationPosition`、`customCSS`）
   - `readerPaper`：正文浅/深双模纸色与字色（`linkPaperColors: true`）、内置纸纹（`texture`/`textureIntensity`）、对话专属色（`dialogueColorHex`）、听书朗读高亮（`ttsHighlightStyle`/`ttsHighlightHex`）
   - `chapterTitle` + `chapterTitleCSS`：章节标题兜底配置（含 `splitChapterNumber`、`dropCapEnabled`）+ 完整 CSS/SVG 样式（含 `.chapter-kicker`、`.chapter-title`、浅/深双模 `@media (prefers-color-scheme: dark)`）
   - `commentStyle` + `commentBubbleCSS` + `godCommentCSS`：段评气泡（含自由尺寸与文字偏移：`bubbleScale`/`bubbleWidth`/`bubbleHeight`/`bubbleTextSize`/`bubbleTextOffsetX`/`bubbleTextOffsetY`/`bubbleBaselineOffset`）、神评卡片兜底配置、**章末「本章说」液态玻璃热评栏 `commentStyle.chapterBar`**（`isEnabled`/`style`/`previewCount`/`cornerRadius`/`fillOpacity`/`fillColorHex`/`borderColorHex`/`borderWidth`/`accentColorHex`/`textColorHex`/`showAuthorAndLikes`/`headerTitle`/`decorationSVG`/`customCSS`）+ 完整 CSS/SVG 样式（含 `.comment-bubble`、`.god-comment`、`.god-comment-tag`、`.god-comment-text` 与深色适配，支持 `width`/`height`/`text-offset-x`/`text-offset-y`/`transform`）
   - `headerFooter`：页眉左中右 + 页脚左中右 6 个槽位、`fontSize`、`opacity`、`showHeaderDivider`、`chromeStyle`、`progressBarStyle`
   - `typographyPreset`：正文字体（含可选 `customFontPostScriptName`）、字号、行距、段距、字距、上下左右独立边距、首行缩进、对齐方式（兼顾竖屏单栏与横屏双栏摊开排版）
   - `iconOverrides`：覆盖全部 **40 个图标槽位**（含底部导航栏「手账」`tabJournal`；仅使用 iOS 官方真实存在的 SF Symbols 名称，严禁编造不存在的符号名）
2. （可选加分）再输出配套动效、白噪音绑定与手帐小组件（均可直接打包进同一个 `.qtheme` / `.zip`）：
   - 配套启动动画 `launch.guanyesplash`（`kind: "htmlBundle"`，纯内联 HTML+CSS+SVG，严禁任何外链）
   - 配套加载动画 `loader.guanyeloader`（`kind: "htmlBundle"`，纯内联 HTML+CSS+SVG，严禁任何外链）
   - 配套手帐小组件 `widget.guanyewidget.json`（`engine: "html"` 或 `"declarative"`，严禁 `<script>` 与外链）
   - 配套伴读白噪音 `bundle.json`（指定内置 `builtInAmbientID`：`builtin.ambient.nightRain` / `builtin.ambient.fireplace` / `builtin.ambient.oceanWave` / `builtin.ambient.breezeLeaves`，或在 `ambient/` 目录放入自定义循环音频）
3. 所有字段名、枚举值、数值区间、CSS 属性与 SVG 规范必须 100% 严格遵守我提供的「观页全量 Schema 规范」；不得杜撰不存在的枚举或 CSS 属性。
4. 对比度与排版红线：
   - 浅色正文背景与文字对比度 ≥ 7:1，深色正文背景与文字对比度 ≥ 6:1；
   - 浅色卡片与主文字、深色卡片与主文字清晰可读，绝不出现白底浅字或黑底深字；
   - 兼顾横屏双栏摊开排版：章节标题、神评卡片与章末玻璃栏的左右 `padding` 建议控制在 `10px–16px`，避免在窄栏内文字过度挤压；
   - 所有内联 SVG 必须 ≤ 32 KB，禁用 `<script>`、`<foreignObject>`、`javascript:` 与任何 `http(s)://` 外部链接（仅允许 `xmlns="http://www.w3.org/2000/svg"`），优先使用 `var(--accent)` / `var(--ink)` / `var(--ink-secondary)` / `var(--paper)` 实现浅深双模自动换色。
5. 输出格式：先给出 50 字以内的设计理念与配色卡，然后分别用带文件名的独立 `json` 代码块输出 `theme.json`、`bundle.json`、`launch.guanyesplash`、`loader.guanyeloader`，确保可以直接保存文件导入，JSON 内无注释、无尾逗号。
````

> **建议用法**：把上面的提示词 + 下方 **第二章到第七章** 一起发给 AI，效果最稳、零字段错误。

---

## 二、`theme.json` 全量字段与枚举规范（Schema v5）

顶层结构：

| 字段 | 类型 | 必填 | 默认/说明 |
| :--- | :--- | :---: | :--- |
| `id` | `String` | 建议填 | UUID 字符串，导入时会自动分配新 ID |
| `version` | `Int` | 是 | 固定填 `5`（完全向后兼容 v4） |
| `name` | `String` | 是 | 主题名称（建议 2–10 字） |
| `tagline` | `String` | 是 | 一句话副标题（建议 8–18 字） |
| `isBuiltIn` | `Bool` | 是 | 固定填 `false` |
| `baseSkin` | `Enum` | 是 | 基础骨架：`"pureGlass"`（原生清朗）/ `"mistCeladon"`（青岚琉璃）/ `"midnightPrism"`（静谧深海） |
| `surfaceTokens` | `Object?` | 建议填 | **Schema v5 新增**：4 层液态玻璃日夜语义令牌与顶部高光边（见 2.1.1，省略时自动从 `chrome` 派生） |
| `chrome` | `Object` | 是 | 全局界面、液态玻璃、壁纸与设置栏目卡片配置 |
| `readerPaper` | `Object` | 是 | 阅读器纸张、纹理、正文双模配色、对话色与朗读高亮 |
| `chapterTitle` | `Object` | 是 | 章节标题结构化配置（`splitChapterNumber`/`dropCapEnabled` 等即使启用 CSS 也生效） |
| `commentStyle` | `Object` | 是 | 段评与神评结构化配置（含 `minHotCommentCount` 阈值） |
| `headerFooter` | `Object` | 是 | 阅读器页眉页脚 6 槽位与进度条样式 |
| `typographyPreset` | `Object?` | 建议填 | 联动正文排版预设（字号、行段字距、四向边距等） |
| `iconOverrides` | `Map` | 建议填 | 40 个交互图标槽位覆盖字典（Key 见第三章） |
| `chapterTitleCSS` | `String?` | 建议填 | 章节标题自定义 CSS（含 `.chapter-kicker` 与内联 SVG） |
| `commentBubbleCSS` | `String?` | 建议填 | 段评气泡自定义 CSS（支持 9-slice SVG `svg-cap-insets`） |
| `godCommentCSS` | `String?` | 建议填 | 神评卡片自定义 CSS（含 `.god-comment-tag` / `.god-comment-text`） |

> 颜色格式统一使用 `#RRGGBB`（如 `"#0D9488"`）或 `#RRGGBBAA`。

---

### 2.1 `chrome`（全局界面与液态玻璃）

| 字段 | 类型 | 取值范围 / 枚举 | 说明 |
| :--- | :--- | :--- | :--- |
| `accentHex` | `String?` | `#RRGGBB` | 浅色主强调色 |
| `darkAccentHex` | `String?` | `#RRGGBB` | 深色主强调色 |
| `canvasTintHex` | `String?` | `#RRGGBB` | 浅色页面画布底色 |
| `darkCanvasTintHex` | `String?` | `#RRGGBB` | 深色页面画布底色 |
| `cardSurfaceHex` | `String?` | `#RRGGBB` | 浅色分组卡片底色 |
| `darkCardSurfaceHex` | `String?` | `#RRGGBB` | 深色分组卡片底色 |
| `inkPrimaryHex` | `String?` | `#RRGGBB` | 浅色主文字颜色 |
| `darkInkPrimaryHex` | `String?` | `#RRGGBB` | 深色主文字颜色 |
| `cardBorderHex` | `String?` | `#RRGGBB` | 浅色卡片描边色 |
| `darkCardBorderHex` | `String?` | `#RRGGBB` | 深色卡片描边色 |
| `backgroundImageFilename` | `String?` | 文件名或 `null` | 浅色全局壁纸文件名（打包 `.qtheme` 时放在 `assets/` 下） |
| `darkBackgroundImageFilename` | `String?` | 文件名或 `null` | 深色全局壁纸文件名（打包 `.qtheme` 时放在 `assets/` 下） |
| `backgroundBlur` | `Double` | `0` – `100` | 全局壁纸高斯模糊半径（默认 `0`） |
| `backgroundOverlayOpacity` | `Double` | `0.0` – `1.0` | 全局壁纸可读性遮罩不透明度（默认 `0.65`） |
| `cardCornerRadius` | `Double` | `0` – `100` | 卡片基准圆角 pt（推荐 `16`–`24`，默认 `20`） |
| `cardOpacity` | `Double` | `0.0` – `1.0` | 全局卡片不透明度（默认 `1.0`；有壁纸时推荐 `0.86`–`0.94`） |
| `glassStyle` | `Enum` | `"clear"` \| `"regular"` \| `"frosted"` \| `"solid"` | 液态玻璃材质风格（清透无底 / 标准液态 / 柔雾磨砂 / 实体高对比） |
| `glassTintHex` | `String?` | `#RRGGBB` | 浅色液态玻璃染色 |
| `darkGlassTintHex` | `String?` | `#RRGGBB` | 深色液态玻璃染色 |
| `glassTintOpacity` | `Double` | `0.0` – `1.0` | 液态玻璃染色强度（推荐 `0.06`–`0.18`） |
| `titleFontStyle` | `Enum` | `"systemModern"` \| `"bookSerif"` \| `"rounded"` | 全局页面大标题字体（现代无衬线 / 书房宋体 / 圆润柔和） |
| `listDensity` | `Enum` | `"compact"` \| `"standard"` \| `"airy"` | 列表行高疏密（紧凑 / 标准 / 舒展） |
| `settingsCard` | `Object` | 见 2.2 | 设置一级栏目与二级卡片专属样式 |
| `defaultCoverLightFilenames` | `[String]` | 可选，默认 `[]` | 浅色默认封面池（放 `assets/`，按书名 FNV-1a 哈希稳定分配） |
| `defaultCoverDarkFilenames` | `[String]` | 可选，默认 `[]` | 深色默认封面池（留空自动回退浅色池） |
| `forceDefaultCover` | `Bool` | 可选，默认 `false` | 为 `true` 时强制用主题封面池覆盖书架原封面 |
| `tabWallpaperOverrides` | `Map` | 可选，默认 `{}` | 按 Tab 独立壁纸字典（Key 支持 `"bookshelf"` / `"discover"` / `"journal"` / `"settings"` / `"search"`；值含 `lightImageFilename`、`darkImageFilename`、`blur`、`overlayOpacity`） |

#### 2.1.1 `surfaceTokens`（Schema v5 液态玻璃语义令牌，可选）

| 字段 | 类型 | 取值范围 | 说明 |
| :--- | :--- | :--- | :--- |
| `canvasTint` | `{ light, dark }?` | `#RRGGBB` 或 `null` | Level 0 画布底层日夜染色 |
| `glassTint` | `{ light, dark }?` | `#RRGGBB` 或 `null` | Level 1 液态玻璃层日夜染色 |
| `cardSurface` | `{ light, dark }?` | `#RRGGBB` 或 `null` | Level 2 浮起卡片层日夜底色 |
| `cardBorder` | `{ light, dark }?` | `#RRGGBB` 或 `null` | Level 2 卡片描边日夜色 |
| `specularHighlightEnabled` | `Bool` | `true` / `false` | 是否开启 Level 3 卡片顶部光学高光边（默认 `true`） |
| `specularRimIntensity` | `Double` | `0.0` – `1.0` | 顶部高光边强度（默认 `0.28`） |

---

### 2.2 `chrome.settingsCard`（设置栏目与二级卡片主题化）

| 字段 | 类型 | 取值范围 / 枚举 | 说明 |
| :--- | :--- | :--- | :--- |
| `iconBadgeStyle` | `Enum` | `"tintedRounded"` \| `"glassCircle"` \| `"outline"` \| `"plain"` | 图标底座（浅色方框 / 液态圆球 / 细线描边 / 纯净无框） |
| `titleColorHex` | `String?` | `#RRGGBB` | 栏目主标题覆盖色（留 `null` 跟随浅/深自动对比度） |
| `subtitleColorHex` | `String?` | `#RRGGBB` | 栏目副标题/角标覆盖色 |
| `cardTintHex` | `String?` | `#RRGGBB` | 卡片独立染色底色 |
| `cardOpacity` | `Double` | `0.15` – `1.0` | 卡片底色不透明度（默认 `1.0`） |
| `borderColorHex` | `String?` | `#RRGGBB` | 卡片边框覆盖色 |
| `borderWidth` | `Double` | `0.0` – `3.0` | 卡片边框线宽 pt（默认 `0.8`） |
| `backgroundImageFilename` | `String?` | 文件名或 `null` | 卡片底纹图片名（打包 `.qtheme` 时放在 `assets/` 下自动重映射；纯单 JSON 建议留 `null` 并优先用 `decorationSVG` + `customCSS`） |
| `backgroundImageOpacity` | `Double` | `0.05` – `0.75` | 卡片底纹不透明度（默认 `0.24`） |
| `nineSlice` | `Object?` | 可选，Schema v5 | 卡片九宫格/拉伸底图：`isEnabled`、`lightImageFilename`、`darkImageFilename`、`mode`（`"nineSlice"` \| `"stretch"` \| `"cover"`）、`sliceInsets`（`{ top, left, bottom, right }`，`0`–`512`）、`opacity`（`0.05`–`1.0`） |
| `decorationSVG` | `String?` | 内联 `<svg ...>` | 卡片角花/顶边装饰矢量图，支持 `{{accent}}` / `var(--accent)` |
| `decorationPosition` | `Enum` | `"topTrailing"` \| `"bottomTrailing"` \| `"topLeading"` \| `"headerStrip"` | 装饰位置（右上 / 右下 / 左上 / 顶边） |
| `customCSS` | `String?` | 轻量盒模型 CSS | 支持裸声明、`.card`、`.settings-card` 及 `.dark` / `@media (prefers-color-scheme: dark)`（背景渐变、边框、圆角、阴影、SVG 底纹） |

---

### 2.3 `readerPaper`（阅读正文纸张与伴读高亮）

| 字段 | 类型 | 取值范围 / 枚举 | 说明 |
| :--- | :--- | :--- | :--- |
| `backgroundImageFilename` | `String?` | 文件名或 `null` | 浅色阅读器纸张背景图（`.qtheme` 中放 `assets/`） |
| `darkBackgroundImageFilename` | `String?` | 文件名或 `null` | 深色阅读器纸张背景图 |
| `backgroundBlur` | `Double` | `0` – `100` | 阅读背景图模糊半径 |
| `backgroundTileMode` | `Bool` | `true` / `false` | 是否平铺无缝纹理底图（默认 `false`） |
| `backgroundOverlayOpacity` | `Double` | `0.0` – `1.0` | 阅读背景图遮罩强度（默认 `0.65`） |
| `texture` | `Enum` | `"none"` \| `"xuanPaper"` \| `"kraft"` \| `"parchment"` \| `"gridJournal"` | 内置程序化纸纹（无 / 宣纸纤维 / 牛皮纸 / 羊皮古卷 / 护眼方格） |
| `textureIntensity` | `Double` | `0.0` – `1.0` | 纸纹浓度（推荐 `0.15`–`0.40`） |
| `linkPaperColors` | `Bool` | `true` / `false` | **设为 `true`** 才会联动应用下方的浅/深双模纸色与字色 |
| `lightBackgroundHex` | `String?` | `#RRGGBB` | 浅色正文纸面色 |
| `lightTextHex` | `String?` | `#RRGGBB` | 浅色正文文字色 |
| `darkBackgroundHex` | `String?` | `#RRGGBB` | 深色正文纸面色 |
| `darkTextHex` | `String?` | `#RRGGBB` | 深色正文文字色 |
| `dialogueColorHex` | `String?` | `#RRGGBB` | 引号人物对话高亮色（留 `null` 跟随正文色） |
| `ttsHighlightStyle` | `Enum` | `"tintPill"` \| `"underline"` \| `"leftBar"` | 听书朗读当前句高亮样式（柔光底块 / 底部细线 / 左侧墨条） |
| `ttsHighlightHex` | `String?` | `#RRGGBB` | 朗读高亮自定义色（留 `null` 跟随强调色） |

---

### 2.4 `chapterTitle`（章节标题结构化配置）

| 字段 | 类型 | 取值范围 / 枚举 | 说明 |
| :--- | :--- | :--- | :--- |
| `alignment` | `Enum` | `"left"` \| `"center"` | 对齐方式 |
| `sizeDelta` | `Double` | `-20` – `40` | 相对正文字号增量 pt（推荐 `4`–`7`） |
| `colorHex` | `String?` | `#RRGGBB` | 标题颜色（留 `null` 跟随正文） |
| `decoration` | `Enum` | `"none"` \| `"thinLine"` \| `"doubleBookLine"` \| `"cinnabarStamp"` \| `"bannerTint"` \| `"diamondOrnament"` | 兜底装饰（未写 `chapterTitleCSS` 时生效） |
| `topSpacing` | `Double` | `0` – `100` | 标题上间距 pt |
| `bottomSpacing` | `Double` | `0` – `100` | 标题下间距 pt |
| `splitChapterNumber` | `Bool` | `true` / `false` | 将「第十二章 灰雾之上」拆为小标 `.chapter-kicker` + 主标题 `.chapter-title` |
| `fontFamily` | `Enum?` | `"system"` \| `"pingfang"` \| `"songti"` \| `"kaiti"` \| `null` | 章节标题专用字体 |
| `isBold` | `Bool` | `true` / `false` | 是否加粗 |
| `dropCapEnabled` | `Bool` | `true` / `false` | 是否启用首字下沉 |

---

### 2.5 `commentStyle`（段评与神评结构化配置）

| 字段 | 类型 | 取值范围 / 枚举 | 说明 |
| :--- | :--- | :--- | :--- |
| `bubbleStyle` | `Enum` | `"brackets"` \| `"capsule"` \| `"stamp"` \| `"minimal"` | 兜底段评样式（古籍括弧 / 圆角胶囊 / 方形印章 / 极简角标） |
| `bubbleFillHex` | `String?` | `#RRGGBB` | 气泡填充色 |
| `bubbleTextHex` | `String?` | `#RRGGBB` | 气泡数字色 |
| `bubbleBorderHex` | `String?` | `#RRGGBB` | 气泡描边色 |
| `bubbleCornerRadius` | `Double` | `0` – `100` | 气泡圆角 pt |
| `bubbleFontScale` | `Double` | `0.2` – `3.0` | 气泡相对正文字号比例（推荐 `0.68`–`0.78`） |
| `bubbleOpacity` | `Double` | `0.0` – `1.0` | 气泡不透明度 |
| `bubbleShowIcon` | `Bool` | `true` / `false` | 是否显示段评图标 |
| `bubbleScale` | `Double` | `0.5` – `2.5` | 段评气泡整体缩放倍率（默认 `1.0`，自定义 SVG 异形贴纸气泡调大小必备） |
| `bubbleWidth` | `Double` | `0` 或 `12` – `120` | 气泡显式固定宽度 pt（`0` = 按字宽+内边距自适应） |
| `bubbleHeight` | `Double` | `0` 或 `12` – `96` | 气泡显式固定高度 pt（`0` = 按字高+内边距自适应） |
| `bubbleTextSize` | `Double` | `0` 或 `6` – `36` | 气泡内数字显式字号 pt（`0` = 自动遵循 CSS 或 `bubbleFontScale`） |
| `bubbleTextOffsetX` | `Double` | `-36` – `36` | 气泡内文字水平微调偏移 pt（正值向右，负值向左；配合异形 SVG 贴纸对齐数字中心） |
| `bubbleTextOffsetY` | `Double` | `-36` – `36` | 气泡内文字垂直微调偏移 pt（正值向下，负值向上） |
| `bubbleBaselineOffset` | `Double` | `-16` – `16` | 整个气泡相对正文行基线的垂直偏移 pt（正值上移，负值下移） |
| `minHotCommentCount` | `Int` | `≥ 1` | 热门段评显示阈值（默认 `1`） |
| `godCommentStyle` | `Enum` | `"accentBar"` \| `"tintedCard"` \| `"classicBox"` | 兜底神评样式（竖线引用 / 淡底卡片 / 古籍批注框） |
| `chapterBar` | `Object` | 可选，见下表 | 章末「本章说」液态玻璃热评预览栏（默认开启，直接展示前 N 条热评，点击展开） |

#### `commentStyle.chapterBar` 字段表

| 字段 | 类型 | 取值范围 / 枚举 | 说明 |
| :--- | :--- | :--- | :--- |
| `isEnabled` | `Bool` | `true` / `false` | 是否启用玻璃热评栏（默认 `true`；关闭恢复单行 `〔 本章说 〕`） |
| `style` | `Enum` | `"liquidGlass"` \| `"frostedCard"` \| `"paperCard"` \| `"minimalBanner"` | 玻璃材质风格（液态玻璃 / 磨砂卡片 / 纸面卡片 / 极简横条） |
| `previewCount` | `Int` | `0` – `5` | 栏内直接展示的热评条数（默认 `3`） |
| `cornerRadius` | `Double` | `6` – `28` | 玻璃圆角 pt（默认 `18`） |
| `fillOpacity` | `Double` | `0.08` – `1.0` | 玻璃填充透明度（默认 `0.62`） |
| `fillColorHex` | `String?` | `#RRGGBB` | 自定义玻璃染色底色（`null` 自动适配浅/深玻璃） |
| `borderColorHex` | `String?` | `#RRGGBB` | 自定义玻璃边框色（`null` 自动使用高光描边） |
| `borderWidth` | `Double` | `0.0` – `2.5` | 边框线宽 pt（默认 `0.8`） |
| `accentColorHex` | `String?` | `#RRGGBB` | 标题与热评计数强调色 |
| `textColorHex` | `String?` | `#RRGGBB` | 热评正文文字色 |
| `showAuthorAndLikes` | `Bool` | `true` / `false` | 是否显示作者/神评标签与点赞数（默认 `true`） |
| `headerTitle` | `String?` | 1–16 字 | 自定义栏目标题（默认 `"本章说"`） |
| `decorationSVG` | `String?` | 内联 `<svg ...>` | 右上角花装饰矢量图（支持 `var(--accent)`） |
| `customCSS` | `String?` | 轻量盒模型 CSS | 额外容器样式覆盖 |

---

### 2.6 `headerFooter`（阅读器页眉页脚）

| 字段 | 类型 | 取值范围 / 枚举 | 说明 |
| :--- | :--- | :--- | :--- |
| `headerLeft` / `headerCenter` / `headerRight` | `Enum` | `"none"` \| `"bookTitle"` \| `"chapterTitle"` \| `"progressPercent"` \| `"pageNumber"` \| `"time"` \| `"battery"` \| `"timeAndBattery"` | 页眉左 / 中 / 右槽位 |
| `footerLeft` / `footerCenter` / `footerRight` | `Enum` | 同上 | 页脚左 / 中 / 右槽位 |
| `fontSize` | `Double` | `6` – `24` | 页眉页脚字号 pt（推荐 `10.5`–`12`） |
| `opacity` | `Double` | `0.0` – `1.0` | 不透明度（推荐 `0.42`–`0.60`） |
| `showHeaderDivider` | `Bool` | `true` / `false` | 是否显示页眉底部分割线 |
| `chromeStyle` | `Enum` | `"minimal"` \| `"glassCapsule"` | 极简无框 / 液态微胶囊 |
| `progressBarStyle` | `Enum` | `"hairline"` \| `"chapterTicks"` \| `"hidden"` | 底部进度条（发丝细线 / 章节刻度 / 隐藏） |

---

### 2.7 `typographyPreset`（联动正文排版预设，可选）

| 字段 | 类型 | 取值范围 / 枚举 | 说明 |
| :--- | :--- | :--- | :--- |
| `fontFamily` | `Enum` | `"system"` \| `"pingfang"` \| `"songti"` \| `"kaiti"` | 正文字体 |
| `customFontPostScriptName` | `String?` | PostScript 名称或 `null` | 配套自定义字体名称（若 `.qtheme` 的 `fonts/` 中附带了 `.ttf/.otf`，导入后会自动注册并绑定） |
| `fontSize` | `Double` | `12` – `40` | 正文字号 pt（推荐 `18`–`21`） |
| `lineSpacing` | `Double` | `0` – `40` | 行距 pt（推荐 `9`–`13`） |
| `paragraphSpacing` | `Double` | `0` – `60` | 段距 pt（推荐 `12`–`18`） |
| `horizontalMargin` | `Double` | `8` – `100` | 兼容左右边距基准 pt（推荐 `20`–`26`） |
| `leftMargin` | `Double?` | `8` – `100` | 独立左边距 pt |
| `rightMargin` | `Double?` | `8` – `100` | 独立右边距 pt |
| `verticalMarginTop` | `Double` | `0` – `64` | 独立上边距 pt（推荐 `12`–`20`） |
| `verticalMarginBottom` | `Double` | `0` – `64` | 独立下边距 pt（推荐 `12`–`20`） |
| `letterSpacing` | `Double` | `-1` – `8` | 字距 pt（推荐 `0.2`–`0.6`） |
| `firstLineIndentEnabled` | `Bool` | `true` / `false` | 是否首行缩进两字符 |
| `textAlignment` | `Enum` | `"justified"` \| `"leading"` | 两端对齐 / 左对齐 |

---

## 三、`iconOverrides` 全量 40 个图标槽位清单

每个槽位的值格式为：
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
- **纯 JSON 主题**：只填 `symbolName`（必须是 iOS 官方真实存在的 SF Symbols 名称，严禁杜撰不存在的符号如 `compass`/`anchor`/`scroll`；若填错观页会自动兜底回退为默认图标），图片字段填 `null` 或省略。
- **`.qtheme` ZIP 主题**：可把自定义透明 PNG 放到 `assets/icon_xxx.png`，填 `"imageFilename": "icon_xxx.png"`；彩色贴纸图标设 `"useOriginalColors": true`，单色剪影跟随主题强调色设 `false`。
  - **4 态 Tab 图标（Schema v5 新增）**：底部导航栏 5 个槽位支持额外配置 `selectedImageFilename`（浅色选中）、`darkImageFilename`（深色未选）、`darkSelectedImageFilename`（深色选中），未填时按 `darkSelected → dark → selected → default` 自动优雅回退。
  - **画布尺寸建议**：底部导航栏自定义 PNG 图标渲染尺寸为 `27×27pt`（搜索球 `30×30pt`），设置行图标为 `28×28pt`。建议输出 `128×128px` 或 `256×256px` 透明背景正方形 PNG，且**主体图案占画布 80%–90%**（切勿留过大透明白边，否则图标会显小）。

### 全部 40 个精确 Key（按分组）

| 分组 | 精确 Key | 界面位置 | 默认 SF Symbol |
| :--- | :--- | :--- | :--- |
| **底部导航（5）** | `tabBookshelf` | 书架 | `books.vertical.fill` |
| | `tabDiscover` | 发现 | `safari` |
| | `tabJournal` | 手账 | `chart.bar.xaxis` |
| | `tabSettings` | 设置 | `gearshape` |
| | `tabSearch` | 搜索 | `magnifyingglass` |
| **书架与发现（4）** | `bookshelfImport` | 导入书籍 | `plus` |
| | `bookshelfRadar` | 追更雷达 | `dot.radiowaves.left.and.right` |
| | `bookshelfStats` | 阅读手账 | `chart.bar.xaxis` |
| | `discoverFilter` | 发现分类 | `line.3.horizontal.decrease.circle` |
| **阅读器 HUD（12）** | `readerBack` | 返回 | `chevron.left` |
| | `readerAutoPage` | 自动翻页 | `play.circle` |
| | `readerSearch` | 书内搜索 | `magnifyingglass` |
| | `readerSourceSwitch` | 切换书源 | `arrow.triangle.2.circlepath` |
| | `readerBookmark` | 书签 | `bookmark` |
| | `readerTOC` | 目录 | `list.bullet` |
| | `readerComments` | 章评 | `bubble.left.and.bubble.right` |
| | `readerTTS` | 听书 | `headphones` |
| | `readerNight` | 日夜切换 | `moon.fill` |
| | `readerTypography` | 排版设置 | `textformat.size` |
| | `readerAI` | AI 伴读 | `sparkles` |
| | `readerHighlight` | 正文高亮 | `highlighter` |
| **设置一级栏目（19）** | `settingsTheme` | 主题工坊 | `paintpalette` |
| | `settingsSources` | 开源书源 3.0 | `doc.text.magnifyingglass` |
| | `settingsAPI` | 自有后端 API | `server.rack` |
| | `settingsOPDS` | 私有书库 OPDS | `books.vertical.circle` |
| | `settingsTypography` | 默认正文排版与翻页 | `textformat.size` |
| | `settingsEyeCare` | 护眼模式 | `eye.circle` |
| | `settingsLaunchAnimation` | 启动与加载动画 | `sparkles.tv` |
| | `settingsTTS` | 听书引擎与 AI 语音 | `headphones` |
| | `settingsAI` | AI 伴读助手 | `sparkles` |
| | `settingsNotes` | 书房摘录与划线本 | `quote.opening` |
| | `settingsReplace` | 正文净化规则 | `wand.and.stars` |
| | `settingsHighlight` | 正文高亮规则 | `highlighter` |
| | `settingsWebDAV` | WebDAV 云备份 | `externaldrive.badge.icloud` |
| | `settingsWiFi` | 局域网 Wi-Fi 传书 | `wifi` |
| | `settingsDownloads` | 离线下载中心 | `arrow.down.circle` |
| | `settingsChapterCache` | 章节缓存 | `square.stack.3d.down.right` |
| | `settingsStorage` | 缓存与存储空间 | `internaldrive` |
| | `settingsPrivacy` | 书房隐私锁 | `faceid` |
| | `settingsLogs` | 诊断与运行日志 | `stethoscope` |

---

## 四、原生 CSS + SVG 渲染引擎规范（零 WebView，120Hz CoreText）

适用于以下 4 个字段：`chapterTitleCSS`、`commentBubbleCSS`、`godCommentCSS`、`chrome.settingsCard.customCSS`。

### 4.1 可用选择器

| CSS 字段 | 支持的选择器 |
| :--- | :--- |
| `chapterTitleCSS` | 裸声明、`.chapter-title`、`.chapter-kicker`（别名 `.kicker`）、`::before` / `::after` |
| `commentBubbleCSS` | 裸声明、`.comment-bubble`、`::before` / `::after` |
| `godCommentCSS` | 裸声明、`.god-comment`、`.god-comment-tag`（别名 `.tag`）、`.god-comment-text`（别名 `.text`）、`::before` / `::after` |
| `settingsCard.customCSS` | 裸声明、`.card`、`.settings-card` |
| **所有字段通用深色模式** | `.dark { ... }` 或 `@media (prefers-color-scheme: dark) { ... }` |

### 4.2 全部支持的 CSS 属性（严格白名单）

- **文字排版**：`color`、`font-size`（支持 `px`/`pt`/`em`/`%`，允许范围 `6`–`54pt`）、`font-weight`（`100`–`900` / `normal` / `medium` / `semibold` / `bold`）、`font-style`（`italic` / `normal`）、`font-family`（`serif`/`songti`/`宋体`、`kaiti`/`楷体`、`fangsong`/`仿宋`、`sans-serif`/`heiti`/`pingfang`/`黑体`、`monospace`）、`letter-spacing`、`line-height`、`text-align`（`left`/`center`/`right`）、`opacity`、`vertical-align`（`super`/`sub`/`baseline`）
- **背景与渐变**：`background`、`background-color`、`linear-gradient(角度deg, 色1, 色2)`
- **矢量与栅格底图、九宫格**：
  - `background-image: url("data:image/svg+xml,<svg ...>...</svg>");`（支持 `;utf8,` 或 `;base64,`）以及内嵌 Base64 栅格图 `data:image/png;base64,...` / `jpeg` / `webp`（单条 ≤ `8 MB`）
  - `background-size`: `cover` / `contain` / `auto` / `100% 100%` / `stretch` / 显式宽高（如 `160px 14px`）
  - `background-position`: `left`/`center`/`right` + `top`/`center`/`bottom`
  - `background-repeat`: `no-repeat` / `repeat` / `repeat-x` / `repeat-y`
  - `svg-cap-insets`（或 `border-image-slice`）：`上 右 下 左`（如 `5px 7px 6px 7px`，让段评气泡 SVG 自动九宫格拉伸不变形）
- **盒模型、尺寸、偏移与阴影**：`border`、`border-top`/`right`/`bottom`/`left`（支持 `solid`/`dashed`/`dotted`/`double`/`none`）、`border-width`、`border-color`、`border-style`、`border-radius`（`999px` 自动胶囊）、`padding`（支持四方向）、`margin`（支持四方向）、`width`（`10`–`160pt`）、`min-width`（`10`–`160pt`）、`height`（`10`–`120pt`）、`min-height`（`10`–`120pt`）、`text-offset-x`（`-36`–`36pt`）、`text-offset-y`（`-36`–`36pt`）、`transform`（支持 `scale(0.5~2.5)`、`translate(x, y)`、`translateX(x)`、`translateY(y)`）、`box-shadow`
- **伪元素**：`::before` / `::after` 仅支持 `content: "文本";` 和 `color: ...;`

> **几何优先级说明**：对于段评气泡，若用户在 `commentStyle` 中设置了非默认的 `bubbleScale` / `bubbleWidth` / `bubbleHeight` / `bubbleTextSize` / `bubbleTextOffsetX` / `bubbleTextOffsetY`，会覆盖 `commentBubbleCSS` 中的对应尺寸与位移；`bubbleBaselineOffset` 则会在 CSS `vertical-align` 基础上叠加基线偏移，确保在主题编辑器里拖动滑块始终实时生效。

### 4.3 内置动态颜色变量（CSS 与 SVG 均支持）

- `var(--accent)`：当前主题强调色（浅/深自动切换）
- `var(--ink)`：正文主墨色
- `var(--ink-secondary)`：次级文字色
- `var(--paper)`：当前纸面背景色
- `currentColor`：映射到当前强调色
- （`settingsCard.decorationSVG` 额外兼容 `{{accent}}`）

### 4.4 SVG 安全边界（违反会被直接拦截）

- 单个 SVG 字节数 `≤ 32 KB`（`32,768` 字节）
- 严禁包含：`<script`、`<foreignObject`、`javascript:`
- 严禁外部网络 URL `http://` / `https://`（仅允许标准命名空间 `http://www.w3.org/2000/svg` 与 `http://www.w3.org/1999/xlink`）
- 必须带明确的 `viewBox="0 0 W H"`

---

## 五、配套离线动效包规范（可选一起让 AI 生成）

### 5.1 启动动画包 `launch.guanyesplash`

单个 JSON 文件（扩展名 `.guanyesplash` 或 `.json`），在「设置 → 启动与加载动画 → 启动动画」导入并绑定到主题：

```json
{
  "schemaVersion": 1,
  "name": "天青墨韵启幕",
  "author": "AI 主题工坊",
  "tagline": "一笔青瓷波纹与书名浮现",
  "kind": "htmlBundle",
  "suggestedDuration": 2.1,
  "htmlContent": "<div class=\"stage\">...</div><style>...</style>"
}
```
- `kind` 可选：`"htmlBundle"`（推荐 AI 生成）/ `"animatedImage"`（配 `mediaBase64` + `mediaExtension`：`gif`/`apng`/`webp`）/ `"video"`（配 `mediaBase64` + `mediaExtension`：`mp4`/`mov`）
- `htmlContent` 注入的 CSS 变量：`--accent`、`--bg`、`--ink`、`--ink-secondary`
- `htmlContent` 支持的模板占位符：`{{accent}}`、`{{bg}}`、`{{ink}}`、`{{inkSecondary}}`、`{{appName}}`
- 离线安全沙箱限制：严禁外链图片/字体/脚本（CSP: `default-src 'none'; connect-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:; script-src 'unsafe-inline'`）

### 5.2 加载动画包 `loader.guanyeloader`

单个 JSON 文件（扩展名 `.guanyeloader` 或 `.json`），在「设置 → 启动与加载动画 → 加载动画」导入并绑定到主题：

```json
{
  "schemaVersion": 1,
  "name": "青瓷星轨加载",
  "author": "AI 主题工坊",
  "kind": "htmlBundle",
  "htmlContent": "<div style=\"display:grid;place-items:center;width:100%;height:100%\"><svg width=\"42\" height=\"42\" viewBox=\"0 0 48 48\" fill=\"none\" style=\"animation:s 1.1s linear infinite\"><circle cx=\"24\" cy=\"24\" r=\"18\" stroke=\"var(--accent)\" stroke-width=\"2.5\" stroke-opacity=\"0.22\"/><path d=\"M24 6 A18 18 0 0 1 42 24\" stroke=\"var(--accent)\" stroke-width=\"3\" stroke-linecap=\"round\"/></svg></div><style>@keyframes s{to{transform:rotate(360deg)}}</style>"
}
```
- `kind` 可选：`"htmlBundle"`（≤ 128 KB，推荐 AI 生成）/ `"animatedImage"` / `"customSticker"`（透明 PNG 贴纸，配 `stickerMotion`: `"bounce"` \| `"pulse"` \| `"spin"`）
- `htmlContent` 注入的 CSS 变量：`--accent`、`--bg`、`--ink`；占位符：`{{accent}}`、`{{bg}}`、`{{ink}}`
- 同等离线 CSP 沙箱，严禁任何外链；画布为正方形（`30pt` / `44pt` / `60pt`），背景保持透明。

### 5.3 配套阅读白噪音环境音（`ambient/` 与 `bundle.json`）

观页 v0.2.0 支持随主题自动绑定伴读环境白噪音（切主题自动切换绑定音源，且**不会**违背用户意愿强行打开已关闭的白噪音总开关）：

1. **绑定内置零体积环境音（推荐 AI 输出 `bundle.json`）**：
   ```json
   {
     "formatVersion": 2,
     "builtInSplashID": null,
     "builtInLoaderID": null,
     "builtInAmbientID": "builtin.ambient.nightRain"
   }
   ```
   可用的 4 个精确 `builtInAmbientID`：
   - `"builtin.ambient.nightRain"`：听雨书斋（绵密夜雨 · 静心伴读）
   - `"builtin.ambient.fireplace"`：松木炉火（暖炉微燃 · 深夜围炉）
   - `"builtin.ambient.oceanWave"`：远洋海浪（潮汐呼吸 · 舒缓节律）
   - `"builtin.ambient.breezeLeaves"`：竹林清风（林间轻风 · 古卷雅室）
2. **附带自定义循环音频（放入 `.qtheme` 的 `ambient/` 目录）**：
   - 支持格式：`mp3`、`m4a`、`wav`、`aac`、`caf`、`aiff`
   - 单文件限制：`≤ 20 MB`，每个主题包最多附带 `1` 条自定义环境音（若同时存在 `ambient/*` 与 `builtInAmbientID`，优先导入并绑定 `ambient/*`）。

---

## 六、统一 `.qtheme` 一体包、素材库归类与导入方式

### 6.1 `.qtheme` 一体包目录结构（ZIP 格式，即使改名成 `.zip` 也可直接识别导入）

所有主题资源（配色、壁纸、图标、启动/加载动效、伴读白噪音、手帐小组件与自定义字体）均支持打包进**同一个 `.qtheme` 文件**：

```text
我的主题.qtheme（标准 ZIP 压缩包）
├── theme.json                 # 必填：主题完整配置（Schema v5，兼容 v4）
├── assets/                    # 可选：双模壁纸、底纹与自定义 PNG 图标
│   ├── bg_light.jpg           # 对应 chrome.backgroundImageFilename
│   ├── bg_dark.jpg            # 对应 chrome.darkBackgroundImageFilename
│   ├── paper_light.jpg        # 对应 readerPaper.backgroundImageFilename
│   ├── paper_dark.jpg         # 对应 readerPaper.darkBackgroundImageFilename
│   ├── card_texture.png       # 对应 chrome.settingsCard.backgroundImageFilename
│   ├── icon_bookshelf.png     # 对应 iconOverrides.tabBookshelf.imageFilename
│   └── icon_journal.png       # 对应 iconOverrides.tabJournal.imageFilename
├── splash/                    # 可选：启动动画（.guanyesplash / .mp4 / .gif / .html / .svg）
│   └── splash.guanyesplash
├── loader/                    # 可选：加载动画（.guanyeloader / .gif / .png / .html / .svg）
│   └── loader.guanyeloader
├── ambient/                   # 可选：伴读白噪音（.mp3 / .m4a / .wav / .aac / .caf / .aiff，≤ 20 MB）
│   └── night_rain.m4a
├── widgets/                   # 可选：手帐小组件（*.guanyewidget.json，最多 24 个）
│   └── daily_card.guanyewidget.json
├── fonts/                     # 可选：自定义阅读字体（.ttf / .otf / .ttc，最多 8 个，单文件 ≤ 25 MB）
│   └── MyFont.ttf
└── bundle.json                # 可选：内置动效 / 内置白噪音绑定元数据（手打 ZIP 若无内置绑定可省略）
```

**安全校验与素材库归类规则**：
- 包内总文件数 `≤ 128` 个，解压后总体积 `≤ 80 MB`，且具备压缩炸弹防护（压缩率异常会被拦截）。
- 严禁符号链接、绝对路径或 `../` 路径穿越。
- **素材库自动按主题归类**：通过 `.qtheme` 导入或「从现有主题一键收录」的壁纸、底纹、图标、SVG 与动效，在「设置 → 主题素材库」中会自动按 `theme.json` 的 `name` 归入可折叠的**专属主题分组卡片**，与「单独导入」和「内置素材」清晰隔离，不再杂乱堆叠。

### 6.2 导入观页的 3 种方式

1. **导入一体包 `.qtheme` / `.qthemeset` / `.zip` 及外部格式（推荐）**：通过系统「文件」App 分享到观页、Wi-Fi 传书、书架「+ → 从文件导入」或「外观与主题 → 导入主题文件」均可直接导入 `.qtheme`（单套一体包）、`.qthemeset`（批量主题集合）、`.zip`，以及一键直转外部格式 **`.red`**（Red 阅读主题）、**`.qitheme`**（Leaflow 主题包）、**`.qipreset`**（排版预设）、**`.styles`** / **`.css`**（章节标题样式）。
2. **直接粘贴 JSON（最快）**：直接复制 AI 输出的 `theme.json`（含 Markdown ```` ```json ```` 代码块或前后说明文字也会自动提取）→「外观与主题 → 导入 → 粘贴主题口令 / JSON」；粘贴 `.guanyesplash` / `.guanyeloader` JSON 同样自动识别。
3. **单文件兼容**：仍支持单独导入 `.json`、`.guanyesplash`、`.guanyeloader`、`.guanyewidget`、`.ttf/.otf` 与自定义白噪音音频文件。

---

## 七、完整最小可运行参考模板（全量字段示例）

可直接作为 Few-Shot 示例附给 AI：

```json
{
  "id": "8F3C2E10-4A7B-4D1E-9F2A-112233445566",
  "version": 5,
  "name": "烟雨青瓷",
  "tagline": "天青釉色、宣纸纤维与水墨角花",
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
      "titleColorHex": null,
      "subtitleColorHex": null,
      "cardTintHex": null,
      "cardOpacity": 1.0,
      "borderColorHex": null,
      "borderWidth": 0.8,
      "backgroundImageFilename": null,
      "backgroundImageOpacity": 0.24,
      "decorationSVG": "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 80 48\"><path d=\"M12 34 C24 14, 48 14, 68 30\" fill=\"none\" stroke=\"var(--accent)\" stroke-width=\"2\" stroke-linecap=\"round\" opacity=\"0.38\"/><circle cx=\"58\" cy=\"16\" r=\"5\" fill=\"var(--accent)\" opacity=\"0.18\"/></svg>",
      "decorationPosition": "topTrailing",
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
    "decoration": "thinLine",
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
      "customCSS": null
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
  "chapterTitleCSS": ".chapter-kicker { font-size: 12px; letter-spacing: 2px; color: var(--accent); text-align: center; margin-bottom: 6px; }\n.chapter-title { font-family: songti; font-size: 24px; font-weight: 700; text-align: center; color: var(--ink); padding: 4px 10px 18px 10px; background-image: url(\"data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 180 14'><path d='M10 7 H74 M106 7 H170' stroke='var(--accent)' stroke-width='1.1' opacity='0.45'/><path d='M90 2 L96 7 L90 12 L84 7 Z' fill='var(--accent)' opacity='0.75'/></svg>\"); background-size: 180px 14px; background-position: bottom center; background-repeat: no-repeat; }",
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
    "discoverFilter": { "symbolName": "line.3.horizontal.decrease.circle", "imageFilename": null, "useOriginalColors": false },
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
    "settingsTheme": { "symbolName": "paintpalette.fill", "imageFilename": null, "useOriginalColors": false },
    "settingsSources": { "symbolName": "doc.text.magnifyingglass", "imageFilename": null, "useOriginalColors": false },
    "settingsAPI": { "symbolName": "server.rack", "imageFilename": null, "useOriginalColors": false },
    "settingsOPDS": { "symbolName": "books.vertical.circle", "imageFilename": null, "useOriginalColors": false },
    "settingsTypography": { "symbolName": "character.book.closed.fill", "imageFilename": null, "useOriginalColors": false },
    "settingsEyeCare": { "symbolName": "eye.circle.fill", "imageFilename": null, "useOriginalColors": false },
    "settingsLaunchAnimation": { "symbolName": "sparkles.tv", "imageFilename": null, "useOriginalColors": false },
    "settingsTTS": { "symbolName": "headphones.circle.fill", "imageFilename": null, "useOriginalColors": false },
    "settingsAI": { "symbolName": "sparkles", "imageFilename": null, "useOriginalColors": false },
    "settingsNotes": { "symbolName": "quote.opening", "imageFilename": null, "useOriginalColors": false },
    "settingsReplace": { "symbolName": "wand.and.stars", "imageFilename": null, "useOriginalColors": false },
    "settingsHighlight": { "symbolName": "highlighter", "imageFilename": null, "useOriginalColors": false },
    "settingsWebDAV": { "symbolName": "externaldrive.badge.icloud", "imageFilename": null, "useOriginalColors": false },
    "settingsWiFi": { "symbolName": "wifi", "imageFilename": null, "useOriginalColors": false },
    "settingsDownloads": { "symbolName": "arrow.down.circle.fill", "imageFilename": null, "useOriginalColors": false },
    "settingsChapterCache": { "symbolName": "square.stack.3d.down.right", "imageFilename": null, "useOriginalColors": false },
    "settingsStorage": { "symbolName": "internaldrive", "imageFilename": null, "useOriginalColors": false },
    "settingsPrivacy": { "symbolName": "faceid", "imageFilename": null, "useOriginalColors": false },
    "settingsLogs": { "symbolName": "stethoscope", "imageFilename": null, "useOriginalColors": false }
  }
}
```
